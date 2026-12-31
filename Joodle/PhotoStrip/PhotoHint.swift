import SwiftUI

struct PhotoHint {
  private(set) var visit = 0
  private(set) var used = false
  private(set) var ready = Date.distantFuture

  mutating func begin(count: inout Int, now: Date) {
    guard visit == 0, count < 3 else { return }
    count += 1
    visit = count
    ready = now.addingTimeInterval(1)
  }

  mutating func pause(now: Date, touched: Bool = false) {
    used = used || touched
    ready = now.addingTimeInterval(3)
  }

  var arrow: Bool { visit == 1 && !used }
  var light: Bool { visit > 0 && !used }
}

struct PhotoHintView: View {
  let strip: PhotoStrip
  @State private var start: Date?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let hint = strip.hint
    let paused = strip.drawing || strip.adjusting || strip.saving || !hint.light || strip.settled == .kept
    let deadline = paused ? nil : hint.ready
    ZStack {
      if let start, !paused {
        TimelineView(.animation(paused: strip.reduced)) { timeline in
          let time = strip.reduced ? 0 : timeline.date.timeIntervalSince(start)
          let top = strip.settled == .paper
          ZStack(alignment: .topLeading) {
            channel(time: time, top: top)
            if hint.arrow {
              let arrow = arrow(time: time, top: top)
                .stroke(scheme == .dark ? .white : .black,
                        style: StrokeStyle(lineWidth: 2.15, lineCap: .round, lineJoin: .round))
              if strip.layout.edge == .bottom {
                arrow.opacity(0.85)
              } else {
                // Beside the canvas the arrow lies on the calendar and needs a soft edge.
                arrow
                  .shadow(color: outline, radius: 1)
                  .shadow(color: outline, radius: 2)
                  .opacity(0.85)
              }
            }
          }
        }
      }
    }
    .frame(width: 216, height: 290)
    .animation(.linear(duration: 0.15), value: start)
    .task(id: deadline) {
      start = nil
      guard let deadline else { return }
      do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
      catch { return }
      start = Date()
    }
  }

  private var outline: Color { Color(white: scheme == .dark ? 0.03 : 0.5) }

  private func channel(time: Double, top: Bool) -> some View {
    let t = min(1, time.truncatingRemainder(dividingBy: 2.5) / 1.2)
    let pitch = strip.layout.size.pitch
    let length = top ? 32.0 : pitch + 8
    let spread = length * 0.9
    let peak = (top ? 200.0 : 224 - pitch) + length * (1.14 * (0.8 * t + 0.2 * t * t) - 0.07)
    let light = strip.reduced ? 0 : PhotoPull.smooth(t / 0.18) * PhotoPull.smooth((1 - t) / 0.16)
    return ZStack {
      ForEach([false, true], id: \.self) { mirrored in
        let edge = strip.layout.size.tight ? Self.tightEdge : Path { p in
          p.move(to: CGPoint(x: 47, y: 135))
          p.addLine(to: CGPoint(x: 47, y: 199.5))
          p.addQuadCurve(to: CGPoint(x: 48, y: 201.5), control: CGPoint(x: 47, y: 200.5))
          p.addLine(to: CGPoint(x: 66.4, y: 219.9))
          p.addQuadCurve(to: CGPoint(x: 69.5, y: 221.2), control: CGPoint(x: 67.7, y: 221.2))
          p.addLine(to: CGPoint(x: 73.5, y: 221.2))
        }
        ZStack {
          edge.stroke(.appAccent, lineWidth: 21).blur(radius: 5).opacity(0.077)
          edge.stroke(.appAccent, lineWidth: 9).blur(radius: 2.5).opacity(0.2)
          edge.stroke(.appAccent, lineWidth: 4).blur(radius: 1.5).opacity(0.37)
          edge.stroke(.appAccent, lineWidth: 2.15)
          edge.stroke(Color(red: 1, green: 0.949, blue: 0.77), lineWidth: 0.8).opacity(0.82)
        }
        .mask(alignment: .top) {
          ZStack(alignment: .top) {
            Rectangle().opacity(strip.reduced ? 0.5 : 0.26)
            LinearGradient(
              stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.25), location: 0.3),
                      .init(color: .white, location: 0.73), .init(color: .clear, location: 1)],
              startPoint: .top, endPoint: .bottom)
              .frame(height: spread)
              .transformEffect(CGAffineTransform(a: 1, b: -0.4142, c: 0, d: 1, tx: 0, ty: peak - spread * 0.73 + 19.47))
              .opacity(light)
          }
        }
        .scaleEffect(x: mirrored ? -1 : 1, y: 1, anchor: UnitPoint(x: 99.0 / 216, y: 0.5))
      }
    }
    .opacity(0.74)
  }

  private static let tightEdge = Path { p in
    p.move(to: CGPoint(x: 47, y: 135))
    p.addLine(to: CGPoint(x: 47, y: 209.5))
    p.addQuadCurve(to: CGPoint(x: 48, y: 211.5), control: CGPoint(x: 47, y: 210.5))
    p.addLine(to: CGPoint(x: 57.5, y: 221))
    p.addQuadCurve(to: CGPoint(x: 60, y: 221.5), control: CGPoint(x: 58.5, y: 221.5))
    p.addLine(to: CGPoint(x: 65, y: 221.5))
  }

  /// Return the start of the arrow and the way to its tip.
  private func arrowLine(top: Bool) -> (start: CGPoint, way: CGVector) {
    let layout = strip.layout
    guard layout.size != .regular else {
      let besideDate = top && !strip.promptOpen
      return (CGPoint(x: besideDate ? 164 : 187, y: top ? 208 : 180),
              CGVector(dx: besideDate ? 4 : 8, dy: top ? 56 : 69))
    }
    let leading = layout.arrowEdge == .leading
    return (CGPoint(x: leading ? 14 : 184, y: top ? 207 : 238 - layout.size.pitch),
            CGVector(dx: leading ? -4 : 5, dy: top ? 50 : min(72, layout.size.pitch + 6)))
  }

  private func arrow(time: Double, top: Bool) -> Path {
    let (start, way) = arrowLine(top: top)
    let (dx, dy) = (way.dx, way.dy)
    let length = hypot(dx, dy)
    let head = length * 0.19
    let phase = floor(time * 9) * 5 / 9
    let center = length * 0.42 + 1.8 * cos(phase)
    let wobble = 1.5 * sin(phase)
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: center + length * x, y: wobble + length * y)
    }
    let tail = !top && !strip.promptOpen && !strip.layout.size.tight
    var path = Path()
    path.move(to: tail ? CGPoint(x: -length * 0.16, y: length * 0.3) : .zero)
    path.addCurve(to: at(0.055, -0.098),
                  control1: CGPoint(x: length * (tail ? 0.03 : 0.11), y: length * (tail ? -0.094 : -0.156)),
                  control2: at(-0.105, -0.214))
    path.addCurve(to: at(-0.028, 0.078), control1: at(0.15, -0.034), control2: at(0.074, 0.077))
    path.addCurve(to: at(-0.005, -0.129), control1: at(-0.145, 0.083), control2: at(-0.169, -0.076))
    let tip = CGPoint(x: length, y: 0)
    path.addCurve(to: tip, control1: at(0.134, -0.166), control2: CGPoint(x: length * 0.826, y: -length * 0.088))
    path.addLine(to: CGPoint(x: length - head, y: head * 0.09))
    path.move(to: tip)
    path.addLine(to: CGPoint(x: length - head * 0.68, y: -head * 0.86))
    let origin = CGAffineTransform(translationX: start.x, y: start.y)
    return path.applying(origin.rotated(by: atan2(dy, dx)))
  }
}
