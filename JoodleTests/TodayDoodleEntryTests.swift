import SwiftUI
import Testing
import WidgetKit
@testable import Joodle

struct TodayDoodleEntryTests {
  @Test(arguments: [
    (expiry: -30, times: [-60, -30, 0], access: [true, false, false]),
    (expiry: 0, times: [-60, 0], access: [true, false]),
    (expiry: 30, times: [-60, 0, 30], access: [true, true, false]),
  ] as [(expiry: TimeInterval, times: [TimeInterval], access: [Bool])])
  func switchesDaysAndLocksWhenProEnds(expiry: TimeInterval, times: [TimeInterval], access: [Bool]) {
    let midnight = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))!
    let now = midnight.addingTimeInterval(-60)
    let status = WidgetSubscriptionStatus(hasPremiumAccess: true, expirationDate: midnight.addingTimeInterval(expiry))
    let entries = TodayDoodleEntry.timeline(now: now, status: status) { date in
      TodayDoodleData(dateString: date == now ? "2026-12-31" : "2027-01-01", text: "Coffee", drawingData: nil)
    }
    #expect(entries.map(\.date) == times.map(midnight.addingTimeInterval))
    #expect(entries.map(\.hasPremiumAccess) == access)
    #expect(entries.first?.todayData?.dateString == "2026-12-31")
    #expect(entries.first { $0.date == midnight }?.todayData?.dateString == (expiry > 0 ? "2027-01-01" : nil))
  }

  @MainActor @Test(arguments: [nil, String(repeating: "Coffee by the river ", count: 6)],
                   [(PhotoLink.Role.traced, 43), (.kept, 50)])
  func keepsTheDateAndNoteAsFarFromTheEdgeAsThePicture(note: String?, picture: (role: PhotoLink.Role, side: Int)) throws {
    let drawing = try DoodlePhotoTests().drawing(PhotoLink(role: picture.role))
    let day = TodayDoodleData(dateString: "2027-10-30", text: note, drawingData: drawing)
    let view = RectangularTodayDoodleView(day: day, date: "2027年10月30日") { _ in Color.white }
      .frame(width: 158, height: 62)
      .foregroundStyle(.white)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    let image = try #require(renderer.cgImage)
    let bytes = try image.bytes()
    let columns = (0..<image.width).filter { x in
      (0..<image.height).contains { y in bytes[(y * image.width + x) * 4 + 3] > 0 }
    }
    let left = try #require(columns.first)
    let right = image.width - 1 - (try #require(columns.last))
    let height = (0..<image.height).count { bytes[($0 * image.width + image.width / 5) * 4 + 3] > 0 }
    #expect(height == picture.side * 2)
    #expect(left >= (image.height - height) / 2)
    #expect(right >= left)
  }

  @MainActor @Test func aLongDateWrapsToTwoLinesBesideThePicture() throws {
    let drawing = try DoodlePhotoTests().drawing(PhotoLink(role: .kept))
    let day = TodayDoodleData(dateString: "2027-10-30", text: nil, drawingData: drawing)
    let view = RectangularTodayDoodleView(day: day, date: "2027年10月30日") { _ in Color.clear }
      .frame(width: 132, height: 51)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    let image = try #require(renderer.cgImage)
    let bytes = try image.bytes()
    let rows = (0..<image.height).map { y in
      (0..<image.width).contains { x in bytes[(y * image.width + x) * 4 + 3] > 0 }
    }
    #expect(rows.split(separator: false).count == 2)
  }

  @Test func hidesThePhotoWhenDimmedOrPrivate() {
    #expect(WidgetPicture.showsLockScreenPhoto(dimmed: false, redactions: []))
    #expect(!WidgetPicture.showsLockScreenPhoto(dimmed: true, redactions: []))
    #expect(!WidgetPicture.showsLockScreenPhoto(dimmed: false, redactions: .privacy))
  }
}
