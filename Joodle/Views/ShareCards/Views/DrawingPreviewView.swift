import SwiftUI

struct DrawingPreviewView: View {
  let entry: DayEntry?
  let highResDrawing: UIImage?
  let size: CGFloat
  let scale: CGFloat
  var animateDrawing: Bool = false
  var looping: Bool = false
  var strokeMultiplier: CGFloat = 1.0
  /// Replaces the theme color of the lines when set, and puts a border in this color around a picture.
  var tint: Color?
  var moodBorder = ShareCardMoodBorder.cell

  @Environment(\.shareCardPictures) private var pictures
  @Environment(\.colorScheme) private var colorScheme

  var actualSize: CGFloat {
    size * scale
  }
  
  var body: some View {
    if let highResDrawing = highResDrawing {
      // Show pre-rendered high-resolution drawing
      Image(uiImage: highResDrawing)
        .resizable()
        .scaledToFit()
        .frame(width: actualSize, height: actualSize)
    } else if let drawing = entry?.drawingData, let picture = pictures[drawing] {
      switch picture {
      case .finished(let picture):
        finished(picture)
      case .replay(let photo):
        PhotoReplayView(drawing: drawing, photo: photo, color: lineColor, replays: animateDrawing)
          .frame(width: actualSize, height: actualSize)
      }
    } else if let entry = entry, let drawingData = entry.drawingData, !drawingData.isEmpty {
      // Fallback to live Canvas rendering (for previews)
      DrawingDisplayView(
        entry: entry,
        displaySize: size,
        dotStyle: .present,
        accent: true,
        highlighted: false,
        scale: scale,
        useThumbnail: false,
        animateDrawing: animateDrawing,
        looping: looping,
        strokeMultiplier: strokeMultiplier,
        tint: tint
      )
      .frame(width: size, height: size)
    } else {
      // Empty state - transparent but sized so backgrounds applied externally still render
      Color.clear
        .frame(width: actualSize, height: actualSize)
    }
  }

  private var lineColor: Color { tint ?? .appDrawingColor(forMonth: entry?.month) }

  private func finished(_ picture: PhotoPicture) -> some View {
    let inset = tint == nil ? 0 : (moodBorder.width + moodBorder.gap) * scale
    let radius = tint == nil ? 0 : moodBorder.cornerRadius * scale
    return Image(decorative: picture.photo, scale: 1)
      .resizable()
      .interpolation(.high)
      .overlay { PhotoLines(mask: picture.lines, color: lineColor) }
      .clipShape(RoundedRectangle(cornerRadius: radius - inset, style: .continuous))
      .padding(inset)
      .background(colorScheme == .dark ? Color.black : Color.white)
      .overlay {
        if let tint {
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(tint, lineWidth: moodBorder.width * scale)
        }
      }
      .frame(width: actualSize, height: actualSize)
  }
}
