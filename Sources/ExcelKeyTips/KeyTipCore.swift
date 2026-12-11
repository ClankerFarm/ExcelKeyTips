import CoreGraphics
import Foundation

// Pure logic of the KeyTips engine: no AX calls, no AppKit, no timers. Everything here is
// unit-tested (Tests/ExcelKeyTipsTests/KeyTipCoreTests.swift).

// MARK: - Sequence tracker

/// Shadows Excel's own KeyTip sequence (Option -> tab key -> command key) without touching it.
/// Same rules as 1.0.14, moved out of the engine so they can be tested on their own:
/// - the tab key is the first key after Option (h n p m a r w); A then W is not View;
/// - a trigger is the last two keys, else the last key; an empty entry blocks the one-key fallback;
/// - the tab key itself never fires a trigger (H H is Fill Color, but the first H is Home).
struct SequenceTracker {
    let seqTimeout: TimeInterval = 1.5
    let chainTimeout: TimeInterval = 3.0

    private(set) var parent: Character?
    private var parentTs: TimeInterval = 0
    private(set) var buffer = ""
    private var lastKeyTs: TimeInterval = 0
    private var disableWParent = false
    private(set) var keysSinceOption = 0
    private(set) var altDown = false
    private var lastAltDownTs: TimeInterval = 0

    enum Outcome: Equatable {
        /// Nothing decided; keep listening.
        case none
        /// A valid trigger: these contexts (request order) may open now.
        case trigger([String])
        /// The key cannot lead to a dropdown: the session can end.
        case broken
    }

    mutating func optionChanged(down: Bool, at ts: TimeInterval) {
        let was = altDown
        altDown = down
        if down && !was {
            lastAltDownTs = ts
            keysSinceOption = 0
        } else if !down && was {
            disableWParent = false
        }
    }

    /// Next key counts as the first after Option (nested KeyTips after a dismissed tip set).
    mutating func restartAsFirstKey() { keysSinceOption = 0 }

    /// Forget the sequence (tips cleared, session over).
    mutating func reset() {
        buffer = ""
        parent = nil
        disableWParent = false
    }

    /// Only the Option flag of a key event (no sequence logic): keeps the chain timing honest.
    mutating func noteOption(_ optionDown: Bool, at ts: TimeInterval) {
        altDown = optionDown
        if optionDown { lastAltDownTs = ts }
    }

    /// Feeds one typed character. `listening` is false outside a session (only the key count moves).
    /// `alreadyMatched`: a trigger already fired in this session, so the session is never \"broken\".
    mutating func key(_ ch: Character?, optionDown: Bool, at ts: TimeInterval,
                      listening: Bool, alreadyMatched: Bool) -> Outcome {
        noteOption(optionDown, at: ts)
        let isFirstKey = keysSinceOption == 0
        guard let ch = ch else { return .none }
        keysSinceOption += 1
        guard listening else { return .none }

        let isParent = KeyMaps.parentKeys.contains(ch)
        if isFirstKey && isParent && !(disableWParent && ch == "w") {
            parent = ch
            parentTs = ts
            disableWParent = (ch == "a")
        }
        if ts - lastKeyTs > seqTimeout { buffer = "" }
        buffer.append(ch)
        if buffer.count > 2 { buffer.removeFirst(buffer.count - 2) }
        lastKeyTs = ts

        var outcome = Outcome.none
        let isTabKey = isFirstKey && isParent
        if !isTabKey, let candidates = KeyMaps.triggers[buffer] ?? KeyMaps.triggers[String(buffer.suffix(1))] {
            let valid = candidates.filter { chainValid($0, ts) }
            if !valid.isEmpty {
                outcome = .trigger(valid.map(\.name))
                buffer = ""
            }
        }
        if case .none = outcome, !alreadyMatched {
            let useful = isParent || KeyMaps.triggers[String(ch)] != nil || KeyMaps.twoKeyPrefixes.contains(ch)
            if !useful { outcome = .broken }
        }
        return outcome
    }

    private func chainValid(_ req: TriggerRequest, _ ts: TimeInterval) -> Bool {
        guard let p = parent, p == req.parent, ts - parentTs <= chainTimeout else { return false }
        return altDown || ts - lastAltDownTs <= chainTimeout
    }
}

// MARK: - Menu classifier

/// One pickable entry of a dropdown, as the classifier sees it.
struct MenuEntryText: Equatable {
    /// Normalised label (`LabelText.normalize`).
    let label: String
    let enabled: Bool
}

