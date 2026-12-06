import NoteCraftCore
import SwiftUI

struct ReplaySource: Identifiable {
  let page: Page
  let assets: [String: Data]
  var id: UUID { page.id }
}

private actor InkReplayRenderer {
  let page: Page
  let assets: [String: Data]
  private let worker = PageCacheWorker()
  private var replay: InkReplay?
  private var underlay: RenderedPage?

  init(page: Page, assets: [String: Data]) {
    self.page = page
    self.assets = assets
  }

  private var pageRect: CGRect {
    CGRect(x: 0, y: 0, width: page.dimensions.x, height: page.dimensions.y)
  }

  private var resolution: Double { 1800 / max(pageRect.width, pageRect.height) }

  func prepare() async -> Double {
    let replay = InkReplay(page: page)
    self.replay = replay
    guard replay.duration > 0 else { return 0 }
    // Paper, PDF and photos don't change during playback. Cache them at the preview's density.
    var background = page
    background.strokes = []
    background.texts = []
    underlay = await worker.render(
      background, assets: assets, rect: pageRect, resolution: resolution, infinitePaper: false)
    return replay.duration
  }

  func frame(at time: Double) async -> RenderedPage? {
    guard !Task.isCancelled, let replay else { return nil }
    return await worker.render(
      replay.frame(at: time), assets: assets, rect: pageRect, resolution: resolution,
      infinitePaper: false, underlay: underlay)
  }
}

struct InkReplaySheet: View {
  private enum Transport: Equatable {
    case paused(Double)
    case playing(from: Double, speed: Double)
  }

  @Environment(\.dismiss) private var dismiss
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  @State private var renderer: InkReplayRenderer
  @State private var duration: Double?
  @State private var position = 0.0
  @State private var speed = 1.0
  @State private var transport = Transport.paused(0)
  @State private var frame: RenderedPage?
  @State private var renderFailed = false

  init(page: Page, assets: [String: Data]) {
    _renderer = State(initialValue: InkReplayRenderer(page: page, assets: assets))
  }

  private var isPlaying: Bool {
    if case .playing = transport { return true }
    return false
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Ink Replay").font(.theme(.title2).bold())
        Spacer()
        Button { dismiss() } label: {
          Text("Done").font(.theme(.body)).hitTarget(width: 72)
        }
        .buttonStyle(.plain).foregroundStyle(Color.theme(.accent))
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      Divider()
      if let duration, duration > 0 {
        VStack(spacing: 0) {
          preview
          Divider()
          controls(duration: duration).padding(.horizontal, 16).padding(.vertical, 8)
        }
        .task(id: transport) {
          await run(transport, duration: duration)
        }
      } else {
        Group {
          if duration == nil {
            ProgressView("Preparing replay…")
          } else {
            Text("There’s no ink to replay on this page.").font(.theme(.body))
          }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(idealWidth: 680, idealHeight: 760)
    .themedSheet()
    .task {
      if duration == nil { duration = await renderer.prepare() }
    }
    .onChange(of: scenePhase) {
      if scenePhase != .active, isPlaying { transport = .paused(position) }
    }
  }

  private var preview: some View {
    ZStack {
      Color.theme(.editorSurround)
      if let frame {
        Image(decorative: frame.image, scale: 1)
          .resizable()
          .scaledToFit()
          .shadow(radius: 4, y: 2)
          .padding(12)
      } else if renderFailed {
        Text("Couldn’t render this page.").font(.theme(.body)).padding()
      } else {
        ProgressView("Preparing replay…")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func controls(duration: Double) -> some View {
    VStack(spacing: 0) {
      Slider(value: Binding(get: { position }, set: { position = $0; transport = .paused($0) }),
        in: 0...duration)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityLabel("Replay position")
        .accessibilityIdentifier("inkReplayPosition")
      HStack(spacing: 8) {
        Button {
          if isPlaying {
            transport = .paused(position)
          } else {
            transport = .playing(from: position < duration ? position : 0, speed: speed)
          }
        } label: {
          Symbol(isPlaying ? "pause.fill" : position >= duration ? "arrow.counterclockwise" : "play.fill")
            .font(.theme(17, .semibold)).hitTarget()
        }
        .buttonStyle(.plain)
        .background(Color.theme(.accent), in: RoundedRectangle(cornerRadius: .corner(10)))
        .foregroundStyle(Color.theme(.accentText))
        .accessibilityLabel(isPlaying ? Text("Pause replay") : Text("Play replay"))
        .accessibilityIdentifier("inkReplayPlayPause")

        Text(verbatim: "\(timestamp(position)) / \(timestamp(duration))")
          .font(.theme(.callout).monospacedDigit())
          .accessibilityHidden(true)
        Spacer()
        Menu {
          Picker("Playback speed", selection: $speed) {
            ForEach([0.5, 1, 2, 4, 8], id: \.self) { rate in
              Text(verbatim: speedLabel(rate)).tag(rate)
            }
          }
        } label: {
          HStack(spacing: 5) {
            Text(verbatim: speedLabel(speed)).font(.theme(.callout).monospacedDigit())
            Symbol("chevron.down").font(.theme(10))
          }
          .padding(.horizontal, 8)
          .hitTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playback speed")
        .accessibilityValue(Text(verbatim: speedLabel(speed)))
        .onChange(of: speed) {
          if isPlaying { transport = .playing(from: position, speed: speed) }
        }
      }
    }
    .disabled(renderFailed)
  }

  private func timestamp(_ seconds: Double) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
  }

  private func speedLabel(_ speed: Double) -> String { speed.formatted(.number.locale(locale)) + "×" }

  private func run(_ request: Transport, duration: Double) async {
    switch request {
    case .paused(let time):
      await showFrame(at: time)
    case .playing(let start, let speed):
      let clock = ContinuousClock()
      let started = clock.now
      while !Task.isCancelled {
        let tick = clock.now
        let elapsed = started.duration(to: tick).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let time = min(duration, start + seconds * speed)
        await showFrame(at: time)
        guard !Task.isCancelled, request == transport, !renderFailed else { return }
        position = time
        if time == duration {
          transport = .paused(time)
          return
        }
        try? await clock.sleep(until: tick.advanced(by: .milliseconds(33)))
      }
    }
  }

  private func showFrame(at time: Double) async {
    let result = await renderer.frame(at: time)
    guard !Task.isCancelled else { return }
    frame = result
    renderFailed = result == nil
  }
}
