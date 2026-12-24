// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

import Foundation
import Testing

@testable import RMLines

// What a page that will not wholly parse does. The rule the package is built
// on is that an unreadable piece is a piece and not a page: the rest is kept,
// the loss is counted, and the count is said out loud. Tested here because it
// is the difference between a notebook that opens short and a notebook that
// does not open — and because a loss that is not counted is the failure that
// is found months later in somebody's page.

/// A block envelope as the format writes one: the payload's length, three
/// version bytes, the type, then the payload.
private func block(type: UInt8, _ payload: [UInt8]) -> [UInt8] {
    var out = withUnsafeBytes(of: UInt32(payload.count).littleEndian) { Array($0) }
    out += [0, 1, 1, type]
    return out + payload
}

/// Writes a draft with one paragraph and one two-point stroke and returns the page bytes.
private func pageWithOneStroke() throws -> Data {
    try RMWriter.page(
        RMPageDraft(
            author: UUID(),
            sheet: .init(screenWidth: 1404, screenHeight: 1872, canvasWidth: 1404, canvasHeight: 1872),
            column: .init(.medium),
            paragraphs: [RMPageDraft.Paragraph("Body")],
            strokes: [
                RMPageDraft.Stroke(
                    tool: .fineliner2, color: .black,
                    points: [
                        RMPageDraft.Point(x: 0, y: 0),
                        RMPageDraft.Point(x: 10, y: 0),
                    ])
            ]
        )
    )
}

/// Cuts a written page at 60 bytes, half its length and one byte short, and expects `unexpectedEndOfData` for each.
@Test("A stream that ends inside a field is refused, not half-read")
func truncationIsAnError() throws {
    let whole = try pageWithOneStroke()

    // Past the 43-byte header, every cut lands inside a block: the length a
    // block declares does not fit what is left, and believing it would be
    // reading somebody else's bytes as this page's.
    for cut in [60, whole.count / 2, whole.count - 1] {
        #expect(throws: ParseError.unexpectedEndOfData) {
            try RMParser.parsePage(whole.prefix(cut))
        }
    }
}

/// Parses a header followed by a block that declares a length of about 2 GiB and expects `unexpectedEndOfData`.
@Test("A block whose declared length runs past the file is refused")
func blockLengthPastTheEndIsAnError() {
    var bytes = [UInt8](RMParser.header.utf8)
    bytes += [0xFF, 0xFF, 0xFF, 0x7F, 0x00, 0x01, 0x01, 0x05]
    #expect(throws: ParseError.unexpectedEndOfData) { try RMParser.parsePage(Data(bytes)) }
}

/// Parses only the header and expects an empty page with no skipped blocks.
@Test("A header and nothing else is an empty page, not a failure")
func aBareHeaderParses() throws {
    let page = try RMParser.parsePage(Data(RMParser.header.utf8))
    #expect(page.strokes.isEmpty)
    #expect(page.skippedBlocks == 0)
}

/// Appends a block of unknown type 0x7F to a written page and expects the stroke kept and one skipped block.
@Test("A block of an unknown type is stepped over and counted")
func anUnknownBlockIsCounted() throws {
    let whole = try pageWithOneStroke()
    let intact = try RMParser.parsePage(whole)
    #expect(intact.skippedBlocks == 0, "the writer's own page holds nothing we cannot read")

    // A type the format does not define. Counted, because the day one
    // appears is the day this package is behind and has to say so.
    let page = try RMParser.parsePage(whole + Data(block(type: 0x7F, [1, 2, 3, 4])))
    #expect(page.strokes.count == intact.strokes.count, "the rest of the page is kept")
    #expect(page.skippedBlocks == 1)
}

