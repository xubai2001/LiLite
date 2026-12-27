import SwiftUI

/// Native screens that the AI Agent can open on behalf of the user from anywhere in the app.
enum AgentModalScreen: String, Identifiable, Equatable {
  case settings
  case agentSettings
  case appearanceSettings
  case playbackSettings
  case danmakuSettings
  case contentSettings
  case searchNoticeSettings
  case accountPrivacySettings
  case storageBackupSettings
  case networkSupportSettings
  case aboutSettings
  case accountManagement
  case listen
  case inbox
  case watchLater
  case favorites
  case history
  case downloads
  case login

  var id: String { rawValue }

  var title: String {
    switch self {
    case .settings: return "应用设置"
    case .agentSettings: return "AI Agent 设置"
    case .appearanceSettings: return "外观与界面设置"
    case .playbackSettings: return "播放与音画设置"
    case .danmakuSettings: return "弹幕设置"
    case .contentSettings: return "内容与浏览设置"
    case .searchNoticeSettings: return "搜索与提醒设置"
    case .accountPrivacySettings: return "账号与隐私设置"
    case .storageBackupSettings: return "存储与备份设置"
    case .networkSupportSettings: return "网络与支持设置"
    case .aboutSettings: return "关于"
    case .accountManagement: return "账号管理与隐私"
    case .listen: return "听视频"
    case .inbox: return "消息中心"
    case .watchLater: return "稍后再看"
    case .favorites: return "我的收藏"
    case .history: return "观看历史"
    case .downloads: return "离线缓存"
    case .login: return "登录账号"
    }
  }
}

/// App-wide bridge allowing the AI Agent to inspect and drive global navigation, accounts,
/// modal screens, and the currently active video player.
@MainActor final class AgentAppBridge: ObservableObject {
  static let shared = AgentAppBridge()

  @Published var presentedScreen: AgentModalScreen?

  weak var accounts: AccountContext?
  var activeVideoContext: AgentVideoContext?
  var activeTab: MainTab = .home

  var onSelectTab: (@MainActor (MainTab) -> Void)?
  var onOpenSharedLink: (@MainActor (SharedLink) -> Void)?
  var onReturnHome: (@MainActor () -> Void)?
  var onDismissAgentSheet: (@MainActor () -> Void)?

  private init() {}

  func switchTab(_ tab: MainTab) {
    onDismissAgentSheet?()
    onSelectTab?(tab)
  }

  func returnHome() {
    presentedScreen = nil
    onDismissAgentSheet?()
    onReturnHome?()
  }

  func openLink(_ link: SharedLink) {
    presentedScreen = nil
    onDismissAgentSheet?()
    onOpenSharedLink?(link)
  }

  func openScreen(_ screen: AgentModalScreen) {
    onDismissAgentSheet?()
    presentedScreen = screen
  }

  func accountSummary() -> String {
    guard let accounts else { return "账号上下文未初始化" }
    let state = accounts.state
    let activeID = state.active
    var lines: [String] = []
    if let activeID {
      let profile = ProfileStore.shared.profiles[activeID]
      let label = profile?.uname ?? state.accounts.first(where: { $0.id == activeID })?.label ?? activeID
      lines.append("当前登录账号：\(label)（UID \(activeID)）")
    } else {
      lines.append("当前状态：游客模式（未登录）")
    }
    if state.accounts.isEmpty {
      lines.append("本机已保存账号：无")
    } else {
      lines.append("本机已保存账号（\(state.accounts.count) 个）：")
      for acc in state.accounts {
        let name = ProfileStore.shared.profiles[acc.id]?.uname ?? acc.label
        let mark = acc.id == activeID ? " [当前]" : ""
        lines.append("- \(name)（UID \(acc.id)）\(mark)")
      }
    }
    return lines.joined(separator: "\n")
  }

