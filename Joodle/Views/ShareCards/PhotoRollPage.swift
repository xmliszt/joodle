import SwiftData
import SwiftUI

struct PhotoRollPage {
  struct Request: Equatable {
    let period: PhotoRoll
    let importedAt: Date?
    let prepare: Bool
    let locale: Locale
    let theme: ThemeColor
    let scheme: ColorScheme
    let watermark: Bool
  }

  let request: Request
  let frames: [PhotoRoll.Frame]
  let image: UIImage?
  let pictures: [PhotoRoll.Picture]

  static func period(scope: ShareCardScope, year: Int, month: Int, weekStart: Date) -> PhotoRoll? {
    switch scope {
    case .week: .week(year: year, start: weekStart)
    case .month: .month(year: year, month: month)
    case .day, .year: nil
    }
  }

  static func prepare(for style: ShareCardStyle) -> Bool {
    style.isPhotoRoll || style == .weekMoodFaces || style == .monthMoodFaces
  }

  static func styles(scope: ShareCardScope, page: PhotoRollPage?) -> [ShareCardStyle] {
    switch (scope, page?.request.period) {
    case (.week, .week): scope.gridStyles + [.weekPhotoRoll]
    case (.month, .month): scope.gridStyles + [.monthPhotoRoll]
    default: scope.gridStyles
    }
  }

  static func selection(_ selected: ShareCardStyle, scope: ShareCardScope, page: PhotoRollPage?) -> ShareCardStyle {
    guard selected.isPhotoRoll, page == nil else { return selected }
    return scope.gridStyles.last ?? selected
  }

  var accessibilityValue: String {
    switch request.period {
    case .month(let year, let month):
      let date = CalendarDate(year: year, month: month, day: 1).displayDate
      return date.formatted(.dateTime.locale(request.locale).year().month(.wide))
    case .week(_, let start):
      let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
      let formatter = DateIntervalFormatter()
      formatter.locale = request.locale
      formatter.dateTemplate = "yMMMMd"
      return formatter.string(from: start, to: end)
    }
  }

  func placeholder(selected: Bool, grid: ShareCardPictures) -> [PhotoRoll.Picture]? {
    guard selected else { return nil }
    return PhotoRoll.onFilm(frames).map { frame in
      let image: PhotoPicture?
      if case .finished(let picture) = grid[frame.drawing] { image = picture } else { image = nil }
      return PhotoRoll.Picture(date: frame.date, image: image)
    }
  }

  func displayedImage(for current: Request?) -> UIImage? {
    request == current ? image : nil
  }

  func share(selected: ShareCardStyle, current: Request?, using export: (UIImage) -> Void) {
    guard selected.isPhotoRoll, let image = displayedImage(for: current) else { return }
    export(image)
  }

  @MainActor static func update(
    _ request: Request, after previous: PhotoRollPage?, in container: ModelContainer, apply: (PhotoRollPage?) -> Void
  ) async {
    let page = try? await load(request, after: previous, in: container)
    guard !Task.isCancelled else { return }
    apply(page)
  }

  @MainActor static func load(
    _ request: Request, after previous: PhotoRollPage?, in container: ModelContainer
  ) async throws -> PhotoRollPage? {
    let frames: [PhotoRoll.Frame]
    var pictures: [PhotoRoll.Picture]
    if let previous, previous.request.period == request.period, previous.request.importedAt == request.importedAt {
      frames = previous.frames
      pictures = previous.pictures
    } else {
      frames = try await request.period.frames(in: container)
      pictures = []
    }
    guard !frames.isEmpty else { return nil }
    guard request.prepare else {
      return PhotoRollPage(request: request, frames: frames, image: nil, pictures: pictures)
    }
    if pictures.isEmpty {
      pictures = try await request.period.pictures(frames, in: container)
    }
    try Task.checkCancellation()
    guard !pictures.isEmpty else { return nil }
    let card = PhotoRollCard(period: request.period, pictures: pictures, theme: request.theme,
                             locale: request.locale, scheme: request.scheme, watermark: request.watermark)
    guard let image = card.image() else { return nil }
    return PhotoRollPage(request: request, frames: frames, image: image, pictures: pictures)
  }
}
