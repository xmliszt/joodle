import SwiftUI

struct MinimalView: View {
  private let cardStyle: ShareCardStyle = .minimal
  let entry: DayEntry?
  let date: Date
  let highResDrawing: UIImage?
  var showWatermark: Bool = true
  /// The moods to show, or `nil` for a plain doodle.
  var moods: WidgetMoods?

  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let scale = size.width / cardStyle.cardSize.width

      ZStack {
        // Background
        (colorScheme == .dark ? Color.black : Color.white)
          .ignoresSafeArea()

        VStack {
          // Main content - Drawing or Text
          ShareCardDaySquare(
            entry: entry, date: date, highResDrawing: highResDrawing, size: 800, scale: scale, moods: moods
          )
        }

        // Watermark - bottom right corner
        if showWatermark {
          MushroomWatermarkView(scale: scale)
        }
      }
      .frame(width: size.width, height: size.height)
    }
    .aspectRatio(cardStyle.cardSize.width / cardStyle.cardSize.height, contentMode: .fit)
  }
}

#Preview("With Drawing") {
  MinimalView(
    entry: DayEntry(
      body: "",
      createdAt: Date(),
      drawingData: createMockDrawingData()
    ),
    date: Date(),
    highResDrawing: nil
  )
  .frame(width: 300, height: 300)
  // add border
  .border(Color.black)
}

#Preview("Without Watermark") {
  MinimalView(
    entry: DayEntry(
      body: "",
      createdAt: Date(),
      drawingData: createMockDrawingData()
    ),
    date: Date(),
    highResDrawing: nil,
    showWatermark: false
  )
  .frame(width: 300, height: 300)
  // add border
  .border(Color.black)
}

#Preview("Empty") {
  MinimalView(
    entry: nil,
    date: Date(),
    highResDrawing: nil
  )
  .frame(width: 300, height: 300)
  // add border
  .border(Color.black)
}
