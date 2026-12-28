import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private enum Preferences {
        static let warningThresholdPercent = "warningThresholdPercent"
        static let defaultWarningThresholdPercent = 5.0
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: nil, keyEquivalent: "")
    private let warningLevelItem = NSMenuItem(title: "Warning Level: 5% free…", action: nil, keyEquivalent: "")
    private let freeItem = NSMenuItem(title: "Free: —", action: nil, keyEquivalent: "")
    private let usedItem = NSMenuItem(title: "Used: —", action: nil, keyEquivalent: "")
    private let capacityItem = NSMenuItem(title: "Capacity: —", action: nil, keyEquivalent: "")
    private let notificationsOffItem = NSMenuItem(title: "⚠ Notifications are off. Turn On…", action: nil, keyEquivalent: "")
    private var refreshTimer: Timer?
    private var notificationsAuthorized = false
    private var warningState = LowSpaceWarningState()

    private var warningThresholdPercent: Double {
        let storedValue = UserDefaults.standard.double(forKey: Preferences.warningThresholdPercent)
        return min(100, max(0, storedValue))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            Preferences.warningThresholdPercent: Preferences.defaultWarningThresholdPercent
        ])
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        configureMenu()
        requestNotificationAuthorization()
        refresh()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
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

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    private func configureStatusItem() {
        statusItem.autosaveName = "DiskSpaceBar.StatusItem"
        statusItem.isVisible = true

        guard let button = statusItem.button else { return }
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        button.toolTip = "Free space on the system disk"
        button.setAccessibilityLabel("Free disk space")
    }

    private func configureMenu() {
        let menu = NSMenu()
        menu.delegate = self

        for item in [freeItem, usedItem, capacityItem] {
            item.isEnabled = false
            menu.addItem(item)
        }

        notificationsOffItem.action = #selector(openNotificationSettings)
        notificationsOffItem.target = self
        notificationsOffItem.isHidden = true
        menu.addItem(notificationsOffItem)

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "Refresh Now", action: #selector(refreshFromMenu), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        warningLevelItem.action = #selector(changeWarningLevel)
        warningLevelItem.target = self
        menu.addItem(warningLevelItem)

        launchAtLoginItem.action = #selector(toggleLaunchAtLogin)
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Disk Space Bar", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        updateWarningLevelTitle()
        updateLaunchAtLoginState()
    }

    private func refresh() {
        updateNotificationStatus()

        do {
            let snapshot = try DiskSpace.systemVolumeSnapshot()
            let free = DiskSpace.formattedBytes(snapshot.freeBytes)
            let used = DiskSpace.formattedBytes(snapshot.usedBytes)
            let total = DiskSpace.formattedBytes(snapshot.totalBytes)
            let percent = DiskSpace.formattedPercent(snapshot.fractionUsed)

            let warning = snapshot.shouldWarn(freeThresholdPercent: warningThresholdPercent)
            setStatusTitle("\(free) free", warning: warning)
            statusItem.button?.toolTip = "System disk: \(free) free · \(percent) used · warning at \(formattedThreshold) free"
            freeItem.title = "Free: \(free)"
            usedItem.title = "Used: \(used) (\(percent))"
            capacityItem.title = "Capacity: \(total)"

            if notificationsAuthorized {
                if warningState.shouldNotify(isLow: warning) {
                    postLowSpaceNotification(snapshot: snapshot)
                }
            } else {
                warningState.reset()
            }
        } catch {
            setStatusTitle("— free", warning: true)
            statusItem.button?.toolTip = "Disk space is unavailable"
            freeItem.title = "Free: unavailable"
            usedItem.title = "Used: unavailable"
            capacityItem.title = "Capacity: unavailable"
        }

        updateLaunchAtLoginState()
    }

    private var formattedThreshold: String {
        warningThresholdPercent.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    private func updateWarningLevelTitle() {
        warningLevelItem.title = "Warning Level: \(formattedThreshold) free…"
    }

    private func setStatusTitle(_ title: String, warning: Bool) {
        guard let button = statusItem.button else { return }

        let color: NSColor = warning ? .systemRed : .labelColor
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: color,
                .font: NSFont.monospacedDigitSystemFont(
                    ofSize: NSFont.systemFontSize,
                    weight: .medium
                )
            ]
        )
    }

    private func requestNotificationAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, error in
            if let error { NSLog("Notifications unavailable: %@", error.localizedDescription) }
            Task { @MainActor in self?.updateNotificationStatus() }
        }
    }

    /// Checked on every refresh, because notifications can be turned on or off in System Settings at any time.
    private func updateNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                guard let self else { return }
                self.notificationsOffItem.isHidden = status != .denied
                let authorized = status == .authorized || status == .provisional
                guard authorized != self.notificationsAuthorized else { return }
                self.notificationsAuthorized = authorized
                // Start over, so a warning that is already active is delivered once notifications work.
                self.warningState.reset()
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

    private func postLowSpaceNotification(snapshot: DiskSnapshot) {
        let content = UNMutableNotificationContent()
        content.title = "Disk space is low"
        content.body = "Only \(DiskSpace.formattedBytes(snapshot.freeBytes)) (\(DiskSpace.formattedPercent(snapshot.fractionFree))) is free. Your warning level is \(formattedThreshold) free."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func updateLaunchAtLoginState() {
        switch SMAppService.mainApp.status {
        case .enabled:
            launchAtLoginItem.state = .on
            launchAtLoginItem.title = "Launch at Login"
        case .requiresApproval:
            launchAtLoginItem.state = .mixed
            launchAtLoginItem.title = "Launch at Login (Needs Approval)"
        case .notRegistered, .notFound:
            launchAtLoginItem.state = .off
            launchAtLoginItem.title = "Launch at Login"
        @unknown default:
            launchAtLoginItem.state = .off
            launchAtLoginItem.title = "Launch at Login"
        }
    }

    @objc private func refreshFromMenu() {
        refresh()
    }

    @objc private func workspaceDidWake() {
        refresh()
    }

    @objc private func changeWarningLevel() {
        let alert = NSAlert()
        alert.messageText = "Set Free-Space Warning Level"
        alert.informativeText = "The menu-bar text turns red when free disk space reaches or falls below this percentage."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(string: warningThresholdPercent.formatted(.number.precision(.fractionLength(0...1))))
        input.alignment = .right
        input.placeholderString = "5"
        input.toolTip = "A percentage from 0 to 100"

        let percentLabel = NSTextField(labelWithString: "% free")
        let stack = NSStackView(views: [input, percentLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        input.widthAnchor.constraint(equalToConstant: 150).isActive = true
        alert.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = input

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let value = Double(input.stringValue.replacingOccurrences(of: ",", with: ".")),
              (0...100).contains(value) else {
            showInvalidWarningLevelAlert()
            return
        }

        UserDefaults.standard.set(value, forKey: Preferences.warningThresholdPercent)
        warningState.reset()
        updateWarningLevelTitle()
        refresh()
    }

    private func showInvalidWarningLevelAlert() {
        let alert = NSAlert()
        alert.messageText = "Invalid Warning Level"
        alert.informativeText = "Enter a number from 0 to 100."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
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
        updateLaunchAtLoginState()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