  func switchAccount(target: String) async throws -> String {
    guard let accounts else { throw ServiceError("账号上下文未就绪") }
    let q = target.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { throw ServiceError("请指定目标账号的 UID、昵称或 guest（游客模式）") }
    let lower = q.lowercased()
    if ["guest", "none", "logout", "游客", "退出", "访客"].contains(lower) {
      await accounts.select(nil)
      return "已切换到游客模式"
    }
    let all = accounts.state.accounts
    guard !all.isEmpty else { throw ServiceError("本机还没有已登录保存的 B 站账号") }
    let matched = all.first(where: { acc in
      if acc.id == q { return true }
      if acc.label.localizedCaseInsensitiveContains(q) { return true }
      if let uname = ProfileStore.shared.profiles[acc.id]?.uname,
         uname.localizedCaseInsensitiveContains(q) { return true }
      return false
    })
    guard let hit = matched else {
      let names = all.map { "\(ProfileStore.shared.profiles[$0.id]?.uname ?? $0.label)(\($0.id))" }.joined(separator: "、")
      throw ServiceError("未找到匹配「\(q)」的已保存账号。可用账号：\(names)")
    }
    await accounts.select(hit.id)
    let name = ProfileStore.shared.profiles[hit.id]?.uname ?? hit.label
    return "已切换当前账号为：\(name)（UID \(hit.id)）"
  }
}

/// Mounts `AgentAppBridge` on the root scene so the Agent can control tabs, links, and native screens.
struct AgentBridgeHost: ViewModifier {
  @ObservedObject var accounts: AccountContext
  @Binding var active: MainTab
  @Binding var incoming: [MainTab: IncomingRoute]
  let layout: NavigationLayout
  let returnHome: @MainActor () -> Void
  @ObservedObject private var bridge = AgentAppBridge.shared

  func body(content: Content) -> some View {
    content
      .onAppear { syncBridge() }
      .onChange(of: active) { _, tab in
        bridge.activeTab = tab
        syncBridge()
      }
      .onChange(of: layout) { _, _ in syncBridge() }
      .piliSheet(item: $bridge.presentedScreen) { screen in
        PiliNavigationStack {
          screenView(screen)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { bridge.presentedScreen = nil }
              }
            }
        }
        .environmentObject(accounts)
      }
  }

  private func syncBridge() {
    bridge.accounts = accounts
    bridge.activeTab = active
    bridge.onSelectTab = { tab in
      if layout.tabs.contains(tab) {
        active = tab
      } else if tab == .search {
        incoming[active] = IncomingRoute(link: .search(""))
      } else {
        active = tab
      }
    }
    bridge.onOpenSharedLink = { link in
      if link == .appPage(.root) {
        returnHome()
      } else {
        incoming[active] = IncomingRoute(link: link)
      }
    }
    bridge.onReturnHome = returnHome
  }

  @ViewBuilder private func screenView(_ screen: AgentModalScreen) -> some View {
    switch screen {
    case .settings:
      SettingsView(allowSplit: false)
    case .agentSettings:
      AgentSettingsView()
    case .appearanceSettings:
      AppearanceSettingsPage()
    case .playbackSettings:
      PlaybackSettingsPage()
    case .danmakuSettings:
      DanmakuSettingsPage()
    case .contentSettings:
      ContentSettingsPage()
    case .searchNoticeSettings:
      SearchAndNoticeSettingsPage()
    case .accountPrivacySettings:
      AccountPrivacySettingsPage()
    case .storageBackupSettings:
      StorageBackupSettingsPage()
    case .networkSupportSettings:
      NetworkSupportSettingsPage()
    case .aboutSettings:
      AboutSettingsPage()
    case .accountManagement:
      AccountManagementView()
    case .listen:
      ListenView()
    case .inbox:
      Inbox()
    case .watchLater:
      if let uid = accounts.state.active {
        CloudLibraryView(kind: .later, uid: uid)
      } else {
        QRLoginView()
      }
    case .favorites:
      if let uid = accounts.state.active {
        FavoriteHub(uid: uid)
      } else {
        QRLoginView()
      }
    case .history:
      if let uid = accounts.state.owner(.history) ?? accounts.state.active {
        ProfileFullHistory(uid: uid)
      } else {
        QRLoginView()
      }
    case .downloads:
      DownloadsView()
    case .login:
      QRLoginView()
    }
  }
}
