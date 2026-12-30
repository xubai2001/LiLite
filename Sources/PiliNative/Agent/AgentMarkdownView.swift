import SwiftUI
import UIKit

/// Full block + inline Markdown renderer for `AgentChatView` (supports headings, paragraphs,
/// bold/italic/strikethrough/inline code/links, unordered/ordered/task lists with nesting,
/// blockquotes, fenced code blocks with language badge + copy button, tables, and dividers).
///
/// Anti-flicker streaming architecture:
/// - Each parsed block conforms to `Equatable` and renders via `EquatableView`, so completed
///   earlier blocks never re-diff or re-layout as new tokens stream onto the last block.
/// - All non-tail blocks use the inline `AttributedString` cache even while streaming.
/// - The live tail line auto-closes dangling inline markers (`**`, `` ` ``, `~~`) for display
///   and disables implicit SwiftUI animations so streaming stays rock-steady with zero flashing.
struct AgentMarkdownView: View {
  let text: String
  var cacheKey: String? = nil
  var streaming: Bool = false

  private var blocks: [AgentMarkdownBlock] {
    let input = streaming ? AgentMarkdownParser.stabilizeStreamingTail(text) : text
    return AgentMarkdownParser.parse(input, cacheKey: streaming ? nil : cacheKey)
  }

  var body: some View {
    let rendered = blocks
    let lastIndex = rendered.count - 1
    VStack(alignment: .leading, spacing: 9) {
      ForEach(Array(rendered.enumerated()), id: \.offset) { idx, block in
        EquatableView(content: AgentMarkdownBlockRow(
          block: block,
          cacheInline: !streaming || idx < lastIndex
        ))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .transaction { tx in
      if streaming { tx.animation = nil }
    }
  }
}

private struct AgentMarkdownBlockRow: View, Equatable {
  let block: AgentMarkdownBlock
  let cacheInline: Bool

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.block == rhs.block && lhs.cacheInline == rhs.cacheInline
  }

  var body: some View {
    switch block {
    case .heading(let level, let content):
      inlineText(content, font: headingFont(level), weight: .semibold)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, level <= 2 ? 4 : 2)

    case .paragraph(let content):
      inlineText(content, font: .subheadline)
        .foregroundStyle(.primary)
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)

    case .codeBlock(let language, let code):
      AgentCodeBlockView(language: language, code: code)

    case .quote(let lines):
      HStack(alignment: .top, spacing: 9) {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
          .fill(Color.accentColor.opacity(0.6))
          .frame(width: 3)
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            inlineText(line, font: .subheadline)
              .foregroundStyle(.secondary)
              .lineSpacing(2)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, 6)
      .padding(.horizontal, 10)
      .background(
        Color(uiColor: .tertiarySystemFill).opacity(0.55),
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )

    case .list(let items):
      VStack(alignment: .leading, spacing: 5) {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
          HStack(alignment: .firstTextBaseline, spacing: 7) {
            listMarker(item.marker)
            inlineText(item.text, font: .subheadline)
              .foregroundStyle(.primary)
              .lineSpacing(2.5)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .padding(.leading, CGFloat(min(item.indent, 4)) * 14)
        }
      }

    case .table(let headers, let alignments, let rows):
      AgentMarkdownTableView(headers: headers, alignments: alignments, rows: rows, cacheInline: cacheInline)

    case .divider:
      Divider()
        .padding(.vertical, 2)
    }
  }

  private func headingFont(_ level: Int) -> Font {
    switch level {
    case 1: return .title3.weight(.bold)
    case 2: return .headline.weight(.bold)
    case 3: return .subheadline.weight(.bold)
    default: return .subheadline.weight(.semibold)
    }
  }

  @ViewBuilder private func listMarker(_ marker: AgentMarkdownListItem.Marker) -> some View {
    switch marker {
    case .bullet:
      Text("•")
        .font(.subheadline.weight(.bold))
        .foregroundStyle(Color.accentColor)
        .frame(width: 14, alignment: .center)
    case .ordered(let label):
      Text(label)
        .font(.subheadline.monospacedDigit().weight(.medium))
        .foregroundStyle(.secondary)
        .frame(minWidth: 18, alignment: .trailing)
    case .task(let checked):
      Image(systemName: checked ? "checkmark.square.fill" : "square")
        .font(.caption.weight(.semibold))
        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
        .frame(width: 16, alignment: .center)
    }
  }

  private func inlineText(_ raw: String, font: Font, weight: Font.Weight? = nil) -> Text {
    let styled = AgentMarkdownParser.inlineAttributed(raw, cache: cacheInline)
    var view = Text(styled).font(font)
    if let weight { view = view.fontWeight(weight) }
    return view
  }
}

