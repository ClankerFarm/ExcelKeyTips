import AppKit
import ApplicationServices

/// Rounded, appearance-aware container (cards and key caps).
final class RoundedView: NSView {
    private let fill: NSColor, stroke: NSColor, radius: CGFloat
    init(fill: NSColor, stroke: NSColor, radius: CGFloat) {
        self.fill = fill; self.stroke = stroke; self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError("unused") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = stroke.cgColor
        }
        layer?.cornerRadius = radius
        layer?.borderWidth = 1
    }
    /// Pins `content` inside with the given insets.
    func embed(_ content: NSView, insets: NSEdgeInsets) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
        ])
    }
}

/// Flipped container so scroll content starts at the top.
private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Lays out tip pills (Excel's size, see TipStyle) left to right, wrapping at a fixed width.
private final class PillFlow: NSView {
    init(maps: LetterMap, width: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let h: CGFloat = TipStyle.height, gap: CGFloat = 4
        var x: CGFloat = 0, y: CGFloat = 0
        for entry in maps {
            let letter = String(entry.letter).uppercased()
            let w = TipStyle.size(for: letter).width
            if x + w > width { x = 0; y += h + gap }
            let pill = TipView(frame: NSRect(x: x, y: y, width: w, height: h))
            pill.letter = letter
            pill.toolTip = entry.patterns.first
            addSubview(pill)
            x += w + gap
        }
        // Subviews were placed top-down; flip so the first row is on top.
        let total = y + h
        for v in subviews { v.frame.origin.y = total - v.frame.origin.y - h }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: total),
        ])
    }
    required init?(coder: NSCoder) { fatalError("unused") }
}

final class SetupWindowController: NSWindowController, NSWindowDelegate {
    private let statusIcon = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let listStack = NSStackView()
    private var trustTimer: Timer?
    private var builtLayout: String?
    private var defaultsObserver: NSObjectProtocol?

