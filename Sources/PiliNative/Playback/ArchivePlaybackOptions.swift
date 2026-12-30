import SwiftUI

/// What the video page lends the 更多 sheet: metadata, host-level handoffs (listen, mini-window,
/// reload, danmaku snapshot), and optional cast subject.
struct ArchiveMoreActions {
  var video: Video? = nil
  var cid: Int64? = nil
  var coverURL: URL? = nil
  var castSubject: CastSubject? = nil
  var story: InteractiveStory? = nil
  var listen: (() -> Void)? = nil
  var inAppMiniWindow: (() -> Void)? = nil
  var enqueue: (() -> Void)? = nil
  var danmakuSnapshot: (() -> [Bullet])? = nil
  var danmakuList: (() -> Void)? = nil
  var danmakuSettings: (() -> Void)? = nil
  var sponsor: (() -> Void)? = nil
  var reload: (() -> Void)? = nil
  var agent: (() -> Void)? = nil
  var agentSummarize: (() -> Void)? = nil
  /// Optional host hook run in `.sheet(..., onDismiss:)` so actions that leave the sheet (听视频,
  /// 应用内小窗, 画中画) execute reliably right after the sheet finishes dismissing.
  var afterDismiss: ((@escaping @MainActor () -> Void) -> Void)? = nil
}

/// Non-fullscreen video "更多" sheet: speed pill grid card, 4-column circular "工具" grid, and
/// grouped "播放" settings list. Uses a pure state-driven page router so every secondary screen
/// opens reliably on iOS 26 without outer `NavigationStack` sheet conflicts, with a Liquid Glass
/// header bar (`<` / title / `×`) matching the system sheet chrome.
struct ArchivePlaybackOptions: View {
  private enum MoreRoute: Hashable {
    case cast
    case capture
    case cache
    case notes
    case danmakuList
    case danmakuSettings
    case sleepTimer
    case subtitles
    case vodLine
    case volume
    case engine
    case chapters
    case summary
    case sponsor

    var title: String {
      switch self {
      case .cast: return "投屏"
      case .capture: return "截图"
      case .cache: return "离线缓存"
      case .notes: return "视频笔记"
      case .danmakuList: return "弹幕列表"
      case .danmakuSettings: return "弹幕设置"
      case .sleepTimer: return "定时关闭"
      case .subtitles: return "字幕"
      case .vodLine: return "视频线路"
      case .volume: return "播放器音量"
      case .engine: return "播放器内核"
      case .chapters: return "分段"
      case .summary: return "视频总结"
      case .sponsor: return "空降标记"
      }
    }

    /// Subpages that expose their own toolbar buttons (保存 / 记笔记 / 刷新 / 投屏菜单),
    /// `.searchable`, or 3rd-level `NavigationLink`s use an isolated inner `NavigationStack`.
    var usesNativeNavChrome: Bool {
      switch self {
      case .cast, .danmakuList, .danmakuSettings, .notes, .cache, .volume:
        return true
      case .capture, .sleepTimer, .subtitles, .vodLine, .engine, .chapters, .summary, .sponsor:
        return false
      }
    }
  }

  @ObservedObject var model: PlayerModel
  var actions = ArchiveMoreActions()
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var accounts: AccountContext
  @ObservedObject private var sleep = PlaybackSleepTimer.shared
  @AppStorage("detail.summary") private var allowSummary = false
  @AppStorage("sponsor.enabled") private var sponsorEnabled = false
  @AppStorage(SpeedPresets.key) private var speedData = Data()
  @AppStorage("audio.gainPercent") private var gainPercent = 100.0
  @AppStorage(PlaybackEngineKind.key) private var engineRaw = PlaybackEngineKind.mpv.rawValue
  @State private var activeRoute: MoreRoute?
  @State private var speed = 1.0
  @State private var addedWatchLater = false
  @State private var savingCover = false
  @State private var linePrefsBeforePush: String?

