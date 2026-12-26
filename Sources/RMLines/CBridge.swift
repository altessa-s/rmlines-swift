// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

// The crossing into rmlines-lib: a parsed page out of its terms, a draft
// into them, and its errors as this package's. rmlines-lib reads, writes and
// edits the format; this file only translates.
internal import CRMLines
import CoreGraphics
import Foundation

extension String {
    /// Creates a string from a counted rmlines-lib string. rmlines-lib hands
    /// over UTF-8; a byte that is not would be repaired, not dropped.
    init(_ text: rm_str) {
        guard let bytes = text.bytes, text.length > 0 else {
            self = ""
            return
        }

        self = bytes.withMemoryRebound(to: UInt8.self, capacity: text.length) { start in
            let source = UnsafeBufferPointer(start: start, count: text.length)
            return String(unsafeUninitializedCapacity: source.count) { target in
                _ = target.initialize(from: source)
                return source.count
            }
        }
    }
}

extension SceneItemID {
    /// Creates an identifier from rmlines-lib's `rm_item_id`.
    init(_ id: rm_item_id) {
        self.init(author: id.author, counter: id.counter)
    }

    /// The identifier as rmlines-lib's `rm_item_id`.
    var rmID: rm_item_id {
        rm_item_id(author: author, counter: counter)
    }
}

extension TextAnchor {
    /// Creates an anchor from rmlines-lib's `rm_text_anchor`.
    init(_ anchor: rm_text_anchor) {
        self.init(
            paragraph: Int(anchor.paragraph),
            offset: Int(anchor.offset),
            originX: anchor.has_origin_x ? anchor.origin_x : nil
        )
    }
}

extension RMPage {
    /// Creates a page from one rmlines-lib parsed. Everything is copied: the
    /// page is freed once this returns.
    init(_ page: rm_page) {
        self.init(
            strokes: Self.buffer(page.strokes, page.stroke_count).map(Stroke.init),
            skippedBlocks: page.skipped_blocks,
            templateName: page.has_template_name ? String(page.template_name) : nil,
            paperSize: page.has_paper_size
                ? CGSize(width: page.paper_size.width, height: page.paper_size.height) : nil,
            backgroundVisible: page.background_visible,
            rootDocumentVisible: page.root_document_visible,
            text: page.has_text ? TextBlock(page.text) : nil,
            anchoredStrokes: page.anchored_strokes,
            highlights: Self.buffer(page.highlights, page.highlight_count).map(Highlight.init),
            images: Self.buffer(page.images, page.image_count).map(PageImage.init)
        )
    }

    /// The `count` values at `start`; none when the pointer is null.
    static func buffer<Element>(_ start: UnsafePointer<Element>?, _ count: Int) -> UnsafeBufferPointer<Element> {
        UnsafeBufferPointer(start: count > 0 ? start : nil, count: start == nil ? 0 : count)
    }
}

extension Stroke {
    /// Creates a stroke from rmlines-lib's `rm_stroke`. A colour index this
    /// package does not name reads as black, as it always has.
    init(_ stroke: rm_stroke) {
        self.init(
            tool: PenTool(rawValue: Int(stroke.tool.rawValue)),
            color: PenColor(rawValue: Int(stroke.color.rawValue)) ?? .black,
            thicknessScale: stroke.thickness_scale,
            points: RMPage.buffer(stroke.points, stroke.point_count).map {
                StrokePoint(x: $0.x, y: $0.y, width: $0.width, pressure: $0.pressure, speed: $0.speed)
            },
            argb: stroke.has_argb ? stroke.argb : nil,
            anchor: stroke.has_anchor ? TextAnchor(stroke.anchor) : nil,
            id: SceneItemID(stroke.id),
            sourceId: stroke.has_source_id ? SceneItemID(stroke.source_id) : nil
        )
    }
}

extension Highlight {
    /// Creates a highlight from rmlines-lib's `rm_highlight`. A colour index
    /// this package does not name reads as yellow, the marker's own.
    init(_ highlight: rm_highlight) {
        self.init(
            rectangles: RMPage.buffer(highlight.rectangles, highlight.rectangle_count).map {
                CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
            },
            color: PenColor(rawValue: Int(highlight.color.rawValue)) ?? .yellow,
            argb: highlight.has_argb ? highlight.argb : nil,
            text: highlight.has_text ? String(highlight.text) : nil,
            id: SceneItemID(highlight.id)
        )
    }
}

extension PageImage {
    /// Creates a placed image from rmlines-lib's `rm_page_image`.
    init(_ image: rm_page_image) {
        let corners = withUnsafeBytes(of: image.vertices) { Array($0.bindMemory(to: rm_image_vertex.self)) }
        self.init(
            file: String(image.file),
            vertices: corners.map { Vertex(x: $0.x, y: $0.y, u: $0.u, v: $0.v) },
            strokesBefore: image.strokes_before,
            anchor: image.has_anchor ? TextAnchor(image.anchor) : nil
        )
    }
}

