// Engine: types, the yt-dlp/ytdl process runner, and parsing of its output.

import Foundation
import AppKit

let isSnapshotRun = CommandLine.arguments.contains("--snapshot")
let isDemoRun = CommandLine.arguments.contains("--demo") && !isSnapshotRun
/// Test hook: VD_TEST_DIR keeps the library and downloads in a throwaway folder.
let testDir = ProcessInfo.processInfo.environment["VD_TEST_DIR"]

// MARK: - Basic types

enum MediaKind: String, Codable, CaseIterable, Identifiable {
    case video, audio
    var id: String { rawValue }
    var title: String { self == .video ? "Video" : "Audio" }
    var symbol: String { self == .video ? "film" : "music.note" }
}

enum JobState: String, Codable { case queued, preparing, downloading, processing, done, failed, cancelled }
enum FailKind: String, Codable { case none, cookies, bot, other }

struct Browser: Identifiable, Hashable {
    let id: String, name: String, dataPath: String?
}

let browsers: [Browser] = [
    Browser(id: "chrome",  name: "Chrome",  dataPath: "Library/Application Support/Google/Chrome"),
    Browser(id: "safari",  name: "Safari",  dataPath: "Library/Containers/com.apple.Safari"),
    Browser(id: "firefox", name: "Firefox", dataPath: "Library/Application Support/Firefox"),
    Browser(id: "brave",   name: "Brave",   dataPath: "Library/Application Support/BraveSoftware/Brave-Browser"),
    Browser(id: "edge",    name: "Edge",    dataPath: "Library/Application Support/Microsoft Edge"),
    Browser(id: "none",    name: "None",    dataPath: nil),
]

/// Standard quality choices, used before a preview has loaded.
let standardQualities: [(id: String, name: String)] = [
    ("best", "Best available"), ("2160", "4K"), ("1440", "1440p"), ("1080", "1080p"),
    ("720", "720p"), ("480", "480p"), ("360", "360p"),
]

func qualityName(_ id: String) -> String {
    standardQualities.first { $0.id == id }?.name ?? "\(id)p"
}

func formatBytes(_ n: Int64?) -> String {
    guard let n, n > 0 else { return "" }
    return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func formatDuration(_ seconds: Double?) -> String {
    guard let s = seconds, s > 0 else { return "" }
    let t = Int(s.rounded())
    let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
}

/// Sites whose links are picked up automatically from the clipboard.
let videoHosts = ["youtube.com", "youtu.be", "vimeo.com", "dailymotion.com", "dai.ly", "twitch.tv",
                  "tiktok.com", "instagram.com", "facebook.com", "fb.watch", "x.com", "twitter.com",
                  "soundcloud.com", "bilibili.com", "v.redd.it", "reddit.com", "streamable.com",
                  "rumble.com", "ted.com", "mixcloud.com", "bandcamp.com", "loom.com"]

func isHTTPLink(_ s: String) -> Bool {
    guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), u.host != nil else { return false }
    return scheme == "http" || scheme == "https"
}

func isVideoLink(_ s: String) -> Bool {
    guard isHTTPLink(s), let host = URL(string: s)?.host?.lowercased() else { return false }
    return videoHosts.contains { host == $0 || host.hasSuffix("." + $0) }
}

// MARK: - Video details (preview)

struct QualityOption: Identifiable, Equatable {
    let id: String        // height as text, e.g. "1080"
    let height: Int
    let size: Int64?
    var name: String { height >= 2160 ? "4K (\(height)p)" : "\(height)p" }
    var label: String { size.map { "\(name) — \(formatBytes($0))" } ?? name }
}

struct VideoInfo: Equatable {
    let url: String
    let title: String
    let channel: String
    let site: String
    let duration: Double?
    let thumbnail: URL?
    let isLive: Bool
    let options: [QualityOption]
    let audioSize: Int64?

    var durationText: String { formatDuration(duration) }
    var hasVideo: Bool { !options.isEmpty }

    /// The option that matches a preferred quality ("720", "best", …).
    func option(for preferred: String) -> QualityOption? {
        guard !options.isEmpty else { return nil }
        if preferred == "best" { return options.first }
        let cap = Int(preferred) ?? 720
        return options.first { $0.height <= cap } ?? options.last
    }

