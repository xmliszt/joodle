import Foundation

extension Mood {
  /// Every exposure on the film strip in order. The first is the clear No mood frame.
  static let frames: [Mood?] = [nil] + allCases

  static func frame(of mood: Mood?) -> Int {
    frames.firstIndex(of: mood) ?? 0
  }

  static func title(of mood: Mood?) -> LocalizedStringResource {
    mood?.title ?? "No mood"
  }
}
