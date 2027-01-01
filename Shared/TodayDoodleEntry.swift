import SwiftUI
import WidgetKit

struct TodayDoodleEntry: TimelineEntry, PremiumWidgetEntry {
  var date: Date
  let todayData: TodayDoodleData?
  var hasPremiumAccess: Bool

  /// Clear the previous day even if WidgetKit delays the next refresh.
  static func timeline(now: Date, todayData: TodayDoodleData?, status: WidgetSubscriptionStatus) -> [TodayDoodleEntry] {
    let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
    let today = TodayDoodleEntry(date: now, todayData: todayData, hasPremiumAccess: true)
    let tomorrow = TodayDoodleEntry(date: midnight, todayData: nil, hasPremiumAccess: true)
    return status.timeline(startingWith: today).filter { $0.date < midnight } + status.timeline(startingWith: tomorrow)
  }
}

struct TodayDoodleData {
  /// The timezone-agnostic date string in "yyyy-MM-dd" format
  let dateString: String
  let text: String?
  let drawingData: Data?

  var lockScreenNote: String? {
    text?.isEmpty == true ? nil : text
  }
}

extension WidgetFamily {
  var isLockScreenDoodle: Bool {
    self == .accessoryCircular || self == .accessoryRectangular
  }

  func showsSampleDoodle(isPreview: Bool) -> Bool {
    isPreview && isLockScreenDoodle
  }
}

extension WidgetPicture {
  static func showsLockScreenPhoto(dimmed: Bool, redactions: RedactionReasons) -> Bool {
    !dimmed && !redactions.contains(.privacy)
  }
}
