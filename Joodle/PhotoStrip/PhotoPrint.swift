import SwiftUI

/// The two pictures on the strip, above the tab: the canvas at the last stop, and below it the canvas at the middle stop.
struct PhotoPrint: View {
  let strip: PhotoStrip
  let photo: UIImage
  let placement: BackdropPlacement

  var body: some View {
    VStack(spacing: 0) {
      picture(kept: true)
      picture(kept: false)
        .overlay(alignment: .top) {
          VStack(spacing: 0) {
            Color.black.opacity(0.35).frame(height: 0.6)
            Color.white.opacity(0.55).frame(height: 0.7)
          }
        }
    }
    .padding(.horizontal, 0.5)
    .padding(.bottom, PhotoStripLayout.tabLength)
    .accessibilityHidden(true)
  }

  private func picture(kept: Bool) -> some View {
    PrintPicture(strip: strip, photo: photo, placement: placement, kept: kept)
      .offset(y: -strip.layout.cropped)
      // The edge of the paper stays free.
      .frame(width: PhotoStripLayout.width - 1, height: strip.layout.pitch, alignment: .top)
      .clipped()
  }
}

/// Reads where the photo lies, so moving it draws nothing else on the strip again.
private struct PrintPicture: View {
  let strip: PhotoStrip
  let photo: UIImage
  let placement: BackdropPlacement
  let kept: Bool

  var body: some View {
    let side = PhotoStripLayout.width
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
  }
}
