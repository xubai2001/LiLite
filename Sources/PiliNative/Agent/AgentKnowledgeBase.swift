import Foundation

/// Token-efficient local RAG index over the bundled LiLite software knowledge base
/// (`Sources/PiliNative/AgentKnowledge/00-overview.md` .. `08-faq-limits.md`, synced from
/// `docs/agent-knowledge/`).
///
/// Instead of stuffing ~80 KB (~30K tokens) into every system prompt turn, the Agent keeps only
/// a ~200-token topic routing index in `buildSystemPrompt` and retrieves 1–3 exact Markdown
/// sections on demand via `search_app_knowledge` (< 2,200 chars per call), cutting token usage
/// by >90% while preventing feature/path hallucinations.
final class AgentKnowledgeBase {
  static let shared = AgentKnowledgeBase()

  struct TopicDescriptor {
    let id: String
    let fileBase: String
    let title: String
    let summary: String
  }

  static let topics: [TopicDescriptor] = [
    .init(id: "overview", fileBase: "00-overview", title: "软件概览", summary: "定位、平台版本、技术底座、主要功能、页面入口"),
    .init(id: "settings-map", fileBase: "01-settings-map", title: "设置页面地图", summary: "「设置 › 一级 › 二级」人工可见选项与路径"),
    .init(id: "settings-keys", fileBase: "02-settings-keys", title: "AI 可调设置 key 表", summary: "157 项可调设置 key 与常用意图速查"),
    .init(id: "browsing", fileBase: "03-browsing", title: "浏览与发现", summary: "首页/推荐/搜索/番剧/课程/直播/专栏"),
    .init(id: "playback", fileBase: "04-playback", title: "播放与播放器", summary: "双内核(mpv/AVPlayer)/画质/字幕/弹幕/手势/全屏/后台/画中画/定时/听视频/投屏/空降助手"),
    .init(id: "interaction", fileBase: "05-interaction", title: "互动与社区", summary: "三连/评论/弹幕互动/动态/私信/UP主空间/黑名单"),
    .init(id: "library-account", fileBase: "06-library-account", title: "资料库与账号", summary: "历史/收藏夹/稍后再看/追番/离线缓存/多账号/备份/隐私"),
    .init(id: "agent", fileBase: "07-agent", title: "内置 AI Agent", summary: "入口、模型配置、权限模式、工具清单、能力边界与上下文限制"),
    .init(id: "faq-limits", fileBase: "08-faq-limits", title: "常见问题与限制", summary: "只能手动改的设置、已知限制、常见问答与回答规范"),
  ]

  /// Compact ~200-token routing table injected into `AgentRunner.buildSystemPrompt`.
  static let compactPromptIndex: String = {
    let rows = topics.map { "- `\($0.id)`: \($0.title)（\($0.summary)）" }.joined(separator: "\n")
    return """
    内置轻哩软件知识库主题索引（调用 `search_app_knowledge` 按需检索，切勿凭空编造功能或设置路径）：
    \(rows)
    """
  }()

  private struct Chunk {
    let topicID: String
    let docTitle: String
    let headingPath: String
    let content: String
    let isSourceRef: Bool
    let headingLower: String
    let bodyLower: String
    let headingTokens: Set<String>
    let bodyTokens: Set<String>
  }

  private let lock = NSLock()
  private var cachedChunks: [Chunk]?

  private init() {}

  struct SearchOutput {
    let text: String
    let matchCount: Int
  }

