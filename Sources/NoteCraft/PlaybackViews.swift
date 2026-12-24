import Foundation
import NoteCraftCore
import Observation
import SwiftUI

/// Follows a recording over the page: which strokes the playhead has reached, and which stroke it is at.
/// The position arrives ten times a second, so everything here that changes often is not observed. Only
/// the follow switch and the bar's title are observed; the canvas sees a change when ink is revealed.
@MainActor @Observable final class PlaybackTracker {
  private(set) var recording: Recording?
  /// Playback follows the ink: the page of the stroke at the playhead is shown. A manual page change
  /// switches this off; pressing play switches it on again.
  var follow = true
  @ObservationIgnored private var index: PlaybackIndex?
  @ObservationIgnored private var last: Double = 0
  @ObservationIgnored private(set) var followedStroke: UUID?
  // The moment of each stroke, built once when playback starts: a tap looks one up without scanning.
  @ObservationIgnored private var moments: [UUID: Double] = [:]

  struct Change {
    var revealed: [UUID] = []
    var hidden: [UUID] = []
    /// The stroke the playhead is at, when it moved to a different one.
    var reached: UUID?
  }

  /// Starts following `recording` from its beginning; every stroke of it is faded until the playhead
  /// reaches it. Returns the strokes to fade.
  func begin(_ recording: Recording) -> Set<UUID> {
    let index = PlaybackIndex(recording: recording)
    self.recording = recording
    self.index = index
    moments = Dictionary(recording.marks.map { ($0.stroke, $0.seconds) }, uniquingKeysWith: min)
    last = 0
    follow = true
    followedStroke = nil
    return index.written(after: 0)
  }

  /// When the stroke was written, if the recording marks it.
  func moment(of stroke: UUID) -> Double? { moments[stroke] }

  func end() {
    recording = nil
    index = nil
    moments = [:]
    last = 0
    followedStroke = nil
  }

  /// Moves the playhead to `position`; returns what changed on the page.
  func advance(to position: Double) -> Change {
    guard let index else { return Change() }
    let crossing = index.crossing(from: last, to: position)
    last = position
    var change = Change(revealed: crossing.revealed, hidden: crossing.hidden)
    let at = index.lastWritten(upTo: position)
    if at != followedStroke {
      followedStroke = at
      change.reached = at
    }
    return change
  }

  /// The page changed by hand: playback stops following, and the page the playhead is on stays as it is.
  func pageChangedByHand() {
    follow = false
  }
}

/// Mounts the playback over the page: the bar at the bottom, the fading of later ink, and following.
struct PlaybackHost: ViewModifier {
  let player: RecordingPlayer
  let tracker: PlaybackTracker
  // The ids of the notebook's recordings: a playing one that is deleted ends its playback.
  let recordingIDs: [UUID]
  @Binding var dimmed: Set<UUID>
  // Which page holds a stroke, and how to show a page. Both come from the workspace.
  let pageOf: (UUID) -> Int?
  let showPage: (Int) -> Void

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if let recording = tracker.recording {
          PlaybackBar(player: player, tracker: tracker, title: recording.title) {
            close()
          }
          .padding(.horizontal, 12)
          .padding(.bottom, 12)
          .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.easeInOut(duration: 0.2), value: tracker.recording?.id)
      .onChange(of: player.position) { _, now in
        let change = tracker.advance(to: now)
        if !change.revealed.isEmpty { dimmed.subtract(change.revealed) }
        if !change.hidden.isEmpty { dimmed.formUnion(change.hidden) }
        if tracker.follow, let reached = change.reached, let page = pageOf(reached) {
          showPage(page)
        }
      }
      .onChange(of: player.isPlaying) { _, playing in
        if playing { tracker.follow = true }
      }
      .onChange(of: recordingIDs) { _, ids in
        if let playing = tracker.recording, !ids.contains(playing.id) { close() }
      }
  }

  private func close() {
    player.close()
    tracker.end()
    dimmed = []
  }
}

/// The bar over the page while a recording plays: play and pause, the scrubber, 10 second jumps, the
/// speed, follow, and close. It is slim: the page stays visible above it.
struct PlaybackBar: View {
  let player: RecordingPlayer
  let tracker: PlaybackTracker
  let title: String
  let close: () -> Void

  var body: some View {
    VStack(spacing: 4) {
      HStack(spacing: 8) {
        Text(title).font(.theme(13, .medium)).lineLimit(1)
        Spacer(minLength: 8)
        Button {
          tracker.follow.toggle()
        } label: {
          Symbol(tracker.follow ? "location.fill" : "location").font(.theme(16))
            .foregroundStyle(tracker.follow ? Color.theme(.accent) : Color.theme(.textSecondary))
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(tr("Follow the ink"))
        .accessibilityValue(tracker.follow ? tr("On") : tr("Off"))
        .accessibilityIdentifier("playbackFollow")
        Button(action: close) {
          Symbol("xmark.circle.fill").font(.theme(20)).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(tr("Close playback"))
        .accessibilityIdentifier("playbackClose")
      }
      PlaybackControls(player: player, title: nil)
    }
    .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
    .background(Color.theme(.background).opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
    .shadow(radius: 6, y: 2)
    .foregroundStyle(Color.theme(.textPrimary))
  }
}
