import Combine
import Foundation

/// Sendable JSON value used for tool schemas and decoded tool arguments.
enum AgentJSONValue: Codable, Equatable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case array([AgentJSONValue])
  case object([String: AgentJSONValue])
  case null

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let b = try? c.decode(Bool.self) {
      self = .bool(b)
    } else if let n = try? c.decode(Double.self) {
      self = .number(n)
    } else if let s = try? c.decode(String.self) {
      self = .string(s)
    } else if let arr = try? c.decode([AgentJSONValue].self) {
      self = .array(arr)
    } else if let obj = try? c.decode([String: AgentJSONValue].self) {
      self = .object(obj)
    } else {
      throw DecodingError.typeMismatch(
        AgentJSONValue.self,
        .init(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value"))
    }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .string(let s): try c.encode(s)
    case .number(let n):
      if n.isFinite && n.rounded() == n && abs(n) < Double(Int64.max / 2) {
        try c.encode(Int64(n))
      } else {
        try c.encode(n)
      }
    case .bool(let b): try c.encode(b)
    case .array(let arr): try c.encode(arr)
    case .object(let obj): try c.encode(obj)
    case .null: try c.encodeNil()
    }
  }

  var stringValue: String? {
    switch self {
    case .string(let s): return s
    case .number(let n):
      return n.rounded() == n ? String(Int64(n)) : String(n)
    case .bool(let b): return b ? "true" : "false"
    default: return nil
    }
  }

  var intValue: Int? {
    switch self {
    case .number(let n): return n.isFinite ? Int(n) : nil
    case .string(let s): return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
    default: return nil
    }
  }

  var int64Value: Int64? {
    switch self {
    case .number(let n): return n.isFinite ? Int64(n) : nil
    case .string(let s): return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines))
    default: return nil
    }
  }

  var doubleValue: Double? {
    switch self {
    case .number(let n): return n.isFinite ? n : nil
    case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
    default: return nil
    }
  }

  var boolValue: Bool? {
    switch self {
    case .bool(let b): return b
    case .string(let s):
      let lower = s.lowercased()
      if lower == "true" || lower == "1" { return true }
      if lower == "false" || lower == "0" { return false }
      return nil
    case .number(let n): return n != 0
    default: return nil
    }
  }

  var arrayValue: [AgentJSONValue]? {
    if case .array(let arr) = self { return arr }
    return nil
  }

  var objectValue: [String: AgentJSONValue]? {
    if case .object(let obj) = self { return obj }
    return nil
  }

  subscript(key: String) -> AgentJSONValue? {
    if case .object(let obj) = self { return obj[key] }
    return nil
  }

  func toJSONObject() -> Any {
    switch self {
    case .string(let s): return s
    case .number(let n):
      if n.isFinite && n.rounded() == n && abs(n) < Double(Int64.max / 2) {
        return Int64(n)
      }
      return n
    case .bool(let b): return b
    case .array(let arr): return arr.map { $0.toJSONObject() }
    case .object(let obj): return obj.mapValues { $0.toJSONObject() }
    case .null: return NSNull()
    }
  }

  static func parseObject(from jsonString: String) -> [String: AgentJSONValue] {
    let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let data = trimmed.data(using: .utf8),
      let value = try? JSONDecoder().decode(AgentJSONValue.self, from: data),
      case .object(let dict) = value
    else { return [:] }
    return dict
  }
}

struct AgentTokenUsage: Codable, Equatable, Sendable {
  var promptTokens: Int = 0
  var completionTokens: Int = 0
  var cachedTokens: Int = 0

  var totalTokens: Int { promptTokens + completionTokens }
  var isEmpty: Bool { promptTokens == 0 && completionTokens == 0 }

  mutating func add(_ other: AgentTokenUsage) {
    promptTokens += other.promptTokens
    completionTokens += other.completionTokens
    cachedTokens += other.cachedTokens
  }

  var compactSummary: String {
    func fmt(_ n: Int) -> String {
      if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000.0) }
      return "\(n)"
    }
    if cachedTokens > 0 {
      return "↑\(fmt(promptTokens)) (缓存 \(fmt(cachedTokens))) · ↓\(fmt(completionTokens))"
    }
    return "↑\(fmt(promptTokens)) · ↓\(fmt(completionTokens))"
  }
}

struct AgentRawToolCall: Codable, Equatable, Sendable {
  let id: String
  let name: String
  let arguments: String
}

struct AgentToolStep: Identifiable, Codable, Equatable, Sendable {
  enum Status: String, Codable, Equatable, Sendable {
    case running
    case succeeded
    case failed
    case awaitingApproval
    case cancelled
  }

