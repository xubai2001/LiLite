import AVKit
import SwiftUI

struct LiveTouchSurface: View {
  let player:AVPlayer, fullscreen:Bool, inspector:BulletInspector?, expand:()->Void
  @Environment(\.viewportTouch) private var touch
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("player.slideLevels") private var levels = true
  @AppStorage("theater.swipe") private var screen = true
  @AppStorage("theater.reverseSwipe") private var reverse = false
  @State private var axis:PlayerSlide.Axis?
  @State private var tracker: PlayerSlide.LevelTracker?
  @State private var changed = false
  @State private var hint:String?
  @GestureState private var dragging = false
  private func cancelDrag() {
    axis = nil
    changed = false
    hint = nil
    tracker = nil
  }
  var body:some View {
    GeometryReader { g in
      Color.clear.contentShape(Rectangle())
        .onTapGesture(count:1,coordinateSpace:.local){ inspector?.select($0) }
        .simultaneousGesture(
          DragGesture(minimumDistance: 16)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { v in
              guard touch?.acceptsPan != false else{return}
              if axis == nil {
                axis=PlayerSlide.axis(dx:v.translation.width,dy:v.translation.height,x:v.startLocation.x,width:g.size.width,levels:levels,screen:screen)
                if axis == .brightness { tracker = .init(start: WindowMetrics.brightness, brightness: true) }
                if axis == .volume { tracker = .init(start: PlayerVolume.current(player), brightness: false) }
              }
              switch axis {
              case .brightness,.volume:
                let b=axis == .brightness
                guard let n=tracker?.level(-v.translation.height/max(1,g.size.height)) else{break}
                let shown = b ? n : PlayerVolume.set(n, on: player)
                if b {WindowMetrics.brightness=n}
                hint=(b ? "亮度 ":"音量 ")+"\(Int((shown*100).rounded()))%"
              case .fullscreen:
                if !changed, FullscreenMode.swipe(fullscreen:fullscreen,reverse:reverse,x:v.startLocation.x,width:g.size.width,dx:v.translation.width,dy:v.translation.height){
                  changed=true;TouchFeedback.light();expand()
                }
              default: break
              }
            }.onEnded{ _ in cancelDrag() })
        .overlay { if let hint {Text(hint).font(.subheadline.monospacedDigit()).padding(8).foregroundStyle(.white)
          .background(.black.opacity(0.65),in:Capsule()).allowsHitTesting(false)} }
    }
    .onChange(of: dragging) { _, active in if !active && (axis != nil || tracker != nil || changed) { cancelDrag() } }
    .onChange(of: scenePhase) { _, phase in if phase != .active { cancelDrag() } }
    .onDisappear { cancelDrag() }
    // The volume buttons, while the player keeps the system's HUD away.
    .onReceive(SystemVolume.shared.external) { value in
      guard axis == nil else { return }
      let shown = "音量 \(Int((value * 100).rounded()))%"
      hint = shown
      Task {
        try? await Task.sleep(for: .seconds(1.2))
        if axis == nil, hint == shown { hint = nil }
      }
    }
    .background { SystemVolumeAnchor().frame(width: 0, height: 0) }
  }
}
