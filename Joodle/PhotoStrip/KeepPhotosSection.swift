import SwiftData
import SwiftUI

@MainActor
struct PhotoRetentionChange {
  var confirmDeletion = false
  var restartRequired = false
  var failed = false

  mutating func request(
    _ enabled: Bool, preferences: UserPreferences, syncChangePending: Bool = false,
    needsConfirmation: () throws -> Bool
  ) {
    restartRequired = !enabled && syncChangePending
    guard !restartRequired else { return }
    do {
      confirmDeletion = try !enabled && needsConfirmation()
      if !confirmDeletion { preferences.keepPhotos = enabled }
    } catch {
      failed = true
    }
  }

  mutating func delete(preferences: UserPreferences, syncChangePending: Bool = false, remove: () throws -> Void) {
    restartRequired = syncChangePending
    guard !restartRequired else { return }
    do {
      try remove()
      preferences.keepPhotos = false
    } catch {
      failed = true
    }
  }
}

struct KeepPhotosSection: View {
  @Environment(\.modelContext) private var modelContext
  private var traces: TracedPhotoDeletion { ModelContainerManager.shared.tracedPhotos }
  private var syncChangePending: Bool { ModelContainerManager.shared.needsRestartForSyncChange }
  @Environment(\.userPreferences) private var preferences
  @State private var change = PhotoRetentionChange()
  @State private var deleting = false

  var body: some View {
    Section {
      Toggle("Keep photos", isOn: Binding(
        get: { preferences.keepPhotos },
        set: { enabled in
          change.request(enabled, preferences: preferences, syncChangePending: syncChangePending) {
            try traces.needsConfirmation(in: modelContext)
          }
        }))
        .tint(.appAccent)
        .disabled(deleting)
        .alert("Delete traced photos?", isPresented: $change.confirmDeletion) {
          Button("Cancel", role: .cancel) {}
          Button("Delete", role: .destructive) {
            guard !syncChangePending else {
              change.restartRequired = true
              return
            }
            deleting = true
            let deletion = Task { try await traces.deleteAll(in: modelContext.container)?.value }
            Task {
              let result = await deletion.result
              change.delete(preferences: preferences) { _ = try result.get() }
              deleting = false
            }
          }
        } message: {
          Text("Your doodles stay as they are.")
        }
        .alert("Restart Required", isPresented: $change.restartRequired) {
          Button("OK", role: .cancel) {}
        } message: {
          Text("Restart Joodle to finish changing iCloud Sync, then try again.")
        }
        .alert("Couldn’t delete traced photos. Try again.", isPresented: $change.failed) {
          Button("OK", role: .cancel) {}
        }
    } header: {
      Text("Photos in Doodles")
    }
  }
}