/// Appends a stroke block with 24 zero bytes to a written page and expects the real stroke kept and the bad one counted as skipped.
@Test("A stroke that will not parse costs the stroke and not the page")
func anUnreadableStrokeIsCounted() throws {
    // A stroke block whose payload is not a stroke: the preamble's first tag
    // is wrong, so `parseLineItem` throws before it has a point. That it is
    // also said out loud is checked in `RMLinesLogTests`, where the sink is
    // installed under the serialisation that a process-wide sink needs.
    let page = try RMParser.parsePage(
        try pageWithOneStroke() + Data(block(type: 0x05, [UInt8](repeating: 0, count: 24)))
    )
    #expect(page.strokes.count == 1, "the stroke that did parse is still on the page")
    #expect(page.skippedBlocks == 1, "and the one that did not is counted")
}

/// A payload that will not read as a block of `type`. Zeros everywhere but
/// the attachment map, which answers an empty map for a payload without its
/// list tag: that one gets the tag and a length no block of this size holds.
private func brokenPayload(for type: UInt8) -> [UInt8] {
    type == 0x0E ? [0x1C, 0xFF, 0xFF, 0xFF, 0x7F] : [UInt8](repeating: 0, count: 24)
}

/// Appends one broken block of each type whose parse used to be swallowed
/// whole — scene tree, tombstone, attachment map, tree node, root text — and
/// expects it counted with its reason kept for the log line.
@Test(
    "A broken tree, tombstone, attachment map, tree node or text block names its failure",
    arguments: [UInt8(0x01), 0x08, 0x0E, 0x02, 0x07]
)
func aBrokenBlockNamesItsFailure(type: UInt8) throws {
    let bytes = try pageWithOneStroke() + Data(block(type: type, brokenPayload(for: type)))
    let blocks = try RMParser.readBlocks(bytes)
    #expect(blocks.otherBlocks == 1, "the broken block is counted")
    #expect(blocks.firstFailure != nil, "and the log line says why")
}

/// Writes a page with one image under the given 16-byte key and nothing else, as the writer spells it.
///
/// Not `private`, like the two corruptions below. `RMLinesLogTests` parses the same bytes to check that the loss reaches the process-wide sink, which has to happen in its serialized suite.
func pageWithOneImage(key: [UInt8] = Array(0..<16)) throws -> Data {
    try RMWriter.page(
        RMPageDraft(
            author: UUID(),
            sheet: .init(screenWidth: 1404, screenHeight: 1872, canvasWidth: 1404, canvasHeight: 1872),
            column: .init(.medium),
            paragraphs: [],
            images: [
                RMPageDraft.Image(
                    file: "0a418e1a-1111-4222-8333-444455556666.png",
                    key: key,
                    x: -60,
                    y: 200,
                    width: 120,
                    height: 160
                )
            ]
        )
    )
}

/// The payload of the first block of `type` in a written page, found the
/// way the parser finds it: past the header, envelope by envelope.
private func payloadRange(ofBlockType type: UInt8, in bytes: [UInt8]) -> Range<Int>? {
    var offset = RMParser.header.utf8.count

    while offset + 8 <= bytes.count {
        let length = bytes[offset..<offset + 4].enumerated().reduce(0) { total, pair in
            total | Int(pair.element) << (8 * pair.offset)
        }
        let start = offset + 8

        guard start + length <= bytes.count else { return nil }

        if bytes[offset + 7] == type { return start..<start + length }

        offset = start + length
    }

    return nil
}

/// The first place `pattern` stands inside `range`, if it stands anywhere.
private func find(_ pattern: [UInt8], in bytes: [UInt8], within range: Range<Int>) -> Int? {
    guard pattern.count <= range.count else { return nil }

    return (range.lowerBound...range.upperBound - pattern.count).first { start in
        bytes[start..<start + pattern.count].elementsEqual(pattern)
    }
}

/// The written page with the vertex count of its image item damaged. The
/// count is the varuint that opens the `tag 3` sub-block of the value: the
/// writer puts sixteen floats there — four corners of `(x, y, u, v)` — and
/// this turns it into twelve, three corners, a placement nothing can be
/// drawn on.
func imagePageWithThreeCorners() throws -> Data {
    var bytes = [UInt8](try pageWithOneImage())
    let item = try #require(payloadRange(ofBlockType: 0x0F, in: bytes), "the page has an image item")
    // `3C`: tag 3, length-prefixed; `41 00 00 00`: one count byte and sixty-four
    // of floats; `10`: sixteen floats.
    let count = try #require(
        find([0x3C, 0x41, 0x00, 0x00, 0x00, 0x10], in: bytes, within: item),
        "and the vertices are where the writer put them"
    )
    bytes[count + 5] = 0x0C
    return Data(bytes)
}

