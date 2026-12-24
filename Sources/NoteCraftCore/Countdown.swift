import Foundation

// A countdown that is told the time instead of counting it: it is right after a pause of the app, and a test
// needs no waiting.
public struct Countdown: Equatable, Sendable {
  public private(set) var length: TimeInterval
  // While it runs, when it ends; while it stands still, what is left.
  private var end: Date?
  private var left: TimeInterval

  public init(minutes: Int) {
    length = TimeInterval(max(1, minutes) * 60)
    left = length
  }

  public var isRunning: Bool { end != nil }
  public var endsAt: Date? { end }
  // Set but never started, or put back to its start.
  public var isFresh: Bool { end == nil && left == length }

  public func remaining(at now: Date) -> TimeInterval { max(0, end.map { $0.timeIntervalSince(now) } ?? left) }
  public func isOver(at now: Date) -> Bool { remaining(at: now) <= 0 }
  // How much of it has passed, from 0 to 1.
  public func fraction(at now: Date) -> Double { min(1, max(0, 1 - remaining(at: now) / length)) }

  // From the beginning when it was over.
  public mutating func start(at now: Date) {
    guard end == nil || isOver(at: now) else { return }
    if isOver(at: now) { left = length }
    end = now.addingTimeInterval(left)
  }
  public mutating func pause(at now: Date) {
    guard end != nil else { return }
    left = remaining(at: now)
    end = nil
  }
  public mutating func reset() {
    end = nil
    left = length
  }

  // "4:05", "1:00:00". A second that has begun counts, so a minute shows as 1:00 when it starts and
  // 0:00 only when it is over.
  public static func text(_ seconds: TimeInterval) -> String {
    let all = Int(seconds.rounded(.up))
    let hours = all / 3600, minutes = all / 60 % 60, rest = all % 60
    let tail = String(format: "%02d", rest)
    return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(tail)" : "\(minutes):\(tail)"
  }
}
