// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

internal import CRMLines
import Foundation

// Writing what the tablet accepts — the other half of this package's
// charter, and the narrower one. The writer builds **fresh pages only**: it
// never edits an existing file, because inserting into somebody else's CRDT
// chains is a different contract with a user's notebook at stake.
//
// The subset here is exactly what the tablet accepts: a typed-text page with
// anchored and loose strokes, one layer, one author (two with bold or
// italic). A new block type is added only once its bytes are known and the
// tablet accepts ours back — the parser's tolerance is no licence for the
// writer, which must produce what the tablet takes, not what we can read.
//
// The per-block header versions are written down nowhere; the ones
// rmlines-lib writes are the ones a page typed on the tablet carries. The
// tablet opens pages with other versions too, so they are not a gate — but a
// generated page is worth what it has in common with the tablet's own file,
// and the sheet it declares is not cosmetic at all (`RMPageDraft.Sheet`).

/// What a draft can be refused for.
///
/// Thrown rather than trapped. The draft is built by code and a bad one is
/// the caller's bug, but this package ships as a framework inside somebody
/// else's application: a `preconditionFailure` there takes the host process
/// down, and a host cannot catch it, log it or fall back to anything. An
/// error it can.
///
/// Frozen: this framework ships in lockstep with what links it, so there is
/// no ABI to protect — and an exhaustive `switch` over these cases in a
/// consumer is the point. A new case must break its build, not fall into an
/// `@unknown default`.
@frozen
public enum WriteError: Error, Sendable, Equatable {
    /// A mark or a placed image is fastened to a paragraph the draft does not
    /// have. Written anyway, the ink would hang on nothing and vanish without
    /// a trace — silently losing ink is the one thing a writer must never do.
    case anchorOutOfRange(paragraph: Int)
    /// More items of one kind than a page's identifier ranges can name.
    ///
    /// The ranges are laid out one after another, each starting where the
    /// one before it has room to end. Past the limit the two would overlap and
    /// two different items would be handed one counter — and the file cannot
    /// tell two meanings of one counter apart, so the page would claim two
    /// edits are the same edit.
    case tooManyToNumber(what: String, limit: Int)
    /// A placed image whose key is not the sixteen bytes an attachment key
    /// is. The item and the attachment map name the picture by those bytes
    /// and nothing else; written with a key of another length, the page
    /// would read back with no image at all and count the loss nowhere. The
    /// draft's own length travels along, because it is the one number worth
    /// looking at.
    case imageKeyNotSixteenBytes(count: Int)
    /// A draft too large for the format: a block of the page would run past
    /// the 4 GiB its 32-bit length field can state. `limit` is that bound in
    /// bytes.
    case pageTooLarge(limit: Int)
    /// A draft rmlines-lib refuses as it stands: a nil author, a sheet or a
    /// column that is not a size, a paragraph with a line break or a NUL in
    /// it, a tool, colour or thickness the tablet does not pair, a point
    /// that is not finite. `field` names what was refused, as rmlines-lib
    /// spells it (`stroke.color`, `author`, `paragraphs`), and `index` is
    /// the position of the item in its list, or zero for the page itself.
    case invalidDraft(field: String, index: Int)
}

/// Writes a page draft as the bytes of a `.rm` v6 file.
public enum RMWriter {
    /// The whole `.rm` file of one typed-text page: the service four, the
    /// text, and a one-layer scene tree — the inventory of a page the tablet
    /// itself writes for a typed-only notebook.
    ///
    /// rmlines-lib writes the page; this function hands it the draft.
    ///
    /// - Throws: `WriteError` when the draft cannot be written as it stands —
    ///   ink fastened to a paragraph that is not there, more items of one
    ///   kind than a page's identifier ranges can name, an image keyed by
    ///   anything but sixteen bytes, a page too large for the format, or a
    ///   draft the tablet would not take (`WriteError.invalidDraft`). A
    ///   failed allocation throws `POSIXError(.ENOMEM)`.
    ///   Nothing is written in any case: a half-page is worse than none.
    public static func page(_ draft: RMPageDraft) throws -> Data {
        for image in draft.images where image.key.count != 16 {
            throw WriteError.imageKeyNotSixteenBytes(count: image.key.count)
        }

        for (index, paragraph) in draft.paragraphs.enumerated() where paragraph.text.utf8.contains(0) {
            throw WriteError.invalidDraft(field: "paragraphs", index: index)
        }

        for (index, image) in draft.images.enumerated() where image.file.utf8.contains(0) {
            throw WriteError.invalidDraft(field: "images.file", index: index)
        }

        let arena = CArena()

        defer { arena.release() }

        var cDraft = arena.draft(draft)
        var error = rm_error()
        var bytes: UnsafeMutablePointer<UInt8>?
        var size = 0

        guard rm_write_page(&cDraft, &bytes, &size, &error) == RM_OK, let bytes else {
            if error.status == RM_ERR_ANCHOR_OUT_OF_RANGE, let paragraph = unanchored(draft) {
                // The caller's own number, which rmlines-lib's 32-bit index
                // may have had to clamp.
                throw WriteError.anchorOutOfRange(paragraph: paragraph)
            }

            throw CFailure(error: error).writeError
        }

        defer { rm_bytes_free(bytes) }

        return Data(bytes: bytes, count: size)
    }
}

/// The first paragraph a mark or an image of `draft` is fastened to that
/// the draft does not have, in the order rmlines-lib checks them.
private func unanchored(_ draft: RMPageDraft) -> Int? {
    for anchor in draft.marks.map(\.anchor) + draft.images.compactMap(\.anchor) {
        if case .firstCharacter(let paragraph) = anchor, !draft.paragraphs.indices.contains(paragraph) {
            return paragraph
        }
    }

    return nil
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
extension WriteError {
    /// Whether both errors are the same case with the same payload.
    public static func == (a: WriteError, b: WriteError) -> Bool {
        switch (a, b) {
        case (.anchorOutOfRange(let x), .anchorOutOfRange(let y)): x == y
        case (.tooManyToNumber(let whatA, let limitA), .tooManyToNumber(let whatB, let limitB)):
            whatA == whatB && limitA == limitB
        case (.imageKeyNotSixteenBytes(let x), .imageKeyNotSixteenBytes(let y)): x == y
        case (.pageTooLarge(let x), .pageTooLarge(let y)): x == y
        case (.invalidDraft(let fieldA, let indexA), .invalidDraft(let fieldB, let indexB)):
            fieldA == fieldB && indexA == indexB
        default: false
        }
    }
}
