#!/bin/zsh
# Makes build/Next Up.app. With --install it goes to ~/Applications instead, so there is only one copy to open.
set -e
cd "${0:A:h}/.."
# Without pipefail, grep finding the word "error" would count as success.
(set -o pipefail; swift build -c release --product NextUp 2>&1 | grep -E 'error|Build comp') || { echo "The build failed."; exit 1; }
app="build/Next Up.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/NextUp "$app/Contents/MacOS/Next Up"
# Names of functions are only for debugging. They are half of the file.
strip -x "$app/Contents/MacOS/Next Up"
[[ -f scripts/AppIcon.icns ]] && cp scripts/AppIcon.icns "$app/Contents/Resources/"
# MallocSpaceEfficient makes macOS take freed memory back. Without it, the app keeps nearly twice as much.
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.nextup.app</string>
<key>CFBundleName</key><string>Next Up</string>
<key>CFBundleExecutable</key><string>Next Up</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>1</string></dict>
<key>NSDesktopFolderUsageDescription</key><string>Your projects are on the Desktop. Next Up reads the STATE.md notes in them to show what is waiting for you. It changes nothing.</string>
</dict></plist>
PLIST
# A signing identity keeps the folder permission across rebuilds. Without one, macOS may ask again.
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app" 2>/dev/null
echo "Made $app"
if [[ "$1" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/"Next Up.app"
  mv "$app" ~/Applications/
  echo "Moved to ~/Applications"
fi
