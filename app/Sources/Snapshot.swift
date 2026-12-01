// Renders views to PNG for checking the layout without clicking through the app.
//   VideoDownloader --snapshot out.png [--dark] [--view main|settings|menubar|sheet]
//                   [--info details.json] [--demo] [--replay job.log]

import SwiftUI
import AppKit

enum Snapshot {
    static func value(after flag: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: flag), a.count > i + 1 else { return nil }
        return a[i + 1]
    }

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard let out = value(after: "--snapshot") else { return }
        let dark = CommandLine.arguments.contains("--dark")
        let which = value(after: "--view") ?? "main"
        let m = AppModel.shared

        if let infoPath = value(after: "--info"), let data = FileManager.default.contents(atPath: infoPath) {
            let url = "https://www.youtube.com/watch?v=EXAMPLE"
            if let info = VideoInfo.parse(data, url: url) {
                m.link = url
                m.preview = .loaded(info)
                m.pickQuality = info.option(for: "720")?.id ?? "720"
            }
        }
        if CommandLine.arguments.contains("--demo") { seedDemo(m) }
        if let replay = value(after: "--replay"), let text = try? String(contentsOfFile: replay, encoding: .utf8) {
            let job = Job(url: "https://www.youtube.com/watch?v=EXAMPLE", kind: .video, quality: "720")
            job.state = .preparing
            m.jobs.insert(job, at: 0)
            for line in text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) where !line.isEmpty {
                m.handle(line, job)
            }
        }

        let view: AnyView
        let size: NSSize
        switch which {
        case "settings": view = AnyView(SettingsView().environmentObject(m)); size = NSSize(width: 500, height: 600)
        case "menubar": view = AnyView(MenuBarPanel().environmentObject(m).background(.regularMaterial)); size = NSSize(width: 320, height: 420)
        case "sidebar": view = AnyView(Sidebar().environmentObject(m).background(Color(nsColor: .windowBackgroundColor))); size = NSSize(width: 230, height: 420)
        case "sheet": view = AnyView(PermissionSheet().environmentObject(m)); size = NSSize(width: 540, height: 330)
        default: view = AnyView(MainView().environmentObject(m)); size = NSSize(width: 1040, height: 700)
        }

        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        win.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(4.0))   // let thumbnails load
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    }

    static func seedDemo(_ m: AppModel) {
        func job(_ title: String, _ channel: String, _ id: String, _ kind: MediaKind, _ q: String,
                 _ state: JobState, _ dur: String, _ size: String) -> Job {
            let j = Job(url: "https://example.com/videos/\(id)", kind: kind, quality: q)
            j.title = title; j.channel = channel; j.duration = dur; j.totalSize = size; j.state = state
            return j
        }
        let a = job("Conference Keynote — Full Session", "Example Channel", "keynote",
                    .video, "720", .downloading, "1:58:09", "2.1 GB")
        a.progress = 0.43; a.speed = "3.8MiB/s"; a.eta = "06:12"; a.message = "Downloading"; a.part = 1
        let b = job("Weekend Highlights", "Example Channel", "highlights",
                    .video, "1080", .queued, "24:30", "")
        let c = job("Acoustic Set (Live)", "Example Channel", "acoustic", .audio, "audio", .done, "18:42", "17.3 MB")
        c.finishedAt = Date().addingTimeInterval(-3600); c.progress = 1
        let d = job("Lecture Series — Part 3", "Example Channel", "lecture",
                    .video, "720", .failed, "1:05:12", "")
        d.failKind = .cookies; d.message = "Needs permission to use your Chrome sign-in"
        m.jobs = [a, b, c, d]
    }
}
