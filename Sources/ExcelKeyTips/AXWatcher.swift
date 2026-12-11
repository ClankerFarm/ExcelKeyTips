import AppKit
import ApplicationServices

/// Passive AXObserver for ONE Excel pid. Main thread only.
/// - app level: menu opened / menu closed / focused window changed;
/// - element level: \"destroyed\" for the one container that has tips on it, so the tips go the
///   moment Excel removes the dropdown instead of waiting for the next poll.
final class AXWatcher {
    var onMenuOpened: ((AXUIElement) -> Void)?
    var onMenuClosed: ((AXUIElement) -> Void)?
    var onFocusedWindowChanged: (() -> Void)?
    var onWatchedElementDestroyed: (() -> Void)?

    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var source: CFRunLoopSource?
    private var watched: AXUIElement?

    private static let appNotifications = [kAXMenuOpenedNotification, kAXMenuClosedNotification,
                                           kAXFocusedWindowChangedNotification]

    var isRunning: Bool { observer != nil }

    deinit { stop() }

    func start(pid: pid_t) {
        guard observer == nil else { return }
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon = refcon else { return }
            let watcher = Unmanaged<AXWatcher>.fromOpaque(refcon).takeUnretainedValue()
            // Delivered on the main run loop; only forward.
            switch notification as String {
            case kAXMenuOpenedNotification: watcher.onMenuOpened?(element)
            case kAXMenuClosedNotification: watcher.onMenuClosed?(element)
            case kAXFocusedWindowChangedNotification: watcher.onFocusedWindowChanged?()
            case kAXUIElementDestroyedNotification: watcher.onWatchedElementDestroyed?()
            default: break
            }
        }
        var obs: AXObserver?
        guard AXObserverCreate(pid, callback, &obs) == .success, let o = obs else {
            Diagnostics.shared.log("AXObserverCreate failed pid=\(pid)")
            return
        }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let results = AXWatcher.appNotifications.map { AXObserverAddNotification(o, app, $0 as CFString, refcon).rawValue }
        let src = AXObserverGetRunLoopSource(o)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
        observer = o
        appElement = app
        source = src
        Diagnostics.shared.log("AXWatcher started pid=\(pid) registrations=\(results)")
    }

    /// Watch one element for destruction (nil = stop watching). Replaces the previous one.
    func watch(_ element: AXUIElement?) {
        guard let o = observer else { return }
        if let old = watched {
            if let new = element, CFEqual(old, new) { return }
            _ = AXObserverRemoveNotification(o, old, kAXUIElementDestroyedNotification as CFString)
            watched = nil
        }
        guard let el = element else { return }
        let r = AXObserverAddNotification(o, el, kAXUIElementDestroyedNotification as CFString,
                                          Unmanaged.passUnretained(self).toOpaque())
        if r == .success { watched = el }
        Diagnostics.shared.log("AXWatcher watch container destroyed=\(r.rawValue)")
    }

    func stop() {
        guard let o = observer else { return }
        if let old = watched { _ = AXObserverRemoveNotification(o, old, kAXUIElementDestroyedNotification as CFString) }
        if let app = appElement {
            for n in AXWatcher.appNotifications { _ = AXObserverRemoveNotification(o, app, n as CFString) }
        }
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode) }
        observer = nil
        appElement = nil
        source = nil
        watched = nil
        Diagnostics.shared.log("AXWatcher stopped")
    }
}
