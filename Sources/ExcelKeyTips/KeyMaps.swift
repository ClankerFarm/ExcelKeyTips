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
    /// Letters whose item opens a submenu, mapped to the context that submenu uses.
    /// Pressing one of these keeps the tips going into the submenu instead of finishing.
    let submenus: [Character: String]
    /// `map` with every pattern normalised once (see `LabelText.normalize`), so matching a menu
    /// never re-normalises the static tables.
    let normalizedMap: [(letter: Character, patterns: [String])]

    init(name: String, map: LetterMap, minButtons: Int, sheetSpecialCase: Bool, submenus: [Character: String] = [:]) {
        self.name = name
        self.map = map
        self.minButtons = minButtons
        self.sheetSpecialCase = sheetSpecialCase
        self.submenus = submenus
        normalizedMap = map.map { (letter: $0.letter, patterns: $0.patterns.map(LabelText.normalize)) }
    }
}

struct TriggerRequest {
    let name: String
    let parent: Character
}

/// KeyTip letter maps for each supported dropdown.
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
        ("U", ["Hide & Unhide", "Hide and Unhide", "Hide/Unhide"]), ("T", ["Tab Color"]),
    ]
    static let hideUnhide: LetterMap = [
        ("R", ["Hide Rows"]), ("C", ["Hide Columns"]), ("S", ["Hide Sheet"]),
        ("O", ["Unhide Rows"]), ("L", ["Unhide Columns"]), ("H", ["Unhide Sheet"]),
    ]
    static let freeze: LetterMap = [("F", ["Freeze Panes", "Unfreeze Panes"]), ("R", ["Freeze Top Row"]), ("C", ["Freeze First Column"])]
    static let insert: LetterMap = [
        ("I", ["Insert Cells"]), ("R", ["Insert Sheet Rows"]), ("C", ["Insert Sheet Columns"]), ("S", ["Insert Sheet"]),
        ("E", ["Insert Copied Cells"]), ("A", ["Insert Table Rows"]), ("L", ["Insert Table Columns"]),
    ]
    static let delete: LetterMap = [
        ("D", ["Delete Cells"]), ("R", ["Delete Sheet Rows"]), ("C", ["Delete Sheet Columns"]),
        ("T", ["Delete Table Rows"]), ("L", ["Delete Table Columns"]), ("S", ["Delete Sheet"]),
    ]
    static let merge: LetterMap = [("C", ["Center"]), ("A", ["Merge Across"]), ("M", ["Merge Cells"]), ("U", ["Unmerge Cells"])]
    static let paste: LetterMap = [
        ("K", ["Keep Source Formatting"]), ("M", ["Match Destination Formatting"]),
        ("T", ["Keep Text Only"]), ("S", ["Paste Special"]),
        // Windows letters for the rest of the paste gallery (Transpose is X: T is Keep Text Only here).
        ("P", ["Paste"]), ("F", ["Formulas"]), ("O", ["Formulas & Number Formatting", "Formulas and Number Formatting"]),
        ("B", ["No Borders"]), ("W", ["Keep Source Column Widths", "Column Widths"]), ("X", ["Transpose"]),
        ("V", ["Values"]), ("A", ["Values & Number Formatting", "Values and Number Formatting"]),
        ("E", ["Values & Source Formatting", "Values and Source Formatting"]), ("R", ["Formatting"]),
        ("N", ["Paste Link"]), ("U", ["Picture"]), ("I", ["Linked Picture"]),
    ]
    static let copy: LetterMap = [("C", ["Copy"]), ("P", ["Copy as Picture"])]
    static let group: LetterMap = [("G", ["Group"]), ("A", ["Auto Outline"])]
    static let ungroup: LetterMap = [("U", ["Ungroup"]), ("C", ["Clear Outline"])]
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

    // MARK: Added menus (Windows Excel letters; Option replaces Alt, e.g. Alt H L H G -> Option H L H G)

    // Home
    static let underline: LetterMap = [("U", ["Underline"]), ("D", ["Double Underline"])]
    static let wrap: LetterMap = [("W", ["Wrap Text"]), ("S", ["Shrink to Fit"])]
    static let fillColor: LetterMap = [("N", ["No Fill"]), ("M", ["More Colors"])]
    static let fontColor: LetterMap = [("A", ["Automatic"]), ("M", ["More Colors"])]
    /// Windows shows the Number Format list without letters; these follow each format's name.
    static let numberFormat: LetterMap = [
        ("G", ["General"]), ("N", ["Number"]), ("C", ["Currency"]), ("A", ["Accounting"]),
        ("S", ["Short Date"]), ("L", ["Long Date"]), ("T", ["Time"]), ("P", ["Percentage"]),
        ("F", ["Fraction"]), ("E", ["Scientific"]), ("X", ["Text"]), ("M", ["More Number Formats"]),
    ]
    static let accounting: LetterMap = [("M", ["More Accounting Formats"])]
    static let condFormat: LetterMap = [
        ("H", ["Highlight Cells Rules", "Highlight Cell Rules"]), ("T", ["Top/Bottom Rules", "Top Bottom Rules"]),
        ("D", ["Data Bars"]), ("S", ["Color Scales"]), ("I", ["Icon Sets"]), ("N", ["New Rule"]),
        ("C", ["Clear Rules"]), ("R", ["Manage Rules"]),
    ]
    static let cfHighlight: LetterMap = [
        ("G", ["Greater Than"]), ("L", ["Less Than"]), ("B", ["Between"]), ("E", ["Equal To"]),
        ("T", ["Text that Contains", "Text Contains"]), ("A", ["A Date Occurring", "Date Occurring"]),
        ("D", ["Duplicate Values"]), ("M", ["More Rules"]),
    ]
    static let cfTopBottom: LetterMap = [
        ("T", ["Top 10 Items"]), ("P", ["Top 10%"]), ("B", ["Bottom 10 Items"]),
        ("O", ["Bottom 10%"]), ("A", ["Above Average"]), ("V", ["Below Average"]), ("M", ["More Rules"]),
    ]
    /// Data Bars, Color Scales and Icon Sets are swatch galleries; only their "More Rules" entry has a label.
    static let cfGallery: LetterMap = [("M", ["More Rules"])]
    static let cfClear: LetterMap = [
        ("S", ["Selected Cells"]), ("E", ["Entire Sheet"]), ("T", ["This Table"]), ("P", ["This PivotTable", "This Pivot Table"]),
    ]
    static let formatTable: LetterMap = [("N", ["New Table Style"]), ("P", ["New PivotTable Style", "New Pivot Table Style"])]
    static let cellStyles: LetterMap = [("N", ["New Cell Style"]), ("M", ["Merge Styles"])]

    // Insert
    static let forms: LetterMap = [("N", ["New Form"]), ("P", ["Preview Form"]), ("E", ["Edit Form"]), ("S", ["Send Form"])]
    static let fromPicture: LetterMap = [("F", ["Picture From File", "From File"]), ("C", ["Picture From Clipboard", "From Clipboard"])]
    static let pictures: LetterMap = [("I", ["Place in Cell"]), ("O", ["Place over Cells", "Place Over Cells"])]
    static let pictureSource: LetterMap = [
        ("B", ["Photo Browser"]), ("F", ["Picture from File", "This Device"]), ("S", ["Stock Images"]),
        ("O", ["Online Pictures"]),
    ]
    static let models3D: LetterMap = [("D", ["From Device", "This Device", "From a File"]), ("S", ["Stock 3D Models"])]
    static let smartArt: LetterMap = [
        ("L", ["List"]), ("P", ["Process"]), ("C", ["Cycle"]), ("H", ["Hierarchy"]), ("R", ["Relationship"]),
        ("M", ["Matrix"]), ("D", ["Pyramid"]), ("T", ["Picture"]),
    ]
    static let screenshot: LetterMap = [("C", ["Screen Clipping"])]
    static let sparklines: LetterMap = [("L", ["Line"]), ("O", ["Column"]), ("W", ["Win/Loss", "Win Loss"])]

    // Page Layout
    static let themes: LetterMap = [("B", ["Browse for Themes", "Browse Themes"]), ("A", ["Save Current Theme", "Save Theme"])]
    static let themeColors: LetterMap = [("C", ["Customize Colors"])]
    static let themeFonts: LetterMap = [("C", ["Customize Fonts"])]
    static let margins: LetterMap = [
        ("L", ["Last Custom Setting"]), ("N", ["Normal"]), ("W", ["Wide"]), ("R", ["Narrow"]), ("A", ["Custom Margins"]),
    ]
    static let pageOrientation: LetterMap = [("P", ["Portrait"]), ("L", ["Landscape"])]
    static let paperSize: LetterMap = [("L", ["Letter"]), ("G", ["Legal"]), ("A", ["A4"]), ("M", ["More Paper Sizes"])]
    static let printArea: LetterMap = [("S", ["Set Print Area"]), ("C", ["Clear Print Area"])]
    static let breaks: LetterMap = [
        ("I", ["Insert Page Break"]), ("R", ["Remove Page Break"]), ("A", ["Reset All Page Breaks"]),
    ]
    /// Scale to Fit Width / Height lists.
    static let scalePages: LetterMap = [
        ("A", ["Automatic"]), ("1", ["1 page"]), ("2", ["2 pages"]), ("3", ["3 pages"]), ("4", ["4 pages"]),
        ("5", ["5 pages"]), ("6", ["6 pages"]), ("7", ["7 pages"]), ("8", ["8 pages"]), ("9", ["9 pages"]),
        ("M", ["More Pages"]),
    ]

    // Formulas
    /// Function category menus (Recently Used, Financial, Logical, ...): names vary, the last entry is Insert Function.
    static let functionList: LetterMap = [("F", ["Insert Function"])]
    static let moreFunctions: LetterMap = [
        ("S", ["Statistical"]), ("E", ["Engineering"]), ("C", ["Cube"]), ("I", ["Information"]),
        ("O", ["Compatibility"]), ("W", ["Web"]),
    ]
    static let defineName: LetterMap = [("D", ["Define Name"]), ("A", ["Apply Names"])]
    static let useInFormula: LetterMap = [("P", ["Paste Names"])]
    static let removeArrows: LetterMap = [
        ("A", ["Remove Arrows"]), ("P", ["Remove Precedent Arrows"]), ("D", ["Remove Dependent Arrows"]),
    ]
    static let errorChecking: LetterMap = [
        ("K", ["Error Checking"]), ("E", ["Trace Error"]), ("C", ["Circular References"]),
    ]
    static let calcOptions: LetterMap = [
        ("A", ["Automatic"]), ("E", ["Automatic Except for Data Tables", "Automatic except Data Tables"]),
        ("M", ["Manual"]), ("P", ["Partial"]),
    ]

    // Data
    static let getData: LetterMap = [
        ("G", ["Get Data"]), ("E", ["Launch Power Query Editor", "Power Query Editor"]), ("H", ["From HTML"]),
        ("T", ["From Text (Legacy)", "From Text"]), ("L", ["From SQL Server ODBC", "SQL Server ODBC"]),
        ("D", ["From Database", "Microsoft Query"]), ("S", ["Data Source Settings"]),
    ]
    static let dataFromPicture: LetterMap = [("P", ["Picture From File", "From File"]), ("C", ["Picture From Clipboard", "From Clipboard"])]
    static let refresh: LetterMap = [
        ("A", ["Refresh All"]), ("R", ["Refresh"]), ("S", ["Refresh Status"]), ("C", ["Cancel Refresh"]),
        ("O", ["Connection Properties"]),
    ]
    static let dataValidation: LetterMap = [
        ("V", ["Data Validation"]), ("I", ["Circle Invalid Data"]), ("R", ["Clear Validation Circles"]),
    ]

    // Review
    static let notes: LetterMap = [
        ("N", ["New Note"]), ("E", ["Edit Note"]), ("P", ["Previous Note"]), ("X", ["Next Note"]),
        ("H", ["Show/Hide Note", "Show Note", "Hide Note"]), ("A", ["Show All Notes"]), ("C", ["Convert to Comments"]),
    ]

    // View
    static let focusCell: LetterMap = [("F", ["Focus Cell"]), ("C", ["Focus Color"]), ("H", ["Focus Highlight"])]
    static let macros: LetterMap = [
        ("V", ["View Macros"]), ("R", ["Record Macro"]), ("U", ["Use Relative References"]),
    ]

    /// Contexts in the original priority order, for the given borders layout.
    static func contexts(layout: BordersLayout) -> [KeyContext] {
        layout == .american ? contextsAmerican : contextsStandard
    }

    private static func build(_ borders: LetterMap) -> [KeyContext] {
        [
            KeyContext(name: "borders", map: borders, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "format", map: format, minButtons: 5, sheetSpecialCase: false, submenus: ["U": "hideunhide"]),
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
            // Added menus. Submenu contexts are only reached through their parent's letter.
            KeyContext(name: "hideunhide", map: hideUnhide, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "underline", map: underline, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "wrap", map: wrap, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "fillcolor", map: fillColor, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "fontcolor", map: fontColor, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "numberformat", map: numberFormat, minButtons: 6, sheetSpecialCase: false),
            KeyContext(name: "accounting", map: accounting, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "condformat", map: condFormat, minButtons: 5, sheetSpecialCase: false, submenus: ["H": "cfhighlight", "T": "cftopbottom", "D": "cfgallery", "S": "cfgallery", "I": "cfgallery", "C": "cfclear"]),
            KeyContext(name: "cfhighlight", map: cfHighlight, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "cftopbottom", map: cfTopBottom, minButtons: 4, sheetSpecialCase: false),
            KeyContext(name: "cfgallery", map: cfGallery, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "cfclear", map: cfClear, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "formattable", map: formatTable, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "cellstyles", map: cellStyles, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "forms", map: forms, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "frompicture", map: fromPicture, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "pictures", map: pictures, minButtons: 2, sheetSpecialCase: false, submenus: ["I": "picturesource", "O": "picturesource"]),
            KeyContext(name: "picturesource", map: pictureSource, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "models3d", map: models3D, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "smartart", map: smartArt, minButtons: 5, sheetSpecialCase: false),
            KeyContext(name: "screenshot", map: screenshot, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "sparklines", map: sparklines, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "themes", map: themes, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "themecolors", map: themeColors, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "themefonts", map: themeFonts, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "margins", map: margins, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "pageorientation", map: pageOrientation, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "papersize", map: paperSize, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "printarea", map: printArea, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "breaks", map: breaks, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "scalepages", map: scalePages, minButtons: 4, sheetSpecialCase: false),
            KeyContext(name: "functionlist", map: functionList, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "morefunctions", map: moreFunctions, minButtons: 4, sheetSpecialCase: false, submenus: ["S": "functionlist", "E": "functionlist", "C": "functionlist", "I": "functionlist", "O": "functionlist", "W": "functionlist"]),
            KeyContext(name: "definename", map: defineName, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "useinformula", map: useInFormula, minButtons: 1, sheetSpecialCase: false),
            KeyContext(name: "removearrows", map: removeArrows, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "errorchecking", map: errorChecking, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "calcoptions", map: calcOptions, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "getdata", map: getData, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "datafrompicture", map: dataFromPicture, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "refresh", map: refresh, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "datavalidation", map: dataValidation, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "notes", map: notes, minButtons: 3, sheetSpecialCase: false),
            KeyContext(name: "focuscell", map: focusCell, minButtons: 2, sheetSpecialCase: false),
            KeyContext(name: "macros", map: macros, minButtons: 2, sheetSpecialCase: false),
        ]
    }
    private static let contextsStandard = build(bordersStandard)
    private static let contextsAmerican = build(bordersAmerican)

    /// Trigger key (or 2-key sequence) -> candidate contexts and the parent ribbon key they need.
    /// Parents: h Home, n Insert, p Page Layout, m Formulas, a Data, r Review, w View.
    static let triggers: [String: [TriggerRequest]] = [
        "b": [TriggerRequest(name: "borders", parent: "h"), TriggerRequest(name: "breaks", parent: "p")],
        "o": [TriggerRequest(name: "format", parent: "h"), TriggerRequest(name: "pageorientation", parent: "p"), TriggerRequest(name: "functionlist", parent: "m")],
        "f": [TriggerRequest(name: "freeze", parent: "w")],
        "i": [TriggerRequest(name: "insert", parent: "h"), TriggerRequest(name: "functionlist", parent: "m")],
        "d": [TriggerRequest(name: "delete", parent: "h")],
        "m": [TriggerRequest(name: "merge", parent: "h"), TriggerRequest(name: "margins", parent: "p"), TriggerRequest(name: "macros", parent: "w"), TriggerRequest(name: "definename", parent: "m")],
        "v": [TriggerRequest(name: "paste", parent: "h"), TriggerRequest(name: "datavalidation", parent: "a")],
        "c": [TriggerRequest(name: "copy", parent: "h")],
        "g": [TriggerRequest(name: "group", parent: "a"), TriggerRequest(name: "functionlist", parent: "m")],
        "u": [TriggerRequest(name: "ungroup", parent: "a"), TriggerRequest(name: "autosum", parent: "h"), TriggerRequest(name: "autosum", parent: "m")],
        "fq": [TriggerRequest(name: "rotate", parent: "h")],
        "fi": [TriggerRequest(name: "fill", parent: "h")],
        "e": [TriggerRequest(name: "clear", parent: "h"), TriggerRequest(name: "equation", parent: "n"), TriggerRequest(name: "functionlist", parent: "m")],
        "s": [TriggerRequest(name: "sort", parent: "h"), TriggerRequest(name: "useinformula", parent: "m")],
        "fd": [TriggerRequest(name: "find", parent: "h")],
        "w": [TriggerRequest(name: "whatif", parent: "a"), TriggerRequest(name: "wrap", parent: "h"), TriggerRequest(name: "scalepages", parent: "p")],
        "h": [TriggerRequest(name: "fillcolor", parent: "h"), TriggerRequest(name: "scalepages", parent: "p")],
        "fc": [TriggerRequest(name: "fontcolor", parent: "h")],
        "3": [TriggerRequest(name: "underline", parent: "h")],
        "n": [TriggerRequest(name: "numberformat", parent: "h")],
        "an": [TriggerRequest(name: "accounting", parent: "h")],
        "l": [TriggerRequest(name: "condformat", parent: "h"), TriggerRequest(name: "functionlist", parent: "m")],
        "t": [TriggerRequest(name: "formattable", parent: "h"), TriggerRequest(name: "notes", parent: "r"), TriggerRequest(name: "functionlist", parent: "m")],
        "j": [TriggerRequest(name: "cellstyles", parent: "h")],
        "ff": [TriggerRequest(name: "forms", parent: "n")],
        "fp": [TriggerRequest(name: "frompicture", parent: "n")],
        // Place in Cell / Place over Cells first; some builds list the picture sources directly.
        "p": [TriggerRequest(name: "pictures", parent: "n"), TriggerRequest(name: "picturesource", parent: "n")],
        "s3": [TriggerRequest(name: "models3d", parent: "n")],
        "m1": [TriggerRequest(name: "smartart", parent: "n")],
        "sc": [TriggerRequest(name: "screenshot", parent: "n")],
        "zk": [TriggerRequest(name: "sparklines", parent: "n")],
        "th": [TriggerRequest(name: "themes", parent: "p")],
        "tc": [TriggerRequest(name: "themecolors", parent: "p")],
        "tf": [TriggerRequest(name: "themefonts", parent: "p")],
        "sz": [TriggerRequest(name: "papersize", parent: "p")],
        "r": [TriggerRequest(name: "printarea", parent: "p"), TriggerRequest(name: "refresh", parent: "a"), TriggerRequest(name: "functionlist", parent: "m")],
        "q": [TriggerRequest(name: "morefunctions", parent: "m")],
        "a": [TriggerRequest(name: "removearrows", parent: "m")],
        "k": [TriggerRequest(name: "errorchecking", parent: "m")],
        "x": [TriggerRequest(name: "calcoptions", parent: "m")],
        "pn": [TriggerRequest(name: "getdata", parent: "a")],
        "f1": [TriggerRequest(name: "datafrompicture", parent: "a")],
        "vc": [TriggerRequest(name: "focuscell", parent: "w")],
        // Two-key ribbon commands whose second letter is also a one-key trigger above (Align Middle
        // H A M, Font Size H F S, Add-ins H A S, ...). An empty entry stops the one-key fallback from
        // firing the wrong dropdown in the middle of these sequences.
        "am": [], "at": [], "ab": [], "al": [], "ac": [], "ai": [], "ao": [], "as": [], "sp": [],
        "fs": [], "fg": [], "fk": [], "fn": [], "fm": [], "fo": [],
    ]
    static let parentKeys: Set<Character> = ["h", "w", "a", "n", "p", "m", "r"]

    /// First letters of the two-key triggers ("fq" -> "f"), so "can this key still lead to a
    /// dropdown?" is one set lookup instead of a scan of every trigger.
    static let twoKeyPrefixes: Set<Character> = Set(triggers.keys.filter { $0.count == 2 }.compactMap(\.first))

    // MARK: Label matching
    //
    // Labels and patterns are compared normalised (case, accents, punctuation, "&" = "and", ellipsis
    // dropped) and a pattern must match whole words. "More Borders…" is then an exact match for
    // "More Borders", "Hide & Unhide" equals "Hide and Unhide", and "Up" can never match inside "Group".

    /// 0 = no match. An exact match beats a word match, and a longer pattern beats a shorter one,
    /// so the most specific letter wins whatever order Excel lists the buttons in.
    /// `label` must already be normalised (`LabelText.normalize`); `patterns` are normalised too.
    static func matchScore(_ ctx: KeyContext, patterns: [String], letter: Character, label: String) -> Int {
        if label.isEmpty { return 0 }
        if ctx.sheetSpecialCase && letter == "S"
            && (LabelText.containsWords(label, "columns") || LabelText.containsWords(label, "rows")) { return 0 }
        var best = 0
        for p in patterns where !p.isEmpty {
            if label == p { return 10_000 }
            if LabelText.containsWords(label, p) { best = max(best, p.count) }
        }
        return best
    }

    /// True if the (normalised) label matches any pattern of the context.
    static func anyLabelMatches(_ ctx: KeyContext, label: String) -> Bool {
        if label.isEmpty { return false }
        for entry in ctx.normalizedMap {
            for p in entry.patterns where !p.isEmpty && LabelText.containsWords(label, p) { return true }
        }
        return false
    }
}

/// Label normalisation shared by the matcher and the menu reader.
enum LabelText {
    private static let locale = Locale(identifier: "en_US")

    static func normalize(_ s: String) -> String {
        if s.isEmpty { return "" }
        let folded = s.replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: locale)
        return folded.split { !$0.isLetter && !$0.isNumber && $0 != "%" }.joined(separator: " ")
    }

    /// Whole-word containment of two normalised strings.
    static func containsWords(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        if haystack == needle { return true }
        return (" " + haystack + " ").contains(" " + needle + " ")
    }
}
