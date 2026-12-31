import SwiftUI

struct PhotoPrint: View {
  let strip: PhotoStrip
  let photo: UIImage?
  let placement: BackdropPlacement

  var body: some View {
    if let photo {
      let size = strip.layout.size
      let fraction = strip.reduced ? strip.blend?.z ?? (strip.settled == .kept ? 1 : 0)
        : min(1, max(0, strip.progress - 1))
      let lift = strip.reduced ? 0 : 4 * fraction * (1 - fraction)
      let travel = size.tight ? size.pitch + 1 : size.pitch - 25
      let offset = strip.reduced ? 0 : travel * (fraction - 1) * (1 - 0.4 * fraction)
      // While only the tab shows, a print beside the grip stays behind the canvas's edge.
      let push = size.tight && !strip.reduced ? -21 * (1 - min(1, max(0, strip.progress))) : 0
      let near = strip.layout.onCard(x: 0, y: 1)
      let far = strip.layout.onCard(x: 0, y: 3)
      ZStack(alignment: .bottom) {
        PrintPicture(strip: strip, photo: photo, placement: placement, kept: false, side: size.sketchSide)
          .opacity(strip.reduced ? strip.blend?.y ?? (strip.settled == .tracing ? 1 : 0) : (fraction < 1 ? 1 : 0))
          .offset(x: size.sketchFrame.midX - 54, y: push + margin - size.sketchFrame.minY)
        Color.clear
          .frame(width: size.tight ? 104 : size.printSide + 2, height: size.printSide + (size.tight ? 23 : 21))
          .background(alignment: .bottom) {
            StripPaper().frame(width: 108, height: 224).offset(y: margin)
          }
          .clipShape(PrintSheet(notched: size.tight))
          .overlay(alignment: .top) {
            PrintPicture(strip: strip, photo: photo, placement: placement, kept: true, side: size.printSide)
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

/// Reads where the photo lies, so moving it draws nothing else on the strip again.
private struct PrintPicture: View {
  let strip: PhotoStrip
  let photo: UIImage
  let placement: BackdropPlacement
  let kept: Bool
  let side: CGFloat

  var body: some View {
    let miniature = strip.cache.miniature
    // A new photo shows at once, before its small copy is ready.
    let image = if let miniature, miniature.source === photo { miniature.photo } else { photo }
    ZStack {
      BackdropPhoto(
        image: image,
        zoom: placement.zoom, rotation: placement.rotation, offset: placement.offset, kept: kept)
        .scaleEffect(side / CANVAS_SIZE)
        .frame(width: side, height: side)
      if let miniature {
        Image(decorative: kept ? miniature.kept : miniature.sketch, scale: 1)
          .resizable()
          .frame(width: side, height: side)
      }
    }
    .rotationEffect(-strip.layout.angle)
    .clipShape(RoundedRectangle(cornerRadius: 1.5))
    .accessibilityHidden(true)
  }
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
