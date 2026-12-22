import Foundation

/// A CLI that can be kept reachable from a phone.
/// Everything specific to one CLI (commands, output, sign-in check) lives in the types
/// that implement these protocols. The UI and the launchd code know nothing about it.
protocol Agent: Sendable {
    var id: String { get }
    var name: String { get }
    /// Where the CLI usually is. Stable links, not versioned paths, so they survive updates.
    var usualPaths: [String] { get }
    var versionArguments: [String] { get }
    var loginArguments: [String] { get }
    var loginHint: String { get }
    func loginState(executable: String, environment: [String: String]) -> LoginState
}

extension Agent {
    /// Path to the CLI, or nil if it is not installed.
    func locate() -> String? {
        usualPaths.map { NSString(string: $0).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// An agent without its own daemon: one server per folder, supervised by launchd.
protocol FolderAgent: Agent {
    /// The server command, the same for the first run in a terminal and for launchd.
    func serverArguments(_ settings: FolderSettings) -> [String]
    /// How to answer the CLI's questions, shown above the first-run terminal.
    var firstRunHint: String { get }
    /// First-run terminal screen: every question is answered and the server is connected.
    func isServing(screen: String) -> Bool
    /// Output of one server run under launchd (no terminal).
    func phase(log: String) -> ServerPhase
    /// Link that opens the folder in a browser and on the phone.
    func link(log: String) -> URL?
}

/// An agent with its own machine-wide daemon: the app only calls its commands.
protocol MachineAgent: Agent {
    var startArguments: [String] { get }
    var stopArguments: [String] { get }
    func isRunning(executable: String, environment: [String: String]) -> Bool
}

enum ServerPhase: Equatable {
    /// Not ready yet. Unknown output lands here too: it is not treated as an error.
    case starting
    case ready
    /// The CLI waits for a person: folder trust or one-time consent.
    case needsConfirmation
    /// Another server already runs in this folder.
    case occupied
}

enum LoginState: Equatable, Sendable {
    case ok(plan: String, expires: Date?)
    case needed(String)
    case unknown

    var summary: String {
        switch self {
        case .ok(let plan, let expires):
            plan + (expires.map { ", until \($0.formatted(.iso8601.year().month().day()))" } ?? "")
        case .needed(let reason): reason
        case .unknown: "not checked"
        }
    }
}

enum Agents {
    static let folder: [any FolderAgent] = [ClaudeAgent()]
    static let machine: [any MachineAgent] = []
    static var all: [any Agent] { folder + machine }
}
