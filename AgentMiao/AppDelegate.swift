import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    let config = ConfigStore.shared
    let settingsTabModel = SettingsTabModel()
    let requestsUIState = RequestsUIState()
    private let watcher = StateWatcher()
    /// Independent module: detects pending file-safety approvals via audit spool.
    private let auditWatcher = AuditWatcher()
    private var statusController: StatusItemController!
    private var cancellables = Set<AnyCancellable>()
    private let requestScheduler = RequestScheduler()
    let relayScheduler = RelayScheduler()
    private lazy var settingsWindowTitle = NSLocalizedString("AgentMiao Settings", comment: "")
    private lazy var statusBarTitle = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "AgentMiao"

    /// Live sessions reported by hooks (sessions/<id>.json).
    private var sessions: [String: AgentStatus] = [:]
    /// One transcript tailer per session; detects pending AskUserQuestion.
    private var questionWatchers: [String: TranscriptWatcher] = [:]

    private(set) var currentStatus = AgentStatus(state: .available)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        AppLogger.shared.log(.system, "AgentMiao launched v\(version) (\(build))")

        statusController = StatusItemController()
        statusController.onOpenSettings = { [weak self] in self?.showSettings() }
        statusController.onTogglePush = { [weak self] in
            guard let self else { return }
            self.config.pushEnabled.toggle()
            self.statusController.update(status: self.currentStatus, config: self.config)
        }
        statusController.onQuit = { NSApp.terminate(nil) }

        WebhookPusher.shared.onResult = { [weak self] text in
            self?.statusController.updateLastPush(text)
        }

        sessions = watcher.readAll()
        syncQuestionWatchers()
        currentStatus = effectiveStatus()
        statusController.update(status: currentStatus, config: config)

        requestScheduler.start { [weak self] in self?.currentStatus ?? AgentStatus(state: .available) }
        if config.relayEnabled { relayScheduler.start() }

        watcher.onChange = { [weak self] in
            self?.refreshFromHooks()
        }
        watcher.start()

        auditWatcher.onPendingChange = { [weak self] _ in
            guard let self else { return }
            self.applyStatus(self.effectiveStatus())
        }
        auditWatcher.start()

        config.$heartbeatInterval
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.requestScheduler.reschedule() }
            .store(in: &cancellables)
        config.$webRequests
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.requestScheduler.reschedule() }
            .store(in: &cancellables)
        config.$pushEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.statusController.update(status: self.currentStatus, config: self.config)
            }
            .store(in: &cancellables)
        config.$relayEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled { self.relayScheduler.start() } else { self.relayScheduler.stop() }
            }
            .store(in: &cancellables)
        config.$dataSources
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.relayScheduler.reschedule() }
            .store(in: &cancellables)
        config.$relayTasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.relayScheduler.reschedule() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSWindow.didUpdateNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self,
                      let window = note.object as? NSWindow else { return }
                if window.className == "NSStatusBarWindow" {
                    guard window.title != self.statusBarTitle else { return }
                    window.title = self.statusBarTitle
                } else if Self.isSettingsWindow(window), window.title != self.settingsWindowTitle {
                    window.title = self.settingsWindowTitle
                }
            }
            .store(in: &cancellables)

        if !config.hooksAutoInstalled {
            installHooks(showAlert: false) { [weak self] success in
                guard let self, success else { return }
                self.config.hooksAutoInstalled = true
            }
        }

#if DEBUG
        // UI verification hook (verify-agentmiao): opens Settings and optionally
        // selects a tab on launch. Inert unless the test plist keys are set.
        let uiDefaults = UserDefaults.standard
        if let tab = uiDefaults.string(forKey: "uiTestTab"),
           let selected = SettingsTabModel.Tab(rawValue: tab) {
            settingsTabModel.selectedTab = selected
        }
        if uiDefaults.bool(forKey: "uiTestOpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.showSettings() }
        }
