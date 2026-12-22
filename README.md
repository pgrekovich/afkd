<p align="center"><img src="design/icon.png" width="128" height="128" alt=""></p>

<h1 align="center">afkd</h1>

<p align="center">
  Keeps Claude Code reachable from your phone.<br>
  Pick folders in the macOS menu bar, start sessions in them from anywhere.
</p>

<p align="center"><sub>macOS 14+ · Apple silicon · MIT · Unofficial, not affiliated with Anthropic</sub></p>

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

Claude Code installed and signed in with a claude.ai subscription. The interface is in Russian
for now.

## Build

Needs Xcode 16 or newer.

```sh
scripts/build-app.sh
ditto build/afkd.app /Applications/afkd.app
```

To remove it, choose "Убрать всё" (Remove everything) in the "Ещё" (More) menu: it stops the
servers and deletes their LaunchAgents, logs and settings. Then trash the app.

## How it works

- `Store` owns `~/Library/Application Support/afkd/config.json` and brings launchd in line with
  it. Every button is a config edit followed by `apply`.
- `LaunchJob` is one `~/Library/LaunchAgents/com.pgrekovich.afkd.*` plist. Stray plists with that prefix
  are removed.
- `RunLog` splits `~/Library/Logs/afkd/<label>.log` into runs. `FolderState` derives the state
  from it, `launchctl print` and the sign-in check.
- `TerminalWindow` shows the CLI when a person has to answer.

Everything specific to one CLI sits behind the `Agent` protocol in `Agent.swift`. Design notes, in
Russian: [SPEC.md](SPEC.md).

## Development

The icons come from `design/*.svg`: `swift scripts/make-icon.swift` renders the app icon, and
`Glyph.swift` draws the same shape in the menu bar.

```sh
swift test   # loads real LaunchAgents with a fake claude, then removes them
```

Release: `scripts/release.sh <version>` signs, notarizes and builds the disk image,
`scripts/release-notes.sh v<version>` writes the notes from commit subjects.

## License

[MIT](LICENSE). Claude and Claude Code are trademarks of Anthropic. This project is not made,
endorsed or supported by Anthropic.
