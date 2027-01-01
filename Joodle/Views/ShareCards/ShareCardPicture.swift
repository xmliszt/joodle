//
//  ShareCardPicture.swift
//  Joodle
//

import SwiftData
import SwiftUI

/// What a share card shows for a drawing whose kept photo is on the device.
enum ShareCardPicture {
  /// The photo with the outline of its lines, and the lines.
  case finished(PhotoPicture)
  /// The photo alone, for a video that draws the lines itself.
  case replay(photo: CGImage)
}

/// The pictures of a card by drawing. A drawing that is missing here shows its lines.
typealias ShareCardPictures = [Data: ShareCardPicture]

extension EnvironmentValues {
  @Entry var shareCardPictures: ShareCardPictures = [:]
}

extension ShareCardPicture {
  /// Render every drawing whose kept photo is in `container`, as `style` shows it.
  @concurrent
  static func load(
    _ drawings: [Data], for style: ShareCardStyle, in container: ModelContainer
  ) async -> ShareCardPictures {
    var pictures = ShareCardPictures()
    let context = ModelContext(container)
    for drawing in drawings where !Task.isCancelled {
      pictures[drawing] = autoreleasepool {
        guard let doodle = PhotoDrawing(drawing),
              let jpeg = try? DoodlePhoto.resolve(drawing, in: context)?.imageData else { return nil }
        let pixels = style.drawingPixels
        if style.isVideoStyle {
          return doodle.render(jpeg: jpeg, pixels: pixels, cornerRadius: 0, outlining: nil).map { .replay(photo: $0) }
        }
        return doodle.picture(jpeg: jpeg, pixels: pixels, lineWidth: style.photoLineWidth).map { .finished($0) }
      }
    }
    return pictures
  }
}

struct ShareCardPreviews {
  var finished = ShareCardPreview()
  var replay = ShareCardPreview()

  func selection(for style: ShareCardStyle, scope: ShareCardScope) -> (preview: ShareCardPreview, style: ShareCardStyle) {
    style.isVideoStyle ? (replay, .animatedMinimalVideo) : (finished, scope.pictureStyle)
  }
}

struct ShareCardPreview {
  struct Request: Equatable {
    var drawings: [Data]
    let style: ShareCardStyle
    let importedAt: Date?
    var grid: [[Doodle]] = []

    @MainActor
    func load(
      in container: ModelContainer, prioritizing selected: [Data]? = nil, show: (ShareCardPreview) -> Void
    ) async {
      var ready = Request(drawings: [], style: style, importedAt: importedAt)
      var pictures = ShareCardPictures()
      let first = selected ?? drawings
      let visible = Set(first)
      let alternatives = grid.flatMap { $0.map(\.drawingData) }.filter { !visible.contains($0) }
      for batch in alternatives.isEmpty ? [first] : [first, alternatives] {
        let loaded = await ShareCardPicture.load(batch, for: style, in: container)
        guard !Task.isCancelled else { return }
        ready.drawings += batch
        pictures.merge(loaded) { first, _ in first }
        show(ShareCardPreview(request: ready, pictures: pictures))
      }
    }

    func covers(_ selection: Request) -> Bool {
      style == selection.style && importedAt == selection.importedAt &&
        Set(selection.drawings).isSubset(of: drawings)
    }
  }

  var request: Request?
  var pictures: ShareCardPictures = [:]

  /// Ignore taps while a picture is loading or the displayed drawings have changed.
  func share(
    displayed: Request, current: Request, selected: [Data]? = nil, using export: (ShareCardPictures) -> Void
  ) {
    guard displayed.drawings == current.drawings, displayed.grid == current.grid else { return }
    let choice = Request(drawings: selected ?? current.drawings, style: current.style, importedAt: current.importedAt)
    if request?.covers(choice) == true {
      let selectedDrawings = Set(choice.drawings)
      export(pictures.filter { selectedDrawings.contains($0.key) })
    } else if !choice.drawings.contains(where: { PhotoDrawing($0) != nil }) {
      export([:])
    }
  }
}

/// Keeps the pictures of a card's days loaded, also when a photo arrives while the card is open.
struct ShareCardPictureLoader: ViewModifier {
  let request: ShareCardPreview.Request
  @Binding var preview: ShareCardPreview
  var selection: (() -> [Data])? = nil

  @Environment(\.modelContext) private var context

  func body(content: Content) -> some View {
    content.task(id: request) {
      await request.load(in: context.container, prioritizing: selection?()) { preview = $0 }
    }
  }
}

/// The border that shows a day's mood around its picture, in card units.
/// A card unit is 0.295 pt in the preview on a 402 pt wide iPhone.
struct ShareCardMoodBorder {
  let width: CGFloat
  let gap: CGFloat = 3.4
  let cornerRadius: CGFloat

  static let day = ShareCardMoodBorder(width: 13.6, cornerRadius: 80)
  static let cell = ShareCardMoodBorder(width: 6.8, cornerRadius: 16)
}
