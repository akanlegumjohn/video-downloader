#!/bin/bash
# Builds "Video Downloader.app" from the Swift sources in app/Sources.
#
#   bash app/build-app.sh [output-dir]          (default: app/build)
#
# Environment:
#   ARCHS="arm64 x86_64"   build a universal app (default: this Mac's architecture only)
#   VERSION=1.2.0          version shown in Finder / About (default: 1.0.0)
set -e
here="$(cd "$(dirname "$0")" && pwd)"
outdir="${1:-$here/build}"

APP_NAME="Video Downloader"
EXECUTABLE="VideoDownloader"
BUNDLE_ID="local.ytdl.VideoDownloader"
VERSION="${VERSION:-1.0.0}"
ARCHS="${ARCHS:-$(uname -m)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(echo "$VERSION" | tr -cd '0-9')}"

app="$outdir/$APP_NAME.app"
work="$(mktemp -d -t vdbuild)"
trap 'rm -rf "$work"' EXIT

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

slices=()
for arch in $ARCHS; do
  echo "• Compiling for $arch…"
  swiftc -swift-version 5 -O -parse-as-library \
    -target "$arch-apple-macos13.0" \
    "$here"/Sources/*.swift -o "$work/$EXECUTABLE-$arch"
  slices+=("$work/$EXECUTABLE-$arch")
done
if [ ${#slices[@]} -gt 1 ]; then
  lipo -create "${slices[@]}" -output "$app/Contents/MacOS/$EXECUTABLE"
else
  cp "${slices[0]}" "$app/Contents/MacOS/$EXECUTABLE"
fi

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

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER:-1}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --deep -s - "$app" 2>/dev/null
echo "• Built: $app ($VERSION, $(lipo -archs "$app/Contents/MacOS/$EXECUTABLE"))"