// MARK: - Code Block View

private struct AgentCodeBlockView: View {
  let language: String?
  let code: String
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text((language?.isEmpty == false ? language! : "code").lowercased())
          .font(.caption2.monospaced().weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        Button {
          TouchFeedback.light()
          UIPasteboard.general.string = code
          copied = true
          AppToast.show("已复制代码")
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
            Text(copied ? "已复制" : "复制")
          }
          .font(.caption2.weight(.medium))
          .foregroundStyle(copied ? Color.green : Color.secondary)
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Color(uiColor: .tertiarySystemFill))

      ScrollView(.horizontal, showsIndicators: false) {
        Text(verbatim: code)
          .font(.system(size: 12.5, design: .monospaced))
          .foregroundStyle(.primary)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .background(Color(uiColor: .tertiarySystemGroupedBackground))
    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 11, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
    )
  }
}

// MARK: - Table View

private struct AgentMarkdownTableView: View {
  let headers: [String]
  let alignments: [AgentMarkdownTableAlignment]
  let rows: [[String]]
  let cacheInline: Bool

  private var columnCount: Int {
    max(headers.count, rows.map(\.count).max() ?? 0)
  }

  private func alignment(for index: Int) -> Alignment {
    let h = index < alignments.count ? alignments[index] : .leading
    switch h {
    case .center: return .center
    case .trailing: return .trailing
    case .leading: return .leading
    }
  }

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
        GridRow {
          ForEach(0..<columnCount, id: \.self) { col in
            let cell = col < headers.count ? headers[col] : ""
            Text(AgentMarkdownParser.inlineAttributed(cell, cache: cacheInline))
              .font(.caption.weight(.semibold))
              .foregroundStyle(.primary)
              .multilineTextAlignment(textAlignment(for: col))
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .frame(maxWidth: .infinity, alignment: alignment(for: col))
              .background(Color(uiColor: .tertiarySystemFill))
          }
        }
        ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
          Divider()
          GridRow {
            ForEach(0..<columnCount, id: \.self) { col in
              let cell = col < row.count ? row[col] : ""
              Text(AgentMarkdownParser.inlineAttributed(cell, cache: cacheInline))
                .font(.caption)
                .foregroundStyle(.primary)
                .multilineTextAlignment(textAlignment(for: col))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: alignment(for: col))
                .background(
                  rowIndex.isMultiple(of: 2)
                    ? Color.clear
                    : Color(uiColor: .tertiarySystemFill).opacity(0.35)
                )
            }
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(Color.primary.opacity(0.1), lineWidth: 0.75)
      )
    }
  }

  private func textAlignment(for index: Int) -> TextAlignment {
    let h = index < alignments.count ? alignments[index] : .leading
    switch h {
    case .center: return .center
    case .trailing: return .trailing
    case .leading: return .leading
    }
  }
}

// MARK: - Block Model & Parser

enum AgentMarkdownTableAlignment: Equatable {
  case leading, center, trailing
}

struct AgentMarkdownListItem: Equatable {
  enum Marker: Equatable {
    case bullet
    case ordered(String)
    case task(Bool)
  }
  let indent: Int
  let marker: Marker
  let text: String
}

enum AgentMarkdownBlock: Equatable {
  case heading(level: Int, text: String)
  case paragraph(String)
  case codeBlock(language: String?, code: String)
  case quote([String])
  case list([AgentMarkdownListItem])
  case table(headers: [String], alignments: [AgentMarkdownTableAlignment], rows: [[String]])
  case divider
}

