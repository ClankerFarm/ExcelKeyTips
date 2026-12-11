import AppKit
import ApplicationServices

/// Key codes (ANSI virtual key codes).
private enum Key {
    static let esc = 53, ret = 36, enter = 76, tab = 48
    static let left = 123, right = 124, down = 125, up = 126
    static let delete = 51, forwardDelete = 117
    static let nav: Set<Int> = [ret, enter, tab, left, right, down, up, delete, forwardDelete]
}

/// Lets the main thread stop a background sweep between two AX calls. DispatchWorkItem.cancel()
/// cannot stop a block that is already running, so the sweep polls this instead.
private final class ScanGate {
    private let lock = NSLock()
    private var liveGen = 0
    private var pushGen: Int?

    func setGeneration(_ g: Int) { lock.lock(); liveGen = g; lock.unlock() }
    /// A menu-opened notification owns this generation: any staged probe for it steps aside.
    func pushStarted(_ g: Int) { lock.lock(); pushGen = g; lock.unlock() }
    func pushFinished(_ g: Int) { lock.lock(); if pushGen == g { pushGen = nil }; lock.unlock() }
    func shouldStop(_ g: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return liveGen != g || pushGen == g
    }
}

/// The KeyTips state machine. Main-thread only.
///
/// What changed from 1.0.14 (the behaviour the user sees is meant to be the same, only faster and
/// more robust):
/// - Finding the dropdown uses staged probes, cheapest first (see `MenuLocator`): the
///   menu-opened push, then the focus chain, then Excel's top level, and only late, once, a pruned
///   sweep. 1.0.14 swept the whole tree (up to 800 nodes) once per candidate context per retry.
/// - One read of the menu is classified against every candidate at once (`MenuClassifier`). If
///   the key sequence named no context that fits, a real dropdown menu can still get tips when its
///   own labels prove which one it is.
/// - The tips are taken down by push (the container's \"destroyed\" notification, menu closed,
///   focused window changed); the poll is only a slow safety net.
/// - The sequence rules live in `SequenceTracker` (tested), the pill layout in `TipPlacement`.
final class KeyTipEngine {
    private struct Item {
        let element: AXUIElement
        let frame: CGRect
        let label: String
        let enabled: Bool
    }

    /// A folded ribbon group (e.g. Font in a half-width window) shows as a popover, and Excel leaves it
    /// open after an item in a dropdown inside it is picked. This remembers the popover so it can be
    /// closed once the pick is done, whether by tip letter or by arrow keys and Return.
    private struct PopoverWatch {
        let popover: AXUIElement
        /// Excel's focused window when the popover was found. If it changed (a dialog opened),
        /// the popover is left alone so Esc can never close the dialog.
        let window: AXUIElement?
    }

    /// Result of one locate attempt, built off the main thread.
    private struct Located {
        let container: AXUIElement
        let isMenu: Bool
        let contextName: String
        let byContent: Bool
        let items: [Character: Item]
    }

    // Configuration
    var enabled = true
    var layout: BordersLayout = .standard
    /// Set by ExcelMonitor while Excel is frontmost.
    var excelPID: pid_t?

    // Timing
    private let scanWindowDuration: TimeInterval = 3.0
    /// Locate attempts after a trigger. Cheap rungs (1-2) every time; the sweep (rung 3) only where
    /// `sweep` is true. The menu-opened push usually wins before the second attempt.
    private let attempts: [(delay: TimeInterval, sweep: Bool)] = [
        (0.03, false), (0.10, false), (0.22, false), (0.40, true), (0.70, false), (1.0, true), (1.5, false),
    ]
    private let maxTipLifetime: TimeInterval = 15.0
    private let popoverWatchLifetime: TimeInterval = 30.0
    private let goneGrace: TimeInterval = 0.6
    /// Safety-net polls; the push notifications normally clear the tips first.
    private let menuPoll: TimeInterval = 1.0
    private let groupPoll: TimeInterval = 0.4
    private let pushWindow: TimeInterval = 1.5
    private let typeAheadWindow: TimeInterval = 1.6