    static func parse(_ data: Data, url: String) -> VideoInfo? {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let duration = (d["duration"] as? NSNumber)?.doubleValue
        let formats = d["formats"] as? [[String: Any]] ?? []

        func str(_ f: [String: Any], _ k: String) -> String? { f[k] as? String }
        func num(_ f: [String: Any], _ k: String) -> Double? { (f[k] as? NSNumber)?.doubleValue }
        func size(_ f: [String: Any]) -> Int64? {
            if let n = num(f, "filesize") { return Int64(n) }
            if let n = num(f, "filesize_approx") { return Int64(n) }
            if let t = num(f, "tbr"), let dur = duration { return Int64(t * 1000 / 8 * dur) }
            return nil
        }
        func hasVideo(_ f: [String: Any]) -> Bool { (str(f, "vcodec") ?? "unknown") != "none" && num(f, "height") != nil }
        func hasAudio(_ f: [String: Any]) -> Bool { (str(f, "acodec") ?? "unknown") != "none" }

        let videoOnly = formats.filter { hasVideo($0) && str($0, "acodec") == "none" }
        let muxed = formats.filter { hasVideo($0) && hasAudio($0) }
        let audioOnly = formats.filter { str($0, "vcodec") == "none" && hasAudio($0) }

        let bestAudio = audioOnly.max { a, b in
            let sa = (str(a, "ext") == "m4a" ? 1_000_000 : 0) + (num(a, "tbr") ?? 0)
            let sb = (str(b, "ext") == "m4a" ? 1_000_000 : 0) + (num(b, "tbr") ?? 0)
            return sa < sb
        }
        let audioSize = bestAudio.flatMap(size)

        let heights = Set((videoOnly + muxed).compactMap { num($0, "height").map(Int.init) })
            .filter { $0 >= 144 }.sorted(by: >)

        func score(_ f: [String: Any]) -> Double {
            var s = 0.0
            if (str(f, "vcodec") ?? "").hasPrefix("avc1") { s += 2_000_000 }   // same preference as the download (H.264)
            if num(f, "filesize") != nil { s += 1_000_000 }
            return s + (num(f, "tbr") ?? 0)
        }

        let options: [QualityOption] = heights.map { h in
            let sameHeight = videoOnly.filter { Int(num($0, "height") ?? 0) == h }
            if let pick = sameHeight.max(by: { score($0) < score($1) }) {
                let total = size(pick).map { $0 + (audioSize ?? 0) }
                return QualityOption(id: "\(h)", height: h, size: total)
            }
            let pick = muxed.filter { Int(num($0, "height") ?? 0) == h }.max(by: { score($0) < score($1) })
            return QualityOption(id: "\(h)", height: h, size: pick.flatMap(size))
        }

        let site = (d["extractor_key"] as? String) ?? (d["webpage_url_domain"] as? String) ?? ""
        return VideoInfo(
            url: url,
            title: (d["title"] as? String) ?? "Untitled",
            channel: (d["channel"] as? String) ?? (d["uploader"] as? String) ?? "",
            site: site == "Generic" ? (URL(string: url)?.host ?? "") : site,
            duration: duration,
            thumbnail: (d["thumbnail"] as? String).flatMap(URL.init(string:)),
            isLive: (d["is_live"] as? Bool) ?? false,
            options: options,
            audioSize: audioSize
        )
    }
}

// MARK: - Running ytdl

enum Runner {
    static var ytdlPath: String {
        if let p = Bundle.main.path(forResource: "ytdl", ofType: nil) { return p }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/ytdl").path
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return env
    }

    static func makeProcess(_ args: [String]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [ytdlPath] + args
        p.environment = environment
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Runs to completion, collecting stdout and stderr separately (read concurrently so big output can't block).
    @discardableResult
    static func capture(_ executable: String, _ args: [String], viaYtdl: Bool = true,
                        done: @escaping (Int32, Data, String) -> Void) -> Process {
        let p: Process
        if viaYtdl {
            p = makeProcess(args)
        } else {
            p = Process()
            p.executableURL = URL(fileURLWithPath: executable)
            p.arguments = args
            p.environment = environment
        }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        DispatchQueue.global(qos: .userInitiated).async {
            do { try p.run() } catch {
                DispatchQueue.main.async { done(-1, Data(), error.localizedDescription) }
                return
            }
            var outData = Data(), errData = Data()
            let g = DispatchGroup()
            g.enter(); DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            g.enter(); DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            g.wait()
            p.waitUntilExit()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            let code = p.terminationStatus
            DispatchQueue.main.async { done(code, outData, errText) }
        }
        return p
    }
}

/// One line of `ytdl --app` progress output, split on the unit separator.
struct ProgressLine {
    let percent: Double?
    let speed: String, eta: String, total: String, downloaded: String
    let thumbnail: URL?, uploader: String, duration: String, title: String

    init?(_ line: String) {
        guard line.hasPrefix("PROGRESS\u{1f}") else { return nil }
        let f = line.components(separatedBy: "\u{1f}").map { $0.trimmingCharacters(in: .whitespaces) }
        guard f.count >= 11 else { return nil }
        func clean(_ s: String) -> String {
            (s.isEmpty || s.contains("Unknown") || s == "NA" || s == "N/A") ? "" : s
        }
        percent = Double(f[1].replacingOccurrences(of: "%", with: "")).map { min(max($0 / 100, 0), 1) }
        speed = clean(f[2])
        eta = clean(f[3])
        total = clean(f[4]).isEmpty ? clean(f[5]) : clean(f[4])
        downloaded = clean(f[6])
        thumbnail = clean(f[7]).isEmpty ? nil : URL(string: f[7])
        uploader = clean(f[8])
        duration = clean(f[9])
        title = clean(f[10...].joined(separator: " "))
    }
}