  /// Searches the bundled knowledge base by `query` and/or `topic`, returning a compact,
  /// token-budgeted Markdown excerpt (hard-capped at `maxChars` characters).
  func search(
    query: String?,
    topic: String?,
    maxSections: Int = 3,
    maxChars: Int = 2200
  ) -> SearchOutput {
    let chunks = loadChunksIfNeeded()
    guard !chunks.isEmpty else {
      return SearchOutput(text: "知识库资源未加载，请结合实时工具（如 list_app_settings）核实。", matchCount: 0)
    }

    let normalizedTopic = normalizeTopicID(topic)
    let rawQuery = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

    // Filter candidate pool by topic if requested
    let pool: [Chunk]
    if let normalizedTopic {
      pool = chunks.filter { $0.topicID == normalizedTopic }
    } else {
      pool = chunks
    }

    // Empty query: return compact Table of Contents (very low token cost)
    if rawQuery.isEmpty {
      return buildTOC(chunks: pool, topicID: normalizedTopic)
    }

    let qLower = rawQuery.lowercased()
    let wantsSourceRef = qLower.contains("源码") || qLower.contains("swift") || qLower.contains("文件")
    let candidates = wantsSourceRef ? pool : pool.filter { !$0.isSourceRef }
    let queryTerms = Self.extractTerms(from: qLower)
    let queryWords = Self.extractWords(from: qLower)

    var scored: [(chunk: Chunk, score: Double)] = []
    scored.reserveCapacity(candidates.count)

    for chunk in candidates {
      var score = 0.0

      // 1. Exact full-query substring boosts
      if chunk.headingLower.contains(qLower) { score += 18.0 }
      if chunk.bodyLower.contains(qLower) { score += 10.0 }

      // 2. Word-level matches (alphanumeric keys, English acronyms, spaced Chinese phrases)
      for word in queryWords where word.count >= 2 {
        if chunk.headingLower.contains(word) { score += 7.5 }
        else if chunk.bodyLower.contains(word) { score += 3.8 }
      }

      // 3. Token overlap (CJK bigrams/trigrams + words)
      if !queryTerms.isEmpty {
        var headingHits = 0
        var bodyHits = 0
        for term in queryTerms {
          if chunk.headingTokens.contains(term) { headingHits += 1 }
          if chunk.bodyTokens.contains(term) { bodyHits += 1 }
        }
        let denom = Double(queryTerms.count)
        score += (Double(headingHits) / denom) * 14.0
        score += (Double(bodyHits) / denom) * 9.0
      }

      if score > 0.25 {
        // Gentle length normalization so concise exact sections outrank long generic lists
        let lengthPenalty = 1.0 + log(max(1.0, Double(chunk.content.count) / 600.0)) * 0.18
        scored.append((chunk, score / max(1.0, lengthPenalty)))
      }
    }

    scored.sort {
      if abs($0.score - $1.score) > 0.001 { return $0.score > $1.score }
      return $0.chunk.content.count < $1.chunk.content.count
    }

    guard !scored.isEmpty else {
      let hint = normalizedTopic.map { "在主题 `\($0)` 中" } ?? "在全部知识库中"
      return SearchOutput(
        text: "\(hint)未检索到与「\(rawQuery)」直接匹配的章节。可尝试换更短的关键词、去掉 topic 限制，或先不带 query 查看目录；如确实无相关说明，请如实告知用户当前版本未明确记录。",
        matchCount: 0
      )
    }

    let limit = max(1, min(5, maxSections))
    let topMatches = Array(scored.prefix(limit))
    let budget = max(600, min(3200, maxChars))

    var lines: [String] = []
    var used = 0
    var includedCount = 0

    for item in topMatches {
      let c = item.chunk
      let header = "[\(c.topicID)] \(c.docTitle) › \(c.headingPath)"
      let sectionText = "\(header)\n\(c.content)"
      let remaining = budget - used

      if remaining < 160 && includedCount > 0 { break }

      if sectionText.count <= remaining {
        lines.append(sectionText)
        used += sectionText.count + 2
        includedCount += 1
      } else {
        let clipped = Self.clipToLineBoundary(sectionText, maxChars: max(180, remaining))
        lines.append(clipped + "\n…（本节已按 token 预算截断，可用更精确关键词继续检索）")
        used = budget
        includedCount += 1
        break
      }
    }

    // Append compact hints for next 3 relevant headings if any
    let extra = scored.dropFirst(includedCount).prefix(3)
    if !extra.isEmpty {
      let titles = extra.map { "[\($0.chunk.topicID)] \($0.chunk.headingPath)" }.joined(separator: "；")
      lines.append("其他相关章节：\(titles)")
    }

    return SearchOutput(text: lines.joined(separator: "\n\n"), matchCount: includedCount)
  }

