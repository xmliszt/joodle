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

  @Test func usesSamplesOnlyForLockScreenPreviews() {
    #expect(WidgetFamily.accessoryCircular.showsSampleDoodle(isPreview: true))
    #expect(WidgetFamily.accessoryRectangular.showsSampleDoodle(isPreview: true))
    #expect(!WidgetFamily.systemMedium.showsSampleDoodle(isPreview: true))
    #expect(!WidgetFamily.accessoryCircular.showsSampleDoodle(isPreview: false))
  }

  @Test func hidesThePhotoWhenDimmedOrPrivate() {
    #expect(WidgetPicture.showsLockScreenPhoto(dimmed: false, redactions: []))
    #expect(!WidgetPicture.showsLockScreenPhoto(dimmed: true, redactions: []))
    #expect(!WidgetPicture.showsLockScreenPhoto(dimmed: false, redactions: .privacy))
  }
}
