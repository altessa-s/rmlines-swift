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

/// Low-level reading of the `.rm` format: little-endian numbers, varuints,
/// tags and subblocks. A value type, so that the read position does not drift
/// apart between calls.
struct RMBinaryReader {
    /// The format's tag types.
    enum TagType: UInt8 {
        /// A tag whose value is an identifier.
        case id = 0xF
        /// A tag whose value is a length-prefixed block.
        case length4 = 0xC
        /// A tag whose value is eight bytes.
        case byte8 = 0x8
        /// A tag whose value is four bytes.
        case byte4 = 0x4
        /// A tag whose value is one byte.
        case byte1 = 0x1
    }

    /// The bytes are read in place rather than copied into an array first:
    /// a notebook is parsed page by page in a loop, and a copy would be a
    /// per-page allocation for nothing.
    private let data: Data
    /// A `Data` slice keeps its parent's indices, so every read below goes
    /// through this base — a slice must parse the same as a fresh copy.
    private let base: Data.Index
    private(set) var offset: Int

    /// The size of the data in bytes.
    var count: Int { data.count }
    /// How many bytes are left to read.
    var remaining: Int { data.count - offset }

    /// Creates a reader over the data.
    init(_ data: Data) {
        self.data = data
        base = data.startIndex
        offset = 0
    }

    /// Moves the read position, throwing when it lies outside the data.
    mutating func seek(to position: Int) throws {
        guard position >= 0, position <= data.count else { throw ParseError.unexpectedEndOfData }

        offset = position
    }

    /// Reads the next `length` bytes and copies them out.
    mutating func readBytes(_ length: Int) throws -> [UInt8] {
        let start = try advance(by: length)
        return [UInt8](data[start..<(start + length)])
    }

    /// Lends the next `length` bytes to `body` without copying them.
    mutating func withBytes<T>(_ length: Int, _ body: (UnsafeRawBufferPointer) throws -> T) throws -> T {
        let start = try advance(by: length) - base
        return try data.withUnsafeBytes { bytes in
            try body(UnsafeRawBufferPointer(rebasing: bytes[start..<(start + length)]))
        }
    }

    /// The parent advances past the whole field, including any extension bytes.
    /// A child shares the storage but can only seek and read within that field.
    mutating func readRegion(_ length: Int) throws -> RMBinaryReader {
        let start = try advance(by: length)
        return RMBinaryReader(data[start..<(start + length)])
    }

    /// Reads a length-prefixed block and returns a reader limited to its bytes.
    mutating func readLengthPrefixedRegion() throws -> RMBinaryReader {
        let length = Int(try readUInt32())
        return try readRegion(length)
    }

    /// Claims `length` bytes and answers where they begin in `data`, so that
    /// a number is read out of the bytes where they lie: a point costs four
    /// to six of these reads, and an array per read would be an allocation
    /// per coordinate of every stroke on the page.
    private mutating func advance(by length: Int) throws -> Data.Index {
        guard length >= 0, offset <= data.count - length else {
            throw ParseError.unexpectedEndOfData
        }

        defer { offset += length }

        return base + offset
    }

    /// Reads one byte.
    mutating func readUInt8() throws -> UInt8 {
        guard offset < data.count else { throw ParseError.unexpectedEndOfData }

        defer { offset += 1 }

        return data[base + offset]
    }

