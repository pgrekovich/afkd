import Foundation
import Testing
@testable import Afkd

@Suite struct ClaudeAgentTests {
    let agent = ClaudeAgent()

    @Test func phases() {
        #expect(agent.phase(log: "[2026-12-22T09:35:59.796Z] Serving /x · Spawn mode: same-dir\n") == .starting)
        #expect(agent.phase(log: "[2026-12-22T09:35:59.796Z] Serving /x\n[2026-12-22T09:36:02.199Z] Ready\n") == .ready)
        #expect(agent.phase(log: "[2026-12-22T09:36:02.199Z] Connected · https://claude.ai/code/session_1") == .ready)
        #expect(agent.phase(log: "Error: Workspace not trusted. Please run `claude` in /x first") == .needsConfirmation)
        #expect(agent.phase(log: "Error: This folder is already served by a terminal `claude remote-control` on this device.") == .occupied)
    }

    @Test func terminalSaysConnectedInsteadOfReady() {
        #expect(!agent.isServing(screen: "·|· Connecting · Connected-app"))
        #expect(agent.isServing(screen: "Trust this folder? Yes\n·✔︎· Connected · sandbox\n"))
    }

    @Test func link() {
        let log = "Code anywhere with the Claude mobile app or https://claude.ai/code?environment=env_01MG\n"
        #expect(agent.link(log: log)?.absoluteString == "https://claude.ai/code?environment=env_01MG")
        #expect(agent.link(log: "Connected · https://claude.ai/code/session_1") == nil)
    }

    @Test func settingsBecomeFlags() {
        #expect(agent.serverArguments(FolderSettings()) == ["remote-control", "--spawn", "same-dir"])
        #expect(agent.serverArguments(FolderSettings(name: "Мой проект", separateWorktrees: true, permissions: .plan)) == [
            "remote-control", "--name", "Мой проект", "--remote-control-session-name-prefix", "Мой проект",
            "--spawn", "worktree", "--permission-mode", "plan",
        ])
    }

    @Test func login() throws {
        func state(_ json: String) -> LoginState {
            ClaudeAgent.loginState(json: json, now: Date(timeIntervalSince1970: 1_798_000_000))
        }
        let good = #"warning\n{"loggedIn": true, "authMethod": "claude.ai", "subscriptionType": "team", "loginExpiresAt": "2027-01-20T08:08:19.461Z"}"#
        guard case .ok("Team", let expires?) = state(good) else { Issue.record("\(state(good))"); return }
        #expect(expires.formatted(.iso8601.year().month().day()) == "2027-01-20")
        #expect(state(good.replacing("2027", with: "2026")) == .needed("the sign-in has expired"))
        #expect(state(#"{"loggedIn": true, "authMethod": "oauth_token"}"#) == .needed("a claude.ai sign-in is required"))
        #expect(state(#"{"loggedIn": false}"#) == .needed("not signed in"))
        #expect(state("command not found") == .unknown)
    }
}
