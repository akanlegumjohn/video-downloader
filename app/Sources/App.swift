// App entry point, menu bar extra, Settings window and notification handling.

import SwiftUI
import AppKit
import Combine
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        DispatchQueue.main.async { AppModel.shared.startServices() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppModel.shared.showMenuBar
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = AppModel.shared.jobs.filter { $0.isRunning }.count
        guard running > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running == 1 ? "A download is still running" : "\(running) downloads are still running"
        alert.informativeText = "If you quit now they stop. You can resume them next time — they pick up where they left off."
        alert.addButton(withTitle: "Keep Downloading")
        alert.addButton(withTitle: "Quit")
        if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        AppModel.shared.stopAllForQuit()
        return .terminateNow
    }

    // Show banners only when the app isn't in front (the window already shows the result).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(NSApp.isActive ? [] : [.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let path = response.notification.request.content.userInfo["path"] as? String ?? ""
        let url = URL(fileURLWithPath: path)
        DispatchQueue.main.async {
            switch response.actionIdentifier {
            case "PLAY": if !path.isEmpty { NSWorkspace.shared.open(url) }
            case "REVEAL": if !path.isEmpty { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            default: NSApp.activate(ignoringOtherApps: true)
            }
        }
        completionHandler()
    }
}

struct VideoDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    private let model = AppModel.shared                       // not observed here on purpose

    var body: some Scene {
        Window("Video Downloader", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Download Link from Clipboard") { model.pasteFromClipboard(start: true) }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("All Downloads") { model.section = .all }.keyboardShortcut("1", modifiers: .command)
                Button("In Progress") { model.section = .active }.keyboardShortcut("2", modifiers: .command)
                Button("Videos") { model.section = .video }.keyboardShortcut("3", modifiers: .command)
                Button("Audio") { model.section = .audio }.keyboardShortcut("4", modifiers: .command)
                Button("Failed") { model.section = .failed }.keyboardShortcut("5", modifiers: .command)
                Divider()
            }
        }

        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

@main
enum Main {
    static func main() {
        if isSnapshotRun { Snapshot.run(); return }
        VideoDownloaderApp.main()
    }
}

// MARK: - Menu bar

/// Menu bar icon (AppKit status item + popover). Shows overall progress while downloading.
final class StatusItemController: NSObject {
    static let shared = StatusItemController()
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var observer: AnyCancellable?

