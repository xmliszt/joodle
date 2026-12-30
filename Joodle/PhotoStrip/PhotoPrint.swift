import SwiftUI

struct PhotoPrint: View {
  let strip: PhotoStrip
  let stock: LinearGradient

  var body: some View {
    if strip.hasLines, let faces = strip.cache.miniature {
      let layout = strip.layout
      let fraction = strip.reduced ? strip.blend?.z ?? (strip.settled == .kept ? 1 : 0)
        : min(1, max(0, strip.progress - 1))
      let lift = strip.reduced ? 0 : 4 * fraction * (1 - fraction)
      let offset = strip.reduced ? 0 : 59 * (fraction - 1) * (1 - 0.4 * fraction)
      ZStack(alignment: .bottom) {
        Image(decorative: faces.sketch, scale: 1)
          .resizable()
          .frame(width: layout.sketchSide, height: layout.sketchSide)
          .opacity(strip.reduced ? 1 - fraction : (fraction < 1 ? 1 : 0))
          .padding(.bottom, 1)
        Color.clear
          .frame(width: layout.printSide + 2, height: layout.printSide + 21)
          .background(alignment: .bottom) {
            stock.frame(width: 108, height: 224).offset(y: 27)
          }
          .clipShape(RoundedRectangle(cornerRadius: 2))
          .overlay(alignment: .top) {
            Image(decorative: faces.kept, scale: 1)
              .resizable()
              .frame(width: layout.printSide, height: layout.printSide)
              .clipShape(RoundedRectangle(cornerRadius: 1.5))
              .padding(.top, 1)
          }
          .shadow(color: .black.opacity(0.28 * lift), radius: 1, y: 1)
          .shadow(color: .black.opacity(0.19 * lift), radius: 6, y: 3)
          .offset(y: offset)
          .opacity(strip.reduced ? fraction : (fraction > 0 ? 1 : 0))
      }
      .padding(.bottom, 27)
    }
  }
}
