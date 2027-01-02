import SwiftUI

extension Sound {
  private static let preview = UUID()
  private static var endPreview: Task<Void, Never>?

  static func setEnabled(_ enabled: Bool) {
    endPreview?.cancel()
    screen(preview, active: enabled)
    if enabled {
      play(.penDown)
      endPreview = Task {
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        screen(preview, active: false)
      }
    }
  }
}

private struct SoundScreen: ViewModifier {
  @Environment(\.userPreferences) private var preferences
  @Environment(\.scenePhase) private var phase
  @State private var id = UUID()
  let visible: Bool

  func body(content: Content) -> some View {
    let active = visible && phase == .active && preferences.enableSounds
    content
      .onAppear { Sound.screen(id, active: active) }
      .onChange(of: active) { Sound.screen(id, active: active) }
      .onDisappear { Sound.screen(id, active: false) }
  }
}

extension View {
  func interactionSounds(visible: Bool = true) -> some View {
    modifier(SoundScreen(visible: visible))
  }
}
