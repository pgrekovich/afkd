import Foundation

struct ClaudeAgent: FolderAgent {
    let id = "claude"
    let name = "Claude Code"
    let usualPaths = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    let versionArguments = ["--version"]

    let loginArguments = ["auth", "login"]
    let loginHint = "Your browser will open: sign in to your Claude account. This window closes by itself."

    let firstRunHint = "Claude Code will ask whether you trust this folder. If you do, press the down arrow "
        + "to select \u{201C}Yes, I trust this folder\u{201D}, then Return. If it asks \u{201C}Enable Remote Control?\u{201D}, "
        + "answer y. The rest happens by itself."

    /// These flags may change between runs: the server still returns to its session.
    /// With `--no-create-session-in-dir` it does not recognize itself and says "already served".
    func serverArguments(_ settings: FolderSettings) -> [String] {
        var arguments = ["remote-control"]
        if !settings.name.isEmpty {
            arguments += ["--name", settings.name, "--remote-control-session-name-prefix", settings.name]
        }
        // Without the flag the CLI asks for the mode on the first run in a git folder.
        arguments += ["--spawn", settings.separateWorktrees ? "worktree" : "same-dir"]
        if settings.permissions != .standard {
            arguments += ["--permission-mode", settings.permissions.rawValue]
        }
        return arguments
    }

    /// In a terminal the CLI prints `·✔︎· Connected · <folder>` instead of `Ready`.
    func isServing(screen: String) -> Bool {
        screen.contains("Connected ·")
    }

    /// Lines look like `[2026-12-22T09:36:02.199Z] Ready`. When the server returns to an earlier
    /// session, it prints `Connected · <session link>` instead of `Ready`.
    func phase(log: String) -> ServerPhase {
        let ready = log.split(whereSeparator: \.isNewline).contains {
            $0.contains(#/^(\[[^\]]*\] )?(Ready|Connected ·)/#)
        }
        if ready { return .ready }
        if log.contains("Workspace not trusted") || log.contains("got no answer") { return .needsConfirmation }
        if log.contains("already served by") { return .occupied }
        return .starting
    }

    func link(log: String) -> URL? {
        log.matches(of: #/https://claude\.ai/code\?environment=[A-Za-z0-9_]+/#).last
            .flatMap { URL(string: String($0.output)) }
    }

    func loginState(executable: String, environment: [String: String]) -> LoginState {
        Self.loginState(json: Shell.run(executable, ["auth", "status"], environment: environment).output)
    }

    static func loginState(json: String, now: Date = Date()) -> LoginState {
        struct Status: Decodable {
            let loggedIn: Bool
            let authMethod: String?
            let subscriptionType: String?
            let loginExpiresAt: String?
        }
        // stderr is mixed into the output, so take only the object itself.
        guard let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}"), start < end,
              let status = try? JSONDecoder().decode(Status.self, from: Data(json[start...end].utf8))
        else { return .unknown }
        guard status.loggedIn else { return .needed("not signed in") }
        guard status.authMethod == "claude.ai" else { return .needed("a claude.ai sign-in is required") }
        let expires = status.loginExpiresAt.flatMap {
            try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: $0.contains(".")))
        }
        if let expires, expires <= now { return .needed("the sign-in has expired") }
        return .ok(plan: status.subscriptionType?.capitalized ?? "claude.ai", expires: expires)
    }
}
