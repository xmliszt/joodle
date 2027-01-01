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

  var hasText: Bool {
    text != nil && !text!.isEmpty
  }

  var hasDrawing: Bool {
    drawingData != nil && !drawingData!.isEmpty
  }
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

struct RectangularTodayDoodleView<Picture: View>: View {
  let day: TodayDoodleData
  let date: String
  @ViewBuilder let picture: (Data) -> Picture

  var body: some View {
    GeometryReader { geometry in
      let side: CGFloat = day.drawingData.flatMap(PhotoLink.read)?.role == .kept ? 50 : 43
      let inset = (geometry.size.height - side) / 2
      let spacing: CGFloat = 8
      let textWidth = geometry.size.width - 2 * inset - spacing - side
      HStack(spacing: spacing) {
        if day.hasDrawing, let drawing = day.drawingData {
          picture(drawing)
            .frame(width: side, height: side)
        }
        if day.hasText, let note = day.text {
          Text(note)
            .lineLimit(3)
            .privacySensitive()
        } else {
          let font = UIFont.appFont(ofSize: 12, weight: .medium)
          let minimumScale: CGFloat = 0.8
          let width = (date as NSString).size(withAttributes: [.font: font]).width
          Text(date)
            .font(Font(font))
            .foregroundStyle(.secondary)
            .lineLimit(width * minimumScale <= textWidth ? 1 : 2)
            .minimumScaleFactor(minimumScale)
            .multilineTextAlignment(.center)
        }
      }
      .font(.appFootnote(weight: .medium))
      .padding(.horizontal, inset)
      .frame(width: geometry.size.width, height: geometry.size.height)
    }
  }
}
