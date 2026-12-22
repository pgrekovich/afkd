import Foundation

/// CLI, который можно держать доступным с телефона.
/// Всё, что зависит от конкретного CLI (команды, тексты вывода, проверка входа),
/// живёт в типах, реализующих эти протоколы. UI и код launchd о нём не знают.
protocol Agent: Sendable {
    var id: String { get }
    var name: String { get }
    /// Где CLI обычно лежит. Стабильные ссылки, а не путь к версии: переживают обновление.
    var usualPaths: [String] { get }
    var versionArguments: [String] { get }
    var loginArguments: [String] { get }
    var loginHint: String { get }
    func loginState(executable: String, environment: [String: String]) -> LoginState
}

extension Agent {
    /// Путь к CLI или nil, если он не установлен.
    func locate() -> String? {
        usualPaths.map { NSString(string: $0).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Агент без своего демона: по серверу на папку, супервизор launchd.
protocol FolderAgent: Agent {
    /// Команда сервера. Одна и та же для первого запуска в терминале и для launchd.
    func serverArguments(_ settings: FolderSettings) -> [String]
    /// Что ответить на вопросы CLI, показывается над терминалом первого запуска.
    var firstRunHint: String { get }
    /// Экран терминала первого запуска: все вопросы пройдены, сервер на связи.
    func isServing(screen: String) -> Bool
    /// Вывод одного запуска сервера под launchd (без терминала).
    func phase(log: String) -> ServerPhase
    /// Ссылка, по которой папка открывается в браузере и на телефоне.
    func link(log: String) -> URL?
}

/// Агент со своим демоном на всю машину: приложение только вызывает его команды.
protocol MachineAgent: Agent {
    var startArguments: [String] { get }
    var stopArguments: [String] { get }
    func isRunning(executable: String, environment: [String: String]) -> Bool
}

enum ServerPhase: Equatable {
    /// Готовности ещё не видно. Незнакомый вывод сюда же: ошибкой он не считается.
    case starting
    case ready
    /// CLI ждёт ответа человека: доверие папке или разовое согласие.
    case needsConfirmation
    /// В папке уже работает чужой сервер.
    case occupied
}

enum LoginState: Equatable, Sendable {
    case ok(plan: String, expires: Date?)
    case needed(String)
    case unknown

    var summary: String {
        switch self {
        case .ok(let plan, let expires):
            plan + (expires.map { ", до \($0.formatted(.iso8601.year().month().day()))" } ?? "")
        case .needed(let reason): reason
        case .unknown: "не проверен"
        }
    }
}

enum Agents {
    static let folder: [any FolderAgent] = [ClaudeAgent()]
    static let machine: [any MachineAgent] = []
    static var all: [any Agent] { folder + machine }
}
