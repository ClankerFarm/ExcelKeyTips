import AppKit
import ApplicationServices

/// Passive AXObserver for ONE Excel pid: menu opened / closed notifications. Main thread only.
final class AXWatcher {
    var onMenuOpened: ((AXUIElement) -> Void)?
    var onMenuClosed: ((AXUIElement) -> Void)?

    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var source: CFRunLoopSource?

    var isRunning: Bool { observer != nil }

    deinit { stop() }

    func start(pid: pid_t) {
        guard observer == nil else { return }
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon = refcon else { return }
            let watcher = Unmanaged<AXWatcher>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            // Delivered on the main run loop; only forward the element.
            if name == kAXMenuOpenedNotification {
                watcher.onMenuOpened?(element)
            } else if name == kAXMenuClosedNotification {
                watcher.onMenuClosed?(element)
            }
        }
        var obs: AXObserver?
        guard AXObserverCreate(pid, callback, &obs) == .success, let o = obs else {
            Diagnostics.shared.log("AXObserverCreate failed pid=\(pid)")
            return
        }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let r1 = AXObserverAddNotification(o, app, kAXMenuOpenedNotification as CFString, refcon)
        let r2 = AXObserverAddNotification(o, app, kAXMenuClosedNotification as CFString, refcon)
        let src = AXObserverGetRunLoopSource(o)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        observer = o
        appElement = app
        source = src
        Diagnostics.shared.log("AXWatcher started pid=\(pid) opened=\(r1.rawValue) closed=\(r2.rawValue)")
    }

    func stop() {
        guard let o = observer else { return }
        if let app = appElement {
            _ = AXObserverRemoveNotification(o, app, kAXMenuOpenedNotification as CFString)
            _ = AXObserverRemoveNotification(o, app, kAXMenuClosedNotification as CFString)
        }
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode) }
        observer = nil
        appElement = nil
        source = nil
        Diagnostics.shared.log("AXWatcher stopped")
    }
}