    private static let table: [(keys: [String], name: String, map: LetterMap?)] = [
        (["H", "B"], "Borders", nil),
        (["H", "O"], "Format", KeyMaps.format),
        (["H", "O", "U"], "Hide & Unhide", KeyMaps.hideUnhide),
        (["H", "I"], "Insert", KeyMaps.insert),
        (["H", "D"], "Delete", KeyMaps.delete),
        (["H", "M"], "Merge", KeyMaps.merge),
        (["H", "V"], "Paste", KeyMaps.paste),
        (["H", "C"], "Copy", KeyMaps.copy),
        (["H", "3"], "Underline", KeyMaps.underline),
        (["H", "H"], "Fill Color", KeyMaps.fillColor),
        (["H", "F", "C"], "Font Color", KeyMaps.fontColor),
        (["H", "W"], "Wrap Text", KeyMaps.wrap),
        (["H", "N"], "Number Format", KeyMaps.numberFormat),
        (["H", "A", "N"], "Accounting", KeyMaps.accounting),
        (["H", "L"], "Conditional Formatting", KeyMaps.condFormat),
        (["H", "L", "H"], "Highlight Cells Rules", KeyMaps.cfHighlight),
        (["H", "L", "T"], "Top/Bottom Rules", KeyMaps.cfTopBottom),
        (["H", "L", "C"], "Clear Rules", KeyMaps.cfClear),
        (["H", "T"], "Format as Table", KeyMaps.formatTable),
        (["H", "J"], "Cell Styles", KeyMaps.cellStyles),
        (["H", "U"], "AutoSum", KeyMaps.autosum),
        (["H", "F", "Q"], "Orientation", KeyMaps.rotate),
        (["H", "F", "I"], "Fill", KeyMaps.fill),
        (["H", "E"], "Clear", KeyMaps.clear),
        (["H", "S"], "Sort & Filter", KeyMaps.sort),
        (["H", "F", "D"], "Find & Select", KeyMaps.find),
        (["N", "P"], "Pictures", KeyMaps.pictures),
        (["N", "P", "I"], "Picture source", KeyMaps.pictureSource),
        (["N", "F", "F"], "Forms", KeyMaps.forms),
        (["N", "F", "P"], "From Picture", KeyMaps.fromPicture),
        (["N", "S", "3"], "3D Models", KeyMaps.models3D),
        (["N", "M", "1"], "SmartArt", KeyMaps.smartArt),
        (["N", "S", "C"], "Screenshot", KeyMaps.screenshot),
        (["N", "Z", "K"], "Sparklines", KeyMaps.sparklines),
        (["N", "E"], "Equation", KeyMaps.equation),
        (["P", "T", "H"], "Themes", KeyMaps.themes),
        (["P", "T", "C"], "Theme Colors", KeyMaps.themeColors),
        (["P", "T", "F"], "Theme Fonts", KeyMaps.themeFonts),
        (["P", "M"], "Margins", KeyMaps.margins),
        (["P", "O"], "Orientation", KeyMaps.pageOrientation),
        (["P", "S", "Z"], "Size", KeyMaps.paperSize),
        (["P", "R"], "Print Area", KeyMaps.printArea),
        (["P", "B"], "Breaks", KeyMaps.breaks),
        (["P", "W"], "Width / Height (P H)", KeyMaps.scalePages),
        (["M", "U"], "AutoSum", KeyMaps.autosum),
        (["M", "R"], "Function lists (R I L T E O G)", KeyMaps.functionList),
        (["M", "Q"], "More Functions", KeyMaps.moreFunctions),
        (["M", "M"], "Define Name", KeyMaps.defineName),
        (["M", "S"], "Use in Formula", KeyMaps.useInFormula),
        (["M", "A"], "Remove Arrows", KeyMaps.removeArrows),
        (["M", "K"], "Error Checking", KeyMaps.errorChecking),
        (["M", "X"], "Calculation Options", KeyMaps.calcOptions),
        (["A", "P", "N"], "Get Data", KeyMaps.getData),
        (["A", "F", "1"], "Data from Picture", KeyMaps.dataFromPicture),
        (["A", "R"], "Refresh", KeyMaps.refresh),
        (["A", "V"], "Data Validation", KeyMaps.dataValidation),
        (["A", "G"], "Group", KeyMaps.group),
        (["A", "U"], "Ungroup", KeyMaps.ungroup),
        (["A", "W"], "What-If", KeyMaps.whatif),
        (["R", "T"], "Notes", KeyMaps.notes),
        (["W", "F"], "Freeze Panes", KeyMaps.freeze),
        (["W", "V", "C"], "Focus Cell", KeyMaps.focusCell),
        (["W", "M"], "Macros", KeyMaps.macros),
    ]

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Setup & Shortcuts"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent(in: window)
        reload()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }
    required init?(coder: NSCoder) { fatalError("unused") }
    deinit { if let o = defaultsObserver { NotificationCenter.default.removeObserver(o) } }

    // MARK: Showing

    func show() {
        updateStatus()
        startPollingIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { stopPolling() }

    // MARK: Accessibility status

    private func updateStatus() {
        let ok = AXIsProcessTrusted()
        let name = ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        statusIcon.image = NSImage(systemSymbolName: name, accessibilityDescription: ok ? "Granted" : "Not granted")
        statusIcon.contentTintColor = ok ? .systemGreen : .systemOrange
        statusLabel.stringValue = ok ? "Granted" : "Not granted yet"
        if ok { stopPolling() }
    }

    private func startPollingIfNeeded() {
        guard trustTimer == nil, !AXIsProcessTrusted() else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.updateStatus()
        }
    }

    private func stopPolling() { trustTimer?.invalidate(); trustTimer = nil }

    @objc private func openAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPollingIfNeeded()
    }

    @objc private func done() { window?.close() }

    // MARK: Shortcut list

    /// Rebuilds the list when the borders layout changed (cheap no-op otherwise).
    func reload() {
        let layout = UserDefaults.standard.string(forKey: "bordersLayout") ?? "standard"
        guard layout != builtLayout else { return }
        builtLayout = layout
        listStack.arrangedSubviews.forEach { listStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        for item in Self.table {
            let map = item.map ?? (layout == "american" ? KeyMaps.bordersAmerican : KeyMaps.bordersStandard)
            let row = makeRow(keys: item.keys, name: item.name, map: map)
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    private func makeRow(keys: [String], name: String, map: LetterMap) -> NSView {
        let caps = NSStackView(views: (["\u{2325}"] + keys).map(makeKeyCap))
        caps.orientation = .horizontal
        caps.spacing = 3
        caps.alignment = .centerY
        caps.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: name)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let right = NSStackView(views: [title, PillFlow(maps: map, width: 290)])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 5

        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        for v in [caps, right] { v.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(v) }
        NSLayoutConstraint.activate([
            caps.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            caps.topAnchor.constraint(equalTo: row.topAnchor, constant: 2),
            right.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 125),
            right.topAnchor.constraint(equalTo: row.topAnchor),
            right.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            right.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
        ])
        return row
    }

    private func makeKeyCap(_ text: String) -> NSView {
        let cap = RoundedView(fill: .controlBackgroundColor, stroke: .separatorColor, radius: 5)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.alignment = .center
        cap.embed(label, insets: NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 7))
        cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        return cap
    }

    // MARK: Layout

    private func makeCard(title: String, body: [NSView]) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        let stack = NSStackView(views: [heading] + body)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        let card = RoundedView(fill: NSColor.controlBackgroundColor.withAlphaComponent(0.6),
                               stroke: .separatorColor, radius: 10)
        card.embed(stack, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        return card
    }

    private func buildContent(in window: NSWindow) {
        let background = NSVisualEffectView()
        background.material = .windowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        window.contentView = background

        // Header
        let config = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        let symbol = NSImage(systemSymbolName: "keyboard.badge.ellipsis", accessibilityDescription: "Excel KeyTips")
            ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Excel KeyTips")
        let icon = NSImageView(image: symbol?.withSymbolConfiguration(config) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        let title = NSTextField(labelWithString: "Excel KeyTips")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let subtitle = NSTextField(labelWithString: "Windows-style KeyTips for Excel\u{2019}s ribbon menus.")
        subtitle.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2
        let header = NSStackView(views: [icon, titles])
        header.orientation = .horizontal
        header.spacing = 14
        header.alignment = .centerY

        // Step 1
        statusIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        let button = NSButton(title: "Open Accessibility Settings\u{2026}", target: self, action: #selector(openAccessibility))
        button.bezelStyle = .rounded
        let status = NSStackView(views: [statusIcon, statusLabel, NSView(), button])
        status.orientation = .horizontal
        status.spacing = 6
        status.alignment = .centerY
        let step1 = makeCard(title: "Step 1  \u{2022}  Allow Accessibility", body: [status])
        status.widthAnchor.constraint(equalTo: step1.widthAnchor, constant: -28).isActive = true

        // Step 2
        let help = NSTextField(wrappingLabelWithString: "In Excel, open Settings \u{203A} Accessibility and enable keyboard KeyTips. Excel\u{2019}s language must be English.")
        help.textColor = .secondaryLabelColor
        let step2 = makeCard(title: "Step 2  \u{2022}  Turn on KeyTips in Excel", body: [help])
        help.widthAnchor.constraint(equalTo: step2.widthAnchor, constant: -28).isActive = true

        // Shortcuts
        let shortcutsTitle = NSTextField(labelWithString: "Shortcuts")
        shortcutsTitle.font = .systemFont(ofSize: 14, weight: .semibold)
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 12
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(listStack)
        scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            doc.topAnchor.constraint(equalTo: clip.topAnchor),
            doc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: clip.widthAnchor),
            listStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            listStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            listStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.setContentCompressionResistancePriority(.init(1), for: .vertical)

        // Footer
        let note = NSTextField(labelWithString: "Runs only while Excel is in front. Uses no resources otherwise.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let doneButton = NSButton(title: "Done", target: self, action: #selector(done))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        let footer = NSStackView(views: [note, NSView(), doneButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        let main = NSStackView(views: [header, step1, step2, shortcutsTitle, scroll, footer])
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = 12
        main.distribution = .fill
        main.setCustomSpacing(18, after: header)
        main.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(main)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: background.topAnchor, constant: 20),
            main.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
            main.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 24),
            main.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -24),
        ])
        for v in [step1, scroll, footer] { v.widthAnchor.constraint(equalTo: main.widthAnchor).isActive = true }
        step2.widthAnchor.constraint(equalTo: main.widthAnchor).isActive = true
    }
}
