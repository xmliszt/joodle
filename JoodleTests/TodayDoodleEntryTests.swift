import SwiftUI
import Testing
import WidgetKit
@testable import Joodle

struct TodayDoodleEntryTests {
  @Test func clearsTheDayAtMidnightWithoutDuplicatingTheExpiry() {
    let midnight = Calendar.current.startOfDay(for: Date())
    let now = midnight.addingTimeInterval(-60)
    let data = TodayDoodleData(dateString: "2026-12-31", text: "Coffee", drawingData: Data([1]))
    let status = WidgetSubscriptionStatus(hasPremiumAccess: true, expirationDate: midnight)
    let entries = TodayDoodleEntry.timeline(now: now, todayData: data, status: status)
    #expect(entries.map(\.date) == [now, midnight])
    #expect(entries.map(\.hasPremiumAccess) == [true, false])
    #expect(entries.map { $0.todayData?.text } == ["Coffee", nil])
    #expect(entries.last?.todayData == nil)
  }

  @Test func showsTheDateOnlyWhenTheNoteIsMissingOrEmpty() {
    for text in [nil, "", "散歩"] {
      let day = TodayDoodleData(dateString: "2027-01-01", text: text, drawingData: Data([1]))
      #expect(day.lockScreenNote == (text == "散歩" ? text : nil))
    }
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
