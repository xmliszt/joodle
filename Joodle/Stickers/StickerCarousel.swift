import SwiftUI

struct StickerCarousel {
  private(set) var position: CGFloat = 0
  private(set) var target = 0
  private var start: CGFloat?
  private(set) var transition = UUID()
  var dragging: Bool { start != nil }

  static func distance(_ index: Int, from position: CGFloat) -> CGFloat {
    let count = CGFloat(StickerFinish.allCases.count)
    let delta = CGFloat(index) - position
    return delta - count * (delta / count).rounded()
  }

  var pillPosition: CGFloat {
    let count = CGFloat(StickerFinish.allCases.count)
    return position - floor(position / count) * count
  }

  func finish(at page: Int) -> StickerFinish {
    let options = StickerFinish.allCases
    return options[(page % options.count + options.count) % options.count]
  }

  func adjacentPage(_ delta: Int) -> Int? {
    guard !dragging, position == CGFloat(target) else { return nil }
    return target + delta
  }

  mutating func track(translation: CGFloat, stride: CGFloat) {
    if start == nil { start = position }
    position = (start ?? position) - translation / stride
  }

  func destination(velocity: CGFloat, stride: CGFloat) -> Int {
    guard let start else { return target }
    let travel = position - start
    let flick = abs(velocity) > 480
    guard flick || abs(travel * stride) > 38 else { return Int(position.rounded()) }
    let forward = flick ? velocity < 0 : travel > 0
    return Int(position.rounded(forward ? .up : .down))
  }

  mutating func select(_ page: Int, reduceMotion: Bool) {
    transition = UUID()
    target = page
    start = nil
    if reduceMotion { position = CGFloat(page) }
  }

  mutating func settle(from origin: CGFloat, fraction: CGFloat) {
    let remaining = 1 - min(1, max(0, fraction))
    position = CGFloat(target) + (origin - CGFloat(target)) * remaining * remaining * remaining
  }
}
