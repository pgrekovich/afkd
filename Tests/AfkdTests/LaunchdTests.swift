import Foundation
import Testing
@testable import Afkd

/// Real launchd with a fake `claude`. Its own label prefix keeps the user's servers untouched.
@MainActor
@Suite(.serialized) final class LaunchdTests {
    let root: URL
    let prefix = "com.pgrekovich.afkd-test-\(UUID().uuidString.prefix(8).lowercased())"
    let store: Store

    init() throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: "afkd-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: Folder.realPath(temporary))
        // The mode file in the server's folder sets the behavior.
        let fake = root.appending(path: "claude")
        try """
        #!/bin/sh
        if [ "$1" = auth ]; then cat "$(dirname "$0")/auth.json"; exit; fi
        case "$(cat mode)" in
          untrusted) echo "Error: Workspace not trusted."; exit 1;;
        esac
        echo "[t] Serving $PWD https://claude.ai/code?environment=env_1 args: $*"
        echo "[t] Ready"
        exec sleep 1000
        """.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        try #"{"loggedIn": true, "authMethod": "claude.ai"}"#
            .write(to: root.appending(path: "auth.json"), atomically: true, encoding: .utf8)

        let config = Config(executables: ["claude": fake.path])
        let configURL = root.appending(path: "config/config.json")
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try config.json().write(to: configURL)
        store = Store(configURL: configURL, prefix: prefix)
        store.onError = { Issue.record("\($0)") }
    }

    private func folder(_ name: String, mode: String = "ok") throws -> Folder {
        let url = root.appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try mode.write(to: url.appending(path: "mode"), atomically: true, encoding: .utf8)
        return Folder(path: Folder.realPath(url), agent: "claude")
    }

    private func wait(_ folder: Folder, _ expected: FolderState, seconds: Double = 10) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            await store.refreshStates()
            if store.state(of: folder) == expected { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        Issue.record("expected \(expected), got \(store.state(of: folder))")
        return false
    }

    private func job(_ folder: Folder) -> LaunchJob { LaunchJob(label: LaunchJob.label(prefix: prefix, folder: folder)) }

    private func cleanUp() async {
        for folder in store.config.folders { store.remove(folder) }
        await store.settle()
        #expect(LaunchJob.installedLabels(prefix: prefix).isEmpty)
        for file in (try? FileManager.default.contentsOfDirectory(atPath: LaunchJob.logDirectory.path)) ?? []
        where file.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: LaunchJob.logDirectory.appending(path: file))
        }
        try? FileManager.default.removeItem(at: root)
    }

    @Test func lifeOfFolder() async throws {
        var folder = try folder("Мой проект")
        store.add(folder)
        #expect(await wait(folder, .working))
        #expect(store.links[folder.id]?.absoluteString == "https://claude.ai/code?environment=env_1")
        let first = job(folder).status.pid

        // Applying again restarts nothing, a restart changes the process.
        store.apply()
        await store.settle()
        #expect(job(folder).status.pid == first)
        store.restart(folder)
        await store.settle()
        #expect(await wait(folder, .working))
        #expect(job(folder).status.pid != first)

        folder.settings.permissions = .plan
        store.update(folder)
        await store.settle()
        #expect(await wait(folder, .working))
        #expect(RunLog(contentsOf: job(folder).logURL).runs.last?.output.contains("--permission-mode plan") == true)

        folder.enabled = false
        store.update(folder)
        await store.settle()
        #expect(await wait(folder, .off))
        #expect(!job(folder).status.loaded)
        await cleanUp()
    }

    @Test func confirmationIsAskedAndFolderSuspended() async throws {
        let folder = try folder("new", mode: "untrusted")
        store.add(folder)
        #expect(await wait(folder, .needsConfirmation))
        await store.suspend(folder)
        #expect(!job(folder).status.loaded)
        try "ok".write(toFile: folder.path + "/mode", atomically: true, encoding: .utf8)
        store.resume(folder)
        await store.settle()
        #expect(await wait(folder, .working))
        await cleanUp()
    }

    @Test func missingFolderIsLeftAloneAndComesBack() async throws {
        let folder = try folder("disk")
        store.add(folder)
        #expect(await wait(folder, .working))
        try FileManager.default.moveItem(atPath: folder.path, toPath: folder.path + "-away")
        #expect(await wait(folder, .missing))
        await store.settle()
        #expect(!job(folder).status.loaded)
        try FileManager.default.moveItem(atPath: folder.path + "-away", toPath: folder.path)
        #expect(await wait(folder, .working))
        await cleanUp()
    }

    @Test func keepAwakeFollowsFoldersAndStrayPlistsAreRemoved() async throws {
        let folder = try folder("a")
        let awake = LaunchJob(label: "\(prefix).keep-awake")
        let stray = LaunchJob(label: "\(prefix).claude.stray", command: ["/bin/sleep", "1000"])
        try stray.install()
        store.add(folder)
        store.setKeepAwake(true)
        await store.settle()
        #expect(awake.status.pid != nil)
        #expect(!stray.status.loaded)
        store.setAllEnabled(false)
        await store.settle()
        #expect(!awake.status.loaded)
        await cleanUp()
    }

    @Test func expiredLoginIsShownAndRecovers() async throws {
        let folder = try folder("a")
        store.add(folder)
        #expect(await wait(folder, .working))
        let auth = root.appending(path: "auth.json")
        try #"{"loggedIn": false}"#.write(to: auth, atomically: true, encoding: .utf8)
        await store.refreshAgents()
        #expect(await wait(folder, .needsLogin("not signed in")))
        try #"{"loggedIn": true, "authMethod": "claude.ai"}"#.write(to: auth, atomically: true, encoding: .utf8)
        await store.refreshAgents()
        #expect(await wait(folder, .working))
        await cleanUp()
    }

    @Test func refusals() async throws {
        let folder = try folder("a")
        store.add(folder)
        await store.settle()
        #expect(store.refusal(path: NSHomeDirectory()) != nil)
        #expect(store.refusal(path: "/Users") != nil)
        #expect(store.refusal(path: root.path) != nil, "contains an added folder")
        #expect(store.refusal(path: root.path + "/nothing") != nil)
        _ = try self.folder("a/inner")
        #expect(store.refusal(path: folder.path + "/inner") != nil)
        _ = try self.folder("ab")
        #expect(store.refusal(path: root.path + "/ab") == nil)
        await cleanUp()
    }

    @Test func brokenConfigLeavesServersAlone() async throws {
        let folder = try folder("a")
        store.add(folder)
        #expect(await wait(folder, .working))
        let pid = job(folder).status.pid
        let good = try Data(contentsOf: store.configURL)

        for broken in ["{", #"{"folders": [], "keepAwke": true}"#, nil] {
            if let broken {
                try broken.write(to: store.configURL, atomically: true, encoding: .utf8)
            } else { try FileManager.default.removeItem(at: store.configURL) }
            #expect(!store.reload())
            #expect(store.configError != nil)
            #expect(store.config.folders == [folder])
            // A fresh start with the same file must not touch them either.
            if broken != nil {
                let fresh = Store(configURL: store.configURL, prefix: prefix)
                fresh.apply()
                await fresh.settle()
            }
            #expect(job(folder).status.pid == pid)
        }

        // The menu does not overwrite a file it could not read.
        try "{".write(to: store.configURL, atomically: true, encoding: .utf8)
        var refused = false
        store.onError = { _ in refused = true }
        store.setKeepAwake(true)
        #expect(refused)
        #expect(try String(contentsOf: store.configURL, encoding: .utf8) == "{")
        store.onError = { Issue.record("\($0)") }

        try good.write(to: store.configURL)
        store.reload()
        #expect(store.configError == nil)
        await cleanUp()
    }

    @Test func handEditsAreAppliedAndLinkSurvivesSaving() async throws {
        let folder = try folder("a")
        let real = root.appending(path: "dotfiles/afkd.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: store.configURL, to: real)
        try FileManager.default.createSymbolicLink(at: store.configURL, withDestinationURL: real)

        store.start()
        var edited = store.config
        edited.folders = [folder]
        try edited.json().write(to: real)
        #expect(await wait(folder, .working))

        store.setKeepAwake(true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: store.configURL.path) == real.path)
        #expect(try Config(json: Data(contentsOf: real)).keepAwake)
        store.setKeepAwake(false)
        await cleanUp()
    }
}
