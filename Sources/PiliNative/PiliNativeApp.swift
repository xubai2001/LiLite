import CFirebaseTelemetry
import SwiftUI

@main struct PiliNativeApp: App {
  init() {
    _ = MediaNetwork.shared
  }
  @AppStorage(TypefaceChoice.key) private var faceData = Data()
  @State private var restoredFaceData: Data?
  @UIApplicationDelegateAdaptor(DownloadLifecycle.self) private var appDelegate
  @StateObject private var accounts = AccountContext()
  /// Kept non-observed at the app root so unread count ticks never re-evaluate the whole window.
  @State private var indicators = UnreadIndicators()
  @AppStorage(VipExperience.autoKey) private var autoVipExperience = true
  @AppStorage(HighRefreshRate.key) private var force120 = false
  private let sleepTimer = PlaybackSleepTimer.shared
  @Environment(\.scenePhase) private var phase
  @AppStorage(NavigationLayout.key) private var layoutData = Data()
  @State private var active = NavigationLayout.current().launch
  @State private var incoming: [MainTab: IncomingRoute] = [:]
  @State private var homeRevision = 0
  /// Set once the signed-in account is known, so a restored page opens in the final columns.
  @State private var accountsReady = false
  private func returnHome(_ layout: NavigationLayout) {
    incoming.removeAll()
    active = layout.tabs.contains(.home) ? .home : layout.launch
    homeRevision &+= 1
  }
  @AppStorage("appearance") private var appearance = "system"
  var body: some Scene {
    WindowGroup {
      let layout = NavigationLayout.read(layoutData)
      let typeface = restoredFaceData == faceData ? TypefaceChoice.decode(faceData) : .standard
      MainNavShell(layout: layout, active: $active, incoming: $incoming).id(homeRevision)
        .onReceive(NotificationCenter.default.publisher(for: AppLinkPage.returnHome)) { _ in returnHome(layout) }
        .onChange(of: layout) { _, new in if !new.tabs.contains(active) { active = new.launch } }
        .id(
          accounts.state.active
        )
        .piliToastHost()
        .piliMiniPlayerHost { link in
          incoming[active] = IncomingRoute(link: link)
        }
        .task(id: "\(accounts.state.active ?? ""):\(phase == .active):\(autoVipExperience)") {
          if phase == .active, autoVipExperience {
            await VipExperienceCoordinator.shared.run(account: accounts.state.active)
          }
        }
        .modifier(UnreadTrackerModifier(
          indicators: indicators, uid: accounts.state.active, sceneActive: phase == .active,
          activeTab: active, hasDynamicsTab: layout.tabs.contains(.dynamics)
        ))
        .environment(
          \.piliTypeface, typeface
        ).font(typeface.font(.body))
        .onReceive(sleepTimer.$homeRevision.dropFirst().removeDuplicates()) { _ in returnHome(layout) }
        .onChange(of: active, initial: true) { _, tab in LiLiteRecordTab(tab.rawValue) }
        .onChange(of: phase) { _, v in if v == .active { sleepTimer.check() } }
        .onChange(of: "\(force120):\(phase == .active)", initial: true) { _, _ in
          HighRefreshRate.shared.set(force120 && phase == .active)
        }
        .onChange(of: phase) { _, v in
          if v == .background { Task { try? await DiagnosticJournal.shared.flush() } }
        }
        .modifier(SceneResume(active: $active, incoming: $incoming, layout: layout, ready: accountsReady))
        .modifier(SleepExitStatus())
        .modifier(NightCanvas())
        .modifier(ImageDisplaySource())
        .modifier(SocialDisplaySource())
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        .modifier(NativeTheme()).modifier(UpdatePrompt())
        .onChange(of: accounts.state.active, initial: true) { previous, uid in
          if previous != uid { sleepTimer.cancel() }
          CastState.shared.end()
          ListenQueue.shared.activate(account: uid)
        }
        .onChange(of: accounts.state.owner(.role(.video))) { _, uid in
          CastState.shared.end()
          VideoInterruptionRecovery.shared.clear()
          VideoScenePause.shared.resetAll()
          ListenQueue.shared.videoAccountChanged(to: uid)
        }
        .onOpenURL { url in
          if OfficialAppHandoff.shared.returnedToSender(url){return}
          guard let link = SharedLink.parse(url.absoluteString) else { return }
          if link == .appPage(.root) { returnHome(layout) } else { incoming[active] = IncomingRoute(link: link) }
        }
        .modifier(NativeInterfaceScale())
        .modifier(AgentBridgeHost(accounts: accounts, active: $active, incoming: $incoming, layout: layout, returnHome: { returnHome(layout) }))
        .tracksWindowCanvas()
        .task {
          PlaybackMemory.prewarm()
          NativeMetricSubscriber.start()
          LaunchWarmup.start()
          await accounts.refresh()
          accountsReady = true
        }
        .task(id: faceData) {
          let bytes = faceData
          await Task.detached(priority: .userInitiated) {
            CustomTypefaces.restore(TypefaceChoice.decode(bytes))
          }.value
          if !Task.isCancelled { restoredFaceData = bytes }
        }
        // Include destinations presented by the app itself, in particular incoming video links.
        .environmentObject(accounts).environmentObject(indicators)
    }
    // iPadOS menu bar (and the ⌘ shortcut overlay): one item per column, in the user's order.
    .commands {
      CommandMenu("前往") {
        let tabs = NavigationLayout.read(layoutData).tabs
        ForEach(Array(tabs.prefix(9).enumerated()), id: \.element) { index, tab in
          Button(tab.title) { active = tab }
            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        }
        if tabs.contains(.search) {
          Divider()
          Button("搜索") { active = .search }.keyboardShortcut("f", modifiers: .command)
        }
      }
    }
  }
}

/// Runs unread notification polling in a dedicated leaf modifier so unread-count updates and
/// badge setting changes never invalidate `PiliNativeApp.body`.
private struct UnreadTrackerModifier: ViewModifier {
  let indicators: UnreadIndicators
  let uid: String?
  let sceneActive: Bool
  let activeTab: MainTab
  let hasDynamicsTab: Bool
  @AppStorage("badge.dynamicMode") private var dynBadge = 2
  @AppStorage("badge.messageMode") private var msgBadge = 2
  @AppStorage("badge.messageMask") private var mask = UnreadTotals.allMask
  @AppStorage("inbox.hideLikes") private var hideLikeNotices = false
  @AppStorage("badge.periodic") private var periodic = true
  @AppStorage("badge.minutes") private var minutes = 5
  @State private var badgeRevision = 0

  private var visibleMask: Int { UnreadTotals.visibleMask(mask, hideLikes: hideLikeNotices) }

  func body(content: Content) -> some View {
    content
      .onReceive(NotificationCenter.default.publisher(for: .piliUnreadChanged)) { _ in
        badgeRevision &+= 1
      }
      .task(
        id: [
          uid ?? "", String(sceneActive), activeTab.rawValue,
          String(hasDynamicsTab), String(visibleMask), String(dynBadge),
          String(msgBadge), String(periodic), String(minutes), String(badgeRevision),
        ].joined(separator: ":")
      ) {
        await indicators.track(
          uid: uid, active: sceneActive,
          showMessages: msgBadge != 0 && visibleMask != 0,
          showDynamics: dynBadge != 0 && hasDynamicsTab && activeTab != .dynamics,
          mask: visibleMask, periodic: periodic, minutes: minutes)
      }
  }
}
