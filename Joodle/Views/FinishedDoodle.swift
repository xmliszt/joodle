import Combine
import SwiftData
import SwiftUI

extension EnvironmentValues {
  @Entry var photoSources = PhotoThumbnail.Sources()
}

struct PhotoSourcesReader: ViewModifier {
  @Environment(\.modelContext) private var context
  @Environment(\.cloudSyncManager) private var sync
  @State private var sources = PhotoThumbnail.Sources()
  @State private var revision = 0

  func body(content: Content) -> some View {
    content
      .environment(\.photoSources, sources)
      .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in
        revision += 1
      }
      .onChange(of: sync.lastObservedImport) { revision += 1 }
      .task(id: revision) {
        let updated = try? await PhotoThumbnailCache.shared.prepare(
          in: context.container, pixels: Int(DrawingThumbnailCache.maxSide))
        if !Task.isCancelled { sources = updated ?? [:] }
      }
  }
}

struct FinishedDoodle<Lines: View>: View {
  let drawing: Data?
  let side: CGFloat
  let size: PhotoThumbnail.Size
  var moving = false
  @ViewBuilder let lines: Lines

  @Environment(\.photoSources) private var sources
  @Environment(\.modelContext) private var context
  @State private var loaded: PhotoThumbnail.Result?

  var body: some View {
    if let drawing, !sources.isEmpty, let request = PhotoThumbnail(drawing, sources: sources, size: size) {
      Group {
        if let image = loaded?.image(for: request) {
          Image(image, scale: 1, label: Text("Doodle on a photo"))
            .resizable()
            .frame(width: side, height: side)
            .overlay {
              if moving {
                RoundedRectangle(cornerRadius: 12)
                  .strokeBorder(.appAccent, lineWidth: 2)
                  .padding(-3)
              }
            }
            .transition(.identity)
        } else {
          fallback
        }
      }
      .task(id: request) {
        let image = await PhotoThumbnailCache.shared.image(for: request, in: context.container)
        if !Task.isCancelled {
          loaded = image.map { PhotoThumbnail.Result(request: request, image: $0) }
        }
      }
    } else {
      fallback
    }
  }

  private var fallback: some View {
    lines
      .id(drawing)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Doodle")
  }
}
