#!/bin/bash
# Builds a signed and notarized RemoveMacAI.dmg.
#
#   tools/release-dmg.sh                 -> dist/RemoveMacAI-<version>.dmg
#   tools/release-dmg.sh --skip-notarize -> signed DMG only, for a quick check
#
# Needs, once per Mac:
#   1. A "Developer ID Application" certificate for the team in the login keychain.
#   2. Notary credentials saved in the keychain under the profile name below:
#        xcrun notarytool store-credentials removemacai-notary \
#          --apple-id <apple id> --team-id XKL8AFUP9Z
#      It asks for an app-specific password from account.apple.com.
#
# Override with TEAM_ID, SIGN_ID or NOTARY_PROFILE in the environment.
set -euo pipefail
cd "$(dirname "$0")/.."

team="${TEAM_ID:-XKL8AFUP9Z}"
profile="${NOTARY_PROFILE:-removemacai-notary}"
notarize=1
[ "${1:-}" = "--skip-notarize" ] && notarize=0

# The Developer ID Application identity for the team.
sign="${SIGN_ID:-$(security find-identity -v -p codesigning \
  | awk -F'"' -v t="($team)" '/Developer ID Application/ && index($2, t) { print $2; exit }')}"
if [ -z "$sign" ]; then
  echo "No \"Developer ID Application\" certificate for team $team in the keychain." >&2
  echo "Create one at developer.apple.com > Certificates, or in Xcode > Settings > Accounts." >&2
  exit 1
fi
echo "Signing as: $sign"

tools/build-app.sh
app=".build/RemoveMacAI.app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"

# Hardened runtime and a secure timestamp are required for notarization.
codesign --force --options runtime --timestamp --sign "$sign" "$app"
codesign --verify --strict --deep --verbose=2 "$app"

mkdir -p dist
dmg="dist/RemoveMacAI-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/RemoveMacAI.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "RemoveMacAI $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
codesign --force --timestamp --sign "$sign" "$dmg"

if [ "$notarize" = 1 ]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
fi

shasum -a 256 "$dmg" > "$dmg.sha256"
echo "$dmg"
