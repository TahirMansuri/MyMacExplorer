#!/bin/bash
# Builds MyMacExplorer and creates the installer MyMacExplorer.dmg.
# Nothing installed is touched until the build and the .dmg have both succeeded.
set -euo pipefail
cd "$(dirname "$0")"
ID="io.github.tahirmansuri.MyMacExplorer"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
APP="$STAGE/MyMacExplorer.app"

compile() {
  xcrun swiftc -O -swift-version 5 -suppress-warnings \
    -target "$1-apple-macos14.0" Sources/*.swift -o "$WORK/MyMacExplorer-$1"
}

echo "Building MyMacExplorer (this can take a few minutes)..."
NATIVE="$(uname -m)"
if ! compile "$NATIVE"; then
  echo
  echo "BUILD FAILED. Your installed MyMacExplorer was not changed."
  exit 1
fi
if [ "$NATIVE" = arm64 ]; then OTHER=x86_64; else OTHER=arm64; fi
if compile "$OTHER" 2>/dev/null; then
  lipo -create "$WORK/MyMacExplorer-$NATIVE" "$WORK/MyMacExplorer-$OTHER" -output "$WORK/MyMacExplorer"
else
  echo "Note: this copy will only run on $NATIVE Macs."
  cp "$WORK/MyMacExplorer-$NATIVE" "$WORK/MyMacExplorer"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/MyMacExplorer" "$APP/Contents/MacOS/MyMacExplorer"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>My Mac Explorer</string>
  <key>CFBundleExecutable</key><string>MyMacExplorer</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleDocumentTypes</key>
  <array><dict>
    <key>CFBundleTypeName</key><string>Folder</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.folder</string></array>
  </dict></array>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSAppleEventsUsageDescription</key><string>To ask Finder to empty the Trash.</string>
  <key>NSDesktopFolderUsageDescription</key><string>To show and manage the files on your Desktop.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>To show and manage the files in Documents.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>To show and manage the files in Downloads.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>To show and manage the files on this disk.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>To show and manage the files on this disk.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"

ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "MyMacExplorer" -srcfolder "$STAGE" -format UDZO -ov "$WORK/MyMacExplorer.dmg"
mv -f "$WORK/MyMacExplorer.dmg" MyMacExplorer.dmg

# On GitHub's build machine there is nothing installed to replace.
if [ -n "${GITHUB_ACTIONS:-}" ]; then exit 0; fi

if pgrep -x MyMacExplorer >/dev/null; then
  echo "My Mac Explorer is open. Quit it before you replace it."
fi
open MyMacExplorer.dmg
echo "Done. Installer: $PWD/MyMacExplorer.dmg"
echo "In the window that opened, drag MyMacExplorer onto Applications, then open it from there."
