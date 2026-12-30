import SwiftUI

@MainActor
struct PhotoRetentionChange {
  var confirmDeletion = false
  var failed = false

  mutating func request(_ enabled: Bool, preferences: UserPreferences, hasTracingPhotos: Bool) {
    confirmDeletion = !enabled && (preferences.isCloudSyncEnabled || hasTracingPhotos)
    if !confirmDeletion { preferences.keepPhotos = enabled }
  }

  mutating func delete(preferences: UserPreferences, remove: () throws -> Void) {
    do {
      try remove()
      preferences.keepPhotos = false
    } catch {
      failed = true
    }
  }
}

struct KeepPhotosSection: View {
  @Environment(\.canvasPhotos) private var photos
  @Environment(\.userPreferences) private var preferences
  @State private var change = PhotoRetentionChange()

  var body: some View {
    Section {
      Toggle("Keep photos", isOn: Binding(
        get: { preferences.keepPhotos },
        set: { enabled in
          change.request(enabled, preferences: preferences, hasTracingPhotos: photos.hasTracingPhotos)
        }))
        .tint(.appAccent)
        .alert("Delete traced photos?", isPresented: $change.confirmDeletion) {
          Button("Cancel", role: .cancel) {}
          Button("Delete", role: .destructive) {
            change.delete(preferences: preferences, remove: photos.deleteTracingPhotos)
          }
        } message: {
          Text("Your doodles stay as they are.")
        }
        .alert("Couldn’t delete traced photos. Try again.", isPresented: $change.failed) {
          Button("OK", role: .cancel) {}
        }
    } header: {
      Text("Photos in Doodles")
    }
  }
}
