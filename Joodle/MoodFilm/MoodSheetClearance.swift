import SwiftUI

extension EnvironmentValues {
  /// Where the open mood sheet comes to rest in the window, `nil` while it is closed.
  @Entry var moodSheetFrame: CGRect? = nil
}

/// Moves the calendar up while the mood sheet is open, as far as the sheet covers the selected day.
struct MoodSheetClearance: ViewModifier {
  nonisolated static let gap: CGFloat = 8

  /// Return the middle of the selected day in the calendar. Only called while the sheet is open.
  let dayCenter: () -> CGPoint?

  @Environment(\.moodSheetFrame) private var sheet

  func body(content: Content) -> some View {
    let dayCenter = sheet == nil ? nil : dayCenter()
    content.visualEffect { [sheet] content, proxy in
      guard let dayCenter, let sheet else { return content.offset(y: 0) }
      let calendar = proxy.frame(in: .global)
      return content.offset(
        y: -Self.lift(
          of: CGPoint(x: calendar.minX + dayCenter.x, y: calendar.minY + dayCenter.y), above: sheet,
          panelBottom: proxy.bounds(of: .scrollView).map { calendar.minY + $0.maxY } ?? .infinity))
    }
  }

  /// Return how far the raised square around a day has to move up to be clear of the sheet.
  /// A day scrolled below the calendar's panel stays there.
  nonisolated static func lift(of dayCenter: CGPoint, above sheet: CGRect, panelBottom: CGFloat) -> CGFloat {
    let reach = DayRise.side / 2
    guard dayCenter.y - reach < panelBottom else { return 0 }
    guard dayCenter.x + reach > sheet.minX, dayCenter.x - reach < sheet.maxX else { return 0 }
    return max(0, dayCenter.y + reach + gap - sheet.minY)
  }
}
