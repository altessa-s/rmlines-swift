// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

/// A stroke's colour. The values are indexes into the tablet's palette.
///
/// Frozen: this framework ships in lockstep with what links it, so there is
/// no ABI to protect — and an exhaustive `switch` over these cases in a
/// consumer is the point. A new case must break its build, not fall into an
/// `@unknown default`.
@frozen
public enum PenColor: Int, Sendable, CaseIterable {
    /// Black.
    case black = 0
    /// Gray.
    case gray = 1
    /// White.
    case white = 2
    /// Yellow.
    case yellow = 3
    /// Green.
    case green = 4
    /// Pink.
    case pink = 5
    /// Blue.
    case blue = 6
    /// Red.
    case red = 7
    /// The palette's `GrayOverlap` gray, index 8.
    case grayOverlap = 8
    /// The highlighter, whose colour is carried by an `argb` value beside it.
    case highlight = 9
    /// The second green.
    case green2 = 10
    /// Cyan.
    case cyan = 11
    /// Magenta.
    case magenta = 12
    /// The second yellow.
    case yellow2 = 13
    /// The highlighter's blue and orange under indexes of their own. The
    /// tablet's palette names them (`HighlighterBlue = 0xFFBEEAFE`,
    /// `HighlighterOrange = 0xFFFFC38C`), and the format admits them in
    /// `tag 2` with no `argb` beside it; pages usually spell the same two
    /// colours as `9` plus `argb`.
    case highlighterBlue = 14
    /// Highlighter orange.
    case highlighterOrange = 15
    /// Highlighter gray.
    case highlighterGray = 16

    // How an index is coloured belongs to the renderer: the tablet keeps
    // three palettes over one set of indexes (pen, highlighter, text
    // highlight), and each has to be taken from the tablet's own output
    // rather than guessed.
}

/// Equality spelled out rather than synthesised.
///
/// `@frozen` lets a consumer compare two values directly, through the witness
/// the compiler derives — and that witness is internal, so it is absent from
/// this module's symbol table when RMLines is linked as a binary framework.
/// The reference resolves in a release build, where the comparison is inlined,
/// and fails to link in a debug one. Declaring `==` here puts the comparison
/// behind an exported symbol, which costs nothing and keeps `@frozen`: a new
/// case must still break a consumer's build rather than fall into an
/// `@unknown default`.
extension PenColor {
    /// Whether both colours have the same raw value.
    public static func == (a: PenColor, b: PenColor) -> Bool {
        a.rawValue == b.rawValue
    }
}