    // State
    private var tracker = SequenceTracker()
    private(set) var scanWindowActive = false
    private var triggerMatchedThisWindow = false
    private var tipsActive = false
    private var items: [Character: Item] = [:]
    private var activeContainer: AXUIElement?
    private var activeContextName: String?
    private var containerIsMenu = false
    private var pendingNames: [String] = []
    private var pendingTs: TimeInterval = 0
    private var lastEngaged = false
    private var containerGoneSince: TimeInterval?
    private var tipsShownTs: TimeInterval = 0
    private var popoverWatch: PopoverWatch?
    private var popoverSerial = 0
    private var popoverExpiry: DispatchWorkItem?
    private var returnPressedTs: TimeInterval = 0
    /// Our own fallback click must not count as the user clicking away.
    private var ignoreMouseUntil: TimeInterval = 0
    /// Type-ahead: the tip letter typed after a trigger but before the dropdown was found
    /// (Option-H-B-B in one go). Pressed the moment the dropdown is found, without drawing the tips.
    private var typeAheadLetter: Character?
    /// The swallowed key events, replayed to Excel if no dropdown turns up in time.
    private var typeAheadEvents: [CGEvent] = []
    private var typeAheadGiveUp: DispatchWorkItem?

    // Async bookkeeping (all mutated on main only).
    private let scanQueue = DispatchQueue(label: "excelkeytips.ax-scan", qos: .userInteractive)
    private var generation = 0 { didSet { scanGate.setGeneration(generation) } }
    private let scanGate = ScanGate()
    private var scanInFlightGen: Int?
    private var tipsSerial = 0
    private var checkInFlight = false
    private var scanWorkItem: DispatchWorkItem?
    private var pendingActivations: [DispatchWorkItem] = []
    private var checkTimer: Timer?
    private var cachedRoot: AXUIElement?
    private var cachedRootPID: pid_t?
    private let overlay = TipOverlay()

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// True while a scan window or tips are active; the event tap does nothing otherwise.
    /// A popover watch keeps the tap listening, so Return in a dropdown can be seen after the tips are gone.
    var isEngaged: Bool { scanWindowActive || tipsActive || popoverWatch != nil }
    var optionIsDown: Bool { tracker.altDown }
    /// Called on main whenever `isEngaged` flips.
    var onEngagedChanged: ((Bool) -> Void)?
    /// Asks the AX watcher to report when this container is destroyed (nil = stop).
    var onWatchContainer: ((AXUIElement?) -> Void)?

    private func updateEngaged() {
        let e = isEngaged
        guard e != lastEngaged else { return }
        lastEngaged = e
        onEngagedChanged?(e)
    }

    private func contexts() -> [KeyContext] { KeyMaps.contexts(layout: layout) }
    private func context(named n: String) -> KeyContext? { contexts().first { $0.name == n } }

    // MARK: Event entry points (called from the event tap; must be fast)

