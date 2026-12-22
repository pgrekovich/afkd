import Foundation
import Testing
@testable import Afkd

@Suite struct ConfigTests {
    private func parse(_ text: String) throws -> Config { try Config(json: Data(text.utf8)) }

    private func message(_ text: String) -> String {
        do { _ = try parse(text); return "" } catch { return error.localizedDescription }
    }

    @Test func shortConfigGetsDefaults() throws {
        let config = try parse(#"{"folders": [{"path": "~/no-such-folder/"}]}"#)
        #expect(config.folders == [Folder(path: NSHomeDirectory() + "/no-such-folder", agent: "claude")])
        #expect(!config.keepAwake && !config.launchAtLogin && config.executables.isEmpty)
    }

    @Test func savedTextIsShortAndReadsBack() throws {
        var folder = Folder(path: NSHomeDirectory() + "/no-such-folder", agent: "claude")
        var config = Config(folders: [folder], launchAtLogin: true)
        #expect(String(decoding: try config.json(), as: UTF8.self) == """
        {
          "folders": [
            {
              "path": "~/no-such-folder"
            }
          ],
          "keepAwake": false,
          "launchAtLogin": true
        }

        """)
        folder.enabled = false
        folder.settings = FolderSettings(name: #"a" : b"#, separateWorktrees: true, permissions: .plan)
        config = Config(folders: [folder], keepAwake: true, executables: ["claude": "/opt/claude"])
        #expect(try Config(json: config.json()) == config)
    }

    @Test func mistakesAreExplained() {
        #expect(message("{,}").hasPrefix("Not valid JSON"))
        #expect(message("[]").contains("object"))
        #expect(message(#"{"keepAwke": true}"#) == #"Unknown key "keepAwke" in the config."#)
        #expect(message(#"{"keepAwake": 1}"#) == #"Wrong value for "keepAwake" in the config."#)
        #expect(message(#"{"folders": [{"name": "a"}]}"#).contains("path"))
        #expect(message(#"{"folders": [{"path": "notes"}]}"#).contains("full path"))
        #expect(message(#"{"folders": [{"path": "~/x", "nmae": "a"}]}"#) == #"Unknown key "nmae" in ~/x."#)
        #expect(message(#"{"folders": [{"path": "~/x", "permissions": "bypassPermissions"}]}"#).contains("acceptEdits"))
        #expect(message(#"{"folders": [{"path": "~/x", "agent": "codex"}]}"#).contains("codex"))
        #expect(message(#"{"folders": [{"path": "~/x"}, {"path": "~/x/"}]}"#).contains("twice"))
    }
}
