import Foundation
import SwiftUI

/// Drives multi-step Agent reasoning, streaming text/thinking deltas, tool execution,
/// Dry-Run approval/undo, and automatic persistence via `AgentSessionStore`.
@MainActor final class AgentRunner: ObservableObject {
  @Published var conversation: AgentConversation
  @Published private(set) var isRunning = false
  @Published var statusNote: String?

  private var activeTask: Task<Void, Never>?
  private var accountID: String?
  private var videoContext: AgentVideoContext?

  init(accountID: String?, videoContext: AgentVideoContext?) {
    self.accountID = accountID
    self.videoContext = videoContext
    let scopeAccount = (accountID?.isEmpty == false) ? accountID! : "guest"
    if let existing = AgentSessionStore.shared.latest(for: accountID, bvid: videoContext?.video.bvid) {
      self.conversation = existing
    } else {
      self.conversation = AgentConversation(
        accountID: scopeAccount,
        title: videoContext?.video.title ?? "新对话",
        scopeBvid: videoContext?.video.bvid,
        scopeTitle: videoContext?.video.title)
    }
  }

  func updateBindings(accountID: String?, videoContext: AgentVideoContext?) {
    let prevAccount = (self.accountID?.isEmpty == false) ? self.accountID! : "guest"
    let nextAccount = (accountID?.isEmpty == false) ? accountID! : "guest"
    self.accountID = accountID
    self.videoContext = videoContext
    if prevAccount != nextAccount && !isRunning {
      if let existing = AgentSessionStore.shared.latest(for: accountID, bvid: videoContext?.video.bvid) {
        conversation = existing
      } else {
        conversation = AgentConversation(
          accountID: nextAccount,
          title: videoContext?.video.title ?? "新对话",
          scopeBvid: videoContext?.video.bvid,
          scopeTitle: videoContext?.video.title)
      }
    }
  }

  func startNewConversation() {
    stop()
    let scopeAccount = (accountID?.isEmpty == false) ? accountID! : "guest"
    conversation = AgentConversation(
      accountID: scopeAccount,
      title: videoContext?.video.title ?? "新对话",
      scopeBvid: videoContext?.video.bvid,
      scopeTitle: videoContext?.video.title)
  }

  func selectConversation(_ target: AgentConversation) {
    stop()
    conversation = target
  }

  func stop() {
    activeTask?.cancel()
    activeTask = nil
    if isRunning {
      isRunning = false
      statusNote = nil
      if let idx = conversation.messages.indices.last, conversation.messages[idx].role == .assistant {
        for s in conversation.messages[idx].toolSteps.indices
        where conversation.messages[idx].toolSteps[s].status == .running {
          conversation.messages[idx].toolSteps[s].status = .cancelled
        }
      }
      persist()
    }
  }

  func send(
    text: String,
    attachFrame: Bool = false,
    config: AgentConfig,
    apiKey: String
  ) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !isRunning else { return }

    isRunning = true
    statusNote = attachFrame ? "正在截取当前视频画面…" : "正在思考…"

