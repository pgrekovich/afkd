import Foundation

enum Shell {
    struct Result: Sendable {
        let status: Int32
        let output: String
    }

    /// Запускает команду и ждёт её не дольше `timeout`. stderr подмешан в вывод.
    /// Вывод идёт в файл, а не в pipe: фоновый процесс из .zshrc мог бы держать pipe вечно.
    static func run(
        _ executable: String, _ arguments: [String],
        environment: [String: String]? = nil, timeout: TimeInterval = 20
    ) -> Result {
        let outputURL = FileManager.default.temporaryDirectory.appending(path: "rc-tray-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: outputURL) }
        guard let output = try? FileHandle(forWritingTo: outputURL) else {
            return Result(status: -1, output: "нет доступа к временной папке")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch {
            return Result(status: -1, output: error.localizedDescription)
        }
        let killer = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        let data = (try? Data(contentsOf: outputURL)) ?? Data()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Минимальное окружение с PATH логин-шелла: без него в сессиях не будет git, node, mise.
    static func loginEnvironment() -> [String: String] {
        let mark = "__RC_TRAY__"
        let output = run("/bin/zsh", ["-lic", "print -rn -- \"\(mark)${PATH}\(mark)\""]).output
        let parts = output.components(separatedBy: mark)
        let own = ProcessInfo.processInfo.environment
        var environment = ["PATH": parts.count >= 3 ? parts[1] : "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG"] { environment[key] = own[key] }
        return environment
    }
}

struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
