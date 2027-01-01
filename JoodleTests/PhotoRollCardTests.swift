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
    let border = try image.pixel(atX: 396, y: 342)
    #expect(border[0] > 3 && border[0] < 225)
    let hole = try image.pixel(atX: 410, y: 240)
    #expect(scheme == .light ? hole[0] > border[0] : hole[0] < border[0])
    for (x, month) in [(409, 11), (616, 12)] {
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

  @MainActor @Test func fourPhotosFillTheMonthWithTheLastFrameUnderTheFirst() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let period = PhotoRoll.month(year: 2026, month: 12)
    let frame = PhotoRoll.Frame(date: day.displayDate, drawing: drawing)
    let pictures = try await period.pictures(Array(repeating: frame, count: 4), in: store)
    let card = PhotoRollCard(period: period, pictures: pictures, theme: .orange, locale: Locale(identifier: "en_US"),
                             scheme: .light, watermark: false)
    let image = try #require(card.image()?.cgImage)
    // The card and its outer padding each contribute 60 pixels on both sides.
    for x in [120, 1079] {
      #expect(try image.pixel(atX: x, y: 415)[0] < 200)
    }
    for hole in 0..<18 {
      let x = 120 + (2 * hole + 1) * 960 / 36
      let opening = try image.pixel(atX: x, y: 268)
      let film = try image.pixel(atX: x + 15, y: 268)
      #expect(opening[0] > film[0])
    }
    for (x, y) in [(280, 415), (600, 415), (920, 415), (280, 820)] {
      for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
        let inside = try image.pixel(atX: x + 120 * dx, y: y + 120 * dy)
        #expect(inside[0] < 30 && inside[2] > 225)
        #expect(try image.pixel(atX: x + 130 * dx, y: y + 130 * dy)[2] < 200)
      }
    }
    #expect(try image.pixel(atX: 600, y: 820)[0] > 240)
    let date = try #require(image.cropping(to: CGRect(x: 790, y: 578, width: 260, height: 18)))
    let pixels = try date.bytes()
    let amber = (0..<date.width * date.height).filter { Int(pixels[$0 * 4]) - Int(pixels[$0 * 4 + 2]) > 65 }
    let columns = amber.map { $0 % date.width }
    let center = try (#require(columns.min()) + #require(columns.max())) / 2
    #expect(abs(center - date.width / 2) < 5)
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
    let atlas = FilmPrint.photos(dates: [date], full: true, columns: 1, locale: Locale(identifier: "lij_IT"))
    let image = try #require(atlas.cgImage)
    let bytes = try image.bytes()
    // The date has 82 points at 3x, centered on the first frame.
    let marked = (100..<396).filter { x in
      (54..<108).contains { y in bytes[(y * image.width + x) * 4] > 100 }
    }
    let left = try #require(marked.first)
    let right = try #require(marked.last)
    #expect(left >= 132 && right <= 381)
    #expect(right - left > 180)
  }

  @Test func anUnreadablePhotoCannotLeaveAnEmptyFrame() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let frames = [try self.drawing(kept), drawing].map { PhotoRoll.Frame(date: day.displayDate, drawing: $0) }
    let pictures = try await PhotoRoll.month(year: 2026, month: 12).pictures(frames, in: store)
    #expect(pictures.count == 1)
  }
}
