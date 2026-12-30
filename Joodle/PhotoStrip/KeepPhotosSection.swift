import SwiftUI

struct KeepPhotosSection: View {
  @Environment(\.canvasPhotos) private var photos
  @Environment(\.userPreferences) private var preferences
  @State private var confirmDeletion = false
  @State private var failed = false

  var body: some View {
    Section {
      Toggle("Keep photos", isOn: Binding(
        get: { preferences.keepPhotos },
        set: { enabled in
          if !enabled, preferences.isCloudSyncEnabled || photos.hasTracingPhotos {
            confirmDeletion = true
          } else {
            preferences.keepPhotos = enabled
          }
        }))
        .tint(.appAccent)
        .alert("Delete traced photos?", isPresented: $confirmDeletion) {
          Button("Cancel", role: .cancel) {}
          Button("Delete", role: .destructive) {
            do {
              try photos.deleteTracingPhotos()
              preferences.keepPhotos = false
            } catch {
              failed = true
            }
          }
        } message: {
          Text("Your doodles stay as they are.")
        }
        .alert("Couldn’t delete traced photos. Try again.", isPresented: $failed) {
          Button("OK", role: .cancel) {}
        }
    } header: {
      Text("Photos in Doodles")
    }
  }
}
