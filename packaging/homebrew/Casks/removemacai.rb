cask "removemacai" do
  version "1.5.1"
  sha256 "38c72c380a69fdeae911b1a15807071ae71a84cb7a3ef57a4e6ac32ca9996b49"

  url "https://github.com/MotoBwi/RemoveMacAI/releases/download/v#{version}/RemoveMacAI-#{version}.dmg"
  name "RemoveMacAI"
  desc "Turn off Apple Intelligence and delete its models"
  homepage "https://github.com/MotoBwi/RemoveMacAI"

  livecheck do
    url :url
    strategy :github_latest
  end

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
