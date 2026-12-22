import Foundation

enum Shell {
    struct Result: Sendable {
        let status: Int32
        let output: String
    }

    /// Runs a command and waits up to `timeout`. stderr is mixed into the output.
    /// Output goes to a file, not a pipe: a background process from .zshrc could hold a pipe forever.
    static func run(
        _ executable: String, _ arguments: [String],
        environment: [String: String]? = nil, timeout: TimeInterval = 20
    ) -> Result {
        let outputURL = FileManager.default.temporaryDirectory.appending(path: "afkd-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: outputURL) }
        guard let output = try? FileHandle(forWritingTo: outputURL) else {
            return Result(status: -1, output: "cannot access the temporary folder")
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

    /// A minimal environment with the login shell's PATH: without it sessions lack git, node, mise.
    static func loginEnvironment() -> [String: String] {
        let mark = "__AFKD__"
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
