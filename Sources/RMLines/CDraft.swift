// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

// A draft in rmlines-lib's terms. `rm_page_draft` points at arrays of
// structs that point at arrays and strings of their own, so the whole tree
// is copied into memory this arena owns for the length of one write.
internal import CRMLines
import Foundation

/// The C memory of one write: every array and string a draft is copied
/// into, released together once rmlines-lib has written the page.
final class CArena {
    /// Every allocation, to release.
    private var allocations: [UnsafeMutableRawPointer] = []

    /// Releases what a write left behind, should it not have released it.
    deinit {
        release()
    }

    /// A copy of `values`, or null for none.
    func array<Element>(_ values: [Element]) -> UnsafePointer<Element>? {
        guard !values.isEmpty else { return nil }

        let copy = UnsafeMutablePointer<Element>.allocate(capacity: values.count)
        copy.initialize(from: values, count: values.count)
        allocations.append(UnsafeMutableRawPointer(copy))
        return UnsafePointer(copy)
    }

    /// A NUL-terminated copy of `text`.
    func string(_ text: String) -> UnsafePointer<CChar> {
        let utf8 = text.utf8CString
        let copy = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
        _ = UnsafeMutableBufferPointer(start: copy, count: utf8.count).initialize(from: utf8)
        allocations.append(UnsafeMutableRawPointer(copy))
        return UnsafePointer(copy)
    }

    /// Releases every allocation; the pointers handed out are dead after.
    func release() {
        for allocation in allocations { allocation.deallocate() }

        allocations = []
    }

    /// The draft as rmlines-lib's `rm_page_draft`, valid until `release`.
    func draft(_ draft: RMPageDraft) -> rm_page_draft {
        var cDraft = rm_page_draft()
        cDraft.author = draft.author.uuid
        cDraft.has_marks_author = draft.marksAuthor != nil

        if let marks = draft.marksAuthor { cDraft.marks_author = marks.uuid }

        cDraft.sheet = rm_draft_sheet(
            screen_width: draft.sheet.screenWidth,
            screen_height: draft.sheet.screenHeight,
            canvas_width: draft.sheet.canvasWidth,
            canvas_height: draft.sheet.canvasHeight
        )
        cDraft.column = rm_draft_column(width: draft.column.width, setting: draft.column.setting)
        cDraft.paragraphs = array(draft.paragraphs.map(paragraph))
        cDraft.paragraph_count = draft.paragraphs.count
        cDraft.strokes = array(draft.strokes.map(stroke))
        cDraft.stroke_count = draft.strokes.count
        cDraft.marks = array(
            draft.marks.map {
                rm_draft_mark(anchor: Self.anchor($0.anchor), pen_origin: $0.penOrigin, stroke: stroke($0.stroke))
            }
        )
        cDraft.mark_count = draft.marks.count
        cDraft.images = array(draft.images.map(image))
        cDraft.image_count = draft.images.count
        return cDraft
    }

    /// One paragraph, its text copied.
    private func paragraph(_ paragraph: RMPageDraft.Paragraph) -> rm_draft_paragraph {
        rm_draft_paragraph(
            text: string(paragraph.text),
            has_style: paragraph.style != nil,
            style: paragraph.style ?? 0,
            has_second: paragraph.second != nil,
            second: paragraph.second ?? 0,
            has_third: paragraph.third != nil,
            third: paragraph.third ?? 0,
            bold: paragraph.bold,
            italic: paragraph.italic
        )
    }

    /// One stroke, its points copied.
    private func stroke(_ stroke: RMPageDraft.Stroke) -> rm_draft_stroke {
        rm_draft_stroke(
            tool: rm_pen_tool(rawValue: Int32(stroke.tool.rawValue)),
            color: rm_pen_color(rawValue: Int32(stroke.color.rawValue)),
            has_argb: stroke.argb != nil,
            argb: stroke.argb ?? 0,
            thickness: stroke.thickness,
            points: array(
                stroke.points.map {
                    rm_draft_point(
                        x: $0.x, y: $0.y, speed: $0.speed, width: $0.width, direction: $0.direction,
                        pressure: $0.pressure
                    )
                }
            ),
            point_count: stroke.points.count
        )
    }

    /// One placed image, its file name copied. The key is sixteen bytes, as
    /// `RMWriter.page` checked before.
    private func image(_ image: RMPageDraft.Image) -> rm_draft_image {
        var cImage = rm_draft_image()
        cImage.file = string(image.file)

        withUnsafeMutableBytes(of: &cImage.key) { key in
            for (index, byte) in image.key.prefix(key.count).enumerated() { key[index] = byte }
        }

        cImage.x = image.x
        cImage.y = image.y
        cImage.width = image.width
        cImage.height = image.height
        cImage.has_anchor = image.anchor != nil

        if let anchor = image.anchor { cImage.anchor = Self.anchor(anchor) }

        cImage.pen_origin = image.penOrigin
        return cImage
    }

    /// Where a mark or an image hangs, in rmlines-lib's terms.
    private static func anchor(_ anchor: RMPageDraft.Anchor) -> rm_draft_anchor {
        switch anchor {
        case .firstCharacter(let paragraph):
            rm_draft_anchor(kind: RM_ANCHOR_FIRST_CHARACTER, paragraph: Int32(clamping: paragraph))
        case .beforeText: rm_draft_anchor(kind: RM_ANCHOR_BEFORE_TEXT, paragraph: 0)
        case .afterText: rm_draft_anchor(kind: RM_ANCHOR_AFTER_TEXT, paragraph: 0)
        }
    }
}
