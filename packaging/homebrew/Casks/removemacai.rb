cask "removemacai" do
  version "1.10.0"
  sha256 "7852541406827ec1595b01791ff4d136db62dbc0d7ab49995a80fa520ec45928"

  url "https://github.com/MotoBwi/RemoveMacAI/releases/download/v#{version}/RemoveMacAI-#{version}.dmg"
  name "RemoveMacAI"
  desc "Turn off Apple Intelligence and delete its models"
  homepage "https://github.com/MotoBwi/RemoveMacAI"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "RemoveMacAI.app"
  binary "#{appdir}/RemoveMacAI.app/Contents/MacOS/RemoveMacAI", target: "removemacai"

  # The background jobs stay through upgrades. Only zap removes them.
  zap launchctl: [
        "io.github.motobwi.removemacai.clean",
        "io.github.motobwi.removemacai.updates",
        "io.github.motobwi.removemacai.watch",
      ],
      trash:     [
        "~/Library/Application Support/RemoveMacAI",
        "~/Library/LaunchAgents/io.github.motobwi.removemacai.clean.plist",
        "~/Library/LaunchAgents/io.github.motobwi.removemacai.updates.plist",
        "~/Library/LaunchAgents/io.github.motobwi.removemacai.watch.plist",
        "~/Library/Preferences/io.github.motobwi.removemacai.app.plist",
        "~/Library/Preferences/removemacai.plist",
      ]

  caveats <<~EOS
    Uninstalling does not undo the changes RemoveMacAI made. Undo them first:
      removemacai revert
  EOS
end
