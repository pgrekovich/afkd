<p align="center"><img src="design/icon.png" width="128" height="128" alt=""></p>

<h1 align="center">afkd</h1>

<p align="center">
  Keeps Claude Code reachable from your phone.<br>
  Pick folders in the macOS menu bar, start sessions in them from anywhere.
</p>

<p align="center"><sub>macOS 14+ · Apple silicon · MIT · Unofficial, not affiliated with Anthropic</sub></p>

<p align="center"><img src="design/menu.png" width="489" alt="The afkd menu: three folders with their states, and the actions for one of them"></p>

## Why

`claude remote-control` lets the Claude app on your phone start sessions on your Mac, but it
lives in a terminal: close the window and it is gone, lose the network for ten minutes and it
exits. The fix is a hand-written LaunchAgent per folder. afkd writes those for you and shows
whether they work. The name is AFK plus the `d` of a Unix daemon.

- **Keeps running.** launchd runs the servers, so they outlive the app, come back after a crash and start at login.
- **Says what is wrong.** Each folder has a state, a reason and one button that fixes it.
- **Never answers for you.** Folder trust and sign-in are asked by Claude Code itself, in a small
  terminal window. afkd does not touch `~/.claude.json`.
- **Quiet.** No telemetry, no listening ports, no stored tokens.

> Adding a folder means anyone signed in to your Claude account can run commands in it on this Mac.

## Requirements

Claude Code installed and signed in with a claude.ai subscription.

## Install

```sh
brew install --cask pgrekovich/tap/afkd
```

Or download the DMG from the [latest release](../../releases/latest) and drag afkd into
Applications. Releases are signed with a Developer ID and notarized by Apple.

`brew upgrade` leaves the servers running. `brew uninstall` does too: add `--zap` to remove them
together with the config and logs, or use More > Remove Everything first.

Click the menu bar icon, choose Add Folder and answer Claude Code's question about trust. That
is it: the folder is now in the Claude app on your phone.

## Config

Everything lives in `~/.config/afkd/config.json`. The menu writes it, and you can edit it by hand
(More > Edit Config): changes apply within seconds.

```json
{
  "folders": [
    { "path": "~/notes" },
    { "path": "~/Projects/website", "name": "Website", "permissions": "acceptEdits", "separateWorktrees": true },
    { "path": "~/Projects/old", "enabled": false }
  ],
  "keepAwake": false,
  "launchAtLogin": true,
  "executables": { "claude": "~/.local/bin/claude" }
}
```

- `path` is the only required key. `permissions` is `standard`, `acceptEdits`, `plan` or `auto`.
- Changing a folder restarts its server. A new folder may first need an answer about trust: its dot
  turns yellow, and the menu has the button.
- A mistake never stops your servers. The menu says what is wrong, and the last good config stays
  in force until you fix it.
- To keep it in dotfiles, make the file a symlink. The menu writes through the link and leaves it
  in place.

## Build

Needs Xcode 16 or newer.

```sh
scripts/build-app.sh
ditto build/afkd.app /Applications/afkd.app
```

To remove it, choose More > Remove Everything in the menu: it stops the
servers and deletes their LaunchAgents, logs and settings. Then trash the app.

## How it works

- `Store` owns the config file and brings launchd in line with it. Every button is a config edit
  followed by `apply`.
- `LaunchJob` is one `~/Library/LaunchAgents/com.pgrekovich.afkd.*` plist. Stray plists with that prefix
  are removed.
- `RunLog` splits `~/Library/Logs/afkd/<label>.log` into runs. `FolderState` derives the state
  from it, `launchctl print` and the sign-in check.
- `TerminalWindow` shows the CLI when a person has to answer.

Everything specific to one CLI sits behind the `Agent` protocol in `Agent.swift`. Rules
for changes and what we learned about the CLI: [AGENTS.md](AGENTS.md).

## Development

The icons come from `design/*.svg`: `swift scripts/make-icon.swift` renders the app icon, and
`Glyph.swift` draws the same shape in the menu bar.

```sh
swift test   # loads real LaunchAgents with a fake claude, then removes them
```

Releases: push a tag, CI does the rest (tests, signing, notarization, disk image, notes from
commit subjects).

```sh
git tag v1.0.0 && git push origin v1.0.0
```

## License

[MIT](LICENSE). Claude and Claude Code are trademarks of Anthropic. This project is not made,
endorsed or supported by Anthropic.
