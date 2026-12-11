import AppKit

/// The pill, rebuilt from Excel's own KeyTip code (mso99.framework,
/// `SharedUIKeyboarding_swift_mac.KeytipWindows.addWindow(anchoredTo:with:)`, arm64 0x1900790):
///
/// - label: `NSTextField(labelWithString:)`, text colour `NSColor.white`, default font (system 13 pt);
/// - size: width = max(label.intrinsicContentSize.width + 6, 16), height = label height + 6
///   (16 x 22 for most letters; M 17.5, W 19);
/// - background: a layer-backed view filled with the asset-catalog colour
///   `SharedUIKeyboarding_swift/KeytipBackgroundColor` (mso99 Assets.car):
///   sRGB 97/255 = #616161 in light appearance, 116/255 = #747474 in dark;
///   a disabled control's pill uses that colour `withSystemEffect(.disabled)`;
/// - corners: `cornerRadius = 6`, `cornerCurve = .continuous`;
/// - the label is centred in the pill with centerX/centerY constraints.
enum TipStyle {
    static let fill = NSColor(name: NSColor.Name("KeytipBackgroundColor")) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let v: CGFloat = (dark ? 116 : 97) / 255
        return NSColor(srgbRed: v, green: v, blue: v, alpha: 1)
    }
    static let padding: CGFloat = 6
    static let minWidth: CGFloat = 16
    static let radius: CGFloat = 6

    /// Most letters; for layout code that needs one nominal size.
    static let width: CGFloat = 16
    static let height: CGFloat = 22

    private static var sizeCache: [String: CGSize] = [:]

    /// Excel's formula, measured with the same AppKit call Excel uses. Main thread only.
    static func size(for letter: String) -> CGSize {
        if let s = sizeCache[letter] { return s }
        let label = NSTextField(labelWithString: letter).intrinsicContentSize
        let s = CGSize(width: max(label.width + padding, minWidth), height: label.height + padding)
        sizeCache[letter] = s
        return s
    }
}

/// One pill, built like Excel's: a layer-backed colour view and a centred white label.
final class TipView: NSView {
    private let label = NSTextField(labelWithString: "")
    var letter: String = "" { didSet { label.stringValue = letter } }
    var dimmed = false { didSet { updateColor() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = TipStyle.radius
        layer?.cornerCurve = .continuous
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        let color = dimmed ? TipStyle.fill.withSystemEffect(.disabled) : TipStyle.fill
        var cg: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { cg = color.cgColor }
        layer?.backgroundColor = cg
    }
}

private final class TipPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: TipStyle.width, height: TipStyle.height),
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
        contentView = NSView(frame: NSRect(x: 0, y: 0, width: TipStyle.width, height: TipStyle.height))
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

    /// `tips` frames are AX (top-left) coordinates; placement rules live in `TipPlacement`.
    func show(_ tips: [(letter: Character, frame: CGRect, enabled: Bool)], screens: ScreenMap) {
        guard !tips.isEmpty else { hideAll(); return }
        let placed = TipPlacement.layout(tips.map { (letter: $0.letter, frame: $0.frame) }, screens: screens.rects,
                                         size: { TipStyle.size(for: String($0).uppercased()) })
        let dimmed = Dictionary(tips.map { ($0.letter, !$0.enabled) }, uniquingKeysWith: { a, _ in a })
        let rects: [(letter: String, rect: NSRect, dimmed: Bool)] = placed.map { p in
            let cocoaY = screens.primaryHeight - p.rect.minY - p.rect.height
            return (String(p.letter).uppercased(), NSRect(x: p.rect.minX, y: cocoaY, width: p.rect.width, height: p.rect.height),
                    dimmed[p.letter] ?? false)
        }
        var union = rects[0].rect
        for r in rects.dropFirst() { union = union.union(r.rect) }
        TipOverlay.withoutAnimation {
            panel.setFrame(union, display: false, animate: false)
            let content = panel.contentView!
            content.frame = NSRect(origin: .zero, size: union.size)
            content.subviews.forEach { $0.removeFromSuperview() }
            for r in rects {
                let pill = TipView(frame: r.rect.offsetBy(dx: -union.minX, dy: -union.minY))
                pill.letter = r.letter
                pill.dimmed = r.dimmed
                content.addSubview(pill)
            }
            content.layoutSubtreeIfNeeded()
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
            self.panel.contentView?.subviews.forEach { $0.removeFromSuperview() }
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