  let id: String
  let name: String
  let displayName: String
  let argumentsSummary: String
  var status: Status
  var durationMs: Int?
  var resultPreview: String?
}

struct AgentVideoCard: Identifiable, Codable, Equatable, Sendable {
  let bvid: String
  let aid: Int64?
  let title: String
  let cover: String
  let author: String?
  let duration: Int?
  let views: Int?
  let danmaku: Int?
  let note: String?

  var id: String { bvid }

  func toVideo() -> Video {
    var v = Video.preview(
      id: bvid, title: title, cover: cover, author: author,
      duration: duration, views: views, danmaku: danmaku)
    v.aid = aid ?? ArchiveNumber.av(bvid)
    return v
  }
}

struct AgentTimestampItem: Identifiable, Codable, Equatable, Sendable {
  var id: String { "\(Int(seconds.rounded())):\(label)" }
  let seconds: Double
  let label: String
}

struct AgentSkipSegmentItem: Identifiable, Codable, Equatable, Sendable {
  let id: String
  let category: String
  let start: Double
  let end: Double
  let label: String
  var applied: Bool

  var categoryTitle: String {
    SponsorCategory.all.first(where: { $0.id == category })?.title ?? "片段"
  }
}

struct AgentSettingChangeItem: Identifiable, Codable, Equatable, Sendable {
  var id: String { key }
  let key: String
  let title: String
  let oldValue: String
  let newValue: String
}

enum AgentRichCard: Identifiable, Codable, Equatable, Sendable {
  case videos(id: UUID, title: String?, items: [AgentVideoCard])
  case timestamps(id: UUID, items: [AgentTimestampItem])
  case skipSegments(id: UUID, bvid: String, items: [AgentSkipSegmentItem])
  case settingsChanged(id: UUID, receiptID: UUID, items: [AgentSettingChangeItem], undone: Bool)

  var id: UUID {
    switch self {
    case .videos(let id, _, _): return id
    case .timestamps(let id, _): return id
    case .skipSegments(let id, _, _): return id
    case .settingsChanged(let id, _, _, _): return id
    }
  }
}

struct AgentPendingAction: Identifiable, Codable, Equatable, Sendable {
  enum State: Codable, Equatable, Sendable {
    case pending
    case executing
    case executed(String)
    case rejected
    case undone(String)
    case failed(String)
  }

  let id: UUID
  let toolCallID: String
  let toolName: String
  let title: String
  let summary: String
  let previewItems: [String]
  let argumentsJSON: String
  let undoable: Bool
  var state: State = .pending

  var isPending: Bool {
    if case .pending = state { return true }
    return false
  }

  var canUndo: Bool {
    if case .executed = state { return undoable }
    return false
  }
}

struct AgentMessage: Identifiable, Codable, Equatable, Sendable {
  enum Role: String, Codable, Equatable, Sendable {
    case user
    case assistant
    case tool
  }

  let id: UUID
  let role: Role
  var text: String
  var reasoning: String?
  let createdAt: Date
  /// Compact JPEG preview when the user attaches a video frame (not persisted in large histories).
  var attachedFrameJPEG: Data?
  var attachedTimestamp: Double?
  var toolSteps: [AgentToolStep]
  var cards: [AgentRichCard]
  var pendingActions: [AgentPendingAction]
  var usage: AgentTokenUsage?
  var errorMessage: String?
  /// Preserved raw tool-call metadata so subsequent LLM turns stay protocol-valid.
  var rawToolCalls: [AgentRawToolCall]?
  var toolCallID: String?
  var toolName: String?

  init(
    id: UUID = UUID(),
    role: Role,
    text: String = "",
    reasoning: String? = nil,
    createdAt: Date = Date(),
    attachedFrameJPEG: Data? = nil,
    attachedTimestamp: Double? = nil,
    toolSteps: [AgentToolStep] = [],
    cards: [AgentRichCard] = [],
    pendingActions: [AgentPendingAction] = [],
    usage: AgentTokenUsage? = nil,
    errorMessage: String? = nil,
    rawToolCalls: [AgentRawToolCall]? = nil,
    toolCallID: String? = nil,
    toolName: String? = nil
  ) {
    self.id = id
    self.role = role
    self.text = text
    self.reasoning = reasoning
    self.createdAt = createdAt
    self.attachedFrameJPEG = attachedFrameJPEG
    self.attachedTimestamp = attachedTimestamp
    self.toolSteps = toolSteps
    self.cards = cards
    self.pendingActions = pendingActions
    self.usage = usage
    self.errorMessage = errorMessage
    self.rawToolCalls = rawToolCalls
    self.toolCallID = toolCallID
    self.toolName = toolName
  }
}

