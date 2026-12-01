// Main window: sidebar library, link bar with preview, and the download list.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Window

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) var openWindow

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            DetailView()
        }
        .sheet(isPresented: $m.permissionSheetShown) { PermissionSheet() }
        .onAppear { let open = openWindow; m.openMainWindow = { open(id: "main") } }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        List(selection: $m.section) {
            Section("Library") {
                ForEach(LibrarySection.allCases) { s in
                    Label(s.title, systemImage: s.symbol)
                        .badge(s == .all ? 0 : m.count(s))
                        .tag(s)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { SidebarStatus() }
    }
}

struct SidebarStatus: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            if m.browserID != "none" {
                HStack(spacing: 8) {
                    Circle()
                        .fill(m.browserBlocked || m.browserMissing ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(m.browserBlocked ? "\(m.browser.name) sign-in: not allowed"
                         : m.browserMissing ? "\(m.browser.name) not found"
                         : "\(m.browser.name) sign-in: ready")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if m.browserBlocked {
                        Button("Fix") { m.permissionSheetShown = true }
                            .buttonStyle(.link)
                    }
                }
            }
            Text(m.ytdlpVersion.isEmpty ? " " : "yt-dlp \(m.ytdlpVersion)")
                .foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

// MARK: - Detail

struct DetailView: View {
    @EnvironmentObject var m: AppModel

    var section: LibrarySection { m.section ?? .all }
    var items: [Job] { m.jobs(in: section) }

    var subtitle: String {
        let active = m.activeJobs.count
        if active > 0 { return "\(active) downloading" }
        let n = items.count
        return n == 1 ? "1 item" : "\(n) items"
    }

    var body: some View {
        VStack(spacing: 0) {
            LinkPanel()
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 16)
            Divider()
            if items.isEmpty {
                EmptyLibrary(section: section)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { job in
                            JobRow(job: job)
                                .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                        removal: .opacity))
                        }
                    }
                    .padding(20)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(section.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { NSWorkspace.shared.open(m.folder) } label: {
                    Label("Open Downloads Folder", systemImage: "folder")
                }
                .help("Open \(m.folder.lastPathComponent)")
                Button { m.clearFinished() } label: {
                    Label("Clear Finished", systemImage: "checkmark.circle.badge.xmark")
                }
                .help("Remove finished downloads from the list (files stay on disk)")
                .disabled(!m.jobs.contains { $0.state == .done })
                Button { openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                    .help("Settings")
            }
        }
        .onDrop(of: [.url, .plainText], isTargeted: nil) { providers in
            guard let pr = providers.first else { return false }
            _ = pr.loadObject(ofClass: NSURL.self) { obj, _ in
                if let u = obj as? URL { DispatchQueue.main.async { m.link = u.absoluteString } }
            }
            return true
        }
    }
}

func openSettings() {
    NSApp.activate(ignoringOtherApps: true)
    if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }
}

// MARK: - Link panel + preview

