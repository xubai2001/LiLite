import Foundation
import SwiftUI

/// High-frequency SSE streaming buffer observed ONLY by the active streaming assistant bubble,
/// avoiding whole-conversation array mutations and full LazyVStack diffs on every LLM token.
@MainActor final class AgentStreamBuffer: ObservableObject {
  @Published var messageID: UUID?
  @Published var text = ""
  @Published var reasoning = ""

  func clear() {
    if messageID != nil { messageID = nil }
    if !text.isEmpty { text = "" }
    if !reasoning.isEmpty { reasoning = "" }
  }
}

/// Drives multi-step Agent reasoning, streaming text/thinking deltas, tool execution,
/// Dry-Run approval/undo, and automatic persistence via `AgentSessionStore`.
@MainActor final class AgentRunner: ObservableObject {
  @Published var conversation: AgentConversation
  @Published private(set) var isRunning = false
  @Published var statusNote: String?
  let streamBuffer = AgentStreamBuffer()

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

  private func commitStreamBuffer(for id: UUID) {
    guard streamBuffer.messageID == id else { return }
    if let idx = conversation.messages.firstIndex(where: { $0.id == id }) {
      if !streamBuffer.text.isEmpty {
        conversation.messages[idx].text = streamBuffer.text
      }
      if !streamBuffer.reasoning.isEmpty {
        conversation.messages[idx].reasoning = streamBuffer.reasoning
      }
    }
    streamBuffer.clear()
  }

