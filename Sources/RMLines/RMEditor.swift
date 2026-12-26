// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

internal import CRMLines
import Foundation

/// Edits made to a page the tablet wrote, in place.
///
/// Not the writer. `RMWriter` composes a new page from a draft, and a page
/// composed anew has lost what makes it the tablet's: the identifiers every
/// item is known by, the chain the items hang in, the counters the tablet
/// merges by. An edit here leaves all of that as it was and rewrites only
/// the blocks it was asked about; every other byte of the page goes out as
/// it came in.
public enum RMEditor {
    /// Why an edit was refused. Nothing is written when it is.
    @frozen
    public enum EditError: Error, Sendable, Equatable {
        /// These items are not on the page as living strokes or highlights:
        /// the page is not the one they were read from, or they are gone
        /// already. The edit does not guess which.
        case itemsNotFound(Set<SceneItemID>)
        /// The edited page did not read back as the edit meant it to — the
        /// last check before the bytes leave, and a refusal rather than a
        /// page that might be damaged.
        case unverified(String)
        /// This many blocks of the page would not read, so what the page
        /// holds cannot be told in full.
        case incompletePage(Int)
    }

    /// The page with these strokes and highlights erased, the way the
    /// tablet's own eraser does it.
    ///
    /// An erased item stays in the page as a tombstone: the same block, the
    /// same identifier, parent and neighbours, a deleted length of one, and
    /// no value. That is the shape the tablet writes for every erased
    /// stroke, and it has to be
    /// kept rather than the block dropped: a later item may hang its `left`
    /// on this one, and the tablet merges pages by these identifiers.
    ///
    /// The block's header keeps its versions and its unknown byte; only the
    /// length changes. Every other block, and whatever trails the last one,
    /// is copied byte for byte.
    ///
    /// Every identifier asked for must name a living stroke (`0x05`) or
    /// highlight (`0x03`) of this page, or nothing is erased
    /// (`EditError.itemsNotFound`). The result is read back before it is
    /// handed over: it must parse, lose nothing it did not lose before, and
    /// hold every item it held except the erased ones.
    public static func erasing(_ ids: Set<SceneItemID>, in page: Data) throws -> Data {
        guard !ids.isEmpty else { return page }

        guard !page.isEmpty else { throw ParseError.unexpectedEndOfData }

        let wanted = Array(ids)

        switch erase(wanted, in: page) {
        case .success(let edited):
            return edited
        case .failure(let failure):
            throw failure.editError { missing(of: wanted, in: page, count: failure.error.value) }
        }
    }

    /// What an erase of "everything the marker did" takes. `RMPage` cannot
    /// answer it: the page is what is drawn, and a hidden layer's strokes
    /// are left out of it. Strokes on a layer taken out of the tree are
    /// left out here too — no switch brings them back.
    ///
    /// A page with a block that would not read is refused rather than
    /// answered in part (`EditError.incompletePage`): the block lost may be
    /// a mark, and "every mark" less one is not every mark.
    public static func highlighterItems(in page: Data) throws -> Set<SceneItemID> {
        guard !page.isEmpty else { throw ParseError.unexpectedEndOfData }

        var error = rm_error()
        var ids: UnsafeMutablePointer<rm_item_id>?
        var count = 0
        let status = page.withUnsafeBytes { raw in
            rm_highlighter_items(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &ids, &count, &error)
        }

        guard status == RM_OK else { throw CFailure(error: error).editError { [] } }

        defer { rm_item_ids_free(ids) }

        return Set(RMPage.buffer(ids, count).map(SceneItemID.init))
    }

    /// Which of `ids` the page does not hold, found by halves: an erase of a
    /// part is refused as not found exactly when the part holds a missing
    /// one. rmlines-lib counts the missing (`count`) but names only as many
    /// as its message holds, and the search stops once that many are found.
    private static func missing(of ids: [SceneItemID], in page: Data, count: Int) -> Set<SceneItemID> {
        var found: Set<SceneItemID> = []
        var parts = [ids[...]]

        while found.count < count, let part = parts.popLast() {
            guard case .failure(let refused) = erase(Array(part), in: page),
                refused.error.status == RM_ERR_ITEMS_NOT_FOUND
            else { continue }

            if part.count == 1 {
                found.formUnion(part)
            } else {
                let middle = part.startIndex + part.count / 2
                parts += [part[middle...], part[..<middle]]
            }
        }

        return found
    }

    /// The page with `ids` erased by rmlines-lib, or what it refused.
    private static func erase(_ ids: [SceneItemID], in page: Data) -> Result<Data, CFailure> {
        let cIDs = ids.map(\.rmID)
        var error = rm_error()
        var bytes: UnsafeMutablePointer<UInt8>?
        var size = 0
        let status = page.withUnsafeBytes { raw in
            cIDs.withUnsafeBufferPointer { list in
                rm_erase_items(
                    raw.bindMemory(to: UInt8.self).baseAddress, raw.count, list.baseAddress, list.count,
                    &bytes, &size, &error
                )
            }
        }

        guard status == RM_OK, let bytes else { return .failure(CFailure(error: error)) }

        defer { rm_bytes_free(bytes) }

        return .success(Data(bytes: bytes, count: size))
    }
}

/// Equality spelled out rather than synthesised, for the reason
/// `ParseError`'s is: a `@frozen` enum compared through the derived witness
/// fails to link against the binary framework in a debug build.
extension RMEditor.EditError {
    /// Whether both errors are the same case with the same payload.
    public static func == (a: RMEditor.EditError, b: RMEditor.EditError) -> Bool {
        switch (a, b) {
        case (.itemsNotFound(let x), .itemsNotFound(let y)): x == y
        case (.unverified(let x), .unverified(let y)): x == y
        case (.incompletePage(let x), .incompletePage(let y)): x == y
        default: false
        }
    }
}
