import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 主题装扮

struct ThemeDecoratePage: View {
  @AppStorage("appearance") private var appearance = "system"
  @AppStorage("appearance.decorate") private var decorate = true
  @AppStorage("detail.dark") private var darkVideo = false

  var body: some View {
    Form {
      Section("外观与色彩") {
        Picker(selection: $appearance) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        } label: {
          SettingsRowLabel(title: "外观模式", symbol: "circle.lefthalf.filled", color: .indigo)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { ThemePicker() } } label: {
          SettingsRowLabel(title: "主题颜色", symbol: "paintpalette.fill", color: .pink)
        }.piliCompactRowInsets()
      }

      Section("个人装扮") {
        SettingToggle(title: "显示头像挂件与装扮卡", symbol: "tshirt.fill", color: .purple, isOn: $decorate)
          .piliCompactRowInsets()
        SettingToggle(title: "视频详情页使用深色外观", symbol: "moon.fill", color: .indigo, isOn: $darkVideo)
          .piliCompactRowInsets()
      }

      Section("深色与阅读") {
        NightSettings()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("主题装扮")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 外观

struct AppearanceSettingsPage: View {
  @AppStorage("appearance") private var appearance = "system"
  @AppStorage(HomeCardStyle.singleColumnKey) private var singleColumn = false
  @AppStorage(HomeCardStyle.borderlessKey) private var borderlessCard = false
  @AppStorage(HomeCardStyle.coverAspectKey) private var coverAspect = "4:3"
  @AppStorage(HomeCardStyle.showDateKey) private var showDate = false

  var body: some View {
    Form {
      Section {
        Picker(selection: $appearance) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        } label: {
          SettingsRowLabel(title: "外观模式", symbol: "circle.lefthalf.filled", color: .indigo)
        }
        .settingAnchor("SettingsView/外观模式")
        .piliCompactRowInsets()

        NavigationLink { DeferredPage { ThemeDecoratePage() } } label: {
          SettingsRowLabel(title: "主题", symbol: "tshirt.fill", color: .purple)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { ThemePicker() } } label: {
          SettingsRowLabel(title: "主题颜色", symbol: "paintpalette.fill", color: .pink)
        }.settingAnchor("SettingsView/主题颜色").piliCompactRowInsets()
      }

      Section {
        SettingToggle(title: "首页单列模式", symbol: "rectangle.grid.1x2.fill", color: .orange, isOn: $singleColumn)
          .settingAnchor("SettingsView/首页单列模式")
          .piliCompactRowInsets()

        SettingToggle(title: "无边框视频卡片", symbol: "rectangle.inset.filled", color: .teal, isOn: $borderlessCard)
          .settingAnchor("SettingsView/无边框视频卡片")
          .piliCompactRowInsets()

        Picker(selection: $coverAspect) {
          Text("4:3").tag("4:3")
          Text("16:10").tag("16:10")
          Text("16:9").tag("16:9")
        } label: {
          SettingsRowLabel(title: "封面比例", symbol: "aspectratio.fill", color: .orange)
        }
        .settingAnchor("SettingsView/封面比例")
        .piliCompactRowInsets()

        SettingToggle(title: "卡片显示发布日期", symbol: "calendar.badge.clock", color: .blue, isOn: $showDate)
          .settingAnchor("SettingsView/卡片显示发布日期")
          .piliCompactRowInsets()
      } header: {
        Text("首页卡片")
      } footer: {
        Text("封面 4:3 和官方一样会裁掉两边。")
      }

      Section("文字与显示") {
        NavigationLink { DeferredPage { TypographyPanel() } } label: {
          SettingsRowLabel(title: "字体与字号", symbol: "textformat.size", color: .indigo)
        }.settingAnchor("SettingsView/字体与字号").piliCompactRowInsets()

        NavigationLink { DeferredPage { InteractionScaleOptions() } } label: {
          SettingsRowLabel(title: "界面缩放", symbol: "plus.magnifyingglass", color: .blue)
        }.settingAnchor("SettingsView/界面与手势").piliCompactRowInsets()

        NavigationLink { DeferredPage { DisplayPanel() } } label: {
          SettingsRowLabel(title: "刷新率", symbol: "gauge.with.dots.needle.67percent", color: .orange)
        }.settingAnchor("SettingsView/刷新率").piliCompactRowInsets()
      }

      Section("深色与阅读") {
        NightSettings()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("外观")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 导航与手势

struct NavigationGestureSettingsPage: View {
  @AppStorage("agent.showInProfile") private var showAgentInProfile = true
  @AppStorage("agent.longPressTabBar") private var longPressTabBar = false
  @AppStorage("ui.topBarGradientBlur") private var topBarGradientBlur = false
  @AppStorage("reply.edgeDismiss") private var edgeDismiss = true
  @AppStorage("ui.haptics") private var haptics = true
  @AppStorage("ui.tabHaptics") private var tabHaptics = true
  @AppStorage("layout.cardZoomEnabled") private var cardZoomEnabled = true
  @AppStorage("web.external") private var webExternal = false
  @AppStorage(NavigationLayout.key) private var layoutData = Data()

  private var directBackBinding: Binding<Bool> {
    Binding(
      get: { !NavigationLayout.read(layoutData).directBack },
      set: { enabled in
        var layout = NavigationLayout.read(layoutData)
        layout.directBack = !enabled
        try? layout.save()
      }
    )
  }

  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { NavigationLayoutPanel() } } label: {
          SettingsRowLabel(title: "导航布局", symbol: "rectangle.bottomthird.inset.filled", color: .blue)
        }.settingAnchor("SettingsView/导航布局").piliCompactRowInsets()

        SettingToggle(title: "在「我的」显示 Agent 模式", symbol: "sparkles", color: .indigo, isOn: $showAgentInProfile)
          .settingAnchor("SettingsView/在「我的」显示 Agent 模式")
          .piliCompactRowInsets()

        SettingToggle(title: "长按底栏打开 Agent", symbol: "hand.tap.fill", color: .purple, isOn: $longPressTabBar)
          .settingAnchor("SettingsView/长按底栏打开 Agent")
          .piliCompactRowInsets()

        SettingToggle(title: "顶栏渐变模糊", symbol: "rectangle.topthird.inset.filled", color: .teal, isOn: $topBarGradientBlur)
          .settingAnchor("SettingsView/顶栏渐变模糊")
          .piliCompactRowInsets()
      }

      Section {
        SettingToggle(title: "从屏幕边缘滑动返回", symbol: "arrow.uturn.backward", color: .blue, isOn: $edgeDismiss)
          .settingAnchor("SettingsView/从屏幕边缘滑动返回")
          .piliCompactRowInsets()

        SettingToggle(title: "左滑直接回首页", symbol: "house.fill", color: .green, isOn: directBackBinding)
          .settingAnchor("SettingsView/左滑直接回首页")
          .piliCompactRowInsets()

        SettingToggle(
          title: "触感反馈", symbol: "hand.point.up.left.fill", color: .pink,
          isOn: Binding(get: { haptics }, set: { enabled in
            haptics = enabled
            if enabled { TouchFeedback.light() }
          })
        )
        .settingAnchor("SettingsView/触感反馈")
        .piliCompactRowInsets()

        SettingToggle(
          title: "切换导航栏时震动", symbol: "iphone.radiowaves.left.and.right", color: .orange,
          isOn: Binding(get: { tabHaptics }, set: { enabled in
            tabHaptics = enabled
            if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
          })
        )
        .settingAnchor("SettingsView/切换导航栏时震动")
        .piliCompactRowInsets()
      } header: {
        Text("手势与触感")
      } footer: {
        Text("下拉刷新、点赞、发送等操作时轻微震动。")
      }

      Section {
        SettingToggle(title: "卡片一镜到底", symbol: "viewfinder", color: .purple, isOn: $cardZoomEnabled)
          .settingAnchor("SettingsView/卡片一镜到底")
          .piliCompactRowInsets()

        NavigationLink { DeferredPage { MotionSettings() } } label: {
          SettingsRowLabel(title: "页面动画与回弹", symbol: "wand.and.stars", color: .indigo)
        }.settingAnchor("NavigationLayoutPanel/页面动画与回弹").piliCompactRowInsets()
      } header: {
        Text("转场")
      } footer: {
        Text("点视频卡片时，播放页从卡片放大展开。")
      }

      Section("链接") {
        SettingToggle(title: "网页链接默认用浏览器打开", symbol: "safari.fill", color: .blue, isOn: $webExternal)
          .settingAnchor("SettingsView/网页链接默认用浏览器打开")
          .piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("导航与手势")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 通知

struct NotificationSettingsPage: View {
  @AppStorage("inbox.hideLikes") private var hideLikes = false

  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { BadgePreferences() } } label: {
          SettingsRowLabel(title: "未读提醒", symbol: "bell.badge.fill", color: .red)
        }.settingAnchor("SettingsView/未读提醒").piliCompactRowInsets()

        SettingToggle(title: "隐藏收到的赞", symbol: "hand.thumbsup.fill", color: .pink, isOn: $hideLikes)
          .settingAnchor("SettingsView/隐藏收到的赞").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("通知")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 播放（与轻哩官方结构对齐）

struct PlaybackSettingsPage: View {
  @AppStorage(ArchiveStreamGrant.guestHD) private var guestHD = true
  @AppStorage(VideoTransport.autoKey) private var onEntry = true
  @AppStorage(InterfaceInteraction.preinitialize) private var preinitialize = false
  @AppStorage("play.remember") private var remember = true
  @AppStorage("play.continuePart") private var continuePart = true
  @AppStorage("play.episodeSkip") private var episodeSkip = EpisodeSkipMode.once.rawValue
  @AppStorage("sponsor.enabled") private var sponsorEnabled = false
  @ObservedObject private var sponsorMonitor = SponsorNodeMonitor.shared

  private var sponsorStatusLabel: String {
    guard sponsorEnabled else { return "未开启" }
    let enabled = sponsorMonitor.enabledNodes.count
    let ok = sponsorMonitor.operationalCount
    if sponsorMonitor.checkedEnabledCount > 0 {
      return "\(ok)/\(enabled) 可用"
    }
    return "已开启"
  }

  var body: some View {
    Form {
      Section("默认画质与音质") {
        NavigationLink { DeferredPage { MediaProfilePanel(cellular: false) } } label: {
          SettingsRowLabel(title: "Wi-Fi 与有线网络", symbol: "wifi", color: .blue)
        }.settingAnchor("PlaybackOptionsView/Wi-Fi 与有线网络").piliCompactRowInsets()

        NavigationLink { DeferredPage { MediaProfilePanel(cellular: true) } } label: {
          SettingsRowLabel(title: "蜂窝网络", symbol: "antenna.radiowaves.left.and.right", color: .green)
        }.settingAnchor("PlaybackOptionsView/蜂窝网络").piliCompactRowInsets()
      }

      Section {
        SettingToggle(title: "游客画质优化", symbol: "crown.fill", color: .pink, isOn: $guestHD)
          .settingAnchor("PlaybackOptionsView/游客播放优先使用可用的 1080P")
          .piliCompactRowInsets()
      } footer: {
        Text("未登录或游客状态下优先请求可用的 1080P 高清画质。")
      }

      Section {
        NavigationLink { DeferredPage { VideoEnhanceSettingsPage() } } label: {
          HStack(spacing: 8) {
            SettingsRowLabel(title: "画质增强", symbol: "wand.and.stars", color: .orange)
            Text("Beta")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.orange)
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Color.orange.opacity(0.14), in: Capsule())
          }
        }.settingAnchor("SettingsView/画面与音轨").piliCompactRowInsets()

        NavigationLink { DeferredPage { PlaybackEngineSettings() } } label: {
          SettingsRowLabel(title: "播放器内核", symbol: "film.stack.fill", color: .purple)
        }.settingAnchor("SettingsView/播放器内核").piliCompactRowInsets()
      }

      Section("自动播放") {
        SettingToggle(title: "进入详情页自动播放", symbol: "play.circle.fill", color: .blue, isOn: $onEntry)
          .settingAnchor("PlayerPreferencePanel/进入详情页自动播放")
          .piliCompactRowInsets()

        SettingToggle(title: "提前载入播放器", symbol: "bolt.circle.fill", color: .green, isOn: $preinitialize)
          .settingAnchor("PlayerPreferencePanel/提前载入播放器")
          .piliCompactRowInsets()
      }

      Section("播放") {
        RepeatPicker().piliCompactRowInsets()

        SettingToggle(title: "记住播放进度", symbol: "bookmark.fill", color: .blue, isOn: $remember)
          .settingAnchor("SettingsView/记住播放进度")
          .piliCompactRowInsets()

        SettingToggle(title: "提示上次观看的分 P", symbol: "rectangle.split.2x1.fill", color: .indigo, isOn: $continuePart)
          .settingAnchor("PlayerPreferencePanel/续播上次观看的分 P")
          .piliCompactRowInsets()

        Picker(selection: $episodeSkip) {
          ForEach(EpisodeSkipMode.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        } label: {
          SettingsRowLabel(title: "番剧片头片尾", symbol: "forward.end.alt.fill", color: .pink)
        }
        .settingAnchor("PlaybackOptionsView/番剧片头片尾")
        .piliCompactRowInsets()

        NavigationLink { DeferredPage { PlaybackSpeedPage() } } label: {
          SettingsRowLabel(title: "播放倍速", symbol: "gauge.with.dots.needle.50percent", color: .orange)
        }.settingAnchor("SettingsView/默认倍速").piliCompactRowInsets()
      }

      Section("播放页") {
        NavigationLink { DeferredPage { VideoDetailSettingsPage() } } label: {
          SettingsRowLabel(title: "视频详情页", symbol: "doc.richtext.fill", color: .blue)
        }.settingAnchor("SettingsView/详情与播放控制").piliCompactRowInsets()

        NavigationLink { DeferredPage { PlayerLayoutSettingsPage() } } label: {
          SettingsRowLabel(title: "画面布局", symbol: "rectangle.3.group.fill", color: .indigo)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { ViewportSettings() } } label: {
          SettingsRowLabel(title: "播放控件", symbol: "slider.horizontal.below.rectangle", color: .orange)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { FullscreenSettingsPage() } } label: {
          SettingsRowLabel(title: "全屏", symbol: "arrow.up.left.and.arrow.down.right", color: .teal)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { PortraitPlaybackSettingsPage() } } label: {
          SettingsRowLabel(title: "竖屏模式", symbol: "rectangle.portrait.fill", color: .pink)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { PlayerGestureSettingsPage() } } label: {
          SettingsRowLabel(title: "手势", symbol: "hand.draw.fill", color: .green)
        }.piliCompactRowInsets()
      }

      Section("后台与声音") {
        NavigationLink { DeferredPage { BackgroundPiPSettingsPage() } } label: {
          SettingsRowLabel(title: "后台与画中画", symbol: "pip.enter", color: .indigo)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { AudioLevelSettings() } } label: {
          SettingsRowLabel(title: "音量与均衡", symbol: "speaker.wave.3.fill", color: .pink)
        }.piliCompactRowInsets()

        NavigationLink { DeferredPage { NetworkSyncSettingsPage() } } label: {
          SettingsRowLabel(title: "缓冲与音画同步", symbol: "waveform.and.magnifyingglass", color: .blue)
        }.piliCompactRowInsets()
      }

      Section {
        NavigationLink { DeferredPage { SponsorSettings() } } label: {
          HStack {
            SettingsRowLabel(title: "空降助手", symbol: "forward.end.fill", color: .purple)
            Spacer(minLength: 8)
            Text(sponsorStatusLabel).font(.subheadline).foregroundStyle(.secondary)
          }
        }.settingAnchor("SettingsView/空降助手").piliCompactRowInsets()

        NavigationLink { DeferredPage { SponsorStatusView() } } label: {
          SettingsRowLabel(title: "空降节点状态", symbol: "heart.text.square.fill", color: .green)
        }.piliCompactRowInsets()
      }

      Section {
        NavigationLink { DeferredPage { SuperChatSettings() } } label: {
          SettingsRowLabel(title: "直播间", symbol: "dot.radiowaves.left.and.right", color: .red)
        }.settingAnchor("SettingsView/直播醒目留言").piliCompactRowInsets()

        NavigationLink { DeferredPage { KeyboardMouseSettingsPage() } } label: {
          SettingsRowLabel(title: "键盘与鼠标", symbol: "keyboard.fill", color: .gray)
        }.piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("播放")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 播放子页面

struct VideoEnhanceSettingsPage: View {
  @AppStorage(UpscaleSession.key) private var upscaleMode = 0
  @AppStorage("play.gravity") private var gravity = "fit"

  var body: some View {
    Form {
      Section {
        Picker(selection: $upscaleMode) {
          ForEach(UpscaleMode.allCases) { Text($0.label).tag($0.rawValue) }
        } label: {
          SettingsRowLabel(title: "Anime4K 超分辨率", symbol: "wand.and.stars", color: .orange)
        }.settingAnchor("ViewportSettings/番剧与国创超分辨率").piliCompactRowInsets()
      } header: {
        Text("画质增强")
      } footer: {
        Text("默认对番剧与国创生效，需要硬件解码支持。HDR 视频将保持原画输出。")
      }

      Section("解码与画面") {
        NavigationLink { DeferredPage { DecoderSettings() } } label: {
          SettingsRowLabel(title: "视频解码", symbol: "cpu", color: .gray)
        }.settingAnchor("PlaybackOptionsView/视频解码").piliCompactRowInsets()

        Picker(selection: $gravity) {
          ForEach(PictureFit.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        } label: {
          SettingsRowLabel(title: "默认画面比例", symbol: "aspectratio", color: .indigo)
        }.settingAnchor("PlaybackOptionsView/视频比例").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("画质增强")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct PlaybackSpeedPage: View {
  @AppStorage("play.rate") private var rate = 1.0
  @AppStorage(SpeedPresets.key) private var speedData = Data()
  @AppStorage("player.doubleSpeed") private var doubleSpeed = false
  @AppStorage("player.holdSpeed") private var hold = 3.0
  @AppStorage(PlayerSessionPreferences.temporaryKey) private var temporary = false

  var body: some View {
    Form {
      Section("默认倍速") {
        Picker("默认倍速", selection: $rate) {
          ForEach(SpeedPresets.decode(speedData), id: \.self) {
            Text("\($0.formatted())×").tag($0)
          }
        }.settingAnchor("SettingsView/默认倍速")

        NavigationLink("自定义倍速档位") { DeferredPage { SpeedSettings() } }
          .settingAnchor("SettingsView/自定义播放倍速")
      }

      Section {
        Toggle("长按时使用当前倍速的两倍", isOn: $doubleSpeed)
          .settingAnchor("PlayerPreferencePanel/长按时使用当前倍速的两倍")
        if !doubleSpeed {
          NavigationLink { DeferredPage { SpeedSettings() } } label: {
            LabeledContent("长按倍速", value: hold.formatted() + "×")
          }.settingAnchor("PlayerPreferencePanel/长按倍速")
        }
        Toggle("播放器调整仅用于本次播放", isOn: $temporary)
          .settingAnchor("PlayerPreferencePanel/播放器调整仅用于本次播放")
      } footer: {
        Text("“仅用于本次播放”开启后，在播放器里改的画质、倍速等不会保存为默认值。")
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("播放倍速")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct VideoDetailSettingsPage: View {
  @AppStorage("detail.expandIntro") private var expandIntro = false
  @AppStorage("detail.expandWide") private var expandWide = false
  @AppStorage("detail.summary") private var summary = false
  @AppStorage("detail.chapters") private var chapters = true
  @AppStorage("detail.related") private var related = true
  @AppStorage("detail.replies") private var replies = true
  @AppStorage("detail.online") private var online = false
  @AppStorage("detail.argue") private var argue = true
  @AppStorage("detail.dark") private var darkVideo = false
  @AppStorage("detail.coinLike") private var coinLike = false
  @AppStorage("detail.quickFav") private var quickFav = false
  @AppStorage("play.reverseFirst") private var reverseFirst = true

  var body: some View {
    Form {
      Section("详情页内容") {
        Toggle("默认展开视频简介", isOn: $expandIntro)
        if !expandIntro { Toggle("横屏时展开简介", isOn: $expandWide) }
        Toggle("显示视频总结", isOn: $summary)
        Toggle("显示视频章节", isOn: $chapters)
        Toggle("显示相关推荐", isOn: $related)
        Toggle("显示评论入口", isOn: $replies)
        Toggle("显示正在观看人数", isOn: $online)
        Toggle("显示视频争议提示", isOn: $argue)
        Toggle("视频详情使用深色外观", isOn: $darkVideo)
      }
      Section("互动与选集") {
        Toggle("投币时同时点赞", isOn: $coinLike)
        Toggle("快速收藏", isOn: $quickFav)
        if quickFav { NavigationLink("快速收藏夹") { DeferredPage { QuickFolderChoice() } } }
        Toggle("分 P 或合集倒序后从首集播放", isOn: $reverseFirst)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("视频详情页")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct PlayerLayoutSettingsPage: View {
  @AppStorage("layout.horizontal") private var horizontalPref: Bool?
  private var horizontal: Bool { horizontalPref ?? WindowCanvas.shared.large }
  @AppStorage("layout.member") private var sideMember: Bool?
  @AppStorage("play.gravity") private var gravity = "fit"
  @AppStorage("player.shrink") private var shrink = true
  @AppStorage("player.edgeToEdge") private var edges = false

  var body: some View {
    Form {
      Section("画面布局") {
        Toggle("使用横屏布局", isOn: $horizontalPref.or { WindowCanvas.shared.large })
        Toggle(
          "横屏时在侧栏打开 UP 主空间",
          isOn: Binding(get: { sideMember ?? horizontal }, set: { sideMember = $0 })
        )
        Picker("默认画面比例", selection: $gravity) {
          ForEach(PictureFit.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
        }
        Toggle("双指允许缩小画面", isOn: $shrink)
        Toggle("播放画面延伸到屏幕边缘", isOn: $edges)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("画面布局")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct FullscreenSettingsPage: View {
  @AppStorage("theater.orientation") private var orientationPref: Int?
  @AppStorage("theater.autoEnter") private var autoEnter = false
  @AppStorage("theater.autoExit") private var autoExit = true
  @AppStorage("theater.swipe") private var screenSwipe = true
  @AppStorage("theater.reverseSwipe") private var reverseSwipe = false
  @AppStorage("theater.battery") private var battery = true
  @AppStorage("theater.actionBar") private var fsActions = true
  @AppStorage("theater.lockButton") private var lockButton = true
  @AppStorage("theater.captureButton") private var captureButton = true

  var body: some View {
    Form {
      Section("全屏行为") {
        Picker("全屏方向", selection: $orientationPref.or { TheaterOrientation.defaultMode }) {
          ForEach(FullscreenMode.allCases, id: \.rawValue) { v in Text(v.title).tag(v.rawValue) }
        }
        Toggle("开始播放时进入全屏", isOn: $autoEnter)
        Toggle("播完退出全屏", isOn: $autoExit)
        Toggle("上下滑动切换全屏", isOn: $screenSwipe)
        if screenSwipe { Toggle("反转全屏手势方向", isOn: $reverseSwipe) }
      }
      Section("全屏界面") {
        Toggle("全屏显示电量", isOn: $battery)
        Toggle("全屏显示点赞、投币和收藏", isOn: $fsActions)
        Toggle("全屏显示锁定按钮", isOn: $lockButton)
        Toggle("全屏显示截图按钮", isOn: $captureButton)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("全屏")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct PortraitPlaybackSettingsPage: View {
  @AppStorage("layout.verticalMedia") private var tall = false

  var body: some View {
    Form {
      Section {
        Toggle("扩大竖屏视频画面", isOn: $tall)
      } footer: {
        Text("打开竖屏视频时会预先识别竖屏宽高比并以竖向画面载入；开启扩大后将展示更高比例的竖屏画幅。")
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("竖屏模式")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct PlayerGestureSettingsPage: View {
  @AppStorage("player.seekPreview") private var seekPreview = true
  @AppStorage("player.trend") private var trend = false
  @AppStorage("player.quickDouble") private var quick = false
  @AppStorage("player.seekStep") private var step = 10.0
  @AppStorage("player.slideLevels") private var slide = true
  @AppStorage(PlayerSlide.seekCurveKey) private var seekCurve = true
  @AppStorage("player.relativeSeek") private var relative = false
  @AppStorage("player.slideRange") private var travel = 90.0
  @AppStorage("player.doubleSpeed") private var double = false
  @AppStorage("player.holdSpeed") private var hold = 3.0

  var body: some View {
    Form {
      Section("进度条") {
        Toggle("拖动时预览画面", isOn: $seekPreview)
        Toggle("显示高能进度条", isOn: $trend)
      }
      Section {
        Toggle("双击左右两侧快退或快进", isOn: $quick)
        if quick {
          SettingStepper(title: "快进快退", value: $step, range: 1...180) { "\(Int($0)) 秒" }
        }
        Toggle("上下滑动调节亮度和音量", isOn: $slide)
        Toggle("横滑进度随视频时长调整", isOn: $seekCurve)
        if !seekCurve {
          Toggle("按视频时长比例滑动", isOn: $relative)
          SettingStepper(title: "横滑整屏", value: $travel, range: 1...600) { relative ? "\(Int($0))%" : "\(Int($0)) 秒" }
        }
        Toggle("长按时使用当前倍速的两倍", isOn: $double)
        if !double {
          NavigationLink { DeferredPage { SpeedSettings() } } label: {
            LabeledContent("长按倍速", value: hold.formatted() + "×")
          }
        }
      } header: {
        Text("播放器手势")
      } footer: {
        Text("“横滑整屏”是手指横向划过整个画面时跳转的距离。")
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("手势")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct BackgroundPiPSettingsPage: View {
  @AppStorage(VideoTransport.backgroundKey) private var backgroundPlay = false
  @AppStorage(InterfaceInteraction.pauseWhenBackground) private var pauseWhenBg = false
  @AppStorage(SystemMediaControls.key) private var systemMedia = true
  @AppStorage("play.autoPiP") private var pip = false
  @AppStorage("dm.quietPiP") private var quietPiP = false

  var body: some View {
    Form {
      Section("后台播放") {
        Toggle("进入后台时继续播放", isOn: $backgroundPlay)
        Toggle(isOn: $pauseWhenBg) {
          Text("切到后台时暂停视频")
          Text("返回时继续播放，画中画和后台收听除外").font(.caption).foregroundStyle(.secondary)
        }
        Toggle("锁屏与控制中心播放控件", isOn: $systemMedia)
      }
      Section("画中画") {
        Toggle("自动进入画中画", isOn: $pip)
        Toggle("画中画时暂停加载视频弹幕", isOn: $quietPiP)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("后台与画中画")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct NetworkSyncSettingsPage: View {
  @AppStorage(VideoTransport.bufferKey) private var networkBuffer = 16.0
  @AppStorage(VideoTransport.liveBufferKey) private var liveBuffer = 0.0
  private func seconds(_ v: Double) -> String { v == 0 ? "自动" : v.formatted() + " 秒" }

  var body: some View {
    Form {
      Section {
        NavigationLink("缓冲容量") { DeferredPage { MediaBufferSettings() } }
        SettingStepper(title: "视频预缓冲", value: $networkBuffer, range: 0...3600, format: seconds)
        SettingStepper(title: "直播预缓冲", value: $liveBuffer, range: 0...3600, format: seconds)
      } header: {
        Text("网络缓冲")
      } footer: {
        Text("设为 0 时由系统根据网络状况自动决定。")
      }
      Section("音画同步") {
        TimingSettings()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("缓冲与音画同步")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct KeyboardMouseSettingsPage: View {
  @AppStorage("player.scrollVolume") private var scrollVolume = true
  @AppStorage("player.keyboard") private var keyboard = true

  var body: some View {
    Form {
      Section {
        Toggle("滚轮调节音量", isOn: $scrollVolume)
        Toggle("启用播放快捷键", isOn: $keyboard)
      } footer: {
        if keyboard {
          Text("空格播放或暂停，方向键调节进度和音量，F 切换全屏，D 切换弹幕，M 静音，方括号切集，逗号和句点调倍速。")
        }
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("键盘与鼠标")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 弹幕与字幕（对齐轻哩官方结构）

typealias DanmakuSettingsPage = DanmakuSubtitleSettingsPage

struct DanmakuSubtitleSettingsPage: View {
  @AppStorage("video.danmaku.enabled") private var dm = true
  @AppStorage("dm.tap") private var tapDM = true
  @AppStorage(SubtitlePreference.key) private var captionPreference = 0

  var body: some View {
    Form {
      Section("弹幕") {
        SettingToggle(title: "显示弹幕", symbol: "text.bubble.fill", color: .teal, isOn: $dm)
          .settingAnchor("SettingsView/显示弹幕").piliCompactRowInsets()

        SettingToggle(title: "点按弹幕时悬停", symbol: "hand.tap.fill", color: .teal, isOn: $tapDM)
          .settingAnchor("SettingsView/点按弹幕时悬停").piliCompactRowInsets()

        NavigationLink { DeferredPage { DanmakuAppearancePage() } } label: {
          SettingsRowLabel(title: "弹幕样式", symbol: "textformat", color: .teal)
        }.settingAnchor("SettingsView/弹幕样式与过滤").piliCompactRowInsets()

        NavigationLink { DeferredPage { DanmakuFilterPage() } } label: {
          SettingsRowLabel(title: "弹幕屏蔽", symbol: "line.3.horizontal.decrease.circle.fill", color: .gray)
        }.settingAnchor("SettingsView/弹幕关键词屏蔽").piliCompactRowInsets()
      }

      Section("字幕") {
        Picker(selection: $captionPreference) {
          ForEach(SubtitlePreference.allCases, id: \.rawValue) { option in
            Text(option.title).tag(option.rawValue)
          }
        } label: {
          SettingsRowLabel(title: "默认字幕", symbol: "captions.bubble.fill", color: .blue)
        }
        .settingAnchor("PlayerPreferencePanel/默认字幕")
        .piliCompactRowInsets()

        NavigationLink { DeferredPage { CaptionStylePanel() } } label: {
          SettingsRowLabel(title: "字幕样式", symbol: "textformat.abc", color: .indigo)
        }.settingAnchor("PlayerPreferencePanel/字幕样式").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("弹幕与字幕")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Focused Danmaku appearance page matching official 轻哩 `弹幕样式`, with immediate live persistence.
struct DanmakuAppearancePage: View {
  @AppStorage("dm.fontSize") private var normal = 15.0
  @AppStorage("dm.fullFontSize") private var full = 18.0
  @AppStorage("dm.opacity") private var opacity = 1.0
  @AppStorage("dm.area") private var area = 0.5
  @AppStorage(DanmakuStyle.key) private var styleData = Data()

  private var style: DanmakuStyle { DanmakuStyle.decode(styleData) }
  private func updateStyle(_ mutate: (inout DanmakuStyle) -> Void) {
    var next = style
    mutate(&next)
    try? next.save()
  }
  private func binding<T>(_ kp: WritableKeyPath<DanmakuStyle, T>) -> Binding<T> {
    Binding(
      get: { style[keyPath: kp] },
      set: { val in updateStyle { $0[keyPath: kp] = val } }
    )
  }

  /// Speed multiplier mapped to scroll duration (7.0s = 1.0x).
  private var speedMultiplier: Binding<Double> {
    Binding(
      get: { min(2.0, max(0.5, (7.0 / max(1.0, style.duration) * 10).rounded() / 10)) },
      set: { mult in
        let clamped = min(2.0, max(0.5, mult))
        updateStyle { $0.duration = min(50, max(1, (7.0 / clamped * 10).rounded() / 10)) }
      }
    )
  }

  private var preview: some View {
    let s = style
    let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    let font = Font.system(size: normal, weight: weights[min(8, max(0, s.fontWeight - 1))])
    func line(_ text: String, _ color: Color) -> some View {
      Text(text).font(font).foregroundStyle(color)
        .shadow(color: .black.opacity(s.stroke > 0 ? 0.9 : 0), radius: s.stroke / 2)
        .shadow(color: .black.opacity(s.stroke > 0 ? 0.9 : 0), radius: s.stroke / 2)
    }
    return ZStack(alignment: .topLeading) {
      LinearGradient(colors: [Color(white: 0.3), Color(white: 0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
      VStack(alignment: .leading, spacing: normal * (s.lineHeight - 1) + 4) {
        line("前方高能预警！", .white).padding(.leading, 40)
        line("这个画面太好看了", s.monochrome ? .white : .yellow).padding(.leading, 120)
        line("哈哈哈哈哈", .white).padding(.leading, 12)
      }
      .opacity(opacity)
      .padding(.top, 14)
    }
    .frame(height: 136)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .accessibilityHidden(true)
  }

  var body: some View {
    Form {
      Section {
        preview.listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
      }
      Section("显示") {
        MediaTextScaleControl(title: "普通字号", points: $normal)
        MediaTextScaleControl(title: "全屏字号", points: $full)
        SettingSlider(title: "不透明度", value: $opacity, range: 0...1)
          .settingAnchor("SettingsView/弹幕不透明度")
        SettingSlider(title: "显示区域", value: $area, range: 0.1...1, step: 0.1)
          .settingAnchor("SettingsView/滚动弹幕区域")
        SettingStepper(title: "字重", value: binding(\.fontWeight).asDouble, range: 1...9) { "\(Int($0))" }
        SettingStepper(title: "描边", value: binding(\.stroke), range: 0...5, step: 0.5)
        SettingStepper(title: "行高", value: binding(\.lineHeight), range: 0.8...3, step: 0.1) {
          $0.formatted(.number.precision(.fractionLength(1)))
        }
      }
      Section("运动") {
        SettingSlider(title: "弹幕速度", value: speedMultiplier, range: 0.5...2.0, step: 0.1) {
          $0.formatted(.number.precision(.fractionLength(1))) + "×"
        }
        Toggle("滚动弹幕等速移动", isOn: binding(\.fixedVelocity).withTouchFeedback)
        Toggle("固定弹幕改为滚动", isOn: binding(\.convertFixed).withTouchFeedback)
        Toggle("允许密集弹幕重叠", isOn: binding(\.dense).withTouchFeedback)
      }
      Section("颜色") {
        Toggle("普通弹幕显示为白色", isOn: binding(\.monochrome).withTouchFeedback)
        Toggle("显示会员渐变色", isOn: binding(\.showVIP))
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("弹幕样式")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Focused Danmaku filter page matching official 轻哩 `弹幕屏蔽`.
struct DanmakuFilterPage: View {
  @AppStorage("dm.blocked") private var blockedKeywords = ""
  @AppStorage(DanmakuStyle.key) private var styleData = Data()
  @State private var regexDraft = ""
  @State private var senderDraft = ""
  @State private var regexError: String?

  private var style: DanmakuStyle { DanmakuStyle.decode(styleData) }
  private func updateStyle(_ mutate: (inout DanmakuStyle) -> Void) {
    var next = style
    mutate(&next)
    do {
      try next.save()
      regexError = nil
    } catch {
      regexError = error.localizedDescription
    }
  }
  private func binding<T>(_ kp: WritableKeyPath<DanmakuStyle, T>) -> Binding<T> {
    Binding(
      get: { style[keyPath: kp] },
      set: { val in updateStyle { $0[keyPath: kp] = val } }
    )
  }
  private func countLabel(_ text: String) -> String {
    let n = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    return n == 0 ? "未设置" : "\(n) 条"
  }

  var body: some View {
    Form {
      Section {
        Toggle("屏蔽滚动弹幕", isOn: binding(\.hideScroll).withTouchFeedback)
        Toggle("屏蔽顶部弹幕", isOn: binding(\.hideTop).withTouchFeedback)
        Toggle("屏蔽底部弹幕", isOn: binding(\.hideBottom).withTouchFeedback)
        Toggle("屏蔽特殊弹幕", isOn: binding(\.hideSpecial).withTouchFeedback)
        Toggle("合并重复弹幕", isOn: binding(\.merge))
        SettingStepper(title: "最低权重", value: binding(\.minimumWeight).asDouble, range: 0...11) { "\(Int($0))" }
      } header: {
        Text("按类型屏蔽")
      } footer: {
        Text("权重低于设定值的弹幕不显示，数值越高过滤越多。")
      }

      Section("屏蔽规则") {
        NavigationLink {
          SettingTextPage(title: "屏蔽关键词", footer: "每行一个关键词，弹幕包含任一关键词时不显示。", text: $blockedKeywords)
        } label: {
          LabeledContent("屏蔽关键词", value: countLabel(blockedKeywords))
        }

        NavigationLink {
          SettingTextPage(
            title: "屏蔽正则",
            footer: "每行一条正则表达式，弹幕内容匹配任一条时不显示。",
            text: $regexDraft,
            monospaced: true
          )
          .onDisappear { updateStyle { $0.expressions = regexDraft } }
        } label: {
          LabeledContent("屏蔽正则", value: countLabel(style.expressions))
        }

        NavigationLink {
          SettingTextPage(
            title: "屏蔽发送者",
            footer: "每行一个发送者标识（弹幕的用户哈希），来自这些用户的弹幕不显示。",
            text: $senderDraft,
            monospaced: true
          )
          .onDisappear { updateStyle { $0.senders = senderDraft } }
        } label: {
          LabeledContent("屏蔽发送者", value: countLabel(style.senders))
        }

        NavigationLink("账号屏蔽规则") { DeferredPage { AccountBulletRulePanel() } }
      }

      if let regexError {
        Text(regexError).font(.footnote).foregroundStyle(.red)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("弹幕屏蔽")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      regexDraft = style.expressions
      senderDraft = style.senders
    }
  }
}

// MARK: - 首页与推荐（对齐轻哩官方结构）

struct HomeRecommendationSettingsPage: View {
  @AppStorage("feed.mobile") private var mobile = true
  @AppStorage("feed.keepPrevious") private var keepPrevious = true
  @AppStorage("feed.hotEntrances") private var hotEntrances = false
  @AppStorage("discovery.pgcTimeline") private var timeline = true

  var body: some View {
    Form {
      Section {
        Picker(selection: $mobile) {
          Text("移动端").tag(true)
          Text("网页端").tag(false)
        } label: {
          SettingsRowLabel(title: "推荐来源", symbol: "iphone", color: .purple)
        }
        .settingAnchor("RecommendationSettings/使用移动端推荐")
        .piliCompactRowInsets()

        SettingToggle(title: "显示换一批按钮", symbol: "arrow.triangle.2.circlepath", color: .blue, isOn: $keepPrevious)
          .settingAnchor("RecommendationSettings/保留上次推荐")
          .piliCompactRowInsets()

        NavigationLink { DeferredPage { RecommendationSettings() } } label: {
          SettingsRowLabel(title: "推荐过滤", symbol: "line.3.horizontal.decrease.circle.fill", color: .orange)
        }.settingAnchor("SettingsView/推荐过滤").piliCompactRowInsets()
      } header: {
        Text("推荐")
      } footer: {
        Text("刷新后，「换一批」出现在新推荐和上次推荐之间。推荐的发布时间按投稿时间估算，可能略早。")
      }

      Section("热门与番剧") {
        SettingToggle(title: "显示榜单快捷入口", symbol: "list.bullet.rectangle.fill", color: .red, isOn: $hotEntrances)
          .settingAnchor("RecommendationSettings/显示榜单快捷入口")
          .piliCompactRowInsets()

        SettingToggle(title: "番剧首页显示更新日历", symbol: "calendar", color: .red, isOn: $timeline)
          .settingAnchor("SettingsView/番剧首页显示更新日历")
          .piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("首页与推荐")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 搜索（对齐轻哩官方结构）

struct SearchSettingsPage: View {
  @AppStorage("search.save") private var search = true
  @AppStorage("search.hot") private var hot = true
  @AppStorage("search.defaultWord") private var defaultWord = false
  @AppStorage("search.picks") private var picks = true
  @AppStorage("search.suggest") private var suggestions = true
  @State private var notice: String?

  var body: some View {
    Form {
      Section("搜索发现") {
        SettingToggle(title: "显示搜索默认词", symbol: "text.magnifyingglass", color: .blue, isOn: $defaultWord)
          .settingAnchor("SettingsView/显示搜索默认词").piliCompactRowInsets()

        SettingToggle(title: "显示热搜", symbol: "flame.fill", color: .red, isOn: $hot)
          .settingAnchor("SettingsView/显示热搜").piliCompactRowInsets()

        SettingToggle(title: "显示猜你想搜", symbol: "sparkles", color: .purple, isOn: $picks)
          .settingAnchor("SettingsView/显示猜你想搜").piliCompactRowInsets()

        SettingToggle(title: "输入时显示搜索建议", symbol: "text.cursor", color: .gray, isOn: $suggestions)
          .settingAnchor("SettingsView/输入时显示搜索建议").piliCompactRowInsets()
      }

      Section("搜索记录") {
        SettingToggle(title: "保存搜索记录", symbol: "clock.arrow.circlepath", color: .gray, isOn: $search)
          .settingAnchor("SettingsView/保存搜索记录").piliCompactRowInsets()

        Button(role: .destructive) {
          UserDefaults.standard.removeObject(forKey: "search.history")
          notice = "已清空搜索记录"
        } label: {
          SettingsRowLabel(title: "清空搜索记录", symbol: "trash.fill", color: .red)
        }.settingAnchor("SettingsView/清空搜索记录").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("搜索")
    .navigationBarTitleDisplayMode(.inline)
    .alert("搜索", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
      Button("好") {}
    } message: {
      Text(notice ?? "")
    }
  }
}

/// Compatibility wrapper preserved for deep-link & Agent bridge callers.
struct SearchAndNoticeSettingsPage: View {
  var body: some View {
    SearchSettingsPage()
  }
}

// MARK: - 内容与评论

struct ContentSettingsPage: View {
  @AppStorage("creator.shop") private var shop = false

  var body: some View {
    Form {
      Section("评论与动态") {
        NavigationLink { DeferredPage { ReplyFilterPanel() } } label: {
          SettingsRowLabel(title: "评论设置", symbol: "bubble.left.fill", color: .teal)
        }.settingAnchor("SettingsView/评论设置").piliCompactRowInsets()

        NavigationLink { DeferredPage { CommunityFilterPanel() } } label: {
          SettingsRowLabel(title: "动态筛选", symbol: "person.2.fill", color: .blue)
        }.settingAnchor("SettingsView/动态筛选").piliCompactRowInsets()
      }

      Section("图片") {
        NavigationLink { DeferredPage { GallerySettings() } } label: {
          SettingsRowLabel(title: "图片与实况照片", symbol: "photo.fill", color: .pink)
        }.settingAnchor("SettingsView/图片与实况照片").piliCompactRowInsets()
      }

      Section("UP 主空间") {
        CreatorSectionPreference().piliCompactRowInsets()

        SettingToggle(title: "空间显示 UP 主的小店", symbol: "bag.fill", color: .orange, isOn: $shop)
          .settingAnchor("SettingsView/空间显示 UP 主的小店").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("内容与评论")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 账号与隐私

struct AccountPrivacySettingsPage: View {
  @AppStorage("vip.autoExperience") private var vipExperience = true

  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { SettingsAccountActions() } } label: {
          SettingsRowLabel(title: "切换与退出账号", symbol: "person.2.fill", color: .blue)
        }.piliCompactRowInsets()

        Toggle(isOn: $vipExperience) {
          SettingsRowLabel(title: "自动领取大会员经验", symbol: "crown.fill", color: .orange)
        }.settingAnchor("SettingsView/自动领取大会员经验").piliCompactRowInsets()

        NavigationLink { DeferredPage { DeviceIdentityPanel() } } label: {
          SettingsRowLabel(title: "客户端设备标识", symbol: "iphone.gen3", color: .gray)
        }.settingAnchor("SettingsView/客户端设备标识").piliCompactRowInsets()
      } footer: {
        Text("每天打开应用时为大会员账号领取一次每日经验，成功后会提示。")
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("账号与隐私")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 存储与备份

struct StorageBackupSettingsPage: View {
  @State private var exporting = false
  @State private var importing = false
  @State private var backup: PreferencesFile?
  @State private var restore: SettingsRestore?
  @State private var msg: String?

  var body: some View {
    Form {
      Section("本地存储") {
        NavigationLink { DeferredPage { ArtworkCacheSettings() } } label: {
          SettingsRowLabel(title: "图片缓存", symbol: "photo.stack.fill", color: .pink)
        }.settingAnchor("SettingsView/图片缓存").piliCompactRowInsets()

        NavigationLink { DeferredPage { DataPackPanel() } } label: {
          SettingsRowLabel(title: "本地数据包", symbol: "externaldrive.fill", color: .gray)
        }.settingAnchor("SettingsView/本地数据包").piliCompactRowInsets()
      }

      Section("配置备份与恢复") {
        NavigationLink { DeferredPage { WebBackup() } } label: {
          SettingsRowLabel(title: "WebDAV 备份", symbol: "icloud.fill", color: .blue)
        }.settingAnchor("SettingsView/WebDAV 备份").piliCompactRowInsets()

        Button {
          Task {
            do {
              backup = try await Task.detached(priority: .userInitiated) {
                try PreferencesFile(prefs: .current())
              }.value
              exporting = true
            } catch { msg = error.localizedDescription }
          }
        } label: {
          SettingsRowLabel(title: "导出设置", symbol: "square.and.arrow.up", color: .blue)
        }.settingAnchor("SettingsView/导出设置").piliCompactRowInsets()

        Button { importing = true } label: {
          SettingsRowLabel(title: "从文件恢复", symbol: "square.and.arrow.down", color: .blue)
        }.settingAnchor("SettingsView/从文件恢复").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("存储与备份")
    .navigationBarTitleDisplayMode(.inline)
    .fileExporter(
      isPresented: $exporting, document: backup, contentType: .json,
      defaultFilename: "PiliNative-settings"
    ) { r in if case .failure(let e) = r { msg = e.localizedDescription } }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      Task {
        do {
          let u = try result.get()
          restore = try await Task.detached(priority: .userInitiated) {
            let granted = u.startAccessingSecurityScopedResource()
            defer { if granted { u.stopAccessingSecurityScopedResource() } }
            let size = try u.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= BackupFormat.limit else { throw ServiceError("文件过大") }
            return try SettingsRestore(Data(contentsOf: u, options: .mappedIfSafe))
          }.value
        } catch { msg = error.localizedDescription }
      }
    }
    .confirmationDialog(
      "覆盖当前设置？", isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } }),
      presenting: restore
    ) { p in
      Button("恢复") {
        Task {
          do {
            try await Task.detached(priority: .userInitiated) { try p.apply() }.value
            msg = "已恢复设置"
          } catch { msg = error.localizedDescription }
        }
      }
    } message: { p in
      Text(p.summary)
    }
    .alert("备份与恢复", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) {
      Button("好") {}
    } message: {
      Text(msg ?? "")
    }
  }
}

// MARK: - 网络与支持

struct NetworkSupportSettingsPage: View {
  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { ConnectionSettings() } } label: {
          SettingsRowLabel(title: "网络连接", symbol: "network", color: .blue)
        }.settingAnchor("SettingsView/网络连接").piliCompactRowInsets()

        NavigationLink { DeferredPage { DiagnosticView() } } label: {
          SettingsRowLabel(title: "诊断日志", symbol: "waveform.path.ecg", color: .gray)
        }.settingAnchor("SettingsView/诊断日志").piliCompactRowInsets()

        NavigationLink { DeferredPage { VersionPanel() } } label: {
          SettingsRowLabel(title: "版本与更新", symbol: "arrow.down.app.fill", color: .blue)
        }.settingAnchor("SettingsView/版本与更新").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("网络与支持")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 关于

struct AboutSettingsPage: View {
  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { AboutPanel() } } label: {
          SettingsRowLabel(title: "关于与数据管理", symbol: "info.circle.fill", color: .gray)
        }.settingAnchor("SettingsView/关于与数据管理").piliCompactRowInsets()

        NavigationLink { DeferredPage { OpenSourceNotices() } } label: {
          SettingsRowLabel(title: "开源许可", symbol: "doc.text.fill", color: .gray)
        }.settingAnchor("SettingsView/开源许可").piliCompactRowInsets()

        Link(destination: UpstreamRelease.lilite) {
          SettingsRowLabel(title: "项目源码", symbol: "chevron.left.forwardslash.chevron.right", color: .gray)
        }.piliCompactRowInsets()
      } footer: {
        Text("轻哩 LiLite").frame(maxWidth: .infinity).padding(.vertical, 6)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("关于")
    .navigationBarTitleDisplayMode(.inline)
  }
}
