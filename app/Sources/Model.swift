// Model: the download queue, library, preferences, preview and clipboard watching.

import SwiftUI
import AppKit
import UserNotifications

// MARK: - Job

struct JobRecord: Codable {
    var id: UUID, url: String, kind: MediaKind, quality: String, createdAt: Date
    var title: String, channel: String, thumbnail: String?, duration: String
    var state: JobState, failKind: FailKind, message: String, totalSize: String
    var savedPath: String?, finishedAt: Date?
}

final class Job: ObservableObject, Identifiable {
    let id: UUID
    let url: String
    let kind: MediaKind
    let quality: String
    let createdAt: Date

    @Published var title = ""
    @Published var channel = ""
    @Published var thumbnail: URL?
    @Published var duration = ""
    @Published var state: JobState = .queued
    @Published var failKind: FailKind = .none
    @Published var message = ""
    @Published var progress: Double = 0
    @Published var speed = ""
    @Published var eta = ""
    @Published var totalSize = ""
    @Published var downloaded = ""
    @Published var part = 0
    @Published var savedPath: String?
    @Published var finishedAt: Date?

    var log: [String] = []
    var lastError = ""
    var process: Process?
    var cancelRequested = false
    var buffer = Data()

    init(url: String, kind: MediaKind, quality: String) {
        id = UUID(); self.url = url; self.kind = kind; self.quality = quality; createdAt = Date()
    }

    init(record r: JobRecord) {
        id = r.id; url = r.url; kind = r.kind; quality = r.quality; createdAt = r.createdAt
        title = r.title; channel = r.channel; thumbnail = r.thumbnail.flatMap(URL.init(string:))
        duration = r.duration; state = r.state; failKind = r.failKind; message = r.message
        totalSize = r.totalSize; savedPath = r.savedPath; finishedAt = r.finishedAt
        if state == .done { progress = 1 }
    }

    var record: JobRecord {
        JobRecord(id: id, url: url, kind: kind, quality: quality, createdAt: createdAt, title: title,
                  channel: channel, thumbnail: thumbnail?.absoluteString, duration: duration, state: state,
                  failKind: failKind, message: message, totalSize: totalSize, savedPath: savedPath,
                  finishedAt: finishedAt)
    }

    var isActive: Bool { [.queued, .preparing, .downloading, .processing].contains(state) }
    var isRunning: Bool { [.preparing, .downloading, .processing].contains(state) }
    var fileURL: URL? { savedPath.map { URL(fileURLWithPath: $0) } }
    var displayTitle: String { title.isEmpty ? (URL(string: url)?.host ?? url) : title }
    var qualityText: String { kind == .audio ? "Audio" : qualityName(quality) }
}

// MARK: - Library sections

enum LibrarySection: String, CaseIterable, Identifiable, Hashable {
    case all, active, video, audio, failed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All Downloads"
        case .active: return "In Progress"
        case .video: return "Videos"
        case .audio: return "Audio"
        case .failed: return "Failed"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "square.stack.fill"
        case .active: return "arrow.down.circle.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
    func includes(_ j: Job) -> Bool {
        switch self {
        case .all: return true
        case .active: return j.isActive
        case .video: return j.kind == .video && j.state == .done
        case .audio: return j.kind == .audio && j.state == .done
        case .failed: return j.state == .failed || j.state == .cancelled
        }
    }
}

enum PreviewState: Equatable {
    case empty
    case loading(String)
    case loaded(VideoInfo)
    case failed(String, needsPermission: Bool)
}

// MARK: - App model

final class AppModel: ObservableObject {
    static let shared = AppModel()
    private let d = UserDefaults.standard

