import SwiftUI

struct StickerIcon: View {
  var body: some View {
    Canvas { context, size in
      context.scaleBy(x: size.width / 20, y: size.height / 20)
      var outline = Path()
      outline.move(to: CGPoint(x: 6, y: 1))
      outline.addLine(to: CGPoint(x: 14, y: 1))
      outline.addQuadCurve(to: CGPoint(x: 19, y: 6), control: CGPoint(x: 19, y: 1))
      outline.addLine(to: CGPoint(x: 19, y: 12))
      outline.addLine(to: CGPoint(x: 12, y: 19))
      outline.addLine(to: CGPoint(x: 6, y: 19))
      outline.addQuadCurve(to: CGPoint(x: 1, y: 14), control: CGPoint(x: 1, y: 19))
      outline.addLine(to: CGPoint(x: 1, y: 6))
      outline.addQuadCurve(to: CGPoint(x: 6, y: 1), control: CGPoint(x: 1, y: 1))
      outline.closeSubpath()
      outline.move(to: CGPoint(x: 12, y: 19))
      outline.addLine(to: CGPoint(x: 12, y: 16))
      outline.addQuadCurve(to: CGPoint(x: 16, y: 12), control: CGPoint(x: 12, y: 12))
      outline.addLine(to: CGPoint(x: 19, y: 12))
      outline.move(to: CGPoint(x: 5.5, y: 10.5))
      outline.addQuadCurve(to: CGPoint(x: 11.5, y: 10.5), control: CGPoint(x: 8.5, y: 14))
      context.stroke(outline, with: .foreground, style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
      for x in [5.5, 10.0] {
        context.fill(Path(ellipseIn: CGRect(x: x, y: 5.7, width: 1.9, height: 2.5)), with: .foreground)
      }
    }
  }
}
