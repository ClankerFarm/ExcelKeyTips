import AppKit
import ApplicationServices

/// Result of one batched attribute read.
struct AXInfo {
    let role: String?
    let label: String
    let frame: CGRect?
    /// Only filled when requested with `withChildren: true`.
    var children: [AXUIElement]? = nil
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

    private static let infoAttrs: [String] = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                              kAXHelpAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute]
    private static let infoAttrsCF = infoAttrs as CFArray
    private static let infoAttrsWithChildrenCF = (infoAttrs + [kAXChildrenAttribute]) as CFArray

    /// One IPC round trip for role, label sources and frame (and children with `withChildren`), instead of
    /// a separate AXChildren call per element while walking the tree. Falls back to single getters if the batch call fails.
    static func info(_ el: AXUIElement, withChildren: Bool = false) -> AXInfo {
        let count = infoAttrs.count + (withChildren ? 1 : 0)
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, withChildren ? infoAttrsWithChildrenCF : infoAttrsCF,
                                                         AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard err == .success, let arr = values as [AnyObject]?, arr.count == count else {
            return AXInfo(role: AX.role(el), label: AX.label(el), frame: AX.frame(el),
                          children: withChildren ? AX.children(el) : nil)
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
        let kids = withChildren ? entry(infoAttrs.count) as? [AXUIElement] : nil
        return AXInfo(role: roleStr, label: text, frame: rect, children: kids)
    }

    static func press(_ el: AXUIElement) {
        _ = AXUIElementPerformAction(el, kAXPressAction as CFString)
    }

    static func appElement(pid: pid_t) -> AXUIElement {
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
