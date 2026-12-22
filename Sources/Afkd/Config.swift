import Foundation

/// The source of truth: every plist is generated from it.
struct Config: Codable, Equatable {
    var folders: [Folder] = []
    /// Keep the Mac awake while at least one folder is on.
    var keepAwake = false
    /// CLI paths set by hand: agent id -> path.
    var executables: [String: String] = [:]
}

struct Folder: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let agent: String
    var enabled = true
    var settings = FolderSettings()

    var id: String { "\(agent):\(path)" }
    var name: String { settings.name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : settings.name }

    /// The folder or one of its parents is in git: only then are separate worktrees possible.
    var isInGit: Bool {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if FileManager.default.fileExists(atPath: url.appending(path: ".git").path) { return true }
            url.deleteLastPathComponent()
        }
        return false
    }
}

struct FolderSettings: Codable, Hashable, Sendable {
    enum Permissions: String, Codable, CaseIterable, Sendable {
        case standard, acceptEdits, plan, auto
    }

    /// Name on the phone. Empty: the CLI decides.
    var name = ""
    /// A separate git worktree for each session.
    var separateWorktrees = false
    var permissions = Permissions.standard
}
