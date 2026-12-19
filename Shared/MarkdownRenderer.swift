import AppKit
import Markdown

/// Renders Markdown to an HTML fragment for the preview.
///
/// swift-markdown (Apple's wrapper around GitHub's cmark-gfm) does the parsing. The HTML
/// is written here rather than by the package's `HTMLFormatter`, which (as of 0.9.0)
/// writes text and attribute values without escaping them.
///
/// Raw HTML in the source is kept only for tags in `allowedTags`, rebuilt with just the
/// attributes in `allowedAttributes`; any other tag is shown as literal text. Images
/// become their alt text, since the sandboxed extension can't load them.
struct MarkdownRenderer: MarkupWalker {
    private(set) var html = ""

    static func render(_ source: String) -> String {
        let document = Document(parsing: stripFrontMatter(source), options: [.disableSmartOpts])
        var renderer = MarkdownRenderer()
        renderer.visit(document)
        return renderer.html
    }

    // MARK: - Raw HTML policy

    /// Tags that READMEs commonly use for layout and inline emphasis.
    static let allowedTags: Set<String> = [
        "a", "abbr", "b", "blockquote", "br", "code", "dd", "del", "details", "div", "dl", "dt",
        "em", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "i", "ins", "kbd", "li", "mark", "ol",
        "p", "pre", "s", "small", "span", "strong", "sub", "summary", "sup", "table", "tbody",
        "td", "tfoot", "th", "thead", "tr", "u", "ul",
    ]

    /// Attributes kept on allowed tags. Everything else (`style`, `on…`, `class`) is dropped.
    static let allowedAttributes: Set<String> = ["align", "colspan", "href", "rowspan", "title"]

    // MARK: - Blocks

