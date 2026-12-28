import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private enum Preferences {
        static let swapWarningGB = "swapWarningGB"
        static let processWarningGB = "processWarningGB"
        static let freeWarningPercent = "freeWarningPercent"
        static let didOfferLaunchAtLogin = "didOfferLaunchAtLogin"
        static let autoRestartWatchman = "autoRestartWatchman"
        static let watchmanLimitGB = "watchmanLimitGB"
    }

    private enum NotificationIDs {
        static let category = "MEMORY_WARNING"
        static let applyFix = "APPLY_FIX"
        static let activityMonitor = "OPEN_ACTIVITY_MONITOR"
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var refreshTimer: Timer?
    private var notificationsAuthorized = false
    private var notificationsDenied = false
    private var notificationState = AlertNotificationState()
    private var watchmanGuard = WatchmanGuard()
    private var swapHistory: [(date: Date, bytes: UInt64)] = []
    private var latest: (snapshot: MemorySnapshot, assessment: Assessment)?

    private var thresholds: Thresholds {
        let defaults = UserDefaults.standard
        return Thresholds(
            swapWarningBytes: UInt64(max(0.5, defaults.double(forKey: Preferences.swapWarningGB)) * Double(1 << 30)),
            processWarningBytes: UInt64(max(0.5, defaults.double(forKey: Preferences.processWarningGB)) * Double(1 << 30)),
            freeWarningPercent: min(100, max(0, defaults.integer(forKey: Preferences.freeWarningPercent)))
        )
    }

    private var watchmanLimitBytes: UInt64 {
        UInt64(max(0.5, UserDefaults.standard.double(forKey: Preferences.watchmanLimitGB)) * Double(1 << 30))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            Preferences.swapWarningGB: Double(Thresholds.default.swapWarningBytes) / Double(1 << 30),
            Preferences.processWarningGB: Double(Thresholds.default.processWarningBytes) / Double(1 << 30),
            Preferences.freeWarningPercent: Thresholds.default.freeWarningPercent,
            Preferences.autoRestartWatchman: false,
            Preferences.watchmanLimitGB: Double(WatchmanGuard.defaultLimitBytes) / Double(1 << 30)
        ])
        NSApp.setActivationPolicy(.accessory)

        statusItem.autosaveName = "MemoryBar.StatusItem"
        statusItem.isVisible = true
        statusItem.button?.setAccessibilityLabel("Memory usage")
        menu.delegate = self
        statusItem.menu = menu

        enableLaunchAtLoginOnFirstRun()
        requestNotificationAuthorization()
        refresh()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: Refresh

    private var isRefreshing = false

    /// Reading ~1000 processes (and running /bin/ps) takes up to a second, so it runs off the main thread.
    private func refresh() {
        updateNotificationStatus()
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            let snapshot = await Task.detached(priority: .utility) { MemoryReader.snapshot() }.value
            self.isRefreshing = false
            self.apply(snapshot)
        }
    }

    private func apply(_ snapshot: MemorySnapshot) {
        swapHistory.append((snapshot.date, snapshot.swapUsedBytes))
        swapHistory.removeAll { snapshot.date.timeIntervalSince($0.date) > 600 }

        let assessment = MemoryAssessor.assess(
            snapshot,
            swapHistory: swapHistory,
            thresholds: thresholds,
            bundleID: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        )
        latest = (snapshot, assessment)

        updateStatusTitle(snapshot: snapshot, level: assessment.level)
        rebuildMenu(snapshot: snapshot, assessment: assessment)

        if notificationsAuthorized,
           notificationState.shouldNotify(level: assessment.level, now: snapshot.date) {
            postWarning(snapshot: snapshot, assessment: assessment)
        }

        restartWatchmanIfNeeded(snapshot)
    }

    private func updateStatusTitle(snapshot: MemorySnapshot, level: AlertLevel) {
        guard let button = statusItem.button else { return }

        var title = "Mem \(MemoryFormat.percent(snapshot.fractionUsed))"
        if snapshot.swapUsedBytes >= 512 << 20 {
            title += " · Swap \(MemoryFormat.short(snapshot.swapUsedBytes))"
        }

        let color: NSColor = switch level {
        case .ok: .labelColor
        case .elevated: .systemOrange
        case .critical: .systemRed
        }
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: color,
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            ]
        )
        button.toolTip = "Memory: \(MemoryFormat.bytes(snapshot.usedBytes)) of \(MemoryFormat.bytes(snapshot.totalBytes)) used · swap \(MemoryFormat.bytes(snapshot.swapUsedBytes)) · pressure \(snapshot.kernelPressure.label)"
    }

    // MARK: Menu

    private func rebuildMenu(snapshot: MemorySnapshot, assessment: Assessment) {
        menu.removeAllItems()

        addInfo("Memory used: \(MemoryFormat.bytes(snapshot.usedBytes)) of \(MemoryFormat.bytes(snapshot.totalBytes)) (\(MemoryFormat.percent(snapshot.fractionUsed)))")
        addInfo("Swap used: \(MemoryFormat.bytes(snapshot.swapUsedBytes))")
        addInfo("Pressure: \(snapshot.kernelPressure.label) · \(snapshot.freePercent)% available")

        if notificationsDenied {
            menu.addItem(.separator())
            addAction("⚠ Notifications are off. Turn On…", #selector(openNotificationSettings), key: "")
        }

        menu.addItem(.separator())

        if assessment.reasons.isEmpty {
            addInfo("✓ No memory warnings")
        } else {
            addInfo(assessment.level == .critical ? "Memory is critical:" : "Early warning:")
            for reason in assessment.reasons {
                addInfo("   • \(reason.text)")
            }
            if let fix = assessment.fix {
                let item = NSMenuItem(title: "Fix: \(fix.title)…", action: #selector(applySuggestedFix), keyEquivalent: "f")
                item.target = self
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        addInfo("Biggest users (click for a fix):")
        for (index, group) in assessment.groups.prefix(8).enumerated() {
            let item = NSMenuItem(
                title: "\(group.label) — \(MemoryFormat.bytes(group.bytes))",
                action: #selector(fixGroup(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            item.indentationLevel = 1
            menu.addItem(item)
        }

        menu.addItem(.separator())
        addAction("Refresh Now", #selector(refreshFromMenu), key: "r")
        addAction("Open Activity Monitor", #selector(openActivityMonitor), key: "")
        let t = thresholds
        addAction(
            "Settings (warn at swap \(MemoryFormat.short(t.swapWarningBytes)), process \(MemoryFormat.short(t.processWarningBytes)), \(t.freeWarningPercent)% available)…",
            #selector(openSettings),
            key: ""
        )

        let watchmanItem = NSMenuItem(
            title: "Restart watchman Automatically at \(MemoryFormat.short(watchmanLimitBytes))",
            action: #selector(toggleAutoRestartWatchman),
            keyEquivalent: ""
        )
        watchmanItem.target = self
        watchmanItem.state = UserDefaults.standard.bool(forKey: Preferences.autoRestartWatchman) ? .on : .off
        menu.addItem(watchmanItem)

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        switch SMAppService.mainApp.status {
        case .enabled:
            loginItem.state = .on
        case .requiresApproval:
            loginItem.state = .mixed
            loginItem.title = "Launch at Login (Needs Approval)"
        default:
            loginItem.state = .off
        }
        menu.addItem(loginItem)

        menu.addItem(.separator())
        addAction("Quit Memory Bar", #selector(quit), key: "q")
    }

    private func addInfo(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func addAction(_ title: String, _ action: Selector, key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    // MARK: Fixes

    @objc private func applySuggestedFix() {
        guard let fix = latest?.assessment.fix else { return }
        perform(fix)
    }

    @objc private func fixGroup(_ sender: NSMenuItem) {
        guard let latest, latest.assessment.groups.indices.contains(sender.tag) else { return }
        let group = latest.assessment.groups[sender.tag]
        let fix = FixAdvisor.fix(
            for: group,
            allProcesses: latest.snapshot.processes,
            myUID: getuid(),
            bundleID: { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        )
        perform(fix, alwaysConfirm: true)
    }

    private func perform(_ fix: Fix, alwaysConfirm: Bool = false) {
        if fix.needsConfirmation || alwaysConfirm {
            let alert = NSAlert()
            alert.messageText = "\(fix.title)?"
            alert.informativeText = fix.explanation
            alert.alertStyle = fix.needsConfirmation ? .warning : .informational
            alert.addButton(withTitle: fix.title)
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        switch fix.action {
        case .quitApp(let bundleID):
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                app.terminate()
            }
        case .terminate(let pids):
            for pid in pids where pid > 1 {
                kill(pid, SIGTERM)
            }
        case .adminKillall(let name):
            // `name` only ever comes from FixAdvisor's fixed list, never from process data.
            let script = "do shell script \"/usr/bin/killall \(name)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
                showError("Could not restart \(name)", error[NSAppleScript.errorMessage] as? String ?? "Unknown error")
            }
        case .shutdownSimulators:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            process.arguments = ["simctl", "shutdown", "all"]
            try? process.run()
        case .openActivityMonitor:
            openActivityMonitor()
        }

        Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    /// The only fix that runs without asking, and only when the user has turned it on.
    private func restartWatchmanIfNeeded(_ snapshot: MemorySnapshot) {
        guard UserDefaults.standard.bool(forKey: Preferences.autoRestartWatchman),
              let restart = watchmanGuard.check(
                  snapshot.processes,
                  limitBytes: watchmanLimitBytes,
                  myUID: getuid(),
                  now: snapshot.date
              ) else { return }

        guard kill(restart.process.pid, restart.force ? SIGKILL : SIGTERM) == 0 else { return }
        NSLog("Stopped watchman (pid %d) at %@%@", restart.process.pid, MemoryFormat.bytes(restart.process.bytes), restart.force ? ", forced" : "")

        guard notificationsAuthorized, !restart.force else { return }
        let content = UNMutableNotificationContent()
        content.title = "Restarting watchman"
        content.body = "It was using \(MemoryFormat.bytes(restart.process.bytes)). It starts again the next time a tool needs it."
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    @objc private func toggleAutoRestartWatchman() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Preferences.autoRestartWatchman), forKey: Preferences.autoRestartWatchman)
        refresh()
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    // MARK: Notifications

    private func requestNotificationAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, error in
            if let error { NSLog("Notifications unavailable: %@", error.localizedDescription) }
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Permission can change in System Settings at any time, and macOS never asks again once it is denied.
    private func updateNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                guard let self else { return }
                let authorized = status == .authorized || status == .provisional
                let changed = authorized != self.notificationsAuthorized || (status == .denied) != self.notificationsDenied
                self.notificationsAuthorized = authorized
                self.notificationsDenied = status == .denied
                guard changed else { return }
                // Start over, so a warning that is already active is delivered once notifications work.
                self.notificationState = AlertNotificationState()
                self.refresh()
            }
        }
    }

    @objc private func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func postWarning(snapshot: MemorySnapshot, assessment: Assessment) {
        let center = UNUserNotificationCenter.current()

        var actions: [UNNotificationAction] = []
        if let fix = assessment.fix {
            actions.append(UNNotificationAction(identifier: NotificationIDs.applyFix, title: "Fix: \(fix.title)", options: [.foreground]))
        }
        actions.append(UNNotificationAction(identifier: NotificationIDs.activityMonitor, title: "Open Activity Monitor", options: [.foreground]))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: NotificationIDs.category, actions: actions, intentIdentifiers: [])
        ])

        let content = UNMutableNotificationContent()
        content.title = assessment.level == .critical ? "Memory is critical" : "Memory is getting tight"
        var lines = assessment.reasons.prefix(3).map(\.text)
        if let culprit = assessment.culprit {
            lines.append("Biggest: \(culprit.label), \(MemoryFormat.bytes(culprit.bytes)).")
        }
        if let fix = assessment.fix {
            lines.append("Suggested fix: \(fix.title).")
        }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.categoryIdentifier = NotificationIDs.category

        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        Task { @MainActor in
            switch action {
            case NotificationIDs.applyFix:
                self.applySuggestedFix()
            case NotificationIDs.activityMonitor:
                self.openActivityMonitor()
            default:
                self.statusItem.button?.performClick(nil)
            }
        }
        completionHandler()
    }

    // MARK: Settings

    @objc private func openSettings() {
        let defaults = UserDefaults.standard
        let swapField = numberField(defaults.double(forKey: Preferences.swapWarningGB))
        let processField = numberField(defaults.double(forKey: Preferences.processWarningGB))
        let freeField = numberField(Double(defaults.integer(forKey: Preferences.freeWarningPercent)))
        let watchmanField = numberField(defaults.double(forKey: Preferences.watchmanLimitGB))
        let watchmanCheckbox = NSButton(checkboxWithTitle: "Restart watchman automatically at", target: nil, action: nil)
        watchmanCheckbox.state = defaults.bool(forKey: Preferences.autoRestartWatchman) ? .on : .off

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Warn when swap reaches"), swapField, NSTextField(labelWithString: "GB")],
            [NSTextField(labelWithString: "Warn when one process reaches"), processField, NSTextField(labelWithString: "GB")],
            [NSTextField(labelWithString: "Warn when available memory falls to"), freeField, NSTextField(labelWithString: "%")],
            [watchmanCheckbox, watchmanField, NSTextField(labelWithString: "GB")]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.frame = NSRect(x: 0, y: 0, width: 380, height: 120)

        let alert = NSAlert()
        alert.messageText = "Memory Bar Settings"
        alert.informativeText = "The menu bar turns orange and you get a notification when a warning level is reached. It turns red when macOS itself reports memory pressure."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = grid
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = swapField

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let swap = parse(swapField), swap > 0,
              let process = parse(processField), process > 0,
              let free = parse(freeField), (0...100).contains(free),
              let watchman = parse(watchmanField), watchman > 0 else {
            showError("Invalid Settings", "Enter sizes above 0 GB and a percentage from 0 to 100.")
            return
        }

        defaults.set(swap, forKey: Preferences.swapWarningGB)
        defaults.set(process, forKey: Preferences.processWarningGB)
        defaults.set(Int(free.rounded()), forKey: Preferences.freeWarningPercent)
        defaults.set(watchman, forKey: Preferences.watchmanLimitGB)
        defaults.set(watchmanCheckbox.state == .on, forKey: Preferences.autoRestartWatchman)
        notificationState = AlertNotificationState()
        refresh()
    }

    private func numberField(_ value: Double) -> NSTextField {
        let field = NSTextField(string: value.formatted(.number.precision(.fractionLength(0...1))))
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 70).isActive = true
        return field
    }

    private func parse(_ field: NSTextField) -> Double? {
        Double(field.stringValue.replacingOccurrences(of: ",", with: "."))
    }

    // MARK: Launch at login

    private func enableLaunchAtLoginOnFirstRun() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Preferences.didOfferLaunchAtLogin) else { return }
        defaults.set(true, forKey: Preferences.didOfferLaunchAtLogin)
        if SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
            if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                NSWorkspace.shared.open(settingsURL)
            }
        }
        refresh()
    }

    @objc private func refreshFromMenu() {
        refresh()
    }

    @objc private func workspaceDidWake() {
        refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
