import SwiftUI

struct PhotoPrint: View {
  let strip: PhotoStrip

  var body: some View {
    if strip.hasLines, let faces = strip.cache.miniature {
      let size = strip.layout.size
      let fraction = strip.reduced ? strip.blend?.z ?? (strip.settled == .kept ? 1 : 0)
        : min(1, max(0, strip.progress - 1))
      let lift = strip.reduced ? 0 : 4 * fraction * (1 - fraction)
      let travel = size.tight ? size.pitch + 1 : size.pitch - 25
      let offset = strip.reduced ? 0 : travel * (fraction - 1) * (1 - 0.4 * fraction)
      // While only the tab shows, a sketch beside the grip stays behind the canvas's edge.
      let push = size.tight && !strip.reduced ? -21 * (1 - min(1, max(0, strip.progress))) : 0
      let near = strip.layout.onCard(x: 0, y: 1)
      let far = strip.layout.onCard(x: 0, y: 3)
      ZStack(alignment: .bottom) {
        Image(decorative: faces.sketch, scale: 1)
          .resizable()
          .frame(width: size.sketchSide, height: size.sketchSide)
          .rotationEffect(-strip.layout.angle)
          .opacity(strip.reduced ? 1 - fraction : (fraction < 1 ? 1 : 0))
          .offset(x: size.tight ? 10 + size.sketchSide / 2 - 54 : 0, y: push)
          .padding(.bottom, 1)
        Color.clear
          .frame(width: size.tight ? 104 : size.printSide + 2, height: size.printSide + (size.tight ? 23 : 21))
          .background(alignment: .bottom) {
            StripPaper().frame(width: 108, height: 224).offset(y: margin)
          }
          .clipShape(PrintSheet(notched: size.tight))
          .overlay(alignment: .top) {
            Image(decorative: faces.kept, scale: 1)
              .resizable()
              .frame(width: size.printSide, height: size.printSide)
              .rotationEffect(-strip.layout.angle)
              .clipShape(RoundedRectangle(cornerRadius: 1.5))
              .padding(.top, 1)
          }
          .shadow(color: .black.opacity(0.28 * lift), radius: 1, x: near.width, y: near.height)
          .shadow(color: .black.opacity(0.19 * lift), radius: 6, x: far.width, y: far.height)
          .offset(y: offset)
          .opacity(strip.reduced ? fraction : (fraction > 0 ? 1 : 0))
      }
      .padding(.bottom, margin)
    }
  }

  private var margin: CGFloat { strip.layout.size.tight ? 4 : 27 }
}

private struct PrintSheet: Shape {
  /// If `true`, the corner over the grip is cut out.
  let notched: Bool

  func path(in rect: CGRect) -> Path {
    guard notched else { return RoundedRectangle(cornerRadius: 2).path(in: rect) }
    var path = Path(CGRect(x: 0, y: 0, width: rect.width, height: rect.height - 17))
    path.addRect(CGRect(x: 0, y: rect.height - 17, width: rect.width * 0.54, height: 17))
    return path
  }
}
