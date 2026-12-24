// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

import Foundation
import Testing

@testable import RMLines

// The marker on a layer the user hid on the tablet: not drawn, so not on
// the page `parsePage` answers with — and still on the tablet, where showing
// the layer brings it back. An erase of every mark has to find it.

/// A layer node, hidden or shown, and its link into the root.
private func layer(_ node: WriterID, hidden: Bool, link: WriterID) -> [UInt8] {
    var state = RMBinaryWriter()
    state.appendID(index: 1, node)

    if hidden { state.appendStamped(index: 3, by: (1, 90), u8: 0) }

    var group = RMBinaryWriter()
    group.appendID(index: 1, (0, 1))
    group.appendID(index: 2, link)
    group.appendID(index: 3, (0, 0))
    group.appendID(index: 4, (0, 0))
    group.appendTag(index: 5, type: .byte4)
    group.append(uint32: 0)
    var value = RMBinaryWriter()
    value.append(2)
    value.appendID(index: 2, node)
    group.appendBlock(index: 6, value.bytes)
    return writerBlock(2, state.bytes) + writerBlock(4, group.bytes)
}

/// A stroke of `tool` under `parent`, two points long.
private func stroke(_ id: WriterID, parent: WriterID, tool: PenTool) -> [UInt8] {
    var value = RMBinaryWriter()
    value.append(0x03)
    value.appendTag(index: 1, type: .byte4)
    value.append(uint32: UInt32(tool.rawValue))
    value.appendTag(index: 2, type: .byte4)
    value.append(uint32: 0)
    value.appendTag(index: 3, type: .byte8)
    value.append(double: 1)
    value.appendTag(index: 4, type: .byte4)
    value.append(float: 0)
    var points = RMBinaryWriter()

    for x: Float in [0, 100] {
        points.append(float: x)
        points.append(float: 200)
        points.append(uint16: 0)
        points.append(uint16: 60)
        points.append(0)
        points.append(255)
    }

    value.appendBlock(index: 5, points.bytes)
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

/// A layer taken out of the tree: the record that removes it.
private func removal(of node: WriterID) -> [UInt8] {
    var record = RMBinaryWriter()
    record.appendID(index: 1, (1, 95))
    record.appendID(index: 2, node)
    record.appendTag(index: 3, type: .byte1)
    record.append(0)
    return writerBlock(1, record.bytes)
}

/// A node put back into the tree under `parent`: a fresh record whose tag 2
/// names the node, as the tablet writes when it moves typed text and the
/// handwriting anchored to it.
private func reinsertion(of node: WriterID, under parent: WriterID) -> [UInt8] {
    var record = RMBinaryWriter()
    record.appendID(index: 1, (1, 96))
    record.appendID(index: 2, node)
    record.appendTag(index: 3, type: .byte1)
    record.append(1)
    var place = RMBinaryWriter()
    place.appendID(index: 1, parent)
    record.appendBlock(index: 4, place.bytes)
    return writerBlock(1, record.bytes)
}

/// A group item under `parent` that names `child`.
private func link(_ child: WriterID, under parent: WriterID, item: WriterID) -> [UInt8] {
    var group = RMBinaryWriter()
    group.appendID(index: 1, parent)
    group.appendID(index: 2, item)
    group.appendID(index: 3, (0, 0))
    group.appendID(index: 4, (0, 0))
    group.appendTag(index: 5, type: .byte4)
    group.append(uint32: 0)
    var value = RMBinaryWriter()
    value.append(2)
    value.appendID(index: 2, child)
    group.appendBlock(index: 6, value.bytes)
    return writerBlock(4, group.bytes)
}

/// Builds a page from blocks, behind the header.
private func page(_ blocks: [UInt8]...) -> Data {
    Data(Array(RMParser.header.utf8) + blocks.joined())
}

/// Tests for finding and erasing marks on hidden and removed layers.
@Suite("Erasing the marker on hidden layers")
struct HiddenLayerEraseTests {
    /// The identifier of the visible layer.
    let shown: WriterID = (1, 11)
    /// The identifier of the hidden layer.
    let hidden: WriterID = (1, 21)

    /// Builds a page with a visible and a hidden layer.
    private func twoLayers() -> Data {
        page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: true, link: (1, 22)),
            stroke((1, 30), parent: shown, tool: .highlighter2),
            stroke((1, 31), parent: hidden, tool: .highlighter2),
            stroke((1, 32), parent: hidden, tool: .fineliner2)
        )
    }

    /// Parses a page with a marker on a shown layer and a marker and a pen on a hidden one and expects only the shown marker drawn, but both markers listed by `highlighterItems`.
    @Test("The marker on a hidden layer is found, the pen beside it is not")
    func findsTheHiddenMarker() throws {
        let data = twoLayers()
        let drawn = try RMParser.parsePage(data)
        // Drawn: the shown layer's marker alone.
        #expect(drawn.strokes.map(\.id) == [SceneItemID(author: 1, counter: 30)])
        #expect(drawn.skippedBlocks == 0)
        #expect(
            try RMEditor.highlighterItems(in: data) == [
                SceneItemID(author: 1, counter: 30), SceneItemID(author: 1, counter: 31),
            ])
    }

    /// Erases the listed markers of the two-layer page and expects none left, then shows the hidden layer and expects its pen stroke alone.
    @Test("The marker on a hidden layer is erased, and the layer keeps its pen")
    func erasesTheHiddenMarker() throws {
        let data = twoLayers()
        let marks = try RMEditor.highlighterItems(in: data)
        let edited = try RMEditor.erasing(marks, in: data)
        #expect(try RMEditor.highlighterItems(in: edited).isEmpty)
        #expect(try RMParser.parsePage(edited).strokes.isEmpty)
        #expect(try RMParser.parsePage(edited).skippedBlocks == 0)

        // Shown again, the layer holds the pen and nothing of the marker.
        let shownAgain = page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: false, link: (1, 22)),
            [UInt8](edited.dropFirst(RMParser.header.utf8.count + twoLayersPreambleLength()))
        )
        #expect(try RMParser.parsePage(shownAgain).strokes.map(\.id) == [SceneItemID(author: 1, counter: 32)])
    }

    /// The bytes the two layer declarations take at the head of the page.
    private func twoLayersPreambleLength() -> Int {
        layer(shown, hidden: false, link: (1, 12)).count + layer(hidden, hidden: true, link: (1, 22)).count
    }

    /// Lists markers on a page whose layer is removed before the marker is written and expects none.
    @Test("A layer taken out of the tree is not searched: nothing brings it back")
    func skipsARemovedLayer() throws {
        let data = page(
            layer(hidden, hidden: false, link: (1, 22)),
            removal(of: hidden),
            stroke((1, 31), parent: hidden, tool: .highlighter2)
        )
        #expect(try RMEditor.highlighterItems(in: data).isEmpty)
    }

    /// Removes a layer, puts it back under the root and expects its marker both drawn and listed, with no skipped blocks.
    @Test("A layer taken out and put back is drawn and searched again")
    func drawsAReinsertedLayer() throws {
        let data = page(
            layer(hidden, hidden: false, link: (1, 22)),
            removal(of: hidden),
            reinsertion(of: hidden, under: (0, 1)),
            stroke((1, 31), parent: hidden, tool: .highlighter2)
        )
        let drawn = try RMParser.parsePage(data)
        #expect(drawn.strokes.map(\.id) == [SceneItemID(author: 1, counter: 31)])
        #expect(drawn.skippedBlocks == 0)
        #expect(try RMEditor.highlighterItems(in: data) == [SceneItemID(author: 1, counter: 31)])
    }

    /// Moves a group under a layer that is later removed and expects its marker neither drawn nor listed.
    @Test("A group moved under a layer later removed goes with that layer")
    func dropsAGroupMovedUnderARemovedLayer() throws {
        let group: WriterID = (1, 41)
        let data = page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: false, link: (1, 22)),
            link(group, under: shown, item: (1, 42)),
            reinsertion(of: group, under: hidden),
            removal(of: hidden),
            stroke((1, 31), parent: group, tool: .highlighter2)
        )
        #expect(try RMParser.parsePage(data).strokes.isEmpty)
        #expect(try RMEditor.highlighterItems(in: data).isEmpty)
    }

    /// Moves a group from a layer that is later removed into a shown layer and expects its marker drawn and listed.
    @Test("A group moved out of a layer later removed stays")
    func keepsAGroupMovedOutOfARemovedLayer() throws {
        let group: WriterID = (1, 41)
        let data = page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: false, link: (1, 22)),
            link(group, under: hidden, item: (1, 42)),
            reinsertion(of: group, under: shown),
            removal(of: hidden),
            stroke((1, 31), parent: group, tool: .highlighter2)
        )
        #expect(try RMParser.parsePage(data).strokes.map(\.id) == [SceneItemID(author: 1, counter: 31)])
        #expect(try RMEditor.highlighterItems(in: data) == [SceneItemID(author: 1, counter: 31)])
    }

    /// Links a group under a hidden layer, then under a shown one, and expects its stroke drawn once, as the shown layer's.
    @Test("A group moved and linked under its new layer is drawn there, once")
    func drawsAMovedGroupFromItsNewLayer() throws {
        let group: WriterID = (1, 41)
        let data = page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: true, link: (1, 22)),
            link(group, under: hidden, item: (1, 42)),
            link(group, under: shown, item: (1, 43)),
            reinsertion(of: group, under: shown),
            stroke((1, 31), parent: group, tool: .fineliner2)
        )
        // Under the shown layer now: the stale link into the hidden one
        // neither hides it nor draws it a second time.
        #expect(try RMParser.parsePage(data).strokes.map(\.id) == [SceneItemID(author: 1, counter: 31)])
    }

    /// Parses a tree record whose parent field runs past its block and expects one skipped block while the later stroke is still drawn.
    @Test("A tree record whose parent runs past its block does not read")
    func refusesATruncatedTreeParent() throws {
        var record = RMBinaryWriter()
        record.appendID(index: 1, (1, 96))
        record.appendID(index: 2, hidden)
        record.appendTag(index: 3, type: .byte1)
        record.append(1)
        record.appendTag(index: 4, type: .length4)
        let data = page(
            layer(hidden, hidden: false, link: (1, 22)),
            writerBlock(1, record.bytes),
            stroke((1, 31), parent: hidden, tool: .fineliner2)
        )
        let drawn = try RMParser.parsePage(data)
        #expect(drawn.skippedBlocks == 1)
        #expect(drawn.strokes.map(\.id) == [SceneItemID(author: 1, counter: 31)])
    }

    /// Nests a group in a layer that is then removed and expects the marker under the group not to be listed.
    @Test("A group nested in a removed layer is as gone as the layer")
    func skipsWhatIsUnderARemovedLayer() throws {
        let nested: WriterID = (1, 41)
        var link = RMBinaryWriter()
        link.appendID(index: 1, hidden)
        link.appendID(index: 2, (1, 42))
        link.appendID(index: 3, (0, 0))
        link.appendID(index: 4, (0, 0))
        link.appendTag(index: 5, type: .byte4)
        link.append(uint32: 0)
        var value = RMBinaryWriter()
        value.append(2)
        value.appendID(index: 2, nested)
        link.appendBlock(index: 6, value.bytes)
        let data = page(
            layer(hidden, hidden: false, link: (1, 22)),
            writerBlock(4, link.bytes),
            removal(of: hidden),
            stroke((1, 31), parent: nested, tool: .highlighter2)
        )
        #expect(try RMEditor.highlighterItems(in: data).isEmpty)
    }

    /// Corrupts the value type of one stroke and expects one skipped block when parsing and `incompletePage(1)` from `highlighterItems`.
    @Test("A page with a block that will not read is refused, not answered in part")
    func refusesAnIncompletePage() throws {
        var broken = stroke((1, 33), parent: shown, tool: .highlighter2)
        // The value's type byte turned into something no stroke is.
        let valueType = try #require(broken.firstIndex(of: 0x03))
        broken[valueType] = 0x7E
        let data = page(
            layer(shown, hidden: false, link: (1, 12)),
            stroke((1, 30), parent: shown, tool: .highlighter2),
            broken
        )
        #expect(try RMParser.parsePage(data).skippedBlocks == 1)
        #expect(throws: RMEditor.EditError.incompletePage(1)) {
            try RMEditor.highlighterItems(in: data)
        }
    }

    /// Lists the markers of a sample page with text highlights and expects exactly the IDs of the parsed highlights.
    @Test("Highlights over a text layer are found with the strokes")
    func findsGlyphHighlights() throws {
        let url = try #require(Bundle.module.resourceURL)
            .appendingPathComponent("Fixtures/v6-samples/Wikipedia_highlighted_p1.rm")
        let data = try Data(contentsOf: url)
        let drawn = try RMParser.parsePage(data)
        #expect(try RMEditor.highlighterItems(in: data) == Set(drawn.highlights.compactMap(\.id)))
    }
}

