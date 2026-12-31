import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct PhotoPrintTests {
  private static let turned = PhotoPosition(zoom: 1, rotation: .degrees(30), offset: .zero)
  private static let moved = PhotoPosition(zoom: 2, rotation: .degrees(-10), offset: CGSize(width: 60, height: -30))
  private static let besideFold = PhotoStripLayout(edge: .leading, size: .shortest)

  @Test(arguments: [
    (.tracing, PhotoStripLayout(), turned), (.kept, PhotoStripLayout(), moved),
    (.tracing, besideFold, moved), (.kept, besideFold, turned),
  ] as [(PhotoStop, PhotoStripLayout, PhotoPosition)])
  func thePrintShowsTheCanvasWithoutLinesWithLinesAndAfterErasingThem(
    stop: PhotoStop, layout: PhotoStripLayout, position: PhotoPosition
  ) async throws {
    let scene = Scene(stop: stop, layout: layout, position: position)
    let host = try HostedView(SceneView(scene: scene), size: SceneView.size)
    defer { host.close() }
    try await scene.settle()
    try expectPrint(in: host, of: scene)
    scene.lines = [Self.line]
    try await scene.settle()
    let drawn = try expectPrint(in: host, of: scene)
    #expect(drawn[Self.onLine] == [0, 0, 255])
    scene.lines = []
    try await scene.settle()
    let erased = try expectPrint(in: host, of: scene)
    #expect(erased[Self.onLine] != [0, 0, 255])
    // Beside the line the kept print has the white edge, and the other print its thicker line.
    let change = Int(drawn[Self.besideLine][0]) - Int(erased[Self.besideLine][0])
    #expect(stop == .kept ? change > 40 : change < -40)
  }

  @Test(arguments: [PhotoStop.tracing, .kept])
  func thePrintFollowsThePhotoWhileItIsMoved(stop: PhotoStop) async throws {
    let scene = Scene(stop: stop, layout: .init(), position: Self.turned)
    let host = try HostedView(SceneView(scene: scene), size: SceneView.size)
    defer { host.close() }
    try await scene.settle()
    scene.strip.adjustmentChanged(true)
    scene.position = Self.moved
    try await scene.settle()
    #expect(scene.strip.cache.faces == nil)
    try expectPrint(in: host, of: scene)
  }

  @Test(arguments: [false, true])
  func aPhotoShowsBeforeItsSmallCopyIsReady(replacesAnother: Bool) async throws {
    let scene = Scene(stop: .kept, layout: .init(), position: Self.turned)
    if replacesAnother {
      scene.strip.cache.prepare(input(image: Scene.photo(blue: 0)))
      while scene.strip.cache.preparing { await Task.yield() }
    }
    let host = try HostedView(
      PhotoPrint(strip: scene.strip, photo: scene.photo, placement: scene.placement)
        .frame(width: 108, height: 224, alignment: .bottom),
      size: CGSize(width: 108, height: 224))
    defer { host.close() }
    #expect(try host.image().pixel(atX: 54, y: 224 - 97)[2] > 90)
  }

  @Test func thePrintsAreReadyBeforeTheFacesOfThePage() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(image: Scene.photo(blue: 100), scale: 8))
    while cache.miniature == nil { await Task.yield() }
    #expect(cache.preparing && cache.faces == nil)
  }

  @Test func aRemovedPhotoDoesNotComeBackWithPrintsThatWereOnTheirWay() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(image: Scene.photo(blue: 100)))
    // The pictures finish while the main thread is busy.
    Thread.sleep(forTimeInterval: 0.3)
    cache.prepare(nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(cache.miniature == nil)
  }

  @Test(arguments: [(pixels: 600, zoom: 1, side: 100), (600, 2, 200), (150, 2, 150)])
  func theSmallCopyHasThePixelsThatThePrintShows(pixels: CGFloat, zoom: CGFloat, side: CGFloat) throws {
    let photo = Scene.photo(blue: 100, side: pixels)
    let copy = try #require(input(image: photo, zoom: zoom).miniature()?.photo)
    #expect(copy.size.width == side)
  }

  @Test func onlyTheLinesOnTheKeptPrintHaveAnOutline() throws {
    let miniature = try #require(input(image: Scene.photo(blue: 100), scale: 10).miniature())
    func alpha(_ image: CGImage) throws -> UInt8 {
      try image.pixel(atX: image.width / 2, y: Int(CGFloat(image.height) * (171 + 3.6) / 342))[3]
    }
    #expect(try alpha(miniature.sketch) == 0)
    #expect(try alpha(miniature.kept) > 200)
  }

  @Test(arguments: [PhotoStripSize.large, .regular, .short, .shortest])
  func theSmallPrintHasAirAroundIt(size: PhotoStripSize) {
    let frame = size.sketchFrame
    #expect(size.pitch - frame.maxY == 5)
    #expect(frame.minX >= 4 && frame.minY >= 4)
    #expect((frame.minX + frame.minY - size.cut) / sqrt(2) >= 4)
    // The grip lines are 30 pt wide around x 75 beside the print, and up to 19.95 pt high below it.
    #expect(size.tight ? 60 - frame.maxX >= 4 : frame.minY - 19.95 >= 4)
  }

  private static let line = Path { $0.addLines([CGPoint(x: 60, y: 171), CGPoint(x: 282, y: 171)]) }
  private static let points = [-120, -60, 0, 60, 120].flatMap { y in
    [-120, -60, 0, 60, 120].map { CGPoint(x: $0, y: y) }
  }
  private static let onLine = 12
  private static let besideLine = 25

  private func input(image: UIImage, zoom: CGFloat = 1, scale: CGFloat = 1) -> PhotoFaces.Input {
    .init(image: image, position: .init(zoom: zoom, rotation: .zero, offset: .zero), lines: [Self.line], dots: [false],
          paper: .white, accent: .red, photoAccent: .blue, scale: scale)
  }

  /// Compare the print with the canvas at the same places, and return the colors on the print.
  @discardableResult
  private func expectPrint(
    in host: HostedView, of scene: Scene, sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> [[UInt8]] {
    let image = try host.image(scale: 3)
    let size = scene.strip.layout.size
    let side = scene.strip.settled == .kept ? size.printSide : size.sketchSide
    let center = scene.strip.settled == .kept
      ? CGPoint(x: 54, y: 224 - (size.tight ? 26 : 47) - side / 2)
      : CGPoint(x: size.sketchFrame.midX, y: 224 - size.sketchFrame.midY)
    let turn = CGAffineTransform(rotationAngle: -scene.strip.layout.angle.radians)
    func print(at point: CGPoint) throws -> [UInt8] {
      let place = point.applying(turn)
      return Array(try image.pixel(
        atX: Int((center.x + place.x * side / 342) * 3), y: Int((342 + center.y + place.y * side / 342) * 3)).prefix(3))
    }
    let colors = try Self.points.map { point in
      let canvas = try image.pixel(atX: Int((point.x + 171) * 3), y: Int((point.y + 171) * 3)).prefix(3)
      let print = try print(at: point)
      #expect(zip(canvas, print).allSatisfy { abs(Int($0) - Int($1)) <= 8 },
              "\(point): \(Array(canvas)) on the canvas, \(print) on the print", sourceLocation: sourceLocation)
      return print
    }
    return colors + [try print(at: CGPoint(x: 0, y: scene.strip.settled == .kept ? 2.9 : 3.56))]
  }
}

