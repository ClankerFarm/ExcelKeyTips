import AppKit
import ApplicationServices

/// Key codes (ANSI virtual key codes).
private enum Key {
    static let esc = 53, ret = 36, enter = 76, tab = 48
    static let left = 123, right = 124, down = 125, up = 126
    static let delete = 51, forwardDelete = 117
    static let nav: Set<Int> = [ret, enter, tab, left, right, down, up, delete, forwardDelete]
}

/// Lets the main thread stop a background BFS between two AX calls. DispatchWorkItem.cancel() cannot
/// stop a block that is already running, so the BFS polls this instead.
private final class ScanGate {
    private let lock = NSLock()
    private var liveGen = 0
    private var fastPathGen: Int?

    func setGeneration(_ g: Int) { lock.lock(); liveGen = g; lock.unlock() }
    /// A menu-opened fast path owns this generation: any BFS for it steps aside.
    func fastPathStarted(_ g: Int) { lock.lock(); fastPathGen = g; lock.unlock() }
    /// Fast path found nothing usable: later BFS retries may run again.
    func fastPathFinished(_ g: Int) { lock.lock(); if fastPathGen == g { fastPathGen = nil }; lock.unlock() }
    func bfsShouldStop(_ g: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return liveGen != g || fastPathGen == g
    }
}

/// The KeyTips state machine (port of the Lua logic). Main-thread only.
final class KeyTipEngine {
    private struct Item {
        let element: AXUIElement
        let frame: CGRect
        var label: String = ""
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

    // Configuration
    var enabled = true
    var layout: BordersLayout = .standard
    /// Set by ExcelMonitor while Excel is frontmost.
    var excelPID: pid_t?

    // Timing constants
    private let seqTimeout: TimeInterval = 1.5
    private let chainTimeout: TimeInterval = 3.0
    private let scanWindowDuration: TimeInterval = 3.0   // silence timeout; a broken sequence ends it sooner
    private let activationDelays: [TimeInterval] = [0.03, 0.12, 0.3, 0.6, 1.0, 1.5]
    private let maxTipLifetime: TimeInterval = 15.0
    private let popoverWatchLifetime: TimeInterval = 30.0
    private let goneGrace: TimeInterval = 0.6
    private let bfsCap = 800
    private let depthCap = 4

    // State
    private(set) var scanWindowActive = false
    private var triggerMatchedThisWindow = false
    private var tipsActive = false
    private var items: [Character: Item] = [:]
    private var activeContainer: AXUIElement?
    private var keySeqBuffer = ""
    private var lastKeyTs: TimeInterval = 0
    private var lastParentKey: Character?
    private var lastParentTs: TimeInterval = 0
    private var lastAltDownTs: TimeInterval = 0
    private var altIsDown = false
    private var pendingNames: [String] = []
    private var pendingTs: TimeInterval = 0
    private var containerIsMenu = false
    private var lastEngaged = false
    private var disableWParent = false
    private var containerGoneSince: TimeInterval?
    private var keysSinceOptionDown = 0
    private var tipsShownTs: TimeInterval = 0
    /// Context of the tips on screen, so a letter that opens a submenu can carry on into it.
    private var activeContextName: String?
    private var popoverWatch: PopoverWatch?
    private var popoverSerial = 0
    private var popoverExpiry: DispatchWorkItem?
    private var returnPressedTs: TimeInterval = 0
    /// Our own fallback click must not count as the user clicking away.
    private var ignoreMouseUntil: TimeInterval = 0
    /// Type-ahead: the tip letter typed after a trigger but before the dropdown was found
    /// (Option-H-B-B in one go). Pressed the moment the scan finds it, without drawing the tips.
    private var typeAheadLetter: Character?
    /// The swallowed key events, replayed to Excel if no dropdown turns up in time.
    private var typeAheadEvents: [CGEvent] = []
    private var typeAheadGiveUp: DispatchWorkItem?
    private let typeAheadWindow: TimeInterval = 1.6

    // Async scan bookkeeping (all mutated on main only).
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
    var optionIsDown: Bool { altIsDown }
    /// Called on main whenever `isEngaged` flips.
    var onEngagedChanged: ((Bool) -> Void)?