    mutating func visitHeading(_ heading: Heading) {
        let level = min(max(heading.level, 1), 6)
        html += "<h\(level)>"
        descendInto(heading)
        html += "</h\(level)>\n"
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        // A list item's first paragraph is left unwrapped, so tight lists stay tight and a
        // task checkbox sits on the same line as its text.
        if paragraph.parent is ListItem, paragraph.indexInParent == 0 {
            descendInto(paragraph)
            return
        }
        html += "<p>"
        descendInto(paragraph)
        html += "</p>\n"
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) {
        if let (kind, markerCount) = Self.alertMarker(of: blockQuote),
           let first = blockQuote.child(at: 0) as? Paragraph {
            renderAlert(kind, blockQuote: blockQuote, firstParagraph: first, skipping: markerCount)
            return
        }
        html += "<blockquote>\n"
        descendInto(blockQuote)
        html += "</blockquote>\n"
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        var code = codeBlock.code
        if code.hasSuffix("\n") { code.removeLast() }
        html += "<pre><code>\(Self.escape(code))</code></pre>\n"
    }

    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) {
        html += "<hr>\n"
    }

    mutating func visitHTMLBlock(_ htmlBlock: HTMLBlock) {
        html += Self.sanitize(htmlBlock.rawHTML)
    }

    mutating func visitOrderedList(_ orderedList: OrderedList) {
        let start = orderedList.startIndex
        html += start == 1 ? "<ol>\n" : "<ol start=\"\(start)\">\n"
        descendInto(orderedList)
        html += "</ol>\n"
    }

    mutating func visitUnorderedList(_ unorderedList: UnorderedList) {
        html += "<ul>\n"
        descendInto(unorderedList)
        html += "</ul>\n"
    }

    mutating func visitListItem(_ listItem: ListItem) {
        html += "<li>"
        switch listItem.checkbox {
        case .checked: html += "☑ "
        case .unchecked: html += "☐ "
        case nil: break
        }
        descendInto(listItem)
        html += "</li>\n"
    }

    mutating func visitTable(_ table: Table) {
        html += "<table>\n"
        descendInto(table)
        html += "</table>\n"
    }

    mutating func visitTableHead(_ tableHead: Table.Head) {
        html += "<thead><tr>"
        descendInto(tableHead)
        html += "</tr></thead>\n"
    }

    mutating func visitTableBody(_ tableBody: Table.Body) {
        html += "<tbody>\n"
        descendInto(tableBody)
        html += "</tbody>\n"
    }

    mutating func visitTableRow(_ tableRow: Table.Row) {
        html += "<tr>"
        descendInto(tableRow)
        html += "</tr>\n"
    }

    mutating func visitTableCell(_ tableCell: Table.Cell) {
        // A cell covered by a neighbour's colspan or rowspan has a span of 0.
        guard tableCell.colspan > 0, tableCell.rowspan > 0 else { return }
        let tag = tableCell.parent is Table.Head ? "th" : "td"
        var attributes = ""
        if let alignment = Self.alignment(of: tableCell) {
            attributes += " align=\"\(alignment)\""
        }
        if tableCell.colspan > 1 { attributes += " colspan=\"\(tableCell.colspan)\"" }
        if tableCell.rowspan > 1 { attributes += " rowspan=\"\(tableCell.rowspan)\"" }
        html += "<\(tag)\(attributes)>"
        descendInto(tableCell)
        html += "</\(tag)>"
    }

    // MARK: - Inlines

    mutating func visitText(_ text: Text) {
        html += Self.escape(text.string)
    }

    mutating func visitInlineCode(_ inlineCode: InlineCode) {
        html += "<code>\(Self.escape(inlineCode.code))</code>"
    }

    mutating func visitEmphasis(_ emphasis: Emphasis) {
        html += "<em>"
        descendInto(emphasis)
        html += "</em>"
    }

    mutating func visitStrong(_ strong: Strong) {
        html += "<strong>"
        descendInto(strong)
        html += "</strong>"
    }

    mutating func visitStrikethrough(_ strikethrough: Strikethrough) {
        html += "<del>"
        descendInto(strikethrough)
        html += "</del>"
    }

    mutating func visitSoftBreak(_ softBreak: SoftBreak) {
        html += "\n"
    }

    mutating func visitLineBreak(_ lineBreak: LineBreak) {
        html += "<br>\n"
    }

    mutating func visitLink(_ link: Link) {
        guard let destination = link.destination, let href = Self.safeURL(destination) else {
            descendInto(link)
            return
        }
        html += "<a href=\"\(Self.escape(href))\">"
        descendInto(link)
        html += "</a>"
    }

    mutating func visitImage(_ image: Image) {
        html += Self.imagePlaceholder(alt: image.plainText)
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) {
        html += Self.sanitize(inlineHTML.rawHTML)
    }

    // MARK: - GitHub alerts

    /// GitHub's alert kinds (`> [!NOTE]` and so on). cmark-gfm doesn't know them: GitHub
    /// turns matching block quotes into alerts after parsing, and so does this renderer.
    enum AlertKind: String, CaseIterable {
        case note, tip, important, warning, caution

        var title: String { rawValue.capitalized }

        /// Text symbols standing in for GitHub's octicons; they take the alert's colour.
        var icon: String {
            switch self {
            case .note: return "\u{24D8}"               // ⓘ
            case .tip: return "\u{2726}"                // ✦
            case .important: return "\u{2756}"          // ❖
            case .warning: return "\u{26A0}\u{FE0E}"    // ⚠ (text style, not emoji)
            case .caution: return "\u{2298}"            // ⊘
            }
        }

        /// GitHub's alert colours.
        func color(dark: Bool) -> String {
            switch self {
            case .note: return dark ? "#4493f8" : "#0969da"
            case .tip: return dark ? "#3fb950" : "#1a7f37"
            case .important: return dark ? "#ab7df8" : "#8250df"
            case .warning: return dark ? "#d29922" : "#9a6700"
            case .caution: return dark ? "#f85149" : "#d1242f"
            }
        }
    }

    /// Finds an alert marker. As on GitHub, that's a top-level block quote whose first line
    /// is only `[!KIND]`, in any case. Returns the kind and how many inline nodes the marker
    /// line takes up, including the line break after it.
    static func alertMarker(of blockQuote: BlockQuote) -> (AlertKind, Int)? {
        guard blockQuote.parent is Document,
              let first = blockQuote.child(at: 0) as? Paragraph
        else { return nil }
        var marker = ""
        var count = 0
        for inline in first.inlineChildren {
            count += 1
            if inline is SoftBreak || inline is LineBreak { break }
            guard let text = inline as? Text else { return nil }
            marker += text.string
        }
        let trimmed = marker.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[!"), trimmed.hasSuffix("]"),
              let kind = AlertKind(rawValue: trimmed.dropFirst(2).dropLast().lowercased())
        else { return nil }
        return (kind, count)
    }

    /// An alert is drawn as a one-cell table: AppKit's HTML importer draws borders on table
    /// cells but ignores them on `blockquote` and `div`. `fitTableColumns` stretches it to
    /// the window, recognising it by its left-only border.
    private mutating func renderAlert(
        _ kind: AlertKind, blockQuote: BlockQuote, firstParagraph: Paragraph, skipping markerCount: Int
    ) {
        html += "<table class=\"alert alert-\(kind.rawValue)\"><tr><td>"
        html += "<p class=\"alert-title\">\(kind.icon) \(kind.title)</p>\n"
        let rest = Array(firstParagraph.inlineChildren.dropFirst(markerCount))
        if !rest.isEmpty {
            html += "<p>"
            for inline in rest { visit(inline) }
            html += "</p>\n"
        }
        for block in blockQuote.children.dropFirst() { visit(block) }
        html += "</td></tr></table>\n"
    }

    /// Stylesheet rules for alerts, in GitHub's colours.
    static func alertCSS(dark: Bool) -> String {
        var css = """
            table.alert { border-collapse: collapse; margin: 8px 0; }
            table.alert td { border: none; padding: 2px 14px; }
            .alert-title { font-weight: 600; margin: 0 0 4px 0; }

            """
        for kind in AlertKind.allCases {
            let color = kind.color(dark: dark)
            css += "table.alert-\(kind.rawValue) td { border-left: 4px solid \(color); }\n"
            css += ".alert-\(kind.rawValue) .alert-title { color: \(color); }\n"
        }
        return css
    }

    // MARK: - Helpers

    static func escape(_ text: String) -> String {
        SyntaxHighlighter.escapeHTML(text)
    }

    private static func imagePlaceholder(alt: String) -> String {
        alt.isEmpty ? "" : "<span class=\"img\">\(escape(alt))</span>"
    }

    private static func alignment(of cell: Table.Cell) -> String? {
        var ancestor = cell.parent
        while let markup = ancestor, !(markup is Table) { ancestor = markup.parent }
        guard let table = ancestor as? Table,
              cell.indexInParent < table.columnAlignments.count,
              let alignment = table.columnAlignments[cell.indexInParent]
        else { return nil }
        switch alignment {
        case .left: return "left"
        case .center: return "center"
        case .right: return "right"
        }
    }

    /// URL schemes a link may use. Relative links (no scheme) are always allowed.
    static let allowedURLSchemes: Set<String> = ["http", "https", "mailto"]

    /// Returns the URL if it is relative or uses an allowed scheme, otherwise nil.
    /// Like a browser, it ignores ASCII control characters and spaces when reading the
    /// scheme, so `java\tscript:` counts as `javascript:`. Pass raw HTML attribute values
    /// through `decodeCharacterReferences` first.
    static func safeURL(_ url: String) -> String? {
        let scalars = url.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F }
        let cleaned = String(String.UnicodeScalarView(scalars))
        guard let colon = cleaned.firstIndex(of: ":") else { return url }
        let scheme = cleaned[..<colon]
        // A ":" after a path, query or fragment character doesn't end a scheme: "a/b:c" is relative.
        if scheme.contains(where: { "/?#".contains($0) }) { return url }
        return allowedURLSchemes.contains(scheme.lowercased()) ? url : nil
    }

    /// Decodes the character references in a raw HTML attribute value (`&#106;`, `&#x6A;`,
    /// `&colon;` …), so a value is checked as AppKit will read it. Unknown named references
    /// are left as they are; they are escaped on output, so AppKit shows them literally.
    static func decodeCharacterReferences(_ value: String) -> String {
        guard value.contains("&") else { return value }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
            "colon": ":", "Tab": "\t", "NewLine": "\n",
        ]
        let reference = try! Regex(#"&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z]{2,8});?"#)
        return value.replacing(reference) { match -> String in
            let whole = String(match.output[0].substring ?? "")
            guard let body = match.output[1].substring else { return whole }
            if body.hasPrefix("#") {
                let isHex = body.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                let digits = body.dropFirst(isHex ? 2 : 1)
                let scalar = UInt32(digits, radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init)
                return String(Character(scalar ?? "\u{FFFD}"))
            }
            return named[String(body)] ?? whole
        }
    }

    /// Removes a leading YAML front matter block (`---` … `---` or `...`), as used by
    /// Jekyll, Hugo and many docs tools. The first line inside must look like YAML
    /// (`key:`), so a document that merely opens with a horizontal rule keeps it.
    static func stripFrontMatter(_ source: String) -> String {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        func trimmed(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.count > 2, trimmed(0) == "---", trimmed(1).contains(":") else { return source }
        for i in 2..<lines.count where trimmed(i) == "---" || trimmed(i) == "..." {
            return lines[(i + 1)...].joined(separator: "\n")
        }
        return source
    }

    // MARK: - Raw HTML sanitizer

    /// Rewrites a raw HTML fragment so only allowed tags and attributes survive as markup.
    /// Comments are dropped, `<img>` becomes its alt text, and every other tag is escaped.
    static func sanitize(_ raw: String) -> String {
        let tagPattern = try! Regex(#"<(/?)([A-Za-z][A-Za-z0-9-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#)
        var output = ""
        var rest = raw[...]
        while let open = rest.firstIndex(of: "<") {
            output += escapeTextOutsideTags(rest[..<open])
            let tail = rest[open...]
            if tail.hasPrefix("<!--") {
                rest = tail.range(of: "-->").map { tail[$0.upperBound...] } ?? ""
                continue
            }
            guard let match = tail.prefixMatch(of: tagPattern),
                  let slash = match.output[1].substring,
                  let name = match.output[2].substring,
                  let attributes = match.output[3].substring
            else {
                output += "&lt;"
                rest = tail.dropFirst()
                continue
            }
            output += rebuildTag(
                source: tail[match.range], closing: !slash.isEmpty,
                name: name.lowercased(), attributes: attributes)
            rest = tail[match.range.upperBound...]
        }
        return output + escapeTextOutsideTags(rest)
    }

    private static func rebuildTag(
        source: Substring, closing: Bool, name: String, attributes: Substring
    ) -> String {
        if name == "img" {
            return closing ? "" : imagePlaceholder(alt: attributeValues(attributes)["alt"] ?? "")
        }
        guard allowedTags.contains(name) else { return escape(String(source)) }
        if closing { return "</\(name)>" }
        var kept = ""
        for (key, value) in attributeValues(attributes).sorted(by: { $0.key < $1.key })
        where allowedAttributes.contains(key) {
            if key == "href", safeURL(value) == nil { continue }
            kept += " \(key)=\"\(escape(value))\""
        }
        return "<\(name)\(kept)>"
    }

    private static func attributeValues(_ attributes: Substring) -> [String: String] {
        let pattern = try! Regex(
            #"([A-Za-z_:][-A-Za-z0-9_:.]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#)
        var values: [String: String] = [:]
        for match in attributes.matches(of: pattern) {
            guard let key = match.output[1].substring?.lowercased() else { continue }
            let value = match.output[2].substring ?? match.output[3].substring
                ?? match.output[4].substring ?? ""
            values[key] = decodeCharacterReferences(String(value))
        }
        return values
    }

    /// Text between tags in raw HTML keeps its entities (`&amp;`), but a stray `<` or `>`
    /// can't be allowed to start markup.
    private static func escapeTextOutsideTags(_ text: Substring) -> String {
        text.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - Table column sizing

extension MarkdownRenderer {
    /// Sets the column widths of every table in text imported from `render`'s HTML.
    ///
    /// AppKit's HTML importer gives each table cell a fixed width in points, measured
    /// before bold is applied and before `applyFontSettings` scales the text, so header
    /// cells and scaled-up text wrap mid-word. Call this after any font changes, with
    /// the width the text view has for its text.
    static func fitTableColumns(
        in text: NSMutableAttributedString, available: CGFloat, layout: TableColumnLayout
    ) {
        var tables: [ObjectIdentifier: TableMeasurements] = [:]
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let cell = (value as? NSParagraphStyle)?.textBlocks.last as? NSTextTableBlock,
                  cell.columnSpan == 1
            else { return }
            let key = ObjectIdentifier(cell.table)
            var table = tables[key] ?? TableMeasurements(columns: cell.table.numberOfColumns)
            table.add(cell, content: text.attributedSubstring(from: range))
            tables[key] = table
        }
        for table in tables.values {
            let room = max(0, available - table.chrome.reduce(0, +))
            // An alert (see `renderAlert`) is the only table whose cells have a left border
            // and no right one. Like a block quote, it spans the window.
            let isAlert = table.cells.allSatisfy {
                $0.width(for: .border, edge: .minX) > 0 && $0.width(for: .border, edge: .maxX) == 0
            }
            let widths = isAlert ? [room] : columnWidths(
                minimum: table.minimum, natural: table.natural, available: room, layout: layout)
            for cell in table.cells where cell.startingColumn < widths.count {
                cell.setValue(widths[cell.startingColumn], type: .absoluteValueType, for: .width)
            }
        }
    }

    /// Picks each column's content width, in points.
    /// - Parameters:
    ///   - minimum: per column, the widest single word, i.e. the narrowest it can be without
    ///     breaking a word.
    ///   - natural: per column, the widest cell when nothing wraps.
    ///   - available: the width the columns' contents can share (padding and borders are
    ///     already taken off).
    static func columnWidths(
        minimum: [CGFloat], natural: [CGFloat], available: CGFloat, layout: TableColumnLayout
    ) -> [CGFloat] {
        switch layout {
        case .fitContent:
            return fitContentWidths(minimum: minimum, natural: natural, available: available)
        case .equalWidths:
            let share = available / CGFloat(max(natural.count, 1))
            return minimum.map { max($0, share) }
        }
    }

    /// GitHub-style widths, after the browser's automatic table layout: a table whose
    /// columns fit gets each column's natural width; otherwise every column starts at its
    /// minimum and the space left over goes to the columns that want more, in proportion
    /// to how much more each wants. No column goes below its minimum, even if the table
    /// then overflows the window.
    static func fitContentWidths(minimum: [CGFloat], natural: [CGFloat], available: CGFloat) -> [CGFloat] {
        guard natural.reduce(0, +) > available else { return natural }
        let leftover = available - minimum.reduce(0, +)
        let wants = zip(natural, minimum).map { max(0, $0 - $1) }
        let totalWant = wants.reduce(0, +)
        guard leftover > 0, totalWant > 0 else { return minimum }
        return zip(minimum, wants).map { $0 + leftover * $1 / totalWant }
    }

    /// What one table's cells need, column by column.
    private struct TableMeasurements {
        var minimum: [CGFloat]
        var natural: [CGFloat]
        /// Padding, borders and margins around each column's content.
        var chrome: [CGFloat]
        var cells: [NSTextTableBlock] = []

        init(columns: Int) {
            minimum = Array(repeating: 0, count: columns)
            natural = minimum
            chrome = minimum
        }

        mutating func add(_ cell: NSTextTableBlock, content: NSAttributedString) {
            let column = cell.startingColumn
            guard column < natural.count else { return }
            minimum[column] = max(minimum[column], MarkdownRenderer.widestWord(in: content))
            natural[column] = max(natural[column], MarkdownRenderer.singleLineWidth(of: content))
            let layers: [NSTextBlock.Layer] = [.padding, .border, .margin]
            let edges: [NSRectEdge] = [.minX, .maxX]
            let around = layers.flatMap { layer in edges.map { cell.width(for: layer, edge: $0) } }
            chrome[column] = max(chrome[column], around.reduce(0, +))
            cells.append(cell)
        }
    }

    /// The width a cell's text needs when nothing wraps (its widest line).
    fileprivate static func singleLineWidth(of cell: NSAttributedString) -> CGFloat {
        let plain = NSMutableAttributedString(attributedString: cell)
        plain.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: plain.length))
        let bounds = plain.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(bounds.width) + 1
    }

    /// The width of a cell's widest run of non-space text, which can't be wrapped.
    fileprivate static func widestWord(in cell: NSAttributedString) -> CGFloat {
        var widest: CGFloat = 0
        let string = cell.string as NSString
        var start: Int?
        for index in 0...string.length {
            let isSpace = index == string.length
                || CharacterSet.whitespacesAndNewlines.contains(Unicode.Scalar(string.character(at: index)) ?? "x")
            if isSpace, let wordStart = start {
                let word = cell.attributedSubstring(from: NSRange(location: wordStart, length: index - wordStart))
                widest = max(widest, singleLineWidth(of: word))
                start = nil
            } else if !isSpace, start == nil {
                start = index
            }
        }
        return widest
    }
}
