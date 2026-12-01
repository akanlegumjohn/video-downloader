<p align="center">
  <img src="docs/icon.png" width="128" alt="Video Downloader icon">
</p>

<h1 align="center">Video Downloader</h1>

<p align="center">
  A native macOS app for saving videos and audio from YouTube and 1,000+ other sites.<br>
  Built with SwiftUI on top of <a href="https://github.com/yt-dlp/yt-dlp">yt-dlp</a>.
</p>

<p align="center">
  <a href="https://github.com/akanlegumjohn/video-downloader/releases/latest"><b>⬇ Download the latest version</b></a>
</p>

---

## Features

- **Library with a sidebar:** All Downloads, In Progress, Videos, Audio and Failed (⌘1–⌘5).
- **Preview before you download:** paste a link to see the thumbnail, title, channel, length, and the real file size for every quality.
- **Download queue:** add as many links as you like, with 1–4 running at once. Each download can be stopped and resumed where it left off.
- **Video or audio only:** choose the quality from 144p to 4K, or save just the sound.
- **Picks up copied links:** copy a video link anywhere and it's ready in the app.
- **Menu bar icon:** shows overall progress and the active downloads, and keeps downloading after you close the window.
- **Notifications** when a download finishes, with *Play* and *Show in Finder* buttons.
- **Sign-in only when needed:** every download is tried without a sign-in first. If a site insists (for example, YouTube's "confirm you're not a bot" check), the app retries using your browser's sign-in.
- **Stays up to date:** yt-dlp updates itself weekly, so site changes don't break downloads.
- **Follows light and dark mode**, with standard Mac controls throughout.
- **Command line tool too:** `ytdl <link>` does the same from Terminal.

## Download (ready-made app)

1. Download the `.zip` from the [latest release](https://github.com/akanlegumjohn/video-downloader/releases/latest), unzip it, and drag **Video Downloader.app** into **Applications**.
2. Install the tools it uses (once):
   ```bash
   brew install yt-dlp ffmpeg deno
   ```
   No Homebrew yet? Get it from [brew.sh](https://brew.sh).
3. Open the app. The first time, macOS says it can't verify the developer, because the app isn't notarized by Apple (that needs a paid developer account). Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Or run this once:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Video Downloader.app"
   ```

It works on macOS 13 Ventura or later, on Apple silicon and Intel Macs. The `ytdl` command isn't in the download; build from source (below) if you want it.

## Build from source

### Requirements

- macOS 13 Ventura or later (Apple silicon or Intel)
- [Homebrew](https://brew.sh). The installer uses it to add `yt-dlp`, `ffmpeg` and `deno` if they're missing.
- Apple's Command Line Tools: `xcode-select --install`

### Install

```bash
git clone https://github.com/akanlegumjohn/video-downloader.git
cd video-downloader
bash install.sh
```

The installer:

1. Builds **Video Downloader.app** into `~/Applications`.
2. Installs the `ytdl` command into `~/.local/bin` and adds it to your `PATH` if needed.
3. Installs `yt-dlp`, `ffmpeg` and `deno` with Homebrew if they're missing.

Open **Video Downloader** from Spotlight (⌘Space) or from `~/Applications`.

To uninstall:

```bash
bash install.sh --uninstall
```

## One-time setup for sites that need a sign-in

Most downloads work straight away. Some sites, including YouTube at times, only allow a download when you're signed in. For those, the app borrows your browser's sign-in (Chrome by default; change it in Settings). macOS only allows this once you give permission:

1. In the app, click **Fix…** (or go to **System Settings → Privacy & Security → Full Disk Access**).
2. Switch on **Video Downloader**.
3. Reopen the app.

> You'll need to do this again after rebuilding the app, because macOS treats each build as a new app.

## Updating

| What | How |
| --- | --- |
| **yt-dlp** (the part that most often goes out of date) | Automatic, weekly. You can also use **Settings → Check for Updates**, or run `ytdl --update`. |
| **The app** | Download the newest [release](https://github.com/akanlegumjohn/video-downloader/releases), or, if you built from source, `git pull && bash install.sh` |
| **ffmpeg / deno** | `brew upgrade ffmpeg deno` |

If downloads suddenly start failing, update yt-dlp first. That's the usual fix.

## Command line

```bash
ytdl https://www.youtube.com/watch?v=VIDEO_ID           # 720p MP4 into ~/Downloads
ytdl -q 1080 https://youtu.be/VIDEO_ID                   # choose a quality
ytdl --mp3 https://youtu.be/VIDEO_ID                     # audio only, as MP3
ytdl -o ~/Movies -b firefox https://youtu.be/VIDEO_ID    # folder and sign-in browser
ytdl --help                                              # every option
```

Defaults for the command live in `~/.config/ytdl/config`.

## Customizing

| Want to change… | Look in |
| --- | --- |
| Window layout, sidebar, rows, preview card | `app/Sources/Views.swift` |
| Settings window, menu bar panel, app menus | `app/Sources/App.swift` |
| Queue, preferences, clipboard watching, notifications | `app/Sources/Model.swift` |
| Quality list, sizes shown in the preview, supported sites for clipboard pickup | `app/Sources/Engine.swift` |
| The app icon | `app/tools/make-icon.swift` |
| How downloads are run (formats, file names, sign-in fallback) | `ytdl` (a bash script) |

Build without installing:

```bash
bash app/build-app.sh                              # creates app/build/Video Downloader.app
ARCHS="arm64 x86_64" bash app/build-app.sh         # universal build (Apple silicon + Intel)
```

### Publishing a new version

Push a version tag, and GitHub Actions builds a universal app and attaches it to a new release:

```bash
git tag v1.1.0
git push origin v1.1.0
```

You can watch it under the repo's **Actions** tab. The release notes list the changes since the previous tag.

### Checking the layout without clicking through it

The app can render its own views to PNG files:

```bash
BIN="app/build/Video Downloader.app/Contents/MacOS/VideoDownloader"
"$BIN" --snapshot main.png --demo              # main window with sample downloads
"$BIN" --snapshot main-dark.png --demo --dark
"$BIN" --snapshot settings.png --view settings  # also: menubar, sheet, sidebar
```

`--demo` also works on a normal launch, to try the UI with sample data. Nothing is saved.

## How it works

The app is a SwiftUI front end. For every preview and download it runs the bundled `ytdl` script, which wraps `yt-dlp`:

- `ytdl --app --info <link>` returns the video's details as JSON for the preview.
- `ytdl --app <link>` downloads, printing machine-readable progress lines that the app turns into progress bars.
- Both try first without a sign-in, then retry with the browser sign-in if the site asks for one.

Video is saved as MP4 (H.264 preferred, for compatibility with QuickTime and iOS), and audio as M4A or MP3. File names are `Title [video-id].ext`.

## Responsible use

Only download content you have the right to download: your own videos, public-domain or Creative Commons material, or content whose owner allows it. Respect each site's terms of service and copyright law where you live. This project isn't affiliated with YouTube or any other site.

## License

[MIT](LICENSE)
