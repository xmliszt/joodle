import SwiftUI

struct PhotoRollCard: View {
  let period: PhotoRoll
  let pictures: [PhotoRoll.Picture]
  let theme: ThemeColor
  let locale: Locale
  let scheme: ColorScheme
  let watermark: Bool

  /// Render once so the sheet and both share destinations use the same pixels.
  func image() -> UIImage? {
    let card = self
      .frame(width: 1080, height: period.isWeek ? 540 : 1080)
      .clipShape(RoundedRectangle(cornerRadius: 80))
      .shadow(color: .black.opacity(0.07), radius: 10, y: 8)
      .padding(60)
      .environment(\.colorScheme, scheme)
      .environment(\.locale, locale)
    return ImageRenderer(content: card).uiImage
  }

  var body: some View {
    let layout = PhotoRoll.Layout(count: pictures.count, week: period.isWeek)
    ZStack(alignment: .topLeading) {
      (scheme == .dark ? Color.black : Color.white)
      HStack {
        Text(String(period.year))
        Spacer()
        Text(period.title(locale: locale))
      }
      .font(.appFont(size: 56, weight: .semibold))
      .foregroundStyle(.primary)
      .padding(.horizontal, layout.margin)
      .padding(.top, 60)
      VStack(alignment: .leading, spacing: layout.gap) {
        ForEach(0..<layout.rows, id: \.self) { row in
          let frames = pictures.dropFirst(row * layout.columns).prefix(layout.columns)
          strip(frames, row: row, layout: layout)
        }
      }
      .frame(height: period.isWeek ? 540 : 1080)
      .offset(y: layout.centerY - (period.isWeek ? 270 : 540))
      .padding(.leading, layout.filmInset)
      if watermark { MushroomWatermarkView(scale: 1) }
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  private func strip(_ frames: ArraySlice<PhotoRoll.Picture>, row: Int, layout: PhotoRoll.Layout) -> some View {
    let scale = layout.scale
    let size = CGSize(width: layout.pitch * CGFloat(frames.count), height: FilmGauge.height * scale)
    let atlas = FilmPrint.photos(dates: frames.map(\.date), full: pictures.count <= 3, columns: layout.columns, locale: locale)
    let halfWidth = size.width / (2 * scale)
    let tilt: [CGFloat] = [0.04, 0.19, -0.11, 0.09, -0.08]
    let film = layout.pitchScale > 1 ? ShaderLibrary.spacedPhotoFilm : ShaderLibrary.moodFilm
    let shader = film(
      .float2(size), .float(scale), .float(halfWidth - 1.5 * FilmGauge.framePitch),
      .float2(halfWidth, 1), .float2(tilt[row], 0), .float(scheme == .dark ? 1 : 0),
      .float(1), .float(1), .float(0), .float(layout.pitchScale), .image(Image(uiImage: atlas)), .colorArray([.clear]))
    return Color.white.opacity(0.01)
      .frame(width: size.width, height: size.height)
      .compositingGroup()
      .layerEffect(shader, maxSampleOffset: .zero)
      .shadow(color: .black.opacity(0.45), radius: 1.2 * scale, x: 0.9 * scale, y: 1.9 * scale)
      .shadow(color: .black.opacity(0.24), radius: 5 * scale, x: 2.5 * scale, y: 7 * scale)
      .overlay {
        HStack(spacing: 0) {
          ForEach(frames.indices, id: \.self) { index in
            let frame = frames[index]
            let month = Calendar.current.component(.month, from: frame.date)
            Group {
              if let image = frame.image {
                Image(decorative: image.photo, scale: 1)
                  .resizable().interpolation(.high)
                  .overlay { PhotoLines(mask: image.lines, color: theme.drawingColor(forMonth: month)) }
              } else {
                Color.white.opacity(0.15)
              }
            }
            .frame(width: layout.side, height: layout.side)
            .clipShape(RoundedRectangle(cornerRadius: 3.5 * scale))
            .frame(width: layout.pitch)
          }
        }
      }
  }
}