/// The written page with the value type of its one group item damaged. The
/// group item links the layer into the root; its value is type `02` followed
/// by the node's identifier under `tag 2`, and this makes it a type no scene
/// item has.
func strokePageWithAMistypedGroupItem() throws -> Data {
    var bytes = [UInt8](try pageWithOneStroke())
    let item = try #require(payloadRange(ofBlockType: 0x04, in: bytes), "the page has a group item")
    // `6C`: tag 6, length-prefixed; the four bytes of length are whatever the
    // identifier takes; `02 2F`: a group's type, then tag 2 as an identifier.
    let value = try #require(
        (item.lowerBound..<item.upperBound - 6).first { start in
            bytes[start] == 0x6C && bytes[start + 5] == 0x02 && bytes[start + 6] == 0x2F
        },
        "and the value is where the writer put it"
    )
    bytes[value + 5] = 0x09
    return Data(bytes)
}

/// Parses an intact image page, then one whose image has three corners instead of four, and expects the second to lose the image and count one skipped block.
///
/// An item whose value is present but malformed is not a tombstone. A tombstone means the user erased it and leaves the count untouched, but a malformed item is a loss and is counted.
@Test("An image item with the wrong number of corners is a counted loss, not an erasure")
func aMalformedImageItemIsCounted() throws {
    let intact = try RMParser.parsePage(try pageWithOneImage())
    #expect(intact.images.count == 1)
    #expect(intact.skippedBlocks == 0)

    let page = try RMParser.parsePage(try imagePageWithThreeCorners())
    #expect(page.images.isEmpty, "there is no placing a picture on three corners")
    #expect(page.skippedBlocks == 1, "and the picture that is not there is counted")
}

/// Raises the vertex count of a written image by one float past its list and expects the image dropped and one skipped block.
///
/// The count is refused before a float is read. Believed, the list would run into the next blocks and take their bytes for corners.
@Test("An image whose vertex count overruns its list is a counted loss")
func anImageVertexCountPastItsListIsCounted() throws {
    var bytes = [UInt8](try pageWithOneImage())
    let item = try #require(payloadRange(ofBlockType: 0x0F, in: bytes), "the page has an image item")
    let count = try #require(
        find([0x3C, 0x41, 0x00, 0x00, 0x00, 0x10], in: bytes, within: item),
        "and the vertices are where the writer put them"
    )
    bytes[count + 5] = 0x11  // seventeen: one float past the list
    let page = try RMParser.parsePage(Data(bytes))
    #expect(page.images.isEmpty)
    #expect(page.skippedBlocks == 1)
}

/// Parses a page whose group item has a value of the wrong type and expects the stroke kept and one skipped block.
@Test("A group item whose value is not a group is a counted loss, and the ink is kept")
func aMistypedGroupItemIsCounted() throws {
    let page = try RMParser.parsePage(try strokePageWithAMistypedGroupItem())
    // The layer comes unhooked from the tree and its stroke falls back to
    // file order: kept, because order is worth less than the ink.
    #expect(page.strokes.count == 1)
    #expect(page.skippedBlocks == 1)
}

