import Combine
import CryptoKit
import SwiftData
import SwiftUI

private struct PhotoSources {
  let cache: PhotoThumbnailCache
  let names: PhotoThumbnail.Sources
  let retry: (PhotoThumbnail) -> Void
  let pending: Data?
  let preview: PhotoThumbnailCache.Preview?
}

private extension EnvironmentValues {
  @Entry var photoSources: PhotoSources?
}

extension EnvironmentValues {
  @Entry var showSavedPicture = ShowSavedPicture(reader: nil) { _ in }
}

/// Shows a drawing that was just saved. Equal for the same reader, so that views with it are not updated.
struct ShowSavedPicture: Equatable {
  let reader: Namespace.ID?
  let show: (Data?) -> Void

  func callAsFunction(_ data: Data?) { show(data) }

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.reader == rhs.reader }
}

struct PhotoSourcesReader: ViewModifier {
  var cache = PhotoThumbnailCache.shared
  @Environment(\.modelContext) private var context
  @Environment(\.cloudSyncManager) private var sync
  @Namespace private var reader
  @State private var sources = PhotoThumbnail.Sources()
  @State private var revision = 0
  @State private var pending: PhotoDrawing?
  @State private var preview: PhotoThumbnailCache.Preview?

  func body(content: Content) -> some View {
    content
      .environment(\.photoSources, PhotoSources(
        cache: cache, names: sources, retry: retry, pending: pending?.drawing, preview: preview
      ))
      .environment(\.showSavedPicture, ShowSavedPicture(reader: reader) { data in
        pending = data.flatMap(PhotoDrawing.init)
        revision += 1
      })
      .onReceive(PhotoThumbnail.drawingChanges(in: context.container)) { _ in revision += 1 }
      .onChange(of: sync.lastImportEnd) { revision += 1 }
      .task(id: revision) {
        let pixels = Int(DrawingThumbnailCache.maxSide)
        if let pending {
          let saved = try? await cache.prepareSaved(pending, in: context.container, pixels: pixels)
          guard !Task.isCancelled else { return }
          if let saved { sources[saved.key] = saved.source }
          preview = saved
          self.pending = nil
        }
        let updated = try? await cache.prepare(in: context.container, pixels: pixels) {
          if !Task.isCancelled { sources = $0 }
        }
        guard !Task.isCancelled else { return }
        sources = updated ?? [:]
        if let preview, sources[preview.key] != preview.source { self.preview = nil }
      }
  }

  private func retry(_ request: PhotoThumbnail) {
    let key = SHA256.hash(data: request.drawing)
    guard sources[key] == request.source else { return }
    sources.removeValue(forKey: key)
    revision += 1
  }
}

enum DoodlePicture {
  case lines
  case pending
  case photo(PhotoPicture)
}

struct DoodlePictureReader<Content: View>: View {
  let drawing: Data?
  let size: PhotoThumbnail.Size
  @ViewBuilder let content: (DoodlePicture) -> Content

  @Environment(\.photoSources) private var sources
  @Environment(\.modelContext) private var context
  @State private var loaded: PhotoThumbnail.Result?

  var body: some View {
    if let drawing, let sources, !sources.names.isEmpty,
       let request = PhotoThumbnail(drawing, sources: sources.names, size: size) {
      let picture = loaded?.picture(for: request) ?? sources.preview?.picture(for: request)
      content(picture.map(DoodlePicture.photo) ?? .lines)
        .task(id: request) {
          let picture = await sources.cache.picture(for: request, in: context.container)
          guard !Task.isCancelled else { return }
          loaded = picture.map { PhotoThumbnail.Result(request: request, picture: $0) }
          if picture == nil, size.isCalendar { sources.retry(request) }
        }
    } else if let drawing, sources?.pending == drawing {
      content(.pending)
    } else {
      content(.lines)
    }
  }
}

/// The lines on a kept photo, to lie over it.
struct PhotoLines: View {
  let mask: CGImage
  let color: Color

  var body: some View {
    // A template picture lets a change of color animate.
    Image(decorative: mask, scale: 1).resizable().interpolation(.high)
      .renderingMode(.template)
      .foregroundStyle(color.onPhoto)
  }
}

struct FinishedDoodle<Lines: View>: View {
  let drawing: Data?
  let side: CGFloat
  let size: PhotoThumbnail.Size
  /// The color of the lines on a photo.
  let color: Color
  var moving = false
  /// The color of the border around a photo.
  var tint: Color?
  @ViewBuilder let lines: Lines

  var body: some View {
    let bordered = size.isCalendar && borderColor != nil
    DoodlePictureReader(drawing: drawing, size: bordered ? .borderedCalendar(side: side) : size) { display in
      switch display {
      case .photo(let picture): photo(picture)
      case .pending: Color.clear.frame(width: side, height: side)
      case .lines: fallback
      }
    }
  }

  private var borderColor: Color? { moving ? .appAccent : tint }

  private func photo(_ picture: PhotoPicture) -> some View {
    let border = size.isCalendar ? picture.calendarBorder : .card
    let inset = borderColor == nil ? 0 : border?.inset ?? 0
    let photo = Image(picture.photo, scale: 1, label: Text("Doodle on a photo")).resizable()
      .overlay { PhotoLines(mask: picture.lines, color: color) }
    return Group {
      if size.isCalendar {
        photo
      } else {
        photo.clipShape(RoundedRectangle(cornerRadius: PhotoBorder.card.photoRadius))
      }
    }
    .padding(inset)
    .frame(width: side, height: side)
    .overlay {
      if let border {
        RoundedRectangle(cornerRadius: border.radius, style: size.isCalendar ? .circular : .continuous)
          .strokeBorder(borderColor ?? .clear, lineWidth: border.width)
      }
    }
    .transition(.identity)
  }

  private var fallback: some View {
    lines
      .id(drawing)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Doodle")
  }
}
