import SwiftUI

private struct FocusedSettingKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
  fileprivate var focusedSetting: String? {
    get { self[FocusedSettingKey.self] }
    set { self[FocusedSettingKey.self] = newValue }
  }
}

private struct SettingFocusModifier: ViewModifier {
  let anchor: String
  @Environment(\.focusedSetting) private var selected
  @ViewBuilder func body(content: Content) -> some View {
    if selected != nil {
      content.id(anchor).listRowBackground(selected == anchor ? Color.accentColor.opacity(0.14) : nil)
    } else { content }
  }
}
extension View {
  func settingAnchor(_ key: String) -> some View { modifier(SettingFocusModifier(anchor: key)) }
}

struct NativeSettingsResults: View {
  let query: String
  var body: some View {
    let rows = SettingSearchRow.matches(query)
    if rows.isEmpty { ContentUnavailableView.search(text: query) }
    else {
      Section("设置搜索结果") {
        ForEach(rows) { item in
          let target = item.location()
          NavigationLink {
            ScrollViewReader { scroll in
              Self.destination(item)
                .piliCompactSettingsList()
                .environment(\.focusedSetting, target.anchor)
                .task(id: item.id) {
                  await Task.yield()
                  scroll.scrollTo(target.anchor, anchor: .center)
                  do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                  scroll.scrollTo(target.anchor, anchor: .center)
                }
            }
          } label: {
            VStack(alignment: .leading, spacing: 3) {
              Text(item.title).font(.body)
              Text(target.hint.map { item.section + " · " + $0 } ?? item.section).font(.caption).foregroundStyle(.secondary)
            }
          }
          .piliCompactRowInsets()
        }
      }
    }
  }
  @MainActor static func destination(_ item: SettingSearchRow) -> AnyView {
    switch item.screen {
    case "SettingsView":
      return settingsCategoryDestination(for: item.title)
    case "PlaybackOptionsView": return AnyView(PlaybackOptionsView())
    case "DecoderSettings": return AnyView(DecoderSettings())
    case "GallerySettings": return AnyView(GallerySettings())
    case "SuperChatSettings": return AnyView(SuperChatSettings())
    case "SponsorSettings": return AnyView(SponsorSettings())
    case "ViewportSettings": return AnyView(ViewportSettings())
    case "APIProxyPanel": return AnyView(APIProxyPanel())
    case "ArtworkCacheSettings": return AnyView(ArtworkCacheSettings())
    case "AudioLevelSettings": return AnyView(AudioLevelSettings())
    case "ConnectionSettings": return AnyView(ConnectionSettings())
    case "DanmakuStylePanel": return AnyView(DanmakuStylePanel())
    case "DeviceIdentityPanel": return AnyView(DeviceIdentityPanel())
    case "InteractionScaleOptions": return AnyView(InteractionScaleOptions())
    case "LiveCDNSettings": return AnyView(LiveCDNSettings())
    case "MediaBufferSettings": return AnyView(MediaBufferSettings())
    case "MediaProfilePanel": return AnyView(MediaProfilePanel(cellular: item.cellular == true))
    case "MotionSettings": return AnyView(MotionSettings())
    case "NavigationLayoutPanel": return AnyView(NavigationLayoutPanel())
    case "PlayerPreferencePanel": return AnyView(PlayerPreferencePanel())
    case "CaptionStylePanel": return AnyView(CaptionStylePanel())
    case "RecommendationSettings": return AnyView(RecommendationSettings())
    case "VersionPanel": return AnyView(VersionPanel())
    case "ReplyFilterPanel": return AnyView(ReplyFilterPanel())
    case "SpeedSettings": return AnyView(SpeedSettings())
    case "ThemePicker": return AnyView(ThemePicker())
    case "TypographyPanel": return AnyView(TypographyPanel())
    case "DisplayPanel": return AnyView(DisplayPanel())
    case "VODLineSettings": return AnyView(VODLineSettings())
    case "CommunityFilterPanel": return AnyView(CommunityFilterPanel())
    case "BadgePreferences": return AnyView(BadgePreferences())
    case "SponsorStatusView": return AnyView(SponsorStatusView())
    case "AgentSettingsView": return AnyView(AgentSettingsView())
    case "NavigationGestureSettingsPage": return AnyView(NavigationGestureSettingsPage())
    case "NotificationSettingsPage": return AnyView(NotificationSettingsPage())
    case "HomeRecommendationSettingsPage": return AnyView(HomeRecommendationSettingsPage())
    case "SearchSettingsPage": return AnyView(SearchSettingsPage())
    default: return AnyView(ContentUnavailableView("未找到设置", systemImage: "slider.horizontal.3"))
    }
  }

  @MainActor private static func settingsCategoryDestination(for title: String) -> AnyView {
    switch title {
    case "外观模式", "主题颜色", "字体与字号", "刷新率", "界面与手势",
         "首页单列模式", "无边框视频卡片", "封面比例", "卡片显示发布日期",
         "深色模式使用纯黑背景", "深色模式调暗网络图片", "图片叠加色", "提示不透明度":
      return AnyView(AppearanceSettingsPage())
    case "导航布局", "在「我的」显示 Agent 模式", "长按底栏打开 Agent", "顶栏渐变模糊",
         "从屏幕边缘滑动返回", "左滑直接回首页", "触感反馈", "切换导航栏时震动",
         "卡片一镜到底", "网页链接默认用浏览器打开":
      return AnyView(NavigationGestureSettingsPage())
    case "未读提醒", "隐藏收到的赞":
      return AnyView(NotificationSettingsPage())
    case "播放器内核", "画面与音轨", "详情与播放控制", "默认倍速", "自定义播放倍速", "记住播放进度", "空降助手", "直播醒目留言":
      return AnyView(PlaybackSettingsPage())
    case "显示弹幕", "点按弹幕时悬停", "弹幕不透明度", "滚动弹幕区域", "弹幕样式与过滤", "弹幕关键词屏蔽":
      return AnyView(DanmakuSubtitleSettingsPage())
    case "推荐过滤", "番剧首页显示更新日历":
      return AnyView(HomeRecommendationSettingsPage())
    case "显示搜索默认词", "显示热搜", "显示猜你想搜", "输入时显示搜索建议", "保存搜索记录", "清空搜索记录":
      return AnyView(SearchSettingsPage())
    case "评论设置", "动态筛选", "图片与实况照片", "空间显示 UP 主的小店":
      return AnyView(ContentSettingsPage())
    case "自动领取大会员经验", "客户端设备标识":
      return AnyView(AccountPrivacySettingsPage())
    case "图片缓存", "WebDAV 备份", "本地数据包", "导出设置", "从文件恢复":
      return AnyView(StorageBackupSettingsPage())
    case "网络连接", "诊断日志", "版本与更新":
      return AnyView(NetworkSupportSettingsPage())
    case "关于与数据管理", "开源许可":
      return AnyView(AboutSettingsPage())
    default:
      return AnyView(SettingsView(allowSplit: false))
    }
  }
}
