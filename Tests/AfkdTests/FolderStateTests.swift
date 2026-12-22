import Foundation
import Testing
@testable import Afkd

@Suite struct FolderStateTests {
    static let now = Date(timeIntervalSince1970: 1_000_000)

    /// Runs: how many seconds ago each started and what it printed. pid is its number from one.
    private func state(
        _ runs: [(ago: Int, output: String)], pid: Int32? = nil, loaded: Bool = true,
        edit: (inout FolderState.Facts) -> Void = { _ in }
    ) -> FolderState {
        let log = "=== afkd installed ===\n" + runs.enumerated().map { index, run in
            "=== afkd start \(index + 1) \(1_000_000 - run.ago)\n\(run.output)\n"
        }.joined()
        var facts = FolderState.Facts(
            status: .init(loaded: loaded, pid: pid), log: RunLog(log), now: Self.now)
        edit(&facts)
        return FolderState(facts, agent: ClaudeAgent())
    }

    @Test func normalLife() {
        #expect(state([(5, "Serving")], pid: 1) == .starting)
        #expect(state([(5, "Ready")], pid: 1) == .working)
        #expect(state([(100, "[t] something new")], pid: 1) == .unconfirmed("something new"))
        #expect(state([(40, "Ready")]) == .starting, "exited, launchd waits for ThrottleInterval")
        #expect(state([(40, "Ready")], loaded: false) == .stopped)
        #expect(state([(40, "Ready"), (2, "")], pid: 2) == .starting, "an earlier run's Ready does not count")
    }

    @Test func failing() {
        let crash = "boom"
        #expect(state([(90, crash), (60, crash)]) == .starting)
        #expect(state([(90, crash), (60, crash), (30, crash)]) == .failing("boom"))
        #expect(state([(900, crash), (800, crash), (30, crash)]) == .starting, "old failures are forgotten")
        #expect(state([(120, crash), (90, crash), (60, crash), (20, "Ready")], pid: 4) == .failing("Ready"))
        #expect(state([(200, crash), (170, crash), (140, crash), (90, "Ready")], pid: 4) == .working)
    }

    @Test func reasons() {
        #expect(state([(5, "Workspace not trusted")]) == .needsConfirmation)
        #expect(state([(5, "already served by a terminal")], pid: 1) == .occupied)
        #expect(state([(5, "Ready")], pid: 1) { $0.enabled = false } == .off)
        #expect(state([(5, "Ready")], pid: 1) { $0.exists = false } == .missing)
        #expect(state([(5, "Ready")], pid: 1) { $0.login = .needed("expired") } == .needsLogin("expired"))
        #expect(state([(90, ""), (60, ""), (30, "")]) { $0.online = false } == .offline)
    }

    @Test func manualRestartIsNotFailure() {
        let log = RunLog("=== afkd start 1 5\nboom\n=== afkd installed ===\n=== afkd start 2 9\nReady\n")
        #expect(log.runs.map(\.pid) == [2])
        #expect(log.runs.first?.output == "Ready\n")
    }
}
