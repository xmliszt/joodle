//
//  MoodStore.swift
//  Joodle
//

import Foundation
import SwiftData

/// The store that holds the moods of an internal build, on this device only.
/// TestFlight syncs with the production CloudKit schema, which has no `DayMood`
/// record type, so moods stay out of the container that holds the journal.
@MainActor
@Observable
final class MoodStore {
  static let shared = MoodStore(container: deviceContainer)

  nonisolated static let deviceContainer = openContainer(
    ModelConfiguration(
      "DeviceMoods",
      schema: Schema([DayMood.self]),
      isStoredInMemoryOnly: false,
      groupContainer: .identifier("group.dev.liyuxuan.joodle"),
      cloudKitDatabase: .none
    )
  )

  private(set) var moodsByDate: [String: Mood] = [:]
  @ObservationIgnored private let container: ModelContainer

  init(container: ModelContainer) {
    self.container = container
    readMoods()
    NotificationCenter.default.addObserver(
      forName: ModelContext.didSave, object: nil, queue: .main
    ) { [weak self] notification in
      let saved = (notification.object as? ModelContext)?.container
      MainActor.assumeIsolated {
        guard let self, saved === self.container else { return }
        self.readMoods()
      }
    }
  }

  private func readMoods() {
    do {
      moodsByDate = DayMood.moodsByDate(try ModelContext(container).fetch(FetchDescriptor<DayMood>()))
    } catch {
      print("MoodStore: Failed to read moods - \(error)")
    }
  }

  /// Open the mood store. When it does not open, moods last until the app closes
  /// and the file is left as it is.
  nonisolated static func openContainer(_ configuration: ModelConfiguration) -> ModelContainer {
    let schema = Schema([DayMood.self])
    do {
      let container = try ModelContainer(for: schema, configurations: [configuration])
      _ = try ModelContext(container).fetch(FetchDescriptor<DayMood>())
      return container
    } catch {
      print("MoodStore: Failed to open, moods are temporary - \(error)")
      let temporary = ModelConfiguration(
        "TemporaryMoods", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
      )
      do {
        return try ModelContainer(for: schema, configurations: [temporary])
      } catch {
        fatalError("Could not create the temporary mood container: \(error)")
      }
    }
  }
}

extension ModelContainer {
  /// The container that holds the moods beside this one's entries: itself in tests
  /// and previews, the device's mood store in the app.
  var moodContainer: ModelContainer {
    schema.entitiesByName["DayMood"] != nil ? self : MoodStore.deviceContainer
  }
}

extension ModelContext {
  /// The context to read and save moods with, beside this one's entries.
  @MainActor var moodContext: ModelContext {
    let moodContainer = container.moodContainer
    return moodContainer === container ? self : moodContainer.mainContext
  }
}
