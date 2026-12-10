#!/usr/bin/env bash
# Builds "Nextcloud Holder.app" into build/ and signs it ad hoc (no developer account, no notarisation).
# Usage: scripts/build-app.sh [--install]   (--install copies the app to ~/Applications)
set -euo pipefail
cd "$(dirname "$0")/.."

name="Nextcloud Holder"
version="$(cat VERSION)"
app="build/$name.app"

swift build -c release --product NextcloudHolder
bin="$(swift build -c release --show-bin-path)/NextcloudHolder"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/NextcloudHolder"
sed "s/__VERSION__/$version/g" Resources/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" >/dev/null
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "built $app ($version)"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$name.app"
  cp -R "$app" "$HOME/Applications/"
  echo "installed $HOME/Applications/$name.app"
fi
