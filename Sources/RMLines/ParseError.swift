// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

import Foundation

/// The errors of parsing a notebook page.
///
/// Named for what it is. Not a rendering error, and not a case about a PDF
/// context this package has never opened: those belong to the drawing, and
/// the drawing lives a package away. What is thrown here is a file that would
/// not read, and nothing else.
///
/// Frozen: this framework ships in lockstep with what links it, so there is
/// no ABI to protect — and an exhaustive `switch` over these cases in a
/// consumer is the point. A new case must break its build, not fall into an
/// `@unknown default`.
@frozen
public enum ParseError: Error, Sendable, Equatable {
    /// The data ended inside a value.
    case unexpectedEndOfData
    /// The bytes do not begin the way a page does at all. The first of them
    /// travel along, because a header nobody recognises is the one thing
    /// worth looking at.
    case unsupportedFormat(String)
    /// A page of the format all right, written to a version this reader does
    /// not parse — the version is the number in its header.
    ///
    /// Told apart from `unsupportedFormat` because the answers differ. This
    /// one is a known shape of file, and the honest answer is to leave the
    /// page out and say which format it is in; the other is bytes we cannot
    /// name, and lumping the two together would have the app tell a user
    /// about "an older format" it never read a version out of.
    case unsupportedVersion(Int)
    /// A block's version is outside the range this reader supports.
    case unsupportedBlockVersion(type: UInt8, minimum: UInt8, supported: UInt8)
    /// The page violates a rule of the format.
    case malformedPage(String)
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
extension ParseError {
    /// Whether both errors are the same case with the same payload.
    public static func == (a: ParseError, b: ParseError) -> Bool {
        switch (a, b) {
        case (.unexpectedEndOfData, .unexpectedEndOfData): true
        case (.unsupportedFormat(let x), .unsupportedFormat(let y)): x == y
        case (.unsupportedVersion(let x), .unsupportedVersion(let y)): x == y
        case (.unsupportedBlockVersion(let t, let m, let s), .unsupportedBlockVersion(let u, let n, let v)):
            t == u && m == n && s == v
        case (.malformedPage(let x), .malformedPage(let y)): x == y
        default: false
        }
    }
}