    private func updateEngaged() {
        let e = isEngaged
        guard e != lastEngaged else { return }
        lastEngaged = e
        onEngagedChanged?(e)
    }

    // MARK: Event entry points (called from the event tap; must be fast)

    /// Returns true if the key must be swallowed.
    func handleKeyDown(keyCode: Int, char: String?, optionDown: Bool, flags: CGEventFlags, event: CGEvent? = nil) -> Bool {
        guard enabled else { return false }
        let ts = now
        if keyCode == Key.esc { cancelScanWindow(); return false }
        if popoverWatch != nil && (keyCode == Key.ret || keyCode == Key.enter) { returnPressedTs = ts }
        altIsDown = optionDown
        if optionDown { lastAltDownTs = ts }

        // Type-ahead: a trigger matched and the dropdown is still being found. Keep the scan going,
        // swallow the key and press the matching item as soon as the scan lands.
        if !tipsActive, scanWindowActive, triggerMatchedThisWindow, !pendingNames.isEmpty,
           ts - pendingTs < typeAheadWindow, !Key.nav.contains(keyCode),
           !flags.contains(.maskCommand), !flags.contains(.maskControl),
           let c = char, c.count == 1, let up = c.uppercased().first, up.isLetter || up.isNumber {
            if typeAheadLetter == nil { typeAheadLetter = up }
            if let copy = event?.copy() { typeAheadEvents.append(copy) }
            Diagnostics.shared.log("type-ahead letter=\(up) buffered=\(typeAheadEvents.count)")
            armTypeAheadGiveUp()
            return true
        }
        // Any new key invalidates in-flight scans and pending activation retries.
        cancelPendingActivations()
        if tipsActive && (flags.contains(.maskCommand) || flags.contains(.maskControl)) {
            cancelScanWindow()
            return false
        }

        // Single lowercase character typed (nil for multi-char/empty).
        var single: Character?
        if let c = char, c.count == 1 { single = c.first }

        if tipsActive {
            if Key.nav.contains(keyCode) { cancelScanWindow(); return false }
            if let ch = single, let up = String(ch).uppercased().first, let item = items[up] {
                activate(letter: up, item: item, container: activeContainer, contextName: activeContextName)
                return true
            }
            // Any other key: drop tips, keep listening so nested keytips still work.
            // Nested navigation: treat this key as the first after Option.
            clearTips()
            startScanWindow()
            keysSinceOptionDown = 0
        }

        let isFirstKey = keysSinceOptionDown == 0
        if single != nil { keysSinceOptionDown += 1 }

        if scanWindowActive, let ch = single {
            if isFirstKey && KeyMaps.parentKeys.contains(ch) && !(disableWParent && ch == "w") {
                lastParentKey = ch
                lastParentTs = ts
                disableWParent = (ch == "a")
                Diagnostics.shared.log("parent key set=\(ch)")
            } else if KeyMaps.parentKeys.contains(ch) && !isFirstKey {
                Diagnostics.shared.log("parent key ignored=\(ch) not first after Option keysSinceOptionDown=\(keysSinceOptionDown)")
            } else if KeyMaps.parentKeys.contains(ch) && disableWParent && ch == "w" {
                Diagnostics.shared.log("parent key ignored=w disableWParent=true keysSinceOptionDown=\(keysSinceOptionDown)")
            }
            if ts - lastKeyTs > seqTimeout { keySeqBuffer = "" }
            keySeqBuffer.append(ch)
            if keySeqBuffer.count > 2 { keySeqBuffer.removeFirst(keySeqBuffer.count - 2) }
            lastKeyTs = ts
            Diagnostics.shared.log("keySeqBuffer=\(keySeqBuffer)")

            // The tab key itself (Option H, Option M) never fires a dropdown, even though H H (Fill Color)
            // and M M (Define Name) use the same letter as a trigger.
            let isTabKey = isFirstKey && KeyMaps.parentKeys.contains(ch)
            if !isTabKey, let candidates = KeyMaps.triggers[keySeqBuffer] ?? KeyMaps.triggers[String(keySeqBuffer.suffix(1))] {
                var valid: [TriggerRequest] = []
                for candidate in candidates {
                    let result = chainValidity(candidate, ts)
                    Diagnostics.shared.log("trigger candidate=\(candidate.name) key=\(keySeqBuffer) chainValid=\(result.valid) reason=\(result.reason)")
                    if result.valid { valid.append(candidate) }
                }
                if !valid.isEmpty {
                    discardTypeAhead()
                    scheduleActivation(valid.map { $0.name })
                    Diagnostics.shared.requestAXDump(after: 0.8)
                    triggerMatchedThisWindow = true
                    Diagnostics.shared.autoTriggerMatched()
                    keySeqBuffer = ""
                }
            }
            // Armed only while the sequence can still lead to a dropdown: a key that is not a
            // parent key, not a trigger and not the start of a 2-key trigger ends it right away.
            if !triggerMatchedThisWindow && !tipsActive {
                let s = String(ch)
                let useful = KeyMaps.parentKeys.contains(ch) || KeyMaps.triggers[s] != nil
                    || KeyMaps.triggers.keys.contains { $0.count == 2 && $0.hasPrefix(s) }
                if !useful {
                    Diagnostics.shared.log("sequence broken by \(s); disarming")
                    cancelScanWindow()
                }
            }
        }
        return false
    }

