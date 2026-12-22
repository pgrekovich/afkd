cask "afkd" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/pgrekovich/afkd/releases/download/v#{version}/afkd-#{version}.dmg"
  name "afkd"
  desc "Menu bar app that keeps Claude Code reachable from your phone"
  homepage "https://github.com/pgrekovich/afkd"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "afkd.app"

  # The servers belong to launchd and must survive an upgrade, so only zap removes them.
  uninstall quit: "com.pgrekovich.afkd"

  zap launchctl: "com.pgrekovich.afkd.*",
      trash:     [
        "~/.config/afkd",
        "~/Library/LaunchAgents/com.pgrekovich.afkd.*.plist",
        "~/Library/Logs/afkd",
        "~/Library/Preferences/com.pgrekovich.afkd.plist",
      ]
end
