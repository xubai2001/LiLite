import AVFoundation
import SwiftUI

@MainActor final class PlaybackSleepTimer: ObservableObject {
  static let shared = PlaybackSleepTimer()
  @Published private(set) var state = SleepDeadline.off
  @Published private(set) var homeRevision = 0
  private var wake: Task<Void, Never>?
  private var end: NSObjectProtocol?
  private weak var player: (any PlaybackEngine)?
  private var isLive = false
  // An item can be ready while somebody else is listening. It acquires the timer on playback.
  private final class OfferedVideo {
    weak var item: AnyObject?
    let onSleep: () -> Void
    init(_ item: AnyObject, _ onSleep: @escaping () -> Void) {
      self.item = item
      self.onSleep = onSleep
    }
  }
  private let prepared = NSMapTable<AnyObject, OfferedVideo>.weakToStrongObjects()
  func offerVideo(_ p: any PlaybackEngine, item: AnyObject, autoplay: Bool, onSleep: @escaping () -> Void) {
    prepared.setObject(OfferedVideo(item, onSleep), forKey: p)
    if autoplay || p.rate > 0 { beganVideo(p, item: item) }
  }
  func beganVideo(_ p: any PlaybackEngine, item: AnyObject) {
    guard let offer = prepared.object(forKey: p), offer.item === item else { return }
    prepared.removeObject(forKey: p)
    bind(p, item: item, handlesEnd: true, onSleep: offer.onSleep)
  }
  enum FinishAction: String, CaseIterable { case pause = "暂停播放", home = "返回首页", quit = "退出应用" }
  @Published private(set) var preparingExit = false
  @Published var exitIssue: String?
  private var action = FinishAction.pause, exitToken: UUID?, exitTask: Task<Void, Never>?

