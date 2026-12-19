import XCTest
@testable import Pique

final class HTMLTests: XCTestCase {

    // MARK: - escapeHTML

    func testEscapeHTMLScriptTag() {
        XCTAssertEqual(SyntaxHighlighter.escapeHTML("<script>"), "&lt;script&gt;")
    }

    func testEscapeHTMLAllSpecialChars() {
        XCTAssertEqual(
            SyntaxHighlighter.escapeHTML("<div class=\"test\">&value</div>"),
            "&lt;div class=&quot;test&quot;&gt;&amp;value&lt;/div&gt;"
        )
    }

    func testEscapeHTMLPlainText() {
        let plain = "Hello World 123"
        XCTAssertEqual(SyntaxHighlighter.escapeHTML(plain), plain)
    }

    func testEscapeHTMLEmptyString() {
        XCTAssertEqual(SyntaxHighlighter.escapeHTML(""), "")
    }

    // MARK: - Markdown inlines

    private func md(_ source: String) -> String { MarkdownRenderer.render(source) }

    func testMarkdownInlineFormatting() {
        XCTAssertEqual(
            md("**bold** and *italic* and `code` and ~~gone~~"),
            "<p><strong>bold</strong> and <em>italic</em> and <code>code</code> and <del>gone</del></p>\n")
        XCTAssertEqual(md("__bold__ _italic_"), "<p><strong>bold</strong> <em>italic</em></p>\n")
    }

    func testMarkdownLink() {
        XCTAssertEqual(md("[text](https://example.com)"), "<p><a href=\"https://example.com\">text</a></p>\n")
    }

    func testMarkdownEscapesTextAndAttributes() {
        XCTAssertEqual(md("5 < 6 & 7 > 3"), "<p>5 &lt; 6 &amp; 7 &gt; 3</p>\n")
        XCTAssertEqual(md("&lt;y&gt;"), "<p>&lt;y&gt;</p>\n", "a source entity must not turn into a tag")
        XCTAssertEqual(md("`<b>`"), "<p><code>&lt;b&gt;</code></p>\n")
        XCTAssertTrue(md(#"[l](<a"onclick=x>)"#).contains(#"href="a&quot;onclick=x""#))
    }

    func testMarkdownDropsScriptURLs() {
        XCTAssertEqual(md("[x](javascript:alert(1))"), "<p>x</p>\n")
        XCTAssertEqual(MarkdownRenderer.sanitize(#"<a href="javascript:x">y</a>"#), "<a>y</a>")
    }

    func testMarkdownImageBecomesAltText() {
        XCTAssertEqual(md("![Build status](https://x/badge.svg)"), "<p><span class=\"img\">Build status</span></p>\n")
        XCTAssertEqual(md("![](x.png)"), "<p></p>\n")
    }

    // MARK: - Markdown raw HTML allowlist

    func testSanitizeKeepsAllowedTagsWithAllowedAttributes() {
        XCTAssertEqual(
            MarkdownRenderer.sanitize(#"<p align="center" style="color:red" onclick='x()'>Hi</p>"#),
            #"<p align="center">Hi</p>"#)
        XCTAssertEqual(MarkdownRenderer.sanitize("<B>bold</B><br/>"), "<b>bold</b><br>")
    }

    func testSanitizeEscapesOtherTags() {
        XCTAssertEqual(
            MarkdownRenderer.sanitize("<script>alert(1)</script>"),
            "&lt;script&gt;alert(1)&lt;/script&gt;")
        XCTAssertEqual(MarkdownRenderer.sanitize(#"<iframe src="x">"#), "&lt;iframe src=&quot;x&quot;&gt;")
    }

    func testSanitizeImageCommentAndStrayBracket() {
        XCTAssertEqual(MarkdownRenderer.sanitize(#"<img src="a.png" alt="Logo">"#), "<span class=\"img\">Logo</span>")
        XCTAssertEqual(MarkdownRenderer.sanitize("a<!-- hidden -->b"), "ab")
        XCTAssertEqual(MarkdownRenderer.sanitize("1 < 2 &amp; 3"), "1 &lt; 2 &amp; 3")
    }

    func testRawHTMLInMarkdownIsSanitized() {
        XCTAssertEqual(md("a <kbd>⌘</kbd> <marquee>b</marquee>"),
                       "<p>a <kbd>⌘</kbd> &lt;marquee&gt;b&lt;/marquee&gt;</p>\n")
    }

    // MARK: - Markdown front matter

    func testFrontMatterIsStripped() {
        XCTAssertEqual(MarkdownRenderer.stripFrontMatter("---\ntitle: x\n---\n# Hi"), "# Hi")
        XCTAssertEqual(MarkdownRenderer.stripFrontMatter("---\ntitle: x\n...\nbody"), "body")
    }

    func testLeadingRuleIsNotFrontMatter() {
        let source = "---\n\nText\n\n---\nmore"
        XCTAssertEqual(MarkdownRenderer.stripFrontMatter(source), source)
        XCTAssertEqual(MarkdownRenderer.stripFrontMatter("---\ntitle: never closed"), "---\ntitle: never closed")
    }
}
