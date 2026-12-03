import Foundation

/// Ordered list of (tip letter, label patterns). Ordered so letter assignment is deterministic.
typealias LetterMap = [(letter: Character, patterns: [String])]

enum BordersLayout: String {
    case standard
    case american   // shown as "Windows" in the menu; raw value kept so saved settings still load
}

struct KeyContext {
    let name: String
    let map: LetterMap
    let minButtons: Int
    /// INSERT/DELETE: letter "S" must skip labels containing "rows" or "columns".
    let sheetSpecialCase: Bool
}

struct TriggerRequest {
    let name: String
    let parent: Character
}

/// Letter maps from the original Hammerspoon script: https://github.com/jacber01/Excel-mac-keytips
enum KeyMaps {
    static let bordersStandard: LetterMap = [
        ("B", ["Bottom Border"]), ("T", ["Top Border"]), ("L", ["Left Border"]), ("R", ["Right Border"]),
        ("N", ["No Border"]), ("A", ["All Borders"]), ("O", ["Outside Borders"]), ("H", ["Thick Box Border"]),
        ("M", ["More Borders"]), ("D", ["Bottom Double Border"]), ("K", ["Thick Bottom Border"]),
        ("P", ["Top and Bottom Border"]), ("U", ["Top and Thick Bottom Border"]),
        ("E", ["Top and Double Bottom Border"]), ("G", ["Draw Border Grid"]), ("S", ["Erase Border"]),
    ]
    // American borders layout, from the same script's "American Layout" variant.
    static let bordersAmerican: LetterMap = [
        ("O", ["Bottom Border"]), ("P", ["Top Border"]), ("L", ["Left Border"]), ("R", ["Right Border"]),
        ("N", ["No Border"]), ("A", ["All Borders"]), ("S", ["Outside Borders"]), ("T", ["Thick Box Border"]),
        ("M", ["More Borders"]), ("B", ["Bottom Double Border"]), ("H", ["Thick Bottom Border"]),
        ("D", ["Top and Bottom Border"]), ("C", ["Top and Thick Bottom Border"]),
        ("U", ["Top and Double Bottom Border"]), ("G", ["Draw Border Grid"]), ("E", ["Erase Border"]),
    ]
    static let format: LetterMap = [
        ("H", ["Row Height"]), ("A", ["AutoFit Row Height"]), ("W", ["Column Width"]),
        ("I", ["AutoFit Column Width"]), ("D", ["Default Width"]), ("R", ["Rename Sheet"]),
        ("M", ["Move or Copy Sheet"]), ("P", ["Protect Sheet"]), ("L", ["Lock Cell"]), ("F", ["Format Cells"]),
    ]
    static let freeze: LetterMap = [("F", ["Freeze Panes"]), ("R", ["Freeze Top Row"]), ("C", ["Freeze First Column"])]
    static let insert: LetterMap = [("I", ["Insert Cells"]), ("R", ["Insert Sheet Rows"]), ("C", ["Insert Sheet Columns"]), ("S", ["Insert Sheet"])]
    static let delete: LetterMap = [
        ("D", ["Delete Cells"]), ("R", ["Delete Sheet Rows"]), ("C", ["Delete Sheet Columns"]),
        ("T", ["Delete Table Rows"]), ("L", ["Delete Table Columns"]), ("S", ["Delete Sheet"]),
    ]
    static let merge: LetterMap = [("C", ["Center"]), ("A", ["Merge Across"]), ("M", ["Merge Cells"]), ("U", ["Unmerge Cells"])]
    static let paste: LetterMap = [
        ("K", ["Keep Source Formatting"]), ("M", ["Match Destination Formatting"]),
        ("T", ["Keep Text Only"]), ("S", ["Paste Special"]),
    ]
    static let copy: LetterMap = [("C", ["Copy"]), ("P", ["Copy as Picture"])]
    static let group: LetterMap = [("G", ["Group"])]
    static let ungroup: LetterMap = [("U", ["Ungroup"])]
    static let autosum: LetterMap = [
        ("S", ["Sum"]), ("A", ["Average"]), ("C", ["Count Numbers"]), ("X", ["Max"]), ("I", ["Min"]), ("M", ["More Functions"]),
    ]
    static let rotate: LetterMap = [
        ("A", ["Angle Counterclockwise"]), ("C", ["Angle Clockwise"]), ("V", ["Vertical Text"]),
        ("U", ["Rotate Text Up"]), ("D", ["Rotate Text Down"]), ("M", ["Format Cell Alignment"]),
    ]
    static let fill: LetterMap = [
        ("U", ["Up"]), ("D", ["Down"]), ("R", ["Right"]), ("L", ["Left"]), ("S", ["Series"]),
        ("A", ["Across Workbooks"]), ("J", ["Justify"]), ("F", ["Flash Fill"]),
    ]
    static let clear: LetterMap = [
        ("A", ["Clear All"]), ("F", ["Clear Formats"]), ("C", ["Clear Contents"]),
        ("N", ["Clear Comments and Notes"]), ("H", ["Clear Hyperlinks"]), ("R", ["Remove Hyperlinks"]),
    ]
    static let sort: LetterMap = [
        ("A", ["Sort A to Z"]), ("Z", ["Sort Z to A"]), ("C", ["Custom Sort"]), ("F", ["Filter"]),
        ("L", ["Clear"]), ("R", ["Reapply"]),
    ]
    static let find: LetterMap = [
        ("F", ["Find"]), ("R", ["Replace"]), ("G", ["Go To"]), ("S", ["Go To Special"]), ("K", ["Constants"]),
        ("O", ["Formulas"]), ("N", ["Notes"]), ("C", ["Conditional Formatting"]), ("D", ["Data Validation"]),
        ("B", ["Select Objects"]), ("P", ["Selection Pane"]),
    ]
    static let equation: LetterMap = [("I", ["Insert New Equation"])]
    static let whatif: LetterMap = [("S", ["Scenario Manager"]), ("G", ["Goal Seek"]), ("T", ["Data Table"])]

