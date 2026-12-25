#!/bin/zsh
# Makes build/Next-Up-<version>.dmg: open it, drag the app to Applications, done.
set -e
here="${0:A:h}"
cd "$here/.."
"$here/build_app.sh" --universal
app="build/Next Up.app"
version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
# The layout of the window remembers where the image was made, so that must not be a folder with your name in it.
work=$(mktemp -d /private/tmp/next-up.XXXXXX)
disk="/Volumes/Next Up" draft=$work/draft.dmg out="build/Next-Up-$version.dmg"
[[ -e "$disk" ]] && { echo "Eject the disk called Next Up first."; rmdir $work; exit 1; }
rm -f "$out"
hdiutil create -quiet -size 24m -fs HFS+ -volname "Next Up" $draft
hdiutil attach -quiet -nobrowse -noautoopen $draft
trap 'hdiutil detach -quiet "$disk" 2>/dev/null || true; rm -rf $work' EXIT
ditto "$app" "$disk/Next Up.app"
ln -s /Applications "$disk/Applications"
cp "$here/release/If macOS stops it.txt" "$disk/"
swift "$here/release/window.swift" "$disk" "Next Up.app" "Applications" "If macOS stops it.txt"
rm -rf "$disk/.fseventsd"
if grep -rqai -e "$USER" -e "$HOME" "$disk/.DS_Store" "$disk/.background" "$disk/Next Up.app"; then echo "Your name is in the image."; exit 1; fi
sync
hdiutil detach -quiet "$disk"
hdiutil convert -quiet $draft -format ULFO -o "$out"
echo "Made $out, $(( $(stat -f %z "$out") / 1000 )) KB"
shasum -a 256 "$out"