  private var pauseAtDeadline:(()->Void)?
  func bindPending(_ p: any PlaybackEngine, live: Bool = false, onSleep: (() -> Void)? = nil) {
    pauseAtDeadline=onSleep
    if let end {
      NotificationCenter.default.removeObserver(end)
      self.end = nil
    }
    if let previous = player, previous !== p {
      VideoScenePause.shared.userIntent(previous)
      previous.pause()
    }
    player = p
    isLive = live
  }
  func bind(_ p: any PlaybackEngine, item: AnyObject, live: Bool = false, handlesEnd: Bool = false, onSleep: (() -> Void)? = nil) {
    bindPending(p, live: live, onSleep: onSleep)
    if !handlesEnd {
      end = NotificationCenter.default.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
      ) { [weak self, weak p, weak item] _ in
        Task { @MainActor in
          if let p, let item, self?.player === p, p.playbackItem === item { _ = self?.didFinish(p) }
        }
      }
    }
  }
  func unbind(_ p: any PlaybackEngine) {
    prepared.removeObject(forKey: p)
    guard player === p else { return }
    if let end {
      NotificationCenter.default.removeObserver(end)
      self.end = nil
    }
    player = nil
    pauseAtDeadline=nil
    isLive = false
  }
  func schedule(minutes: Int, afterItem: Bool, action: FinishAction) {
    guard !preparingExit else { return }
    cancel()
    guard (1...1499).contains(minutes) else { return }
    self.action = action
    if action == .quit { exitToken = SleepExitFence.shared.arm() }
    state = .scheduled(Date().addingTimeInterval(Double(minutes) * 60), afterItem: afterItem)
    armWake()
  }
  /// Updates the active timer's finish action and wait-for-video flag without resetting the deadline.
  func updateOptions(afterItem: Bool, action: FinishAction) {
    guard !preparingExit, state != .off else { return }
    if self.action != action {
      if self.action == .quit, let token = exitToken {
        SleepExitFence.shared.cancel(token)
        exitToken = nil
      }
      self.action = action
      if action == .quit { exitToken = SleepExitFence.shared.arm() }
    }
    if case .scheduled(let deadline, _) = state {
      state = .scheduled(deadline, afterItem: afterItem)
    }
  }
  private func armWake() {
    wake?.cancel()
    guard case .scheduled(let deadline, _) = state else { return }
    let delay = max(0, deadline.timeIntervalSinceNow)
    wake = Task {
      do {
        try await Task.sleep(for: .seconds(delay))
        self.check()
      } catch {}
    }
  }
  func check() {
    let now = Date()
    guard case .scheduled(let deadline, _) = state else { return }
    guard now >= deadline else {
      armWake()
      return
    }
    if state.expire(
      now: now, playing: player?.timeControlStatus != .paused && player != nil, live: isLive)
    {
      act()
    }
  }
  @discardableResult func didFinish(_ p: any PlaybackEngine) -> Bool {
    guard player === p else { return false }
    // Boundary case: the item may finish just as the timer expires, before the wake task runs.
    if case .scheduled(let deadline, _) = state, Date() >= deadline { state = .finishingItem }
    guard state.finish() else { return false }
    act()
    return true
  }
  private func act() {
    wake?.cancel()
    wake = nil
    if let player { VideoInterruptionRecovery.shared.clear(player) }
    VideoScenePause.shared.userIntent(player)
    player?.pause()
    pauseAtDeadline?()
    switch action {
    case .pause: break
    case .home: homeRevision &+= 1
    case .quit:
      if let token = exitToken, exitTask == nil {
        preparingExit = true
        exitTask = Task { await prepareQuit(token) }
      }
    }
  }
  private func prepareQuit(_ token: UUID) async {
    let fence = SleepExitFence.shared
    let background = UIApplication.shared.beginBackgroundTask(withName: "Save before sleep timer exit") { [weak self] in
      Task { @MainActor in self?.cancel() }
    }
    defer {
      if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
      exitTask = nil
    }
    do {
      try Task.checkCancellation()
      NotificationCenter.default.post(name: SleepAppExit.checkpoint, object: nil)
      VideoInterruptionRecovery.shared.clear()
      VideoScenePause.shared.resetAll()
      ListenQueue.shared.stop()
      await CloudWatchProgress.flushPending()
      try Task.checkCancellation()
      try await Downloads.shared.checkpointForExit()
      guard UserDefaults.standard.synchronize() else { throw ServiceError("保存播放设置失败") }
      while fence.current(token) {
        try Task.checkCancellation()
        if fence.finish(token, perform: {
          SystemMediaControls.clearForExit()
          try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
          SleepAppExit.closeScenes(authorized: { fence.committed(token) }) { [weak self] error in
            Task { @MainActor in
              if fence.committed(token) { self?.exitIssue = error }
              await self?.finishedQuit(token)
            }
          }
        }) { return }
        try await Task.sleep(for: .milliseconds(150))
      }
    } catch {
      if !Task.isCancelled { exitIssue = error.localizedDescription }
    }
    await finishedQuit(token)
  }
  private func finishedQuit(_ token: UUID) async {
    guard exitToken == token else { return }
    SleepExitFence.shared.cancel(token)
    await Downloads.shared.releaseExitCheckpoint()
    exitToken = nil
    preparingExit = false
    action = .pause
  }
  func cancel() {
    wake?.cancel()
    wake = nil
    state = .off
    if let token = exitToken {
      SleepExitFence.shared.cancel(token)
      if preparingExit {
        if let task = exitTask { task.cancel() }
        else { Task { await finishedQuit(token) } }
      } else { exitToken = nil }
    }
    action = .pause
  }
}

