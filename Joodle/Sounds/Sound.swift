import SwiftUI

@MainActor
enum Sound {
  private static let player = SoundPlayer()
  private static var screens: Set<UUID> = []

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