extension TextBlock {
    /// Creates the typed text from rmlines-lib's `rm_text_block`: a style
    /// record only for the paragraphs that carry one, and bold or italic
    /// runs only for the paragraphs that have some.
    init(_ text: rm_text_block) {
        var lines: [String] = []
        var formats: [Int: ParagraphFormat] = [:]
        var faces: [Int: [FaceRun]] = [:]

        for (index, paragraph) in RMPage.buffer(text.paragraphs, text.paragraph_count).enumerated() {
            lines.append(String(paragraph.text))

            if paragraph.has_format {
                let format = paragraph.format
                formats[index] = ParagraphFormat(
                    raw: format.raw,
                    second: format.has_second ? format.second : nil,
                    third: format.has_third ? format.third : nil
                )
            }

            let runs = RMPage.buffer(paragraph.faces, paragraph.face_count).map {
                FaceRun(range: Int($0.start)..<Int($0.end), bold: $0.bold, italic: $0.italic)
            }

            if !runs.isEmpty { faces[index] = runs }
        }

        self.init(
            originX: text.origin_x,
            originY: text.origin_y,
            lines: lines,
            formats: formats,
            faces: faces,
            columnWidth: text.has_column_width ? text.column_width : nil
        )
    }
}

/// A failed rmlines-lib call, turned into the error this package throws.
struct CFailure: Error {
    /// What rmlines-lib reported.
    let error: rm_error

    /// The message rmlines-lib wrote, without its terminator.
    var message: String {
        var report = error
        return withUnsafeBytes(of: &report.message) { raw in
            let bytes = Array(raw.prefix { $0 != 0 })
            return bytes.withUnsafeBufferPointer { buffer in
                buffer.withMemoryRebound(to: CChar.self) {
                    String(rm_str(bytes: $0.baseAddress, length: $0.count))
                }
            }
        }
    }

    /// The highest block version rmlines-lib reads, by block type: what an
    /// unsupported block is told it could have been.
    private static let supportedBlockVersions: [UInt8: UInt8] = [
        0: 1, 1: 1, 2: 2, 3: 1, 4: 1, 5: 2, 6: 2, 7: 2,
        8: 1, 9: 1, 10: 1, 13: 1, 14: 3, 15: 2,
    ]

    /// The error for a failed read: a `ParseError`, or a `POSIXError` for a
    /// failed allocation or a call rmlines-lib refused outright.
    var parseError: any Error {
        switch error.status {
        case RM_ERR_UNEXPECTED_EOF: ParseError.unexpectedEndOfData
        case RM_ERR_UNSUPPORTED_FORMAT: ParseError.unsupportedFormat(message)
        case RM_ERR_UNSUPPORTED_VERSION: ParseError.unsupportedVersion(Int(error.version))
        case RM_ERR_UNSUPPORTED_BLOCK_VERSION:
            ParseError.unsupportedBlockVersion(
                type: UInt8(clamping: error.value),
                minimum: UInt8(clamping: error.version),
                supported: Self.supportedBlockVersions[UInt8(clamping: error.value)] ?? 0
            )
        case RM_ERR_MALFORMED_PAGE: ParseError.malformedPage(message)
        default: otherError
        }
    }

    /// The error for a refused draft. A count past the format's ranges with
    /// nothing named is the page's own size limit.
    var writeError: any Error {
        switch error.status {
        case RM_ERR_ANCHOR_OUT_OF_RANGE: WriteError.anchorOutOfRange(paragraph: error.value)
        case RM_ERR_TOO_MANY_TO_NUMBER where message.isEmpty: WriteError.pageTooLarge(limit: error.value)
        case RM_ERR_TOO_MANY_TO_NUMBER: WriteError.tooManyToNumber(what: message, limit: error.value)
        case RM_ERR_INVALID_ARGUMENT: WriteError.invalidDraft(field: message, index: error.value)
        default: otherError
        }
    }

    /// The error for a refused edit. rmlines-lib counts the missing items
    /// and names as many as its message holds; `missing` finds them all.
    func editError(missing: () -> Set<SceneItemID>) -> any Error {
        switch error.status {
        case RM_ERR_ITEMS_NOT_FOUND:
            // Found by erasing parts of the request; should that find none,
            // rmlines-lib's own words are the better answer.
            Self.nonEmpty(missing()).map { RMEditor.EditError.itemsNotFound($0) }
                ?? RMEditor.EditError.unverified(message)
        case RM_ERR_UNVERIFIED: RMEditor.EditError.unverified(message)
        case RM_ERR_INCOMPLETE_PAGE: RMEditor.EditError.incompletePage(error.value)
        default: parseError
        }
    }

    /// `ids`, or `nil` when there are none.
    private static func nonEmpty(_ ids: Set<SceneItemID>) -> Set<SceneItemID>? {
        ids.isEmpty ? nil : ids
    }

    /// The error for a failure no enum of this package names.
    private var otherError: any Error {
        error.status == RM_ERR_OUT_OF_MEMORY ? POSIXError(.ENOMEM) : POSIXError(.EINVAL)
    }
}
