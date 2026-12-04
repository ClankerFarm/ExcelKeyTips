import AppKit
import IOKit
import IOKit.hidsystem

/// What the top row of keys (F1–F12) sends without fn. Raw values are those of HIDFKeyMode.
enum FnKeyMode: Int {
    /// Brightness, volume, … ; fn + F1 sends F1. The macOS default.
    case media = 0
    /// F1, F2, … ; fn + F1 sends the media key.
    case function = 1

    var opposite: FnKeyMode { self == .media ? .function : .media }
}

/// Reads and writes the system-wide fn key mode. A protocol so tests can use a fake.
protocol FnKeyHardware: AnyObject {
    func read() -> FnKeyMode?
    func write(_ mode: FnKeyMode) -> Bool
}

/// The real keyboard: the HIDFKeyMode parameter of IOHIDSystem (what System Settings ▸ Keyboard
/// ▸ "Use F1, F2, etc. keys as standard function keys" switches). Changing it here does not change
/// the System Settings preference itself, and it takes effect at once for all keyboards.
final class IOHIDFnKeys: FnKeyHardware {
    private static let path = "IOService:/IOResources/IOHIDSystem"
    private static let key = "HIDFKeyMode"

    func read() -> FnKeyMode? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, Self.path)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let property = IORegistryEntryCreateCFProperty(entry, "HIDParameters" as CFString, kCFAllocatorDefault, 0),
              let params = property.takeRetainedValue() as? [String: Any],
              let raw = params[Self.key] as? Int else { return nil }
        return FnKeyMode(rawValue: raw)
    }

    func write(_ mode: FnKeyMode) -> Bool {
        let service = IORegistryEntryFromPath(kIOMainPortDefault, Self.path)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connect) }
        return IOHIDSetCFTypeParameter(connect, Self.key as CFString, mode.rawValue as CFNumber) == KERN_SUCCESS
    }
}

/// Reverses the fn key behavior while Excel is the frontmost app, and puts the user's own setting
/// back as soon as another app comes to the front, the option is turned off, or the app quits.
///
/// The user's setting is saved in UserDefaults while the swap is active. If the app is killed
/// while Excel is in front, the next launch finds it there and restores it (`recover()`).
final class FnKeySwitcher {
    static let enabledKey = "swapFnInExcel"
    static let savedModeKey = "fnSwapSavedMode"

    private let hardware: FnKeyHardware
    private let defaults: UserDefaults
    private(set) var enabled: Bool
    private var excelFrontmost = false
    private var sessionActive = true
    private var observers: [NSObjectProtocol] = []

    init(hardware: FnKeyHardware = IOHIDFnKeys(), defaults: UserDefaults = .standard) {
        self.hardware = hardware
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
    }

    deinit {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    /// The user's own mode, present only while the swap is active.
    private(set) var savedMode: FnKeyMode? {
        get { (defaults.object(forKey: Self.savedModeKey) as? Int).flatMap(FnKeyMode.init(rawValue:)) }
        set {
            if let mode = newValue { defaults.set(mode.rawValue, forKey: Self.savedModeKey) }
            else { defaults.removeObject(forKey: Self.savedModeKey) }
        }
    }

    var isSwapped: Bool { savedMode != nil }

    func start() {
        recover()
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.appActivated(bundleID: app?.bundleIdentifier)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == ExcelMonitor.excelBundleID { self?.appActivated(bundleID: nil) }
        })
        // Fast user switching: the other user gets their own setting.
        observers.append(nc.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setSessionActive(false)
        })
        observers.append(nc.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setSessionActive(true)
        })
        appActivated(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    /// Puts the user's setting back. Call when the app quits.
    func stop() {
        excelFrontmost = false
        apply()
    }

    /// A swap left over from a run that ended without `stop()` (killed, crashed): undo it.
    func recover() {
        guard savedMode != nil else { return }
        Diagnostics.shared.log("fn swap: restoring setting left from an earlier run")
        restore()
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        apply()
    }

    func appActivated(bundleID: String?) {
        excelFrontmost = bundleID == ExcelMonitor.excelBundleID
        apply()
    }

    func setSessionActive(_ active: Bool) {
        sessionActive = active
        apply()
    }

    private func apply() {
        let wantSwap = enabled && excelFrontmost && sessionActive
        if wantSwap && savedMode == nil {
            guard let current = hardware.read() else {
                Diagnostics.shared.log("fn swap: could not read the fn key mode")
                return
            }
            // Save first, so a crash right after the write can still be undone.
            savedMode = current
            if hardware.write(current.opposite) {
                Diagnostics.shared.log("fn swap: \(current) -> \(current.opposite)")
            } else {
                savedMode = nil
                Diagnostics.shared.log("fn swap: could not set the fn key mode")
            }
        } else if !wantSwap && savedMode != nil {
            restore()
        }
    }

    private func restore() {
        guard let mode = savedMode else { return }
        if hardware.write(mode) {
            savedMode = nil
            Diagnostics.shared.log("fn swap: restored \(mode)")
        } else {
            // Kept, so the next change (or the next launch) tries again.
            Diagnostics.shared.log("fn swap: could not restore \(mode)")
        }
    }
}