    /// Returns true if the key must be swallowed.
    func handleKeyDown(keyCode: Int, char: String?, optionDown: Bool, flags: CGEventFlags, event: CGEvent? = nil) -> Bool {
        guard enabled else { return false }
        let ts = now
        if keyCode == Key.esc { cancelScanWindow(); return false }
        if popoverWatch != nil && (keyCode == Key.ret || keyCode == Key.enter) { returnPressedTs = ts }
        tracker.noteOption(optionDown, at: ts)
        let cmdOrCtrl = flags.contains(.maskCommand) || flags.contains(.maskControl)

        // Type-ahead: a trigger matched and the dropdown is still being found. Keep looking,
        // swallow the key and press the matching item as soon as the dropdown is found.
        if !tipsActive, scanWindowActive, triggerMatchedThisWindow, !pendingNames.isEmpty,
           ts - pendingTs < typeAheadWindow, !Key.nav.contains(keyCode), !cmdOrCtrl,
           let c = char, c.count == 1, let up = c.uppercased().first, up.isLetter || up.isNumber {
            if typeAheadLetter == nil { typeAheadLetter = up }
            if let copy = event?.copy() { typeAheadEvents.append(copy) }
            Diagnostics.shared.log("type-ahead letter=\(up) buffered=\(typeAheadEvents.count)")
            armTypeAheadGiveUp()
            return true
        }
        // Any new key invalidates in-flight locates and pending attempts.
        cancelPendingActivations()
        // Command/Control ends Excel's KeyTip mode, so it ends ours too.
        if cmdOrCtrl && (tipsActive || scanWindowActive) {
            cancelScanWindow()
            return false
        }

        var single: Character?
        if let c = char, c.count == 1 { single = c.first }

        if tipsActive {
            if Key.nav.contains(keyCode) { cancelScanWindow(); return false }
            if let ch = single, let up = String(ch).uppercased().first, let item = items[up] {
                activate(letter: up, item: item, container: activeContainer, contextName: activeContextName)
                return true
            }
            // Any other key: drop tips, keep listening so nested KeyTips still work, and treat
            // this key as the first after Option.
            clearTips()
            startScanWindow()
            tracker.restartAsFirstKey()
        }

        let outcome = tracker.key(single, optionDown: optionDown, at: ts,
                                  listening: scanWindowActive, alreadyMatched: triggerMatchedThisWindow)
        switch outcome {
        case .none:
            break
        case .trigger(let names):
            Diagnostics.shared.log("trigger key=\(single.map(String.init) ?? "") contexts=\(names.joined(separator: ","))")
            discardTypeAhead()
            scheduleActivation(names)
            Diagnostics.shared.requestAXDump(after: 0.8)
            triggerMatchedThisWindow = true
            Diagnostics.shared.autoTriggerMatched()
        case .broken:
            Diagnostics.shared.log("sequence broken by \(single.map(String.init) ?? "?"); disarming")
            cancelScanWindow()
        }
        return false
    }

    func handleFlagsChanged(optionDown: Bool) {
        guard enabled else { return }
        let was = tracker.altDown
        tracker.optionChanged(down: optionDown, at: now)
        if optionDown && !was {
            if tipsActive { clearTips() } else {
                startScanWindow()
                Diagnostics.shared.autoBegin()
            }
        }
    }

    /// Called when the event tap was disabled by the system; key state may be stale.
    func resetAfterTapInterruption() {
        cancelScanWindow()
        tracker.optionChanged(down: false, at: now)
    }

    func handleMouseDown() {
        if now < ignoreMouseUntil { return }
        cancelScanWindow()
        endPopoverWatch()
    }

    // MARK: Lifecycle hooks (from ExcelMonitor)

    func excelDeactivated() {
        cancelScanWindow()
        endPopoverWatch()
        cachedRoot = nil
        cachedRootPID = nil
        excelPID = nil
        tracker.optionChanged(down: false, at: now)
    }

    // MARK: Scan window

