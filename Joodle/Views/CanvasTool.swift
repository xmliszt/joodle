/// Each touch keeps the pen or eraser it began with.
/// After it erases the last line, the rest of that touch does nothing.
struct CanvasTool {
  enum Touch { case draw, erase, finished }

  private(set) var erasing = false
  private(set) var touch: Touch?

  mutating func toggle() {
    erasing.toggle()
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
    if empty { erasing = false }
    touch = nil
  }
}