struct Classification: Equatable {
    let contextName: String
    /// Tip letter -> index into the entries.
    let letters: [Character: Int]
    /// True when no trigger named this context and the menu's own content chose it.
    let byContent: Bool
}

enum MenuClassifier {
    /// Best-match letter assignment, independent of button order (pure).
    /// \"Thick Bottom Border\" can never take B (Bottom Border); \"Unmerge Cells\" never takes M.
    static func assign(_ entries: [MenuEntryText], ctx: KeyContext) -> (letters: [Character: Int], exact: Int) {
        var pairs: [(score: Int, entry: Int, letter: Character)] = []
        for (i, e) in entries.enumerated() where !e.label.isEmpty {
            for rule in ctx.normalizedMap {
                let s = KeyMaps.matchScore(ctx, patterns: rule.patterns, letter: rule.letter, label: e.label)
                if s > 0 { pairs.append((s, i, rule.letter)) }
            }
        }
        pairs.sort { $0.score != $1.score ? $0.score > $1.score : $0.entry < $1.entry }
        var letters: [Character: Int] = [:]
        var used = Set<Int>()
        var exact = 0
        for p in pairs where letters[p.letter] == nil && !used.contains(p.entry) {
            letters[p.letter] = p.entry
            used.insert(p.entry)
            if p.score >= 10_000 { exact += 1 }
        }
        return (letters, exact)
    }

    /// 1. The contexts the key sequence asked for, in request order (as 1.0.14).
    /// 2. If none fits and `byContent` is allowed (a real dropdown menu), the context the menu's
    ///    own labels prove: at least two entries matched, at least one of them exactly, and a
    ///    unique winner. A tie is refused rather than guessed.
    static func classify(_ entries: [MenuEntryText], candidates: [KeyContext], all: [KeyContext],
                         byContent: Bool) -> Classification? {
        for ctx in candidates where entries.count >= ctx.minButtons {
            let a = assign(entries, ctx: ctx)
            if !a.letters.isEmpty { return Classification(contextName: ctx.name, letters: a.letters, byContent: false) }
        }
        guard byContent else { return nil }
        var best: (exact: Int, count: Int, name: String, letters: [Character: Int])?
        var tied = false
        for ctx in all where entries.count >= ctx.minButtons {
            let a = assign(entries, ctx: ctx)
            guard a.letters.count >= 2, a.exact >= 1 else { continue }
            if let b = best {
                if (a.exact, a.letters.count) > (b.exact, b.count) {
                    best = (a.exact, a.letters.count, ctx.name, a.letters)
                    tied = false
                } else if (a.exact, a.letters.count) == (b.exact, b.count) {
                    tied = true
                }
            } else {
                best = (a.exact, a.letters.count, ctx.name, a.letters)
            }
        }
        guard let b = best, !tied else { return nil }
        return Classification(contextName: b.name, letters: b.letters, byContent: true)
    }
}

// MARK: - Tip placement

/// Where each pill goes, in AX (top-left origin, global) coordinates. Same math as 1.0.14 (and the
/// Lua original): centred on the item, kept on screen. `size` gives each letter's pill size
/// (the overlay passes Excel's own formula, `TipStyle.size(for:)`).
enum TipPlacement {
    static let nominal = CGSize(width: 16, height: 22)
    static let margin: CGFloat = 2

    static func layout(_ tips: [(letter: Character, frame: CGRect)], screens: [CGRect],
                       size: (Character) -> CGSize = { _ in nominal }) -> [(letter: Character, rect: CGRect)] {
        tips.map { tip in
            let f = tip.frame
            let pill = size(tip.letter)
            let scr = bestScreen(for: f, screens: screens)
            var x = f.minX + floor((f.width - pill.width) / 2)
            var y = f.minY + max(0, floor((f.height - pill.height) / 2))
            x = max(scr.minX + margin, min(x, scr.maxX - pill.width - margin))
            y = max(scr.minY + margin, y)
            y = min(y, scr.maxY - pill.height - margin)
            return (tip.letter, CGRect(origin: CGPoint(x: x, y: y), size: pill))
        }
    }

    static func bestScreen(for frame: CGRect, screens: [CGRect]) -> CGRect {
        var best = screens.first ?? CGRect(x: 0, y: 0, width: 10_000, height: 10_000)
        var bestArea: CGFloat = -1
        for r in screens {
            let i = r.intersection(frame)
            let area = i.isNull ? 0 : i.width * i.height
            if area > bestArea { bestArea = area; best = r }
        }
        return best
    }
}
