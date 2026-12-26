import SwiftData
import SwiftUI

private struct OnMoodsChange: ViewModifier {
  let action: () -> Void
  @Query private var records: [DayMood]

  func body(content: Content) -> some View {
    content.onChange(of: DayMood.moodsByDate(records)) { action() }
  }
}

extension View {
  /// Run an action when any day's mood changes, whether it was picked here,
  /// restored from a backup or synced from another device.
  func onMoodsChange(perform action: @escaping () -> Void) -> some View {
    modifier(OnMoodsChange(action: action))
  }
}
