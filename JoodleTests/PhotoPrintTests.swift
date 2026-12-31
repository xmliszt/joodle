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
    // Beside the line the kept print has the white edge, and the other print its thicker line.
    let change = Int(drawn[Self.besideLine][0]) - Int(erased[Self.besideLine][0])
    #expect(stop == .kept ? change > 40 : change < -40)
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
    #expect(try image.pixel(atX: 54 * 3, y: (342 + 224 - 47 - 50) * 3) == [0, 0, 255, 255])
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
  func aPhotoShowsBeforeItsSmallCopyIsReady(replacesAnother: Bool) async throws {
    let scene = PrintScene(stop: .kept, layout: .init(), position: Self.turned)
    if replacesAnother {
      scene.strip.cache.prepare(input(image: PrintScene.photo(blue: 0)))
      while scene.strip.cache.preparing { await Task.yield() }
    }
    let host = try HostedView(
      PhotoPrint(strip: scene.strip, photo: scene.photo, placement: scene.placement)
        .frame(width: 108, height: 224, alignment: .bottom),
      size: CGSize(width: 108, height: 224))
    defer { host.close() }
    // Above the line, where only this photo has some blue.
    #expect(try host.image().pixel(atX: 54, y: 224 - 117)[2] > 90)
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
    (pixels: 600, scale: 1, zoom: 2, turn: 0, side: 200), (150, 1, 2, 0, 150), (300, 3, 2, 0, 300), (600, 1, 1, 45, 142),
    (600, 3, 1.374, 0, 413),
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
    cache.resize(to: .shortest, scale: 8)
    var early = false
    while cache.preparing {
      if cache.miniature?.kept !== kept { early = true }
      await Task.yield()
    }
    #expect(!early && cache.miniature?.kept !== kept)
  }

  @Test(arguments: [PhotoStop.paper, .tracing])
  func withReduceMotionTheSmallPrintShowsOnlyAtTheMiddleStop(stop: PhotoStop) throws {
    let strip = PhotoStrip()
    strip.install(stop: stop, layout: Self.besideFold, reduced: true, animated: false)
    let host = try HostedView(
      PhotoPrint(strip: strip, photo: PrintScene.photo(blue: 100), placement: BackdropPlacement())
        .frame(width: 108, height: 224, alignment: .bottom),
      size: CGSize(width: 108, height: 224))
    defer { host.close() }
    let center = PhotoStripSize.shortest.sketchFrame
    let color = try host.image().pixel(atX: Int(center.midX), y: Int(224 - center.midY))
    #expect((color == [255, 255, 255, 255]) == (stop == .paper))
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

  private func input(
    image: UIImage, position: PhotoPosition = .init(zoom: 1, rotation: .zero, offset: .zero), scale: CGFloat = 1
  ) -> PhotoFaces.Input {
    .init(image: image, position: position, lines: [Self.line], dots: [false],
          paper: .white, accent: .red, photoAccent: .blue, scale: scale)
  }

  /// Compare the print with the canvas at the same places, and return the colors on the print.
  @discardableResult
  private func expectPrint(
    in host: HostedView, of scene: PrintScene, sourceLocation: SourceLocation = #_sourceLocation
  ) throws -> [[UInt8]] {
    let image = try host.image(scale: 3)
    let size = scene.strip.layout.size
    let side = scene.strip.settled == .kept ? size.printSide : size.sketchSide
    let center = scene.strip.settled == .kept
      ? CGPoint(x: 54, y: 224 - (size.tight ? 26 : 47) - side / 2)
      : CGPoint(x: size.sketchFrame.midX, y: 224 - size.sketchFrame.midY)
    let turn = CGAffineTransform(rotationAngle: -scene.strip.layout.angle.radians)
    func color(at point: CGPoint) throws -> [UInt8] {
      let place = point.applying(turn)
      return Array(try image.pixel(
        atX: Int((center.x + place.x * side / 342) * 3), y: Int((342 + center.y + place.y * side / 342) * 3)).prefix(3))
    }
    let colors = try Self.points.map { point in
      let canvas = try image.pixel(atX: Int((point.x + 171) * 3), y: Int((point.y + 171) * 3)).prefix(3)
      let shown = try color(at: point)
      #expect(zip(canvas, shown).allSatisfy { abs(Int($0) - Int($1)) <= 8 },
              "\(point): \(Array(canvas)) on the canvas, \(shown) on the print", sourceLocation: sourceLocation)
      return shown
    }
    return colors + [try color(at: CGPoint(x: 0, y: scene.strip.settled == .kept ? 2.9 : 3.56))]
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
  static let size = CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE + 224)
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
        .frame(width: 108, height: 224, alignment: .bottom)
    }
  }
}
