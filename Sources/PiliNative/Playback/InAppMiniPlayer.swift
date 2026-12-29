import AVFoundation
import Combine
import Observation
import SwiftUI
import UIKit

/// Floating in-app mini video window ("应用内小窗"). Adopts the live `PlayerModel` from a video
/// page so playback continues without interruption while the user browses the rest of the app.
@MainActor @Observable final class InAppMiniPlayer {
  static let shared = InAppMiniPlayer()

  struct Session {
    let id = UUID()
    let model: PlayerModel
    let title: String
    let cover: URL?
    let restoreLink: SharedLink?
  }

  private(set) var session: Session?
  private(set) var playing = false
  @ObservationIgnored private var playingSub: AnyCancellable?
  @ObservationIgnored var onRestoreLink: (@MainActor (SharedLink) -> Void)?

  var isActive: Bool { session != nil }
  func owns(_ engine: any PlaybackEngine) -> Bool { session?.model.engine === engine }

  func present(model: PlayerModel, title: String, cover: URL?, restoreLink: SharedLink?) {
    if let existing = session, existing.model !== model {
      existing.model.leavePlaybackPage()
    }
    // Clear closures bound to the dismissed page so the page can deallocate cleanly.
    model.queueEnd = nil
    model.clearStory()
    playingSub?.cancel()
    playing = model.playing
    playingSub = model.$playing.sink { [weak self] value in
      self?.playing = value
    }
    session = Session(model: model, title: title, cover: cover, restoreLink: restoreLink)
  }

  func togglePlay() {
    guard let session else { return }
    TouchFeedback.light()
    session.model.toggle()
  }

  func dismiss(stopPlayback: Bool = true) {
    playingSub?.cancel()
    playingSub = nil
    guard let current = session else { return }
    session = nil
    playing = false
    if stopPlayback {
      current.model.leavePlaybackPage()
    }
  }

  func restore() {
    guard let current = session else { return }
    TouchFeedback.light()
    let seconds = current.model.seconds
    let baseLink = current.restoreLink
    dismiss(stopPlayback: true)
    if let baseLink {
      let target: SharedLink = seconds > 1 ? .positioned(baseLink, seconds) : baseLink
      if let onRestoreLink {
        onRestoreLink(target)
      } else {
        AgentAppBridge.shared.openLink(target)
      }
    }
  }
}

private struct MiniAVPlayerSurface: UIViewRepresentable {
  let player: AVPlayer
  func makeUIView(context: Context) -> PlayerLayerView {
    let view = PlayerLayerView()
    view.playerLayer.player = player
    view.playerLayer.videoGravity = .resizeAspect
    view.backgroundColor = .black
    return view
  }
  func updateUIView(_ view: PlayerLayerView, context: Context) {
    if view.playerLayer.player !== player {
      view.playerLayer.player = player
    }
  }
  final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  }
}

private struct InAppMiniPlayerOverlay: View {
  let mini: InAppMiniPlayer
  @State private var normalizedAnchor = CGPoint(x: 1, y: 0.78)
  @State private var dragOffset: CGSize = .zero
  @State private var showControls = true
  @State private var controlPulse = 0

  var body: some View {
    if let session = mini.session {
      GeometryReader { proxy in
        let safe = proxy.safeAreaInsets
        let size = proxy.size
        let width: CGFloat = min(210, max(168, size.width * 0.48))
        let height: CGFloat = (width * 9 / 16).rounded()
        let margin: CGFloat = 12
        let minX = margin + width / 2
        let maxX = max(minX, size.width - margin - width / 2)
        let minY = safe.top + margin + height / 2 + 44
        let maxY = max(minY, size.height - safe.bottom - margin - height / 2 - 76)
        let restX = normalizedAnchor.x < 0.5 ? minX : maxX
        let restY = min(maxY, max(minY, minY + (maxY - minY) * normalizedAnchor.y))
        let centerX = min(maxX + 20, max(minX - 20, restX + dragOffset.width))
        let centerY = min(maxY + 20, max(minY - 20, restY + dragOffset.height))

        ZStack {
          Color.black
          if let mpv = session.model.engine as? MPVPlayer {
            MPVVideoView(player: mpv, gravity: "fit", slot: nil)
          } else if let av = session.model.engine.nativePlayer {
            MiniAVPlayerSurface(player: av)
          } else if let cover = session.cover {
            SiteThumbnail(url: cover) { $0.resizable().scaledToFill() } placeholder: { Color.black }
          }

          if showControls {
            Color.black.opacity(0.32)
              .transition(.opacity)
            VStack(spacing: 0) {
              HStack {
                Button {
                  TouchFeedback.light()
                  mini.dismiss()
                } label: {
                  Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭小窗")

                Spacer(minLength: 4)

                Button {
                  mini.restore()
                } label: {
                  Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回视频页面")
              }
              .padding(6)

              Spacer(minLength: 0)

              Button {
                mini.togglePlay()
                controlPulse &+= 1
              } label: {
                Image(systemName: mini.playing ? "pause.fill" : "play.fill")
                  .font(.system(size: 22, weight: .semibold))
                  .foregroundStyle(.white)
                  .frame(width: 40, height: 40)
                  .background(.black.opacity(0.45), in: Circle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(mini.playing ? "暂停" : "播放")

              Spacer(minLength: 0)
            }
            .transition(.opacity)
          }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .position(x: centerX, y: centerY)
        .highPriorityGesture(
          DragGesture(minimumDistance: 4)
            .onChanged { value in
              dragOffset = value.translation
            }
            .onEnded { value in
              let endX = restX + value.predictedEndTranslation.width
              let endY = restY + value.predictedEndTranslation.height
              let snapX: CGFloat = endX < size.width / 2 ? 0 : 1
              let spanY = max(1, maxY - minY)
              let snapY = min(1, max(0, (endY - minY) / spanY))
              withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                normalizedAnchor = CGPoint(x: snapX, y: snapY)
                dragOffset = .zero
              }
            }
        )
        .simultaneousGesture(
          TapGesture(count: 2).onEnded {
            mini.restore()
          }
        )
        .onTapGesture {
          withAnimation(.easeInOut(duration: 0.18)) {
            showControls.toggle()
          }
          if showControls { controlPulse &+= 1 }
        }
        .task(id: "\(session.id):\(controlPulse):\(showControls)") {
          guard showControls else { return }
          try? await Task.sleep(for: .seconds(3.5))
          guard !Task.isCancelled else { return }
          withAnimation(.easeInOut(duration: 0.2)) { showControls = false }
        }
      }
      .ignoresSafeArea()
      .transition(.scale(scale: 0.82).combined(with: .opacity))
      .animation(.spring(response: 0.32, dampingFraction: 0.84), value: session.id)
    }
  }
}

private struct InAppMiniPlayerHost: ViewModifier {
  let onRestoreLink: @MainActor (SharedLink) -> Void
  func body(content: Content) -> some View {
    content
      .overlay {
        InAppMiniPlayerOverlay(mini: InAppMiniPlayer.shared)
      }
      .onAppear {
        InAppMiniPlayer.shared.onRestoreLink = onRestoreLink
      }
  }
}

extension View {
  func piliMiniPlayerHost(onRestoreLink: @escaping @MainActor (SharedLink) -> Void) -> some View {
    modifier(InAppMiniPlayerHost(onRestoreLink: onRestoreLink))
  }
}