/// Builds a text page in which every record names the same `left` and the same `id` and has no characters, so the ordering walk meets one tie on every record.
///
/// The page parses, and the question is what it costs. A walk that rescans the tie is quadratic in the record count, which the file chooses, and a `.rm` from a device or sync service is parsed in a task nothing interrupts.
private func tiedTextPage(records: Int) -> Data {
    var rows = RMBinaryWriter()
    rows.append(varuint: UInt64(records))

    for _ in 0..<records {
        var body = RMBinaryWriter()
        body.appendID(index: 2, (0, 0))  // id
        body.appendID(index: 3, (0, 0))  // left — the walk's own start
        body.appendID(index: 4, (0, 0))  // right
        body.appendTag(index: 5, type: .byte4)
        body.append(uint32: 0)  // nothing deleted: span 0
        var value = RMBinaryWriter()
        value.append(string: "")
        body.appendBlock(index: 6, value.bytes)
        rows.appendBlock(index: 0, body.bytes)
    }

    var list = RMBinaryWriter()
    list.appendBlock(index: 1, rows.bytes)
    var container = RMBinaryWriter()
    container.appendBlock(index: 1, list.bytes)

    var text = RMBinaryWriter()
    text.appendID(index: 1, (1, 1))
    text.appendBlock(index: 2, container.bytes)
    var position = RMBinaryWriter()
    position.append(double: -468)
    position.append(double: 234)
    text.appendBlock(index: 3, position.bytes)

    var file = RMBinaryWriter()
    file.append(contentsOf: Array(RMParser.header.utf8))
    file.append(contentsOf: writerBlock(0x07, text.bytes))
    return Data(file.bytes)
}

/// Parses a text page of 20,000 tied records and expects it to finish within five seconds.
@Test("A page of one enormous tie is read in time proportional to its size")
func aTiedPageDoesNotHang() throws {
    let records = 20_000
    let page = tiedTextPage(records: records)

    let started = Date()
    _ = try RMParser.parsePage(page)
    let elapsed = Date().timeIntervalSince(started)

    // Generous on purpose: the deadline catches a quadratic walk, not a slow
    // machine.
    #expect(
        elapsed < 5,
        "\(records) tied records took \(elapsed)s — the ordering walk has gone quadratic"
    )
}

// A page hostile through a different door: a chain of layers thousands deep,
// with many strokes hanging unplaced under the deepest one — a group item
// links the layer in, but with a parent that disagrees with the tree
// record, so the walk leaves the whole of it for the fallback that asks
// "is this under a removed or hidden node" to find. Climbing the chain anew
// for every one of those strokes is quadratic in the chain's depth times
// their count, and the file chooses both.

/// A `0x01` record: `node` entering the tree under `parent` — `nil` names
/// none, so a climb that reaches it finds nothing further up — or, `inTree`
/// false, `node` taken out. The record names no target of its own (tag 2 at
/// nought), so the node it is about is the one in tag 1.
private func treeRecord(_ node: WriterID, inTree: Bool, under parent: WriterID? = nil) -> [UInt8] {
    var body = RMBinaryWriter()
    body.appendID(index: 1, node)
    body.appendID(index: 2, (0, 0))
    body.appendTag(index: 3, type: .byte1)
    body.append(inTree ? 1 : 0)

    if inTree, let parent {
        var sub = RMBinaryWriter()
        sub.appendID(index: 1, parent)
        body.appendBlock(index: 4, sub.bytes)
    }

    return writerBlock(1, body.bytes)
}

/// `depth` tree records, each placing node `k` under node `k - 1`; the
/// first names no parent. The records, the top node and the deepest one.
private func treeChain(depth: Int) -> (records: [UInt8], top: WriterID, deepest: WriterID) {
    var bytes: [UInt8] = []
    var parent: WriterID?
    var node: WriterID = (2, 0)

    for k in 0..<depth {
        node = (2, UInt64(k))
        bytes += treeRecord(node, inTree: true, under: parent)
        parent = node
    }

    return (bytes, (2, 0), node)
}

/// A group item linking `child` under the page root — but the tree record
/// already said `child`'s parent is something else, so `tree.links` finds
/// the two addresses disagree. The walk takes that for a stale link and
/// leaves `child`'s subtree alone rather than claiming it, so its items
/// reach the fallback below unplaced — which is the door this file means to
/// test, not the ordinary one a sound group item opens.
private func staleLink(child: WriterID, id: WriterID) -> [UInt8] {
    var body = RMBinaryWriter()
    body.appendID(index: 1, (0, 1))
    body.appendID(index: 2, id)
    body.appendID(index: 3, (0, 0))
    body.appendID(index: 4, (0, 0))
    body.appendTag(index: 5, type: .byte4)
    body.append(uint32: 0)
    var value = RMBinaryWriter()
    value.append(2)
    value.appendID(index: 2, child)
    body.appendBlock(index: 6, value.bytes)
    return writerBlock(4, body.bytes)
}