struct LinkPanel: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Paste a video link from YouTube, Vimeo, TikTok and 1,000+ more", text: $m.link)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .onSubmit { m.addFromLinkBar() }
                if m.linkFromClipboard && !m.link.isEmpty {
                    Text("From clipboard")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                if m.link.isEmpty {
                    Button { m.pasteFromClipboard() } label: {
                        Label("Paste", systemImage: "doc.on.clipboard").font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .help("Paste a link (⌘V)")
                } else {
                    Button { m.clearLink() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                        .help("Clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10)))
            .shadow(color: .black.opacity(0.05), radius: 3, y: 1)

            if m.preview != .empty {
                PreviewCard()
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: m.preview)
    }
}

struct PreviewCard: View {
    @EnvironmentObject var m: AppModel

    var info: VideoInfo? { if case .loaded(let i) = m.preview { return i }; return nil }
    var isLoading: Bool { if case .loading = m.preview { return true }; return false }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Thumbnail(url: info?.thumbnail, duration: info?.durationText ?? "", isLive: info?.isLive ?? false,
                      kind: m.pickKind, width: 200, loading: isLoading)

            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 8)
                controls
            }
            .frame(height: 112.5)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }

    @ViewBuilder var header: some View {
        switch m.preview {
        case .loaded(let i):
            Text(i.title).font(.title3.weight(.semibold)).lineLimit(2)
            HStack(spacing: 6) {
                if !i.channel.isEmpty { Text(i.channel) }
                if !i.channel.isEmpty && !i.site.isEmpty { Text("·") }
                if !i.site.isEmpty { Text(i.site) }
            }
            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        case .failed(let msg, let needsPermission):
            Text(URL(string: m.link)?.host ?? "Link").font(.title3.weight(.semibold))
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text(msg + " You can still try downloading.")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if needsPermission {
                Button("Allow sign-in access…") { m.permissionSheetShown = true }.buttonStyle(.link)
            }
        default:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Getting video details…").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(URL(string: m.link)?.host ?? "").font(.subheadline).foregroundStyle(.tertiary)
        }
    }

    var controls: some View {
        HStack(spacing: 10) {
            Picker("", selection: $m.pickKind) {
                Label("Video", systemImage: "film").tag(MediaKind.video)
                Label("Audio", systemImage: "music.note").tag(MediaKind.audio)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(info != nil && !(info?.hasVideo ?? true))

            if m.pickKind == .video {
                Picker("", selection: $m.pickQuality) {
                    if let i = info, i.hasVideo {
                        ForEach(i.options) { o in Text(o.label).tag(o.id) }
                    } else {
                        ForEach(standardQualities, id: \.id) { q in Text(q.name).tag(q.id) }
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else if let size = m.pickSize {
                Text("Best quality — \(formatBytes(size))").foregroundStyle(.secondary)
            }

            Spacer()

            Button { m.addFromLinkBar() } label: {
                Label("Download", systemImage: "arrow.down").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Thumbnail

struct Thumbnail: View {
    let url: URL?
    let duration: String
    let isLive: Bool
    let kind: MediaKind
    let width: CGFloat
    var loading = false

    var body: some View {
        ZStack {
            placeholder
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                    if let img = phase.image {
                        img.resizable().aspectRatio(contentMode: .fill).transition(.opacity)
                    }
                }
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: width > 150 ? 10 : 7, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if !duration.isEmpty {
                Text(duration)
                    .font(.system(size: width > 150 ? 11 : 10, weight: .semibold).monospacedDigit())
                    .foregroundColor(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.72)))
                    .padding(5)
            }
        }
        .overlay(alignment: .topLeading) {
            if isLive {
                Text("LIVE")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.red))
                    .padding(5)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: width > 150 ? 10 : 7, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }

    var placeholder: some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(0.06))
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: kind == .audio ? "waveform" : "play.rectangle")
                    .font(.system(size: width > 150 ? 30 : 20, weight: .light))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Download row

struct JobRow: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var job: Job

    var body: some View {
        HStack(spacing: 14) {
            Thumbnail(url: job.thumbnail, duration: job.duration, isLive: false, kind: job.kind, width: 128)
                .onTapGesture(count: 2) { if job.state == .done { m.play(job) } }

            VStack(alignment: .leading, spacing: 6) {
                Text(job.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                meta
                status
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actions
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07)))
        .contextMenu { menu }
    }

    var meta: some View {
        HStack(spacing: 6) {
            Label(job.qualityText, systemImage: job.kind.symbol)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
            if !job.channel.isEmpty { Text(job.channel).lineLimit(1) }
            if !job.totalSize.isEmpty { Text("·"); Text(job.totalSize) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder var status: some View {
        switch job.state {
        case .queued:
            Label("Waiting in queue", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
        case .preparing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(job.message).lineLimit(1)
            }
            .font(.caption).foregroundStyle(.secondary)
        case .downloading:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: job.progress).progressViewStyle(.linear)
                HStack {
                    Text(job.message)
                    Spacer()
                    Text(progressDetails).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        case .processing:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView().progressViewStyle(.linear)
                Text(job.message).font(.caption).foregroundStyle(.secondary)
            }
        case .done:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(doneText).foregroundStyle(.secondary)
            }
            .font(.caption)
        case .failed:
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(job.message).foregroundStyle(.secondary).lineLimit(2)
                if job.failKind == .cookies {
                    Button("Fix…") { m.permissionSheetShown = true }.buttonStyle(.link)
                }
            }
            .font(.caption)
        case .cancelled:
            HStack(spacing: 5) {
                Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
                Text(job.message).foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.caption)
        }
    }

    var progressDetails: String {
        var parts = [String(format: "%.0f%%", job.progress * 100)]
        if !job.speed.isEmpty { parts.append(job.speed.replacingOccurrences(of: "iB", with: "B")) }
        if !job.eta.isEmpty { parts.append("\(job.eta) left") }
        return parts.joined(separator: "  ·  ")
    }

    var doneText: String {
        guard let d = job.finishedAt else { return "Saved" }
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return "Saved \(f.string(from: d))"
    }

    @ViewBuilder var actions: some View {
        HStack(spacing: 4) {
            switch job.state {
            case .queued, .preparing, .downloading, .processing:
                IconButton(symbol: "xmark.circle.fill", help: "Stop") { m.cancel(job) }
            case .done:
                IconButton(symbol: "play.circle.fill", help: "Play") { m.play(job) }
                IconButton(symbol: "magnifyingglass.circle.fill", help: "Show in Finder") { m.reveal(job) }
            case .failed, .cancelled:
                IconButton(symbol: "arrow.clockwise.circle.fill",
                           help: job.state == .cancelled ? "Resume" : "Try Again") { m.retry(job) }
                IconButton(symbol: "trash.circle.fill", help: "Remove from List") { m.remove(job) }
            }
        }
    }

    @ViewBuilder var menu: some View {
        if job.state == .done {
            Button("Play") { m.play(job) }
            Button("Show in Finder") { m.reveal(job) }
            Divider()
        }
        if job.isActive { Button("Stop") { m.cancel(job) } }
        if job.state == .failed || job.state == .cancelled {
            Button(job.state == .cancelled ? "Resume" : "Try Again") { m.retry(job) }
        }
        Button("Copy Link") { m.copyLink(job) }
        Button("Open Link in Browser") { if let u = URL(string: job.url) { NSWorkspace.shared.open(u) } }
        Divider()
        Button("Remove from List") { m.remove(job) }
        if job.state == .done { Button("Move File to Trash") { m.moveToTrash(job) } }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 22))
                .foregroundStyle(Color.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

// MARK: - Empty state

struct EmptyLibrary: View {
    let section: LibrarySection

    var text: (String, String) {
        switch section {
        case .all: return ("No downloads yet", "Copy a video link and it appears above, ready to download.\nYou can also paste one or drag it onto this window.")
        case .active: return ("Nothing downloading", "Downloads you start show their progress here.")
        case .video: return ("No videos yet", "Finished video downloads collect here.")
        case .audio: return ("No audio yet", "Choose Audio before downloading to save just the sound.")
        case .failed: return ("No problems", "Downloads that fail or are stopped show up here.")
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: section == .failed ? "checkmark.seal" : "arrow.down.circle")
                .font(.system(size: 46, weight: .ultraLight))
                .foregroundStyle(.tertiary)
            Text(text.0).font(.title3.weight(.semibold))
            Text(text.1)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Permission sheet

struct PermissionSheet: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow sign-in access").font(.title2.weight(.semibold))
                    Text("Some sites — YouTube, at times — only allow a download when you're signed in. Video Downloader can use your \(m.browser.name) sign-in, but macOS needs your OK once. Only you can give it, in System Settings.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                StepRow(n: 1, text: "Click **Open Full Disk Access**.")
                StepRow(n: 2, text: "Switch on **Video Downloader**. If it's not in the list, click **Show App in Finder** and drag the app into the list.")
                StepRow(n: 3, text: "Click **Reopen App** so the change takes effect.")
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))

            HStack {
                Button("Show App in Finder") { m.revealApp() }
                Spacer()
                Button("Not Now") { dismiss() }
                Button("Reopen App") { m.relaunch() }
                Button("Open Full Disk Access") { m.openPrivacySettings() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 540)
    }
}

struct StepRow: View {
    let n: Int
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundColor(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            Text(.init(text)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
