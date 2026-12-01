#!/bin/bash
# Builds "Video Downloader.app" from VideoDownloader.swift.
#   bash build-app.sh <output-dir>     (default: ./build)
set -e
here="$(cd "$(dirname "$0")" && pwd)"
outdir="${1:-$here/build}"
app="$outdir/Video Downloader.app"
work="$(mktemp -d -t vdbuild)"
trap 'rm -rf "$work"' EXIT

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

echo "• Compiling…"
swiftc -swift-version 5 -O -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  "$here"/Sources/*.swift -o "$app/Contents/MacOS/VideoDownloader"

echo "• Drawing the icon…"
swift "$here/tools/make-icon.swift" "$work/icon.png"
mkdir -p "$work/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$work/icon.png" --out "$work/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$work/icon.png" --out "$work/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

cp "$here/../ytdl" "$app/Contents/Resources/ytdl"
chmod 755 "$app/Contents/Resources/ytdl"

cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Video Downloader</string>
  <key>CFBundleDisplayName</key><string>Video Downloader</string>
  <key>CFBundleIdentifier</key><string>local.ytdl.VideoDownloader</string>
  <key>CFBundleExecutable</key><string>VideoDownloader</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --deep -s - "$app" 2>/dev/null
echo "• Built: $app"
