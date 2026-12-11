import AppKit
import ApplicationServices

/// Watches Excel activation and owns the (single) CGEvent tap, which exists only while Excel is frontmost.
final class ExcelMonitor {
    static let excelBundleID = "com.microsoft.Excel"

    enum TapState {
        case active
        case notFrontmost
        case disabled
        case failed
    }

    let engine: KeyTipEngine
    private(set) var enabled = true
    private var excelFrontmost = false
    private(set) var tapState: TapState = .notFrontmost {
        didSet { if oldValue != tapState && tapState == .failed { Diagnostics.shared.writeStatus() } }
    }
    var isExcelFrontmost: Bool { excelFrontmost }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private let watcher = AXWatcher()
    private var mouseMonitor: Any?

    init(engine: KeyTipEngine) {
        self.engine = engine
        watcher.onMenuOpened = { [weak engine] menu in engine?.menuOpened(menu) }
        watcher.onMenuClosed = { [weak engine] el in engine?.menuClosed(el) }
        watcher.onWatchedElementDestroyed = { [weak engine] in engine?.containerMayBeGone() }
        watcher.onFocusedWindowChanged = { [weak engine] in engine?.containerMayBeGone() }
        engine.onWatchContainer = { [weak watcher] el in watcher?.watch(el) }
        engine.onEngagedChanged = { [weak self] engaged in
            if engaged { self?.installMouseMonitor() } else { self?.removeMouseMonitor() }
        }
    }

    deinit { removeTap() }

    // MARK: Workspace notifications

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        func excelApp(_ n: Notification) -> NSRunningApplication? {
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            return app?.bundleIdentifier == ExcelMonitor.excelBundleID ? app : nil
        }
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = excelApp(n) { self?.excelActivated(app) }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if excelApp(n) != nil { self?.excelGone() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if excelApp(n) != nil { self?.excelGone() }
        })
        // Excel may already be frontmost at launch.
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == ExcelMonitor.excelBundleID {
            excelActivated(front)
        }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        engine.enabled = on
        if on {
            refresh()
        } else {
            engine.cancelScanWindow()
            removeTap()
        }
    }

    /// Installs the tap if Excel is frontmost and it is missing (e.g. after Accessibility was granted).
    func refresh() {
        if enabled && excelFrontmost && tap == nil {
            installTap()
        } else if enabled && !excelFrontmost && tap == nil {
            tapState = .notFrontmost
        } else if !enabled && tap == nil {
            tapState = .disabled
        }
    }

    private func excelActivated(_ app: NSRunningApplication) {
        excelFrontmost = true
        engine.excelPID = app.processIdentifier
        Diagnostics.shared.log("Excel activated pid=\(app.processIdentifier)")
        guard enabled else {
            tapState = .disabled
            return
        }
        installTap()
        // No scan here: tips appear only after a native KeyTip key sequence (Option → H → B …),
        // never for a dropdown opened with the mouse.
    }

    private func excelGone() {
        Diagnostics.shared.log("Excel gone")
        excelFrontmost = false
        removeTap()
        engine.excelDeactivated()
    }

    // MARK: Event tap

    private func installTap() {
        guard tap == nil else { return }
        let mask: CGEventMask =
            (CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)) |
            (CGEventMask(1) << CGEventMask(CGEventType.flagsChanged.rawValue))
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<ExcelMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            return monitor.handle(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            NSLog("ExcelKeyTips: could not create event tap (Accessibility permission missing?)")
            tapState = .failed
            Diagnostics.shared.log("tapCreate FAILED AXIsProcessTrusted=\(AXIsProcessTrusted())")
            return
        }
        guard let src = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            tapState = .failed
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = src
        tapState = .active
        Diagnostics.shared.log("tap created")
        if let pid = engine.excelPID { watcher.start(pid: pid) }
    }

    // MARK: Passive mouse monitor (only while the engine is engaged)

    private func installMouseMonitor() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if Thread.isMainThread {
                self?.engine.handleMouseDown()
            } else {
                DispatchQueue.main.async { self?.engine.handleMouseDown() }
            }
        }
    }

    private func removeMouseMonitor() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
    }

    private func removeTap() {
        let hadTap = tap != nil
        watcher.stop()
        removeMouseMonitor()
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false) }
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        if let port = tap { CFMachPortInvalidate(port) }
        tap = nil
        source = nil
        tapState = enabled ? .notFrontmost : .disabled
        if hadTap { Diagnostics.shared.log("tap removed") }
    }

    /// Runs on the main run loop; keep it fast. Returns nil only to swallow a matched tip letter.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Diagnostics.shared.log(type == .tapDisabledByTimeout ? "tapDisabledByTimeout" : "tapDisabledByUserInput")
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            engine.resetAfterTapInterruption()
            tapState = .active
        case .keyDown:
            // Idle fast path: nothing to do unless a scan window or tips are active.
            if !engine.isEngaged { return Unmanaged.passUnretained(event) }
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let optionDown = event.flags.contains(.maskAlternate)
            let commandDown = event.flags.contains(.maskCommand)
            let controlDown = event.flags.contains(.maskControl)
            // Layout-aware character, unaffected by Option.
            let char = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased()
            let swallowed = engine.handleKeyDown(keyCode: code, char: char, optionDown: optionDown, flags: event.flags, event: event)
            Diagnostics.shared.log("keyDown keyCode=\(code) char=\(char ?? "nil") optionDown=\(optionDown) cmd=\(commandDown) ctrl=\(controlDown) swallowed=\(swallowed)")
            if swallowed { return nil }
        case .flagsChanged:
            let optionDown = event.flags.contains(.maskAlternate)
            if optionDown != engine.optionIsDown {
                Diagnostics.shared.log("flagsChanged optionDown=\(optionDown)")
                engine.handleFlagsChanged(optionDown: optionDown)
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