@MainActor @Observable
private final class Scene {
  let strip = PhotoStrip()
  let placement = BackdropPlacement()
  let photo = photo(blue: 100)
  var lines: [Path] = []

  var position: PhotoPosition {
    get { .init(zoom: placement.zoom, rotation: placement.rotation, offset: placement.offset) }
    set { (placement.zoom, placement.rotation, placement.offset) = (newValue.zoom, newValue.rotation, newValue.offset) }
  }

  init(stop: PhotoStop, layout: PhotoStripLayout, position: PhotoPosition) {
    strip.install(stop: stop, layout: layout, reduced: false, animated: false)
    self.position = position
  }

  func settle() async throws {
    try await Task.sleep(for: .milliseconds(300))
    while strip.cache.preparing { await Task.yield() }
    try await Task.sleep(for: .milliseconds(50))
  }

  /// Red grows to the right and green to the bottom, so a wrong place, size or turn changes the color.
  static func photo(blue: CGFloat, side: CGFloat = 600) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
      for vertical in [false, true] {
        renderer.cgContext.setBlendMode(vertical ? .plusLighter : .normal)
        let gradient = CGGradient(
          colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
          colors: [
            UIColor(red: 0, green: 0, blue: vertical ? 0 : blue / 255, alpha: 1).cgColor,
            UIColor(red: vertical ? 0 : 1, green: vertical ? 1 : 0, blue: vertical ? 0 : blue / 255, alpha: 1).cgColor,
          ] as CFArray, locations: nil)!
        renderer.cgContext.drawLinearGradient(
          gradient, start: .zero, end: CGPoint(x: vertical ? 0 : side, y: vertical ? side : 0), options: [])
      }
    }
  }
}

/// The canvas with the print of its strip below it.
private struct SceneView: View {
  static let size = CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE + 224)
  let scene: Scene

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SharedCanvasView(
        paths: .constant(scene.lines), pathMetadata: .constant(scene.lines.map { _ in PathMetadata(isDot: false) }),
        currentPath: .constant(Path()), currentPathIsDot: .constant(false), isDrawing: .constant(false),
        strokeColor: Color(uiColor: .blue), backdropImage: scene.photo, photoStrip: scene.strip,
        backdropZoom: scene.placement.zoom, backdropOffset: scene.placement.offset,
        backdropRotation: scene.placement.rotation, onCommitStroke: {}, trailingHeader: { EmptyView() })
        .frame(width: CANVAS_SIZE, height: CANVAS_SIZE)
      PhotoPrint(strip: scene.strip, photo: scene.photo, placement: scene.placement)
        .frame(width: 108, height: 224, alignment: .bottom)
    }
  }
}