  private var effectiveCover: URL? { actions.coverURL ?? actions.video?.cover }
  private var effectiveAID: Int64? {
    actions.video?.aid ?? actions.video.flatMap { ArchiveNumber.av($0.bvid) }
  }
  private var effectiveCID: Int64? {
    actions.cid ?? model.timeline.source?.cid ?? actions.video?.cid ?? actions.video?.pages?.first?.cid
  }
  private var effectiveCastSubject: CastSubject? {
    if let subject = actions.castSubject { return subject }
    guard let video = actions.video else { return nil }
    return .archive(
      bvid: video.bvid, aid: video.aid, cid: effectiveCID, title: video.title,
      quality: model.quality)
  }
  private var linePreferencesSnapshot: String {
    (UserDefaults.standard.string(forKey: VODLine.key) ?? VODLine.backupUrl.rawValue)
      + ":" + String(UserDefaults.standard.bool(forKey: VODLine.audioKey))
  }

  var body: some View {
    ZStack {
      Color(uiColor: .systemGroupedBackground)
        .ignoresSafeArea()

      rootPage
        .opacity(activeRoute == nil ? 1 : 0)
        .allowsHitTesting(activeRoute == nil)
        .accessibilityHidden(activeRoute != nil)

      if let route = activeRoute {
        subpageContainer(for: route)
          .id(route)
          .transition(.asymmetric(
            insertion: .move(edge: .trailing),
            removal: .move(edge: .trailing)
          ))
          .zIndex(1)
      }
    }
    .onAppear { speed = Double(model.rate) }
    .onReceive(model.engine.statePublisher) { _ in
      let current = Double(model.rate)
      if current > 0, abs(speed - current) > 0.001 { speed = current }
    }
    .onDisappear {
      flushVodLineReloadIfNeeded()
    }
    .presentationBackground(Color(uiColor: .systemGroupedBackground))
    .presentationDetents([.fraction(0.68), .large])
    .presentationDragIndicator(.visible)
  }