    func handleFlagsChanged(optionDown: Bool) {
        guard enabled else { return }
        let was = altIsDown
        altIsDown = optionDown
        if optionDown && !was {
            lastAltDownTs = now
            keysSinceOptionDown = 0
            if tipsActive { clearTips() } else {
                startScanWindow()
                Diagnostics.shared.autoBegin()
            }
        } else if !optionDown && was {
            disableWParent = false
        }
    }

    /// Called when the event tap was disabled by the system; key state may be stale.
    func resetAfterTapInterruption() {
        cancelScanWindow()
        altIsDown = false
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
        altIsDown = false
    }

    // MARK: Chain / sequence

    private func chainValidity(_ req: TriggerRequest, _ ts: TimeInterval) -> (valid: Bool, reason: String) {
        guard let parent = lastParentKey else { return (false, "none parent") }
        guard parent == req.parent else { return (false, "wrong parent") }
        if ts - lastParentTs > chainTimeout { return (false, "parent timeout") }
        if !altIsDown && ts - lastAltDownTs > chainTimeout { return (false, "alt timeout") }
        return (true, "valid")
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
            self.disableWParent = false
            self.keySeqBuffer = ""
            self.lastParentKey = nil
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
        disableWParent = false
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

    /// Attempts activation at several delays; later attempts only run while no tips were found.
    private func scheduleActivation(_ names: [String]) {
        Diagnostics.shared.log("scheduleActivation names=\(names.joined(separator: ","))")
        cancelPendingActivations()
        pendingNames = names
        pendingTs = now
        let gen = generation
        for delay in activationDelays {
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.generation == gen, self.scanWindowActive, !self.tipsActive else { return }
                self.activateKeytips(names, generation: gen)
            }
            pendingActivations.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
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
        tipsActive = false
        activeContainer = nil
        activeContextName = nil
        keySeqBuffer = ""
        lastParentKey = nil
        disableWParent = false
        pendingNames = []
        updateEngaged()
    }

    /// Snapshots state on main, scans AX on the background queue, applies the result on main if still current.
    private func activateKeytips(_ requested: [String]?, generation gen: Int) {
        Diagnostics.shared.log("activateKeytips requested=\(requested?.joined(separator: ",") ?? "all")")
        guard enabled else { Diagnostics.shared.log("activateKeytips guard failed: enabled=false"); return }
        guard scanWindowActive else { Diagnostics.shared.log("activateKeytips guard failed: scanWindowActive=false"); return }
        guard excelPID != nil else { Diagnostics.shared.log("activateKeytips guard failed: excelPID=nil"); return }
        guard generation == gen else { Diagnostics.shared.log("activateKeytips guard failed: generation mismatch"); return }
        guard scanInFlightGen != gen else { Diagnostics.shared.log("activateKeytips guard failed: scan already in flight"); return }
        guard let root = rootElement() else {
            Diagnostics.shared.log("activateKeytips rootElement nil")
            return
        }
        let screens = ScreenMap()
        let all = KeyMaps.contexts(layout: layout)

        // Requested contexts in request order; otherwise every context in priority order.
        let candidates: [KeyContext]
        if let names = requested, !names.isEmpty {
            candidates = names.compactMap { n in all.first { $0.name == n } }
        } else {
            candidates = all
        }

        scanInFlightGen = gen
        Diagnostics.shared.log("activateKeytips guards passed; scan queued contexts=\(candidates.map(\.name).joined(separator: ","))")
        let gate = scanGate
        let queuedAt = now
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            let startedAt = ProcessInfo.processInfo.systemUptime
            var found: [Character: Item] = [:]
            var container: AXUIElement?
            var isMenu = false
            var contextName: String?
            var aborted = false
            var visited = 0
            var summaries: [(name: String, containerFound: Bool, buttonCount: Int, labels: [String], letters: [Character])] = []
            for ctx in candidates {
                if gate.bfsShouldStop(gen) { aborted = true; break }
                let hit = self.findContainer(root: root, ctx: ctx, screens: screens, shouldStop: { gate.bfsShouldStop(gen) })
                visited += hit.visited
                if hit.aborted { aborted = true; break }
                guard let c = hit.container else {
                    summaries.append((ctx.name, false, 0, [], []))
                    continue
                }
                let buttons = self.gatherButtons(container: c, screens: screens)
                let items = KeyTipEngine.assign(buttons.buttons, ctx: ctx)
                summaries.append((ctx.name, true, buttons.buttons.count, buttons.buttons.map { $0.label }, items.keys.sorted()))
                if !items.isEmpty { found = items; container = c; isMenu = hit.role == kAXMenuRole; contextName = ctx.name; break }
            }
            let doneAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.scanInFlightGen == gen { self.scanInFlightGen = nil }
                Diagnostics.shared.log(String(format: "BFS scan %@: waited %.0f ms, ran %.0f ms, visited %d",
                                              aborted ? "aborted" : "done", (startedAt - queuedAt) * 1000,
                                              (doneAt - startedAt) * 1000, visited))
                for summary in summaries {
                    let labels = summary.labels.prefix(20).joined(separator: " | ")
                    let letters = String(summary.letters)
                    Diagnostics.shared.log("scan context=\(summary.name) container=\(summary.containerFound ? "yes" : "no") buttons=\(summary.buttonCount) labels=[\(labels)] letters=\(letters)")
                }
                self.applyScanResult(gen: gen, found: found, container: container, containerIsMenu: isMenu,
                                     contextName: contextName, screens: screens)
            }
        }
    }

