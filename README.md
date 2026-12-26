# RMLines

Reading and writing the reMarkable `.rm` v6 page format: strokes, typed text and its paragraphs, highlights and images. `RMWriter` writes fresh
pages the tablet accepts. The package does not draw, and it knows nothing about the cloud, the document index or Finder.

A Swift binding to **[rmlines-lib](https://github.com/altessa-s/rmlines-lib)**, the portable C23 library that reads, writes and edits the format.
The Swift types and errors are this package's; the parsing, the writing and the erasing are rmlines-lib's, so the two read the same pages to the
same strokes, text and styles and write the same draft to the same bytes. Consumers link either the sources or the `RMLines.xcframework` this
repository builds.

Part of **[Slate Drive](https://slatedrive.app)** ([repository](https://github.com/altessa-s/slatedrive)), the macOS app that shows a reMarkable
library in Finder. Its sibling **[rmdoc-swift](https://github.com/altessa-s/rmdoc-swift)** packs and unpacks the `.rmdoc` container these pages
travel in.

## Scope

A notebook on disk is a CRDT of tagged blocks. This package answers "what is on the page?"; a renderer, wherever it lives, answers "what does that
look like?". Reading and drawing stay in separate packages, so the parser has no rendering errors, no line widths or type faces, and its corpus
tests run without CoreGraphics drawing.

## Dependencies

No external package dependencies. The package compiles rmlines-lib v1.2.2 from `Sources/CRMLines` ([MIT licence](Sources/CRMLines/LICENSE)) and
uses Foundation, CoreGraphics, and `Synchronization` for one lock. Diagnostics go to a sink the host installs and nowhere until it does (see
[Diagnostics](#diagnostics)).

`Scripts/update-clib.sh <rmlines-lib checkout> [ref]` replaces `Sources/CRMLines` with a tagged revision of rmlines-lib and records it in
`VERSION` and `COMMIT`. Run it on macOS.

CoreGraphics is the one platform type in the public API (`CGRect` on a highlight, `CGSize` on the sheet). It pins the package to Apple platforms,
alongside the `.macOS(.v15)` and `.iOS(.v18)` the manifest declares. Off Apple platforms, use [rmlines-lib](https://github.com/altessa-s/rmlines-lib).

## Design

**Read, do not draw.** `InkScale` says what a number in the file means (raw width ÷ 4 is a width on the page). Palettes, blend modes, type metrics and
templates belong to a renderer.

**A page that will not parse is not a broken document.** An unreadable stroke is counted and the rest of the page is kept. A header of version 3 or 5
is `ParseError.unsupportedVersion`, not "unrecognisable bytes": only a version that was actually read can be named to the user.

**Loss is numbered, deletion is not.** `RMPage.skippedBlocks` counts strokes and blocks this version could not read. The three service blocks every
page opens with (author table, migration, counters) hold nothing to draw and are not a loss. Erased items keep their place in the CRDT chain and are
not a loss either.

**A place, not a shift.** Handwriting anchored to typed text is fastened to a character. Turning that into coordinates takes a font and a column
width, which belong to drawing, so `TextAnchor` travels as a paragraph and an offset.

**Unknown markup is kept.** A paragraph style this package does not know is kept as its raw value and drawn as plain text, so the indent is not lost
with the marker.

**Non-finite numbers do not reach the page.** A stroke whose thickness, width or pressure is NaN or infinite is a counted loss; a speed that is not a
number reads as zero, and an anchor's horizontal that is not a number is left unset.

**The writer makes fresh pages only.** It never edits an existing file, and writes a deliberately small subset of the format.

## Parsing

`RMParser.parsePage` accepts version 6 only. Versions 3 and 5 share the 43-byte header and nothing else: they are a flat container of counters, not
the tagged CRDT blocks below. The version is read out of the header, so a future 7 is named as 7 instead of being called unrecognisable.

Strokes come out in scene order, not file order. Layers are the chain of `0x04` records; strokes are the chain within a layer. A hidden or deleted
layer is dropped by the parser, so it widens no sheet and shifts no anchor.

```swift
let page = try RMParser.parsePage(data)
// page.strokes, page.text, page.highlights, page.images
```

`parsePage` throws four of the five:

| Error | When |
|---|---|
| `ParseError.unsupportedVersion` | A `.rm` whose header names a generation this reader does not read. |
| `ParseError.unsupportedFormat` | Bytes that do not begin as a page at all. The first of them travel with the error. |
| `ParseError.unsupportedBlockVersion` | A block whose `min_version` is above the highest this reader knows for its type. The whole page is refused, not one block. |
| `ParseError.unexpectedEndOfData` | The stream is shorter than a header, or a block declares a length past the end of the file. A field that fails inside a block costs only that block, and fewer than eight bytes left over after the last block are ignored. A broken list of text items or paragraph styles is the exception: it is dropped uncounted, and the text comes back without those records or styles. |

The fifth, `ParseError.malformedPage`, is raised by the individual block parsers (a length past the block, a NaN coordinate, a count too large for the
machine) and does not reach the caller. The block is stepped over, the loss is added to `RMPage.skippedBlocks`, and an `error` line goes to the
diagnostics sink. `ParseRecoveryTests` covers this.

A count the file declares is checked against the block it sits in before anything is reserved.

Work is bounded as well as memory. Both CRDT walks, the scene's chain of strokes and the text's chain of records, read a tie once rather than once per
record in it. `ParseRecoveryTests` includes a hostile page of 20 000 records all naming one predecessor.

## The page

| Type | What it is |
|---|---|
| `RMPage` | One parsed page: strokes in scene order, typed text, highlights, images, the sheet the scene block declared, and whether the template and the imported document are shown. |
| `Stroke` | A pen stroke. Tool, palette index, points (position, width, pressure). `argb` when the file carries an explicit colour, which wins over the palette index. |
| `StrokePoint` | One sample. Speed and direction are in the file; drawing needs coordinates, width and pressure. |
| `PenTool` / `PenColor` | The tablet's own numbers. `isEraser` is here because an eraser *is* a stroke in the file, and drawing it covers the page where the user was erasing; `isHighlighter` because over handwriting the marker is a stroke too, and its band is the only record that anything was marked. How an index is coloured is not. |
| `Highlight` | A marker over the text of an imported PDF: ready-made rectangles, not a stroke, and the words under them as the tablet copied them out of the text layer. |
| `PageImage` | An insertion or a capture. The pixels are not in the `.rm`: the file names an attachment (`<page>/<uuid>.png`) and four vertices. `strokesBefore` is the z-order — an image can sit between strokes. |
| `InkScale` | The four numbers that belong to reading: units per raw width, a floor so a print stays visible, a ceiling against a NaN, and how opaque a translucent stroke is when the file does not say. |

The template name is not in the `.rm`; `.content` / `.pagedata` carry it, and the caller sets it with `RMPage.with(templateName:)`.

`paperSize` comes from the scene info block, not from `.content`, which on some devices still holds the legacy 1404 × 1872 while the sheet is larger.

## Typed text

| Type | What it is |
|---|---|
| `TextBlock` | Lines in document order, where the column begins, how wide it is, paragraph formats and face runs. A page can carry this and no strokes at all. |
| `ParagraphStyle` | The tablet's `tag 1` values: body, three headings, bullets, checkboxes, numbered lists, and the nested forms of each. |
| `ParagraphFormat` | The whole record, not merely `tag 1`. Heading 2 and heading 3 both carry `3`; the `tag 2`/`tag 3` pair is what tells them apart. `level` reads nesting from the low nibble of `tag 3`. |
| `FaceRun` | Bold and italic on characters, not on the paragraph. Empty records fence a stretch; a paragraph with a bold word in it still calls itself plain. |
| `TextAnchor` | The character a stroke's coordinates are counted from: a paragraph index and a Unicode-scalar offset. `originX` is the file's own horizontal when the caret sits on a bidi boundary. |

Characters are numbered as Unicode scalars, as the file numbers them. On NFC Latin and Cyrillic that agrees with graphemes; on Arabic diacritics it
does not, and a grapheme count would shift every style key and anchor after the first mark.

## Writing

`RMWriter.page` turns an `RMPageDraft` into the bytes of one page: the service blocks in the tablet's order, the attachment map where the draft
places images, the root text, a one-layer scene tree, then the strokes, the marks and the images. The draft holds file values, not settings: a point
carries the raw width the file stores, and a mark carries the horizontal its pen stands at, because the format has no layout.

| Draft part | What it declares |
|---|---|
| `Sheet` | The ways the tablet declares a sheet — screen and canvas. Which sheet decides where absolute units land: a page claiming the legacy 1404 × 1872 puts its text in the side area of a larger device. |
| `Column`, `Paragraph` | The text column's width and setting; each paragraph's text, style record (`style`, `second`, `third`) and its bold and italic. |
| `Stroke`, `Point` | Loose or anchored strokes, points as the file stores them. |
| `Mark` | A stroke anchored to a character, with the horizontal the caller laid out. |
| `Image` | A placed picture: the attachment's file name, the sixteen bytes the item and the map share, its placement, and an anchor where it hangs on the text. |
| `author` / `marksAuthor` | The page's author, and the second one a page names when its text carries bold or italic — the formatting marks are another author's edits, and their author index has to resolve in the table. Leave `marksAuthor` unset and it is derived from `author`, the same way every time. |

The same draft always writes the same bytes.

`RMWriter.page` throws rather than traps, because the package runs inside the host's process.

| Error | When |
|---|---|
| `WriteError.anchorOutOfRange` | A mark or an image is fastened to a paragraph the draft does not have. Written anyway, the ink would hang on nothing and vanish. |
| `WriteError.tooManyToNumber` | More items of one kind than a page's identifier ranges can name. Past the limit two items would be handed one counter. |
| `WriteError.imageKeyNotSixteenBytes` | An image keyed by anything but the sixteen bytes an attachment key is. |
| `WriteError.pageTooLarge` | A draft so large that a block of the page would run past the 4 GiB its 32-bit length field can state. |
| `WriteError.invalidDraft` | A draft the tablet would not take: a nil author, a sheet or column that is not a size, a line break or a NUL in a paragraph, a tool, colour or thickness the tablet does not pair (a highlighter is drawn at thickness 1), a point that is not finite. `field` names what was refused. |

On any error nothing is written.

## Editing

`RMEditor.erasing(_:in:)` erases strokes and highlights from an existing page by the identifiers the page calls them by (`SceneItemID`,
`author:counter`), the way the tablet's own eraser does: each item stays as a tombstone, and every other byte goes out as it came in. The result is read
back before it is returned. `RMEditor.highlighterItems(in:)` answers every living mark of the highlighter, hidden layers included.

## Diagnostics

The parser reports a stroke it could not read, a paragraph style it does not know, or an image whose name is missing from the attachment map. Messages
go to a sink the host installs; until then nothing is logged.

```swift
import OSLog
import RMLines

let logger = Logger(subsystem: "com.example.app", category: "rmlines")
RMLinesLog.install { level, message in
    switch level {
    case .error: logger.error("\(message, privacy: .public)")
    case .debug: logger.debug("\(message, privacy: .public)")
    }
}
```

Messages carry only counts, block types and raw style numbers. The page's writing, its text and its file names do not reach a sink.

Two levels: a piece of the page was lost (`error`), or the format held something this parser does not know and read past (`debug`).

## Using this package

**As a source dependency:**

```swift
dependencies: [
    .package(url: "https://github.com/altessa-s/rmlines-swift.git", from: "1.0.4"),
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [.product(name: "RMLines", package: "rmlines-swift")]
    ),
]
```

`package:` is the package identity, not the `name:` in its manifest: for a path or URL dependency that is the directory or repository name,
`rmlines-swift`. Spelled `RMLines`, SwiftPM answers `unknown package 'RMLines' in dependencies of target 'YourTarget'`.

**As a binary.** `Scripts/build-xcframework.sh` produces `RMLines.xcframework`, and the consumer names it as a binary target:

```swift
targets: [
    .binaryTarget(name: "RMLines", path: "RMLines.xcframework"),
]
```

The framework is dynamic. Xcode refuses a static framework for want of an `Info.plist`. A dynamic framework also gives one copy of the parser per
process (an app and its extensions share it through the bundle's `Frameworks`), so `catch let error as SomeError` cannot miss because of a duplicate
type.

A binary module carries no testability, so `@testable import RMLines` does not work on the consumer's side. Every public enum that has cases is
`@frozen`, so consumers' `switch` statements need no `@unknown default`. The caseless ones (`RMParser`, `RMWriter`, `InkScale`, `RMLinesLog`) are
namespaces and carry no such attribute.

## Building the framework

```sh
Scripts/build-xcframework.sh                        # -> build/RMLines.xcframework
Scripts/build-xcframework.sh ../some-app/Frameworks # and install it there too
```

`Package.swift` is the real project; `project.yml` declares the same sources as a framework target, because SwiftPM cannot produce a framework
(archiving its library product leaves a bare `.o`). The script generates that project with XcodeGen, archives it for macOS (arm64 and x86_64), iOS
(arm64) and the iOS Simulator (arm64 and x86_64), checks that the result is a dynamic framework with every expected slice, and wraps the archives into
one xcframework.

## Releasing

Push a tag. `1.2.0` and `v1.2.0` both work, and a hyphen makes it a pre-release (`1.2.0-beta.2`).

```sh
git tag 1.2.0
git push origin 1.2.0
```

The tag runs the corpus, builds the framework, zips it with `ditto` (an `.xcframework` is a bundle of symlinks that a plain `zip` breaks), and
publishes it with the lines a consumer pastes:

```swift
.binaryTarget(
    name: "RMLines",
    url: "https://github.com/altessa-s/rmlines-swift/releases/download/1.2.0/RMLines.xcframework.zip",
    checksum: "…"
)
```

The checksum is computed in the same step from the uploaded bytes; a remote binary target resolves by `url` and `checksum`.

The tag is also the version the framework declares. `project.yml` carries 0.0.0, and the release overrides it. To reproduce a release build locally:

```sh
RMLINES_VERSION=1.2.0 Scripts/build-xcframework.sh
```

## Tests

```sh
swift test
```

`V6SampleCorpusTests` reads third-party pages from [remarkable_rust](https://github.com/hiteshjoshi/remarkable_rust)'s sample corpus and compares
them with the numbers the parser read when each was added. CI runs it on every push.

Other suites:

| Suite | What it holds |
|---|---|
| `RMWriterTests` | The writer against the parser: a draft written and read back must answer with the same text, styles, strokes and anchors. Also the drafts this writer refuses, and text outside ASCII, where a length in bytes and a count of scalars stop being the same number. |
| `RMEditorTests`, `HiddenLayerEraseTests` | Erasing in place: one item, several, hidden layers, and the refusals. |
| `ParseRecoveryTests`, `CyclicGroupTests` | What a page that will not wholly parse does: truncation and a block declared past the end are errors; an unknown block and an unreadable stroke cost their block and are counted in `skippedBlocks`. Also what a page built to be hostile costs. |
| `FormatEdgeCaseTests`, `HardeningTests` | Hand-built and sample pages for the format's less common shapes, and values that are not numbers. |
| `HeaderVersionTests` | An older generation is refused by its version; strange bytes as an unsupported format. |
| `ParagraphFormatTests` | The style record decoded: a heading level read off the fields that follow `tag 1`, a nesting depth packed into half a byte. |
| `TextColumnTests` | The widest column that leaves a margin. |
| `RMPageTests` | `RMPage.with(templateName:)` carries every other field, and a field added to the page has to be added there too. |
| `LoggingTests` | The diagnostics sink: silence is the default, a lost block reaches an installed sink, and the latest install stands. |

There are no tests that need a picture; ink widths, palettes, type metrics and templates belong with the renderer.

## See also

- **[rmlines-lib](https://github.com/altessa-s/rmlines-lib)** — the same format as a portable C23 library, with a `rmdump` tool.
- **[rmdoc-swift](https://github.com/altessa-s/rmdoc-swift)** — the `.rmdoc` container a document and its pages are exported and imported in.
- **[Slate Drive](https://slatedrive.app)** ([repository](https://github.com/altessa-s/slatedrive)) — the app these packages are part of.

## Acknowledgements

The `.rm` format is not published by reMarkable. This package is built on openly available information and on the research of third-party developers
who documented the format, among them [rmscene](https://github.com/ricklupton/rmscene) and
[remarkable_rust](https://github.com/hiteshjoshi/remarkable_rust).

## Licence

MIT — see [LICENSE](LICENSE). The sample corpus under `Tests/RMLinesTests/Fixtures/v6-samples/` comes from
[remarkable_rust](https://github.com/hiteshjoshi/remarkable_rust) and carries its own licence beside it.

reMarkable is a trademark of reMarkable AS. This project is not affiliated with, endorsed by or sponsored by reMarkable AS.
