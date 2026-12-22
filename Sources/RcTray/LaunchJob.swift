import CryptoKit
import Foundation

/// Один LaunchAgent. Про конкретный CLI знает только команду.
struct LaunchJob: Sendable {
    let label: String
    let command: [String]
    var workingDirectory: String?
    var path = "/usr/bin:/bin:/usr/sbin:/sbin"

    private static let domain = "gui/\(getuid())"
    private static let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    static let plistDirectory = library.appending(path: "LaunchAgents")
    static let logDirectory = library.appending(path: "Logs/rc-tray")

    /// Метка папки: понятный слаг плюс хеш пути, чтобы одноимённые папки не столкнулись.
    static func label(prefix: String, folder: Folder) -> String {
        let name = URL(fileURLWithPath: folder.path).lastPathComponent.lowercased()
        let slug = name.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        let hash = SHA256.hash(data: Data(folder.path.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(prefix).\(folder.agent).\(slug)-\(hash)"
    }

    /// Метки всех plist с этим префиксом, в том числе забытых.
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
            // Обёртка пишет в лог pid и время запуска и заменяет себя сервером (exec),
            // чтобы `Ready` от прошлого запуска не принять за нынешний и считать сбои.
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

    /// plist на диске совпадает с нужным. PATH не сравнивается: он меняется сам по себе,
    /// и рвать из-за него живые сессии при запуске приложения нельзя.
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

    /// Пишет plist и (пере)запускает сервер.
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

    /// Останавливает сервер и дожидается его конца, plist остаётся.
    func unload() throws {
        guard status.loaded else { return }
        _ = Shell.run("/bin/launchctl", ["bootout", target])
        // bootout возвращается раньше, чем процесс завершился, а bootstrap в это время падает.
        let deadline = Date().addingTimeInterval(30)
        while status.loaded {
            guard Date() < deadline else { throw Failure(message: "\(label) не останавливается") }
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
    /// Для plist, про который известна только метка.
    init(label: String) { self.init(label: label, command: []) }
}