    /// Shared by the BFS path and the menu-opened fast path. Runs on main; re-checks every guard.
    private func applyScanResult(gen: Int, found: [Character: Item], container: AXUIElement?, containerIsMenu isMenu: Bool,
                                 contextName: String?, screens: ScreenMap) {
        guard generation == gen else { Diagnostics.shared.log("activateKeytips result ignored: generation mismatch"); return }
        guard scanWindowActive else { Diagnostics.shared.log("activateKeytips result ignored: scanWindowActive=false"); return }
        guard enabled else { Diagnostics.shared.log("activateKeytips result ignored: enabled=false"); return }
        guard !tipsActive else { Diagnostics.shared.log("activateKeytips result ignored: tips already active"); return }
        guard let cont = container else { Diagnostics.shared.log("activateKeytips result ignored: no container found"); return }
        guard !found.isEmpty else { Diagnostics.shared.log("activateKeytips result ignored: no tips assigned"); return }
        armPopoverWatch(container: cont)
        if let letter = typeAheadLetter {
            if let item = found[letter] {
                // Typed ahead: press straight away, never draw the tips.
                Diagnostics.shared.log("type-ahead press letter=\(letter) (tips not drawn)")
                discardTypeAhead()
                activate(letter: letter, item: item, container: cont, contextName: contextName)
                return
            }
            Diagnostics.shared.log("type-ahead letter=\(letter) is not a tip here; showing tips")
            discardTypeAhead()
        }
        items = found
        activeContainer = cont
        activeContextName = contextName
        containerIsMenu = isMenu
        overlay.show(found.map { (letter: $0.key, frame: $0.value.frame) }, screens: screens)
        tipsActive = true
        let shownLetters = String(found.keys.sorted())
        Diagnostics.shared.log("tips shown count=\(found.count) letters=\(shownLetters)")
        Diagnostics.shared.autoTipsShown()
        tipsShownTs = now
        tipsSerial += 1
        checkTimer?.invalidate()
        checkTimer = Timer.scheduledTimer(withTimeInterval: isMenu ? 1.0 : 0.2, repeats: true) { [weak self] _ in
            self?.checkContainer()
        }
        updateEngaged()
    }

