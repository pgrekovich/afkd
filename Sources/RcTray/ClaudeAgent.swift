import Foundation

struct ClaudeAgent: FolderAgent {
    let id = "claude"
    let name = "Claude Code"
    let usualPaths = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    let versionArguments = ["--version"]

    let loginArguments = ["auth", "login"]
    let loginHint = "Откроется браузер: войдите в свой аккаунт Claude. Окно закроется само."

    let firstRunHint = "Claude Code спросит, доверяете ли вы этой папке. Если да, нажмите стрелку вниз, "
        + "чтобы выбрать «Yes, I trust this folder», и Enter. Если спросит «Enable Remote Control?», "
        + "ответьте y. Дальше всё произойдёт само."

    /// Менять эти флаги между запусками можно, сервер вернётся к прежним сессиям.
    /// С `--no-create-session-in-dir` он себя не узнаёт и отвечает «already served».
    func serverArguments(_ settings: FolderSettings) -> [String] {
        var arguments = ["remote-control"]
        if !settings.name.isEmpty {
            arguments += ["--name", settings.name, "--remote-control-session-name-prefix", settings.name]
        }
        // Без флага CLI при первом запуске в git-папке спросил бы режим сам.
        arguments += ["--spawn", settings.separateWorktrees ? "worktree" : "same-dir"]
        if settings.permissions != .standard {
            arguments += ["--permission-mode", settings.permissions.rawValue]
        }
        return arguments
    }

    /// В терминале CLI не пишет `Ready`: вместо него строка `·✔︎· Connected · <папка>`.
    func isServing(screen: String) -> Bool {
        screen.contains("Connected ·")
    }

    /// Строки вида `[2026-12-22T09:36:02.199Z] Ready`. Если сервер вернулся к прежней
    /// сессии, вместо `Ready` он пишет `Connected · <ссылка на сессию>`.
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
        // stderr подмешан в вывод, поэтому берём только сам объект.
        guard let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}"), start < end,
              let status = try? JSONDecoder().decode(Status.self, from: Data(json[start...end].utf8))
        else { return .unknown }
        guard status.loggedIn else { return .needed("вход не выполнен") }
        guard status.authMethod == "claude.ai" else { return .needed("нужен вход через claude.ai") }
        let expires = status.loginExpiresAt.flatMap {
            try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: $0.contains(".")))
        }
        if let expires, expires <= now { return .needed("срок входа истёк") }
        return .ok(plan: status.subscriptionType?.capitalized ?? "claude.ai", expires: expires)
    }
}
