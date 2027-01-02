import Foundation
import Testing
@testable import Joodle

@MainActor
struct SoundPreferencesTests {
  @Test func soundsPersistIndependentlyOfHapticsAndResetToTheDefault() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = UserPreferences(defaults: defaults)
    #expect(preferences.enableSounds)
    preferences.enableSounds = false
    let restored = UserPreferences(defaults: defaults)
    #expect(!restored.enableSounds)
    #expect(restored.enableHaptic)
    restored.enableHaptic = false
    restored.enableSounds = true
    #expect(!UserPreferences(defaults: defaults).enableHaptic)
    restored.enableSounds = false
    restored.resetToDefaults()
    #expect(restored.enableSounds)
    #expect(UserPreferences(defaults: defaults).enableSounds)
  }
}
