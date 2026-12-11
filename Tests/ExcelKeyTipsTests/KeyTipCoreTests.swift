import CoreGraphics
import Foundation
import Testing
@testable import ExcelKeyTips

// The KeyTips engine's pure parts: sequence rules, menu classification, label matching and
// pill placement. No Excel, no Accessibility, no AppKit windows needed.

// MARK: Sequence tracker

/// Option tap, then the keys, 0.1 s apart. Returns the outcomes of the keys.
private func run(_ keys: String, holdOption: Bool = false, gap: TimeInterval = 0.1) -> [SequenceTracker.Outcome] {
    var t = SequenceTracker()
    var ts: TimeInterval = 100
    t.optionChanged(down: true, at: ts)
    if !holdOption { t.optionChanged(down: false, at: ts + 0.05) }
    var matched = false
    var out: [SequenceTracker.Outcome] = []
    for ch in keys {
        ts += gap
        let o = t.key(ch, optionDown: holdOption, at: ts, listening: true, alreadyMatched: matched)
        if case .trigger = o { matched = true }
        out.append(o)
    }
    return out
}

@Test func homeBordersTriggers() {
    #expect(run("hb") == [.none, .trigger(["borders"])])
}

@Test func tabKeyNeverTriggersButSecondHIsFillColor() {
    #expect(run("hh") == [.none, .trigger(["fillcolor"])])
}

@Test func twoKeyTriggerFontColor() {
    #expect(run("hfc") == [.none, .none, .trigger(["fontcolor"])])
}

@Test func blockedTwoKeyCommandDoesNotFireOneKeyFallback() {
    // H A M is Align Middle: \"am\" is an empty entry, so M (Merge) must not fire.
    #expect(run("ham") == [.none, .none, .none])
}

@Test func dataThenWIsWhatIfNotView() {
    #expect(run("aw") == [.none, .trigger(["whatif"])])
}

@Test func parentDecidesBetweenSameKeyTriggers() {
    #expect(run("pb") == [.none, .trigger(["breaks"])])
    #expect(run("mo") == [.none, .trigger(["functionlist"])])
    #expect(run("ho") == [.none, .trigger(["format"])])
}

@Test func wrongParentIsNotBrokenButDoesNotTrigger() {
    // View tab has no B dropdown: no trigger, but B is a useful key so the session stays.
    #expect(run("wb") == [.none, .none])
}

@Test func uselessKeyBreaksTheSession() {
    // Y is no tab key, no trigger and starts no two-key trigger (Z would: Z K is Sparklines).
    #expect(run("hy") == [.none, .broken])
    #expect(run("hz") == [.none, .none])
}

@Test func chainTimesOut() {
    // 3.5 s between the tab key and the command: the chain is no longer valid.
    #expect(run("hb", gap: 3.5) == [.none, .none])
}

@Test func optionHeldStillCounts() {
    #expect(run("hb", holdOption: true) == [.none, .trigger(["borders"])])
}

// MARK: Label text

@Test func normalisationFoldsPunctuationAndAmpersand() {
    #expect(LabelText.normalize("Hide & Unhide") == LabelText.normalize("Hide and Unhide"))
    #expect(LabelText.normalize("More Borders\u{2026}") == "more borders")
    #expect(LabelText.normalize("Top/Bottom Rules") == "top bottom rules")
    #expect(LabelText.normalize("Top 10%") == "top 10%")
}

@Test func wholeWordContainment() {
    #expect(LabelText.containsWords("merge and center", "center"))
    #expect(!LabelText.containsWords("group", "up"))
    #expect(!LabelText.containsWords("unmerge cells", "merge cells"))
    #expect(!LabelText.containsWords("unfreeze panes", "freeze panes"))
}

// MARK: Classifier

private func entries(_ labels: [String], disabled: Set<String> = []) -> [MenuEntryText] {
    labels.map { MenuEntryText(label: LabelText.normalize($0), enabled: !disabled.contains($0)) }
}

private let all = KeyMaps.contexts(layout: .standard)
private func ctx(_ n: String) -> KeyContext { all.first { $0.name == n }! }

private let bordersMenu = [
    "Bottom Border", "Top Border", "Left Border", "Right Border", "No Border", "All Borders",
    "Outside Borders", "Thick Box Border", "Bottom Double Border", "Thick Bottom Border",
    "Top and Bottom Border", "Top and Thick Bottom Border", "Top and Double Bottom Border",
    "Draw Border", "Draw Border Grid", "Erase Border", "Line Color", "Line Style", "More Borders\u{2026}",
]

@Test func bordersByTrigger() throws {
    let e = entries(bordersMenu)
    let c = try #require(MenuClassifier.classify(e, candidates: [ctx("borders")], all: all, byContent: false))
    #expect(c.contextName == "borders")
    #expect(!c.byContent)
    #expect(bordersMenu[c.letters["B"]!] == "Bottom Border")
    #expect(bordersMenu[c.letters["K"]!] == "Thick Bottom Border")
    #expect(bordersMenu[c.letters["M"]!] == "More Borders\u{2026}")
    #expect(bordersMenu[c.letters["G"]!] == "Draw Border Grid")
}

