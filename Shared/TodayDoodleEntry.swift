import SwiftUI
import WidgetKit

struct TodayDoodleEntry: TimelineEntry, PremiumWidgetEntry {
  var date: Date
  let todayData: TodayDoodleData?
  var hasPremiumAccess: Bool

  /// Switch days even if WidgetKit delays the next refresh.
  static func timeline(
    now: Date, status: WidgetSubscriptionStatus, dataForDate: (Date) -> TodayDoodleData?
  ) -> [TodayDoodleEntry] {
    func entries(from date: Date) -> [TodayDoodleEntry] {
      let data = status.allowsAccess(at: date) ? dataForDate(date) : nil
      return status.timeline(startingWith: TodayDoodleEntry(date: date, todayData: data, hasPremiumAccess: true))
    }
    let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
    return entries(from: now).filter { $0.date < midnight } + entries(from: midnight)
  }
}

struct TodayDoodleData {
  /// The timezone-agnostic date string in "yyyy-MM-dd" format
  let dateString: String
  let text: String?
  let drawingData: Data?
}

extension WidgetFamily {
  var isLockScreenDoodle: Bool { self == .accessoryCircular || self == .accessoryRectangular }

  func showsSampleDoodle(isPreview: Bool) -> Bool {
    isPreview && isLockScreenDoodle
  }
}

extension WidgetPicture {
  static func showsLockScreenPhoto(dimmed: Bool, redactions: RedactionReasons) -> Bool {
    !dimmed && !redactions.contains(.privacy)
  }
}
