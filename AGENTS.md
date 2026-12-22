# Working on afkd

afkd is a macOS menu bar app that keeps `claude remote-control` running for chosen folders, so
Claude Code sessions can be started from a phone. The [README](README.md) describes how the code
is laid out. `CLAUDE.md` is a symlink to this file; edit `AGENTS.md`.

## Product constraints

- launchd supervises the servers, the app is only a remote control for it. Servers must survive
  quitting, crashing and updating the app. Starting the app must not restart a healthy server.
- `~/.config/afkd/config.json` is the source of truth. Plists are generated from it and never
  edited by hand. People edit the config and keep it in dotfiles: write through symlinks, reject
  unknown keys, and never treat a broken or missing file as an empty one.
- Never answer for the user. Folder trust and sign-in are asked by the CLI in a visible terminal.
  Do not write `hasTrustDialogAccepted` or anything else to `~/.claude.json`.
- Everything must be fixable by someone who has never opened a terminal: each bad state gives a
  reason in plain words and one button that fixes it.
- Unknown CLI output is not an error. The log format is not a promise, so show "not confirmed"
  and the last line instead of a failure.
- No telemetry, listening ports, stored tokens or reading of Claude credentials. Diagnostics must
  not contain the email or organization. `bypassPermissions` is not offered in the interface.
- Stay small. No phone client, protocol, session management, Linux or Windows. Anthropic may ship
  this natively, and then afkd should be easy to throw away.

## What we know about the CLI

None of this is documented as stable. Checked with Claude Code 2.1.352, recheck when it changes.

- One server serves one folder. A second one in the same folder is refused.
- Without a terminal the server cannot ask questions and exits: `Workspace not trusted` (code 1),
  or `got no answer` for the one-time `Enable Remote Control? (y/n)`. Trust for the home folder
  itself is never remembered.
- In a git folder the first run also asks for the spawn mode, so `--spawn` is always passed.
- `Ready` is not reliable. A terminal shows `·✔︎· Connected · <folder>`, and a server returning to
  its session logs `Connected · <link>`.
- After about 10 minutes without network the server exits. launchd starts it again.
- A restart, even after `kill -9`, returns to the same environment and first session within
  seconds. A second session in the same folder did not come back in the one case we saw.
- `--name`, `--remote-control-session-name-prefix`, `--permission-mode` and `--spawn` may change
  between runs. `--no-create-session-in-dir` may not be used: the server then answers
  `already served` to itself.
- Remote Control needs a claude.ai sign-in. A `claude setup-token` token does not work.

## Other agents

A folder agent (`FolderAgent`) has no daemon of its own, so launchd runs its servers. A machine
agent (`MachineAgent`) is for CLIs that can run as a daemon themselves, such as Codex or
Antigravity: afkd would only call their start, stop and status commands. None is implemented.
Add one as a new type in `Agents.machine`; the launchd and folder code should not change.

## Changes and validation

Reply in the language the contributor uses. Keep code, comments, documentation and UI copy in
English. Use conventional commits (release notes are built from them), no AI co-author trailers
and no em dash characters.

```sh
swift test
scripts/build-app.sh
```

The tests load real LaunchAgents under their own label prefix with a fake `claude`; they must
never touch the user's servers. First run, sign-in, focus and the menu are not covered: check
those by hand in the built app.