/// Tests for glyphs, block versions and tree records.
extension HiddenLayerEraseTests {
    /// Places gray glyph highlights under a hidden layer, a shown layer and a reinserted group of a removed one and expects only the shown one drawn, the hidden one also listed, and both erasable.
    @Test func glyphsFollowTheirLayer() throws {
        let removed: WriterID = (1, 41)
        let ghost: WriterID = (1, 51)
        let data = page(
            layer(shown, hidden: false, link: (1, 12)),
            layer(hidden, hidden: true, link: (1, 22)),
            removal(of: removed),
            reinsertion(of: ghost, under: removed),
            glyph(color: 16, firstLast: true, argb: nil, parent: hidden, id: (1, 30)),
            glyph(color: 16, firstLast: true, argb: nil, parent: shown, id: (1, 31)),
            glyph(color: 16, firstLast: true, argb: nil, parent: ghost, id: (1, 32))
        )
        let shownID = SceneItemID(author: 1, counter: 31)
        let parsed = try RMParser.parsePage(data)
        #expect(parsed.highlights.map(\.id) == [shownID])
        #expect(parsed.highlights.first?.color == .highlighterGray)
        let ids = try RMEditor.highlighterItems(in: data)
        #expect(ids == [shownID, SceneItemID(author: 1, counter: 30)])
        #expect(try RMEditor.highlighterItems(in: RMEditor.erasing(ids, in: data)).isEmpty)
    }

