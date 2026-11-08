#!/bin/zsh
# Build Midivisi.app into ./build
#   ./build.sh            build only
#   ./build.sh --install  build, copy to /Applications and relaunch
#
# Signing: uses $SIGN_IDENTITY, else the first line of ./signing.local,
# else ad-hoc ("-"). A stable identity keeps the Accessibility permission
# across rebuilds — see README.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Midivisi.app"
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" && -f signing.local ]]; then IDENTITY="$(head -n1 signing.local)"; fi
IDENTITY="${IDENTITY:--}"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -parse-as-library -swift-version 5 -O \
  -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/Midivisi"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force -s "$IDENTITY" "$APP"

if [[ "$IDENTITY" == "-" ]]; then
  echo "Built $APP (ad-hoc signed: Accessibility must be re-granted after every rebuild)"
else
  echo "Built $APP (signed with \"$IDENTITY\")"
fi

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app "Midivisi"' 2>/dev/null || true
  sleep 1
  pkill -x Midivisi 2>/dev/null || true
  rm -rf /Applications/Midivisi.app
  cp -R "$APP" /Applications/
  open /Applications/Midivisi.app
  echo "Installed to /Applications/Midivisi.app"
fi