  // MARK: - TOC & Helpers

  private func buildTOC(chunks: [Chunk], topicID: String?) -> SearchOutput {
    let grouped = Dictionary(grouping: chunks.filter { !$0.isSourceRef }, by: \.topicID)
    var parts: [String] = []
    let orderedTopics = topicID.flatMap { id in Self.topics.filter { $0.id == id } } ?? Self.topics
    for desc in orderedTopics {
      guard let list = grouped[desc.id], !list.isEmpty else { continue }
      let headings = list.map(\.headingPath).joined(separator: "、")
      parts.append("- **\(desc.id)**（\(desc.title)）：\(headings)")
    }
    return SearchOutput(
      text: "轻哩知识库章节目录（带 query 调用可获取具体正文）：\n" + parts.joined(separator: "\n"),
      matchCount: parts.count
    )
  }

  private func normalizeTopicID(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !cleaned.isEmpty, cleaned != "all" else { return nil }
    if Self.topics.contains(where: { $0.id == cleaned }) { return cleaned }
    // Allow file prefix or Chinese title alias
    if let byFile = Self.topics.first(where: { $0.fileBase.hasPrefix(cleaned) || cleaned.contains($0.id) || $0.title.contains(cleaned) }) {
      return byFile.id
    }
    return nil
  }

  private static func clipToLineBoundary(_ text: String, maxChars: Int) -> String {
    guard text.count > maxChars else { return text }
    let prefix = String(text.prefix(maxChars))
    if let lastNewline = prefix.lastIndex(of: "\n"),
       prefix.distance(from: prefix.startIndex, to: lastNewline) > maxChars / 2
    {
      return String(prefix[..<lastNewline])
    }
    return prefix
  }

  // MARK: - Lazy Loading & Chunking

  private func loadChunksIfNeeded() -> [Chunk] {
    lock.lock()
    defer { lock.unlock() }
    if let cachedChunks { return cachedChunks }

    var all: [Chunk] = []
    for topic in Self.topics {
      guard let raw = loadMarkdown(fileBase: topic.fileBase) else { continue }
      all.append(contentsOf: Self.parseDocument(raw, topic: topic))
    }
    cachedChunks = all
    return all
  }

  private func loadMarkdown(fileBase: String) -> String? {
    let url = Bundle.module.url(forResource: fileBase, withExtension: "md", subdirectory: "AgentKnowledge")
      ?? Bundle.module.url(forResource: fileBase, withExtension: "md")
    guard let url else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
  }

  private static func parseDocument(_ text: String, topic: TopicDescriptor) -> [Chunk] {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)

    var docTitle = topic.title
    var currentH2 = ""
    var currentH3 = ""
    var buffer: [String] = []
    var chunks: [Chunk] = []

