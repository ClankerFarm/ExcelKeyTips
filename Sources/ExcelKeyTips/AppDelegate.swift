import AppKit
import ApplicationServices
import ServiceManagement

/// Menu-bar UI and app wiring.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SettingsHost {
    private let engine = KeyTipEngine()
    private lazy var monitor = ExcelMonitor(engine: engine)
    private let fnSwitcher = FnKeySwitcher()
    private var termSource: DispatchSourceSignal?
    private var statusItem: NSStatusItem!

    private let enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
    private let accessItem = NSMenuItem(title: "", action: #selector(grantAccessibility), keyEquivalent: "")
    private let tapStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let recordDiagnosticsItem = NSMenuItem(title: "", action: #selector(toggleDiagnosticsRecording), keyEquivalent: "")
    private let revealDiagnosticsItem = NSMenuItem(title: "Reveal Diagnostics Folder", action: #selector(revealDiagnosticsFolder), keyEquivalent: "")
    private let diagnosticsItem = NSMenuItem(title: "Diagnostics", action: nil, keyEquivalent: "")
    private let tapStatusSeparator = NSMenuItem.separator()
    private let autoDiagItem = NSMenuItem(title: "Auto-Save Failed Attempts", action: #selector(toggleAutoDiag), keyEquivalent: "")
    private let updater = Updater()
    private let updateAvailableItem = NSMenuItem(title: "Update Available \u{2014} Install", action: #selector(installAvailableUpdate), keyEquivalent: "")
    private let tokenItem = NSMenuItem(title: "GitHub Token\u{2026}", action: #selector(editGitHubToken), keyEquivalent: "")
    private let versionsItem = NSMenuItem(title: "Install Version", action: nil, keyEquivalent: "")
    private let versionsMenu = NSMenu(title: "Install Version")
    private var trustTimer: Timer?
    private var setupController: SetupWindowController?
    private var settingsController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["enabled": true, "bordersLayout": BordersLayout.standard.rawValue, "autoDiag": false])
        let defaults = UserDefaults.standard
        engine.layout = BordersLayout(rawValue: defaults.string(forKey: "bordersLayout") ?? "") ?? .standard

        updater.onChange = { [weak self] in self?.refreshMenu() }
        fnSwitcher.start()
        restoreFnKeysOnSIGTERM()
        Diagnostics.shared.headerProvider = { [weak self] in self?.diagnosticsHeader() ?? [] }
        buildStatusItem()
        buildMainMenu()
        monitor.start()
        monitor.setEnabled(defaults.bool(forKey: "enabled"))
        refreshMenu()
        startTrustPollingIfNeeded()

        if !defaults.bool(forKey: "didShowSetup") || !AXIsProcessTrusted() {
            defaults.set(true, forKey: "didShowSetup")
            showSetup()
        }
    }

    // MARK: Menu

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "keyboard.badge.ellipsis", accessibilityDescription: "ExcelKeyTips")
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "ExcelKeyTips")
        image?.isTemplate = true
        statusItem.button?.image = image
        if image == nil { statusItem.button?.title = "KT" }

        // Kept short on purpose: everything else is in Settings (⌘,).
        let menu = NSMenu()
        menu.delegate = self
        for item in [enabledItem, accessItem, recordDiagnosticsItem, revealDiagnosticsItem, autoDiagItem,
                     updateAvailableItem, tokenItem] { item.target = self }
        updateAvailableItem.isHidden = true

        tapStatusItem.isEnabled = false
        menu.addItem(updateAvailableItem)
        menu.addItem(tapStatusItem)
        menu.addItem(tapStatusSeparator)
        menu.addItem(enabledItem)
        // Shown only while the permission is missing: without it nothing works.
        menu.addItem(accessItem)
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        // Beta testers only (Settings ▸ Receive Beta Updates).
        versionsItem.submenu = versionsMenu
        menu.addItem(versionsItem)

        // Hidden backend tool: shown only when Option is held while opening the menu.
        let diagnosticsMenu = NSMenu(title: "Diagnostics")
        diagnosticsMenu.addItem(recordDiagnosticsItem)
        diagnosticsMenu.addItem(revealDiagnosticsItem)
        diagnosticsMenu.addItem(autoDiagItem)
        diagnosticsItem.submenu = diagnosticsMenu
        menu.addItem(diagnosticsItem)
        menu.addItem(.separator())

        // GitHub Token… is only for a private repo; the repo is public, so it is left out of the menu.
        let about = NSMenuItem(title: "About ExcelKeyTips", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let quit = NSMenuItem(title: "Quit ExcelKeyTips", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.menu = menu
    }

    /// A menu bar app has no visible main menu, but its key equivalents still work while one of
    /// its windows is in front: ⌘, opens Settings, ⌘W closes the window, ⌘Q quits.
    private func buildMainMenu() {
        let appMenu = NSMenu()
        let about = NSMenuItem(title: "About ExcelKeyTips", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        let settings = NSMenuItem(title: "Settings\u{2026}", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(NSMenuItem(title: "Quit ExcelKeyTips", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let main = NSMenu()
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    private func refreshMenu() {
        switch monitor.tapState {
        case .active:
            tapStatusItem.title = "Event tap: active"
        case .notFrontmost:
            tapStatusItem.title = "Event tap: off (Excel not frontmost)"
        case .disabled:
            tapStatusItem.title = "Event tap: off (disabled)"
        case .failed:
            tapStatusItem.title = "Event tap: FAILED — Accessibility not effective"
        }
        enabledItem.state = monitor.enabled ? .on : .off
        accessItem.title = "Grant Accessibility Access\u{2026}"
        accessItem.isHidden = AXIsProcessTrusted()
        recordDiagnosticsItem.title = Diagnostics.shared.isManualRecording
            ? "Stop Recording & Save"
            : "Record Next Attempt (30 s)"
        autoDiagItem.state = Diagnostics.shared.autoEnabled ? .on : .off
        versionsItem.isHidden = !updater.betaEnabled
        rebuildVersionsMenu()
        if let latest = updater.latestVersionString {
            updateAvailableItem.title = "Update Available \u{2014} Install \(latest)"
        }
        updateAvailableItem.isHidden = !updater.updateAvailable
        settingsController?.reload()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
        // Diagnostics are a hidden backend tool: shown only when Option is held while opening the menu.
        // The tap status line also shows by itself if the keyboard hook failed.
        let dev = NSEvent.modifierFlags.contains(.option)
        diagnosticsItem.isHidden = !dev
        tapStatusItem.isHidden = !dev && monitor.tapState != .failed
        tapStatusSeparator.isHidden = tapStatusItem.isHidden
        updater.checkIfStale()
        if updater.betaEnabled { updater.refreshReleasesIfStale() }
    }

    // MARK: Actions

    @objc private func toggleEnabled() {
        let on = !monitor.enabled
        UserDefaults.standard.set(on, forKey: "enabled")
        monitor.setEnabled(on)
        refreshMenu()
    }

    // MARK: Settings (SettingsHost)

    @objc private func showSettings() {
        if settingsController == nil { settingsController = SettingsWindowController(host: self) }
        settingsController?.show()
    }

    var bordersLayout: BordersLayout { engine.layout }

    func setBordersLayout(_ layout: BordersLayout) {
        engine.layout = layout
        UserDefaults.standard.set(layout.rawValue, forKey: "bordersLayout")
        setupController?.reload()
        refreshMenu()
    }

    var swapFnInExcel: Bool { fnSwitcher.enabled }

    func setSwapFnInExcel(_ on: Bool) {
        fnSwitcher.setEnabled(on)
        refreshMenu()
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("ExcelKeyTips: launch-at-login change failed: \(error)")
        }
        refreshMenu()
    }

    var betaUpdates: Bool { updater.betaEnabled }

    func showShortcuts() { showSetup() }

    func applicationWillTerminate(_ notification: Notification) {
        fnSwitcher.stop()
    }

    /// The updater and `./build.sh install` stop the app with SIGTERM, which skips
    /// applicationWillTerminate: put the user's fn key setting back before exiting.
    private func restoreFnKeysOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.fnSwitcher.stop()
            exit(0)
        }
        source.resume()
        termSource = source
    }

    @objc private func toggleDiagnosticsRecording() {
        if Diagnostics.shared.isManualRecording {
            Diagnostics.shared.stop()
        } else {
            Diagnostics.shared.arm(header: diagnosticsHeader()) {
                NSRunningApplication.runningApplications(withBundleIdentifier: ExcelMonitor.excelBundleID)
                    .first?.processIdentifier
            }
            Diagnostics.shared.log("diagnostics recording armed")
        }
        refreshMenu()
    }

    private func diagnosticsHeader() -> [String] {
        let formatter = ISO8601DateFormatter()
        let excel = NSRunningApplication.runningApplications(withBundleIdentifier: ExcelMonitor.excelBundleID).first
        return [
            "date: \(formatter.string(from: Date()))",
            "app version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")",
            "macOS version: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "bundle path: \(Bundle.main.bundlePath)",
            "AXIsProcessTrusted: \(AXIsProcessTrusted())",
            "CGPreflightListenEventAccess: \(CGPreflightListenEventAccess())",
            "CGPreflightPostEventAccess: \(CGPreflightPostEventAccess())",
            "enabled: \(monitor.enabled)",
            "layout: \(engine.layout.rawValue)",
            "swap fn in Excel: \(fnSwitcher.enabled) (swapped now: \(fnSwitcher.isSwapped))",
            "Excel running: \(excel != nil)",
            "Excel frontmost: \(monitor.isExcelFrontmost)",
            "Excel pid: \(excel?.processIdentifier.description ?? "none")",
            "tap state: \(tapStateDescription)"
        ]
    }

    @objc private func toggleAutoDiag() {
        Diagnostics.shared.autoEnabled.toggle()
        refreshMenu()
    }

    @objc private func revealDiagnosticsFolder() {
        let folder = Diagnostics.shared.directory
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private var tapStateDescription: String {
        switch monitor.tapState {
        case .active: return "active"
        case .notFrontmost: return "notFrontmost"
        case .disabled: return "disabled"
        case .failed: return "failed"
        }
    }

    @objc func grantAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startTrustPollingIfNeeded()
    }

    @objc private func showSetup() {
        if setupController == nil { setupController = SetupWindowController() }
        setupController?.show()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.\(build)"
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: "\(version) (build \(build))"
        ])
    }

    // MARK: Updates

    private func confirmAndInstall() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Install \(updater.latestVersionString ?? "the update") now?"
        alert.informativeText = "ExcelKeyTips will restart."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { updater.install() }
    }

    @objc private func editGitHubToken() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "GitHub Token"
        alert.informativeText = updater.hasToken
            ? "A token is stored in your Keychain. Paste a new one to replace it, or remove it."
            : "Paste a GitHub token with read access to the update repository."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        switch alert.runModal() {
        case .alertFirstButtonReturn: updater.saveToken(field.stringValue)
        case .alertSecondButtonReturn: updater.removeToken()
        default: break
        }
    }

    @objc private func installAvailableUpdate() { confirmAndInstall() }

    /// Beta testers: every release (stable and pre-release), newest first; the running one is ticked.
    private func rebuildVersionsMenu() {
        versionsMenu.removeAllItems()
        if updater.releases.isEmpty {
            let loading = NSMenuItem(title: "Loading versions\u{2026}", action: nil, keyEquivalent: "")
            loading.isEnabled = false
            versionsMenu.addItem(loading)
            return
        }
        for (index, release) in updater.releases.enumerated() {
            let item = NSMenuItem(title: release.displayName, action: #selector(pickVersion(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = updater.isInstalled(release) ? .on : .off
            versionsMenu.addItem(item)
        }
    }

    @objc private func pickVersion(_ sender: NSMenuItem) {
        guard updater.releases.indices.contains(sender.tag) else { return }
        let release = updater.releases[sender.tag]
        if updater.isInstalled(release) { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Install \(release.displayName)?"
        var info = "ExcelKeyTips will restart."
        if release.prerelease { info += " This is a beta version and may have bugs." }
        if release.key < updater.localKey {
            info += " It is older than the version you have now; Check for Updates will offer the newer one again."
        }
        if release.key < Updater.VersionKey(major: 1, minor: 0, patch: 7, stable: true, beta: 0) {
            info += " Versions before 1.0.7 have no beta menu, so you will only get regular updates until you update again."
        }
        alert.informativeText = info
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { updater.install(release: release) }
    }

    func requestBetaUpdates(_ on: Bool) {
        guard on != updater.betaEnabled else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if updater.betaEnabled {
            alert.messageText = "Stop receiving beta updates?"
            alert.informativeText = "You keep the version you have now. The next update you are offered will be a regular release newer than it."
            alert.addButton(withTitle: "Stop Beta Updates")
        } else {
            alert.messageText = "Receive beta updates?"
            alert.informativeText = "Beta versions are pre-releases for testing. They arrive through Check for Updates like regular updates, but they may have bugs. You can turn this off at any time."
            alert.addButton(withTitle: "Receive Beta Updates")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        updater.betaEnabled.toggle()
        refreshMenu()
        checkForUpdates()
    }

    @objc func checkForUpdates() {
        updater.check { [weak self] available, error in
            guard let self = self else { return }
            self.refreshMenu()
            if let error = error {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Could not check for updates"
                alert.informativeText = error
                alert.runModal()
            } else if available {
                self.confirmAndInstall()
            } else {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                let shown = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.\(self.updater.localVersion)"
                alert.messageText = "ExcelKeyTips \(shown) is up to date"
                alert.runModal()
            }
        }
    }

    // MARK: Accessibility polling (only while permission is missing)

    private func startTrustPollingIfNeeded() {
        guard trustTimer == nil, !AXIsProcessTrusted() else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self = self, AXIsProcessTrusted() else { return }
            timer.invalidate()
            self.trustTimer = nil
            self.monitor.refresh()
            self.refreshMenu()
        }
    }
}