#endif
    }

    /// Closing any window must never quit the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        requestScheduler.stop()
        relayScheduler.stop()
        AppLogger.shared.log(.system, "AgentMiao terminated")
    }

    // MARK: - State handling

    /// Hooks delivered new session files; re-read and re-aggregate.
    private func refreshFromHooks() {
        sessions = watcher.readAll()
        syncQuestionWatchers()
        applyStatus(effectiveStatus())
    }

    /// Keep one TranscriptWatcher per live session (with a transcript path).
    private func syncQuestionWatchers() {
        for sid in questionWatchers.keys where sessions[sid] == nil {
            questionWatchers[sid]?.stop()
            questionWatchers.removeValue(forKey: sid)
        }
        for (sid, status) in sessions where !status.transcriptPath.isEmpty {
            if let existing = questionWatchers[sid] {
                if existing.watchedPath != status.transcriptPath {
                    existing.watch(url: URL(fileURLWithPath: status.transcriptPath))
                }
            } else {
                let tailer = TranscriptWatcher()
                tailer.onPendingChange = { [weak self] _ in
                    guard let self else { return }
                    self.applyStatus(self.effectiveStatus())
                }
                tailer.watch(url: URL(fileURLWithPath: status.transcriptPath))
                questionWatchers[sid] = tailer
            }
        }
    }

    /// Aggregate: any pending question (AskUserQuestion or file-safety
    /// approval) wins; then any WORKING; else AVAILABLE.
    private func effectiveStatus() -> AgentStatus {
        for (sid, tailer) in questionWatchers where tailer.isPending {
            if var status = sessions[sid] {
                status.state = .question
                return status
            }
        }
        if let approval = auditWatcher.pendingApprovals.values.sorted(by: { $0.since > $1.since }).first {
            var status: AgentStatus
            if !approval.sessionID.isEmpty, let session = sessions[approval.sessionID] {
                status = session
            } else if !approval.sessionID.isEmpty {
                status = AgentStatus(state: .available, sessionID: approval.sessionID)
            } else {
                status = sessions.values.first(where: { $0.state == .working }) ?? sessions.values.first ?? AgentStatus(state: .available)
            }
            status.state = .question
            return status
        }
        if let working = sessions.values.first(where: { $0.state == .working }) {
            return working
        }
        if var any = sessions.values.first {
            any.state = .available
            return any
        }
        return AgentStatus(state: .available)
    }

    private func applyStatus(_ status: AgentStatus) {
        let changed = status != currentStatus
        if changed {
            AppLogger.shared.log(.state, "\(currentStatus.state.rawValue) -> \(status.state.rawValue) session=\(status.sessionID) message=\(status.message)")
        }
        currentStatus = status
        statusController.update(status: status, config: config)
        if changed {
            requestScheduler.fireStateChange(status: status)
        }
    }

    // MARK: - Settings window

    func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI owns the Settings scene. Trigger the standard Settings menu
        // action instead of hosting SettingsView in a hand-made NSWindow.
        let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
        if let item = items.first(where: { $0.keyEquivalent == "," }), let action = item.action {
            NSApp.sendAction(action, to: item.target, from: nil)
            AppLogger.shared.log(.ui, "settings window opened")
        } else {
            AppLogger.shared.log(.ui, "settings menu action unavailable")
        }
    }

    private static func isSettingsWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && window.className != "NSStatusBarWindow"
    }

    // MARK: - Hooks installation

    func installHooks(showAlert: Bool = true, completion: ((Bool) -> Void)? = nil) {
        AppLogger.shared.log(.system, "hooks installation started")
        guard let script = Bundle.main.path(forResource: "install_hooks", ofType: "sh") else {
            AppLogger.shared.log(.system, "hooks installation failed: install_hooks.sh not found in app bundle")
            if showAlert { showHookAlert(success: false, detail: "install_hooks.sh not found in app bundle") }
            completion?(false)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let success = process.terminationStatus == 0
            AppLogger.shared.log(.system, "hooks installation exit=\(process.terminationStatus)")
            if showAlert { showHookAlert(success: success, detail: output) }
            completion?(success)
        } catch {
            AppLogger.shared.log(.system, "hooks installation failed: \(error.localizedDescription)")
            if showAlert { showHookAlert(success: false, detail: error.localizedDescription) }
            completion?(false)
        }
    }

    private func showHookAlert(success: Bool, detail: String) {
        let alert = NSAlert()
        alert.messageText = success
            ? NSLocalizedString("Hooks installed successfully.", comment: "")
            : NSLocalizedString("Hook installation failed", comment: "")
        alert.informativeText = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.alertStyle = success ? .informational : .warning
        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
