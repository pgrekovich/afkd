import Foundation

enum FolderState: Equatable, Sendable {
    case working
    case starting
    case offline
    /// Процесс жив, но его вывод не узнан: возможно, сменился формат лога.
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

    /// Насколько плохо: значок в строке меню показывает худшее.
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
        case .working: "работает"
        case .starting: "запускается"
        case .offline: "нет сети"
        case .unconfirmed: "работает, но не подтверждено"
        case .off: "выключена"
        case .missing: "папка не найдена"
        case .needsConfirmation: "нужно подтверждение"
        case .occupied: "папка занята"
        case .failing: "сбоит"
        case .stopped: "остановлена"
        case .needsLogin: "нужен вход"
        }
    }

    /// Причина человеческими словами.
    var explanation: String? {
        switch self {
        case .working, .starting, .off: nil
        case .offline: "Сервер вернётся сам, когда появится сеть"
        case .unconfirmed(let line): line.map { "Последнее в логе: \($0)" } ?? "Сервер молчит"
        case .missing: "Папку переместили, или её диск не подключён"
        case .needsConfirmation: "Нужно один раз ответить на вопрос про эту папку"
        case .occupied: "В ней уже работает другой сервер, например в терминале. Остановите его"
        case .failing(let line): line ?? "Сервер завершается сразу после запуска"
        case .stopped: "Сервер выгружен из системы"
        case .needsLogin(let reason): "Причина: \(reason)"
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
