import SwiftUI

@MainActor
enum Sound {
  private static let player = SoundPlayer()
  private static var screens: Set<UUID> = []

  private static let temporary = UUID()
  private static var release: Task<Void, Never>?

  static func preload() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      guard UserPreferences.shared.enableSounds else { return }
      player.preload()
    }
  }

  static func setEnabled(_ enabled: Bool) {
    if enabled {
      brief(.penDown)
    } else {
      release?.cancel()
      for id in screens { player.setScreen(id, active: false) }
      screens.removeAll()
      player.setScreen(temporary, active: false)
    }
  }

  static func brief(_ effect: SoundEffect) {
    guard UserPreferences.shared.enableSounds, UIApplication.shared.applicationState == .active else { return }
    release?.cancel()
    player.setScreen(temporary, active: true)
    player.play(effect)
    release = Task {
      await player.waitForScheduling()
      do { try await Task.sleep(for: SoundPlayer.tail) } catch { return }
      player.setScreen(temporary, active: false)
    }
  }

  static func screen(_ id: UUID, active: Bool) {
    if active {
      screens.insert(id)
    } else if screens.remove(id) == nil {
      return
    }
    player.setScreen(id, active: active)
  }

  static func play(_ effect: SoundEffect) {
    guard !screens.isEmpty else { return }
    player.play(effect)
  }

  static func tick(_ effect: SoundEffect) {
    guard !screens.isEmpty else { return }
    player.play(effect, tick: true)
  }

  static func move(_ motion: SoundMotion, speed: CGFloat) {
    guard !screens.isEmpty else { return }
    player.move(motion, speed: speed)
  }

  static func stop(_ motion: SoundMotion) {
    move(motion, speed: 0)
  }
}