/// A minimal `0x05` stroke under `parent`, with no points — a valid stroke
/// of nothing, all a test about where an item ends up rather than what it
/// is drawn with needs.
private func minimalStroke(_ id: WriterID, parent: WriterID) -> [UInt8] {
    var value = RMBinaryWriter()
    value.append(0x03)
    value.appendTag(index: 1, type: .byte4)
    value.append(uint32: UInt32(PenTool.fineliner2.rawValue))
    value.appendTag(index: 2, type: .byte4)
    value.append(uint32: 0)
    value.appendTag(index: 3, type: .byte8)
    value.append(double: 1)
    value.appendTag(index: 4, type: .byte4)
    value.append(float: 0)
    value.appendBlock(index: 5, [])
    var line = RMBinaryWriter()
    line.appendID(index: 1, parent)
    line.appendID(index: 2, id)
    line.appendID(index: 3, (0, 0))
    line.appendID(index: 4, (0, 0))
    line.appendTag(index: 5, type: .byte4)
    line.append(uint32: 0)
    line.appendBlock(index: 6, value.bytes)
    return writerBlock(5, minVersion: 2, currentVersion: 2, line.bytes)
}

/// Parses 8,000 strokes under a tree chain 8,000 deep, reached through a stale link, and expects all strokes kept within five seconds.
@Test("Many strokes under one deep chain of layers are read in time proportional to their count")
func deepChainWithManyUnplacedStrokesDoesNotHang() throws {
    let depth = 8_000
    let strokeCount = 8_000
    let chain = treeChain(depth: depth)
    var bytes = Array(RMParser.header.utf8)
    bytes += chain.records
    bytes += staleLink(child: chain.deepest, id: (8, 1))

    for k in 0..<strokeCount {
        bytes += minimalStroke((3, UInt64(k)), parent: chain.deepest)
    }

    let started = Date()
    let page = try RMParser.parsePage(Data(bytes))
    let elapsed = Date().timeIntervalSince(started)

    #expect(page.strokes.count == strokeCount)
    // Generous on purpose, as above: the deadline catches a fallback that
    // climbs the chain anew for every stroke, not a slow machine.
    #expect(
        elapsed < 5,
        "\(strokeCount) strokes under a chain \(depth) deep took \(elapsed)s — the ancestor walk has gone quadratic"
    )
}

/// Removes the top of a five-deep chain and expects the stroke under its deepest node not to be drawn.
@Test("Items under a chain whose top is removed are not drawn")
func itemsUnderARemovedChainTopAreNotDrawn() throws {
    let chain = treeChain(depth: 5)
    var bytes = Array(RMParser.header.utf8)
    bytes += chain.records
    bytes += treeRecord(chain.top, inTree: false)
    bytes += staleLink(child: chain.deepest, id: (8, 1))
    bytes += minimalStroke((3, 0), parent: chain.deepest)

    let page = try RMParser.parsePage(Data(bytes))
    #expect(page.strokes.isEmpty, "the chain's top is gone, and everything under it goes with it")
}

/// Puts two nodes under each other with no removed node and expects the stroke under one of them to be drawn.
@Test("Items under a chain with a cycle and no removed node are drawn")
func itemsUnderACyclicChainAreDrawn() throws {
    let a: WriterID = (2, 0)
    let b: WriterID = (2, 1)
    var bytes = Array(RMParser.header.utf8)
    bytes += treeRecord(a, inTree: true, under: b)
    bytes += treeRecord(b, inTree: true, under: a)
    bytes += staleLink(child: a, id: (8, 1))
    bytes += minimalStroke((3, 0), parent: a)

    let page = try RMParser.parsePage(Data(bytes))
    #expect(page.strokes.count == 1, "the cycle reaches no removed or hidden node, so the stroke stands")
}

