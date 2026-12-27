import Foundation

struct AgentToolSchema: Sendable {
  let name: String
  let description: String
  let parameters: [String: AgentJSONValue]
}

enum AgentStreamEvent: Sendable {
  case textDelta(String)
  case reasoningDelta(String)
  case completed(AgentLLMCompletion)
}

struct AgentLLMCompletion: Sendable {
  let text: String
  let reasoning: String
  let toolCalls: [AgentRawToolCall]
  let usage: AgentTokenUsage
}

/// Streaming LLM client supporting both OpenAI-compatible endpoints (OpenAI / DeepSeek / Gemini / custom relays)
/// and Anthropic's native Messages API (with thinking blocks, vision, tool_use, and prompt caching).
actor AgentLLMClient {
  static let shared = AgentLLMClient()

  private let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 90
    config.timeoutIntervalForResource = 300
    config.httpShouldSetCookies = false
    return URLSession(configuration: config)
  }()

  func stream(
    config: AgentConfig,
    apiKey: String,
    systemPrompt: String,
    messages: [AgentMessage],
    tools: [AgentToolSchema],
    useFastModel: Bool = false,
    onEvent: @Sendable @escaping (AgentStreamEvent) async -> Void
  ) async throws -> AgentLLMCompletion {
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedKey.isEmpty else {
      throw ServiceError("请先在「AI 助手设置」中填写 API Key")
    }
    let modelName = useFastModel ? config.effectiveFastModel : config.effectiveModel
    guard !modelName.isEmpty else {
      throw ServiceError("请先在「AI 助手设置」中填写模型名称")
    }
    if config.provider.usesAnthropicProtocol {
      return try await streamAnthropic(
        config: config, apiKey: trimmedKey, model: modelName,
        systemPrompt: systemPrompt, messages: messages, tools: tools, onEvent: onEvent)
    } else {
      return try await streamOpenAI(
        config: config, apiKey: trimmedKey, model: modelName,
        systemPrompt: systemPrompt, messages: messages, tools: tools, onEvent: onEvent)
    }
  }

  func testConnection(config: AgentConfig, apiKey: String) async throws -> String {
    let start = ContinuousClock.now
    let reply = try await stream(
      config: config, apiKey: apiKey,
      systemPrompt: "Reply with OK only.",
      messages: [AgentMessage(role: .user, text: "ping")],
      tools: []
    ) { _ in }
    let elapsed = start.duration(to: .now)
    let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    let preview = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return "连接成功（\(ms) ms）\(preview.isEmpty ? "" : "：\(preview.prefix(30))")"
  }

  // MARK: - OpenAI-Compatible Streaming (/chat/completions)

  private func openAIEndpoint(from rawBase: String) throws -> URL {
    let trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ServiceError("请填写 API 接口地址") }
    let normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    let full: String
    if normalized.hasSuffix("/chat/completions") {
      full = normalized
    } else {
      full = normalized + "/chat/completions"
    }
    guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
      throw ServiceError("API 接口地址格式无效")
    }
    return url
  }

  private func streamOpenAI(
    config: AgentConfig,
    apiKey: String,
    model: String,
    systemPrompt: String,
    messages: [AgentMessage],
    tools: [AgentToolSchema],
    onEvent: @Sendable @escaping (AgentStreamEvent) async -> Void
  ) async throws -> AgentLLMCompletion {
    let url = try openAIEndpoint(from: config.effectiveBaseURL)
    var wireMessages: [[String: Any]] = [
      ["role": "system", "content": systemPrompt]
    ]
    for msg in messages {
      switch msg.role {
      case .user:
        if let jpeg = msg.attachedFrameJPEG, config.enableVision {
          let b64 = jpeg.base64EncodedString()
          let parts: [[String: Any]] = [
            ["type": "text", "text": msg.text],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)", "detail": "auto"]],
          ]
          wireMessages.append(["role": "user", "content": parts])
        } else {
          wireMessages.append(["role": "user", "content": msg.text])
        }
      case .assistant:
        var entry: [String: Any] = ["role": "assistant"]
        if !msg.text.isEmpty {
          entry["content"] = msg.text
        } else if msg.rawToolCalls == nil {
          entry["content"] = ""
        }
        if let calls = msg.rawToolCalls, !calls.isEmpty {
          entry["tool_calls"] = calls.map { call in
            [
              "id": call.id,
              "type": "function",
              "function": ["name": call.name, "arguments": call.arguments],
            ] as [String: Any]
          }
        }
        wireMessages.append(entry)
      case .tool:
        guard let callID = msg.toolCallID else { continue }
        var entry: [String: Any] = [
          "role": "tool",
          "tool_call_id": callID,
          "content": msg.text,
        ]
        if let name = msg.toolName { entry["name"] = name }
        wireMessages.append(entry)
      }
    }

    var body: [String: Any] = [
      "model": model,
      "messages": wireMessages,
      "stream": true,
    ]
    // DeepSeek reasoner and OpenAI o-series reject non-default temperature; omit for reasoning models.
    let lowerModel = model.lowercased()
    let isReasoningModel = lowerModel.contains("reasoner") || lowerModel.hasPrefix("o1") || lowerModel.hasPrefix("o3") || lowerModel.hasPrefix("o4")
    if !isReasoningModel {
      body["temperature"] = config.temperature
    }
    if config.provider == .openai || config.provider == .deepseek || config.provider == .gemini {
      body["stream_options"] = ["include_usage": true]
    }
    if !tools.isEmpty {
      body["tools"] = tools.map { tool in
        [
          "type": "function",
          "function": [
            "name": tool.name,
            "description": tool.description,
            "parameters": AgentJSONValue.object(tool.parameters).toJSONObject(),
          ],
        ] as [String: Any]
      }
      body["tool_choice"] = "auto"
    }

    var request = URLRequest(url: url, timeoutInterval: 90)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw ServiceError("未收到有效的 HTTP 响应")
    }
    guard (200...299).contains(http.statusCode) else {
      let errorBody = try await collectBody(from: bytes, limit: 8192)
      throw ServiceError(Self.friendlyHTTPError(status: http.statusCode, body: errorBody))
    }

    var fullText = ""
    var fullReasoning = ""
    var usage = AgentTokenUsage()
    struct PartialCall {
      var id: String = ""
      var name: String = ""
      var arguments: String = ""
    }
    var toolCallsByIndex: [Int: PartialCall] = [:]

    for try await rawLine in bytes.lines {
      try Task.checkCancellation()
      let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !line.isEmpty else { continue }
      let payload: String
      if line.hasPrefix("data:") {
        payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      } else if line.hasPrefix("{") {
        // Fallback when a relay returns non-streaming JSON despite stream=true.
        payload = line
      } else {
        continue
      }
      if payload == "[DONE]" { break }
      guard let data = payload.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
        throw ServiceError("模型返回错误：\(msg)")
      }
      if let u = json["usage"] as? [String: Any] {
        if let p = u["prompt_tokens"] as? Int { usage.promptTokens = p }
        if let c = u["completion_tokens"] as? Int { usage.completionTokens = c }
        if let details = u["prompt_tokens_details"] as? [String: Any],
          let cached = details["cached_tokens"] as? Int
        {
          usage.cachedTokens = cached
        } else if let cached = u["prompt_cache_hit_tokens"] as? Int {
          usage.cachedTokens = cached
        }
      }
      guard let choices = json["choices"] as? [[String: Any]], let first = choices.first else {
        continue
      }
      let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any])
      guard let delta else { continue }

      if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String),
        !reasoning.isEmpty
      {
        fullReasoning += reasoning
        await onEvent(.reasoningDelta(reasoning))
      }
      if let content = delta["content"] as? String, !content.isEmpty {
        fullText += content
        await onEvent(.textDelta(content))
      }
      if let calls = delta["tool_calls"] as? [[String: Any]] {
        for (fallbackOffset, item) in calls.enumerated() {
          let idx = (item["index"] as? Int) ?? fallbackOffset
          var current = toolCallsByIndex[idx] ?? PartialCall()
          if let id = item["id"] as? String, !id.isEmpty { current.id = id }
          if let fn = item["function"] as? [String: Any] {
            if let name = fn["name"] as? String, !name.isEmpty { current.name += name }
            if let args = fn["arguments"] as? String, !args.isEmpty { current.arguments += args }
          }
          toolCallsByIndex[idx] = current
        }
      }
    }

    let orderedCalls = toolCallsByIndex.keys.sorted().compactMap { idx -> AgentRawToolCall? in
      guard let call = toolCallsByIndex[idx], !call.name.isEmpty else { return nil }
      let id = call.id.isEmpty ? "call_\(UUID().uuidString.prefix(8))" : call.id
      let args = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
      return AgentRawToolCall(id: id, name: call.name, arguments: args.isEmpty ? "{}" : args)
    }

    let completion = AgentLLMCompletion(
      text: fullText, reasoning: fullReasoning, toolCalls: orderedCalls, usage: usage)
    await onEvent(.completed(completion))
    return completion
  }

  // MARK: - Anthropic Native Streaming (/v1/messages)

  private func anthropicEndpoint(from rawBase: String) throws -> URL {
    let trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ServiceError("请填写 Anthropic 接口地址") }
    let normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    let full: String
    if normalized.hasSuffix("/v1/messages") {
      full = normalized
    } else if normalized.hasSuffix("/v1") {
      full = normalized + "/messages"
    } else {
      full = normalized + "/v1/messages"
    }
    guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
      throw ServiceError("Anthropic 接口地址格式无效")
    }
    return url
  }

  private func streamAnthropic(
    config: AgentConfig,
    apiKey: String,
    model: String,
    systemPrompt: String,
    messages: [AgentMessage],
    tools: [AgentToolSchema],
    onEvent: @Sendable @escaping (AgentStreamEvent) async -> Void
  ) async throws -> AgentLLMCompletion {
    let url = try anthropicEndpoint(from: config.effectiveBaseURL)
    var wireMessages: [[String: Any]] = []
    var pendingToolResults: [[String: Any]] = []

    func flushToolResults() {
      guard !pendingToolResults.isEmpty else { return }
      wireMessages.append(["role": "user", "content": pendingToolResults])
      pendingToolResults.removeAll()
    }

    for msg in messages {
      switch msg.role {
      case .tool:
        guard let callID = msg.toolCallID else { continue }
        pendingToolResults.append([
          "type": "tool_result",
          "tool_use_id": callID,
          "content": msg.text,
        ])
      case .user:
        flushToolResults()
        if let jpeg = msg.attachedFrameJPEG, config.enableVision {
          let blocks: [[String: Any]] = [
            [
              "type": "image",
              "source": [
                "type": "base64",
                "media_type": "image/jpeg",
                "data": jpeg.base64EncodedString(),
              ],
            ],
            ["type": "text", "text": msg.text],
          ]
          wireMessages.append(["role": "user", "content": blocks])
        } else {
          wireMessages.append(["role": "user", "content": msg.text])
        }
      case .assistant:
        flushToolResults()
        var blocks: [[String: Any]] = []
        if !msg.text.isEmpty {
          blocks.append(["type": "text", "text": msg.text])
        }
        if let calls = msg.rawToolCalls {
          for call in calls {
            let inputObj: Any
            if let data = call.arguments.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data)
            {
              inputObj = parsed
            } else {
              inputObj = [String: Any]()
            }
            blocks.append([
              "type": "tool_use",
              "id": call.id,
              "name": call.name,
              "input": inputObj,
            ])
          }
        }
        if !blocks.isEmpty {
          wireMessages.append(["role": "assistant", "content": blocks])
        }
      }
    }
    flushToolResults()

    var systemBlock: [String: Any] = ["type": "text", "text": systemPrompt]
    if config.enablePromptCache {
      systemBlock["cache_control"] = ["type": "ephemeral"]
    }

    var body: [String: Any] = [
      "model": model,
      "max_tokens": 4096,
      "temperature": config.temperature,
      "system": [systemBlock],
      "messages": wireMessages,
      "stream": true,
    ]
    if !tools.isEmpty {
      body["tools"] = tools.map { tool in
        [
          "name": tool.name,
          "description": tool.description,
          "input_schema": AgentJSONValue.object(tool.parameters).toJSONObject(),
        ] as [String: Any]
      }
    }

    var request = URLRequest(url: url, timeoutInterval: 90)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw ServiceError("未收到有效的 HTTP 响应")
    }
    guard (200...299).contains(http.statusCode) else {
      let errorBody = try await collectBody(from: bytes, limit: 8192)
      throw ServiceError(Self.friendlyHTTPError(status: http.statusCode, body: errorBody))
    }

    var fullText = ""
    var fullReasoning = ""
    var usage = AgentTokenUsage()
    struct ToolBuilder {
      let id: String
      let name: String
      var jsonBuffer: String = ""
    }
    var builders: [Int: ToolBuilder] = [:]

    for try await rawLine in bytes.lines {
      try Task.checkCancellation()
      let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard line.hasPrefix("data:") else { continue }
      let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
      guard let data = payload.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let type = json["type"] as? String
      else { continue }

      switch type {
      case "message_start":
        if let msg = json["message"] as? [String: Any], let u = msg["usage"] as? [String: Any] {
          if let input = u["input_tokens"] as? Int { usage.promptTokens = input }
          if let cached = u["cache_read_input_tokens"] as? Int { usage.cachedTokens = cached }
        }
      case "message_delta":
        if let u = json["usage"] as? [String: Any], let output = u["output_tokens"] as? Int {
          usage.completionTokens = output
        }
      case "content_block_start":
        let index = (json["index"] as? Int) ?? 0
        if let block = json["content_block"] as? [String: Any],
          (block["type"] as? String) == "tool_use",
          let id = block["id"] as? String,
          let name = block["name"] as? String
        {
          builders[index] = ToolBuilder(id: id, name: name)
        }
      case "content_block_delta":
        let index = (json["index"] as? Int) ?? 0
        guard let delta = json["delta"] as? [String: Any], let deltaType = delta["type"] as? String else {
          continue
        }
        switch deltaType {
        case "text_delta":
          if let text = delta["text"] as? String, !text.isEmpty {
            fullText += text
            await onEvent(.textDelta(text))
          }
        case "thinking_delta":
          if let thinking = delta["thinking"] as? String, !thinking.isEmpty {
            fullReasoning += thinking
            await onEvent(.reasoningDelta(thinking))
          }
        case "input_json_delta":
          if let partial = delta["partial_json"] as? String, var b = builders[index] {
            b.jsonBuffer += partial
            builders[index] = b
          }
        default:
          break
        }
      case "error":
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
          throw ServiceError("Claude 返回错误：\(msg)")
        }
        throw ServiceError("Claude 返回流式错误")
      default:
        break
      }
    }

    let orderedCalls = builders.keys.sorted().compactMap { idx -> AgentRawToolCall? in
      guard let b = builders[idx] else { return nil }
      let args = b.jsonBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
      return AgentRawToolCall(id: b.id, name: b.name, arguments: args.isEmpty ? "{}" : args)
    }

    let completion = AgentLLMCompletion(
      text: fullText, reasoning: fullReasoning, toolCalls: orderedCalls, usage: usage)
    await onEvent(.completed(completion))
    return completion
  }

  private func collectBody(from bytes: URLSession.AsyncBytes, limit: Int) async throws -> String {
    var data = Data()
    for try await byte in bytes {
      data.append(byte)
      if data.count >= limit { break }
    }
    return String(decoding: data, as: UTF8.self)
  }

  private static func friendlyHTTPError(status: Int, body: String) -> String {
    if let data = body.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      if let err = json["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
        return "请求失败（HTTP \(status)）：\(msg)"
      }
      if let msg = json["message"] as? String, !msg.isEmpty {
        return "请求失败（HTTP \(status)）：\(msg)"
      }
    }
    switch status {
    case 401: return "API Key 无效或已过期（HTTP 401）"
    case 403: return "没有该模型或接口的访问权限（HTTP 403）"
    case 404: return "接口地址或模型名称不存在（HTTP 404）"
    case 429: return "请求过于频繁或额度不足（HTTP 429）"
    default:
      let snippet = body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180)
      return snippet.isEmpty ? "模型服务请求失败（HTTP \(status)）" : "请求失败（HTTP \(status)）：\(snippet)"
    }
  }
}