    /// Contexts in the original priority order, for the given borders layout.
    static func contexts(layout: BordersLayout) -> [KeyContext] {
        layout == .american ? contextsAmerican : contextsStandard
    }

    private static func build(_ borders: LetterMap) -> [KeyContext] {
        [
            KeyContext(name: "borders", map: borders, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "format", map: format, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "freeze", map: freeze, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "insert", map: insert, minButtons: 4, sheetSpecialCase: true),
            KeyContext(name: "delete", map: delete, minButtons: 5, sheetSpecialCase: true),
            KeyContext(name: "merge", map: merge, minButtons: 4, sheetSpecialCase: false),
            KeyContext(name: "paste", map: paste, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "copy", map: copy, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "group", map: group, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "ungroup", map: ungroup, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "autosum", map: autosum, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "rotate", map: rotate, minButtons: 4, sheetSpecialCase: false),
            KeyContext(name: "fill", map: fill, minButtons: 6, sheetSpecialCase: false),
            KeyContext(name: "clear", map: clear, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "sort", map: sort, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "find", map: find, minButtons: 6, sheetSpecialCase: false),
            KeyContext(name: "equation", map: equation, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "whatif", map: whatif, minButtons: 3, sheetSpecialCase: false),
        ]
    }
    private static let contextsStandard = build(bordersStandard)
    private static let contextsAmerican = build(bordersAmerican)

    /// Trigger key (or 2-key sequence) -> candidate contexts and the parent ribbon key they need.
    static let triggers: [String: [TriggerRequest]] = [
        "b": [TriggerRequest(name: "borders", parent: "h")],
        "o": [TriggerRequest(name: "format", parent: "h")],
        "f": [TriggerRequest(name: "freeze", parent: "w")],
        "i": [TriggerRequest(name: "insert", parent: "h")],
        "d": [TriggerRequest(name: "delete", parent: "h")],
        "m": [TriggerRequest(name: "merge", parent: "h")],
        "v": [TriggerRequest(name: "paste", parent: "h")],
        "c": [TriggerRequest(name: "copy", parent: "h")],
        "g": [TriggerRequest(name: "group", parent: "a")],
        "u": [TriggerRequest(name: "ungroup", parent: "a"), TriggerRequest(name: "autosum", parent: "h")],
        "fq": [TriggerRequest(name: "rotate", parent: "h")],
        "fi": [TriggerRequest(name: "fill", parent: "h")],
        "e": [TriggerRequest(name: "clear", parent: "h"), TriggerRequest(name: "equation", parent: "n")],
        "s": [TriggerRequest(name: "sort", parent: "h")],
        "fd": [TriggerRequest(name: "find", parent: "h")],
        "w": [TriggerRequest(name: "whatif", parent: "a")],
    ]
    static let parentKeys: Set<Character> = ["h", "w", "a", "n"]

    // MARK: Label matching (labelMatches / anyLabelMatches)

    static func labelMatches(_ ctx: KeyContext, patterns: [String], letter: Character, label: String) -> Bool {
        if label.isEmpty { return false }
        let lower = label.lowercased()
        if ctx.sheetSpecialCase && letter == "S" && (lower.contains("columns") || lower.contains("rows")) { return false }
        for p in patterns where lower.contains(p.lowercased()) { return true }
        return false
    }

    /// 0 = no match. An exact match beats a substring match, and a longer pattern beats a shorter one,
    /// so the most specific letter wins whatever order Excel lists the buttons in.
    static func matchScore(_ ctx: KeyContext, patterns: [String], letter: Character, label: String) -> Int {
        guard labelMatches(ctx, patterns: patterns, letter: letter, label: label) else { return 0 }
        let lower = label.lowercased().trimmingCharacters(in: .whitespaces)
        var best = 0
        for p in patterns {
            let pl = p.lowercased()
            if lower == pl { best = max(best, 10_000) }
            else if lower.contains(pl) { best = max(best, pl.count) }
        }
        return best
    }

    static func anyLabelMatches(_ map: LetterMap, label: String) -> Bool {
        if label.isEmpty { return false }
        let lower = label.lowercased()
        for entry in map {
            for p in entry.patterns where lower.contains(p.lowercased()) { return true }
        }
        return false
    }
}
