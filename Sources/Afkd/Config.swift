import Foundation

/// The source of truth: every plist is generated from it. People edit the file by hand and keep it
/// in dotfiles, so paths may start with `~`, defaults may be left out, and mistakes are reported.
struct Config: Equatable {
    var folders: [Folder] = []
    /// Keep the Mac awake while at least one folder is on.
    var keepAwake = false
    var launchAtLogin = false
    /// CLI paths set by hand: agent id -> path.
    var executables: [String: String] = [:]
}

struct Folder: Hashable, Identifiable, Sendable {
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

    /// The real path on disk: the CLI remembers trust by it.
    static func realPath(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.path
    }
}

struct FolderSettings: Hashable, Sendable {
    enum Permissions: String, CaseIterable, Sendable {
        case standard, acceptEdits, plan, auto
    }

    /// Name on the phone. Empty: the CLI decides.
    var name = ""
    /// A separate git worktree for each session.
    var separateWorktrees = false
    var permissions = Permissions.standard
}

struct ConfigError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// MARK: JSON

extension Config {
    init(json data: Data) throws {
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: data) } catch {
            let details = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            throw ConfigError("Not valid JSON. \(details ?? error.localizedDescription)")
        }
        var fields = try Fields(object, in: "the config")
        folders = try (fields.take("folders", as: [Any].self) ?? []).map(Folder.init(json:))
        keepAwake = try fields.take("keepAwake", as: Bool.self) ?? false
        launchAtLogin = try fields.take("launchAtLogin", as: Bool.self) ?? false
        executables = try (fields.take("executables", as: [String: String].self) ?? [:])
            .mapValues { ($0 as NSString).expandingTildeInPath }
        try fields.finish()
        var seen: Set<Folder.ID> = []
        for folder in folders where !seen.insert(folder.id).inserted {
            throw ConfigError("\(folder.path) is listed twice.")
        }
    }

    /// Defaults are left out and keys are sorted, so diffs stay small.
    func json() throws -> Data {
        var object: [String: Any] = [
            "folders": folders.map(\.json), "keepAwake": keepAwake, "launchAtLogin": launchAtLogin,
        ]
        if !executables.isEmpty {
            object["executables"] = executables.mapValues { ($0 as NSString).abbreviatingWithTildeInPath }
        }
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        // Foundation writes `"key" : value`, everyone else `"key": value`.
        let text = String(decoding: data, as: UTF8.self)
            .replacing(#/(?m)^(\s*"[^"\\]*") : /#) { "\($0.output.1): " }
        return Data((text + "\n").utf8)
    }
}

private extension Folder {
    init(json: Any) throws {
        var fields = try Fields(json, in: "a folder")
        guard let written = try fields.take("path", as: String.self) else { throw ConfigError("A folder has no \"path\".") }
        fields.place = written
        let expanded = (written as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            throw ConfigError("\"\(written)\" must be a full path or start with ~/.")
        }
        path = Self.realPath(URL(fileURLWithPath: expanded).standardizedFileURL)
        agent = try fields.take("agent", as: String.self) ?? Agents.folder[0].id
        guard Agents.folder.contains(where: { [agent] in $0.id == agent }) else {
            throw ConfigError("Unknown agent \"\(agent)\" in \(written).")
        }
        enabled = try fields.take("enabled", as: Bool.self) ?? true
        settings.name = try fields.take("name", as: String.self) ?? ""
        settings.separateWorktrees = try fields.take("separateWorktrees", as: Bool.self) ?? false
        if let value = try fields.take("permissions", as: String.self) {
            guard let permissions = FolderSettings.Permissions(rawValue: value) else {
                let known = FolderSettings.Permissions.allCases.map(\.rawValue).joined(separator: ", ")
                throw ConfigError("Unknown permissions \"\(value)\" in \(written). Use one of: \(known).")
            }
            settings.permissions = permissions
        }
        try fields.finish()
    }

    var json: [String: Any] {
        var object: [String: Any] = ["path": (path as NSString).abbreviatingWithTildeInPath]
        if agent != Agents.folder[0].id { object["agent"] = agent }
        if !enabled { object["enabled"] = false }
        if !settings.name.isEmpty { object["name"] = settings.name }
        if settings.separateWorktrees { object["separateWorktrees"] = true }
        if settings.permissions != .standard { object["permissions"] = settings.permissions.rawValue }
        return object
    }
}

/// Takes known keys out of a JSON object. What is left is a typo, and the app would erase it on save.
private struct Fields {
    private var values: [String: Any]
    var place: String

    init(_ json: Any, in place: String) throws {
        guard let values = json as? [String: Any] else { throw ConfigError("Expected an object { } for \(place).") }
        self.values = values
        self.place = place
    }

    mutating func take<T>(_ key: String, as type: T.Type) throws -> T? {
        guard let value = values.removeValue(forKey: key) else { return nil }
        // JSON numbers and booleans are both NSNumber: 1 must not pass for true.
        let isBoolean = CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
        guard let result = value as? T, (T.self == Bool.self) == isBoolean else {
            throw ConfigError("Wrong value for \"\(key)\" in \(place).")
        }
        return result
    }

    func finish() throws {
        if let key = values.keys.sorted().first { throw ConfigError("Unknown key \"\(key)\" in \(place).") }
    }
}
