import Foundation

enum FolderState: Equatable, Sendable {
    case working
    case starting
    case offline
    /// The process is alive but its output is unknown: the log format may have changed.
    case unconfirmed(String?)
    case off
    case missing
    case needsConfirmation
    case occupied
    case failing(String?)
    case stopped
    case needsLogin(String)

    struct Facts: Sendable {
        var enabled = true
        var exists = true
        var online = true
        var status = LaunchJob.Status()
        var log = RunLog("")
        var login = LoginState.unknown
        var now = Date()
    }

    init(_ facts: Facts, agent: any FolderAgent) {
        guard facts.enabled else { self = .off; return }
        guard facts.exists else { self = .missing; return }
        if case .needed(let reason) = facts.login { self = .needsLogin(reason); return }

        let last = facts.log.runs.last
        let output = last?.output ?? ""
        let phase = agent.phase(log: output)
        let running = facts.status.pid != nil && facts.status.pid == last?.pid
        let uptime = last.map { facts.now.timeIntervalSince($0.started) } ?? 0
        let starts = facts.log.runs.filter { facts.now.timeIntervalSince($0.started) < 600 }.count
        let exits = running ? starts - 1 : starts

        switch phase {
        case .needsConfirmation: self = .needsConfirmation
        case .occupied: self = .occupied
        case .ready where running && (exits < 3 || uptime > 60): self = .working
        default:
            if !facts.online { self = .offline }
            else if exits >= 3 { self = .failing(RunLog.lastLine(output)) }
            else if running, phase == .starting, uptime > 60 { self = .unconfirmed(RunLog.lastLine(output)) }
            else { self = facts.status.loaded ? .starting : .stopped }
        }
    }

    /// How bad it is: the menu bar icon shows the worst one.
    enum Severity: Int, Comparable {
        case off, good, waiting, attention, bad
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var severity: Severity {
        switch self {
        case .off: .off
        case .working: .good
        case .starting, .offline: .waiting
        case .unconfirmed, .missing, .needsConfirmation: .attention
        case .occupied, .failing, .stopped, .needsLogin: .bad
        }
    }

    var title: String {
        switch self {
        case .working: "running"
        case .starting: "starting"
        case .offline: "offline"
        case .unconfirmed: "running, not confirmed"
        case .off: "off"
        case .missing: "folder not found"
        case .needsConfirmation: "needs your answer"
        case .occupied: "folder in use"
        case .failing: "failing"
        case .stopped: "stopped"
        case .needsLogin: "sign-in needed"
        }
    }

    /// The reason in plain words.
    var explanation: String? {
        switch self {
        case .working, .starting, .off: nil
        case .offline: "The server will be back when the network is"
        case .unconfirmed(let line): line.map { "Last log line: \($0)" } ?? "The server is silent"
        case .missing: "The folder was moved, or its disk is not connected"
        case .needsConfirmation: "Claude Code has a one-time question about this folder"
        case .occupied: "Another server already runs here, perhaps in a terminal. Stop it first"
        case .failing(let line): line ?? "The server exits right after it starts"
        case .stopped: "The server is not loaded"
        case .needsLogin(let reason): "Reason: \(reason)"
        }
    }

    enum Fix { case restart, firstRun, login }

    var fix: Fix? {
        switch self {
        case .needsConfirmation: .firstRun
        case .needsLogin: .login
        case .failing, .stopped, .occupied, .unconfirmed: .restart
        case .working, .starting, .offline, .off, .missing: nil
        }
    }
}
