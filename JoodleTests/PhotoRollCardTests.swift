import SwiftData
import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @MainActor @Test(arguments: [ColorScheme.light, .dark])
  func aFilmFileHasTheStripHolesPhotosAndEachMonthsInk(scheme: ColorScheme) async throws {
    let store = try store()
    let blue = [0, 0, 255]
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let start = CalendarDate(year: 2026, month: 11, day: 30).displayDate
    let period = PhotoRoll.week(year: 2026, start: start)
    let frames = [start, day.displayDate].map { PhotoRoll.Frame(date: $0, drawing: drawing) }
    let pictures = try await period.pictures(frames, in: store)
    func export(mark: Bool) throws -> CGImage {
      let card = PhotoRollCard(period: period, pictures: pictures, theme: .rainbow, locale: Locale(identifier: "en_US"),
                               scheme: scheme, watermark: mark)
      let preview = try #require(card.image())
      let file = ShareCardSelectorView.renderCardToImageBackground(
        mode: .yearGrid(year: 2026), style: .weekPhotoRoll, watermarkSetting: mark, colorScheme: scheme,
        yearEntries: [], displayPercentage: nil, pictures: [:], rollImage: preview)
      #expect(file === preview)
      return try #require(file?.cgImage)
    }
    let image = try export(mark: true)
    #expect(image.width == 1200 && image.height == 660)
    let border = try image.pixel(atX: 143, y: 342)
    #expect(border[0] > 3 && border[0] < 225)
    let hole = try image.pixel(atX: 157, y: 240)
    #expect(scheme == .light ? hole[0] > border[0] : hole[0] < border[0])
    for (x, month) in [(156, 11), (363, 12)] {
      let photo = try #require(image.cropping(to: CGRect(x: x, y: 255, width: 173, height: 173)))
      #expect(try photo.pixelCount(of: blue) > 22_000)
      let color = ThemeColor.rainbow.drawingColor(forMonth: month).lightBytes.map(Int.init)
      #expect(try photo.pixelCount(of: color) > 200)
      #expect(try photo.pixel(atX: 85, y: 18)[1] > 100)
    }
    let corner = CGRect(x: 700, y: 495, width: 405, height: 70)
    let plain = try export(mark: false)
    #expect(try image.brightness(in: corner) != plain.brightness(in: corner))
  }

  @MainActor @Test func theEdgeHasOneNameAndDropsDatesAtEightColumns() throws {
    func red(_ columns: Int, full: Bool = false, lang: Locale = Locale(identifier: "en_US")) throws -> [UInt8] {
      let atlas = FilmPrint.photos(dates: [day.displayDate, day.displayDate], full: full, columns: columns, locale: lang)
      let bytes = try #require(atlas.cgImage).bytes()
      return stride(from: 0, to: bytes.count, by: 4).map { bytes[$0] }
    }
    let seven = try red(7), eight = try red(8)
    func marks(_ pixels: [UInt8], x: Int, y: Int) -> Int {
      (y..<y + 54).reduce(0) { sum, row in
        let first = row * 1026 + x
        return sum + pixels[first..<first + 513].count { $0 > 100 }
      }
    }
    #expect(marks(seven, x: 0, y: 0) > 300)
    #expect(marks(seven, x: 513, y: 0) == 0)
    #expect(marks(seven, x: 513, y: 54) > 300)
    #expect(marks(eight, x: 0, y: 54) == 0)
    #expect(try marks(red(2, full: true), x: 513, y: 0) > 300)
    #expect(try seven != red(7, lang: Locale(identifier: "ja")))
  }

  @MainActor @Test func aLongDateFitsBetweenTheFrameNumberAndTheYear() throws {
    let date = CalendarDate(year: 2026, month: 9, day: 28).displayDate
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.dateFormat = "MMMM d"
    let title = formatter.string(from: date).uppercased()
    let image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 40)).image { _ in
      FilmPrint.text(title, size: 10.6, at: CGPoint(x: 100, y: 20), maxWidth: 82)
    }
    let pixels = try #require(image.cgImage)
    let bytes = try pixels.bytes()
    let columns = stride(from: 0, to: bytes.count, by: 4).compactMap { index in
      bytes[index] > 100 ? index / 4 % pixels.width : nil
    }
    let left = try #require(columns.min())
    let right = try #require(columns.max())
    #expect(CGFloat(left) >= 59 * image.scale)
    #expect(CGFloat(right) <= 141 * image.scale)
  }

  @Test func anUnreadablePhotoCannotLeaveAnEmptyFrame() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let frames = [try self.drawing(kept), drawing].map { PhotoRoll.Frame(date: day.displayDate, drawing: $0) }
    let pictures = try await PhotoRoll.month(year: 2026, month: 12).pictures(frames, in: store)
    #expect(pictures.count == 1)
  }
}
