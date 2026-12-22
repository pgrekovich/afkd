import Foundation

/// Источник правды: по нему генерируются все plist.
struct Config: Codable, Equatable {
    var folders: [Folder] = []
    /// Не давать маку заснуть, пока включена хотя бы одна папка.
    var keepAwake = false
    /// Пути к CLI, заданные вручную: id агента -> путь.
    var executables: [String: String] = [:]
}

struct Folder: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let agent: String
    var enabled = true
    var settings = FolderSettings()

    var id: String { "\(agent):\(path)" }
    var name: String { settings.name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : settings.name }

    /// Папка или одна из внешних лежит в git: только тогда возможны отдельные worktree.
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

    /// Имя на телефоне. Пустое: решает CLI.
    var name = ""
    /// Отдельный git worktree на каждую сессию.
    var separateWorktrees = false
    var permissions = Permissions.standard
}
