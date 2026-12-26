// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

internal import CRMLines
import Foundation

/// Parsing a notebook page (the `.rm` format, version 6).
///
/// rmlines-lib reads the page; this enum hands its result over as `RMPage`.
/// What goes unread is counted in `RMPage.skippedBlocks`:
/// a block of a type this parser does not know, and a block of a known type
/// that would not read. The service blocks every page opens with hold nothing
/// to draw and are stepped over uncounted — counting them would put three on
/// every page ever written and leave a real loss indistinguishable from the
/// floor.
public enum RMParser {
    /// What every page begins with, whatever its generation: 32 characters,
    /// the version number right behind them.
    public static let headerPrefix = "reMarkable .lines file, version="
    /// The file header, exactly 43 bytes including the padding spaces.
    public static let header = headerPrefix + "\(supportedVersion)          "
    /// The one version this parser reads. Versions 3 and 5 carry the same
    /// 43-byte header with another digit in it and nothing else in common: a
    /// flat container of counters rather than the tagged CRDT blocks of version 6.
    public static let supportedVersion = 6

    /// The version a header declares, or `nil` when the bytes are not one.
    ///
    /// Read out of the header rather than compared against a list of known
    /// spellings: the point is to recognise a generation nobody has written
    /// down yet — a future 7 as much as the 3 and the 5 behind us — and say
    /// its number instead of calling the file unrecognisable.
    public static func version(inHeader header: String) -> Int? {
        guard header.hasPrefix(headerPrefix) else { return nil }

        let digits = header.dropFirst(headerPrefix.count).prefix(while: \.isNumber)
        // A single leading digit is what the format writes; the padding
        // spaces behind it stop the scan. An empty run means the header only
        // looks like one.
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Parses the bytes of one `.rm` page, reporting what it could not read through `RMLinesLog`.
    ///
    /// - Throws: `ParseError` for bytes that are not a page this reader
    ///   reads, and `POSIXError(.ENOMEM)` when memory runs out.
    public static func parsePage(_ data: Data) throws -> RMPage {
        guard !data.isEmpty else { throw ParseError.unexpectedEndOfData }

        var error = rm_error()
        var page: UnsafeMutablePointer<rm_page>?
        let status = data.withUnsafeBytes { raw in
            rm_parse_page(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &page, &error)
        }

        guard status == RM_OK, let page else { throw CFailure(error: error).parseError }

        defer { rm_page_free(page) }

        return RMPage(page.pointee)
    }
}
