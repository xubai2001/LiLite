import SwiftUI
import UIKit

/// Full-featured Agent chat screen supporting both global navigation (from 我的)
/// and video-contextual half-sheet mode (from DetailView).
struct AgentChatView: View {
  let videoContext: AgentVideoContext?
  let isSheet: Bool
  var initialPrompt: String? = nil

  @EnvironmentObject private var accounts: AccountContext
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var sessionStore = AgentSessionStore.shared
  @StateObject private var runner: AgentRunner

  @State private var config = AgentConfig()
  @State private var hasAPIKey = false
  @State private var draft = ""
  @State private var attachFrame = false
  @State private var showingSettings = false
  @State private var showingHistory = false
  @State private var pushedVideo: Video?
  @State private var pushedLink: SharedLink?
  @State private var consumedInitialPrompt = false
  @FocusState private var inputFocused: Bool

  init(videoContext: AgentVideoContext? = nil, isSheet: Bool = false, initialPrompt: String? = nil) {
    self.videoContext = videoContext
    self.isSheet = isSheet
    self.initialPrompt = initialPrompt
    _runner = StateObject(wrappedValue: AgentRunner(accountID: videoContext?.accountID, videoContext: videoContext))
  }

  private var accountID: String? { accounts.state.active }

  var body: some View {
    Group {
      if isSheet {
        PiliNavigationStack { contentBody }
      } else {
        contentBody
      }
    }
  }