    /// Parses a masked eraser stroke, then raises its minimum block version and expects `unsupportedBlockVersion` from both the parser and the editor, while an unknown newer block is skipped.
    @Test func blockVersionAndToolParity() throws {
        var line = stroke((1, 31), parent: shown, tool: .maskedEraser)
        #expect(PenTool.maskedEraser.rawValue == 22)
        #expect(PenColor.highlighterGray.rawValue == 16)
        #expect(try RMParser.parsePage(page(line)).strokes.first?.tool?.isEraser == true)
        line[5] = 3
        line[6] = 3
        let error = ParseError.unsupportedBlockVersion(type: 5, minimum: 3, supported: 2)
        #expect(throws: error) { try RMParser.parsePage(page(line)) }
        #expect(throws: error) { try RMEditor.highlighterItems(in: page(line)) }
        #expect(try RMParser.parsePage(page(writerBlock(0xFE, minVersion: 42, []))).skippedBlocks == 1)
    }
}

/// Tests for removal through tree records and group links.
extension HiddenLayerEraseTests {
    /// Moves a group by a link and a tree record and nests another group under it, removes the layer and expects no marker listed or drawn.
    @Test func removalFollowsBothTreeRecordsAndGroupLinks() throws {
        let moved: WriterID = (1, 41)
        let nested: WriterID = (1, 51)
        let data = page(
            layer(hidden, hidden: false, link: (1, 22)),
            link(moved, under: shown, item: (1, 42)),
            reinsertion(of: moved, under: hidden),
            link(nested, under: moved, item: (1, 52)),
            removal(of: hidden),
            stroke((1, 31), parent: nested, tool: .highlighter2)
        )
        #expect(try RMEditor.highlighterItems(in: data).isEmpty)
        #expect(try RMParser.parsePage(data).strokes.isEmpty)
    }

    /// Parses a hidden layer whose visibility edit lacks its value and expects the layer to stay hidden, so its stroke is not drawn.
    @Test func incompleteVisibilityEditKeepsThePreviousState() throws {
        var edit = RMBinaryWriter()
        edit.appendID(index: 1, hidden)
        var field = RMBinaryWriter()
        field.appendID(index: 1, (1, 100))
        field.appendTag(index: 2, type: .byte1)
        edit.appendBlock(index: 3, field.bytes)
        let data = page(
            layer(hidden, hidden: true, link: (1, 22)),
            writerBlock(2, edit.bytes),
            stroke((1, 31), parent: hidden, tool: .fineliner2)
        )
        #expect(try RMParser.parsePage(data).strokes.isEmpty)
    }
}