struct SleepTimerButton: View {
  var live = false
  @State private var open = false
  var body: some View {
    Button {
      open = true
    } label: {
      Label("定时停止", systemImage: "moon.zzz")
    }.piliSheet(isPresented: $open) {
      PiliNavigationStack { SleepTimerForm(live: live) }.presentationDetents([.medium, .large])
    }
  }
}
/// Card-based 定时关闭 panel matching iOS 26 sheet design:
/// - "时长" card: 3×2 tile grid (15/30/45/60/90 分钟 + 自定义)
/// - "时间到后" card: 3 action tiles (暂停播放 / 返回首页 / 退出应用)
/// - "播完这个视频再停" toggle card (non-live)
struct SleepTimerForm: View {
  let live: Bool
  var embedded = false
  @ObservedObject private var timer = PlaybackSleepTimer.shared
  @AppStorage("sleep.lastMinutes") private var chosen = 0
  @AppStorage("sleep.waitItem") private var wait = false
  @AppStorage("sleep.action") private var actionRaw = PlaybackSleepTimer.FinishAction.pause.rawValue
  @State private var custom = false
  @State private var hour = 0
  @State private var minute = 30
  @Environment(\.dismiss) private var systemDismiss
  @Environment(\.roomPanelClose) private var panelClose

  private static let presets = [15, 30, 45, 60, 90]

  /// In the live room's panel, closing closes the panel (dismiss would leave the room).
  private func dismiss() { if let panelClose { panelClose(()) } else { systemDismiss() } }
  private var action: PlaybackSleepTimer.FinishAction {
    PlaybackSleepTimer.FinishAction(rawValue: actionRaw) ?? .pause
  }
  private var running: Bool { timer.state != .off }
  private var isCustomRunning: Bool {
    running && chosen > 0 && !Self.presets.contains(chosen)
  }

  private static func shortLabel(_ m: Int) -> String {
    let h = m / 60, r = m % 60
    if h > 0 && r > 0 { return "\(h)时\(r)分" }
    if h > 0 { return "\(h) 小时" }
    return "\(r) 分钟"
  }