enum AgentMarkdownParser {
  private final class BlockBox: NSObject {
    let blocks: [AgentMarkdownBlock]
    init(_ blocks: [AgentMarkdownBlock]) { self.blocks = blocks }
  }
  private final class InlineBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
  }

  private static let blockCache: NSCache<NSString, BlockBox> = {
    let c = NSCache<NSString, BlockBox>()
    c.countLimit = 128
    return c
  }()

  private static let inlineCache: NSCache<NSString, InlineBox> = {
    let c = NSCache<NSString, InlineBox>()
    c.countLimit = 768
    return c
  }()

  /// Stabilizes the live streaming tail so partially received tokens (`**加粗`, `` `code ``,
  /// dangling `#` or `-`) don't flash between raw syntax and formatted text on every chunk.
  static func stabilizeStreamingTail(_ raw: String) -> String {
    guard !raw.isEmpty else { return raw }
    // If inside an unclosed fenced code block, leave the code verbatim without touching markers.
    let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
    var inFence = false
    var fenceChar: Character = "`"
    var fenceLen = 3
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if !inFence {
        if let open = parseFenceOpen(trimmed) {
          inFence = true
          fenceChar = open.char
          fenceLen = open.marker.count
        }
      } else {
        if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fenceChar }) {
          inFence = false
        }
      }
    }
    if inFence { return raw }

    guard var last = lines.last else { return raw }
    let trimmedLast = last.trimmingCharacters(in: .whitespaces)

    // Avoid flashing empty incomplete block markers at the very end of the stream.
    if trimmedLast == "#" || trimmedLast == "##" || trimmedLast == "###" || trimmedLast == "####"
      || trimmedLast == "-" || trimmedLast == "--" || trimmedLast == "*" || trimmedLast == ">"
    {
      if lines.count > 1 {
        return lines.dropLast().joined(separator: "\n")
      }
      return ""
    }

    // Auto-close unclosed inline code (`...`) on the active tail line.
    let backticks = last.filter { $0 == "`" }.count
    if backticks % 2 == 1 {
      if last.hasSuffix("`") {
        last.removeLast()
      } else {
        last.append("`")
      }
    } else {
      // Auto-close unclosed bold (`**...**`) on the active tail line.
      let boldCount = countOccurrences(of: "**", in: last)
      if boldCount % 2 == 1 {
        if last.hasSuffix("**") {
          last.removeLast(2)
        } else if last.hasSuffix("*") {
          last.append("*")
        } else {
          last.append("**")
        }
      }
      // Auto-close unclosed strikethrough (`~~...~~`) on the active tail line.
      let strikeCount = countOccurrences(of: "~~", in: last)
      if strikeCount % 2 == 1 {
        if last.hasSuffix("~~") {
          last.removeLast(2)
        } else {
          last.append("~~")
        }
      }
    }

    if lines.count == 1 { return last }
    return (lines.dropLast() + [last]).joined(separator: "\n")
  }

  private static func countOccurrences(of needle: String, in haystack: String) -> Int {
    guard !needle.isEmpty else { return 0 }
    var count = 0
    var start = haystack.startIndex
    while let range = haystack.range(of: needle, range: start..<haystack.endIndex) {
      count += 1
      start = range.upperBound
    }
    return count
  }

  static func parse(_ source: String, cacheKey: String?) -> [AgentMarkdownBlock] {
    let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    if let cacheKey {
      let key = "\(cacheKey)|\(normalized.count)|\(normalized.hashValue)" as NSString
      if let hit = blockCache.object(forKey: key) { return hit.blocks }
      let parsed = parseBlocks(normalized)
      blockCache.setObject(BlockBox(parsed), forKey: key)
      return parsed
    }
    return parseBlocks(normalized)
  }

  static func inlineAttributed(_ raw: String, cache: Bool) -> AttributedString {
    if cache {
      let key = "\(raw.count)|\(raw.hashValue)|\(raw.prefix(24))" as NSString
      if let hit = inlineCache.object(forKey: key) { return hit.value }
      let built = buildInline(raw)
      inlineCache.setObject(InlineBox(built), forKey: key)
      return built
    }
    return buildInline(raw)
  }

  private static func buildInline(_ raw: String) -> AttributedString {
    guard var attributed = try? AttributedString(
      markdown: raw,
      options: AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace
      )
    ) else {
      return AttributedString(raw)
    }
    // Style inline code spans (`...`) with monospaced font and a subtle chip background.
    for run in attributed.runs {
      if let intent = run.inlinePresentationIntent, intent.contains(.code) {
        attributed[run.range].font = .system(.footnote, design: .monospaced)
        attributed[run.range].backgroundColor = Color(uiColor: .tertiarySystemFill)
      }
      if run.link != nil {
        attributed[run.range].foregroundColor = .accentColor
      }
    }
    return attributed
  }

  private static func parseBlocks(_ text: String) -> [AgentMarkdownBlock] {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var blocks: [AgentMarkdownBlock] = []
    var index = 0

    while index < lines.count {
      let line = lines[index]
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      if trimmed.isEmpty {
        index += 1
        continue
      }

      // 1. Fenced code block (``` or ~~~)
      if let fence = parseFenceOpen(trimmed) {
        index += 1
        var codeLines: [String] = []
        while index < lines.count {
          let candidate = lines[index].trimmingCharacters(in: .whitespaces)
          if candidate.hasPrefix(fence.marker) && candidate.allSatisfy({ $0 == fence.char }) && candidate.count >= fence.marker.count {
            index += 1
            break
          }
          codeLines.append(lines[index])
          index += 1
        }
        blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
        continue
      }

      // 2. Horizontal rule (---, ***, ___)
      if isHorizontalRule(trimmed) {
        blocks.append(.divider)
        index += 1
        continue
      }

      // 3. ATX Heading (# ... ######)
      if let heading = parseHeading(trimmed) {
        blocks.append(.heading(level: heading.level, text: heading.text))
        index += 1
        continue
      }

      // 4. Table (header row + separator row)
      if index + 1 < lines.count,
         let alignments = parseTableSeparator(lines[index + 1]),
         line.contains("|")
      {
        let headers = splitTableRow(line)
        index += 2
        var rows: [[String]] = []
        while index < lines.count {
          let rowLine = lines[index]
          let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
          if rowTrimmed.isEmpty || !rowLine.contains("|") { break }
          rows.append(splitTableRow(rowLine))
          index += 1
        }
        blocks.append(.table(headers: headers, alignments: alignments, rows: rows))
        continue
      }

      // 5. Blockquote (> ...)
      if trimmed.hasPrefix(">") {
        var quoteLines: [String] = []
        while index < lines.count {
          let qTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
          guard qTrimmed.hasPrefix(">") else { break }
          var body = String(qTrimmed.dropFirst())
          if body.hasPrefix(" ") { body.removeFirst() }
          quoteLines.append(body)
          index += 1
        }
        blocks.append(.quote(quoteLines))
        continue
      }

      // 6. List items (-, *, +, •, 1., 1))
      if parseListItem(line) != nil {
        var items: [AgentMarkdownListItem] = []
        while index < lines.count {
          if let item = parseListItem(lines[index]) {
            items.append(item)
            index += 1
          } else {
            break
          }
        }
        blocks.append(.list(items))
        continue
      }

      // 7. Paragraph (consume consecutive non-structural lines)
      var paragraphLines: [String] = [line]
      index += 1
      while index < lines.count {
        let next = lines[index]
        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
        if nextTrimmed.isEmpty
          || parseFenceOpen(nextTrimmed) != nil
          || isHorizontalRule(nextTrimmed)
          || parseHeading(nextTrimmed) != nil
          || nextTrimmed.hasPrefix(">")
          || parseListItem(next) != nil
        {
          break
        }
        if index + 1 < lines.count, next.contains("|"), parseTableSeparator(lines[index + 1]) != nil {
          break
        }
        paragraphLines.append(next)
        index += 1
      }
      blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
    }

    return blocks
  }

  private static func parseFenceOpen(_ trimmed: String) -> (marker: String, char: Character, language: String?)? {
    guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
    var count = 0
    for ch in trimmed {
      if ch == first { count += 1 } else { break }
    }
    guard count >= 3 else { return nil }
    let rest = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
    if first == "`" && rest.contains("`") { return nil }
    let lang = rest.split(whereSeparator: \.isWhitespace).first.map(String.init)
    return (String(repeating: first, count: count), first, lang)
  }

  private static func isHorizontalRule(_ trimmed: String) -> Bool {
    let stripped = trimmed.filter { !$0.isWhitespace }
    guard stripped.count >= 3, let first = stripped.first else { return false }
    guard first == "-" || first == "*" || first == "_" else { return false }
    return stripped.allSatisfy { $0 == first }
  }

  private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
    var level = 0
    for ch in trimmed {
      if ch == "#" { level += 1 } else { break }
    }
    guard (1...6).contains(level) else { return nil }
    let after = trimmed.dropFirst(level)
    guard after.first == " " || after.first == "\t" else { return nil }
    let title = after.trimmingCharacters(in: .whitespaces)
    guard !title.isEmpty else { return nil }
    return (level, title)
  }

  private static func parseListItem(_ rawLine: String) -> AgentMarkdownListItem? {
    var leadingSpaces = 0
    for ch in rawLine {
      if ch == " " { leadingSpaces += 1 }
      else if ch == "\t" { leadingSpaces += 2 }
      else { break }
    }
    let indent = leadingSpaces / 2
    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

    if trimmed.count >= 6 {
      let prefix6 = String(trimmed.prefix(6))
      if prefix6 == "- [ ] " || prefix6 == "* [ ] " || prefix6 == "+ [ ] " {
        return AgentMarkdownListItem(indent: indent, marker: .task(false), text: String(trimmed.dropFirst(6)))
      }
      if prefix6 == "- [x] " || prefix6 == "- [X] " || prefix6 == "* [x] " || prefix6 == "* [X] " || prefix6 == "+ [x] " || prefix6 == "+ [X] " {
        return AgentMarkdownListItem(indent: indent, marker: .task(true), text: String(trimmed.dropFirst(6)))
      }
    }

    for bullet in ["- ", "* ", "+ ", "• "] {
      if trimmed.hasPrefix(bullet) {
        return AgentMarkdownListItem(indent: indent, marker: .bullet, text: String(trimmed.dropFirst(bullet.count)))
      }
    }

    var digits = ""
    var cursor = trimmed.startIndex
    while cursor < trimmed.endIndex, trimmed[cursor].isNumber, digits.count < 5 {
      digits.append(trimmed[cursor])
      cursor = trimmed.index(after: cursor)
    }
    if !digits.isEmpty, cursor < trimmed.endIndex {
      let punct = trimmed[cursor]
      if punct == "." || punct == ")" {
        let afterPunct = trimmed.index(after: cursor)
        if afterPunct < trimmed.endIndex, trimmed[afterPunct] == " " {
          let bodyStart = trimmed.index(after: afterPunct)
          return AgentMarkdownListItem(
            indent: indent,
            marker: .ordered("\(digits)."),
            text: String(trimmed[bodyStart...])
          )
        }
      }
    }

    return nil
  }

  private static func parseTableSeparator(_ line: String) -> [AgentMarkdownTableAlignment]? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard trimmed.contains("|"), trimmed.contains("-") else { return nil }
    let cells = splitTableRow(trimmed)
    guard !cells.isEmpty else { return nil }
    var alignments: [AgentMarkdownTableAlignment] = []
    for raw in cells {
      let cell = raw.trimmingCharacters(in: .whitespaces)
      guard cell.count >= 2 else { return nil }
      let leftColon = cell.hasPrefix(":")
      let rightColon = cell.hasSuffix(":")
      let core = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
      guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
      if leftColon && rightColon { alignments.append(.center) }
      else if rightColon { alignments.append(.trailing) }
      else { alignments.append(.leading) }
    }
    return alignments
  }

  private static func splitTableRow(_ line: String) -> [String] {
    var s = line.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("|") { s.removeFirst() }
    if s.hasSuffix("|") { s.removeLast() }
    return s.split(separator: "|", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
  }
}