/// Parses a scene info block whose size field declares eight bytes but only four follow, and expects no paper size.
@Test func sceneInfoSizeMustFitInsideTheBlock() throws {
    var info = RMBinaryWriter()
    info.appendTag(index: 5, type: .length4)
    info.append(uint32: 8)
    info.append(uint32: 800)
    let bytes = Array(RMParser.header.utf8) + writerBlock(13, info.bytes) + writerBlock(10, [0])
    #expect(try RMParser.parsePage(Data(bytes)).paperSize == nil)
}

/// Corrupts the value, the key length and the vertex list of a written image one at a time and expects the image dropped and one skipped block each time.
@Test func imageKeyAndVerticesMustFitTheirFields() throws {
    let original = [UInt8](try pageWithOneImage())
    let item = try #require(payloadRange(ofBlockType: 15, in: original))
    let key = try #require(find([0x2C, 16, 0, 0, 0] + Array(0..<16), in: original, within: item))
    let value = try #require(find([0x07, 0x1C], in: original, within: item))
    let list = try #require(find([0x3C, 65, 0, 0, 0, 16], in: original, within: item))

    for field in ["value", "key", "vertices"] {
        var bytes = original

        switch field {
        case "value": bytes[value - 4] = 1
        case "key": bytes[key + 1] = 17
        default:
            // Room for a seventeenth float, but no complete fifth vertex.
            bytes[list + 1] += 4
            bytes[list + 5] += 1
        }

        let parsed = try RMParser.parsePage(Data(bytes))
        #expect(parsed.images.isEmpty, "\(field)")
        #expect(parsed.skippedBlocks == 1, "\(field)")
    }
}

/// Overwrites the tag that follows the image key in the attachment map, so the file name is unreadable, and expects the image dropped.
@Test func attachmentNameStaysInsideItsMapField() throws {
    var bytes = [UInt8](try pageWithOneImage())
    let map = try #require(payloadRange(ofBlockType: 14, in: bytes))
    let key = try #require(find(Array(0..<16) + [0x1C], in: bytes, within: map))
    bytes[key + 17] = 0
    #expect(try RMParser.parsePage(Data(bytes)).images.isEmpty)
}

/// Writes an image whose bare 16-byte key starts with the tag byte 0x1F or 0x2C and expects the image parsed with no skipped block.
@Test(arguments: [UInt8(0x1F), 0x2C])
func bareImageKeyMayBeginWithATag(firstByte: UInt8) throws {
    var key = Array(UInt8(0)..<16)
    key[0] = firstByte
    let original = [UInt8](try pageWithOneImage(key: key))
    let item = try #require(payloadRange(ofBlockType: 15, in: original))
    var reader = RMBinaryReader(Data(original[item]))
    _ = try RMParser.parsePreamble(&reader)
    let preambleLength = reader.offset
    try reader.expectTag(index: 6, type: .length4)
    _ = try reader.readUInt32()
    let type = try reader.readUInt8()
    try reader.expectTag(index: 1, type: .length4)
    let length = Int(try reader.readUInt32())
    try reader.seek(to: reader.offset + length)

    var value = RMBinaryWriter()
    value.append(type)
    value.appendBlock(index: 1, key)
    value.append(contentsOf: try reader.readBytes(reader.remaining))
    var body = RMBinaryWriter()
    body.append(contentsOf: Array(original[item].prefix(preambleLength)))
    body.appendBlock(index: 6, value.bytes)
    var bytes = original
    bytes.replaceSubrange(
        (item.lowerBound - 8)..<item.upperBound,
        with: writerBlock(15, minVersion: 2, currentVersion: 2, body.bytes))
    let parsed = try RMParser.parsePage(Data(bytes))
    #expect(parsed.images.count == 1)
    #expect(parsed.skippedBlocks == 0)
}
