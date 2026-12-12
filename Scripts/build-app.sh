#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build "$@"
binary_dir=$(swift build "$@" --show-bin-path)
app="$PWD/.build/OpenFrameSync.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
rm -f "$app/Contents/Resources/CableLoop.png" # Removed in 0.7.3; clean older local builds.
cp Assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$binary_dir/OpenFrameSync" "$app/Contents/MacOS/OpenFrameSync"
cp "$binary_dir/PexarPTP" "$app/Contents/MacOS/PexarPTP"
codesign --force --sign - "$app/Contents/MacOS/PexarPTP"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>OpenFrameSync</string>
    <key>CFBundleIdentifier</key><string>org.openframesync.prototype</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleName</key><string>OpenFrameSync</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>13</string>
    <key>CFBundleShortVersionString</key><string>0.7.4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$app"
printf '%s\n' "$app"
