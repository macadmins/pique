import XCTest
import AppKit
@testable import Pique

/// Block-level Markdown rendering through swift-markdown, and the AppKit import it feeds.
final class MarkdownTests: XCTestCase {

    func testMarkdownOrderedListKeepsStartNumber() {
        XCTAssertTrue(SyntaxHighlighter.highlight("3. three\n4. four", format: .markdown).contains(#"<ol start="3">"#))
    }

    func testMarkdownNestedListsAndTaskItems() {
        let md = "- outer\n  - inner\n- [x] done\n- [ ] todo"
        let html = SyntaxHighlighter.highlight(md, format: .markdown)
        XCTAssertTrue(html.contains("<li>outer<ul>\n<li>inner</li>\n</ul>\n</li>"), html)
        XCTAssertTrue(html.contains("<li>☑ done</li>"))
        XCTAssertTrue(html.contains("<li>☐ todo</li>"))
    }

    func testMarkdownJoinsWrappedParagraphLines() {
        let html = SyntaxHighlighter.highlight("one\ntwo\n\nthree", format: .markdown)
        XCTAssertTrue(html.contains("<p>one\ntwo</p>\n<p>three</p>"))
    }

    func testMarkdownTable() {
        let md = "| Key | Value |\n|-----|:-----:|\n| a | `x` |"
        let html = SyntaxHighlighter.highlight(md, format: .markdown)
        XCTAssertTrue(html.contains(#"<thead><tr><th>Key</th><th align="center">Value</th></tr></thead>"#), html)
        XCTAssertTrue(html.contains(#"<tr><td>a</td><td align="center"><code>x</code></td></tr>"#), html)
    }

    func testMarkdownFrontMatterIsNotRendered() {
        let html = SyntaxHighlighter.highlight("---\ntitle: Doc\n---\n# Real", format: .markdown)
        XCTAssertFalse(html.contains("title: Doc"))
        XCTAssertTrue(html.contains("<h1>Real</h1>"))
    }

    /// AppKit's HTML importer must turn the output into a real table and lists (issue #39).
    func testMarkdownTableAndListsSurviveHTMLImport() throws {
        let md = "| A | B |\n|---|---|\n| 1 | 2 |\n\n1. one\n2. two\n   - nested"
        let html = SyntaxHighlighter.highlight(md, format: .markdown)
        let attr = try XCTUnwrap(NSAttributedString(html: Data(html.utf8), documentAttributes: nil))
        var tableCells = 0
        var listDepths = Set<Int>()
        attr.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: attr.length)) { value, _, _ in
            guard let style = value as? NSParagraphStyle else { return }
            if style.textBlocks.contains(where: { $0 is NSTextTableBlock }) { tableCells += 1 }
            if !style.textLists.isEmpty { listDepths.insert(style.textLists.count) }
        }
        XCTAssertGreaterThanOrEqual(tableCells, 4, "each of the 4 cells should be an NSTextTableBlock")
        XCTAssertEqual(listDepths, [1, 2], "an ordered list with a nested list inside")
        XCTAssertTrue(attr.string.contains("1\tone"), "ordered items keep their numbers: \(attr.string)")
    }

    /// The importer sizes cells before bold and font scaling, so "Default" wrapped as "Defaul/t".
    func testFitTableColumnsGivesShortHeadersRoomAfterScaling() throws {
        let html = SyntaxHighlighter.highlight("| Key | Default |\n|---|---|\n| a | false |", format: .markdown)
        let imported = try XCTUnwrap(NSAttributedString(html: Data(html.utf8), documentAttributes: nil))
        let text = NSMutableAttributedString(attributedString: imported)
        AppearanceSettings.applyFontSettings(to: text, scale: 1.5, codeFamily: "Menlo")
        MarkdownRenderer.fitTableColumns(in: text, available: 800, layout: .fitContent)

        let header = (text.string as NSString).range(of: "Default")
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: header.location, effectiveRange: nil) as? NSParagraphStyle)
        let cell = try XCTUnwrap(style.textBlocks.last as? NSTextTableBlock)
        let font = try XCTUnwrap(text.attribute(.font, at: header.location, effectiveRange: nil) as? NSFont)
        let needed = ("Default" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertGreaterThanOrEqual(cell.value(for: .width), needed)
    }

    // MARK: - Column layout: Equal Widths

    func testEqualWidthsSplitsTheWindowEvenly() {
        XCTAssertEqual(
            MarkdownRenderer.columnWidths(minimum: [10, 50], natural: [20, 400], available: 300, layout: .equalWidths),
            [150, 150])
    }

    func testEqualWidthsNeverBreaksAWord() {
        XCTAssertEqual(
            MarkdownRenderer.columnWidths(minimum: [200, 10], natural: [200, 20], available: 200, layout: .equalWidths),
            [200, 100])
    }

    func testTableLayoutDefaultsToFitContent() {
        XCTAssertEqual(TableColumnLayout(rawValue: "nonsense") ?? .fitContent, .fitContent)
        XCTAssertEqual(TableColumnLayout.allCases.first, .fitContent)
    }

    // MARK: - Column layout: Fit Content (GitHub)
    //
    // These four describe `fitContentWidths`; three fail until it is written.

    func testFitContentKeepsNaturalWidthsWhenTheTableFits() {
        XCTAssertEqual(
            MarkdownRenderer.fitContentWidths(minimum: [30, 40], natural: [50, 100], available: 300),
            [50, 100], "a table that fits is not stretched to the window")
    }

    func testFitContentGivesLeftoverSpaceToTheColumnThatWantsIt() {
        // "Setting | long description": the short column keeps its width, the long one wraps.
        XCTAssertEqual(
            MarkdownRenderer.fitContentWidths(minimum: [60, 80], natural: [60, 1000], available: 400),
            [60, 340])
    }

    func testFitContentSharesLeftoverSpaceInProportion() {
        // 200pt left after the minimums; the columns want 100 and 300 more, so they get 50 and 150.
        XCTAssertEqual(
            MarkdownRenderer.fitContentWidths(minimum: [20, 20], natural: [120, 320], available: 240),
            [70, 170])
    }

    func testFitContentNeverGoesBelowTheMinimum() {
        XCTAssertEqual(
            MarkdownRenderer.fitContentWidths(minimum: [300, 300], natural: [400, 400], available: 400),
            [300, 300], "too narrow for even the widest words: overflow rather than break words")
    }

    // MARK: - GitHub alerts

    func testAlertRendersAsTitledBox() {
        let html = MarkdownRenderer.render("> [!NOTE]\n> Useful **info**.\n>\n> Second paragraph.")
        XCTAssertTrue(html.hasPrefix(#"<table class="alert alert-note"><tr><td><p class="alert-title">ⓘ Note</p>"#), html)
        XCTAssertTrue(html.contains("<p>Useful <strong>info</strong>.</p>\n<p>Second paragraph.</p>"), html)
        XCTAssertFalse(html.contains("[!NOTE]"))
        XCTAssertFalse(html.contains("<blockquote>"))
    }

    func testEveryAlertKindAnyCase() {
        for kind in MarkdownRenderer.AlertKind.allCases {
            let html = MarkdownRenderer.render("> [!\(kind.rawValue.uppercased())]\n> text")
            XCTAssertTrue(html.contains("alert-\(kind.rawValue)"), kind.rawValue)
            XCTAssertTrue(html.contains(kind.title), kind.rawValue)
        }
        XCTAssertTrue(MarkdownRenderer.render("> [!warning]\n> text").contains("alert-warning"))
    }

    func testNotAnAlert() {
        // Unknown kind, text on the marker line, and an alert nested in a list stay block quotes.
        for source in ["> [!FOO]\n> text", "> [!NOTE] text on the same line", "- item\n\n  > [!NOTE]\n  > text"] {
            let html = MarkdownRenderer.render(source)
            XCTAssertTrue(html.contains("<blockquote>"), source)
            XCTAssertFalse(html.contains("alert"), source)
        }
    }

    func testAlertStylesheetUsesGitHubColours() {
        let html = SyntaxHighlighter.highlight("> [!TIP]\n> x", format: .markdown, darkMode: true)
        XCTAssertTrue(html.contains("table.alert-tip td { border-left: 4px solid #3fb950; }"))
    }

    /// After import, an alert spans the window whatever the column layout.
    func testAlertSpansTheWindowAfterImport() throws {
        let html = SyntaxHighlighter.highlight("> [!CAUTION]\n> Short.", format: .markdown)
        let imported = try XCTUnwrap(NSAttributedString(html: Data(html.utf8), documentAttributes: nil))
        let text = NSMutableAttributedString(attributedString: imported)
        MarkdownRenderer.fitTableColumns(in: text, available: 600, layout: .fitContent)

        let at = (text.string as NSString).range(of: "Short.").location
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)
        let cell = try XCTUnwrap(style.textBlocks.last as? NSTextTableBlock)
        XCTAssertGreaterThan(cell.width(for: .border, edge: .minX), 0, "the coloured bar survives import")
        XCTAssertGreaterThan(cell.value(for: .width), 500, "not shrunk to the width of \"Short.\"")
    }
}