  private var contentBody: some View {
    messageList
      .background(Color(uiColor: .systemGroupedBackground))
      .safeAreaBar(edge: .top, spacing: 0) {
        if !hasAPIKey || videoContext != nil {
          VStack(spacing: 8) {
            if !hasAPIKey {
              unconfiguredBanner
            }
            if let ctx = videoContext {
              videoContextBar(ctx)
            }
          }
          .padding(.horizontal, 14)
          .padding(.top, 6)
          .padding(.bottom, 4)
        }
      }
      .safeAreaBar(edge: .bottom, spacing: 0) {
        composerBar
      }
    .navigationTitle(videoContext != nil ? "视频 AI 助手" : "AI Agent")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        if isSheet {
          Button("关闭") { dismiss() }
        }
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button {
          showingHistory = true
        } label: {
          Image(systemName: "clock.arrow.circlepath")
        }
        .accessibilityLabel("历史对话")

        Button {
          TouchFeedback.light()
          runner.startNewConversation()
        } label: {
          Image(systemName: "square.and.pencil")
        }
        .accessibilityLabel("新对话")

        Button {
          showingSettings = true
        } label: {
          Image(systemName: "slider.horizontal.3")
        }
        .accessibilityLabel("Agent 设置")
      }
    }
    .navigationDestination(item: $pushedVideo) { video in
      DetailView(initial: video)
    }
    .navigationDestination(item: $pushedLink) { link in
      LinkDestination(item: link)
    }
    .piliSheet(isPresented: $showingSettings, onDismiss: { reloadConfig() }) {
      PiliNavigationStack {
        AgentSettingsView()
          .toolbar {
            ToolbarItem(placement: .confirmationAction) {
              Button("完成") { showingSettings = false }
            }
          }
      }
    }
    .piliSheet(isPresented: $showingHistory) {
      AgentHistorySheet(
        accountID: accountID,
        currentID: runner.conversation.id,
        select: { convo in
          runner.selectConversation(convo)
          showingHistory = false
        },
        createNew: {
          runner.startNewConversation()
          showingHistory = false
        })
    }
    .onAppear {
      reloadConfig()
      runner.updateBindings(accountID: accountID, videoContext: videoContext)
      sessionStore.activate(accountID: accountID)
      if let prompt = initialPrompt, !prompt.isEmpty, !consumedInitialPrompt, hasAPIKey {
        consumedInitialPrompt = true
        sendPrompt(prompt, withFrame: false)
      }
    }
    .onChange(of: accounts.state.active) { _, next in
      reloadConfig()
      runner.updateBindings(accountID: next, videoContext: videoContext)
      sessionStore.activate(accountID: next)
    }
    .onChange(of: "\(videoContext?.video.bvid ?? ""):\(videoContext?.cid ?? 0)") { _, _ in
      runner.updateBindings(accountID: accountID, videoContext: videoContext)
    }
    .onDisappear {
      if isSheet { runner.stop() }
    }
  }

  // MARK: - Top Banners

  private var unconfiguredBanner: some View {
    HStack(spacing: 10) {
      Image(systemName: "key.fill").foregroundStyle(.orange)
      VStack(alignment: .leading, spacing: 2) {
        Text("尚未配置模型 API Key").font(.subheadline.weight(.semibold))
        Text("支持 DeepSeek、OpenAI、Claude、Gemini 及自定义兼容接口")
          .font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Button("去配置") { showingSettings = true }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.glassProminent)
    }
    .padding(.horizontal, 14).padding(.vertical, 10)
    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }

  private func videoContextBar(_ ctx: AgentVideoContext) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "play.rectangle.fill")
        .font(.caption).foregroundStyle(Color.accentColor)
      Text(ctx.video.title)
        .font(.caption.weight(.medium)).lineLimit(1)
        .foregroundStyle(.primary)
      Spacer(minLength: 6)
      Text(clockText(ctx.currentSeconds))
        .font(.caption2.monospacedDigit().weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
    }
    .padding(.horizontal, 13).padding(.vertical, 7)
    .glassEffect(.regular, in: Capsule())
  }

  // MARK: - Message Feed

  @State private var userScrolledAway = false
  @State private var lastAutoScroll: TimeInterval = 0

  private var messageList: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          if runner.conversation.visibleMessages.isEmpty {
            emptyStateView
          } else {
            let visible = runner.conversation.visibleMessages
            let lastID = visible.last?.id
            ForEach(visible) { message in
              AgentMessageBubble(
                message: message,
                isStreaming: runner.isRunning && message.id == lastID,
                streamBuffer: runner.streamBuffer,
                inVideoContext: videoContext != nil,
                onSeek: { seconds in
                  TouchFeedback.light()
                  videoContext?.seekAction(seconds)
                  AppToast.show("已跳转至 \(clockText(seconds))")
                },
                onOpenVideo: { card in
                  pushedVideo = card.toVideo()
                },
                onOpenLink: { link in
                  pushedLink = link
                },
                onApplySkipSegments: { cardID in
                  runner.applySkipSegmentsCard(messageID: message.id, cardID: cardID)
                },
                onUndoSettings: { cardID, receiptID in
                  runner.undoSettingsChange(messageID: message.id, cardID: cardID, receiptID: receiptID)
                },
                onApproveAction: { actionID in
                  runner.approveAction(messageID: message.id, actionID: actionID)
                },
                onRejectAction: { actionID in
                  runner.rejectAction(messageID: message.id, actionID: actionID)
                },
                onUndoAction: { actionID in
                  runner.undoAction(messageID: message.id, actionID: actionID)
                }
              )
              .id(message.id)
            }
          }
          if let status = runner.statusNote, runner.isRunning {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text(status).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .id("agent.status.tail")
          }
          Color.clear.frame(height: 6).id("agent.bottom")
            .onAppear { userScrolledAway = false }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
      }
      .scrollDismissesKeyboard(.interactively)
      .simultaneousGesture(
        DragGesture(minimumDistance: 12).onChanged { drag in
          if drag.translation.height > 12 { userScrolledAway = true }
        }
      )
      .onChange(of: runner.conversation.messages.count) { _, _ in
        userScrolledAway = false
        withAnimation(.easeOut(duration: 0.2)) {
          proxy.scrollTo("agent.bottom", anchor: .bottom)
        }
      }
      .onReceive(runner.streamBuffer.$text) { text in
        guard runner.isRunning, !userScrolledAway, !text.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastAutoScroll >= 0.12 else { return }
        lastAutoScroll = now
        proxy.scrollTo("agent.bottom", anchor: .bottom)
      }
    }
  }

  private var emptyStateView: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Image(systemName: "sparkles")
            .font(.title2.weight(.semibold))
            .foregroundStyle(Color.accentColor)
          Text(videoContext != nil ? "随看随问 · 视频 AI 助手" : "轻哩 AI Agent")
            .font(.title3.weight(.bold))
        }
        Text(
          videoContext != nil
            ? "可以直接读取当前视频字幕、弹幕、评论与画面帧，支持实时控制播放、画质字幕、时间戳跳转与 AI 跳广告。"
            : "一句话接管轻哩：自动修改 100+ 项软件设置、跳转任意页面、控播放器/定时关闭/听视频，以及搜视频、看动态与管理 B 站账号数据。"
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        HStack(spacing: 6) {
          Label(config.effectiveModel.isEmpty ? config.provider.title : config.effectiveModel, systemImage: "cpu")
          Text("·")
          Text(config.permissionMode.title)
        }
        .font(.caption)
        .foregroundStyle(.tertiary)
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

      VStack(alignment: .leading, spacing: 8) {
        Text("快捷指令").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
        ForEach(quickPrompts, id: \.title) { preset in
          Button {
            TouchFeedback.light()
            sendPrompt(preset.prompt, withFrame: preset.attachFrame)
          } label: {
            HStack(spacing: 12) {
              Image(systemName: preset.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(preset.color)
                .frame(width: 28, height: 28)
                .background(preset.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              VStack(alignment: .leading, spacing: 2) {
                Text(preset.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                Text(preset.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
              }
              Spacer(minLength: 4)
              Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
          .buttonStyle(.plain)
          .disabled(runner.isRunning)
        }
      }
    }
    .padding(.top, 6)
  }

  private struct QuickPrompt {
    let title: String
    let subtitle: String
    let prompt: String
    let symbol: String
    let color: Color
    let attachFrame: Bool
  }

  private var quickPrompts: [QuickPrompt] {
    if let ctx = videoContext {
      var list: [QuickPrompt] = [
        QuickPrompt(
          title: "总结视频核心要点",
          subtitle: "读取字幕生成带 [MM:SS] 时间戳的结构化大纲",
          prompt: "请读取这个视频的字幕（如果没有字幕则看简介和官方总结），帮我总结核心观点和带 [MM:SS] 时间戳的分段要点。",
          symbol: "list.bullet.indent", color: .blue, attachFrame: false),
        QuickPrompt(
          title: "详解当前播放片段（\(clockText(ctx.currentSeconds))）",
          subtitle: "结合当前进度前后字幕和弹幕解释这里在讲什么",
          prompt: "请读取当前播放位置（约 \(Int(ctx.currentSeconds)) 秒）前后的字幕和弹幕，帮我通俗解释这一段讲了什么重点。",
          symbol: "waveform.and.magnifyingglass", color: .teal, attachFrame: false),
        QuickPrompt(
          title: "识别恰饭 / 广告并标记跳过",
          subtitle: "分析字幕定位商单广告区间，写入播放器跳过条",
          prompt: "请读取当前视频字幕，检查有没有恰饭广告、推广或冗长片头片尾；如果有，请调用 mark_skip_segments 标记出来并说明起止时间。",
          symbol: "forward.end.fill", color: .purple, attachFrame: false),
        QuickPrompt(
          title: "总结评论区风向与神评",
          subtitle: "抓取高赞评论，提炼大家在夸、吐槽或补充什么",
          prompt: "请读取这个视频的热门评论，帮我总结评论区的主流观点、争议点和最有价值的补充信息。",
          symbol: "text.bubble.fill", color: .orange, attachFrame: false),
      ]
      if config.enableVision {
        list.insert(
          QuickPrompt(
            title: "看懂当前画面（多模态截帧）",
            subtitle: "截取此刻视频画面并结合上下文讲解细节",
            prompt: "我附带了当前播放时刻的画面截图，请帮我解释画面里展示的内容、文字/公式/图表或关键细节。",
            symbol: "eye.fill", color: .pink, attachFrame: true),
          at: 1)
      }
      return list
    } else {
      return [
        QuickPrompt(
          title: "一键调成最佳观影配置",
          subtitle: "开启 120Hz、空降助手、自动后台播放与纯黑深色",
          prompt: "请帮我把应用设置成最佳观影体验：开启强制 120Hz 高刷新率、开启空降助手自动跳过广告、开启后台继续播放、开启弹幕合并重复刷屏并将弹幕不透明度调到 0.75。",
          symbol: "slider.horizontal.3", color: .indigo, attachFrame: false),
        QuickPrompt(
          title: "检查当前软件状态与设置",
          subtitle: "查看账号、缓存占用、定时关闭及核心播放配置",
          prompt: "帮我检查一下轻哩当前的全局运行状态、登录账号、本地缓存大小和核心播放/外观设置。",
          symbol: "gauge.with.dots.needle.67percent", color: .teal, attachFrame: false),
        QuickPrompt(
          title: "看看关注动态与今日热门",
          subtitle: "拉取关注 UP 最新投稿动态或全站热门精选",
          prompt: "帮我看看关注 UP 主最近发布的视频动态（如未登录就看今天全站热门），挑 3 个最值得看的推荐给我。",
          symbol: "flame.fill", color: .red, attachFrame: false),
        QuickPrompt(
          title: "整理我的稍后再看",
          subtitle: "查看稍后再看列表，分类归档并挑出必看视频",
          prompt: "请查看我的稍后再看列表，按主题归类，并挑出最值得先看的 3 个视频。",
          symbol: "clock.fill", color: .orange, attachFrame: false),
      ]
    }
  }

  // MARK: - Composer Bar

  private var composerBar: some View {
    VStack(spacing: 8) {
      if attachFrame && videoContext != nil {
        HStack(spacing: 6) {
          Image(systemName: "camera.viewfinder").font(.caption).foregroundStyle(Color.accentColor)
          Text("发送时将自动截取当前画面发给多模态模型")
            .font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button { attachFrame = false } label: {
            Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
          }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(.regular.tint(Color.accentColor.opacity(0.16)), in: Capsule())
        .padding(.horizontal, 14)
      }

      GlassEffectContainer(spacing: 8) {
        HStack(alignment: .bottom, spacing: 8) {
          if videoContext != nil && config.enableVision {
            Button {
              TouchFeedback.light()
              attachFrame.toggle()
            } label: {
              Image(systemName: attachFrame ? "camera.fill" : "camera")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(attachFrame ? Color.white : Color.primary)
                .frame(width: 40, height: 40)
                .glassEffect(
                  .regular.tint(attachFrame ? Color.accentColor : nil).interactive(true),
                  in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("附带当前视频画面")
          }

          TextField(
            videoContext != nil ? "问视频、调倍速画质、改设置或跳时间点…" : "改设置、跳页面、控播放、搜视频…",
            text: $draft,
            axis: .vertical
          )
          .lineLimit(1...5)
          .focused($inputFocused)
          .padding(.horizontal, 14).padding(.vertical, 10)
          .glassEffect(
            .regular.interactive(true),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))

          if runner.isRunning {
            Button {
              TouchFeedback.light()
              runner.stop()
            } label: {
              Image(systemName: "stop.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .glassEffect(.regular.tint(Color.red).interactive(true), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止生成")
          } else {
            let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button {
              TouchFeedback.light()
              let text = draft
              let withFrame = attachFrame
              draft = ""
              attachFrame = false
              inputFocused = false
              sendPrompt(text, withFrame: withFrame)
            } label: {
              Image(systemName: "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(canSend ? Color.white : Color.secondary)
                .frame(width: 40, height: 40)
                .glassEffect(
                  .regular.tint(canSend ? Color.accentColor : nil).interactive(canSend),
                  in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("发送")
          }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
      }
    }
  }

  private func reloadConfig() {
    let loaded = AgentConfig.load(for: accountID)
    config = loaded
    hasAPIKey = !AgentSecrets.apiKey(for: accountID, provider: loaded.provider).isEmpty
  }

  private func sendPrompt(_ text: String, withFrame: Bool) {
    let currentConfig = AgentConfig.load(for: accountID)
    let key = AgentSecrets.apiKey(for: accountID, provider: currentConfig.provider)
    config = currentConfig
    hasAPIKey = !key.isEmpty
    guard !key.isEmpty else {
      showingSettings = true
      return
    }
    runner.send(text: text, attachFrame: withFrame, config: currentConfig, apiKey: key)
  }
}

// MARK: - Message Bubble & Rich Components

private struct AgentMessageBubble: View {
  let message: AgentMessage
  let isStreaming: Bool
  let streamBuffer: AgentStreamBuffer
  let inVideoContext: Bool
  let onSeek: (Double) -> Void
  let onOpenVideo: (AgentVideoCard) -> Void
  let onOpenLink: (SharedLink) -> Void
  let onApplySkipSegments: (UUID) -> Void
  let onUndoSettings: (UUID, UUID) -> Void
  let onApproveAction: (UUID) -> Void
  let onRejectAction: (UUID) -> Void
  let onUndoAction: (UUID) -> Void

  @State private var showReasoning = false
  @State private var showTools = false

  var body: some View {
    if message.role == .user {
      userBubble
    } else {
      assistantBubble
    }
  }

  private static let frameImageCache: NSCache<NSUUID, UIImage> = {
    let c = NSCache<NSUUID, UIImage>()
    c.countLimit = 48
    return c
  }()

  private func cachedFrameImage(id: UUID, data: Data) -> UIImage? {
    let key = id as NSUUID
    if let hit = Self.frameImageCache.object(forKey: key) { return hit }
    guard let decoded = UIImage(data: data) else { return nil }
    Self.frameImageCache.setObject(decoded, forKey: key)
    return decoded
  }

  private var userBubble: some View {
    HStack {
      Spacer(minLength: 42)
      VStack(alignment: .trailing, spacing: 6) {
        if let jpeg = message.attachedFrameJPEG, let uiImage = cachedFrameImage(id: message.id, data: jpeg) {
          ZStack(alignment: .bottomTrailing) {
            Image(uiImage: uiImage)
              .resizable().scaledToFill()
              .frame(width: 180, height: 102)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let t = message.attachedTimestamp {
              Text(clockText(t))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.black.opacity(0.6), in: Capsule())
                .padding(6)
            }
          }
        }
        Text(message.text)
          .font(.subheadline)
          .foregroundStyle(.white)
          .textSelection(.enabled)
          .padding(.horizontal, 13).padding(.vertical, 9)
          .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
    }
  }

  private var assistantBubble: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !message.toolSteps.isEmpty {
        toolTraceSection
      }
      if isStreaming {
        AgentStreamingAssistantContent(
          messageID: message.id,
          fallbackText: message.text,
          fallbackReasoning: message.reasoning ?? "",
          buffer: streamBuffer,
          showReasoning: $showReasoning
        )
      } else {
        if let reasoning = message.reasoning, !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          reasoningSection(reasoning)
        }
        if !message.text.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            markdownText(id: message.id, raw: message.text)
              .font(.subheadline)
              .foregroundStyle(.primary)
              .textSelection(.enabled)
              .environment(\.openURL, OpenURLAction { url in
                if let parsed = SharedLink.parse(url.absoluteString) {
                  onOpenLink(parsed)
                  return .handled
                }
                return .systemAction
              })

            HStack(spacing: 12) {
              Button {
                UIPasteboard.general.string = message.text
                AppToast.show("已复制回复")
              } label: {
                Label("复制", systemImage: "doc.on.doc").font(.caption2)
              }
              .buttonStyle(.plain).foregroundStyle(.secondary)

              if let usage = message.usage, !usage.isEmpty {
                Spacer(minLength: 4)
                Text(usage.compactSummary)
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.tertiary)
              }
            }
          }
          .padding(.horizontal, 13).padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
      }

      if let error = message.errorMessage {
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
          Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }

      ForEach(message.cards) { card in
        richCardView(card)
      }

      ForEach(message.pendingActions) { action in
        pendingActionCard(action)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var toolTraceSection: some View {
    let runningCount = message.toolSteps.filter { $0.status == .running }.count
    let failedCount = message.toolSteps.filter { $0.status == .failed }.count
    return VStack(alignment: .leading, spacing: 6) {
      Button {
        withAnimation(.snappy(duration: 0.2)) { showTools.toggle() }
      } label: {
        HStack(spacing: 6) {
          if runningCount > 0 {
            ProgressView().controlSize(.mini)
          } else {
            Image(systemName: failedCount > 0 ? "wrench.and.screwdriver.fill" : "checkmark.circle.fill")
              .font(.caption)
              .foregroundStyle(failedCount > 0 ? Color.orange : Color.green)
          }
          Text(runningCount > 0 ? "正在调用工具（\(message.toolSteps.count) 步）" : "已执行 \(message.toolSteps.count) 步工具")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
          Spacer()
          Image(systemName: showTools ? "chevron.up" : "chevron.down")
            .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }
      .buttonStyle(.plain)

      if showTools {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(message.toolSteps) { step in
            HStack(alignment: .top, spacing: 8) {
              stepIcon(step.status)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(step.displayName).font(.caption.weight(.semibold))
                  if let ms = step.durationMs {
                    Text("\(ms)ms").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                  }
                }
                if !step.argumentsSummary.isEmpty {
                  Text(step.argumentsSummary).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let preview = step.resultPreview, !preview.isEmpty {
                  Text(preview).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
              }
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          }
        }
      }
    }
  }

  @ViewBuilder private func stepIcon(_ status: AgentToolStep.Status) -> some View {
    switch status {
    case .running:
      ProgressView().controlSize(.mini).frame(width: 14, height: 14)
    case .succeeded:
      Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
    case .failed:
      Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.red)
    case .awaitingApproval:
      Image(systemName: "hand.raised.fill").font(.caption).foregroundStyle(.orange)
    case .cancelled:
      Image(systemName: "slash.circle").font(.caption).foregroundStyle(.secondary)
    }
  }

  private func reasoningSection(_ reasoning: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        withAnimation(.snappy(duration: 0.2)) { showReasoning.toggle() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "brain.head.profile").font(.caption).foregroundStyle(.purple)
          Text("思考过程（\(reasoning.count) 字）").font(.caption.weight(.medium)).foregroundStyle(.secondary)
          Spacer()
          Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
            .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }
      .buttonStyle(.plain)

      if showReasoning {
        Text(reasoning)
          .font(.caption)
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }
    }
  }

  @ViewBuilder private func richCardView(_ card: AgentRichCard) -> some View {
    switch card {
    case .videos(_, let title, let items):
      VStack(alignment: .leading, spacing: 8) {
        if let title, !title.isEmpty {
          Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
        }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(items) { item in
              Button {
                TouchFeedback.light()
                onOpenVideo(item)
              } label: {
                VStack(alignment: .leading, spacing: 6) {
                  ZStack(alignment: .bottomTrailing) {
                    SiteThumbnail(url: httpsURL(item.cover)) { img in
                      img.resizable().scaledToFill()
                    } placeholder: {
                      Color(uiColor: .quaternarySystemFill)
                    }
                    .frame(width: 164, height: 96)
                    .clipped()
                    if let d = item.duration, d > 0 {
                      Text(clockText(Double(d)))
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(5)
                    }
                  }
                  VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                      .font(.caption.weight(.semibold)).foregroundStyle(.primary)
                      .lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 4) {
                      if let author = item.author, !author.isEmpty {
                        Text(author).lineLimit(1)
                      }
                      if let views = item.views {
                        Text("· " + HomeCardStyle.count(views)).fixedSize()
                      }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                  }
                  .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .frame(width: 164, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              }
              .buttonStyle(.plain)
            }
          }
        }
      }

    case .timestamps(_, let items):
      if inVideoContext {
        ScrollView(.horizontal, showsIndicators: false) {
          GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
              ForEach(items) { item in
                Button {
                  onSeek(item.seconds)
                } label: {
                  HStack(spacing: 5) {
                    Image(systemName: "play.fill").font(.caption2)
                    Text(clockText(item.seconds)).font(.caption.monospacedDigit().weight(.semibold))
                    Text(item.label).font(.caption).lineLimit(1)
                  }
                  .foregroundStyle(Color.accentColor)
                  .padding(.horizontal, 11).padding(.vertical, 6)
                  .glassEffect(.regular.tint(Color.accentColor.opacity(0.14)).interactive(true), in: Capsule())
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.vertical, 2)
          }
        }
      }

    case .skipSegments(let cardID, _, let items):
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("AI 识别片段（\(items.count) 段）", systemImage: "forward.end.fill")
            .font(.caption.weight(.semibold)).foregroundStyle(.purple)
          Spacer()
          if inVideoContext {
            Button("应用到播放器") {
              TouchFeedback.light()
              onApplySkipSegments(cardID)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.glass)
          }
        }
        ForEach(items) { seg in
          HStack(spacing: 8) {
            Text(seg.categoryTitle)
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 6).padding(.vertical, 2)
              .background(Color.purple, in: Capsule())
            Text("\(clockText(seg.start)) – \(clockText(seg.end))")
              .font(.caption.monospacedDigit().weight(.medium))
            Text(seg.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if inVideoContext {
              Button("跳转") { onSeek(seg.start) }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.borderless)
            }
          }
        }
      }
      .padding(12)
      .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

    case .settingsChanged(let cardID, let receiptID, let items, let undone):
      settingsChangedCard(cardID: cardID, receiptID: receiptID, items: items, undone: undone)
    }
  }

  private func settingsChangedCard(
    cardID: UUID,
    receiptID: UUID,
    items: [AgentSettingChangeItem],
    undone: Bool
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Label(
          undone ? "已撤销 \(items.count) 项设置修改" : "已实时更新 \(items.count) 项应用设置",
          systemImage: undone ? "arrow.uturn.backward.circle.fill" : "slider.horizontal.3"
        )
        .font(.caption.weight(.semibold))
        .foregroundStyle(undone ? Color.secondary : Color.accentColor)
        Spacer()
        if !undone {
          Button("撤销设置") {
            TouchFeedback.light()
            onUndoSettings(cardID, receiptID)
          }
          .font(.caption.weight(.semibold))
          .buttonStyle(.glass)
        }
      }
      ForEach(items) { item in
        HStack(spacing: 6) {
          Text(item.title)
            .font(.caption.weight(.medium))
            .foregroundStyle(undone ? .secondary : .primary)
            .lineLimit(1)
          Spacer(minLength: 4)
          Text(item.oldValue)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .strikethrough(!undone)
          Image(systemName: "arrow.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
          Text(item.newValue)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(undone ? Color.secondary : Color.accentColor)
        }
      }
    }
    .padding(12)
    .background(
      (undone ? Color(uiColor: .tertiarySystemGroupedBackground) : Color.accentColor.opacity(0.08)),
      in: RoundedRectangle(cornerRadius: 14, style: .continuous)
    )
  }

  private func pendingActionCard(_ action: AgentPendingAction) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        Text(action.title).font(.subheadline.weight(.semibold))
        Spacer()
        actionBadge(action.state)
      }
      if !action.summary.isEmpty {
        Text(action.summary).font(.caption).foregroundStyle(.secondary)
      }
      if !action.previewItems.isEmpty {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(Array(action.previewItems.prefix(6).enumerated()), id: \.offset) { _, line in
            Text("• \(line)").font(.caption.monospaced()).foregroundStyle(.primary)
          }
          if action.previewItems.count > 6 {
            Text("…以及另外 \(action.previewItems.count - 6) 项")
              .font(.caption2).foregroundStyle(.secondary)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }

      switch action.state {
      case .pending:
        GlassEffectContainer(spacing: 10) {
          HStack(spacing: 10) {
            Button("确认执行") {
              TouchFeedback.light()
              onApproveAction(action.id)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.glassProminent)

            Button("取消") {
              TouchFeedback.light()
              onRejectAction(action.id)
            }
            .font(.caption)
            .buttonStyle(.glass)
          }
        }
      case .executing:
        HStack(spacing: 6) {
          ProgressView().controlSize(.mini)
          Text("正在执行…").font(.caption).foregroundStyle(.secondary)
        }
      case .executed(let note):
        HStack {
          Text(note).font(.caption).foregroundStyle(.green)
          Spacer()
          if action.canUndo {
            Button("撤销") {
              TouchFeedback.light()
              onUndoAction(action.id)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderless)
          }
        }
      case .undone(let note):
        Text(note).font(.caption).foregroundStyle(.secondary)
      case .rejected:
        Text("已取消执行").font(.caption).foregroundStyle(.secondary)
      case .failed(let err):
        Text(err).font(.caption).foregroundStyle(.red)
      }
    }
    .padding(12)
    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(Color.orange.opacity(action.isPending ? 0.45 : 0.15), lineWidth: 1))
  }

  @ViewBuilder private func actionBadge(_ state: AgentPendingAction.State) -> some View {
    switch state {
    case .pending:
      Text("待确认").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
    case .executing:
      Text("执行中").font(.caption2.weight(.semibold)).foregroundStyle(.blue)
    case .executed:
      Text("已完成").font(.caption2.weight(.semibold)).foregroundStyle(.green)
    case .undone:
      Text("已撤销").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
    case .rejected:
      Text("已取消").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
    case .failed:
      Text("失败").font(.caption2.weight(.semibold)).foregroundStyle(.red)
    }
  }

  private final class MarkdownBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
  }
  private static let markdownCache: NSCache<NSString, MarkdownBox> = {
    let c = NSCache<NSString, MarkdownBox>()
    c.countLimit = 128
    return c
  }()

  private func markdownText(id: UUID, raw: String) -> Text {
    let key = "\(id.uuidString)|\(raw.count)" as NSString
    if let hit = Self.markdownCache.object(forKey: key) {
      return Text(hit.value)
    }
    if let attributed = try? AttributedString(
      markdown: raw,
      options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    {
      Self.markdownCache.setObject(MarkdownBox(attributed), forKey: key)
      return Text(attributed)
    }
    return Text(raw)
  }
}