    /// Reads a little-endian integer of the given type.
    private mutating func readInteger<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        // Wire fields may start at any byte.
        try withBytes(MemoryLayout<T>.size) { T(littleEndian: $0.loadUnaligned(as: type)) }
    }

    /// Reads a little-endian `UInt32`.
    mutating func readUInt32() throws -> UInt32 {
        try readInteger(UInt32.self)
    }

    /// Reads a little-endian `Float`.
    mutating func readFloat32() throws -> Float {
        Float(bitPattern: try readUInt32())
    }

    /// Reads a little-endian `Double`.
    mutating func readFloat64() throws -> Double {
        Double(bitPattern: try readInteger(UInt64.self))
    }

    /// A variable-length integer: 7 bits per byte, the top bit meaning "more
    /// to come".
    mutating func readVarUInt() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0

        while true {
            let byte = try readUInt8()

            // The tenth byte has one bit's worth of room left. Swift's shift
            // drops whatever does not fit without a word, so a number too wide
            // for the type would arrive as a different number — refused
            // instead of quietly rewritten.
            if shift == 63, byte & 0x7E != 0 {
                throw ParseError.malformedPage("varuint wider than 64 bits")
            }

            result |= UInt64(byte & 0x7F) << shift
            shift += 7

            if byte & 0x80 == 0 { break }

            guard shift < 64 else { throw ParseError.malformedPage("varuint too long") }
        }

        return result
    }

    /// A count the file declares, as an `Int`.
    ///
    /// A varuint is 64 bits wide and a count is an index into memory. Written
    /// `Int(...)`, a value above `Int.max` is a trap rather than an error —
    /// and a trap on a corrupted blob takes the process down past every
    /// per-block recovery the parser has.
    mutating func readCount() throws -> Int {
        let value = try readVarUInt()

        guard let count = Int(exactly: value) else {
            throw ParseError.malformedPage("count \(value) is out of range")
        }

        return count
    }

    /// A string as the format spells one: a length in **bytes**, a one-byte
    /// encoding marker, then the bytes themselves.
    ///
    /// The length is a byte count and not a count of characters, whatever the
    /// field is called elsewhere: outside ASCII the two are different numbers,
    /// and the writer spells it `utf8.count` for the same reason. In one place
    /// because it is read in three — the typed text, a highlight's words, an
    /// attachment's file name — and three copies of this are three chances to
    /// get that wrong in one of them.
    ///
    /// The reader covers the string's field. A short field supplies as many
    /// bytes as it holds, and an empty record can still carry a formatting mark.
    mutating func readString() throws -> String {
        guard remaining > 0 else { return "" }

        let byteCount = try readCount()

        guard remaining > 0 else { return "" }

        _ = try readUInt8()  // encoding marker
        let available = min(byteCount, remaining)
        let start = try advance(by: available)
        return String(decoding: data[start..<(start + available)], as: UTF8.self)
    }

    /// A tag: a varuint whose upper bits are the field index and lower bits
    /// the value type.
    mutating func readTag() throws -> (index: Int, type: UInt8) {
        let raw = try readVarUInt()
        return (index: Int(raw >> 4), type: UInt8(raw & 0xF))
    }

    /// Check that the expected tag comes next without moving the position on
    /// a mismatch: the format has optional fields.
    ///
    /// A question, not a read: a tag that is not there, or bytes that are not
    /// a tag at all, are both answered `false` with the position restored.
    /// Nothing about that is an error, so this does not throw.
    mutating func matchTag(index: Int, type: TagType) -> Bool {
        let saved = offset

        guard remaining > 0 else { return false }

        if let tag = try? readTag(), tag.index == index, tag.type == type.rawValue {
            return true
        }

        offset = saved
        return false
    }

    /// Whether a scene item's value follows its preamble inside the block
    /// that ends at `end`.
    ///
    /// Asked with the block's end, not of the stream: a tombstone's block
    /// ends right behind its preamble, and the byte after that is the next
    /// block's length. A length of 108 spells `0x6C` — the very tag of a
    /// value — and a tombstone would be read as a living item with
    /// the next block's header for its value.
    ///
    /// The whole tag has to lie inside the block, not only its first byte:
    /// a tag is a varuint, and `0xEC` closing a block with the next one's
    /// `0x00` behind it reads as the same `0x6C`.
    mutating func matchValue(before end: Int) -> Bool {
        let saved = offset

        guard offset < end, matchTag(index: 6, type: .length4) else { return false }

        guard offset <= end else {
            offset = saved
            return false
        }

        return true
    }

    /// Reads a tag and throws unless it carries the given index and type.
    mutating func expectTag(index: Int, type: TagType) throws {
        guard matchTag(index: index, type: type) else {
            throw ParseError.malformedPage("expected tag \(index)/\(type)")
        }
    }

    /// A CRDT identifier: a byte plus a varuint. We have no use for the
    /// value, but skipping it correctly is essential — otherwise the whole
    /// parse slides out of place.
    mutating func skipCrdtID(index: Int) throws {
        _ = try readCrdtID(index: index)
    }

    /// The same identifier, but with its value: it is what ties a stroke to a
    /// node of the tree, and a node to an anchor in the text.
    mutating func readCrdtID(index: Int) throws -> CrdtID {
        try expectTag(index: index, type: .id)
        return try readBareCrdtID()
    }

    /// An identifier written with no tag in front of it. The list of
    /// paragraph styles is keyed that way: the key stands bare, and only the
    /// fields after it carry tags.
    mutating func readBareCrdtID() throws -> CrdtID {
        let author = try readUInt8()
        let counter = try readVarUInt()
        return CrdtID(author: author, counter: counter)
    }
}

/// The identifier of a scene element: the author of the edit and its counter.
struct CrdtID: Hashable, Sendable {
    /// The author half of an identifier.
    let author: UInt8
    /// The counter half of an identifier.
    let counter: UInt64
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