    // MARK: Menu notifications (from AXWatcher, main thread)

    /// Instant path: a menu opened right after a valid trigger, so collect straight from it (no BFS).
    func menuOpened(_ menu: AXUIElement) {
        guard enabled, scanWindowActive, !tipsActive, !pendingNames.isEmpty, now - pendingTs < 1.5 else {
            Diagnostics.shared.log("menuOpened ignored: enabled=\(enabled) scanWindow=\(scanWindowActive) tips=\(tipsActive) pending=\(pendingNames.count) age=\(now - pendingTs)")
            return
        }
        let gen = generation
        let all = KeyMaps.contexts(layout: layout)
        let candidates = pendingNames.compactMap { n in all.first { $0.name == n } }
        let screens = ScreenMap()
        let gate = scanGate
        // A BFS already running for this sequence stops at its next AX call, so this read of the
        // menu waits for at most one call instead of a whole scan.
        gate.fastPathStarted(gen)
        let notifiedAt = now
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            let startedAt = ProcessInfo.processInfo.systemUptime
            // Read the menu once, then score it against each candidate context without more AX calls.
            let buttons = self.gatherButtons(container: menu, screens: screens)
            var found: [Character: Item] = [:]
            var contextName: String?
            var summary = "no usable context"
            for ctx in candidates {
                let items = KeyTipEngine.assign(buttons.buttons, ctx: ctx)
                if !items.isEmpty && buttons.buttons.count >= ctx.minButtons {
                    found = items
                    contextName = ctx.name
                    summary = "context=\(ctx.name) items=\(buttons.buttons.count) letters=\(String(items.keys.sorted()))"
                    break
                }
                summary = "context=\(ctx.name) rejected items=\(buttons.buttons.count) letters=\(items.count)"
            }
            let isMenu = buttons.rootRole == kAXMenuRole
            let doneAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                Diagnostics.shared.log(String(format: "menuOpened fast path: %@ (waited %.0f ms, ran %.0f ms)",
                                              summary, (startedAt - notifiedAt) * 1000, (doneAt - startedAt) * 1000))
                if found.isEmpty { gate.fastPathFinished(gen); return }
                self.applyScanResult(gen: gen, found: found, container: menu, containerIsMenu: isMenu,
                                     contextName: contextName, screens: screens)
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
        Diagnostics.shared.log("menuClosed while tips active; checking container")
        checkContainer(immediate: true)
    }

