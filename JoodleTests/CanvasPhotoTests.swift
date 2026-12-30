import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct CanvasPhotoTests {
  let position = PhotoPosition(zoom: 2, rotation: .degrees(22), offset: CGSize(width: 1, height: 4))

  private func result(
    _ stop: PhotoStop, lines: Bool = true, enabled: Bool = true, existing: CanvasPhoto? = nil,
    replacement: UIImage? = nil
  ) -> CanvasPhoto? {
    CanvasPhoto.result(hasLines: lines, image: replacement ?? existing?.image ?? UIImage(),
                       position: position, stop: stop, ink: .white,
                       enabled: enabled, existing: existing)
  }

  @Test func neverKeepsAnEmptyDrawing() {
    for stop in PhotoStop.allCases { #expect(result(stop, lines: false) == nil) }
  }

  @Test func savesOnlyThePulledPhotoInColorAndRecallsBothGuidesAsPaper() throws {
    for stop in [PhotoStop.paper, .tracing] {
      let guide = try #require(result(stop))
      #expect(guide.stop == .paper)
      #expect(guide.position == position)
    }
    let kept = try #require(result(.kept))
    guard case .kept(.white) = kept.role else { Issue.record("Missing white ink"); return }
    #expect(kept.position == position)
  }

  @Test func disabledAllowsOnlyExistingFinishedPhotos() {
    #expect(result(.tracing, enabled: false) == nil)
    #expect(result(.kept, enabled: false) == nil)
    #expect(result(.kept, enabled: false, existing: result(.kept))?.stop == .kept)
    let kept = result(.kept)
    #expect(result(.tracing, enabled: false, existing: kept, replacement: UIImage())?.image === kept?.image)
    #expect(result(.kept, enabled: false, existing: kept, replacement: UIImage())?.image === kept?.image)
    let moved = PhotoPosition(zoom: 1, rotation: .zero, offset: .zero)
    #expect(CanvasPhoto.result(hasLines: true, image: kept?.image, position: moved, stop: .kept,
                               ink: .white, enabled: false, existing: kept)?.position == moved)
    #expect(result(.tracing, lines: false, enabled: false, existing: kept, replacement: UIImage()) == nil)
    #expect(result(.tracing, enabled: false, existing: kept) == kept)
    #expect(CanvasPhoto.result(hasLines: true, image: nil, position: position, stop: .paper,
                               ink: .black, enabled: false, existing: kept) == kept)
    #expect(CanvasPhoto.result(hasLines: true, image: nil, position: position, stop: .paper,
                               ink: .black, enabled: true, existing: kept) == kept)
    #expect(result(.kept, enabled: false, existing: result(.tracing)) == nil)
    #expect(result(.tracing, enabled: false, existing: result(.paper)) == nil)
  }
}