  private var rootPage: some View {
    VStack(spacing: 0) {
      sheetHeader(title: "更多", showBack: false)
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          speedCard
          toolsSection
          playbackSection
          if hasExtraRows { extraSection }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 28)
      }
    }
  }

  @ViewBuilder private func subpageContainer(for route: MoreRoute) -> some View {
    if route.usesNativeNavChrome {
      NavigationStack {
        destination(for: route)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button {
                popRoute()
              } label: {
                Image(systemName: "chevron.left")
                  .font(.system(size: 16, weight: .semibold))
              }
              .accessibilityLabel("返回")
            }
          }
      }
      .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    } else {
      VStack(spacing: 0) {
        sheetHeader(title: route.title, showBack: true)
        destination(for: route)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
  }

  private func sheetHeader(title: String, showBack: Bool) -> some View {
    ZStack {
      Text(title)
        .font(.headline.weight(.semibold))
        .foregroundStyle(.primary)
        .lineLimit(1)
        .padding(.horizontal, 68)

      HStack {
        if showBack {
          Button {
            popRoute()
          } label: {
            Image(systemName: "chevron.left")
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(.primary)
              .frame(width: 40, height: 40)
              .piliGlass(in: Circle(), interactive: true)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("返回")
        }
        Spacer(minLength: 0)
        Button {
          TouchFeedback.light()
          dismiss()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 40, height: 40)
            .piliGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭")
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 18)
    .padding(.bottom, 8)
  }

  // MARK: - Speed Card

  private var speedCard: some View {
    let presets = SpeedPresets.decode(speedData)
    return VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        Image(systemName: "gauge.with.dots.needle.67percent")
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(.secondary)
        Text("播放速度")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary)
        Spacer(minLength: 8)
        Text(speed.formatted() + "×")
          .font(.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
        spacing: 8
      ) {
        ForEach(presets, id: \.self) { value in
          let selected = abs(speed - value) < 0.001
          Button {
            TouchFeedback.light()
            speed = value
            model.rate = Float(value)
          } label: {
            Text(value.formatted() + "×")
              .font(.subheadline.weight(selected ? .semibold : .medium))
              .monospacedDigit()
              .foregroundStyle(selected ? Color.white : Color.primary)
              .frame(maxWidth: .infinity)
              .frame(height: 36)
              .background(
                selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill),
                in: Capsule()
              )
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(value.formatted() + "倍速")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
    .padding(16)
    .background(
      Color(uiColor: .secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 20, style: .continuous)
    )
  }

  // MARK: - Tools Grid

  private var toolsSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("工具")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.leading, 8)

      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
        spacing: 16
      ) {
        // Row 1: 听视频, 应用内小窗, 画中画, 投屏
        toolTile(
          symbol: "headphones",
          title: "听视频",
          enabled: actions.listen != nil
        ) {
          if let listen = actions.listen { dismissThen(listen) }
        }

        toolTile(
          symbol: "pip.enter",
          title: "应用内小窗",
          enabled: actions.inAppMiniWindow != nil && model.ready
        ) {
          if let mini = actions.inAppMiniWindow { dismissThen(mini) }
        }

        toolTile(
          symbol: "pip",
          title: "画中画",
          enabled: model.ready
        ) {
          let engine = model.engine
          dismissThen {
            NotificationCenter.default.post(name: .piliStartPictureInPicture, object: engine)
          }
        }

        toolTile(
          symbol: "tv",
          title: "投屏",
          enabled: effectiveCastSubject?.valid == true
        ) {
          push(.cast)
        }

        // Row 2: 截图, AirPlay, 加入待播, 稍后再看
        toolTile(
          symbol: "camera",
          title: "截图",
          enabled: model.ready
        ) {
          push(.capture)
        }

        airPlayTile

        toolTile(
          symbol: "text.line.first.and.arrowtriangle.forward",
          title: "加入待播",
          enabled: actions.enqueue != nil
        ) {
          actions.enqueue?()
          AppToast.show("已加入待播")
        }

        toolTile(
          symbol: addedWatchLater ? "clock.fill" : "clock",
          title: "稍后再看",
          active: addedWatchLater,
          enabled: effectiveAID != nil
        ) {
          if let aid = effectiveAID { watchLater(aid) }
        }

        // Row 3: 保存封面, 离线缓存, 笔记, 弹幕列表
        toolTile(
          symbol: "photo",
          title: "保存封面",
          enabled: effectiveCover != nil && !savingCover
        ) {
          if let cover = effectiveCover { saveCover(cover) }
        }

        toolTile(
          symbol: "arrow.down.circle",
          title: "离线缓存",
          enabled: actions.video != nil && effectiveCID != nil && !model.isPreview
        ) {
          push(.cache)
        }

        toolTile(
          symbol: "note.text",
          title: "笔记",
          enabled: effectiveAID != nil && effectiveCID != nil
        ) {
          push(.notes)
        }

        toolTile(
          symbol: "list.bullet.rectangle",
          title: "弹幕列表",
          enabled: effectiveCID != nil
        ) {
          push(.danmakuList)
        }

        // Row 4: 弹幕设置, 定时关闭, 重载视频
        toolTile(
          symbol: "slider.horizontal.3",
          title: "弹幕设置",
          enabled: true
        ) {
          push(.danmakuSettings)
        }

        toolTile(
          symbol: "hourglass",
          title: sleepTileTitle,
          active: sleep.state != .off,
          enabled: true
        ) {
          push(.sleepTimer)
        }

        toolTile(
          symbol: "arrow.clockwise",
          title: "重载视频",
          enabled: !model.switching && (actions.reload != nil || model.timeline.source != nil)
        ) {
          if let reload = actions.reload {
            dismissThen {
              reload()
              AppToast.show("正在重载视频")
            }
          } else {
            dismissThen {
              Task { await model.reloadPlayback() }
              AppToast.show("正在重载视频")
            }
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 16)
      .background(
        Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
      )
    }
  }

  private var sleepTileTitle: String {
    switch sleep.state {
    case .off: return "定时关闭"
    case .scheduled(let end, _):
      let left = max(0, Int(end.timeIntervalSinceNow))
      return String(format: "%02d:%02d", left / 60, left % 60)
    case .finishingItem: return "播完关闭"
    }
  }

  @ViewBuilder private var airPlayTile: some View {
    if model.engine.supportsSystemVideo {
      VStack(spacing: 7) {
        ZStack {
          Circle()
            .fill(Color(uiColor: .tertiarySystemFill))
            .frame(width: 52, height: 52)
          OutputRouteButton(video: true)
            .frame(width: 44, height: 44)
        }
        Text("AirPlay")
          .font(.caption)
          .foregroundStyle(.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
      .frame(maxWidth: .infinity)
    } else {
      Button {
        TouchFeedback.light()
        AppToast.show("视频隔空播放需切换播放器内核为 AVPlayer")
      } label: {
        VStack(spacing: 7) {
          Image(systemName: "airplayvideo")
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.secondary.opacity(0.45))
            .frame(width: 52, height: 52)
            .background(Color(uiColor: .tertiarySystemFill).opacity(0.65), in: Circle())
          Text("AirPlay")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("AirPlay")
    }
  }

  private func toolTile(
    symbol: String,
    title: String,
    active: Bool = false,
    enabled: Bool = true,
    action: @escaping () -> Void
  ) -> some View {
    Button {
      TouchFeedback.light()
      action()
    } label: {
      VStack(spacing: 7) {
        Image(systemName: symbol)
          .font(.system(size: 20, weight: .medium))
          .foregroundStyle(
            !enabled ? Color.secondary.opacity(0.45) : (active ? Color.accentColor : Color.primary)
          )
          .frame(width: 52, height: 52)
          .background(
            active
              ? Color.accentColor.opacity(0.14)
              : Color(uiColor: .tertiarySystemFill).opacity(enabled ? 1 : 0.65),
            in: Circle()
          )
        Text(title)
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(
            !enabled ? Color.secondary : (active ? Color.accentColor : Color.primary)
          )
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityLabel(title)
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  // MARK: - Playback Section

  private var playbackSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("播放")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.leading, 8)

      VStack(spacing: 0) {
        // 1. 画质
        menuRow(
          symbol: "sparkles.tv",
          title: "画质",
          value: model.switching
            ? "切换中"
            : (model.quality > 0 ? StreamQuality.name(model.quality) : "自动"),
          enabled: !model.availableQualities.isEmpty && !model.switching
        ) {
          ForEach(model.availableQualities, id: \.self) { quality in
            Button {
              TouchFeedback.light()
              Task { await model.changeQuality(quality, manualVideo: true) }
            } label: {
              if quality == model.quality {
                Label(StreamQuality.name(quality), systemImage: "checkmark")
              } else {
                Text(StreamQuality.name(quality))
              }
            }
          }
        }
        rowDivider

        // 2. 音质
        let activeAudioID = model.audioID ?? model.streamInfo?.audioID
        menuRow(
          symbol: "waveform",
          title: "音质",
          value: activeAudioID.map(PlaybackOption.audioName)
            ?? (model.audioChoices.isEmpty ? "默认" : "自动"),
          enabled: !model.audioChoices.isEmpty && !model.switching
        ) {
          ForEach(model.audioChoices, id: \.self) { quality in
            Button {
              TouchFeedback.light()
              Task {
                let targetVideo = model.availableQualities.contains(model.quality)
                  ? model.quality : (model.availableQualities.first ?? 0)
                await model.changeQuality(targetVideo, manualAudio: quality)
              }
            } label: {
              if quality == activeAudioID {
                Label(PlaybackOption.audioName(quality), systemImage: "checkmark")
              } else {
                Text(PlaybackOption.audioName(quality))
              }
            }
          }
        }
        rowDivider

        // 3. 字幕
        let activeSubtitle = model.captions.first.flatMap { id in
          model.captions.tracks.first(where: { $0.id == id })?.name
        } ?? "关闭"
        navRow(symbol: "captions.bubble", title: "字幕", value: activeSubtitle) {
          push(.subtitles)
        }
        rowDivider

        // 4. 播放方式
        menuRow(
          symbol: "repeat",
          title: "播放方式",
          value: model.preferences.repeatMode.label,
          enabled: true
        ) {
          ForEach(VideoRepeat.allCases) { mode in
            Button {
              TouchFeedback.light()
              model.preferences.repeatMode = mode
            } label: {
              if mode == model.preferences.repeatMode {
                Label(mode.label, systemImage: "checkmark")
              } else {
                Text(mode.label)
              }
            }
          }
        }
        rowDivider

        // 5. 后台播放
        menuRow(
          symbol: "play.square.stack",
          title: "后台播放",
          value: model.preferences.background ? "开启" : "关闭",
          enabled: true
        ) {
          Button {
            TouchFeedback.light()
            model.preferences.background = true
          } label: {
            if model.preferences.background {
              Label("开启", systemImage: "checkmark")
            } else {
              Text("开启")
            }
          }
          Button {
            TouchFeedback.light()
            model.preferences.background = false
          } label: {
            if !model.preferences.background {
              Label("关闭", systemImage: "checkmark")
            } else {
              Text("关闭")
            }
          }
          Divider()
          Toggle("系统播放控件", isOn: model.preferences.binding(\.controls))
        }
        rowDivider

        // 6. 视频线路
        navRow(
          symbol: "point.3.connected.trianglepath.dotted",
          title: "视频线路",
          value: "无法播放时切换"
        ) {
          linePrefsBeforePush = linePreferencesSnapshot
          push(.vodLine)
        }
        rowDivider

        // 7. 播放器音量
        navRow(
          symbol: "speaker.wave.2",
          title: "播放器音量",
          value: Int(gainPercent) != 100 ? "\(Int(gainPercent))%" : nil
        ) {
          push(.volume)
        }
        rowDivider

        // 8. 播放器内核
        navRow(
          symbol: "cpu",
          title: "播放器内核",
          value: PlaybackEngineKind(rawValue: engineRaw)?.title
        ) {
          push(.engine)
        }
      }
      .background(
        Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
      )
    }
  }

  // MARK: - Optional Extra Section

  private var hasExtraRows: Bool {
    !model.spokenTracks.isEmpty
      || !(actions.story?.positions?.chapters ?? []).isEmpty
      || (allowSummary && actions.video != nil && effectiveCID != nil)
      || (sponsorEnabled && actions.sponsor != nil)
  }

  private var extraSection: some View {
    let hasSpoken = !model.spokenTracks.isEmpty
    let chapters = actions.story?.positions?.chapters ?? []
    let hasChapters = !chapters.isEmpty && actions.video != nil && effectiveCID != nil
    let hasSummary = allowSummary && actions.video != nil && effectiveCID != nil
    let hasSponsor = sponsorEnabled && actions.sponsor != nil
    return VStack(alignment: .leading, spacing: 8) {
      Text("扩展")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.leading, 8)

      VStack(spacing: 0) {
        if hasSpoken {
          let currentLang = model.spokenTracks.first(where: { $0.id == model.spokenLanguage })?.label ?? "默认原声"
          menuRow(symbol: "globe", title: "配音语言", value: currentLang, enabled: !model.switching) {
            Button {
              Task { await model.changeLanguage(nil) }
            } label: {
              if model.spokenLanguage == nil { Label("默认原声", systemImage: "checkmark") }
              else { Text("默认原声") }
            }
            ForEach(model.spokenTracks) { track in
              Button {
                Task { await model.changeLanguage(track) }
              } label: {
                if model.spokenLanguage == track.id { Label(track.label, systemImage: "checkmark") }
                else { Text(track.label) }
              }
            }
          }
        }
        if hasChapters {
          if hasSpoken { rowDivider }
          navRow(symbol: "list.bullet.rectangle", title: "分段", value: "\(chapters.count) 段") {
            push(.chapters)
          }
        }
        if hasSummary {
          if hasSpoken || hasChapters { rowDivider }
          navRow(symbol: "text.quote", title: "视频总结", value: nil) {
            push(.summary)
          }
        }
        if hasSponsor {
          if hasSpoken || hasChapters || hasSummary { rowDivider }
          navRow(symbol: "forward.end", title: "空降标记", value: nil) {
            push(.sponsor)
          }
        }
      }
      .background(
        Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
      )
    }
  }

  // MARK: - Row Builders

  private var rowDivider: some View {
    Divider().padding(.leading, 52)
  }

  private func navRow(
    symbol: String,
    title: String,
    value: String?,
    action: @escaping () -> Void
  ) -> some View {
    Button {
      TouchFeedback.light()
      action()
    } label: {
      HStack(spacing: 14) {
        Image(systemName: symbol)
          .font(.system(size: 17, weight: .regular))
          .foregroundStyle(.secondary)
          .frame(width: 24)
        Text(title)
          .font(.body)
          .foregroundStyle(.primary)
        Spacer(minLength: 8)
        if let value, !value.isEmpty {
          Text(value)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Image(systemName: "chevron.right")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 50)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func menuRow<MenuContent: View>(
    symbol: String,
    title: String,
    value: String,
    enabled: Bool,
    @ViewBuilder menu: () -> MenuContent
  ) -> some View {
    Menu {
      menu()
    } label: {
      HStack(spacing: 14) {
        Image(systemName: symbol)
          .font(.system(size: 17, weight: .regular))
          .foregroundStyle(.secondary)
          .frame(width: 24)
        Text(title)
          .font(.body)
          .foregroundStyle(enabled ? Color.primary : Color.secondary)
        Spacer(minLength: 8)
        Text(value)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 50)
      .contentShape(Rectangle())
    }
    .disabled(!enabled)
  }

  // MARK: - Secondary Destinations

  @ViewBuilder private func destination(for route: MoreRoute) -> some View {
    switch route {
    case .cast:
      if let subject = effectiveCastSubject {
        CastView(subject: subject, player: model.engine, embedded: true)
      }
    case .capture:
      CapturePanel(model.engine, embedded: true)
    case .cache:
      if let video = actions.video, let cid = effectiveCID {
        CacheSelection(video: video, cid: cid)
      }
    case .notes:
      if let aid = effectiveAID, let cid = effectiveCID {
        ArchiveNotes(
          aid: aid,
          interactive: actions.video?.rights?.is_stein_gate == 1,
          model: model,
          cid: cid,
          videoTitle: actions.video?.title
        )
      }
    case .danmakuList:
      if let cid = effectiveCID {
        DanmakuList(
          cid: cid,
          aid: effectiveAID,
          duration: model.duration,
          current: model.seconds,
          seek: model.seek,
          snapshot: actions.danmakuSnapshot
        )
      }
    case .danmakuSettings:
      DanmakuStylePanel()
    case .sleepTimer:
      SleepTimerForm(live: false, embedded: true)
    case .subtitles:
      SubtitlePanel(
        session: model.captions,
        title: actions.video?.title ?? model.timeline.source?.bvid ?? "视频",
        cid: effectiveCID,
        refresh: model.reloadSubtitleCatalog,
        done: false
      )
    case .vodLine:
      VODLineSettings(
        sample: model.lineSample,
        reference: model.lineReference,
        sampleOwner: model.lineSampleOwner
      )
    case .volume:
      AudioLevelSettings()
    case .engine:
      PlaybackEngineSettings()
    case .chapters:
      if let video = actions.video, let cid = effectiveCID {
        ArchiveChapterPanel(
          model: model,
          bvid: video.bvid,
          cid: cid,
          initial: actions.story?.positions?.chapters ?? []
        )
      }
    case .summary:
      if let video = actions.video, let cid = effectiveCID {
        VideoSummaryView(
          video: video,
          cid: cid,
          jump: { model.seek($0) },
          fallbackAgent: (actions.agentSummarize ?? actions.agent).map { open in
            { dismissThen(open) }
          }
        )
      }
    case .sponsor:
      SponsorList(model: model)
    }
  }

  // MARK: - Actions

  private func push(_ route: MoreRoute) {
    withAnimation(.snappy(duration: 0.28, extraBounce: 0)) {
      activeRoute = route
    }
  }

  private func popRoute() {
    TouchFeedback.light()
    let leaving = activeRoute
    withAnimation(.snappy(duration: 0.26, extraBounce: 0)) {
      activeRoute = nil
    }
    if leaving == .vodLine {
      flushVodLineReloadIfNeeded()
    }
  }

  private func flushVodLineReloadIfNeeded() {
    guard let before = linePrefsBeforePush else { return }
    linePrefsBeforePush = nil
    if before != linePreferencesSnapshot {
      Task { await model.reloadLine() }
    }
  }

  private func dismissThen(_ action: @escaping @MainActor () -> Void) {
    if let afterDismiss = actions.afterDismiss {
      afterDismiss(action)
      dismiss()
    } else {
      dismiss()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { action() }
    }
  }

  private func watchLater(_ aid: Int64) {
    guard let uid = accounts.state.active else {
      AppToast.show("请先登录")
      return
    }
    Task {
      do {
        try await BiliAPI.shared.submit(
          "/x/v2/history/toview/add", ["aid": String(aid)], expectedAccount: uid)
        addedWatchLater = true
        AppToast.show("已添加至稍后再看")
      } catch {
        AppToast.show(error.localizedDescription)
      }
    }
  }

  private func saveCover(_ cover: URL) {
    guard !savingCover else { return }
    savingCover = true
    Task {
      defer { savingCover = false }
      do {
        _ = try await GalleryAssets().savePictures([.init(cover)])
        AppToast.show("封面已保存")
      } catch {
        AppToast.show(error.localizedDescription)
      }
    }
  }
}
