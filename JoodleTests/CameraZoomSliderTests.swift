import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct CameraZoomSliderTests {
  @Observable final class Photo { var zoom: CGFloat = 1 }

  @Test func aChangeFromRestLeavesATrailThatFadesAfterTheLastChange() async throws {
    let photo = Photo()
    let moved = try HostedView(ruler { photo.zoom }, size: size)
    let fresh = try HostedView(ruler { 2 }, size: size)
    defer { moved.close(); fresh.close() }
    try await Task.sleep(for: .milliseconds(1200))
    photo.zoom = 2
    try await Task.sleep(for: .milliseconds(50))
    #expect(try difference(moved, fresh) > 0)
    for zoom in [1.4, 2] {
      photo.zoom = zoom
      try await Task.sleep(for: .milliseconds(50))
    }
    try await Task.sleep(for: .milliseconds(1500))
    #expect(try difference(moved, fresh) == 0)
  }

  @Test func aTrailFadesWhileTheZoomKeepsChanging() async throws {
    let photo = Photo()
    let moved = try HostedView(ruler { photo.zoom }, size: size)
    let fresh = try HostedView(ruler { 2 }, size: size)
    defer { moved.close(); fresh.close() }
    photo.zoom = 2
    let end = ContinuousClock.now + .milliseconds(800)
    while ContinuousClock.now < end {
      photo.zoom = photo.zoom == 2 ? 2.0001 : 2
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(try difference(moved, fresh) == 0)
  }

  @Test func theRulerStopsReadingTheZoomOnceItsTrailHasFaded() async throws {
    let photo = Photo()
    var reads = 0
    let host = try HostedView(ruler { reads += 1; return photo.zoom }, size: size)
    defer { host.close() }
    photo.zoom = 2
    try await Task.sleep(for: .milliseconds(1500))
    let rested = reads
    try await Task.sleep(for: .milliseconds(300))
    #expect(reads == rested)
  }

  private let size = CGSize(width: 120, height: 400)

  private func ruler(_ zoom: @escaping () -> CGFloat) -> some View {
    CameraZoomSlider(zoomFactor: zoom, range: 0.5...10, keyFactors: [0.5, 1, 2], edge: .trailing, onChange: { _ in })
  }

  /// Return how many pixels of the ticks below the label clearly differ.
  private func difference(_ first: HostedView, _ second: HostedView) throws -> Int {
    let top = CameraZoomSlider.tabHeight / 2 + 20
    let area = CGRect(x: 0, y: top, width: size.width, height: CameraZoomSlider.tabHeight - top)
    let pairs = zip(try first.image().brightness(in: area), try second.image().brightness(in: area))
    return pairs.filter { abs(Int($0) - Int($1)) > 8 }.count
  }
}
