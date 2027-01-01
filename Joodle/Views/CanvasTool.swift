struct CanvasTool {
  enum Touch { case draw, erase, finished }

  private(set) var erasing = false
  private(set) var touch: Touch?

  @discardableResult
  mutating func toggle() -> Bool {
    guard touch == nil else { return false }
    erasing.toggle()
    return true
  }

  mutating func beginTouch() {
    touch = erasing ? .erase : .draw
  }

  mutating func canvasEmptied() {
    if touch == nil { erasing = false }
    finishErasing()
  }

  mutating func finishErasing() {
    if touch == .erase { touch = .finished }
  }

  mutating func endTouch(empty: Bool) {
    if empty || touch == .finished { erasing = false }
    touch = nil
  }
}