    activeTask = Task { [weak self] in
      guard let self else { return }
      defer {
        self.isRunning = false
        self.statusNote = nil
        self.activeTask = nil
        self.persist()
      }

      var frameData: Data?
      var capturedAt: Double?
      if attachFrame, let ctx = self.videoContext {
        if config.enableVision {
          do {
            frameData = try await ctx.captureCurrentFrameJPEG()
            capturedAt = ctx.currentSeconds
          } catch {
            self.statusNote = "截帧失败，改为纯文字提问：\(error.localizedDescription)"
          }
        }
      }

      let userMessage = AgentMessage(
        role: .user,
        text: trimmed,
        attachedFrameJPEG: frameData,
        attachedTimestamp: capturedAt)
      if self.conversation.messages.isEmpty, self.conversation.scopeBvid == nil {
        self.conversation.title = String(trimmed.prefix(24))
      }
      self.conversation.messages.append(userMessage)
      self.conversation.updatedAt = Date()
      self.persist()

      await self.runAgentLoop(config: config, apiKey: apiKey)
    }
  }

  // MARK: - Core Multi-Round Agent Loop

  private func runAgentLoop(config: AgentConfig, apiKey: String) async {
    let tools = AgentTools.schemas(hasVideoContext: videoContext != nil)
    let systemPrompt = buildSystemPrompt(config: config)
    let maxRounds = min(16, max(2, config.maxToolRounds))

    // One visible assistant bubble accumulates tool traces, rich cards, reasoning, and final reply.
    let assistantID = UUID()
    conversation.messages.append(AgentMessage(id: assistantID, role: .assistant))

    // Wire messages mirror the full protocol turn history for this execution.
    var wireHistory = buildWireHistory(excluding: assistantID)

    @MainActor final class RoundAccumulator {
      var insertedTextSeparator = false
      var insertedReasoningSeparator = false
    }

    for round in 0..<maxRounds {
      if Task.isCancelled { return }
      statusNote = round == 0 ? "正在思考…" : "正在整理工具结果（第 \(round + 1) 步）…"

      let acc = RoundAccumulator()

      do {
        let completion = try await AgentLLMClient.shared.stream(
          config: config,
          apiKey: apiKey,
          systemPrompt: systemPrompt,
          messages: wireHistory,
          tools: tools
        ) { [weak self] event in
          await MainActor.run {
            guard let self, let idx = self.conversation.messages.firstIndex(where: { $0.id == assistantID }) else {
              return
            }
            switch event {
            case .textDelta(let chunk):
              if !acc.insertedTextSeparator {
                acc.insertedTextSeparator = true
                if !self.conversation.messages[idx].text.isEmpty
                  && !self.conversation.messages[idx].text.hasSuffix("\n")
                {
                  self.conversation.messages[idx].text += "\n"
                }
              }
              self.conversation.messages[idx].text += chunk
            case .reasoningDelta(let chunk):
              if !acc.insertedReasoningSeparator {
                acc.insertedReasoningSeparator = true
                let prev = self.conversation.messages[idx].reasoning ?? ""
                if !prev.isEmpty && !prev.hasSuffix("\n") {
                  self.conversation.messages[idx].reasoning = prev + "\n"
                }
              }
              self.conversation.messages[idx].reasoning = (self.conversation.messages[idx].reasoning ?? "") + chunk
            case .completed:
              break
            }
          }
        }

        if Task.isCancelled { return }

        if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }) {
          if !completion.usage.isEmpty {
            var u = conversation.messages[idx].usage ?? AgentTokenUsage()
            u.add(completion.usage)
            conversation.messages[idx].usage = u
            conversation.totalUsage.add(completion.usage)
          }
        }

        if completion.toolCalls.isEmpty {
          if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }) {
            appendExtractedTimestampsIfNeeded(at: idx)
          }
          conversation.updatedAt = Date()
          return
        }

        // Record assistant's tool call request in wire history.
        wireHistory.append(AgentMessage(
          role: .assistant,
          text: completion.text,
          rawToolCalls: completion.toolCalls))

        // Execute each requested tool sequentially so status updates stay clear and ordered.
        for call in completion.toolCalls {
          if Task.isCancelled { return }
          let displayName = AgentTools.displayName(for: call.name)
          let argsSummary = AgentTools.summarizeArguments(call.arguments)
          statusNote = "正在执行：\(displayName)…"

          let step = AgentToolStep(
            id: call.id,
            name: call.name,
            displayName: displayName,
            argumentsSummary: argsSummary,
            status: .running,
            durationMs: nil,
            resultPreview: nil)
          if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }) {
            conversation.messages[idx].toolSteps.append(step)
          }

          let started = ContinuousClock.now
          let toolResultText: String
          do {
            let outcome = try await AgentTools.execute(
              call: call,
              videoContext: videoContext,
              accountID: accountID,
              permissionMode: config.permissionMode)
            let elapsed = started.duration(to: .now)
            let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            toolResultText = outcome.output

            if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }),
              let stepIdx = conversation.messages[idx].toolSteps.firstIndex(where: { $0.id == call.id })
            {
              conversation.messages[idx].toolSteps[stepIdx].status =
                outcome.pendingAction != nil ? .awaitingApproval : .succeeded
              conversation.messages[idx].toolSteps[stepIdx].durationMs = ms
              conversation.messages[idx].toolSteps[stepIdx].resultPreview = outcome.preview
              if !outcome.cards.isEmpty {
                conversation.messages[idx].cards.append(contentsOf: outcome.cards)
              }
              if let pending = outcome.pendingAction {
                conversation.messages[idx].pendingActions.append(pending)
              }
            }
          } catch {
            let elapsed = started.duration(to: .now)
            let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
            let message = error.localizedDescription
            toolResultText = "工具执行失败：\(message)"
            if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }),
              let stepIdx = conversation.messages[idx].toolSteps.firstIndex(where: { $0.id == call.id })
            {
              conversation.messages[idx].toolSteps[stepIdx].status = .failed
              conversation.messages[idx].toolSteps[stepIdx].durationMs = ms
              conversation.messages[idx].toolSteps[stepIdx].resultPreview = message
            }
          }

          wireHistory.append(AgentMessage(
            role: .tool,
            text: toolResultText,
            toolCallID: call.id,
            toolName: call.name))
          conversation.updatedAt = Date()
          persist()
        }
      } catch {
        if !Task.isCancelled, let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }) {
          conversation.messages[idx].errorMessage = error.localizedDescription
          conversation.updatedAt = Date()
        }
        return
      }
    }

    if let idx = conversation.messages.firstIndex(where: { $0.id == assistantID }),
      conversation.messages[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      conversation.messages[idx].text = "已达到最大工具调用轮次（\(maxRounds) 轮），请根据上面的结果继续追问。"
    }
  }

  // MARK: - Dry-Run Action Approval / Rejection / Undo

  func approveAction(messageID: UUID, actionID: UUID) {
    guard let msgIdx = conversation.messages.firstIndex(where: { $0.id == messageID }),
      let actIdx = conversation.messages[msgIdx].pendingActions.firstIndex(where: { $0.id == actionID }),
      conversation.messages[msgIdx].pendingActions[actIdx].isPending
    else { return }

    let action = conversation.messages[msgIdx].pendingActions[actIdx]
    conversation.messages[msgIdx].pendingActions[actIdx].state = .executing
    Task { [weak self] in
      guard let self else { return }
      do {
        let receipt = try await AgentTools.performMutation(
          toolName: action.toolName,
          argumentsJSON: action.argumentsJSON,
          accountID: self.accountID,
          undo: false)
        if let m = self.conversation.messages.firstIndex(where: { $0.id == messageID }),
          let a = self.conversation.messages[m].pendingActions.firstIndex(where: { $0.id == actionID })
        {
          self.conversation.messages[m].pendingActions[a].state = .executed(receipt)
          if let s = self.conversation.messages[m].toolSteps.firstIndex(where: { $0.id == action.toolCallID }) {
            self.conversation.messages[m].toolSteps[s].status = .succeeded
            self.conversation.messages[m].toolSteps[s].resultPreview = receipt
          }
          self.persist()
        }
        AppToast.show(receipt)
      } catch {
        if let m = self.conversation.messages.firstIndex(where: { $0.id == messageID }),
          let a = self.conversation.messages[m].pendingActions.firstIndex(where: { $0.id == actionID })
        {
          self.conversation.messages[m].pendingActions[a].state = .failed(error.localizedDescription)
          self.persist()
        }
        AppToast.show(error.localizedDescription)
      }
    }
  }

  func rejectAction(messageID: UUID, actionID: UUID) {
    guard let m = conversation.messages.firstIndex(where: { $0.id == messageID }),
      let a = conversation.messages[m].pendingActions.firstIndex(where: { $0.id == actionID }),
      conversation.messages[m].pendingActions[a].isPending
    else { return }
    let callID = conversation.messages[m].pendingActions[a].toolCallID
    conversation.messages[m].pendingActions[a].state = .rejected
    if let s = conversation.messages[m].toolSteps.firstIndex(where: { $0.id == callID }) {
      conversation.messages[m].toolSteps[s].status = .cancelled
      conversation.messages[m].toolSteps[s].resultPreview = "用户已取消"
    }
    persist()
  }

  func undoAction(messageID: UUID, actionID: UUID) {
    guard let msgIdx = conversation.messages.firstIndex(where: { $0.id == messageID }),
      let actIdx = conversation.messages[msgIdx].pendingActions.firstIndex(where: { $0.id == actionID }),
      conversation.messages[msgIdx].pendingActions[actIdx].canUndo
    else { return }

    let action = conversation.messages[msgIdx].pendingActions[actIdx]
    conversation.messages[msgIdx].pendingActions[actIdx].state = .executing
    Task { [weak self] in
      guard let self else { return }
      do {
        let receipt = try await AgentTools.performMutation(
          toolName: action.toolName,
          argumentsJSON: action.argumentsJSON,
          accountID: self.accountID,
          undo: true)
        if let m = self.conversation.messages.firstIndex(where: { $0.id == messageID }),
          let a = self.conversation.messages[m].pendingActions.firstIndex(where: { $0.id == actionID })
        {
          self.conversation.messages[m].pendingActions[a].state = .undone(receipt)
          self.persist()
        }
        AppToast.show(receipt)
      } catch {
        if let m = self.conversation.messages.firstIndex(where: { $0.id == messageID }),
          let a = self.conversation.messages[m].pendingActions.firstIndex(where: { $0.id == actionID })
        {
          self.conversation.messages[m].pendingActions[a].state = .failed("撤销失败：\(error.localizedDescription)")
          self.persist()
        }
        AppToast.show(error.localizedDescription)
      }
    }
  }

  func applySkipSegmentsCard(messageID: UUID, cardID: UUID) {
    guard let ctx = videoContext,
      let m = conversation.messages.firstIndex(where: { $0.id == messageID }),
      let c = conversation.messages[m].cards.firstIndex(where: { $0.id == cardID }),
      case .skipSegments(let id, let bvid, var items) = conversation.messages[m].cards[c]
    else { return }
    let added = ctx.applySkipSegments(items)
    for i in items.indices { items[i].applied = true }
    conversation.messages[m].cards[c] = .skipSegments(id: id, bvid: bvid, items: items)
    persist()
    AppToast.show(added > 0 ? "已应用 \(added) 个跳过片段" : "片段已在播放器中生效")
  }

  // MARK: - Helpers

  private func buildWireHistory(excluding assistantID: UUID) -> [AgentMessage] {
    var result: [AgentMessage] = []
    let recent = conversation.messages.filter { $0.id != assistantID && $0.role != .tool }.suffix(16)
    for msg in recent {
      let cleanText = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
      if msg.role == .assistant && cleanText.isEmpty && msg.errorMessage != nil { continue }
      if msg.role == .user && cleanText.isEmpty && msg.attachedFrameJPEG == nil { continue }
      // Avoid consecutive same-role messages so Anthropic strict alternation always succeeds.
      if let last = result.last, last.role == msg.role {
        if msg.role == .user {
          var merged = last
          merged.text += "\n" + msg.text
          if msg.attachedFrameJPEG != nil { merged.attachedFrameJPEG = msg.attachedFrameJPEG }
          result[result.count - 1] = merged
        } else {
          var merged = last
          merged.text += "\n" + msg.text
          result[result.count - 1] = merged
        }
      } else {
        result.append(AgentMessage(
          id: msg.id, role: msg.role, text: msg.text,
          attachedFrameJPEG: msg.attachedFrameJPEG, attachedTimestamp: msg.attachedTimestamp))
      }
    }
    return result
  }

  private func buildSystemPrompt(config: AgentConfig) -> String {
    var parts: [String] = [
      """
      你是内置在「轻哩 LiLite」（B 站 iOS 客户端）里的 AI Agent 助手。
      核心原则：
      1. 回答使用简洁、清晰的中文，善用条理化要点，不啰嗦。
      2. 凡是涉及视频事实、字幕内容、评论区观点、搜索或用户收藏/稍后再看数据时，优先调用对应工具查证，不要凭空编造。
      3. 引用视频中的具体时刻时，统一使用 [MM:SS] 或 [H:MM:SS] 格式（例如 [03:25]），客户端会自动将其转为可点击跳转的按钮。
      4. 引用其他视频时，附上准确 BV 号（如 BV1xx411c7mD）。
      5. 当用户要求「找广告/恰饭/跳过片头片尾」时，先读取字幕定位起止秒数，再调用 mark_skip_segments 写入播放器进度条。
      6. 写入/修改用户 B 站数据（稍后再看、点赞、收藏）时，直接调用相应工具；客户端会根据用户权限模式自动处理确认预览。
      """
    ]
    if let ctx = videoContext {
      parts.append("""
      当前视频上下文：
      - 标题：\(ctx.video.title)
      - BV 号：\(ctx.video.bvid)
      - UP 主：\(ctx.video.owner?.name ?? "未知")\(ctx.video.owner?.mid.map { "（UID \($0)）" } ?? "")
      - 当前播放进度：\(clockText(ctx.currentSeconds))（\(Int(ctx.currentSeconds)) 秒）/ 总时长 \(clockText(ctx.durationSeconds))
      当用户问“这里/刚才/这个视频/画面里”时，默认指向上述当前视频。
      """)
    } else {
      parts.append("当前处于全局 Agent 模式（不在具体视频页内）。")
    }
    let persona = config.systemPersona.trimmingCharacters(in: .whitespacesAndNewlines)
    if !persona.isEmpty {
      parts.append("用户个性化偏好：\n\(persona)")
    }
    return parts.joined(separator: "\n\n")
  }

  /// Extracts `[MM:SS]` / `[H:MM:SS]` citations from the assistant reply into clickable seek chips when in a video.
  private func appendExtractedTimestampsIfNeeded(at idx: Int) {
    guard let ctx = videoContext else { return }
    let text = conversation.messages[idx].text
    guard !text.isEmpty else { return }
    let pattern = #"\[(\d{1,2}:\d{2}(?::\d{2})?)\]([^\n\r]{0,28})"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
    let nsText = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
    guard !matches.isEmpty else { return }

    var seen = Set<Int>()
    var items: [AgentTimestampItem] = []
    let maxDuration = ctx.durationSeconds > 0 ? ctx.durationSeconds : Double.greatestFiniteMagnitude

    for m in matches {
      let timeStr = nsText.substring(with: m.range(at: 1))
      guard let sec = SubtitleDocument.instant(timeStr), sec <= maxDuration else { continue }
      let bucket = Int(sec.rounded())
      guard seen.insert(bucket).inserted else { continue }
      let rawLabel = m.range(at: 2).location != NSNotFound ? nsText.substring(with: m.range(at: 2)) : ""
      let cleaned = rawLabel
        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "：:-—•*#()（）")))
      let label = cleaned.isEmpty ? "跳转 \(timeStr)" : String(cleaned.prefix(18))
      items.append(AgentTimestampItem(seconds: sec, label: label))
      if items.count >= 8 { break }
    }
    guard !items.isEmpty else { return }
    conversation.messages[idx].cards.append(.timestamps(id: UUID(), items: items))
  }

  private func persist() {
    guard !conversation.messages.isEmpty else { return }
    AgentSessionStore.shared.save(conversation)
  }
}
