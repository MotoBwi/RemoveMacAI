cask "removemacai" do
  version "1.4.0"
  sha256 "6e6e8547afe25f3c98f4ce4918bce0bc94450f3956625a7482589bc56211779b"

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

  uninstall launchctl: [
    "io.github.motobwi.removemacai.clean",
    "io.github.motobwi.removemacai.updates",
    "io.github.motobwi.removemacai.watch",
  ]

  zap trash: [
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
