import AppKit
import ApplicationServices

/// Result of one batched attribute read.
struct AXInfo {
    let role: String?
    let subrole: String?
    let label: String
    let frame: CGRect?
    /// Fetched in the same round trip, so traversals need no separate children call.
    let children: [AXUIElement]?
    /// AXEnabled (true when the element does not report it).
    let enabled: Bool

    static let empty = AXInfo(role: nil, subrole: nil, label: "", frame: nil, children: nil, enabled: false)
}

/// Result of one batched read used to walk *up* the tree (focus chain): no children, no labels.
struct AXLinks {
    let role: String?
    let subrole: String?
    let frame: CGRect?
    let parent: AXUIElement?
    /// AXShownMenuUIElement: the menu a button or menu item currently has open.
    let shownMenu: AXUIElement?

    static let empty = AXLinks(role: nil, subrole: nil, frame: nil, parent: nil, shownMenu: nil)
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

    /// An attribute whose value is an element (parent, focused element, shown menu ...).
    static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let ref = copy(el, attr), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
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
                               kAXChildrenAttribute, kAXEnabledAttribute, kAXSubroleAttribute]
        let arr: [CFTypeRef?]
        switch batch(el, attrs) {
        case .values(let v): arr = v
        case .gone: return .empty
        case .retrySingly:
            return AXInfo(role: AX.role(el), subrole: AX.string(el, kAXSubroleAttribute), label: AX.label(el),
                          frame: AX.frame(el), children: AX.children(el),
                          enabled: (copy(el, kAXEnabledAttribute) as? Bool) ?? true)
        }
        var text = ""
        for i in 1...4 {
            if let s = arr[i] as? String, !s.isEmpty { text = s; break }
        }
        return AXInfo(role: arr[0] as? String, subrole: arr[9] as? String, label: text,
                      frame: rect(arr[5], arr[6]), children: arr[7] as? [AXUIElement],
                      enabled: (arr[8] as? Bool) ?? true)
    }

    /// One round trip for what a walk up the focus chain needs.
    static func links(_ el: AXUIElement) -> AXLinks {
        let attrs: [String] = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                               kAXParentAttribute, shownMenuAttribute]
        let arr: [CFTypeRef?]
        switch batch(el, attrs) {
        case .values(let v): arr = v
        case .gone: return .empty
        case .retrySingly:
            return AXLinks(role: AX.role(el), subrole: AX.string(el, kAXSubroleAttribute), frame: AX.frame(el),
                           parent: element(el, kAXParentAttribute), shownMenu: element(el, shownMenuAttribute))
        }
        func asElement(_ v: CFTypeRef?) -> AXUIElement? {
            guard let v = v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            return (v as! AXUIElement)
        }
        return AXLinks(role: arr[0] as? String, subrole: arr[1] as? String, frame: rect(arr[2], arr[3]),
                       parent: asElement(arr[4]), shownMenu: asElement(arr[5]))
    }

    /// AXShownMenuUIElement (no public constant in the SDK).
    static let shownMenuAttribute = "AXShownMenuUIElement"

    private enum Batch {
        case values([CFTypeRef?])
        /// The element is gone or Excel did not answer: single getters would only repeat the
        /// failure (or the timeout) once per attribute.
        case gone
        /// Some other error: single getters may still work.
        case retrySingly
    }

    /// AXUIElementCopyMultipleAttributeValues with per-attribute errors turned into nil.
    private static func batch(_ el: AXUIElement, _ attrs: [String]) -> Batch {
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, attrs as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        if err == .invalidUIElement || err == .cannotComplete { return .gone }
        guard err == .success, let arr = values as [AnyObject]?, arr.count == attrs.count else { return .retrySingly }
        return .values(arr.map { v -> CFTypeRef? in
            if CFGetTypeID(v) == CFNullGetTypeID() { return nil }
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        })
    }

    private static func rect(_ p: CFTypeRef?, _ s: CFTypeRef?) -> CGRect? {
        guard let p = p, let s = s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    /// AXPress; only if the element says it does not support that, AXPick then AXConfirm (some
    /// Office gallery items answer only to those). A timeout or other error is NOT retried with
    /// another action: AXPress may have worked and opened a dialog that keeps Excel from replying.
    @discardableResult
    static func press(_ el: AXUIElement) -> Bool {
        let r = AXUIElementPerformAction(el, kAXPressAction as CFString)
        if r == .success { return true }
        guard r == .actionUnsupported else { return false }
        for action in [kAXPickAction, kAXConfirmAction] {
            if AXUIElementPerformAction(el, action as CFString) == .success { return true }
        }
        return false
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