  private static func actionSymbol(_ a: PlaybackSleepTimer.FinishAction) -> String {
    switch a {
    case .pause: return "pause.circle"
    case .home: return "house"
    case .quit: return "power"
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if running {
          activeBanner
        }
        durationSection
        afterTimeSection
        if !live {
          waitItemCard
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, embedded ? 10 : 12)
      .padding(.bottom, 28)
    }
    .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    .navigationTitle("定时关闭")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if !embedded {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 14, weight: .semibold))
          }
          .accessibilityLabel("关闭")
        }
      }
    }
    .onChange(of: wait) { _, newValue in
      if running {
        timer.updateOptions(afterItem: !live && newValue, action: action)
      }
    }
    .sheet(isPresented: $custom) {
      NavigationStack {
        HStack(spacing: 0) {
          Picker("时", selection: $hour) {
            ForEach(0..<25, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
          }
          .pickerStyle(.wheel)
          Text("时")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Picker("分", selection: $minute) {
            ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
          }
          .pickerStyle(.wheel)
          Text("分")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .navigationTitle("自定义时长")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("取消") { custom = false } }
          ToolbarItem(placement: .confirmationAction) {
            Button("确认") {
              let total = hour * 60 + minute
              custom = false
              if total > 0 { start(total) }
            }
            .disabled(hour == 0 && minute == 0)
          }
        }
      }
      .presentationDetents([.height(300)])
    }
  }

  // MARK: - Active Countdown Banner

  private var activeBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "hourglass")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(Color.accentColor)
      VStack(alignment: .leading, spacing: 2) {
        switch timer.state {
        case .scheduled(let end, _):
          HStack(spacing: 4) {
            Text("剩余")
              .font(.subheadline.weight(.medium))
            Text(end, style: .timer)
              .font(.subheadline.weight(.semibold).monospacedDigit())
              .foregroundStyle(Color.accentColor)
          }
        case .finishingItem:
          Text("等待当前视频播完后执行")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.accentColor)
        case .off:
          EmptyView()
        }
        Text("到期后：\(action.rawValue)")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Button {
        TouchFeedback.light()
        timer.cancel()
        AppToast.show("已取消定时关闭")
      } label: {
        Text("取消定时")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.red)
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .background(Color.red.opacity(0.12), in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(
      Color(uiColor: .secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 18, style: .continuous)
    )
  }

  // MARK: - Duration Card

  private var durationSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("时长")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.leading, 6)

      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
        spacing: 10
      ) {
        ForEach(Self.presets, id: \.self) { m in
          let selected = running && chosen == m
          Button {
            if selected {
              TouchFeedback.light()
              timer.cancel()
              AppToast.show("已取消定时关闭")
            } else {
              start(m)
            }
          } label: {
            VStack(spacing: 3) {
              Text("\(m)")
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
              Text("分钟")
                .font(.caption)
                .foregroundStyle(selected ? Color.accentColor.opacity(0.85) : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .background(
              selected ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
              in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              if selected {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5)
              }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(m) 分钟")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }

        // 6th tile: 自定义
        Button {
          TouchFeedback.light()
          let seed = chosen > 0 ? chosen : 30
          hour = seed / 60
          minute = seed % 60
          custom = true
        } label: {
          VStack(spacing: 5) {
            Image(systemName: "slider.horizontal.3")
              .font(.system(size: 19, weight: .medium))
              .foregroundStyle(isCustomRunning ? Color.accentColor : Color.primary)
            Text(isCustomRunning ? Self.shortLabel(chosen) : "自定义")
              .font(.caption.weight(isCustomRunning ? .semibold : .regular))
              .foregroundStyle(isCustomRunning ? Color.accentColor : Color.primary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
          }
          .frame(maxWidth: .infinity)
          .frame(height: 68)
          .background(
            isCustomRunning ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
          )
          .overlay {
            if isCustomRunning {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5)
            }
          }
          .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("自定义时长")
        .accessibilityAddTraits(isCustomRunning ? .isSelected : [])
      }
      .padding(14)
      .background(
        Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
      )
    }
  }

  // MARK: - Action After Timer Card

  private var afterTimeSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("时间到后")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.leading, 6)

      HStack(spacing: 10) {
        ForEach(PlaybackSleepTimer.FinishAction.allCases, id: \.self) { item in
          let selected = item == action
          Button {
            guard !selected else { return }
            TouchFeedback.light()
            actionRaw = item.rawValue
            if running {
              timer.updateOptions(afterItem: !live && wait, action: item)
            }
          } label: {
            VStack(spacing: 8) {
              Image(systemName: Self.actionSymbol(item))
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
              Text(item.rawValue)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 74)
            .background(
              selected ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
              in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
              if selected {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                  .stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5)
              }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(item.rawValue)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .padding(14)
      .background(
        Color(uiColor: .secondarySystemGroupedBackground),
        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
      )
    }
  }

  // MARK: - Wait For Current Video Card

  private var waitItemCard: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text("播完这个视频再停")
          .font(.body.weight(.medium))
          .foregroundStyle(.primary)
        Text("时间到了还没放完，就等它放完")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Toggle("播完这个视频再停", isOn: $wait.withTouchFeedback)
        .labelsHidden()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .background(
      Color(uiColor: .secondarySystemGroupedBackground),
      in: RoundedRectangle(cornerRadius: 22, style: .continuous)
    )
  }

  private func start(_ m: Int) {
    TouchFeedback.light()
    if m <= 0 {
      timer.cancel()
    } else {
      chosen = m
      timer.schedule(minutes: m, afterItem: !live && wait, action: action)
      AppToast.show("已设定时：\(Self.shortLabel(m))后\(action.rawValue)")
    }
  }
}

struct SleepExitStatus: ViewModifier {
  @ObservedObject private var sleepTimer = PlaybackSleepTimer.shared
  func body(content: Content) -> some View {
    content
        .safeAreaInset(edge: .top) {
          if sleepTimer.preparingExit {
            HStack {
              ProgressView()
              Text("正在保存，稍后退出")
              Spacer()
              Button("取消") { sleepTimer.cancel() }
            }.padding().background(.regularMaterial)
          }
        }
        .alert("未能定时退出", isPresented: Binding(get: { sleepTimer.exitIssue != nil },
          set: { if !$0 { sleepTimer.exitIssue = nil } })) {
          Button("好") { sleepTimer.exitIssue = nil }
        } message: { Text(sleepTimer.exitIssue ?? "") }
  }
}
