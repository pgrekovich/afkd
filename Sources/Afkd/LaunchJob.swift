import CryptoKit
import Foundation

/// One LaunchAgent. All it knows about a CLI is the command.
struct LaunchJob: Sendable {
    let label: String
    let command: [String]
    var workingDirectory: String?
    var path = "/usr/bin:/bin:/usr/sbin:/sbin"

    private static let domain = "gui/\(getuid())"
    private static let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    static let plistDirectory = library.appending(path: "LaunchAgents")
    static let logDirectory = library.appending(path: "Logs/afkd")

    /// Folder label: a readable slug plus a path hash, so folders with the same name don't collide.
    static func label(prefix: String, folder: Folder) -> String {
        let name = URL(fileURLWithPath: folder.path).lastPathComponent.lowercased()
        let slug = name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        let hash = SHA256.hash(data: Data(folder.path.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(prefix).\(folder.agent).\(slug)-\(hash)"
    }

    /// Labels of all plists with this prefix, stray ones included.
    static func installedLabels(prefix: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: plistDirectory.path)) ?? []
        return files.filter { $0.hasPrefix(prefix + ".") && $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) }
    }

    var plistURL: URL { Self.plistDirectory.appending(path: "\(label).plist") }
    var logURL: URL { Self.logDirectory.appending(path: "\(label).log") }
    private var target: String { "\(Self.domain)/\(label)" }

    var plist: [String: Any] {
        var plist: [String: Any] = [
            "Label": label,
            // The wrapper logs its pid and start time and replaces itself with the server (exec),
            // so an earlier run's `Ready` is not taken for this one, and failures can be counted.
            "ProgramArguments": [
                "/bin/sh", "-c", "echo \"\(RunLog.startMark)$$ $(date +%s)\"; exec \"$0\" \"$@\"",
            ] + command,
            "EnvironmentVariables": ["PATH": path],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ThrottleInterval": 30,
            "StandardOutPath": logURL.path,
            "StandardErrorPath": logURL.path,
        ]
        plist["WorkingDirectory"] = workingDirectory
        return plist
    }

    /// The plist on disk matches the wanted one. PATH is ignored: it changes on its own,
    /// and that must not cut live sessions when the app starts.
    var isUpToDate: Bool {
        guard let data = try? Data(contentsOf: plistURL),
              var current = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return false }
        var wanted = plist
        current["EnvironmentVariables"] = nil
        wanted["EnvironmentVariables"] = nil
        return NSDictionary(dictionary: current).isEqual(to: wanted)
    }

    struct Status: Equatable, Sendable {
        var loaded = false
        var pid: Int32?
    }

    var status: Status {
        let result = Shell.run("/bin/launchctl", ["print", target])
        return result.status == 0 ? Status(loaded: true, pid: Self.pid(printOutput: result.output)) : Status()
    }

    static func pid(printOutput: String) -> Int32? {
        printOutput.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("pid = ") }
            .flatMap { Int32($0.dropFirst(6)) }
    }

    /// Writes the plist and (re)starts the server.
    func install() throws {
        try unload()
        for url in [Self.logDirectory, Self.plistDirectory] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try RunLog.beginInstall(at: logURL)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: plistURL, options: .atomic)
        try load()
    }

    func load() throws {
        let result = Shell.run("/bin/launchctl", ["bootstrap", Self.domain, plistURL.path])
        guard result.status == 0 else { throw Failure(message: "launchctl bootstrap: \(result.output)") }
    }

    /// Stops the server and waits for it to end, the plist stays.
    func unload() throws {
        guard status.loaded else { return }
        _ = Shell.run("/bin/launchctl", ["bootout", target])
        // bootout returns before the process has ended, and bootstrap fails until then.
        let deadline = Date().addingTimeInterval(30)
        while status.loaded {
            guard Date() < deadline else { throw Failure(message: "\(label) does not stop") }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    func uninstall() throws {
        try unload()
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }
}

extension LaunchJob {
    /// For a plist known only by its label.
    init(label: String) { self.init(label: label, command: []) }
}