    // Preferences
    @Published var defaultKind: MediaKind { didSet { d.set(defaultKind.rawValue, forKey: "kind") } }
    @Published var defaultQuality: String { didSet { d.set(defaultQuality, forKey: "quality") } }
    @Published var browserID: String { didSet { d.set(browserID, forKey: "browser"); checkBrowserAccess() } }
    @Published var alwaysSignIn: Bool { didSet { d.set(alwaysSignIn, forKey: "alwaysSignIn") } }
    @Published var folder: URL { didSet { d.set(folder.path, forKey: "folder") } }
    @Published var maxConcurrent: Int { didSet { d.set(maxConcurrent, forKey: "concurrent"); schedule() } }
    @Published var notifyWhenDone: Bool {
        didSet { d.set(notifyWhenDone, forKey: "notify"); if notifyWhenDone { requestNotifications() } }
    }
    @Published var watchClipboard: Bool { didSet { d.set(watchClipboard, forKey: "clipboard") } }
    @Published var autoUpdate: Bool { didSet { d.set(autoUpdate, forKey: "autoUpdate") } }
    @Published var lastUpdateCheck: Date? { didSet { d.set(lastUpdateCheck, forKey: "lastUpdateCheck") } }
    @Published var showMenuBar: Bool {
        didSet {
            d.set(showMenuBar, forKey: "menuBar")
            if !isSnapshotRun { StatusItemController.shared.setVisible(showMenuBar) }
        }
    }

    // Library
    @Published var jobs: [Job] = []
    @Published var section: LibrarySection? = .all
    @Published var overallProgress: Double = 0

    // Link bar + preview
    @Published var link = "" { didSet { if link != oldValue { linkChanged() } } }
    @Published var linkFromClipboard = false
    @Published var preview: PreviewState = .empty
    @Published var pickKind: MediaKind
    @Published var pickQuality: String

    // Status
    @Published var browserBlocked = false
    @Published var browserMissing = false
    @Published var ytdlpVersion = ""
    @Published var updating = false
    @Published var updateMessage = ""
    @Published var permissionSheetShown = false

    /// Set by the main window so other places (menu bar) can reopen it.
    var openMainWindow: (() -> Void)?
    var closePopover: (() -> Void)?

    private var previewProcess: Process?
    private var previewWork: DispatchWorkItem?
    private var clipboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var settingLinkFromClipboard = false

