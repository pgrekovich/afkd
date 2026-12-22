import Foundation

/// Лог сервера, разрезанный на запуски по меткам обёртки из `LaunchJob`.
struct RunLog: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        let pid: Int32
        let started: Date
        let output: String
    }

    static let startMark = "=== rc-tray start "
    private static let installMark = "=== rc-tray installed ==="
    private static let readLimit = 256 * 1024
    private static let sizeLimit = 1024 * 1024

    /// Запуски после последней установки: ручной перезапуск сбоем не считается.
    let runs: [Run]

    init(_ text: String) {
        let current = text.range(of: Self.installMark, options: .backwards).map { text[$0.upperBound...] } ?? text[...]
        runs = current.components(separatedBy: Self.startMark).dropFirst().compactMap { chunk in
            let parts = chunk.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let numbers = parts[0].split(separator: " ")
            guard numbers.count >= 2, let pid = Int32(numbers[0]), let time = TimeInterval(numbers[1]) else { return nil }
            return Run(pid: pid, started: Date(timeIntervalSince1970: time), output: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    init(contentsOf url: URL) { self.init(Self.tail(of: url)) }

    static func tail(of url: URL) -> String {
        guard let file = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > readLimit ? size - UInt64(readLimit) : 0)
        return String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// Отмечает установку и подрезает разросшийся лог. Сервер в это время остановлен.
    static func beginInstall(at url: URL) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        var text = size > sizeLimit ? tail(of: url) : (try? String(contentsOf: url, encoding: .utf8)) ?? tail(of: url)
        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        try Data((text + installMark + "\n").utf8).write(to: url)
    }

    static func lastLine(_ output: String) -> String? {
        output.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { String($0.replacing(#/^\[[^\]]*\] /#, with: "")) }
    }
}
