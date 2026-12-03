import AppKit
import ApplicationServices

/// Result of one batched attribute read.
struct AXInfo {
    let role: String?
    let label: String
    let frame: CGRect?
    /// Fetched in the same round trip, so traversals need no separate children call.
    let children: [AXUIElement]?

    static let empty = AXInfo(role: nil, label: "", frame: nil, children: nil)
}

/// Thin helpers over the C Accessibility API. All calls return nil on any failure.
enum AX {
    static func copy(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref
    }

    static func string(_ el: AXUIElement, _ attr: String) -> String? {
        copy(el, attr) as? String
    }

    static func role(_ el: AXUIElement) -> String? { string(el, kAXRoleAttribute) }

    static func children(_ el: AXUIElement) -> [AXUIElement]? {
        copy(el, kAXChildrenAttribute) as? [AXUIElement]
    }

    /// Frame in AX (top-left origin, global) coordinates.
    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let p = copy(el, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = copy(el, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt),
              AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    /// First non-empty of AXTitle, AXDescription, AXHelp, AXValue (string only).
    static func label(_ el: AXUIElement) -> String {
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute] {
            if let s = string(el, attr), !s.isEmpty { return s }
        }
        return ""
    }

    /// One IPC round trip for role, label sources, frame and children.
    /// Per-attribute failures come back inside the array, so a failed call means the element itself is
    /// gone or Excel did not answer: retrying attribute by attribute would only repeat the failure (or
    /// the timeout) up to eight times. Other errors still fall back to single getters.
    static func info(_ el: AXUIElement) -> AXInfo {
        let attrs: [String] = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                               kAXHelpAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute,
                               kAXChildrenAttribute]
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, attrs as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        if err == .invalidUIElement || err == .cannotComplete { return .empty }
        guard err == .success, let arr = values as [AnyObject]?, arr.count == attrs.count else {
            return AXInfo(role: AX.role(el), label: AX.label(el), frame: AX.frame(el), children: AX.children(el))
        }
        func entry(_ i: Int) -> CFTypeRef? {
            let v = arr[i]
            if CFGetTypeID(v) == CFNullGetTypeID() { return nil }
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        }
        let roleStr = entry(0) as? String
        var text = ""
        for i in 1...4 {
            if let s = entry(i) as? String, !s.isEmpty { text = s; break }
        }
        var rect: CGRect?
        if let p = entry(5), let s = entry(6),
           CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() {
            var pt = CGPoint.zero
            var sz = CGSize.zero
            if AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) {
                rect = CGRect(origin: pt, size: sz)
            }
        }
        return AXInfo(role: roleStr, label: text, frame: rect, children: entry(7) as? [AXUIElement])
    }

    static func press(_ el: AXUIElement) {
        _ = AXUIElementPerformAction(el, kAXPressAction as CFString)
    }

    /// A timeout set on the application element applies to that element only; menus, items and groups
    /// reached through it would still wait the system default (about 6 s) if Excel stops answering.
    /// Setting it on the system-wide element makes 1 s the default for every element in this process.
    private static let globalTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
    }()

    static func appElement(pid: pid_t) -> AXUIElement {
        _ = globalTimeout
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 1.0)
        return el
    }
}

/// Snapshot of screen rects converted to AX top-left coordinates (usable area, like hs `screen:frame()`).
struct ScreenMap {
    let primaryHeight: CGFloat
    let rects: [CGRect]

    init() {
        let screens = NSScreen.screens
        let h = screens.first?.frame.height ?? 0
        primaryHeight = h
        rects = screens.map { s in
            let v = s.visibleFrame
            return CGRect(x: v.minX, y: h - v.maxY, width: v.width, height: v.height)
        }
    }

    /// The screen rect with the largest overlap with `frame`.
    func best(for frame: CGRect) -> CGRect {
        var best = rects.first ?? .zero
        var bestArea: CGFloat = -1
        for r in rects {
            let i = r.intersection(frame)
            let area = i.isNull ? 0 : i.width * i.height
            if area > bestArea { bestArea = area; best = r }
        }
        return best
    }

    func isVisible(_ frame: CGRect) -> Bool {
        if frame.width <= 1 || frame.height <= 1 { return false }
        let s = best(for: frame)
        return frame.maxX > s.minX && frame.minX < s.maxX && frame.maxY > s.minY && frame.minY < s.maxY
    }
}