  func stop() {
    activeTask?.cancel()
    activeTask = nil
    if let activeID = streamBuffer.messageID {
      commitStreamBuffer(for: activeID)
    } else {
      streamBuffer.clear()
    }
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
        if let activeID = self.streamBuffer.messageID {
          self.commitStreamBuffer(for: activeID)
        } else {
          self.streamBuffer.clear()
        }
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

  private var effectiveVideoContext: AgentVideoContext? {
    videoContext ?? AgentAppBridge.shared.activeVideoContext
  }

  private func runAgentLoop(config: AgentConfig, apiKey: String) async {
    let activeCtx = effectiveVideoContext
    let tools = AgentTools.schemas(hasVideoContext: activeCtx != nil)
    let systemPrompt = buildSystemPrompt(config: config)
    let maxRounds = min(16, max(2, config.maxToolRounds))

    // One visible assistant bubble accumulates tool traces, rich cards, reasoning, and final reply.
    let assistantID = UUID()
    conversation.messages.append(AgentMessage(id: assistantID, role: .assistant))

    // Wire messages mirror the full protocol turn history for this execution.
    var wireHistory = buildWireHistory(excluding: assistantID)

    @MainActor final class RoundAccumulator {
      var text: String
      var reasoning: String
      var insertedTextSeparator = false
      var insertedReasoningSeparator = false
      var lastFlush: TimeInterval = 0
      var pendingFlush: Task<Void, Never>?

      init(text: String, reasoning: String) {
        self.text = text
        self.reasoning = reasoning
      }

      func cancelPending() {
        pendingFlush?.cancel()
        pendingFlush = nil
      }
    }

    for round in 0..<maxRounds {
      if Task.isCancelled { return }
      statusNote = round == 0 ? "正在思考…" : "正在整理工具结果（第 \(round + 1) 步）…"

      let baseIdx = conversation.messages.firstIndex(where: { $0.id == assistantID })
      let acc = RoundAccumulator(
        text: baseIdx.map { conversation.messages[$0].text } ?? "",
        reasoning: baseIdx.flatMap { conversation.messages[$0].reasoning } ?? ""
      )
      streamBuffer.messageID = assistantID
      streamBuffer.text = acc.text
      streamBuffer.reasoning = acc.reasoning

      do {
        let completion = try await AgentLLMClient.shared.stream(
          config: config,
          apiKey: apiKey,
          systemPrompt: systemPrompt,
          messages: wireHistory,
          tools: tools
        ) { [weak self] event in
          await MainActor.run {
            guard let self else { return }
            switch event {
            case .textDelta(let chunk):
              if !acc.insertedTextSeparator {
                acc.insertedTextSeparator = true
                if !acc.text.isEmpty && !acc.text.hasSuffix("\n") {
                  acc.text += "\n"
                }
              }
              acc.text += chunk
            case .reasoningDelta(let chunk):
              if !acc.insertedReasoningSeparator {
                acc.insertedReasoningSeparator = true
                if !acc.reasoning.isEmpty && !acc.reasoning.hasSuffix("\n") {
                  acc.reasoning += "\n"
                }
              }
              acc.reasoning += chunk
            case .completed:
              acc.cancelPending()
              self.streamBuffer.text = acc.text
              self.streamBuffer.reasoning = acc.reasoning
              return
            }

            let now = ProcessInfo.processInfo.systemUptime
            if now - acc.lastFlush >= 0.075 {
              acc.lastFlush = now
              acc.cancelPending()
              self.streamBuffer.text = acc.text
              self.streamBuffer.reasoning = acc.reasoning
            } else if acc.pendingFlush == nil {
              acc.pendingFlush = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(75))
                guard !Task.isCancelled, let self else { return }
                acc.pendingFlush = nil
                acc.lastFlush = ProcessInfo.processInfo.systemUptime
                self.streamBuffer.text = acc.text
                self.streamBuffer.reasoning = acc.reasoning
              }
            }
          }
        }

        acc.cancelPending()
        streamBuffer.text = acc.text
        streamBuffer.reasoning = acc.reasoning
        commitStreamBuffer(for: assistantID)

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
              videoContext: effectiveVideoContext,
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
    guard let ctx = effectiveVideoContext,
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

  func undoSettingsChange(messageID: UUID, cardID: UUID, receiptID: UUID) {
    guard let m = conversation.messages.firstIndex(where: { $0.id == messageID }),
      let c = conversation.messages[m].cards.firstIndex(where: { $0.id == cardID }),
      case .settingsChanged(let id, let storedReceipt, let items, let undone) = conversation.messages[m].cards[c],
      !undone
    else { return }
    let ok = AgentAppSettings.shared.undo(receiptID: receiptID)
    if ok {
      conversation.messages[m].cards[c] = .settingsChanged(
        id: id, receiptID: storedReceipt, items: items, undone: true)
      persist()
      AppToast.show("已撤销本次 \(items.count) 项设置更改")
    } else {
      AppToast.show("该设置变更已过期或已被撤销")
    }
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
      你是内置在「轻哩 LiLite」（B 站 iOS 26 客户端）里的全能 AI Agent 助手，拥有直接接管和操作整个软件的能力。
      核心能力与执行原则：
      1. 回答使用简洁、清晰的中文，善用条理化要点，不啰嗦。
      2. 【接管应用设置】只要用户提出任何偏好或软件设置需求（如深色/纯黑主题、换主题色、120Hz、底部 Dock 收起、默认倍速/画质/内核、后台播放/画中画、空降助手、弹幕透明度/区域/过滤、推荐/评论/动态过滤、搜索热搜、未读角标等），直接先调用 list_app_settings 确认精确 key，再调用 update_app_settings 一次性批量完成修改，不要让用户自己手动点设置菜单！
      3. 【接管页面与播放控制】用户要求打开某个页面、切换 Tab、看某个视频/UP主/直播间、控制播放器（播放/暂停/倍速/跳转/音量/画质/字幕/弹幕/全屏/切分P）、设睡眠定时关闭、控制听视频队列、切换账号或清理缓存时，直接调用对应工具立即执行（navigate_app / control_player / manage_sleep_timer / control_listen_queue / manage_accounts / clear_app_cache）。
      4. 【查证事实】凡涉及视频内容、字幕、评论、弹幕、搜索、动态、直播、关注/粉丝、历史或收藏夹，优先调用对应工具查证，不要凭空编造。
      5. 【时间戳与视频引用】引用视频时刻统一用 [MM:SS] 或 [H:MM:SS] 格式（如 [03:25]）；引用视频附上准确 BV 号。找广告/恰饭时先看字幕，再调用 mark_skip_segments 写入进度条。
      6. 【B 站账号写操作】点赞、投币、一键三连、收藏、新建收藏夹、稍后再看、关注/取关/拉黑、发评论、发弹幕、暂停/删除观看历史时，直接调用相应工具；客户端会自动按用户权限模式处理预览确认和撤销。
      7. 【轻哩软件知识库与防幻觉】当用户询问轻哩自身功能、“某某设置在哪里改”、哪些设置只能手动修改、播放器/系统限制、故障排查或 Agent 自身能力时，先调用 `search_app_knowledge` 按主题和关键词检索对应章节再作答（回答“在哪里设置”优先给「设置 › 一级 › 二级」路径；实际帮用户改设置仍以 `list_app_settings` 为准）。知识库和实时工具均未提及的功能或入口，直接说明“不确定/当前版本未包含”，禁止编造菜单路径或虚构功能。

      \(AgentKnowledgeBase.compactPromptIndex)
      """
    ]
    if let ctx = effectiveVideoContext {
      parts.append("""
      当前视频上下文：
      - 标题：\(ctx.video.title)
      - BV 号：\(ctx.video.bvid)
      - UP 主：\(ctx.video.owner?.name ?? "未知")\(ctx.video.owner?.mid.map { "（UID \($0)）" } ?? "")
      - 当前播放进度：\(clockText(ctx.currentSeconds))（\(Int(ctx.currentSeconds)) 秒）/ 总时长 \(clockText(ctx.durationSeconds))
      当用户问“这里/刚才/这个视频/画面里”或要求调倍速/切画质/开关弹幕/发弹幕/三连时，默认指向上述当前视频。
      """)
    } else {
      parts.append("当前处于全局 Agent 模式（可控制整个应用设置、页面跳转、听视频、睡眠定时、账号切换与所有 B 站读写操作）。")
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
