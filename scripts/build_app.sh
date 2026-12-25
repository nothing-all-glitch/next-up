#!/bin/zsh
# Makes build/Next Up.app for this Mac. With --install it goes to ~/Applications instead, so there is only one copy to open.
# With --universal it runs on Macs with Apple silicon and with Intel.
set -e
cd "${0:A:h}/.."
version=1.0
# Without pipefail, grep finding the word "error" would count as success.
build() { (set -o pipefail; swift build -c release --product NextUp $@ 2>&1 | grep -E 'error|Build comp') || { echo "The build failed."; exit 1; } }
if [[ "$1" == "--universal" ]]; then
  # Each in its own folder, because they would overwrite each other.
  jobs=() made=()
  for cpu in arm64 x86_64; do build --triple $cpu-apple-macosx26.0 --scratch-path .build/$cpu & jobs+=($!); done
  for j in $jobs; do wait $j; done
  for cpu in arm64 x86_64; do made+=("$(swift build -c release --triple $cpu-apple-macosx26.0 --scratch-path .build/$cpu --show-bin-path)/NextUp"); done
else
  build
  made=(.build/release/NextUp)
fi
app="build/Next Up.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create $made -output "$app/Contents/MacOS/Next Up"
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
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>LSEnvironment</key><dict><key>MallocSpaceEfficient</key><string>1</string></dict>
<key>NSDesktopFolderUsageDescription</key><string>Next Up reads the STATE.md notes in your projects to show what is waiting for you. It changes nothing.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Next Up reads the STATE.md notes in your projects to show what is waiting for you. It changes nothing.</string>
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