    init() {
        defaultKind = MediaKind(rawValue: d.string(forKey: "kind") ?? "") ?? .video
        defaultQuality = d.string(forKey: "quality") ?? "720"
        browserID = d.string(forKey: "browser") ?? "chrome"
        alwaysSignIn = d.bool(forKey: "alwaysSignIn")
        let home = FileManager.default.homeDirectoryForCurrentUser
        folder = URL(fileURLWithPath: testDir ?? d.string(forKey: "folder") ?? home.appendingPathComponent("Downloads").path)
        maxConcurrent = d.object(forKey: "concurrent") as? Int ?? 2
        notifyWhenDone = d.object(forKey: "notify") as? Bool ?? true
        watchClipboard = d.object(forKey: "clipboard") as? Bool ?? true
        showMenuBar = d.object(forKey: "menuBar") as? Bool ?? true
        autoUpdate = d.object(forKey: "autoUpdate") as? Bool ?? true
        lastUpdateCheck = d.object(forKey: "lastUpdateCheck") as? Date
        pickKind = MediaKind(rawValue: d.string(forKey: "kind") ?? "") ?? .video
        pickQuality = d.string(forKey: "quality") ?? "720"
        checkBrowserAccess()
        guard !isSnapshotRun else { return }
        if isDemoRun { Snapshot.seedDemo(self) } else { loadLibrary() }
        refreshVersion()
        if let t = testDir, let url = Snapshot.value(after: "--preview") {
            link = url
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
                guard let self else { return }
                var out = "version=\(self.ytdlpVersion)\n"
                switch self.preview {
                case .loaded(let i):
                    out += "loaded|\(i.title)|\(i.channel)|\(i.durationText)|\(i.options.map(\.label).joined(separator: ", "))|audio \(formatBytes(i.audioSize))\npick=\(self.pickQuality)\n"
                case .failed(let msg, let perm): out += "failed|\(msg)|perm=\(perm)\n"
                case .loading: out += "still loading\n"
                case .empty: out += "empty\n"
                }
                try? out.write(toFile: t + "/preview.txt", atomically: true, encoding: .utf8)
            }
            return
        }
        if testDir != nil, let url = Snapshot.value(after: "--enqueue") {
            link = url
            preview = .empty
            addFromLinkBar()
            return
        }
    }

    /// Started once the app has finished launching (not during scene setup).
    func startServices() {
        guard !isSnapshotRun, testDir == nil, clipboardTimer == nil else { return }
        if notifyWhenDone { requestNotifications() }
        StatusItemController.shared.setVisible(showMenuBar)
        offerClipboard(initial: true)
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.offerClipboard(initial: false)
        }
        // Keep yt-dlp fresh: sites like YouTube change often and old versions stop working.
        autoUpdateIfDue()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.autoUpdateIfDue() }
    }

    /// Updates yt-dlp in the background when it's been a week, and nothing is downloading.
    func autoUpdateIfDue() {
        guard autoUpdate, !updating, !jobs.contains(where: { $0.isRunning }) else { return }
        if let last = lastUpdateCheck, Date().timeIntervalSince(last) < 7 * 24 * 3600 { return }
        updateDownloader(quiet: true)
    }

    var browser: Browser { browsers.first { $0.id == browserID } ?? browsers[0] }
    var activeJobs: [Job] { jobs.filter { $0.isActive } }
    func jobs(in s: LibrarySection) -> [Job] { jobs.filter { s.includes($0) } }
    func count(_ s: LibrarySection) -> Int { jobs(in: s).count }

    // MARK: Browser access (Full Disk Access)

    func checkBrowserAccess() {
        browserBlocked = false; browserMissing = false
        guard let rel = browser.dataPath else { return }
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(rel).path
        guard FileManager.default.fileExists(atPath: path) else { browserMissing = true; return }
        do { _ = try FileManager.default.contentsOfDirectory(atPath: path) } catch { browserBlocked = true }
    }

    func openPrivacySettings() {
        for s in ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
                  "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"] {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
        }
    }

    func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: Link bar + preview

    func pasteFromClipboard(start: Bool = false) {
        guard let s = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), isHTTPLink(s) else { NSSound.beep(); return }
        linkFromClipboard = false
        link = s
        if start { addFromLinkBar() }
    }

    private func offerClipboard(initial: Bool) {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount || initial else { return }
        lastChangeCount = pb.changeCount
        guard watchClipboard,
              let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              isVideoLink(s), s != link,
              !jobs.contains(where: { $0.url == s }) else { return }
        // Don't overwrite something the user typed themselves.
        guard link.isEmpty || linkFromClipboard else { return }
        settingLinkFromClipboard = true
        link = s
        settingLinkFromClipboard = false
        linkFromClipboard = true
    }

    func clearLink() { link = ""; linkFromClipboard = false }

    private func linkChanged() {
        if !settingLinkFromClipboard { linkFromClipboard = false }
        previewWork?.cancel()
        previewProcess?.interrupt()
        previewProcess = nil
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isHTTPLink(url) else { preview = .empty; return }
        preview = .loading(url)
        pickKind = defaultKind
        pickQuality = defaultQuality
        let work = DispatchWorkItem { [weak self] in self?.fetchPreview(url) }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func fetchPreview(_ url: String) {
        var args = ["--app", "--info", "-b", browserID]
        if alwaysSignIn { args.append("-s") }
        args += ["--", url]
        previewProcess = Runner.capture("", args) { [weak self] code, out, err in
            guard let self, self.link.trimmingCharacters(in: .whitespacesAndNewlines) == url else { return }
            self.previewProcess = nil
            if code == 0 {
                DispatchQueue.global(qos: .userInitiated).async {
                    let info = VideoInfo.parse(out, url: url)
                    DispatchQueue.main.async {
                        guard self.link.trimmingCharacters(in: .whitespacesAndNewlines) == url else { return }
                        if let info {
                            self.preview = .loaded(info)
                            if !info.hasVideo { self.pickKind = .audio }
                            self.pickQuality = info.option(for: self.defaultQuality)?.id ?? self.defaultQuality
                        } else {
                            self.preview = .failed("Couldn't read this link's details.", needsPermission: false)
                        }
                    }
                }
            } else if err.contains("ERRORKIND|cookies") {
                self.browserBlocked = true
                self.preview = .failed("This site wants a sign-in to show details.", needsPermission: true)
            } else if err.contains("ERRORKIND|cancelled") {
                return
            } else {
                let line = err.split(separator: "\n").last { $0.hasPrefix("ERROR:") || $0.hasPrefix("Error:") }
                    .map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                self.preview = .failed(Self.friendlyError(line ?? "No video found at this link."), needsPermission: false)
            }
        }
    }

    static func friendlyError(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"^\[[^\]]+\]\s*[\w-]+:\s*"#, with: "", options: .regularExpression)
        if let r = t.range(of: ". Use --cookies") { t = String(t[..<r.lowerBound]) + "." }
        if t.lowercased().contains("unsupported url") { return "This link isn't a supported video page." }
        return t.count > 180 ? String(t.prefix(180)) + "…" : t
    }

    /// Size shown for the current pick, if the preview knows it.
    var pickSize: Int64? {
        guard case .loaded(let info) = preview else { return nil }
        if pickKind == .audio { return info.audioSize }
        return info.options.first { $0.id == pickQuality }?.size
    }

    // MARK: Queue

    func addFromLinkBar() {
        let url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isHTTPLink(url) else { NSSound.beep(); return }
        let job = Job(url: url, kind: pickKind, quality: pickKind == .video ? pickQuality : "audio")
        if case .loaded(let info) = preview, info.url == url {
            job.title = info.title
            job.channel = info.channel
            job.thumbnail = info.thumbnail
            job.duration = info.durationText
            job.totalSize = formatBytes(pickSize)
        }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            jobs.insert(job, at: 0)
            clearLink()
        }
        if let s = section, !s.includes(job) { section = .all }
        saveLibrary()
        schedule()
    }

    func schedule() {
        var running = jobs.filter { $0.isRunning }.count
        for job in jobs.reversed() where job.state == .queued {
            guard running < maxConcurrent else { break }
            start(job)
            running += 1
        }
        updateOverall()
    }

    private func start(_ job: Job) {
        job.state = .preparing
        job.message = "Starting…"
        job.progress = 0; job.part = 0; job.speed = ""; job.eta = ""; job.downloaded = ""
        job.failKind = .none; job.lastError = ""; job.cancelRequested = false; job.log = []; job.buffer = Data()

        var args = ["--app", "-b", browserID, "-o", folder.path]
        if alwaysSignIn { args.append("-s") }
        args += job.kind == .audio ? ["-a"] : ["-q", job.quality]
        args += ["--", job.url]

        let p = Runner.makeProcess(args)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak job] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { if let job { self?.consume(data, job) } }
        }
        p.terminationHandler = { [weak self, weak job] proc in
            let code = proc.terminationStatus
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if let job { self?.finish(job, code: code) } }
        }
        do {
            try p.run()
            job.process = p
        } catch {
            job.state = .failed; job.failKind = .other
            job.message = "Couldn't start the downloader."
        }
        objectWillChange.send()
    }

    private func consume(_ data: Data, _ job: Job) {
        job.buffer.append(data)
        while let i = job.buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = job.buffer[job.buffer.startIndex..<i]
            job.buffer.removeSubrange(job.buffer.startIndex...i)
            if let line = String(data: lineData, encoding: .utf8), !line.isEmpty { handle(line, job) }
        }
    }

    func handle(_ line: String, _ job: Job) {
        job.log.append(line)
        if job.log.count > 400 { job.log.removeFirst(job.log.count - 400) }

        if let p = ProgressLine(line) {
            if let pct = p.percent { job.progress = pct }
            job.speed = p.speed; job.eta = p.eta; job.downloaded = p.downloaded
            if !p.total.isEmpty, job.part <= 1 { job.totalSize = p.total }
            if job.thumbnail == nil { job.thumbnail = p.thumbnail }
            if job.channel.isEmpty { job.channel = p.uploader }
            if job.duration.isEmpty { job.duration = p.duration }
            if !p.title.isEmpty { job.title = p.title }
            if job.part == 0 { job.part = 1 }
            if job.state != .downloading { job.state = .downloading; objectWillChange.send() }
            job.message = job.kind == .video && job.part >= 2 ? "Downloading audio track" : "Downloading"
            updateOverall()
        } else if line.contains("[download] Destination:") {
            job.part += 1; job.progress = 0
        } else if line.hasPrefix("STAGE|signin") {
            job.state = .preparing; job.part = 0; job.progress = 0
            job.message = "Site wants a sign-in — retrying with your \(browser.name) sign-in…"
        } else if line.contains("Extracting cookies") {
            job.message = "Reading your \(browser.name) sign-in…"
        } else if line.hasPrefix("[Merger]") {
            job.state = .processing; job.message = "Combining video and audio…"
        } else if line.hasPrefix("[ExtractAudio]") {
            job.state = .processing; job.message = "Converting audio…"
        } else if line.hasPrefix("[Metadata]") || line.hasPrefix("[EmbedSubtitle]") || line.hasPrefix("[FixupM") {
            job.state = .processing; job.message = "Finishing up…"
        } else if line.hasPrefix("SAVED|") {
            job.savedPath = String(line.dropFirst(6))
        } else if line.hasPrefix("ERRORKIND|") {
            switch line.dropFirst(10) {
            case "cookies": job.failKind = .cookies
            case "bot": job.failKind = .bot
            case "cancelled": job.cancelRequested = true
            default: job.failKind = .other
            }
        } else if line.hasPrefix("ERROR:") || line.hasPrefix("Error:") {
            job.lastError = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        } else if line.contains("Installing missing tools") {
            job.message = "Installing helper tools (first run only)…"
        } else if job.part == 0 && line.hasPrefix("[") && job.state == .preparing
                    && !job.message.contains("sign-in") {
            job.message = "Fetching video details…"
        }
    }

    private func finish(_ job: Job, code: Int32) {
        job.process = nil
        if code == 0, let path = job.savedPath {
            job.state = .done
            job.progress = 1
            job.finishedAt = Date()
            job.message = ""
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                job.totalSize = formatBytes(size.int64Value)
            }
            notify(job, success: true)
        } else if job.cancelRequested {
            job.state = .cancelled
            job.message = "Stopped — resume to continue where it left off"
        } else {
            job.state = .failed
            if job.failKind == .none { job.failKind = .other }
            switch job.failKind {
            case .cookies:
                browserBlocked = true
                job.message = "Needs permission to use your \(browser.name) sign-in"
            case .bot:
                job.message = browserID == "none"
                    ? "YouTube wants a sign-in. Choose your browser in Settings, then retry."
                    : "YouTube blocked it. Check you're signed in to YouTube in \(browser.name), then retry."
            default:
                job.message = Self.friendlyError(job.lastError.isEmpty ? "The download stopped unexpectedly." : job.lastError)
            }
            notify(job, success: false)
        }
        objectWillChange.send()
        saveLibrary()
        schedule()
    }

    private func updateOverall() {
        let running = jobs.filter { $0.isRunning }
        let value = running.isEmpty ? 0 : running.map(\.progress).reduce(0, +) / Double(running.count)
        if Int(value * 100) != Int(overallProgress * 100) || running.isEmpty { overallProgress = value }
    }

    // MARK: Job actions

    func cancel(_ job: Job) {
        if let p = job.process {
            job.cancelRequested = true
            job.message = "Stopping…"
            p.interrupt()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if p.isRunning { p.terminate() } }
        } else if job.state == .queued {
            job.state = .cancelled
            job.message = "Removed from the queue"
            objectWillChange.send()
            saveLibrary()
        }
    }

    func retry(_ job: Job) {
        guard !job.isRunning else { return }
        job.state = .queued
        job.message = ""
        job.failKind = .none
        objectWillChange.send()
        schedule()
    }

    func remove(_ job: Job) {
        if job.isRunning { cancel(job) }
        withAnimation { jobs.removeAll { $0.id == job.id } }
        saveLibrary()
    }

    func moveToTrash(_ job: Job) {
        if let f = job.fileURL { NSWorkspace.shared.recycle([f]) { _, _ in } }
        remove(job)
    }

    func clearFinished() {
        withAnimation { jobs.removeAll { $0.state == .done } }
        saveLibrary()
    }

    func play(_ job: Job) { if let f = job.fileURL { NSWorkspace.shared.open(f) } }
    func reveal(_ job: Job) { if let f = job.fileURL { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
    func copyLink(_ job: Job) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(job.url, forType: .string)
        lastChangeCount = NSPasteboard.general.changeCount   // don't offer our own copy back
    }

    func stopAllForQuit() {
        let running = jobs.filter { $0.process != nil }
        running.forEach { $0.cancelRequested = true; $0.process?.interrupt() }
        let deadline = Date().addingTimeInterval(3)
        while running.contains(where: { $0.process?.isRunning == true }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        for j in jobs where j.isActive {
            j.state = .cancelled
            j.message = "Stopped when the app quit — resume to continue"
        }
        saveLibrary()
    }

    // MARK: Persistence

    private var libraryURL: URL {
        if let t = testDir { return URL(fileURLWithPath: t).appendingPathComponent("library.json") }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Video Downloader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("library.json")
    }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryURL),
              let records = try? JSONDecoder().decode([JobRecord].self, from: data) else { return }
        jobs = records.map(Job.init(record:)).filter { j in
            if j.state == .done, let p = j.savedPath { return FileManager.default.fileExists(atPath: p) }
            return true
        }
        for j in jobs where j.isActive {
            j.state = .cancelled
            j.message = "Stopped when the app quit — resume to continue"
        }
    }

    func saveLibrary() {
        guard !isSnapshotRun, !isDemoRun else { return }
        let records = jobs.prefix(300).map(\.record)
        if let data = try? JSONEncoder().encode(Array(records)) { try? data.write(to: libraryURL, options: .atomic) }
    }

    // MARK: yt-dlp version / update

    func refreshVersion(then: ((String) -> Void)? = nil) {
        Runner.capture("/bin/bash", ["-c", "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH yt-dlp --version"], viaYtdl: false) { [weak self] code, out, _ in
            let v = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self?.ytdlpVersion = code == 0 ? v : "not installed"
            then?(self?.ytdlpVersion ?? "")
        }
    }

    func updateDownloader(quiet: Bool = false) {
        guard !updating else { return }
        updating = true
        if !quiet { updateMessage = "" }
        let before = ytdlpVersion
        Runner.capture("", ["--update"]) { [weak self] code, _, _ in
            guard let self else { return }
            self.updating = false
            if code == 0 { self.lastUpdateCheck = Date() }
            self.refreshVersion { new in
                if code != 0 {
                    self.updateMessage = "Update failed"
                } else if !before.isEmpty && new != before {
                    self.updateMessage = "Updated to \(new)"
                } else if !quiet {
                    self.updateMessage = "Up to date"
                }
            }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let u = panel.url { folder = u }
    }

    // MARK: Notifications

    func requestNotifications() {
        guard !isSnapshotRun else { return }
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let play = UNNotificationAction(identifier: "PLAY", title: "Play", options: [.foreground])
        let reveal = UNNotificationAction(identifier: "REVEAL", title: "Show in Finder", options: [.foreground])
        c.setNotificationCategories([UNNotificationCategory(identifier: "DONE", actions: [play, reveal],
                                                            intentIdentifiers: [], options: [])])
    }

    private func notify(_ job: Job, success: Bool) {
        guard notifyWhenDone, !isSnapshotRun, testDir == nil else { return }
        let content = UNMutableNotificationContent()
        content.title = success ? "Download complete" : "Download failed"
        content.body = success ? job.displayTitle : "\(job.displayTitle)\n\(job.message)"
        content.sound = .default
        if success {
            content.categoryIdentifier = "DONE"
            content.userInfo = ["path": job.savedPath ?? ""]
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: job.id.uuidString,
                                                                     content: content, trigger: nil))
    }
}