    func flush() {
      let body = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      buffer.removeAll(keepingCapacity: true)
      guard !body.isEmpty else { return }

      let path: String
      if !currentH2.isEmpty && !currentH3.isEmpty {
        path = "\(currentH2) › \(currentH3)"
      } else if !currentH2.isEmpty {
        path = currentH2
      } else {
        path = "简介"
      }
      let isSourceRef = currentH2.contains("源码依据")

      // Split oversized sections (e.g. long key tables) into ~1100-char sub-chunks so retrieval stays lean
      let parts = splitIfOversized(body, maxChunkChars: 1200)
      for (idx, part) in parts.enumerated() {
        let headingPath = parts.count > 1 ? "\(path)（\(idx + 1)/\(parts.count)）" : path
        let headingLower = "\(topic.title) \(headingPath)".lowercased()
        let bodyLower = part.lowercased()
        chunks.append(Chunk(
          topicID: topic.id,
          docTitle: docTitle,
          headingPath: headingPath,
          content: part,
          isSourceRef: isSourceRef,
          headingLower: headingLower,
          bodyLower: bodyLower,
          headingTokens: extractTerms(from: headingLower),
          bodyTokens: extractTerms(from: bodyLower)
        ))
      }
    }

    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("# ") && !trimmed.hasPrefix("## ") {
        let title = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { docTitle = title }
      } else if trimmed.hasPrefix("## ") && !trimmed.hasPrefix("### ") {
        flush()
        currentH2 = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        currentH3 = ""
      } else if trimmed.hasPrefix("### ") {
        flush()
        currentH3 = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
      } else {
        buffer.append(line)
      }
    }
    flush()
    return chunks
  }

  private static func splitIfOversized(_ body: String, maxChunkChars: Int) -> [String] {
    guard body.count > maxChunkChars else { return [body] }
    let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    // Preserve markdown table header if the chunk starts with a table
    var tableHeader: [String] = []
    if lines.count >= 2, lines[0].contains("|"), lines[1].contains("|"), lines[1].contains("-") {
      tableHeader = [lines[0], lines[1]]
    }

    var results: [String] = []
    var current: [String] = []
    var currentCount = 0

    for (idx, line) in lines.enumerated() {
      if currentCount + line.count + 1 > maxChunkChars, !current.isEmpty {
        results.append(current.joined(separator: "\n"))
        current = idx >= 2 ? tableHeader : []
        currentCount = current.reduce(0) { $0 + $1.count + 1 }
      }
      current.append(line)
      currentCount += line.count + 1
    }
    if !current.isEmpty {
      results.append(current.joined(separator: "\n"))
    }
    return results
  }

  // MARK: - CJK + English Tokenizer

  private static func extractWords(from lower: String) -> [String] {
    let separators = CharacterSet.whitespacesAndNewlines
      .union(.punctuationCharacters)
      .subtracting(CharacterSet(charactersIn: "._-"))
    return lower.components(separatedBy: separators).filter { !$0.isEmpty }
  }

  /// Produces alphanumeric words + CJK character bigrams so Chinese queries match without needing
  /// external segmenters or heavy NLP models.
  private static func extractTerms(from lower: String) -> Set<String> {
    var terms = Set<String>()
    var asciiBuf = ""
    var cjkBuf: [Character] = []

    func flushASCII() {
      if asciiBuf.count >= 2 { terms.insert(asciiBuf) }
      asciiBuf.removeAll(keepingCapacity: true)
    }

    func flushCJK() {
      guard !cjkBuf.isEmpty else { return }
      if cjkBuf.count == 1 {
        terms.insert(String(cjkBuf[0]))
      } else {
        for i in 0..<(cjkBuf.count - 1) {
          terms.insert(String([cjkBuf[i], cjkBuf[i + 1]]))
        }
        if cjkBuf.count <= 6 {
          terms.insert(String(cjkBuf))
        }
      }
      cjkBuf.removeAll(keepingCapacity: true)
    }

    for ch in lower {
      if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-") {
        flushCJK()
        asciiBuf.append(ch)
      } else if isCJK(ch) {
        flushASCII()
        cjkBuf.append(ch)
      } else {
        flushASCII()
        flushCJK()
      }
    }
    flushASCII()
    flushCJK()
    return terms
  }

  private static func isCJK(_ ch: Character) -> Bool {
    guard let scalar = ch.unicodeScalars.first else { return false }
    let v = scalar.value
    return (0x4E00...0x9FFF).contains(v)
      || (0x3400...0x4DBF).contains(v)
      || (0xF900...0xFAFF).contains(v)
  }
}
