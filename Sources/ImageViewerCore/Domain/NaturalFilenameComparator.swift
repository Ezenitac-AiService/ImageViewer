import Foundation

/// User-selectable natural filename sorting policy (`012-archive-viewer`, `Q8: C`).
public enum NaturalSortMode: String, Codable, CaseIterable, Equatable, Sendable {
    /// Windows Explorer / comic-viewer compatible 5-rule comparator (default).
    case windowsCompatible
    /// Apple Finder standard (`localizedStandardCompare(_:)`).
    case finderStandard
}

/// Shared natural filename comparator applied identically to both folders and archives (`A3`).
///
/// `windowsCompatible` implements the finalized 5-rule sweet spot:
/// 1. Fullwidth-to-halfwidth transform + Unicode NFC normalization (`.precomposedStringWithCanonicalMapping`).
/// 2. Split relative paths by `/` and compare segment-by-segment (`1권/001.jpg` < `1권_외전/001.jpg`).
/// 3. Split leaf filename into base name vs extension (base name first, extension only on tie).
/// 4. Tokenize ASCII `0-9` digits only (no `-`/`+` signs, no float `.`, no circled/Roman digits);
///    compare significant-digit length then ASCII digits (zero `Int`/`UInt64` overflow, `S1`);
///    equal numeric values defer leading-zero tie-break (`001 < 01 < 1`) until the end of the string.
/// 5. Class priority: `.` < whitespace/symbols < digits < Latin (case-insensitive) < Hangul (`ko-KR`),
///    with a final Unicode-scalar tie-breaker guaranteeing Strict Weak Ordering (`S2`).
public enum NaturalFilenameComparator {
    private static let koreanLocale = Locale(identifier: "ko_KR")

    public static func compare(_ lhs: String, _ rhs: String, mode: NaturalSortMode = .windowsCompatible) -> ComparisonResult {
        compare(sortKey(lhs, mode: mode), sortKey(rhs, mode: mode))
    }

    public static func isOrderedBefore(_ lhs: String, _ rhs: String, mode: NaturalSortMode = .windowsCompatible) -> Bool {
        compare(lhs, rhs, mode: mode) == .orderedAscending
    }

    /// Normalizes and tokenizes `name` once so sorting `n` names costs `n` preparations instead of
    /// `O(n log n)` (`017` SC-006). Ordering is identical to `compare(_:_:mode:)`, which uses it.
    public static func sortKey(_ name: String, mode: NaturalSortMode = .windowsCompatible) -> NaturalSortKey {
        let normalized = normalize(name)
        guard mode == .windowsCompatible else {
            return NaturalSortKey(mode: mode, normalized: normalized, segments: [])
        }
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let segments = parts.enumerated().map { index, part -> PreparedSegment in
            if index == parts.count - 1 {
                let (base, ext) = splitBaseAndExtension(part)
                return PreparedSegment(raw: part, tokens: [], leaf: (PreparedText(base), PreparedText(ext)))
            }
            return PreparedSegment(raw: part, tokens: tokenize(part), leaf: nil)
        }
        return NaturalSortKey(mode: mode, normalized: normalized, segments: segments)
    }

    public static func compare(_ lhs: NaturalSortKey, _ rhs: NaturalSortKey) -> ComparisonResult {
        switch lhs.mode {
        case .finderStandard:
            let result = lhs.normalized.localizedStandardCompare(rhs.normalized)
            if result != .orderedSame { return result }
            return scalarCompare(lhs.normalized, rhs.normalized)
        case .windowsCompatible:
            return compareWindowsCompatible(lhs, rhs)
        }
    }

    /// Stable natural sort of arbitrary values by a name, preparing each name once.
    public static func sorted<T>(_ values: [T], mode: NaturalSortMode, name: (T) -> String) -> [T] {
        let keyed = values.map { (key: sortKey(name($0), mode: mode), value: $0) }
        return keyed.sorted { compare($0.key, $1.key) == .orderedAscending }.map(\.value)
    }

