import AppKit
import ApplicationServices

/// A dropdown read once: its pickable entries with everything the engine needs afterwards.
struct MenuSnapshot {
    struct Entry {
        let element: AXUIElement
        let label: String
        let text: MenuEntryText
        let frame: CGRect
    }
    let container: AXUIElement
    let role: String?
    let entries: [Entry]

    var texts: [MenuEntryText] { entries.map(\.text) }
    var isMenu: Bool { role == kAXMenuRole }
}

/// Finds Excel's open dropdown. Runs on the engine's scan queue only.
///
/// Staged locator, cheapest first (each stage only runs if the one before found nothing usable):
///   0. push   - the element in kAXMenuOpenedNotification (the engine handles this one; no search)
///   1. focus  - focused element and its ancestors, plus AXShownMenuUIElement   (about 2-10 AX calls)
///   2. top    - Excel's top-level children and their direct children: open menus and popovers
///                                                                             (about 5-60 AX calls)
///   3. sweep  - one pruned, time-boxed breadth-first pass for every candidate context at once
///                                                                             (bounded: 250 ms / 600 nodes)
/// 1.0.14 ran rung 3 (unpruned, up to 800 nodes) once per candidate context on every retry.
enum MenuLocator {
    /// Pickable entries: AXMenuItem in native dropdown menus (current Excel), AXMenuButton in the
    /// older gallery style.
    static func isItemRole(_ role: String?) -> Bool {
        role == kAXMenuItemRole || role == kAXMenuButtonRole
    }

    /// Popup surfaces that are not the document window: a folded ribbon group, a gallery panel.
    private static let popoverRole = "AXPopover"
    private static func isPopupSurface(role: String?, subrole: String?) -> Bool {
        if role == popoverRole { return true }
        guard role == kAXWindowRole else { return false }
        return subrole == "AXFloatingWindow" || subrole == "AXUnknown" || subrole == "AXSystemFloatingWindow"
    }

    /// Big subtrees that can never hold a ribbon dropdown (the sheet grid, text areas, ...).
    /// The 1.0.14 sweep walked into them and spent its node budget there.
    private static let prunedRoles: Set<String> = [
        kAXMenuBarRole, "AXLayoutArea", "AXTable", "AXOutline", "AXRow", "AXCell", "AXColumn",
        "AXTextArea", "AXTextField", "AXDocument", "AXGrid", "AXWebArea", "AXScrollBar", "AXSplitter",
    ]

    // MARK: Rungs 1 and 2

    /// Candidate containers from the focus chain and the top level, most likely first, no duplicates.
    /// Menus come before popup surfaces: an open dropdown always wins over the panel around it.
    static func cheapCandidates(app: AXUIElement, screens: ScreenMap, shouldStop: () -> Bool) -> (menus: [AXUIElement], surfaces: [AXUIElement], calls: Int) {
        var menus: [AXUIElement] = []
        var surfaces: [AXUIElement] = []
        var calls = 0
        func known(_ e: AXUIElement) -> Bool {
            menus.contains { CFEqual($0, e) } || surfaces.contains { CFEqual($0, e) }
        }
        func addMenu(_ e: AXUIElement) { if !known(e) { menus.append(e) } }
        func addSurface(_ e: AXUIElement) { if !known(e) { surfaces.append(e) } }
        func visible(_ f: CGRect?) -> Bool { f.map { screens.isVisible($0) } ?? false }

        // Rung 1: what Excel says is focused / shown.
        calls += 1
        if let shown = AX.element(app, AX.shownMenuAttribute) { addMenu(shown) }
        calls += 1
        var cur = AX.element(app, kAXFocusedUIElementAttribute)
        for _ in 0..<8 {
            guard let c = cur, !shouldStop() else { break }
            let l = AX.links(c)
            calls += 1
            if l.role == kAXMenuRole, visible(l.frame) { addMenu(c); break }
            if let shown = l.shownMenu { addMenu(shown); break }
            if isPopupSurface(role: l.role, subrole: l.subrole), visible(l.frame) { addSurface(c) }
            if l.role == kAXApplicationRole || l.role == kAXWindowRole { break }
            cur = l.parent
        }
        if !menus.isEmpty { return (menus, surfaces, calls) }

        // Rung 2: top level and one level below (open menus live here; so do folded-group popovers).
        var budget = 60
        for top in AX.children(app) ?? [] {
            calls += 1
            guard budget > 0, !shouldStop() else { break }
            budget -= 1
            let l = AX.links(top)
            calls += 1
            if l.role == kAXMenuBarRole { continue }
            if l.role == kAXMenuRole { if visible(l.frame) { addMenu(top) }; continue }
            let surface = isPopupSurface(role: l.role, subrole: l.subrole) && visible(l.frame)
            for child in AX.children(top) ?? [] {
                guard budget > 0, !shouldStop() else { break }
                budget -= 1
                let cl = AX.links(child)
                calls += 1
                if cl.role == kAXMenuRole, visible(cl.frame) { addMenu(child) }
                else if isPopupSurface(role: cl.role, subrole: cl.subrole), visible(cl.frame) { addSurface(child) }
            }
            if surface { addSurface(top) }
        }
        return (menus, surfaces, calls)
    }

