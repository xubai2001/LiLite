import AVFoundation
import SwiftUI
import UIKit

struct BulletOverlay: View {
  let items: [Bullet]
  @AppStorage("dm.opacity") private var opacity = 1.0
  @AppStorage("dm.area") private var displayArea = 0.5
  @AppStorage("dm.blocked") private var blocked = ""
  @AppStorage(DanmakuStyle.key) private var storedStyle = Data()
  @ObservedObject private var cloud = AccountBulletRules.shared
  @State private var layout: BulletScene?
  private struct LayoutKey: Equatable {
    let size: CGSize
    let revision: UUID
    let area: Double, inspect: Bool
    let blocked: String
    let point: Double, scale: Double
    let style: Data
    let cloudRevision: UUID
  }
  let revision: UUID
  var clock: (any PlaybackEngine)? = nil
  var inspector: BulletInspector? = nil
  @Environment(\.scenePhase) private var scene
  @Environment(\.displayScale) private var displayScale
  /// 0 = full ProMotion refresh rate for moving bullets.
  private let fps = 0
  var fullscreen = false
  @AppStorage("dm.fontSize") var normal = 15.0
  @AppStorage("dm.fullFontSize") var full = 18.0
  private var point: Double { fullscreen ? full : normal }
  nonisolated static func row<T>(_ pick:BulletPick,in entries:[T],bullet:(T)->Bullet)->Int?{
    if entries.indices.contains(pick.index),bullet(entries[pick.index])==pick.bullet{return pick.index}
    var lo=0,hi=entries.count
    while lo<hi{let m=lo+(hi-lo)/2;if bullet(entries[m]).time<pick.bullet.time{lo=m+1}else{hi=m}}
    while lo<entries.count,bullet(entries[lo]).time==pick.bullet.time{
      if bullet(entries[lo])==pick.bullet{return lo};lo+=1
    }
    return nil
  }
  var body: some View {
    GeometryReader { geo in
      BulletLayerSurface(
        scene: opacity > 0 ? layout : nil, player: clock,
        inspector: inspector, fps: fps, backgroundPaused: scene == .background)
      .opacity(opacity).task(
        id: LayoutKey(
          size: geo.size, revision: revision, area: displayArea, inspect: opacity > 0, blocked: blocked, point: point, scale: displayScale,
          style: storedStyle, cloudRevision: cloud.revision)
      ) {
        guard opacity > 0, !items.isEmpty else {
          layout = nil
          inspector?.locate = nil; inspector?.snapshot = nil; inspector?.clearTimeline()
          return
        }
        let config = DanmakuStyle.decode(storedStyle)
        let uid = try? await AccountJar.shared.current()?.id
        let rules = cloud.rows(uid)
        let owner = uid.map(DanmakuStyle.senderHash)
        guard !Task.isCancelled else { return }
        let items = self.items, keywords = blocked, point = self.point, scale = displayScale
        let size = geo.size, area = displayArea
        let work = Task.detached(priority: .userInitiated) {
          let font = UIFont.systemFont(ofSize: point, weight: BulletRasterCache.weight(config.fontWeight))
          let badge = UIFont.systemFont(ofSize: point * 0.6, weight: BulletRasterCache.weight(config.fontWeight))
          let plan = try BulletLayoutPlan.prepare(items, style: config, keywords: keywords, own: owner,
            cloud: CloudBulletMatcher(rules), size: size, area: area, point: point) { text, isBadge in
              (text as NSString).size(withAttributes: [.font: isBadge ? badge : font]).width
            }
          return plan
        }
        let plan: BulletLayoutPlan
        do { plan = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() } }
        catch { return }
        guard !Task.isCancelled else { return }
        var shape = Hasher()
        shape.combine(size.width); shape.combine(size.height); shape.combine(area); shape.combine(keywords)
        shape.combine(owner); shape.combine(cloud.revision)
        layout = BulletScene(plan: plan, style: config, point: point, scale: scale, rules: shape.finalize(), area: area)
      }
    }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    .onReceive(NotificationCenter.default.publisher(for: clock?.engineKind == .mpv ? .piliEngineTimeJumped : AVPlayerItem.timeJumpedNotification)){ note in
      if let item=note.object as AnyObject?,item===clock?.playbackItem{inspector?.clearTimeline()}
    }.onDisappear {
      inspector?.locate = nil
      inspector?.snapshot=nil
      inspector?.clearTimeline();inspector?.playhead=nil
    }
  }
}