@Test func contentDecidesFontColorVersusFillColor() throws {
    let font = try #require(MenuClassifier.classify(entries(["Automatic", "More Colors\u{2026}"]),
                                                    candidates: [], all: all, byContent: true))
    #expect(font.contextName == "fontcolor")
    #expect(font.byContent)
    let fill = try #require(MenuClassifier.classify(entries(["No Fill", "More Colors\u{2026}"]),
                                                    candidates: [], all: all, byContent: true))
    #expect(fill.contextName == "fillcolor")
}

@Test func contentFallbackOnlyForRealMenus() {
    #expect(MenuClassifier.classify(entries(["Automatic", "More Colors"]), candidates: [], all: all, byContent: false) == nil)
}

@Test func contentTieIsRefused() {
    // Insert > From Picture and Data > From Picture have the same items: never guess.
    #expect(MenuClassifier.classify(entries(["Picture From File", "Picture From Clipboard"]),
                                    candidates: [], all: all, byContent: true) == nil)
}

@Test func contentNeedsTwoMatches() {
    #expect(MenuClassifier.classify(entries(["Automatic"]), candidates: [], all: all, byContent: true) == nil)
}

@Test func triggerContextWinsOverContent() throws {
    let c = try #require(MenuClassifier.classify(entries(["Automatic", "Manual", "Partial"]),
                                                 candidates: [ctx("calcoptions")], all: all, byContent: true))
    #expect(c.contextName == "calcoptions")
    #expect(!c.byContent)
}

@Test func mergeAndUnmergeNeverSwap() throws {
    let labels = ["Merge & Center", "Merge Across", "Merge Cells", "Unmerge Cells"]
    let c = try #require(MenuClassifier.classify(entries(labels), candidates: [ctx("merge")], all: all, byContent: false))
    #expect(labels[c.letters["M"]!] == "Merge Cells")
    #expect(labels[c.letters["U"]!] == "Unmerge Cells")
    #expect(labels[c.letters["C"]!] == "Merge & Center")
}

@Test func hideAndUnhideNormalised() throws {
    let labels = ["Row Height\u{2026}", "AutoFit Row Height", "Column Width\u{2026}", "AutoFit Column Width",
                  "Default Width\u{2026}", "Hide & Unhide", "Rename Sheet", "Move or Copy Sheet\u{2026}"]
    let c = try #require(MenuClassifier.classify(entries(labels), candidates: [ctx("format")], all: all, byContent: false))
    #expect(labels[c.letters["U"]!] == "Hide & Unhide")
    #expect(labels[c.letters["H"]!] == "Row Height\u{2026}")
    #expect(labels[c.letters["A"]!] == "AutoFit Row Height")
}

@Test func insertSheetLetterSkipsRowsAndColumns() throws {
    let labels = ["Insert Cells\u{2026}", "Insert Sheet Rows", "Insert Sheet Columns", "Insert Sheet"]
    let c = try #require(MenuClassifier.classify(entries(labels), candidates: [ctx("insert")], all: all, byContent: false))
    #expect(labels[c.letters["S"]!] == "Insert Sheet")
    #expect(labels[c.letters["R"]!] == "Insert Sheet Rows")
}

@Test func disabledEntriesStillGetTheirLetter() throws {
    let labels = ["Freeze Panes", "Freeze Top Row", "Freeze First Column"]
    let e = entries(labels, disabled: ["Freeze Top Row"])
    let c = try #require(MenuClassifier.classify(e, candidates: [ctx("freeze")], all: all, byContent: false))
    let r = try #require(c.letters["R"])
    #expect(!e[r].enabled)
}

// MARK: Placement

private let screen = [CGRect(x: 0, y: 0, width: 1440, height: 900)]

@Test func pillIsCentredOnTheItemAsIn1014() {
    // Wide menu row: centred, exactly as 1.0.14 (no left-gutter placement).
    let row = CGRect(x: 100, y: 200, width: 240, height: 22)
    let p = TipPlacement.layout([("B", row)], screens: screen)[0].rect
    #expect(p.size == TipPlacement.nominal)
    #expect(p.minX == 100 + floor((240 - 16) / 2))
    #expect(p.minY == 200)
}

@Test func pillUsesThePerLetterSize() {
    let tile = CGRect(x: 100, y: 200, width: 48, height: 48)
    let p = TipPlacement.layout([("W", tile)], screens: screen, size: { _ in CGSize(width: 19, height: 22) })[0].rect
    #expect(p.width == 19)
    #expect(p.minX == 100 + floor((48 - 19) / 2))
    #expect(p.minY == 213, "rect was \(p)")
}

@Test func pillsStayOnScreen() {
    let edge = CGRect(x: 1430, y: 890, width: 40, height: 40)
    let r = TipPlacement.layout([("Z", edge)], screens: screen)[0].rect
    #expect(r.maxX <= 1440 - TipPlacement.margin)
    #expect(r.maxY <= 900 - TipPlacement.margin)
}
