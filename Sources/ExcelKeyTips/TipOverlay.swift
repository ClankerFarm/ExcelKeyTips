import AppKit

/// Shared pill look: 18x20 rounded rect, white uppercase letter (matches Excel's own KeyTip pill).
enum TipStyle {
    static let fill = NSColor(srgbRed: 116.0 / 255.0, green: 116.0 / 255.0, blue: 116.0 / 255.0, alpha: 1)
    static let width: CGFloat = 18
    static let height: CGFloat = 20
    static let radius: CGFloat = 6

    /// Draws one pill filling `rect` (non-flipped view coordinates).
    static func draw(letter: String, in rect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style,
        ]
        // Lua text frame: y=2 from the top, h=20. View is not flipped, so convert.
        let textRect = NSRect(x: rect.minX, y: rect.maxY - 2 - 20, width: rect.width, height: 20)
        (letter as NSString).draw(in: textRect, withAttributes: attrs)
    }
}

/// Draws one grey rounded badge with a white uppercase letter.
final class TipView: NSView {
    var letter: String = "" { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        TipStyle.draw(letter: letter, in: bounds)
    }
}

/// Draws every pill of the overlay in one view.
private final class TipsView: NSView {
    var pills: [(letter: String, rect: NSRect)] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        for p in pills { TipStyle.draw(letter: p.letter, in: p.rect) }
    }
}

private final class TipPanel: NSPanel {
    let tipsView = TipsView(frame: NSRect(x: 0, y: 0, width: 18, height: 20))

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 18, height: 20),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // No system fade or zoom: TipOverlay runs its own short fade (see `fadeIn`).
        animationBehavior = .none
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = tipsView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One pre-created panel covering the union of all tip rects; ordered out when hidden.
final class TipOverlay {
    private let panel = TipPanel()
    /// Short fade so the tips feel smooth but are fully visible almost at once. Only the window's
    /// alpha changes, and the window server composites that on the GPU: no redraws, next to no CPU.
    private let fadeIn: TimeInterval = 0.08
    private let fadeOut: TimeInterval = 0.06
    /// Bumped on every show/hide, so a fade-out that finishes late never hides newer tips.
    private var serial = 0

    func show(_ tips: [(letter: Character, frame: CGRect)], screens: ScreenMap) {
        guard !tips.isEmpty else { hideAll(); return }
        var rects: [(letter: String, rect: NSRect)] = []
        for tip in tips {
            let f = tip.frame
            let scr = screens.best(for: f)
            // AX top-left coordinates, same math as the Lua showTip.
            var x = f.minX + floor((f.width - TipStyle.width) / 2)
            var y = f.minY + max(0, floor((f.height - TipStyle.height) / 2))
            x = max(scr.minX + 2, min(x, scr.maxX - TipStyle.width - 2))
            y = max(scr.minY + 2, y)
            y = min(y, scr.maxY - TipStyle.height - 2)
            let cocoaY = screens.primaryHeight - y - TipStyle.height
            rects.append((String(tip.letter).uppercased(),
                          NSRect(x: x, y: cocoaY, width: TipStyle.width, height: TipStyle.height)))
        }
        var union = rects[0].rect
        for r in rects.dropFirst() { union = union.union(r.rect) }
        TipOverlay.withoutAnimation {
            panel.setFrame(union, display: false, animate: false)
            panel.tipsView.frame = NSRect(origin: .zero, size: union.size)
            panel.tipsView.pills = rects.map { (letter: $0.letter, rect: $0.rect.offsetBy(dx: -union.minX, dy: -union.minY)) }
            panel.displayIfNeeded()   // draw first so a stale frame never flashes
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        serial += 1
        let duration = fadeIn
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hideAll() {
        guard panel.isVisible else { return }
        serial += 1
        let mine = serial
        let duration = fadeOut
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self, self.serial == mine else { return }   // shown again meanwhile
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
        })
    }

    /// Zero-duration AppKit animation context and no implicit Core Animation actions.
    private static func withoutAnimation(_ body: () -> Void) {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
        NSAnimationContext.endGrouping()
    }
}
