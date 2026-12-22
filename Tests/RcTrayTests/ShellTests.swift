import Foundation
import Testing
@testable import RcTray

@Suite struct ShellTests {
    @Test func pathComesFromLoginShell() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "rc-tray-zsh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        // Шумный .zshrc с фоновым процессом: ни то ни другое мешать не должно.
        try "echo шум\nsleep 5 &\nexport PATH=/from/zshrc:$PATH\n"
            .write(to: home.appending(path: ".zshrc"), atomically: true, encoding: .utf8)
        setenv("ZDOTDIR", home.path, 1)
        defer { unsetenv("ZDOTDIR") }
        let started = Date()
        #expect(Shell.loginEnvironment()["PATH"]?.hasPrefix("/from/zshrc:") == true)
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test func hungCommandIsKilled() {
        let started = Date()
        #expect(Shell.run("/bin/sleep", ["30"], timeout: 1).status != 0)
        #expect(Date().timeIntervalSince(started) < 5)
    }
}
