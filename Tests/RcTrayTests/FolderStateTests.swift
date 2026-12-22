import Foundation
import Testing
@testable import RcTray

@Suite struct FolderStateTests {
    static let now = Date(timeIntervalSince1970: 1_000_000)

    /// Запуски: сколько секунд назад начался и что вывел. pid это порядковый номер с единицы.
    private func state(
        _ runs: [(ago: Int, output: String)], pid: Int32? = nil, loaded: Bool = true,
        edit: (inout FolderState.Facts) -> Void = { _ in }
    ) -> FolderState {
        let log = "=== rc-tray installed ===\n" + runs.enumerated().map { index, run in
            "=== rc-tray start \(index + 1) \(1_000_000 - run.ago)\n\(run.output)\n"
        }.joined()
        var facts = FolderState.Facts(
            status: .init(loaded: loaded, pid: pid), log: RunLog(log), now: Self.now)
        edit(&facts)
        return FolderState(facts, agent: ClaudeAgent())
    }

    @Test func normalLife() {
        #expect(state([(5, "Serving")], pid: 1) == .starting)
        #expect(state([(5, "Ready")], pid: 1) == .working)
        #expect(state([(100, "[t] что-то новое")], pid: 1) == .unconfirmed("что-то новое"))
        #expect(state([(40, "Ready")]) == .starting, "упал, launchd ждёт ThrottleInterval")
        #expect(state([(40, "Ready")], loaded: false) == .stopped)
        #expect(state([(40, "Ready"), (2, "")], pid: 2) == .starting, "Ready прошлого запуска не считается")
    }

    @Test func failing() {
        let crash = "boom"
        #expect(state([(90, crash), (60, crash)]) == .starting)
        #expect(state([(90, crash), (60, crash), (30, crash)]) == .failing("boom"))
        #expect(state([(900, crash), (800, crash), (30, crash)]) == .starting, "старые сбои забываются")
        #expect(state([(120, crash), (90, crash), (60, crash), (20, "Ready")], pid: 4) == .failing("Ready"))
        #expect(state([(200, crash), (170, crash), (140, crash), (90, "Ready")], pid: 4) == .working)
    }

    @Test func reasons() {
        #expect(state([(5, "Workspace not trusted")]) == .needsConfirmation)
        #expect(state([(5, "already served by a terminal")], pid: 1) == .occupied)
        #expect(state([(5, "Ready")], pid: 1) { $0.enabled = false } == .off)
        #expect(state([(5, "Ready")], pid: 1) { $0.exists = false } == .missing)
        #expect(state([(5, "Ready")], pid: 1) { $0.login = .needed("срок") } == .needsLogin("срок"))
        #expect(state([(90, ""), (60, ""), (30, "")]) { $0.online = false } == .offline)
    }

    @Test func manualRestartIsNotFailure() {
        let log = RunLog("=== rc-tray start 1 5\nboom\n=== rc-tray installed ===\n=== rc-tray start 2 9\nReady\n")
        #expect(log.runs.map(\.pid) == [2])
        #expect(log.runs.first?.output == "Ready\n")
    }
}
