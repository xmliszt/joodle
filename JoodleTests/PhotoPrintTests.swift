import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct PhotoPrintTests {
  private static let turned = PhotoPosition(zoom: 1, rotation: .degrees(30), offset: .zero)
  private static let moved = PhotoPosition(zoom: 2, rotation: .degrees(-10), offset: CGSize(width: 60, height: -30))
  private static let besideFold = PhotoStripLayout(edge: .leading, pitch: 57)

  @Test(arguments: [
    (.tracing, PhotoStripLayout(), turned), (.kept, PhotoStripLayout(), moved),
    (.tracing, besideFold, moved), (.kept, besideFold, turned),
  ] as [(PhotoStop, PhotoStripLayout, PhotoPosition)])
  func thePrintShowsTheCanvasWithoutLinesWithLinesAndAfterErasingThem(
    stop: PhotoStop, layout: PhotoStripLayout, position: PhotoPosition
  ) async throws {
    let scene = PrintScene(stop: stop, layout: layout, position: position)
    let host = try HostedView(PrintSceneView(scene: scene), size: PrintSceneView.size)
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
    // Only the kept picture has the white edge beside the line.
    let change = Int(drawn[Self.besideLine][0]) - Int(erased[Self.besideLine][0])
    #expect(stop == .kept ? change > 40 : abs(change) < 8)
  }

  @Test func thePrintShowsTheLinesOfAReopenedDoodleBeforeTheCanvasDoes() async throws {
    let scene = PrintScene(stop: .kept, layout: .init(), position: Self.turned)
    let drawnMeanwhile = Path { $0.addLines([CGPoint(x: 60, y: 300), CGPoint(x: 282, y: 300)]) }
    scene.pendingLines = [Self.line]
    scene.lines = [drawnMeanwhile]
    let host = try HostedView(PrintSceneView(scene: scene), size: PrintSceneView.size)
    defer { host.close() }
    try await scene.settle()
    let image = try host.image(scale: 3)
    #expect(try image.pixel(atX: 171 * 3, y: 171 * 3)[1] > 90)
    #expect(try image.pixel(atX: 54 * 3, y: (342 + 54) * 3) == [0, 0, 255, 255])
    let print = try #require(scene.strip.cache.miniature?.kept)
    scene.pendingLines = nil
    scene.lines = [Self.line, drawnMeanwhile]
    try await scene.settle()
    #expect(scene.strip.cache.miniature?.kept === print)
  }

  @Test(arguments: [PhotoStop.tracing, .kept])
  func thePrintFollowsThePhotoWhileItIsMoved(stop: PhotoStop) async throws {
    let scene = PrintScene(stop: stop, layout: .init(), position: Self.turned)
    let host = try HostedView(PrintSceneView(scene: scene), size: PrintSceneView.size)
    defer { host.close() }
    try await scene.settle()
    scene.strip.adjustmentChanged(true)
    scene.position = Self.moved
    try await scene.settle()
    #expect(scene.strip.cache.faces == nil)
    try expectPrint(in: host, of: scene)
  }

  @Test(arguments: [false, true])
  func aPullMovesTheWholeStripAndNothingOnIt(reduced: Bool) async throws {
    let strip = PhotoStrip()
    strip.install(stop: .kept, layout: .init(), reduced: reduced, animated: false)
    let host = try HostedView(
      PhotoStripCard(strip: strip, photo: PrintScene.photo(blue: 100), placement: BackdropPlacement()),
      size: CGSize(width: 216, height: 290))
    defer { host.close() }
    /// Return the colors down the strip, starting at the first point from its outer end above the tab.
    func colors() throws -> [[UInt8]] {
      let image = try host.image(scale: 3), end = strip.exposed
      // The ring casts its shade on the first 25 pt.
      return try stride(from: CGFloat(33), to: end - 28, by: 6).map { up in
        Array(try image.pixel(atX: 80 * 3, y: Int((end - up) * 3)).prefix(3))
      }
    }
    let whole = try colors()
    #expect(whole.count == 26)
    // The picture ends at the tab, which is plain paper.
    let image = try host.image(scale: 3)
    let ends = try [27, 21].map { up in
      let color = try image.pixel(atX: 80 * 3, y: Int((strip.exposed - up) * 3)).prefix(3)
      return Int(color.max()!) - Int(color.min()!)
    }
    #expect(ends[0] > 25 && ends[1] < 12, "\(ends)")
    strip.drag(0)
    var shortest = whole.count
    for pulled in [-20, -54, -75, -108, -140, 9] as [CGFloat] {
      strip.drag(pulled)
      let shown = try colors()
      shortest = min(shortest, shown.count)
      for (place, pair) in zip(whole, shown).enumerated() {
        #expect(zip(pair.0, pair.1).allSatisfy { abs(Int($0) - Int($1)) <= 8 }, "\(pulled), \(place): \(pair)")
      }
    }
    #expect(shortest < 6)
    strip.reset()
  }

  @Test(arguments: [false, true])
  func aPhotoShowsBeforeItsSmallCopyIsReady(replacesAnother: Bool) async throws {
    let scene = PrintScene(stop: .kept, layout: .init(), position: Self.turned)
    if replacesAnother {
      scene.strip.cache.prepare(input(image: PrintScene.photo(blue: 0)))
      while scene.strip.cache.preparing { await Task.yield() }
    }
    let host = try HostedView(
      PhotoPrint(strip: scene.strip, photo: scene.photo, placement: scene.placement)
        .frame(width: 108, height: 240),
      size: CGSize(width: 108, height: 240))
    defer { host.close() }
    // Beside the line, where only this photo has some blue.
    #expect(try host.image().pixel(atX: 54, y: 30)[2] > 90)
  }

  @Test func thePrintsAreReadyBeforeTheFacesOfThePage() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(image: PrintScene.photo(blue: 100), scale: 8))
    while cache.miniature == nil { await Task.yield() }
    #expect(cache.preparing && cache.faces == nil)
  }

  @Test func aRemovedPhotoDoesNotComeBackWithPrintsThatWereOnTheirWay() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(image: PrintScene.photo(blue: 100)))
    // The pictures finish while the main thread is busy.
    Thread.sleep(forTimeInterval: 0.3)
    cache.prepare(nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(cache.miniature == nil)
  }

  @Test(arguments: [
    (pixels: 600, scale: 1, zoom: 2, turn: 0, side: 216), (150, 1, 2, 0, 150), (300, 3, 2, 0, 300), (600, 1, 1, 45, 153),
    (600, 3, 1.374, 0, 446),
  ] as [(CGFloat, CGFloat, CGFloat, Double, CGFloat)])
  func theSmallCopyHasThePixelsThatThePrintShows(
    pixels: CGFloat, scale: CGFloat, zoom: CGFloat, turn: Double, side: CGFloat
  ) throws {
    let position = PhotoPosition(zoom: zoom, rotation: .degrees(turn), offset: .zero)
    let photo = PrintScene.photo(blue: 100, side: pixels)
    let copy = try #require(input(image: photo, position: position, scale: scale).miniature()?.photo)
    #expect(copy.size.width * copy.scale == side)
    // The photo has the same blue everywhere, also in the last pixel.
    let corner = try #require(copy.cgImage)
    #expect(try corner.pixel(atX: corner.width - 1, y: corner.height - 1)[2] > 90)
  }

  @Test func theLinesHaveTheShadeForPhotosAndAnOutlineOnlyOnTheKeptPrint() throws {
    let miniature = try #require(input(image: PrintScene.photo(blue: 100), scale: 10).miniature())
    func pixel(_ image: CGImage, below: CGFloat) throws -> [UInt8] {
      try image.pixel(atX: image.width / 2, y: Int(CGFloat(image.height) * (171 + below) / 342))
    }
    for image in [miniature.sketch, miniature.kept] { #expect(try pixel(image, below: 0) == [0, 0, 255, 255]) }
    #expect(try pixel(miniature.sketch, below: 3.6)[3] == 0)
    #expect(try pixel(miniature.kept, below: 3.6)[3] > 200)
  }

  @Test func anotherSizeKeepsBothPrintsUntilTheFacesAreReady() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(image: PrintScene.photo(blue: 100), scale: 8))
    while cache.preparing { await Task.yield() }
    let kept = try #require(cache.miniature?.kept)
    cache.resize(to: 4)
    var early = false
    while cache.preparing {
      if cache.miniature?.kept !== kept { early = true }
      await Task.yield()
    }
    #expect(!early && cache.miniature?.kept !== kept)
  }

  private static let line = Path { $0.addLines([CGPoint(x: 60, y: 171), CGPoint(x: 282, y: 171)]) }
  private static let points = [-120, -60, 0, 60, 120].flatMap { y in
    [-120, -60, 0, 60, 120].map { CGPoint(x: $0, y: y) }
  }
  private static let onLine = 12
  private static let besideLine = 25

  private func input(
    image: UIImage, position: PhotoPosition = .init(zoom: 1, rotation: .zero, offset: .zero), scale: CGFloat = 1
  ) -> PhotoFaces.Input {
    .init(image: image, position: position, lines: [Self.line], dots: [false],
          paper: .white, accent: .red, photoAccent: .blue, scale: scale)
  }

  /// Compare the picture of the settled stop with the canvas at the same places, and return the colors on the strip.
  @discardableResult
  private func expectPrint(
    in host: HostedView, of scene: PrintScene, sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> [[UInt8]] {
    let scale = host.window.traitCollection.displayScale
    let image = try host.image(scale: scale)
    let layout = scene.strip.layout, side = PhotoStripLayout.width
    let top = scene.strip.settled == .kept ? 0 : layout.pitch
    let center = CGPoint(x: side / 2, y: top + side / 2 - layout.cropped)
    let turn = CGAffineTransform(rotationAngle: -layout.angle.radians)
    let window = top + 1...top + layout.pitch - 1
    func color(at point: CGPoint) throws -> [UInt8] {
      let place = point.applying(turn)
      return Array(try image.pixel(
        atX: Int((center.x + place.x * side / 342) * scale), y: Int((342 + center.y + place.y * side / 342) * scale)).prefix(3))
    }
    let colors = try Self.points.map { point -> [UInt8] in
      // A short step leaves out the ends of the picture.
      guard window.contains(center.y + point.applying(turn).y * side / 342) else { return [] }
      let canvas = try image.pixel(atX: Int((point.x + 171) * scale), y: Int((point.y + 171) * scale)).prefix(3)
      let shown = try color(at: point)
      #expect(zip(canvas, shown).allSatisfy { abs(Int($0) - Int($1)) <= 8 },
              "\(point): \(Array(canvas)) on the canvas, \(shown) on the print", sourceLocation: sourceLocation)
      return shown
    }
    return colors + [try color(at: CGPoint(x: 0, y: 3.6))]
  }
}

@MainActor @Observable
private final class PrintScene {
  let strip = PhotoStrip()
  let placement = BackdropPlacement()
  let photo = photo(blue: 100)
  var lines: [Path] = []
  var pendingLines: [Path]?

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
private struct PrintSceneView: View {
  static let size = CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE + 240)
  let scene: PrintScene

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SharedCanvasView(
        paths: .constant(scene.lines), pathMetadata: .constant(scene.lines.map { _ in PathMetadata(isDot: false) }),
        currentPath: .constant(Path()), currentPathIsDot: .constant(false), isDrawing: .constant(false),
        strokeColor: Color(uiColor: .blue), backdropImage: scene.photo, photoStrip: scene.strip,
        backdropZoom: scene.placement.zoom, backdropOffset: scene.placement.offset,
        backdropRotation: scene.placement.rotation,
        pendingStrokes: scene.pendingLines.map { ($0, $0.map { _ in PathMetadata(isDot: false) }) }, onCommitStroke: {}, trailingHeader: { EmptyView() })
        .frame(width: CANVAS_SIZE, height: CANVAS_SIZE)
      PhotoPrint(strip: scene.strip, photo: scene.photo, placement: scene.placement)
    }
  }
}
