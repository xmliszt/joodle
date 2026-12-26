import SwiftUI
import UIKit

/// Everything carried by the film itself, one mark per color channel: edge
/// print in red, scratches in green and dust in blue.
@MainActor
enum FilmPrint {
  static let leaderFrames = 1
  private static let pixelsPerUnit: CGFloat = 3
  private static var cached: (key: String, image: UIImage)?

  static func image(locale: Locale) -> UIImage {
    if let cached, cached.key == locale.identifier { return cached.image }
    let image = draw(titles: FilmMood.frames.map { mood in
      var title = FilmMood.title(of: mood)
      title.locale = locale
      return String(localized: title).uppercased(with: locale)
    })
    cached = (locale.identifier, image)
    return image
  }

  private static func draw(titles: [String]) -> UIImage {
    let count = titles.count + 2 * leaderFrames
    let size = CGSize(width: CGFloat(count) * FilmGauge.framePitch, height: FilmGauge.height)
    let format = UIGraphicsImageRendererFormat()
    format.scale = pixelsPerUnit
    format.opaque = true
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      let context = renderer.cgContext
      UIColor.black.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      context.setBlendMode(.plusLighter)
      wear(in: context, size: size)
      context.setShadow(offset: .zero, blur: 1.6, color: UIColor.red.withAlphaComponent(0.4).cgColor)
      for index in 0..<count {
        context.saveGState()
        context.translateBy(x: CGFloat(index) * FilmGauge.framePitch, y: 0)
        let frame = index - leaderFrames
        edgePrint(in: context, frame: frame, title: titles.indices.contains(frame) ? titles[frame] : nil)
        context.restoreGState()
      }
    }
  }

  private static func edgePrint(in context: CGContext, frame: Int, title: String?) {
    let pitch = FilmGauge.framePitch
    let top = FilmGauge.margin / 2
    let bottom = FilmGauge.height - FilmGauge.margin / 2
    code(in: context, x: 9, word: frame)
    arrow(in: context, at: CGPoint(x: pitch * 0.62, y: top))
    guard let title else {
      text("JOODLE MOOD FILM", size: 7.6, at: CGPoint(x: pitch * 0.5, y: bottom))
      return
    }
    text("\(frame)A", size: 7.8, at: CGPoint(x: pitch * 0.75, y: top))
    text("\(frame)", size: 9.6, at: CGPoint(x: 14, y: bottom))
    text(title, size: 9.4, at: CGPoint(x: pitch / 2, y: bottom), face: FilmMood.frames[frame])
    text("JOODLE 215", size: 5.6, weight: .semibold, at: CGPoint(x: pitch - 30, y: bottom))
  }

  private static func text(_ string: String, size: CGFloat, weight: UIFont.Weight = .bold, at center: CGPoint,
                           face: FilmMood? = nil) {
    let font = UIFont.systemFont(ofSize: size, weight: weight, width: .init(0.12))
    let label = NSAttributedString(string: string, attributes: [
      .font: font, .foregroundColor: UIColor.red, .kern: size * 0.06
    ])
    let bounds = label.size()
    let side: CGFloat = face == nil ? 0 : 10.4
    let gap: CGFloat = face == nil ? 0 : 3
    let left = center.x - (bounds.width + side + gap) / 2
    label.draw(at: CGPoint(x: left + side + gap, y: center.y - font.ascender + font.capHeight / 2))
    if let face { draw(face, in: CGRect(x: left, y: center.y - side / 2, width: side, height: side)) }
  }

  private static func draw(_ face: FilmMood, in rect: CGRect) {
    guard let context = UIGraphicsGetCurrentContext() else { return }
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.minY)
    context.scaleBy(x: rect.width / 260, y: rect.height / 260)
    context.translateBy(x: -41, y: -43)
    context.setStrokeColor(UIColor.red.cgColor)
    context.setLineWidth(23)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for stroke in FilmFace.strokes(for: face) { context.addPath(stroke.makePath().cgPath) }
    context.strokePath()
    context.restoreGState()
  }

  /// Two rows of bars: an even clock above, the letters of JOODLE and the frame number below.
  private static func code(in context: CGContext, x: CGFloat, word: Int) {
    let width: CGFloat = 2.05
    let bits: [Bool] = "JOODLE".utf8.flatMap { byte -> [Bool] in (0..<6).map { (byte >> (5 - $0)) & 1 == 1 } }
    context.setFillColor(UIColor.red.cgColor)
    for (index, bit) in bits.enumerated() {
      let left = x + CGFloat(index) * width
      if index.isMultiple(of: 2) { context.fill(CGRect(x: left, y: 1.6, width: width, height: 3.6)) }
      if bit != (word >> (index % 4) & 1 == 1) { context.fill(CGRect(x: left, y: 5.2, width: width, height: 4.4)) }
    }
  }

  private static func arrow(in context: CGContext, at point: CGPoint) {
    context.setFillColor(UIColor.red.cgColor)
    context.move(to: CGPoint(x: point.x - 6, y: point.y))
    context.addLine(to: CGPoint(x: point.x, y: point.y - 3.1))
    context.addLine(to: CGPoint(x: point.x, y: point.y + 3.1))
    context.closePath()
    context.fillPath()
    context.fill(CGRect(x: point.x, y: point.y - 0.8, width: 8, height: 1.6))
  }

  private static func wear(in context: CGContext, size: CGSize) {
    var random = SeededRandom(state: 0x215)
    func unit() -> CGFloat { CGFloat.random(in: 0...1, using: &random) }
    context.setLineCap(.round)
    for _ in 0..<150 {
      let long = unit() < 0.6
      let start = CGPoint(x: unit() * size.width, y: unit() * size.height)
      let length = long ? 40 + unit() * 260 : 5 + unit() * 24
      let angle = long ? (unit() - 0.5) * 0.02 : (unit() - 0.5) * 2.4
      let end = CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
      let middle = CGPoint(x: (start.x + end.x) / 2 + (unit() - 0.5) * 3, y: (start.y + end.y) / 2 + (unit() - 0.5) * 3)
      context.setStrokeColor(red: 0, green: 0.18 + 0.7 * unit() * unit(), blue: 0, alpha: 1)
      context.setLineWidth(0.22 + 0.34 * unit())
      context.move(to: start)
      context.addQuadCurve(to: end, control: middle)
      context.strokePath()
    }
    for index in 0..<230 {
      let point = CGPoint(x: unit() * size.width, y: unit() * size.height)
      let shade = 0.3 + 0.6 * unit()
      if index.isMultiple(of: 19) {
        context.setStrokeColor(red: 0, green: 0, blue: shade, alpha: 1)
        context.setLineWidth(0.4)
        context.move(to: point)
        context.addCurve(to: CGPoint(x: point.x + 12 * (unit() - 0.5), y: point.y + 12 * (unit() - 0.5)),
                         control1: CGPoint(x: point.x + 9 * unit(), y: point.y - 7 * unit()),
                         control2: CGPoint(x: point.x - 6 * unit(), y: point.y + 9 * unit()))
        context.strokePath()
      } else {
        let side = 0.35 + 0.9 * unit() * unit()
        context.setFillColor(red: 0, green: 0, blue: shade, alpha: 1)
        context.fillEllipse(in: CGRect(x: point.x, y: point.y, width: side, height: side * (0.6 + 0.6 * unit())))
      }
    }
  }
}

/// SplitMix64, so every strip carries the same wear.
private struct SeededRandom: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E3779B97F4A7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
    z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
    return z ^ (z >> 31)
  }
}