    private func startScanWindow() {
        Diagnostics.shared.log("startScanWindow")
        scanWindowActive = true
        triggerMatchedThisWindow = false
        generation += 1
        scanWorkItem?.cancel()
        defer { updateEngaged() }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.scanWindowActive = false
            Diagnostics.shared.log("scan window expiry")
            Diagnostics.shared.autoScanWindowEnded(triggerMatched: self.triggerMatchedThisWindow)
            self.scanWorkItem = nil
            self.cancelPendingActivations()
            if !self.tipsActive { self.clearTips() }
            self.tracker.reset()
            self.updateEngaged()
        }
        scanWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + scanWindowDuration, execute: work)
    }

    func cancelScanWindow() {
        Diagnostics.shared.log("cancelScanWindow")
        discardTypeAhead()
        Diagnostics.shared.autoScanWindowEnded(triggerMatched: triggerMatchedThisWindow)
        scanWindowActive = false
        scanWorkItem?.cancel()
        scanWorkItem = nil
        cancelPendingActivations()
        clearTips()
        updateEngaged()
    }

    // MARK: Type-ahead

    /// Forget buffered keys without sending them (Esc, mouse click, Excel left, tips shown).
    private func discardTypeAhead() {
        typeAheadGiveUp?.cancel()
        typeAheadGiveUp = nil
        typeAheadLetter = nil
        typeAheadEvents.removeAll()
    }

    /// No dropdown was found in time: hand the swallowed keys back to Excel, in order.
    private func replayTypeAhead() {
        let events = typeAheadEvents
        discardTypeAhead()
        guard !events.isEmpty else { return }
        Diagnostics.shared.log("type-ahead: no dropdown found; replaying \(events.count) key(s)")
        cancelScanWindow()   // disengage first, so the replayed keys pass straight through the tap
        for e in events { e.post(tap: .cgSessionEventTap) }
    }

    private func armTypeAheadGiveUp() {
        guard typeAheadGiveUp == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.typeAheadGiveUp = nil
            if !self.tipsActive && self.typeAheadLetter != nil { self.replayTypeAhead() }
        }
        typeAheadGiveUp = work
        let left = max(0.05, typeAheadWindow - (now - pendingTs))
        DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: work)
    }

    private func cancelPendingActivations() {
        generation += 1
        for w in pendingActivations { w.cancel() }
        pendingActivations.removeAll()
    }

    /// Runs the locate attempts; each one only runs while no tips were found yet.
    private func scheduleActivation(_ names: [String]) {
        Diagnostics.shared.log("scheduleActivation names=\(names.joined(separator: ","))")
        cancelPendingActivations()
        pendingNames = names
        pendingTs = now
        let gen = generation
        for attempt in attempts {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.generation == gen, self.scanWindowActive, !self.tipsActive else { return }
                self.locate(names, sweep: attempt.sweep, generation: gen)
            }
            pendingActivations.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + attempt.delay, execute: work)
        }
    }

    // MARK: Tips

    private func clearTips() {
        generation += 1
        tipsSerial += 1
        overlay.hideAll()
        items.removeAll(keepingCapacity: true)
        checkTimer?.invalidate()
        checkTimer = nil
        containerGoneSince = nil
        if activeContainer != nil { onWatchContainer?(nil) }
        tipsActive = false
        activeContainer = nil
        activeContextName = nil
        tracker.reset()
        pendingNames = []
        updateEngaged()
    }

    /// Maps a classified snapshot to tip items (pure apart from reading the snapshot).
    private static func located(_ snap: MenuSnapshot, _ c: Classification) -> Located {
        var items: [Character: Item] = [:]
        for (letter, i) in c.letters {
            let e = snap.entries[i]
            items[letter] = Item(element: e.element, frame: e.frame, label: e.label, enabled: e.text.enabled)
        }
        return Located(container: snap.container, isMenu: snap.isMenu, contextName: c.contextName,
                       byContent: c.byContent, items: items)
    }

    /// One staged probe attempt (stages 1-2, plus stage 3 when `sweep`). Snapshots state on main, reads AX on
    /// the scan queue, applies the result on main if still current.
    private func locate(_ names: [String], sweep: Bool, generation gen: Int) {
        guard enabled, scanWindowActive, excelPID != nil, generation == gen else { return }
        guard scanInFlightGen != gen else { Diagnostics.shared.log("locate skipped: attempt already in flight"); return }
        guard let root = rootElement() else { Diagnostics.shared.log("locate: rootElement nil"); return }
        let screens = ScreenMap()
        let all = contexts()
        let candidates = names.compactMap { n in all.first { $0.name == n } }
        scanInFlightGen = gen
        let gate = scanGate
        let queuedAt = now
        scanQueue.async { [weak self] in
            let startedAt = ProcessInfo.processInfo.systemUptime
            let stop = { gate.shouldStop(gen) }
            if stop() {
                DispatchQueue.main.async { [weak self] in
                    if self?.scanInFlightGen == gen { self?.scanInFlightGen = nil }
                }
                return
            }
            var result: Located?
            var trail: [String] = []

            func tryContainers(_ list: [AXUIElement], rung: String) {
                for c in list.prefix(4) where result == nil && !stop() {
                    let snap = MenuLocator.snapshot(c, screens: screens)
                    // Content-only classification is reserved for real dropdown menus.
                    if let cls = MenuClassifier.classify(snap.texts, candidates: candidates, all: all, byContent: snap.isMenu) {
                        result = KeyTipEngine.located(snap, cls)
                        trail.append("\(rung):hit(\(cls.contextName)\(cls.byContent ? ",content" : ""))")
                    } else {
                        trail.append("\(rung):\(snap.role ?? "?")x\(snap.entries.count)")
                    }
                }
            }

            let cheap = MenuLocator.cheapCandidates(app: root, screens: screens, shouldStop: stop)
            trail.append("cheap calls=\(cheap.calls) menus=\(cheap.menus.count) surfaces=\(cheap.surfaces.count)")
            tryContainers(cheap.menus, rung: "menu")
            tryContainers(cheap.surfaces, rung: "surface")
            if result == nil && sweep && !stop() {
                let interest = candidates.isEmpty ? all : candidates
                let s = MenuLocator.sweep(app: root, screens: screens,
                                          interesting: { l in interest.contains { KeyMaps.anyLabelMatches($0, label: l) } },
                                          shouldStop: stop)
                trail.append("sweep visited=\(s.visited)\(s.aborted ? " aborted" : "") found=\(s.containers.count)")
                tryContainers(s.containers, rung: "sweep")
            }
            let doneAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.scanInFlightGen == gen { self.scanInFlightGen = nil }
                Diagnostics.shared.log(String(format: "locate%@: waited %.0f ms, ran %.0f ms | %@",
                                              sweep ? "+sweep" : "", (startedAt - queuedAt) * 1000,
                                              (doneAt - startedAt) * 1000, trail.joined(separator: " | ")))
                if let r = result { self.apply(r, gen: gen, screens: screens) }
            }
        }
    }

    /// Shared by the staged locator and the menu-opened push. Runs on main; re-checks every guard.
    private func apply(_ r: Located, gen: Int, screens: ScreenMap) {
        guard generation == gen, scanWindowActive, enabled, !tipsActive, !r.items.isEmpty else {
            Diagnostics.shared.log("result ignored: gen=\(generation == gen) window=\(scanWindowActive) tips=\(tipsActive)")
            return
        }
        armPopoverWatch(container: r.container)
        if let letter = typeAheadLetter {
            if let item = r.items[letter], item.enabled {
                // Typed ahead: press straight away, never draw the tips.
                Diagnostics.shared.log("type-ahead press letter=\(letter) (tips not drawn)")
                discardTypeAhead()
                activate(letter: letter, item: item, container: r.container, contextName: r.contextName)
                return
            }
            Diagnostics.shared.log("type-ahead letter=\(letter) is not a usable tip here; showing tips")
            discardTypeAhead()
        }
        items = r.items
        activeContainer = r.container
        activeContextName = r.contextName
        containerIsMenu = r.isMenu
        overlay.show(r.items.map { (letter: $0.key, frame: $0.value.frame, enabled: $0.value.enabled) }, screens: screens)
        tipsActive = true
        onWatchContainer?(r.container)
        Diagnostics.shared.log("tips shown context=\(r.contextName)\(r.byContent ? " (by content)" : "") letters=\(String(r.items.keys.sorted()))")
        Diagnostics.shared.autoTipsShown()
        tipsShownTs = now
        tipsSerial += 1
        checkTimer?.invalidate()
        checkTimer = Timer.scheduledTimer(withTimeInterval: r.isMenu ? menuPoll : groupPoll, repeats: true) { [weak self] _ in
            self?.checkContainer()
        }
        updateEngaged()
    }

    // MARK: Push notifications (from AXWatcher, main thread)

    /// Rung 0: a menu opened during a KeyTip session. Read it straight away (no search).
    /// After a trigger, the trigger's contexts are tried first; with no trigger (or none fitting),
    /// the menu's own labels may still prove which context it is.
    func menuOpened(_ menu: AXUIElement) {
        guard enabled, scanWindowActive, !tipsActive else {
            Diagnostics.shared.log("menuOpened ignored: enabled=\(enabled) scanWindow=\(scanWindowActive) tips=\(tipsActive)")
            return
        }
        let triggered = !pendingNames.isEmpty && now - pendingTs < pushWindow
        let all = contexts()
        let candidates = triggered ? pendingNames.compactMap { n in all.first { $0.name == n } } : []
        let gen = generation
        let screens = ScreenMap()
        let gate = scanGate
        // A staged probe already running for this sequence stops at its next AX call.
        gate.pushStarted(gen)
        let notifiedAt = now
        scanQueue.async { [weak self] in
            let startedAt = ProcessInfo.processInfo.systemUptime
            let snap = MenuLocator.snapshot(menu, screens: screens)
            let cls = MenuClassifier.classify(snap.texts, candidates: candidates, all: all, byContent: snap.isMenu)
            let doneAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                Diagnostics.shared.log(String(format: "menuOpened push: %@ entries=%d triggered=%@ (waited %.0f ms, ran %.0f ms)",
                                              cls.map { "context=\($0.contextName)\($0.byContent ? " by content" : "")" } ?? "no context",
                                              snap.entries.count, triggered ? "yes" : "no",
                                              (startedAt - notifiedAt) * 1000, (doneAt - startedAt) * 1000))
                guard let c = cls else { gate.pushFinished(gen); return }
                self.apply(KeyTipEngine.located(snap, c), gen: gen, screens: screens)
            }
        }
    }

    func menuClosed(_ el: AXUIElement) {
        // Arrow keys + Return picked an item in a dropdown inside a folded group: close the group too.
        if popoverWatch != nil && now - returnPressedTs < 1.0 {
            returnPressedTs = 0
            Diagnostics.shared.log("menuClosed after Return; closing folded popover")
            dismissFoldedPopover(allowEsc: true, after: 0.2)
        }
        guard tipsActive else { return }
        checkContainer(immediate: true)
    }

    /// The container with tips on it was destroyed, or a dialog took focus.
    func containerMayBeGone() {
        guard tipsActive else { return }
        checkContainer(immediate: true)
    }

    /// Clears tips if the container disappeared (or left the screen) for longer than the grace period,
    /// or once the hard lifetime is exceeded. AX calls run off the main thread.
    /// `immediate`: triggered by a push notification; no grace period, and one quick re-check if still alive.
    private func checkContainer(immediate: Bool = false, retry: Bool = true) {
        guard let container = activeContainer, tipsActive else { return }
        if now - tipsShownTs > maxTipLifetime { clearTips(); return }
        if !immediate {
            guard !checkInFlight else { return }
            checkInFlight = true
        }
        let serial = tipsSerial
        let screens = ScreenMap()
        scanQueue.async { [weak self] in
            var alive = false
            let info = AX.links(container)
            if info.role != nil, let f = info.frame, screens.isVisible(f) { alive = true }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if !immediate { self.checkInFlight = false }
                guard self.tipsSerial == serial, self.tipsActive else { return }
                if immediate {
                    if !alive {
                        Diagnostics.shared.log("container gone (push); clearing tips")
                        self.clearTips()
                    } else if retry {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                            guard let self = self, self.tipsSerial == serial else { return }
                            self.checkContainer(immediate: true, retry: false)
                        }
                    }
                    return
                }
                if alive {
                    self.containerGoneSince = nil
                } else {
                    let t = self.now
                    let since = self.containerGoneSince ?? t
                    self.containerGoneSince = since
                    if t - since > self.goneGrace { self.clearTips() }
                }
            }
        }
    }

    // MARK: Pressing an item

    /// A tip letter was chosen (typed, or typed ahead). A submenu letter keeps the tips going into
    /// the submenu; any other letter finishes and then closes a folded-group popover if one is open.
    private func activate(letter: Character, item: Item, container: AXUIElement?, contextName: String?) {
        guard item.enabled else {
            // A dimmed tip: the key is used up (so Excel does not act on it) but nothing is pressed.
            Diagnostics.shared.log("letter=\(letter) is disabled; ignored")
            NSSound.beep()
            return
        }
        let ctx = contextName.flatMap(context(named:))
        if let child = ctx?.submenus[letter] {
            Diagnostics.shared.log("AX press letter=\(letter) opens submenu context=\(child)")
            clearTips()
            discardTypeAhead()
            startScanWindow()
            triggerMatchedThisWindow = true
            scheduleActivation([child])
            press(item, container: container, mode: .submenu(child))
            return
        }
        cancelScanWindow()
        Diagnostics.shared.log("AX press letter=\(letter)")
        // Draw/Erase Border start a pen mode that Esc would cancel: only close the popover via AX for those.
        let lower = item.label.lowercased()
        let allowEsc = !(lower.contains("draw") || lower.contains("erase"))
        press(item, container: container, mode: .leaf(allowEsc: allowEsc))
    }

    private enum PressMode {
        case leaf(allowEsc: Bool)
        case submenu(String)
    }

    /// AXPress the item. If the dropdown is still open afterwards (Excel only highlighted the item),
    /// click the item's centre, but only after checking that the element under that point really is the item.
    private func press(_ item: Item, container: AXUIElement?, mode: PressMode) {
        let el = item.element
        let point = CGPoint(x: item.frame.midX, y: item.frame.midY)
        let queue = scanQueue
        queue.async { [weak self] in
            let accepted = AX.press(el)
            queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                var stillOpen = false
                if let c = container {
                    let ci = AX.links(c)
                    if ci.role != nil, let f = ci.frame, f.width > 1, f.height > 1 { stillOpen = true }
                }
                var hitIsItem = false
                if stillOpen {
                    var hit: AXUIElement?
                    let sys = AXUIElementCreateSystemWide()
                    if AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &hit) == .success, let h = hit {
                        hitIsItem = CFEqual(h, el) || (!item.label.isEmpty && AX.label(h) == item.label)
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    Diagnostics.shared.log("press result: accepted=\(accepted) menuStillOpen=\(stillOpen) hitIsItem=\(hitIsItem)")
                    guard let self = self else { return }
                    switch mode {
                    case .leaf(let allowEsc):
                        if stillOpen && hitIsItem { self.syntheticClick(at: point) }
                        // Menu still open and not confirmed as the item: the pick may not have happened.
                        if !stillOpen || hitIsItem {
                            self.dismissFoldedPopover(allowEsc: allowEsc, after: stillOpen ? 0.3 : 0.1)
                        }
                    case .submenu(let child):
                        // AXPress did not open the submenu (still no tips for it): click the item instead.
                        if stillOpen && hitIsItem && !self.tipsActive && self.pendingNames == [child] {
                            self.syntheticClick(at: point)
                        }
                    }
                }
            }
        }
    }

    private func syntheticClick(at p: CGPoint) {
        ignoreMouseUntil = now + 0.3
        KeyTipEngine.click(at: p)
    }

    /// Synthesised left click at a global (top-left origin) point; the cursor is put back afterwards.
    private static func click(at p: CGPoint) {
        let restore = CGEvent(source: nil)?.location
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        if let r = restore {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { CGWarpMouseCursorPosition(r) }
        }
    }

    // MARK: Folded-group popover

    /// Looks for the popover of a folded ribbon group around the dropdown that got tips. Runs once per
    /// dropdown; when there is no popover (a wide window) nothing is watched.
    private func armPopoverWatch(container: AXUIElement) {
        guard let pid = excelPID else { return }
        if popoverWatch != nil { schedulePopoverExpiry(); return }
        popoverSerial += 1
        let serial = popoverSerial
        let screens = ScreenMap()
        let app = rootElement() ?? AX.appElement(pid: pid)
        scanQueue.async { [weak self] in
            let (popover, trail) = KeyTipEngine.findPopover(from: container, app: app, screens: screens)
            let window = popover == nil ? nil : AX.element(app, kAXFocusedWindowAttribute)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.popoverSerial == serial, self.excelPID == pid else { return }
                guard let p = popover else {
                    Diagnostics.shared.log("popover watch: none (ancestors \(trail))")
                    return
                }
                Diagnostics.shared.log("popover watch: armed (ancestors \(trail)) focusedWindow=\(window != nil)")
                self.popoverWatch = PopoverWatch(popover: p, window: window)
                self.schedulePopoverExpiry()
                self.updateEngaged()
            }
        }
    }

    private func schedulePopoverExpiry() {
        popoverExpiry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Diagnostics.shared.log("popover watch: expired")
            self?.endPopoverWatch()
        }
        popoverExpiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + popoverWatchLifetime, execute: work)
    }

    private func endPopoverWatch() {
        popoverSerial += 1
        popoverExpiry?.cancel()
        popoverExpiry = nil
        returnPressedTs = 0
        guard popoverWatch != nil else { return }
        popoverWatch = nil
        updateEngaged()
    }

    /// Closes the watched popover after an item was picked. Tries AXCancel first; falls back to Esc only
    /// when `allowEsc` and Excel's focused window is still the one from before the pick (no dialog opened).
    private func dismissFoldedPopover(allowEsc: Bool, after delay: TimeInterval) {
        guard let watch = popoverWatch, let pid = excelPID else { return }
        let serial = popoverSerial
        let screens = ScreenMap()
        let app = rootElement() ?? AX.appElement(pid: pid)
        scanQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            func visible() -> Bool {
                let i = AX.links(watch.popover)
                return i.role != nil && (i.frame.map { screens.isVisible($0) } ?? false)
            }
            let outcome: String
            if !visible() {
                outcome = "already closed"
            } else if KeyTipEngine.hasOpenMenu(app: app, screens: screens) {
                outcome = "a dropdown is still open; left alone"
            } else {
                let focused = AX.element(app, kAXFocusedWindowAttribute)
                let sameWindow = watch.window != nil && focused != nil && CFEqual(focused!, watch.window!)
                if !sameWindow {
                    outcome = "focused window changed (dialog?); left open"
                } else {
                    let r = AXUIElementPerformAction(watch.popover, kAXCancelAction as CFString)
                    usleep(120_000)
                    if !visible() {
                        outcome = "closed via AXCancel"
                    } else if allowEsc {
                        let src = CGEventSource(stateID: .hidSystemState)
                        CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(Key.esc), keyDown: true)?.postToPid(pid)
                        CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(Key.esc), keyDown: false)?.postToPid(pid)
                        outcome = "AXCancel=\(r.rawValue) did not close it; sent Esc"
                    } else {
                        outcome = "AXCancel=\(r.rawValue) did not close it; Esc not allowed for this item"
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                Diagnostics.shared.log("folded popover: \(outcome)")
                guard let self = self, self.popoverSerial == serial else { return }
                self.endPopoverWatch()
            }
        }
    }

    /// Popover role as AppKit reports it (NSAccessibilityPopoverRole).
    private static let popoverRole = "AXPopover"

    /// Walks up from the dropdown first (one batched read per ancestor); if no ancestor is a popover,
    /// looks for a visible popover near the top of Excel's element tree. Returns the roles walked,
    /// for the diagnostics log.
    private static func findPopover(from el: AXUIElement, app: AXUIElement, screens: ScreenMap) -> (AXUIElement?, String) {
        var trail: [String] = []
        var cur: AXUIElement? = AX.links(el).parent
        for _ in 0..<12 {
            guard let c = cur else { break }
            let l = AX.links(c)
            let role = l.role ?? "?"
            trail.append(role)
            if role == popoverRole { return (c, trail.joined(separator: ">")) }
            if role == kAXApplicationRole { break }
            cur = l.parent
        }
        // Shallow search: windows, and their direct children.
        var level: [AXUIElement] = [app]
        for _ in 0..<2 {
            var next: [AXUIElement] = []
            for e in level {
                for k in AX.children(e) ?? [] {
                    let l = AX.links(k)
                    if l.role == kAXMenuBarRole { continue }
                    if l.role == popoverRole, let f = l.frame, screens.isVisible(f) {
                        return (k, trail.joined(separator: ">") + " | found by search")
                    }
                    if next.count < 200 { next.append(k) }
                }
            }
            level = next
        }
        return (nil, trail.joined(separator: ">"))
    }

    /// True while some dropdown menu of Excel's is still on screen (e.g. the user opened another one).
    private static func hasOpenMenu(app: AXUIElement, screens: ScreenMap) -> Bool {
        var cur = AX.element(app, kAXFocusedUIElementAttribute)
        for _ in 0..<6 {
            guard let c = cur else { break }
            let l = AX.links(c)
            if l.role == kAXMenuRole { return l.frame.map { screens.isVisible($0) } ?? false }
            if l.role == kAXMenuItemRole { cur = l.parent; continue }
            break
        }
        return false
    }

    private func rootElement() -> AXUIElement? {
        guard let pid = excelPID else { cachedRoot = nil; cachedRootPID = nil; return nil }
        if let r = cachedRoot, cachedRootPID == pid { return r }
        let r = AX.appElement(pid: pid)
        cachedRoot = r
        cachedRootPID = pid
        return r
    }
}