    public static func normalize(_ input: String) -> String {
        // Normalize to Unicode NFC first, then map only fullwidth ASCII forms (`U+FF01...U+FF5E`,
        // `U+3000`) to halfwidth so Hangul syllables are never inadvertently decomposed by ICU transforms.
        let nfc = input.precomposedStringWithCanonicalMapping
        var result = ""
        result.unicodeScalars.reserveCapacity(nfc.unicodeScalars.count)
        for scalar in nfc.unicodeScalars {
            if scalar.value >= 0xFF01 && scalar.value <= 0xFF5E,
               let mapped = Unicode.Scalar(scalar.value - 0xFEE0) {
                result.unicodeScalars.append(mapped)
            } else if scalar.value == 0x3000 {
                result.unicodeScalars.append(Unicode.Scalar(0x20)!)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result.precomposedStringWithCanonicalMapping
    }

    private static func compareWindowsCompatible(_ lhs: NaturalSortKey, _ rhs: NaturalSortKey) -> ComparisonResult {
        if lhs.normalized == rhs.normalized { return .orderedSame }
        let partsL = lhs.segments
        let partsR = rhs.segments
        let minSegments = min(partsL.count, partsR.count)

        for i in 0..<minSegments {
            let cmp: ComparisonResult
            if let leafL = partsL[i].leaf, let leafR = partsR[i].leaf {
                cmp = compareLeafFilename(partsL[i].raw, leafL, partsR[i].raw, leafR)
            } else {
                let l = partsL[i].leaf.map { _ in PreparedText(partsL[i].raw) } ?? PreparedText(raw: partsL[i].raw, tokens: partsL[i].tokens)
                let r = partsR[i].leaf.map { _ in PreparedText(partsR[i].raw) } ?? PreparedText(raw: partsR[i].raw, tokens: partsR[i].tokens)
                cmp = compareSegment(l, r)
            }
            if cmp != .orderedSame { return cmp }
        }

        if partsL.count != partsR.count {
            return partsL.count < partsR.count ? .orderedAscending : .orderedDescending
        }
        return scalarCompare(lhs.normalized, rhs.normalized)
    }

    private static func compareLeafFilename(
        _ lhs: String, _ leafL: (base: PreparedText, ext: PreparedText),
        _ rhs: String, _ leafR: (base: PreparedText, ext: PreparedText)
    ) -> ComparisonResult {
        let baseCmp = compareSegment(leafL.base, leafR.base)
        if baseCmp != .orderedSame { return baseCmp }
        let extCmp = compareSegment(leafL.ext, leafR.ext)
        if extCmp != .orderedSame { return extCmp }
        return scalarCompare(lhs, rhs)
    }

    static func splitBaseAndExtension(_ name: String) -> (String, String) {
        guard let dotIndex = name.lastIndex(of: "."), dotIndex != name.startIndex else {
            return (name, "")
        }
        let base = String(name[..<dotIndex])
        let ext = String(name[name.index(after: dotIndex)...])
        return (base, ext)
    }

    enum Token: Equatable, Sendable {
        case dot
        case digits(significant: String, leadingZeroCount: Int)
        case text(String)

        var rank: Int {
            switch self {
            case .dot: return 0
            case .digits: return 2
            case .text(let s):
                guard let first = s.unicodeScalars.first else { return 1 }
                if isASCIILetter(first) { return 3 }
                if isHangul(first) { return 4 }
                if first.properties.isAlphabetic { return 5 }
                return 1 // whitespace & symbols
            }
        }
    }

    private static func compareSegment(_ lhsText: PreparedText, _ rhsText: PreparedText) -> ComparisonResult {
        let lhs = lhsText.raw
        let rhs = rhsText.raw
        if lhs == rhs { return .orderedSame }
        let tokensL = lhsText.tokens
        let tokensR = rhsText.tokens
        let count = min(tokensL.count, tokensR.count)
        var deferredZeroTie: ComparisonResult = .orderedSame

        for i in 0..<count {
            let tL = tokensL[i]
            let tR = tokensR[i]
            switch (tL, tR) {
            case (.dot, .dot):
                continue
            case (.digits(let sigL, let zL), .digits(let sigR, let zR)):
                if sigL.count != sigR.count {
                    return sigL.count < sigR.count ? .orderedAscending : .orderedDescending
                }
                if sigL != sigR {
                    return sigL < sigR ? .orderedAscending : .orderedDescending
                }
                if deferredZeroTie == .orderedSame && zL != zR {
                    // More leading zeros sorts FIRST (`001 < 01 < 1`), deferred until rest ties.
                    deferredZeroTie = zL > zR ? .orderedAscending : .orderedDescending
                }
            case (.text(let sL), .text(let sR)) where tL.rank == tR.rank:
                if sL == sR { continue }
                let cmp: ComparisonResult
                if tL.rank == 3 {
                    // ASCII letters only: case-insensitive alphabetical order equals the locale
                    // collation, without the ICU call per comparison (SC-006).
                    cmp = asciiCaseInsensitiveCompare(sL, sR)
                } else {
                    cmp = sL.compare(sR, options: [.caseInsensitive], range: nil, locale: koreanLocale)
                }
                if cmp != .orderedSame { return cmp }
            default:
                if tL.rank != tR.rank {
                    return tL.rank < tR.rank ? .orderedAscending : .orderedDescending
                }
            }
        }

        if tokensL.count != tokensR.count {
            return tokensL.count < tokensR.count ? .orderedAscending : .orderedDescending
        }
        if deferredZeroTie != .orderedSame {
            return deferredZeroTie
        }
        return scalarCompare(lhs, rhs)
    }

    static func tokenize(_ input: String) -> [Token] {
        var tokens: [Token] = []
        let scalars = Array(input.unicodeScalars)
        var i = 0

        while i < scalars.count {
            let sc = scalars[i]
            if sc == "." {
                tokens.append(.dot)
                i += 1
            } else if isASCIIDigit(sc) {
                var zeroCount = 0
                while i < scalars.count && scalars[i] == "0" {
                    zeroCount += 1
                    i += 1
                }
                var sig = ""
                while i < scalars.count && isASCIIDigit(scalars[i]) {
                    sig.unicodeScalars.append(scalars[i])
                    i += 1
                }
                if sig.isEmpty {
                    sig = "0"
                    zeroCount = max(0, zeroCount - 1)
                }
                tokens.append(.digits(significant: sig, leadingZeroCount: zeroCount))
            } else {
                let targetClass = charClass(sc)
                var text = ""
                while i < scalars.count {
                    let cur = scalars[i]
                    if cur == "." || isASCIIDigit(cur) || charClass(cur) != targetClass {
                        break
                    }
                    text.unicodeScalars.append(cur)
                    i += 1
                }
                tokens.append(.text(text))
            }
        }
        return tokens
    }

    private static func charClass(_ sc: Unicode.Scalar) -> Int {
        if isASCIILetter(sc) { return 3 }
        if isHangul(sc) { return 4 }
        if sc.properties.isAlphabetic { return 5 }
        return 1
    }

    private static func isASCIIDigit(_ sc: Unicode.Scalar) -> Bool {
        sc.value >= 0x30 && sc.value <= 0x39
    }

    private static func isASCIILetter(_ sc: Unicode.Scalar) -> Bool {
        (sc.value >= 0x41 && sc.value <= 0x5A) || (sc.value >= 0x61 && sc.value <= 0x7A)
    }

    private static func isHangul(_ sc: Unicode.Scalar) -> Bool {
        let v = sc.value
        return (v >= 0xAC00 && v <= 0xD7A3) // Hangul Syllables
            || (v >= 0x1100 && v <= 0x11FF) // Hangul Jamo
            || (v >= 0x3130 && v <= 0x318F) // Compatibility Jamo
    }

    private static func asciiCaseInsensitiveCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        var itL = lhs.utf8.makeIterator()
        var itR = rhs.utf8.makeIterator()
        while true {
            switch (itL.next(), itR.next()) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedAscending
            case (_, nil): return .orderedDescending
            case (let l?, let r?):
                let lower = { (b: UInt8) -> UInt8 in (b >= 0x41 && b <= 0x5A) ? b + 0x20 : b }
                let a = lower(l)
                let b = lower(r)
                if a != b { return a < b ? .orderedAscending : .orderedDescending }
            }
        }
    }

    private static func scalarCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        var itL = lhs.unicodeScalars.makeIterator()
        var itR = rhs.unicodeScalars.makeIterator()
        while true {
            switch (itL.next(), itR.next()) {
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedAscending
            case (_, nil): return .orderedDescending
            case (let l?, let r?):
                if l != r { return l < r ? .orderedAscending : .orderedDescending }
            }
        }
    }
}

/// A name prepared once for natural comparison (`NaturalFilenameComparator.sortKey`).
public struct NaturalSortKey: Sendable {
    public let mode: NaturalSortMode
    let normalized: String
    let segments: [PreparedSegment]
}

struct PreparedText: Sendable {
    let raw: String
    let tokens: [NaturalFilenameComparator.Token]

    init(raw: String, tokens: [NaturalFilenameComparator.Token]) {
        self.raw = raw
        self.tokens = tokens
    }

    init(_ raw: String) {
        self.init(raw: raw, tokens: NaturalFilenameComparator.tokenize(raw))
    }
}

struct PreparedSegment: Sendable {
    let raw: String
    let tokens: [NaturalFilenameComparator.Token]
    let leaf: (base: PreparedText, ext: PreparedText)?
}