struct AgentConversation: Identifiable, Codable, Equatable, Sendable {
  let id: UUID
  let accountID: String
  var title: String
  var scopeBvid: String?
  var scopeTitle: String?
  let createdAt: Date
  var updatedAt: Date
  var messages: [AgentMessage]
  var totalUsage: AgentTokenUsage

  init(
    id: UUID = UUID(),
    accountID: String,
    title: String = "新对话",
    scopeBvid: String? = nil,
    scopeTitle: String? = nil,
    createdAt: Date = Date(),
    updatedAt: Date = Date(),
    messages: [AgentMessage] = [],
    totalUsage: AgentTokenUsage = AgentTokenUsage()
  ) {
    self.id = id
    self.accountID = accountID
    self.title = title
    self.scopeBvid = scopeBvid
    self.scopeTitle = scopeTitle
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.messages = messages
    self.totalUsage = totalUsage
  }

  /// User-visible messages (hides internal tool-result wire messages).
  var visibleMessages: [AgentMessage] {
    messages.filter { $0.role != .tool }
  }
}

/// Persists Agent conversations per Bilibili account under Application Support/PiliAgent.
@MainActor final class AgentSessionStore: ObservableObject {
  static let shared = AgentSessionStore()

  @Published private(set) var conversations: [AgentConversation] = []
  private var loadedAccount: String?

  private static let folderName = "PiliAgent"
  private static let maxStoredConversations = 40

  private static func directory(for accountID: String) throws -> URL {
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let safeAccount = accountID.isEmpty ? "guest" : accountID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    let dir = root.appendingPathComponent(folderName, isDirectory: true)
      .appendingPathComponent(safeAccount.isEmpty ? "guest" : safeAccount, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func activate(accountID: String?) {
    let key = (accountID?.isEmpty == false) ? accountID! : "guest"
    guard loadedAccount != key else { return }
    loadedAccount = key
    conversations = loadAll(for: key)
  }

  func latest(for accountID: String?, bvid: String?) -> AgentConversation? {
    activate(accountID: accountID)
    if let bvid {
      return conversations.first(where: { $0.scopeBvid == bvid })
    }
    return conversations.first(where: { $0.scopeBvid == nil }) ?? conversations.first
  }

  func save(_ conversation: AgentConversation) {
    activate(accountID: conversation.accountID)
    // Strip raw frame blobs older than the last 2 turns so disk storage stays lean.
    var compact = conversation
    let keepThreshold = max(0, compact.messages.count - 4)
    for i in 0..<keepThreshold {
      compact.messages[i].attachedFrameJPEG = nil
    }
    if let idx = conversations.firstIndex(where: { $0.id == compact.id }) {
      conversations[idx] = compact
    } else {
      conversations.insert(compact, at: 0)
    }
    conversations.sort { $0.updatedAt > $1.updatedAt }
    while conversations.count > Self.maxStoredConversations {
      let evicted = conversations.removeLast()
      deleteFile(id: evicted.id, accountID: evicted.accountID)
    }
    writeFile(compact)
  }

  func delete(id: UUID, accountID: String?) {
    let key = (accountID?.isEmpty == false) ? accountID! : "guest"
    activate(accountID: key)
    conversations.removeAll { $0.id == id }
    deleteFile(id: id, accountID: key)
  }

  func clearAll(for accountID: String?) {
    let key = (accountID?.isEmpty == false) ? accountID! : "guest"
    activate(accountID: key)
    for item in conversations {
      deleteFile(id: item.id, accountID: key)
    }
    conversations.removeAll()
  }

  private func loadAll(for accountID: String) -> [AgentConversation] {
    guard let dir = try? Self.directory(for: accountID),
      let files = try? FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    else { return [] }
    let decoder = JSONDecoder()
    var result: [AgentConversation] = []
    for url in files where url.pathExtension == "json" {
      if let data = try? Data(contentsOf: url),
        let convo = try? decoder.decode(AgentConversation.self, from: data)
      {
        result.append(convo)
      }
    }
    return result.sorted { $0.updatedAt > $1.updatedAt }
  }

  private func writeFile(_ conversation: AgentConversation) {
    guard let dir = try? Self.directory(for: conversation.accountID),
      let data = try? JSONEncoder().encode(conversation)
    else { return }
    let url = dir.appendingPathComponent(conversation.id.uuidString + ".json")
    try? data.write(to: url, options: [.atomic])
  }

  private func deleteFile(id: UUID, accountID: String) {
    guard let dir = try? Self.directory(for: accountID) else { return }
    let url = dir.appendingPathComponent(id.uuidString + ".json")
    try? FileManager.default.removeItem(at: url)
  }
}