/// Isolated leaf observer for the single active streaming assistant bubble so earlier messages
/// in `AgentChatView` do not re-render while tokens arrive.
private struct AgentStreamingAssistantContent: View {
  let messageID: UUID
  let fallbackText: String
  let fallbackReasoning: String
  @ObservedObject var buffer: AgentStreamBuffer
  @Binding var showReasoning: Bool

  private var liveText: String {
    buffer.messageID == messageID ? buffer.text : fallbackText
  }
  private var liveReasoning: String {
    buffer.messageID == messageID ? buffer.reasoning : fallbackReasoning
  }

  var body: some View {
    if !liveReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Button {
          withAnimation(.snappy(duration: 0.2)) { showReasoning.toggle() }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "brain.head.profile").font(.caption).foregroundStyle(.purple)
            Text("思考过程（\(liveReasoning.count) 字）").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
              .font(.caption2).foregroundStyle(.tertiary)
          }
          .padding(.horizontal, 11).padding(.vertical, 7)
          .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)

        if showReasoning {
          Text(verbatim: liveReasoning)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
      }
    }
    if !liveText.isEmpty {
      Text(verbatim: liveText)
        .font(.subheadline)
        .foregroundStyle(.primary)
        .padding(.horizontal, 13).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
  }
}

// MARK: - Conversation History Sheet

private struct AgentHistorySheet: View {
  let accountID: String?
  let currentID: UUID
  let select: (AgentConversation) -> Void
  let createNew: () -> Void
  @ObservedObject private var store = AgentSessionStore.shared
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    PiliNavigationStack {
      List {
        if store.conversations.isEmpty {
          ContentUnavailableView("暂无历史对话", systemImage: "bubble.left.and.bubble.right")
        } else {
          ForEach(store.conversations) { convo in
            Button {
              select(convo)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    if convo.scopeBvid != nil {
                      Image(systemName: "play.rectangle.fill").font(.caption2).foregroundStyle(Color.accentColor)
                    }
                    Text(convo.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                  }
                  Text("\(convo.visibleMessages.count) 条消息 · \(convo.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if convo.id == currentID {
                  Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
              }
            }
            .swipeActions {
              Button("删除", role: .destructive) {
                store.delete(id: convo.id, accountID: accountID)
              }
            }
          }
        }
      }
      .navigationTitle("历史对话")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("新对话") { createNew() } }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }
}
