import AppKit
import ApplicationServices

/// What the Settings window reads and changes. AppDelegate implements it, so the window holds no
/// state of its own and always shows what the app is actually doing.
protocol SettingsHost: AnyObject {
    var launchAtLogin: Bool { get }
    func setLaunchAtLogin(_ on: Bool)
    var bordersLayout: BordersLayout { get }
    func setBordersLayout(_ layout: BordersLayout)
    var swapFnInExcel: Bool { get }
    func setSwapFnInExcel(_ on: Bool)
    var betaUpdates: Bool { get }
    /// Asks the user to confirm first, so the checkbox may end up unchanged.
    func requestBetaUpdates(_ on: Bool)
    func checkForUpdates()
    func showShortcuts()
    func grantAccessibility()
}

/// Settings (⌘,): everything that is not needed every day, so the menu bar menu stays short.
final class SettingsWindowController: NSWindowController {
    private weak var host: SettingsHost?

    private let loginBox = NSButton(checkboxWithTitle: "Launch at Login", target: nil, action: nil)
    private let accessIcon = NSImageView()
    private let accessLabel = NSTextField(labelWithString: "")
    private let accessButton = NSButton(title: "Open Accessibility Settings\u{2026}", target: nil, action: nil)
    private let layoutPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fnBox = NSButton(checkboxWithTitle: "Swap fn Keys in Excel", target: nil, action: nil)
    private let versionLabel = NSTextField(labelWithString: "")
    private let betaBox = NSButton(checkboxWithTitle: "Receive Beta Updates", target: nil, action: nil)

    /// Layouts in popup order.
    private static let layouts: [(BordersLayout, String)] = [(.standard, "Standard"), (.american, "Windows")]

    init(host: SettingsHost) {
        self.host = host
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "ExcelKeyTips Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent(in: window)
        reload()
        if let content = window.contentView { window.setContentSize(content.fittingSize) }
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shows the current state. Cheap; AppDelegate calls it whenever something may have changed.
    func reload() {
        guard let host = host else { return }
        loginBox.state = host.launchAtLogin ? .on : .off
        fnBox.state = host.swapFnInExcel ? .on : .off
        betaBox.state = host.betaUpdates ? .on : .off
        if let index = Self.layouts.firstIndex(where: { $0.0 == host.bordersLayout }) {
            layoutPopup.selectItem(at: index)
        }
        let trusted = AXIsProcessTrusted()
        accessIcon.image = NSImage(systemSymbolName: trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                   accessibilityDescription: trusted ? "Granted" : "Not granted")
        accessIcon.contentTintColor = trusted ? .systemGreen : .systemOrange
        accessLabel.stringValue = trusted ? "Accessibility granted" : "Accessibility not granted"
        accessButton.isHidden = trusted
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.\(build)"
        versionLabel.stringValue = "Version \(version)"
    }

    // MARK: Actions

    @objc private func loginChanged() { host?.setLaunchAtLogin(loginBox.state == .on); reload() }
    @objc private func fnChanged() { host?.setSwapFnInExcel(fnBox.state == .on); reload() }
    @objc private func betaChanged() { host?.requestBetaUpdates(betaBox.state == .on); reload() }
    @objc private func layoutChanged() {
        let index = layoutPopup.indexOfSelectedItem
        guard Self.layouts.indices.contains(index) else { return }
        host?.setBordersLayout(Self.layouts[index].0)
    }
    @objc private func checkUpdates() { host?.checkForUpdates() }
    @objc private func shortcuts() { host?.showShortcuts() }
    @objc private func openAccessibility() { host?.grantAccessibility() }

    // MARK: Layout

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 380
        return label
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func section(_ title: String, _ body: [NSView]) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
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

        for (control, action) in [(loginBox, #selector(loginChanged)), (fnBox, #selector(fnChanged)),
                                  (betaBox, #selector(betaChanged)), (accessButton, #selector(openAccessibility))] {
            control.target = self
            control.action = action
        }
        accessButton.bezelStyle = .rounded
        accessButton.controlSize = .small
        accessIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

        layoutPopup.addItems(withTitles: Self.layouts.map { $0.1 })
        layoutPopup.target = self
        layoutPopup.action = #selector(layoutChanged)

        let shortcutsButton = NSButton(title: "Setup & Shortcuts\u{2026}", target: self, action: #selector(shortcuts))
        shortcutsButton.bezelStyle = .rounded
        let checkButton = NSButton(title: "Check for Updates\u{2026}", target: self, action: #selector(checkUpdates))
        checkButton.bezelStyle = .rounded
        versionLabel.textColor = .secondaryLabelColor

        let general = section("General", [
            loginBox,
            row([accessIcon, accessLabel, accessButton]),
        ])
        let keyTips = section("KeyTips", [
            row([NSTextField(labelWithString: "Borders layout:"), layoutPopup]),
            note("Windows uses the same Borders letters as Excel for Windows."),
            shortcutsButton,
        ])
        let fnKeys = section("Function Keys", [
            fnBox,
            note("While Excel is the frontmost app, F1\u{2013}F12 do the opposite of your System Settings choice: "
                 + "F2 edits a cell without fn, and fn + F2 is the media key. Other apps keep your setting."),
        ])
        let updates = section("Updates", [
            row([checkButton, versionLabel]),
            betaBox,
            note("Beta versions arrive through Check for Updates before everyone else. With beta updates on, "
                 + "Install Version in the menu bar menu lists every release."),
        ])

        let main = NSStackView(views: [general, keyTips, fnKeys, updates])
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = 12
        main.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(main)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: background.topAnchor, constant: 20),
            main.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -20),
            main.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 20),
            main.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -20),
            main.widthAnchor.constraint(equalToConstant: 420),
        ])
        for card in main.arrangedSubviews { card.widthAnchor.constraint(equalTo: main.widthAnchor).isActive = true }
    }
}
