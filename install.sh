#!/bin/bash
# Installs the `ytdl` command and the "Video Downloader" app.
#   Install:    bash install.sh
#   Uninstall:  bash install.sh --uninstall

here="$(cd "$(dirname "$0")" && pwd)"
bin="$HOME/.local/bin"
app="$HOME/Applications/Video Downloader.app"
cfg="$HOME/.config/ytdl/config"

if [ "${1:-}" = "--uninstall" ]; then
  rm -f "$bin/ytdl"
  rm -rf "$app"
  echo "Removed ytdl and Video Downloader.app."
  echo "Left in place: your settings ($cfg) and the PATH line in ~/.zshrc."
  exit 0
fi

set -e

# 1. The command
mkdir -p "$bin"
install -m 755 "$here/ytdl" "$bin/ytdl"
echo "✓ Installed the ytdl command to $bin/ytdl"

# 2. Make sure `ytdl` can be typed from any Terminal window
case ":$PATH:" in
  *":$bin:"*) ;;
  *)
    if ! grep -qs 'Added by ytdl installer' "$HOME/.zshrc"; then
      printf '\n# Added by ytdl installer\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.zshrc"
      echo "✓ Added $bin to your PATH in ~/.zshrc"
    fi ;;
esac

# 3. Settings file (kept if it already exists)
if [ ! -f "$cfg" ]; then
  mkdir -p "$(dirname "$cfg")"
  cat > "$cfg" <<'EOF'
# ytdl settings — edit and save; used every time you run ytdl.
BROWSER="chrome"              # chrome, firefox, safari, brave, edge, arc… or "none"
DOWNLOAD_DIR="$HOME/Downloads"
QUALITY="720"                 # 360, 480, 720, 1080, 1440, 2160 or "best"
EOF
  echo "✓ Created settings file $cfg"
fi

# 4. The double-click app
mkdir -p "$HOME/Applications"
rm -rf "$app"
if command -v swiftc >/dev/null 2>&1 && bash "$here/app/build-app.sh" "$HOME/Applications" >/dev/null; then
  :   # colourful native app (runs downloads in its own window)
else
  echo "  (Swift isn't available — building the simple Terminal-based app instead)"
  osacompile -o "$app" "$here/legacy/Video Downloader.applescript" 2>&1 | grep -v "replacing existing signature" || true
  [ -d "$app" ] || { echo "Couldn't build the app."; exit 1; }
  icon="/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/DownloadsFolder.icns"
  if [ -f "$icon" ]; then
    cp "$icon" "$app/Contents/Resources/applet.icns"
    codesign --force --deep -s - "$app" 2>/dev/null || true
  fi
fi
touch "$app"
echo "✓ Created the app: $app"

# 5. Tools it needs (yt-dlp, ffmpeg, deno)
"$bin/ytdl" --check

echo
echo "All done. Open a new Terminal window and try:  ytdl --help"
echo "Or open \"Video Downloader\" from ~/Applications (Spotlight: ⌘Space → Video Downloader)."
echo "First time: the app shows a one-time Full Disk Access setup so it can use your browser's sign-in."