    func setVisible(_ visible: Bool) {
        if visible, item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            it.button?.imagePosition = .imageLeading
            it.button?.target = self
            it.button?.action = #selector(toggle(_:))
            item = it
            popover.behavior = .transient
            popover.animates = true
            popover.contentViewController = NSHostingController(
                rootView: MenuBarPanel().environmentObject(AppModel.shared))
            AppModel.shared.closePopover = { [weak self] in self?.popover.performClose(nil) }
            observer = AppModel.shared.objectWillChange
                .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.refresh() }
            refresh()
        } else if !visible, let it = item {
            popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(it)
            item = nil
            observer = nil
        }
    }

    private func refresh() {
        guard let button = item?.button else { return }
        let running = AppModel.shared.jobs.filter { $0.isRunning }.count
        let symbol = running > 0 ? "arrow.down.circle.fill" : "arrow.down.circle"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Video Downloader")
        img?.isTemplate = true
        button.image = img
        button.title = running > 0 ? " \(Int(AppModel.shared.overallProgress * 100))%" : ""
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject var m: AppModel

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            m.openMainWindow?()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Video Downloader").font(.headline)
                Spacer()
                let n = m.activeJobs.count
                if n > 0 { Text("\(n) active").font(.caption).foregroundStyle(.secondary) }
            }

            if m.linkFromClipboard && !m.link.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Link copied", systemImage: "doc.on.clipboard").font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(clipboardTitle).font(.callout).lineLimit(2)
                    HStack {
                        Button("Ignore") { m.clearLink(); m.closePopover?() }
                        Spacer()
                        Button("Download \(m.pickKind == .audio ? "Audio" : qualityName(m.pickQuality))") {
                            m.addFromLinkBar()
                            m.closePopover?()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
            }

            let active = m.activeJobs
            if active.isEmpty {
                Text("No downloads in progress").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(active.prefix(4)) { job in MiniJobRow(job: job) }
                if active.count > 4 {
                    Text("and \(active.count - 4) more…").font(.caption).foregroundStyle(.secondary)
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 2) {
                MenuRow(title: "Download Link from Clipboard", symbol: "arrow.down.doc") {
                    m.pasteFromClipboard(start: true); m.closePopover?()
                }
                MenuRow(title: "Open Video Downloader", symbol: "macwindow") { m.closePopover?(); showMainWindow() }
                MenuRow(title: "Settings…", symbol: "gearshape") { m.closePopover?(); openSettings() }
                Divider().padding(.vertical, 4)
                MenuRow(title: "Quit", symbol: "power") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    var clipboardTitle: String {
        if case .loaded(let i) = m.preview { return i.title }
        return m.link
    }
}

struct MenuRow: View {
    let title: String, symbol: String, action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct MiniJobRow: View {
    @ObservedObject var job: Job
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.displayTitle).font(.callout).lineLimit(1)
            if job.state == .downloading {
                ProgressView(value: job.progress)
                Text("\(Int(job.progress * 100))%\(job.eta.isEmpty ? "" : " · \(job.eta) left")")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                ProgressView().progressViewStyle(.linear)
                Text(job.state == .queued ? "Waiting in queue" : job.message)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        Form {
            Section("Downloads") {
                Picker("Default type", selection: $m.defaultKind) {
                    ForEach(MediaKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                Picker("Default quality", selection: $m.defaultQuality) {
                    ForEach(standardQualities, id: \.id) { q in Text(q.name).tag(q.id) }
                }
                LabeledContent("Save to") {
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: m.folder.path))
                            .resizable().frame(width: 16, height: 16)
                        Text(m.folder.lastPathComponent)
                        Button("Change…") { m.chooseFolder() }
                    }
                }
                Stepper(value: $m.maxConcurrent, in: 1...4) {
                    Text("Download \(m.maxConcurrent) at a time")
                }
            }

            Section {
                Picker("Use sign-in from", selection: $m.browserID) {
                    ForEach(browsers) { b in Text(b.name).tag(b.id) }
                }
                Toggle("Always use the sign-in", isOn: $m.alwaysSignIn)
                    .disabled(m.browserID == "none")
                if m.browserID != "none" {
                    LabeledContent("Access") {
                        if m.browserBlocked {
                            HStack(spacing: 6) {
                                Text("Not allowed").foregroundStyle(.orange)
                                Button("Fix…") { m.permissionSheetShown = true; NSApp.activate(ignoringOtherApps: true) }
                            }
                        } else if m.browserMissing {
                            Text("\(m.browser.name) not found").foregroundStyle(.orange)
                        } else {
                            Text("Ready").foregroundStyle(.green)
                        }
                    }
                }
            } header: {
                Text("Sign-in")
            } footer: {
                Text("Downloads try without a sign-in first. Your browser sign-in is only used when a site asks for it, unless “Always use the sign-in” is on.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Convenience") {
                Toggle("Pick up video links I copy", isOn: $m.watchClipboard)
                Toggle("Notify me when downloads finish", isOn: $m.notifyWhenDone)
                Toggle("Show in menu bar", isOn: $m.showMenuBar)
            }

            Section {
                LabeledContent("yt-dlp", value: m.ytdlpVersion.isEmpty ? "…" : m.ytdlpVersion)
                Toggle("Update automatically every week", isOn: $m.autoUpdate)
                HStack {
                    Button(m.updating ? "Updating…" : "Check for Updates") { m.updateDownloader() }
                        .disabled(m.updating)
                    if m.updating { ProgressView().controlSize(.small) }
                    if !m.updateMessage.isEmpty { Text(m.updateMessage).foregroundStyle(.secondary) }
                }
            } header: {
                Text("Downloader")
            } footer: {
                Text(lastCheckedText).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 640)
    }

    var lastCheckedText: String {
        guard let d = m.lastUpdateCheck else { return "yt-dlp keeps up with changes on YouTube and other sites. Not checked yet." }
        let f = RelativeDateTimeFormatter()
        return "yt-dlp keeps up with changes on YouTube and other sites. Last checked \(f.localizedString(for: d, relativeTo: Date()))."
    }
}