    // MARK: Rung 3

    /// One pruned breadth-first pass. `interesting` says whether a (normalised) label could belong
    /// to any context still in play, so a single pass serves every candidate context.
    /// Returns the first qualifying visible AXMenu (and stops there), else qualifying groups in
    /// breadth-first order.
    static func sweep(app: AXUIElement, screens: ScreenMap, interesting: (String) -> Bool,
                      budget: TimeInterval = 0.25, cap: Int = 600,
                      shouldStop: () -> Bool) -> (containers: [AXUIElement], visited: Int, aborted: Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var queue: [(element: AXUIElement, info: AXInfo?)] = [(app, nil)]
        var head = 0
        var visited = 0
        var groups: [AXUIElement] = []
        while head < queue.count && visited < cap {
            if shouldStop() { return ([], visited, true) }
            if ProcessInfo.processInfo.systemUptime > deadline { break }
            let (el, known) = queue[head]
            head += 1
            visited += 1
            let info = known ?? AX.info(el)
            guard let role = info.role, !prunedRoles.contains(role) else { continue }
            if role == kAXMenuRole, !(info.frame.map { screens.isVisible($0) } ?? false) { continue }
            guard let kids = info.children, !kids.isEmpty else { continue }
            let room = queue.count - head < cap - visited
            if role == kAXGroupRole || role == kAXMenuRole {
                var kidInfos: [(element: AXUIElement, info: AXInfo?)] = []
                kidInfos.reserveCapacity(kids.count)
                var items = 0, matches = 0
                for ch in kids {
                    if shouldStop() { return ([], visited, true) }
                    let ci = AX.info(ch)
                    kidInfos.append((ch, ci))
                    guard isItemRole(ci.role), let f = ci.frame, screens.isVisible(f) else { continue }
                    items += 1
                    if interesting(LabelText.normalize(ci.label)) { matches += 1 }
                }
                if matches >= 1 {
                    if role == kAXMenuRole { return ([el] + groups, visited, false) }
                    if items >= 2 { groups.append(el) }
                }
                if room { queue.append(contentsOf: kidInfos) }
            } else if room {
                queue.append(contentsOf: kids.map { (element: $0, info: AXInfo?.none) })
            }
        }
        return (groups, visited, false)
    }

    // MARK: Reading a container

    /// Depth-first read (depth <= 4, <= 64 entries) of the visible, labelled entries. One batched AX
    /// call per element. Also returns the container's own role, so callers need no extra call.
    static func snapshot(_ container: AXUIElement, screens: ScreenMap, depthCap: Int = 4) -> MenuSnapshot {
        var entries: [MenuSnapshot.Entry] = []
        var rootRole: String?
        func visit(_ el: AXUIElement, _ depth: Int) {
            if depth > depthCap || entries.count >= 64 { return }
            let info = AX.info(el)
            if depth == 0 { rootRole = info.role }
            // A closed submenu below an item is not on screen: skip it whole.
            if depth > 0, info.role == kAXMenuRole, !(info.frame.map { screens.isVisible($0) } ?? false) { return }
            if isItemRole(info.role), !info.label.isEmpty, let f = info.frame, screens.isVisible(f) {
                entries.append(.init(element: el, label: info.label,
                                     text: MenuEntryText(label: LabelText.normalize(info.label), enabled: info.enabled),
                                     frame: f))
            }
            if let kids = info.children { for k in kids { visit(k, depth + 1) } }
        }
        visit(container, 0)
        return MenuSnapshot(container: container, role: rootRole, entries: entries)
    }
}
