import SwiftUI

/// Markdown shown formatted: headings, lists, quotes, code blocks, tables and rules, with bold, italics,
/// code and links inside the lines. Drawn by the app: no web view, nothing loaded from the network.
struct MarkdownView: View {
    let source: String

    var body: some View {
        let blocks = MarkdownBlock.parse(source)
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                view(b)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
    }

    @ViewBuilder
    private func view(_ b: MarkdownBlock) -> some View {
        switch b {
        case .heading(let level, let text):
            inline(text)
                .font(.system(size: [26, 21, 17, 15, 14, 13][min(level, 6) - 1], weight: level <= 2 ? .bold : .semibold))
                .foregroundColor(HushTheme.text)
                .padding(.top, level <= 2 ? 10 : 4)
            if level <= 2 {
                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            }
        case .paragraph(let text):
            inline(text).font(.system(size: 13.5)).foregroundColor(HushTheme.text).lineSpacing(3)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(it.marker)
                            .font(.system(size: 13.5, weight: it.ordered ? .medium : .bold))
                            .foregroundColor(it.ordered ? HushTheme.secondary : HushTheme.accent)
                            .frame(minWidth: 14, alignment: .trailing)
                        inline(it.text).font(.system(size: 13.5)).foregroundColor(HushTheme.text).lineSpacing(3)
                    }
                    .padding(.leading, CGFloat(it.depth) * 18)
                }
            }
        case .quote(let text):
            HStack(spacing: 10) {
                Rectangle().fill(HushTheme.accent.opacity(0.6)).frame(width: 3)
                inline(text).font(.system(size: 13.5)).foregroundColor(HushTheme.secondary).lineSpacing(3)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(HushTheme.text)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
        case .table(let rows):
            table(rows)
        case .rule:
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.vertical, 6)
        }
    }

    private func table(_ rows: [[String]]) -> some View {
        let cols = rows.map(\.count).max() ?? 0
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                GridRow {
                    ForEach(0..<cols, id: \.self) { c in
                        inline(c < row.count ? row[c] : "")
                            .font(.system(size: 12.5, weight: r == 0 ? .semibold : .regular))
                            .foregroundColor(r == 0 ? HushTheme.text : HushTheme.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(r == 0 ? Color.white.opacity(0.05) : Color.clear)
                    }
                }
                if r < rows.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).gridCellColumns(cols)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// Bold, italics, `code`, ~~strike~~ and links inside a line.
    private func inline(_ s: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        guard var a = try? AttributedString(markdown: s, options: opts) else { return Text(s) }
        for run in a.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                a[run.range].font = .system(size: 12, design: .monospaced)
                a[run.range].backgroundColor = Color.white.opacity(0.08)
            }
            if run.link != nil {
                a[run.range].foregroundColor = HushTheme.accent
                a[run.range].underlineStyle = .single
            }
        }
        return Text(a)
    }
}

/// One block of a Markdown document.
enum MarkdownBlock {
    struct ListItem {
        let marker: String
        let ordered: Bool
        let depth: Int
        let text: String
    }

    case heading(Int, String)
    case paragraph(String)
    case list([ListItem])
    case quote(String)
    case code(String)
    case table([[String]])
    case rule

    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [MarkdownBlock] = []
        var i = 0

        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        func isRule(_ t: String) -> Bool {
            let c = t.replacingOccurrences(of: " ", with: "")
            return c.count >= 3 && (Set(c) == ["-"] || Set(c) == ["*"] || Set(c) == ["_"])
        }
        func listItem(_ line: String) -> ListItem? {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let t = trimmed(line)
            for b in ["- ", "* ", "+ "] where t.hasPrefix(b) {
                var text = String(t.dropFirst(2))
                var marker = "•"
                if text.hasPrefix("[ ] ") { marker = "☐"; text = String(text.dropFirst(4)) }
                if text.lowercased().hasPrefix("[x] ") { marker = "☑"; text = String(text.dropFirst(4)) }
                return ListItem(marker: marker, ordered: false, depth: indent / 2, text: text)
            }
            if let dot = t.firstIndex(where: { $0 == "." || $0 == ")" }), t[..<dot].allSatisfy(\.isNumber), !t[..<dot].isEmpty,
               t[t.index(after: dot)...].hasPrefix(" ") {
                return ListItem(marker: String(t[...dot]), ordered: true, depth: indent / 2, text: trimmed(String(t[t.index(after: dot)...])))
            }
            return nil
        }
        func cells(_ line: String) -> [String] {
            var t = trimmed(line)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|") { t.removeLast() }
            return t.components(separatedBy: "|").map(trimmed)
        }
        func isTableSeparator(_ line: String) -> Bool {
            let c = cells(line)
            return !c.isEmpty && c.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }
        }

        while i < lines.count {
            let line = lines[i]
            let t = trimmed(line)
            if t.isEmpty { i += 1; continue }

            // fenced code
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                let fence = String(t.prefix(3))
                var body: [String] = []
                i += 1
                while i < lines.count, !trimmed(lines[i]).hasPrefix(fence) {
                    body.append(lines[i])
                    i += 1
                }
                i += 1
                out.append(.code(body.joined(separator: "\n")))
                continue
            }
            // heading
            if t.hasPrefix("#") {
                let level = t.prefix { $0 == "#" }.count
                if level <= 6, t.dropFirst(level).first == " " {
                    out.append(.heading(level, trimmed(String(t.dropFirst(level)).trimmingCharacters(in: CharacterSet(charactersIn: "#")))))
                    i += 1
                    continue
                }
            }
            if isRule(t) {
                out.append(.rule)
                i += 1
                continue
            }
            // table: a header line, then a separator line
            if t.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                var rows = [cells(line)]
                i += 2
                while i < lines.count, trimmed(lines[i]).contains("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                out.append(.table(rows))
                continue
            }
            if t.hasPrefix(">") {
                var body: [String] = []
                while i < lines.count, trimmed(lines[i]).hasPrefix(">") {
                    body.append(trimmed(String(trimmed(lines[i]).dropFirst())))
                    i += 1
                }
                out.append(.quote(body.joined(separator: "\n")))
                continue
            }
            if listItem(line) != nil {
                var items: [ListItem] = []
                while i < lines.count {
                    if let it = listItem(lines[i]) {
                        items.append(it)
                    } else if !trimmed(lines[i]).isEmpty, lines[i].hasPrefix(" "), let last = items.popLast() {
                        // a wrapped line continues the item above
                        items.append(ListItem(marker: last.marker, ordered: last.ordered, depth: last.depth, text: last.text + " " + trimmed(lines[i])))
                    } else {
                        break
                    }
                    i += 1
                }
                out.append(.list(items))
                continue
            }
            // paragraph: until a blank line or another kind of block
            var body: [String] = []
            while i < lines.count {
                let l = trimmed(lines[i])
                if l.isEmpty || l.hasPrefix("#") || l.hasPrefix("```") || l.hasPrefix(">") || isRule(l) || listItem(lines[i]) != nil { break }
                if l.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) { break }
                body.append(l)
                i += 1
            }
            if body.isEmpty {
                out.append(.paragraph(t))
                i += 1
                continue
            }
            out.append(.paragraph(body.joined(separator: " ")))
        }
        return out
    }
}