    /// Clears tips if the container disappeared (or left the screen) for longer than the grace period,
    /// or once the hard lifetime is exceeded. AX calls run off the main thread.
    /// `immediate`: triggered by a menu-closed notification; no grace period, and one quick re-check if still alive.
    private func checkContainer(immediate: Bool = false, retry: Bool = true) {
        guard let container = activeContainer, tipsActive else { return }
        if now - tipsShownTs > maxTipLifetime { clearTips(); return }
        if !immediate {
            guard !checkInFlight else { return }
            checkInFlight = true
        }
        let serial = tipsSerial
        let screens = ScreenMap()
        scanQueue.async {
            var alive = false
            let info = AX.info(container)
            if info.role != nil, let f = info.frame, screens.isVisible(f) { alive = true }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if !immediate { self.checkInFlight = false }
                guard self.tipsSerial == serial, self.tipsActive else { return }
                if immediate {
                    if !alive {
                        Diagnostics.shared.log("menuClosed: container gone; clearing tips")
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
        let ctx = contextName.flatMap { n in KeyMaps.contexts(layout: layout).first { $0.name == n } }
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
        queue.async {
            AX.press(el)
            queue.asyncAfter(deadline: .now() + 0.2) {
            var stillOpen = false
            if let c = container {
                let ci = AX.info(c)
                if ci.role != nil, let f = ci.frame, f.width > 1, f.height > 1 { stillOpen = true }
            }
            var hitIsItem = false
            if stillOpen {
                var hit: AXUIElement?
                let sys = AXUIElementCreateSystemWide()
                if AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &hit) == .success, let h = hit {
                    let want = AX.label(el)
                    hitIsItem = CFEqual(h, el) || (!want.isEmpty && AX.label(h) == want)
                }
            }
            DispatchQueue.main.async { [weak self] in
                Diagnostics.shared.log("press result: menuStillOpen=\(stillOpen) hitIsItem=\(hitIsItem)")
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
        scanQueue.async {
            let (popover, trail) = KeyTipEngine.findPopover(from: container, app: app, screens: screens)
            let window = popover == nil ? nil : KeyTipEngine.focusedWindow(app)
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
        scanQueue.asyncAfter(deadline: .now() + delay) {
            func visible() -> Bool {
                let i = AX.info(watch.popover)
                return i.role != nil && (i.frame.map { screens.isVisible($0) } ?? false)
            }
            let outcome: String
            if !visible() {
                outcome = "already closed"
            } else if KeyTipEngine.hasOpenMenu(app: app, screens: screens) {
                outcome = "a dropdown is still open; left alone"
            } else {
                let focused = KeyTipEngine.focusedWindow(app)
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

    /// Walks up from the dropdown first; if no ancestor is a popover, looks for a visible popover near
    /// the top of Excel's element tree. Returns the roles walked, for the diagnostics log.
    private static func findPopover(from el: AXUIElement, app: AXUIElement, screens: ScreenMap) -> (AXUIElement?, String) {
        var trail: [String] = []
        var cur = el
        for _ in 0..<12 {
            guard let ref = AX.copy(cur, kAXParentAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { break }
            let parent = ref as! AXUIElement
            let role = AX.role(parent) ?? "?"
            trail.append(role)
            if role == popoverRole { return (parent, trail.joined(separator: ">")) }
            if role == kAXApplicationRole { break }
            cur = parent
        }
        // Shallow search: windows, and their direct children.
        var level: [AXUIElement] = [app]
        for _ in 0..<2 {
            var next: [AXUIElement] = []
            for e in level {
                for k in AX.children(e) ?? [] {
                    let info = AX.info(k)
                    if info.role == kAXMenuBarRole { continue }
                    if info.role == popoverRole, let f = info.frame, screens.isVisible(f) {
                        return (k, trail.joined(separator: ">") + " | found by search")
                    }
                    if next.count < 200 { next.append(k) }
                }
            }
            level = next
        }
        return (nil, trail.joined(separator: ">"))
    }

    private static func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
        guard let ref = AX.copy(app, kAXFocusedWindowAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    /// True while some dropdown menu of Excel's is still on screen (e.g. the user opened another one).
    private static func hasOpenMenu(app: AXUIElement, screens: ScreenMap) -> Bool {
        guard let ref = AX.copy(app, kAXFocusedUIElementAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return false }
        var cur = ref as! AXUIElement
        for _ in 0..<6 {
            let role = AX.role(cur)
            if role == kAXMenuRole { return AX.frame(cur).map { screens.isVisible($0) } ?? false }
            if role == kAXMenuItemRole, let pr = AX.copy(cur, kAXParentAttribute), CFGetTypeID(pr) == AXUIElementGetTypeID() {
                cur = pr as! AXUIElement; continue
            }
            break
        }
        return false
    }

    // MARK: AX traversal

    /// Pickable entries: AXMenuItem in native dropdown menus (current Excel), AXMenuButton in the older gallery style.
    static func isItemRole(_ role: String?) -> Bool {
        role == kAXMenuItemRole || role == kAXMenuButtonRole
    }

    private func rootElement() -> AXUIElement? {
        guard let pid = excelPID else { cachedRoot = nil; cachedRootPID = nil; return nil }
        if let r = cachedRoot, cachedRootPID == pid { return r }
        let r = AX.appElement(pid: pid)
        cachedRoot = r
        cachedRootPID = pid
        return r
    }

    /// BFS for an AXGroup with enough visible AXMenuButtons, at least one matching the map.
    /// Each element is read with one batched AX call (children included). Children of a group or menu
    /// are read once while checking their parent and carry that info into the queue, so nothing is
    /// read twice. `shouldStop` is polled before every AX call.
    private func findContainer(root: AXUIElement, ctx: KeyContext, screens: ScreenMap,
                               shouldStop: () -> Bool) -> (container: AXUIElement?, role: String?, aborted: Bool, visited: Int) {
        var queue: [(element: AXUIElement, info: AXInfo?)] = [(root, nil)]
        var head = 0
        var processed = 0
        var groupFallback: AXUIElement?
        while head < queue.count && processed < bfsCap {
            if shouldStop() { return (nil, nil, true, processed) }
            processed += 1
            let (el, known) = queue[head]
            head += 1
            let elInfo = known ?? AX.info(el)
            let role = elInfo.role
            if role == kAXMenuBarRole { continue }
            if role == kAXMenuRole, !(elInfo.frame.map { screens.isVisible($0) } ?? false) { continue }
            guard let kids = elInfo.children, !kids.isEmpty else { continue }
            if role == kAXGroupRole || role == kAXMenuRole {
                var kidInfos: [(element: AXUIElement, info: AXInfo?)] = []
                kidInfos.reserveCapacity(kids.count)
                var buttons = 0
                var matches = 0
                for ch in kids {
                    if shouldStop() { return (nil, nil, true, processed) }
                    let ci = AX.info(ch)
                    kidInfos.append((ch, ci))
                    guard KeyTipEngine.isItemRole(ci.role), let f = ci.frame, screens.isVisible(f) else { continue }
                    buttons += 1
                    if KeyMaps.anyLabelMatches(ctx.map, label: ci.label) { matches += 1 }
                }
                if buttons >= ctx.minButtons && matches >= 1 {
                    // An open dropdown menu always wins; a matching ribbon/gallery group is only a fallback.
                    if role == kAXMenuRole { return (el, role, false, processed) }
                    if groupFallback == nil { groupFallback = el }
                }
                if processed < bfsCap - kids.count { queue.append(contentsOf: kidInfos) }
            } else if processed < bfsCap - kids.count {
                queue.append(contentsOf: kids.map { (element: $0, info: AXInfo?.none) })
            }
        }
        return (groupFallback, groupFallback == nil ? nil : kAXGroupRole, false, processed)
    }

    /// DFS (depth <= 4) collecting visible, labelled AXMenuButtons / AXMenuItems. One batched AX call
    /// per element (children included). Also returns the container's own role, so callers need no extra call.
    private func gatherButtons(container: AXUIElement, screens: ScreenMap) -> (buttons: [(label: String, item: Item)], rootRole: String?) {
        var buttons: [(label: String, item: Item)] = []
        var rootRole: String?
        func visit(_ el: AXUIElement, _ depth: Int) {
            if depth > depthCap || buttons.count > 64 { return }
            let info = AX.info(el)
            if depth == 0 { rootRole = info.role }
            if KeyTipEngine.isItemRole(info.role) {
                let lbl = info.label
                if !lbl.isEmpty, let f = info.frame, screens.isVisible(f) {
                    buttons.append((lbl, Item(element: el, frame: f, label: lbl)))
                }
            }
            if let kids = info.children { for k in kids { visit(k, depth + 1) } }
        }
        visit(container, 0)
        return (buttons, rootRole)
    }

    /// Assigns letters by best match (pure, no AX calls).
    /// Unlike the Lua original this doesn't depend on button order: "Thick Bottom Border" can never
    /// take "B" (Bottom Border), and "Unmerge Cells" can never take "M" (Merge Cells).
    private static func assign(_ buttons: [(label: String, item: Item)], ctx: KeyContext) -> [Character: Item] {
        // Score every (button, letter) pair and assign greedily from the best score down.
        var pairs: [(score: Int, button: Int, letter: Character)] = []
        for (bi, b) in buttons.enumerated() {
            for entry in ctx.map {
                let s = KeyMaps.matchScore(ctx, patterns: entry.patterns, letter: entry.letter, label: b.label)
                if s > 0 { pairs.append((s, bi, entry.letter)) }
            }
        }
        pairs.sort { $0.score != $1.score ? $0.score > $1.score : $0.button < $1.button }
        var found: [Character: Item] = [:]
        var usedButtons = Set<Int>()
        for p in pairs where found[p.letter] == nil && !usedButtons.contains(p.button) {
            found[p.letter] = buttons[p.button].item
            usedButtons.insert(p.button)
        }
        return found
    }
}
