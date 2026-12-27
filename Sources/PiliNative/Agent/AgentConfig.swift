import Foundation
import Security

/// Supported LLM providers for the built-in Bilibili AI Agent.
enum AgentProvider: String, CaseIterable, Codable, Identifiable, Sendable {
  case deepseek
  case openai
  case anthropic
  case gemini
  case custom

  var id: String { rawValue }

  var title: String {
    switch self {
    case .deepseek: return "DeepSeek"
    case .openai: return "OpenAI"
    case .anthropic: return "Anthropic Claude"
    case .gemini: return "Google Gemini"
    case .custom: return "自定义（OpenAI 兼容）"
    }
  }

  var defaultBaseURL: String {
    switch self {
    case .deepseek: return "https://api.deepseek.com/v1"
    case .openai: return "https://api.openai.com/v1"
    case .anthropic: return "https://api.anthropic.com"
    case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
    case .custom: return ""
    }
  }

  var defaultModel: String {
    switch self {
    case .deepseek: return "deepseek-chat"
    case .openai: return "gpt-4.1-mini"
    case .anthropic: return "claude-sonnet-4-5"
    case .gemini: return "gemini-2.5-flash"
    case .custom: return ""
    }
  }

  var suggestedModels: [String] {
    switch self {
    case .deepseek: return ["deepseek-chat", "deepseek-reasoner"]
    case .openai: return ["gpt-4.1-mini", "gpt-4.1", "gpt-4o-mini", "o4-mini"]
    case .anthropic: return ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"]
    case .gemini: return ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"]
    case .custom: return []
    }
  }

  var usesAnthropicProtocol: Bool { self == .anthropic }

  var supportsVisionByDefault: Bool {
    switch self {
    case .deepseek: return false
    case .openai, .anthropic, .gemini, .custom: return true
    }
  }
}

/// Controls whether mutating Bilibili actions require a Dry-Run preview confirmation.
enum AgentPermissionMode: String, CaseIterable, Codable, Identifiable, Sendable {
  case safe
  case auto
  case yolo

  var id: String { rawValue }

  var title: String {
    switch self {
    case .safe: return "安全模式"
    case .auto: return "自动模式"
    case .yolo: return "YOLO 模式"
    }
  }

  var summary: String {
    switch self {
    case .safe: return "只读工具自动执行；所有写入/修改 B 站操作先出预览清单，确认后再执行"
    case .auto: return "点赞、加入稍后再看等可撤回操作自动执行；移除/批量修改先确认"
    case .yolo: return "全部工具与写入操作自动执行，无需二次确认"
    }
  }
}

struct AgentConfig: Codable, Equatable, Sendable {
  var provider: AgentProvider = .deepseek
  var baseURL: String = AgentProvider.deepseek.defaultBaseURL
  var model: String = AgentProvider.deepseek.defaultModel
  var fastModel: String = ""
  var permissionMode: AgentPermissionMode = .safe
  var maxToolRounds: Int = 8
  var enableVision: Bool = true
  var enablePromptCache: Bool = true
  var temperature: Double = 0.4
  var systemPersona: String = ""

  var effectiveBaseURL: String {
    let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
  }

  var effectiveModel: String {
    let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? provider.defaultModel : trimmed
  }

  var effectiveFastModel: String {
    let trimmed = fastModel.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? effectiveModel : trimmed
  }

  mutating func switchProvider(to next: AgentProvider) {
    let oldDefaultBase = provider.defaultBaseURL
    let oldDefaultModel = provider.defaultModel
    provider = next
    if baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || baseURL == oldDefaultBase {
      baseURL = next.defaultBaseURL
    }
    if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model == oldDefaultModel {
      model = next.defaultModel
    }
    enableVision = next.supportsVisionByDefault
  }

  static func storageKey(for accountID: String?) -> String {
    let scope = (accountID?.isEmpty == false) ? accountID! : "guest"
    return "agent.config.v1.\(scope)"
  }

  static func load(for accountID: String?, defaults: UserDefaults = .standard) -> AgentConfig {
    let key = storageKey(for: accountID)
    if let data = defaults.data(forKey: key),
      let decoded = try? JSONDecoder().decode(AgentConfig.self, from: data)
    {
      return decoded
    }
    // Fall back to guest config if an account hasn't configured its own yet.
    if let accountID, !accountID.isEmpty,
      let guestData = defaults.data(forKey: storageKey(for: nil)),
      let guest = try? JSONDecoder().decode(AgentConfig.self, from: guestData)
    {
      return guest
    }
    return AgentConfig()
  }

  func save(for accountID: String?, defaults: UserDefaults = .standard) {
    var clamped = self
    clamped.maxToolRounds = min(16, max(2, clamped.maxToolRounds))
    clamped.temperature = min(2.0, max(0.0, clamped.temperature))
    if let data = try? JSONEncoder().encode(clamped) {
      defaults.set(data, forKey: Self.storageKey(for: accountID))
    }
  }
}

/// Keychain storage for LLM API keys, scoped per Bilibili account and provider.
enum AgentSecrets {
  static let service = "PiliNative.Agent"

  private static func keyAccount(_ accountID: String?, provider: AgentProvider) -> String {
    let scope = (accountID?.isEmpty == false) ? accountID! : "guest"
    return "\(scope)::\(provider.rawValue)"
  }

  private static func query(_ accountID: String?, provider: AgentProvider) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: keyAccount(accountID, provider: provider),
    ]
  }

  static func apiKey(for accountID: String?, provider: AgentProvider) -> String {
    if let own = try? readKey(for: accountID, provider: provider), !own.isEmpty {
      return own
    }
    // Share guest key as fallback when the user switches accounts without duplicating keys.
    if let accountID, !accountID.isEmpty,
      let guest = try? readKey(for: nil, provider: provider), !guest.isEmpty
    {
      return guest
    }
    return ""
  }

  static func hasExactKey(for accountID: String?, provider: AgentProvider) -> Bool {
    !((try? readKey(for: accountID, provider: provider)) ?? "").isEmpty
  }

  static func readKey(for accountID: String?, provider: AgentProvider) throws -> String {
    var q = query(accountID, provider: provider)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecItemNotFound { return "" }
    guard status == errSecSuccess, let data = item as? Data else {
      throw ServiceError("无法读取 AI API Key")
    }
    return String(decoding: data, as: UTF8.self)
  }

  static func save(_ key: String, for accountID: String?, provider: AgentProvider) throws {
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    let q = query(accountID, provider: provider)
    let result: OSStatus
    if trimmed.isEmpty {
      result = SecItemDelete(q as CFDictionary)
      if result == errSecItemNotFound { return }
    } else {
      let data = Data(trimmed.utf8)
      let updateStatus = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
      if updateStatus == errSecItemNotFound {
        var addQuery = q
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        result = SecItemAdd(addQuery as CFDictionary, nil)
      } else {
        result = updateStatus
      }
    }
    guard result == errSecSuccess else {
      throw ServiceError("未能保存 AI API Key（\(result)）")
    }
  }
}
