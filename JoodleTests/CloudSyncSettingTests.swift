//
//  CloudSyncSettingTests.swift
//  JoodleTests
//

import Foundation
import Testing

@testable import Joodle

struct CloudSyncSettingTests {
  enum LastVisit {
    case none, savedOffBy2_14, turnedOff, paused, turnedOffAfterAPause
  }

  /// Return whether sync is on after the next launch, with this value shared by
  /// the person's devices.
  private func isOnAfterLaunch(_ lastVisit: LastVisit, sharedValue: Bool) throws -> Bool {
    let suite = "CloudSyncSettingTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    switch lastVisit {
    case .none: break
    case .savedOffBy2_14: defaults.set(false, forKey: "is_cloud_sync_enabled")
    case .turnedOff: UserPreferences(defaults: defaults).turnOffCloudSync()
    case .paused: UserPreferences(defaults: defaults).pauseCloudSync()
    case .turnedOffAfterAPause:
      UserPreferences(defaults: defaults).pauseCloudSync()
      UserPreferences(defaults: defaults).turnOffCloudSync()
    }
    UserPreferences(defaults: defaults).resumeCloudSync(sharedValue: sharedValue)
    return UserPreferences(defaults: defaults).isCloudSyncEnabled
  }

  @Test(arguments: [LastVisit.savedOffBy2_14, .turnedOff, .turnedOffAfterAPause])
  func syncStaysOffWhenAnotherDeviceHasItOn(lastVisit: LastVisit) throws {
    #expect(try !isOnAfterLaunch(lastVisit, sharedValue: true))
  }

  @Test(arguments: [true, false])
  func pausedSyncFollowsTheSharedValue(sharedValue: Bool) throws {
    #expect(try isOnAfterLaunch(.paused, sharedValue: sharedValue) == sharedValue)
  }

  @Test func aReinstallStartsWithSyncOn() throws {
    #expect(try isOnAfterLaunch(.none, sharedValue: true))
  }
}
