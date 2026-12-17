# Reference template for Casks/catnotch.rb in thecharydev/homebrew-tap.
# The release workflow (.github/workflows/homebrew-tap.yml) updates version and sha256.
cask "catnotch" do
  version "VERSION"
  sha256 "SHA256"

  url "https://github.com/thecharydev/catnotch/releases/download/#{version}/CatNotch.dmg"
  name "CatNotch"
  desc "Notch-style bar for the top of your screen"
  homepage "https://github.com/thecharydev/catnotch"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "CatNotch.app"

  uninstall quit: "com.thecharydev.catnotch"

  zap trash: [
    "~/Library/Application Support/CatNotch",
    "~/Library/Caches/com.thecharydev.catnotch",
    "~/Library/HTTPStorages/com.thecharydev.catnotch",
    "~/Library/Preferences/com.thecharydev.catnotch.plist",
    "~/Library/Saved Application State/com.thecharydev.catnotch.savedState",
  ]

  caveats <<~EOS
    CatNotch is ad-hoc signed and not notarized. On first launch, macOS Gatekeeper may block it:
      1. Click "Done" (not "Move to Bin").
      2. Open System Settings -> Privacy & Security and click "Open Anyway".
  EOS
end
