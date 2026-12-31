import SwiftUI
import Testing

@testable import Joodle

struct PhotoFacesTests {
  @MainActor
  @Test func thePaperStillHasThicknessWhenBothFacesAreEdgeOn() throws {
    let view = PhotoFlap.PageView()
    let faces = try #require(input(x: nil).render())
    let hinge = try #require(view.layer.sublayers?.first { $0 is CATransformLayer })
    let edge = try #require(hinge.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
    let colors = try #require(edge.colors as? [CGColor])
    #expect(colors.first?.alpha == 0 && colors.last?.alpha == 0)
    #expect(colors.contains { $0.alpha > 0.85 })
    #expect(edge.startPoint == CGPoint(x: 0, y: 0.5) && edge.endPoint == CGPoint(x: 1, y: 0.5))
    for progress: CGFloat in [0.5, 1.5] {
      view.show(faces, progress: progress, blend: nil)
      let projection = CATransform3DConcat(edge.transform, hinge.transform)
      #expect(abs(projection.m22) * edge.bounds.height >= 1)
      #expect(edge.position.y == 0 && edge.isDoubleSided)
    }
  }

  @MainActor
  @Test func aSlowTurnKeepsThePageAboveBothShadowsAndTheCastContinuous() throws {
    let view = PhotoFlap.PageView()
    let faces = try #require(input(x: nil).render())
    let layers = try #require(view.layer.sublayers)
    let hinge = try #require(layers.first { $0 is CATransformLayer })
    let shadows = layers.filter { $0 is CAGradientLayer }
    let cast = try #require(shadows.first)
    #expect(shadows.allSatisfy { $0.zPosition < hinge.zPosition })
    view.show(faces, progress: 0.5, blend: SIMD3(0.5, 0.5, 0))
    #expect(hinge.isHidden)
    var previous: CGFloat?
    var largestStep: CGFloat = 0
    let frames = 6 * 120
    for frame in 0..<frames {
      let travel = CGFloat(frame) / CGFloat(frames)
      let progress = travel - 0.3 / (2 * .pi) * sin(2 * .pi * travel)
      view.show(faces, progress: progress, blend: nil)
      let center = cast.frame.minY + cast.frame.height / 2.65
      if let previous { largestStep = max(largestStep, abs(center - previous)) }
      previous = center
    }
    #expect(!hinge.isHidden)
    #expect(largestStep < 1.2)
  }

  @MainActor
  @Test(arguments: [(Edge.leading, CGFloat(171), CGFloat(1)), (.trailing, 0, -1)])
  func aSidewaysPageLiftsFromTheFarSideAndLandsOnTheStrip(edge: Edge, far: CGFloat, towardStrip: CGFloat) throws {
    let view = PhotoFlap.PageView()
    let faces = try #require(input(x: nil).render())
    view.turn(toward: edge)
    let hinge = try #require(view.layer.sublayers?.first { $0 is CATransformLayer })
    let pages = try #require(hinge.sublayers)
    #expect(hinge.frame == CGRect(x: far, y: 0, width: 171, height: 342))
    #expect(pages[0].contentsRect == CGRect(x: far / 342, y: 0, width: 0.5, height: 1))
    #expect(pages[1].contentsRect == CGRect(x: 0.5 - far / 342, y: 0, width: 0.5, height: 1))
    view.show(faces, progress: 0.5, blend: nil)
    // The free edge stands up toward the viewer, over the middle.
    let free = towardStrip * 171
    #expect(abs(free * hinge.transform.m11) < 0.001 && free * hinge.transform.m13 > 170)
    view.show(faces, progress: 0.999, blend: nil)
    #expect(free * hinge.transform.m11 * towardStrip < -170)
    let cast = try #require(view.layer.sublayers?.first { $0 is CAGradientLayer })
    #expect(cast.frame.height == 342)
    view.turn(toward: .bottom)
    #expect(hinge.frame == CGRect(x: 0, y: 0, width: 342, height: 171))
  }

  private func input(x: CGFloat?) -> PhotoFaces.Input {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100)).image { renderer in
      UIColor.white.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
      UIColor.black.setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 30, height: 100))
    }
    let lines = x.map { [Path(ellipseIn: CGRect(x: $0 - 2.5, y: 90, width: 5, height: 5))] } ?? []
    return .init(
      image: image, position: .init(zoom: 1, rotation: .zero, offset: .zero),
      lines: lines, dots: lines.map { _ in true }, paper: .black, accent: .red, photoAccent: .blue, scale: 1)
  }

  @Test func aLineHasTheShadeForPhotosOnEveryFaceButThePaperAndAnOutlineOnlyWhenThePhotoIsKept() throws {
    let source = input(x: nil)
    let line = Path { path in
      path.move(to: CGPoint(x: 30, y: 60))
      path.addLine(to: CGPoint(x: 30, y: 100))
    }
    let request = PhotoFaces.Input(
      image: source.image, position: source.position, lines: [line], dots: [false],
      paper: .black, accent: .red, photoAccent: .blue, scale: 1)
    let faces = try #require(request.render())
    #expect(try faces.paper.pixel(atX: 30, y: 75) == [255, 0, 0, 255])
    #expect(try faces.tracing.pixel(atX: 30, y: 75) == [0, 0, 255, 255])
    #expect(try faces.kept.pixel(atX: 30, y: 75) == [0, 0, 255, 255])
    // The outline is on the black part of the photo, which the tracing shows at 30%.
    #expect(try faces.paper.pixel(atX: 33, y: 75)[0] == 0)
    #expect(try (170...185).contains(faces.tracing.pixel(atX: 33, y: 75)[0]))
    #expect(try (225...235).contains(faces.kept.pixel(atX: 33, y: 75)[0]))
  }

  @MainActor
  @Test func theCanvasDrawsTheOutlineOfOverlappingLinesLikeTheSavedPicture() async throws {
    let photo = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100)).image { renderer in
      UIColor(white: 0.9, alpha: 1).setFill()
      renderer.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
    }
    let dots = [130, 168].map {
      Path(ellipseIn: CGRect(x: $0, y: 173, width: DRAWING_LINE_WIDTH, height: DRAWING_LINE_WIDTH))
    }
    let line = Path { $0.addLines([CGPoint(x: 100, y: 170), CGPoint(x: 240, y: 170)]) }
    let back = Path { $0.addLines([CGPoint(x: 240, y: 190), CGPoint(x: 170, y: 160), CGPoint(x: 100, y: 180)]) }
    let request = PhotoFaces.Input(
      image: photo, position: .init(zoom: 1, rotation: .zero, offset: .zero), lines: [line, back] + dots,
      dots: [false, false, true, true], paper: .white, accent: .red, photoAccent: .blue, scale: 3)
    let saved = try #require(request.render()).kept
    let strip = PhotoStrip()
    strip.install(stop: .kept, layout: .init(), reduced: false, animated: false)
    let host = try HostedView(
      SharedCanvasView(
        paths: .constant([line, back, dots[0]]),
        pathMetadata: .constant([false, false, true].map { PathMetadata(isDot: $0) }),
        currentPath: .constant(dots[1]), currentPathIsDot: .constant(true), isDrawing: .constant(true),
        strokeColor: Color(uiColor: .blue), backdropImage: photo, photoStrip: strip, onCommitStroke: {}, trailingHeader: { EmptyView() }),
      size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    let canvas = try host.image(scale: 3)
    let area = CGRect(x: 270, y: 450, width: 480, height: 150)
    let (shown, expected) = (try canvas.brightness(in: area), try saved.brightness(in: area))
    #expect(zip(shown, expected).filter { abs(Int($0) - Int($1)) > 40 }.isEmpty)
    #expect(Set(expected).count > 2)
  }

  @MainActor
  @Test func linesAreDrawnWhileTheWigglePointsOfTheLastOneAreMissing() throws {
    let points = [20, 60].map { y in [CGPoint(x: 20, y: y), CGPoint(x: 80, y: y)] }
    let host = try HostedView(
      CanvasLines(
        paths: points.map { line in Path { $0.addLines(line) } }, dots: [false, false],
        sources: [points[0]], wiggleFrame: 0, color: .black),
      size: CGSize(width: 100, height: 80))
    defer { host.close() }
    let image = try host.image()
    #expect(try image.pixel(atX: 50, y: 20)[0] < 20)
    #expect(try image.pixel(atX: 50, y: 60)[0] < 20)
  }

  @MainActor
  @Test func preservesThePrintOnMemoryPressureButDropsItOnExit() async throws {
    let cache = PhotoFaceCache()
    var value = input(x: 300)
    value.size = .shortest
    cache.prepare(value)
    while cache.preparing { await Task.yield() }
    #expect(cache.faces != nil)
    cache.discardFaces()
    #expect(cache.faces == nil)
    #expect(cache.miniature?.sketch.width == 44 && cache.miniature?.kept.width == 80)
    cache.prepare(nil)
    #expect(cache.miniature == nil)
  }

  @MainActor
  @Test(arguments: [true, false])
  func onlyTheLastAdjustmentRendersOnReleaseOrSave(save: Bool) async throws {
    let strip = PhotoStrip()
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    var source = input(x: 300)
    strip.cache.prepare(source)
    while strip.cache.preparing { await Task.yield() }
    let printImage = try #require(strip.cache.miniature?.kept)
    strip.adjustmentChanged(true)
    for step in 1...20 {
      var position = source.position
      position.zoom += 0.01
      position.rotation = .degrees(Double(step))
      position.offset.width += 1
      source = .init(image: source.image, position: position, lines: source.lines, dots: source.dots,
                     paper: source.paper, accent: source.accent, photoAccent: source.photoAccent, scale: source.scale)
      PhotoTurn(strip: strip, input: source, wiggle: false).snapshot()
      #expect(!strip.cache.preparing && strip.cache.faces == nil)
      #expect(strip.cache.miniature?.kept === printImage)
    }
    if save { strip.prepareSave {} } else { strip.adjustmentChanged(false) }
    #expect(strip.cache.preparing)
    while strip.cache.preparing { await Task.yield() }
    #expect(strip.cache.faces(matching: source, wiggling: false) != nil)
    #expect(strip.cache.miniature?.kept !== printImage)
    strip.reset()
  }

  @MainActor
  @Test func aTurnUsesOnlyTheLatestStrokesAndThePhaseRenderedAtPenUp() async {
    let cache = PhotoFaceCache()
    var first = input(x: 20)
    first.wiggle = 2
    cache.prepare(first)
    while cache.preparing { await Task.yield() }
    var current = first
    current.wiggle = nil
    #expect(cache.faces(matching: current, wiggling: true) != nil)
    #expect(cache.faces(matching: current, wiggling: false) == nil)
    let edited = PhotoFaces.Input(
      image: first.image, position: first.position, lines: [], dots: [],
      paper: first.paper, accent: first.accent, photoAccent: first.photoAccent, scale: first.scale)
    #expect(cache.faces(matching: edited, wiggling: true) == nil)
    cache.prepare(edited)
    #expect(cache.faces(matching: current, wiggling: true) == nil && cache.faces == nil)
    while cache.preparing { await Task.yield() }
    #expect(cache.faces(matching: edited, wiggling: false) != nil)
    #expect(cache.faces(matching: edited, wiggling: true) == nil)
  }

  @MainActor
  @Test func theStripKeepsItsPrintsUntilTheNewOnesAreReady() async throws {
    let cache = PhotoFaceCache()
    cache.prepare(input(x: 20))
    while cache.preparing { await Task.yield() }
    let previous = try #require(cache.miniature)
    cache.prepare(input(x: 300))
    #expect(cache.miniature?.sketch === previous.sketch)
    #expect(cache.miniature?.kept === previous.kept)
    while cache.preparing { await Task.yield() }
    #expect(cache.miniature?.kept !== previous.kept)
  }

  @MainActor
  @Test(arguments: [
    (true, .paper, 0x00FF00), (true, .tracing, 0x0000FF), (true, .kept, 0x0000FF), (true, nil, 0x0000FF),
    (false, .kept, 0x00FF00),
  ] as [(Bool, PhotoStop?, Int)])
  func aLineKeepsItsLightShadeInDarkModeOnlyWhileThePhotoShows(hasPhoto: Bool, stop: PhotoStop?, color: Int) async throws {
    let host = try darkCanvas(hasPhoto: hasPhoto, strip: stop.map(strip))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    let image = try host.image(scale: 3)
    #expect(try image.pixel(atX: 510, y: 510).prefix(3).reduce(0) { $0 << 8 | Int($1) } == color)
    // The outline below the line, on the black part of the photo.
    let outline = Int(try image.pixel(atX: 210, y: 520)[0]), background = Int(try image.pixel(atX: 210, y: 300)[0])
    #expect(abs(outline - (hasPhoto && stop == .kept ? 230 : background)) <= 5, "\(outline) on \(background)")
  }

  @MainActor
  @Test func theTurningPageHasTheShadesOfTheCanvasInDarkMode() async throws {
    let strip = strip(.kept)
    let host = try darkCanvas(hasPhoto: true, strip: strip)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    while strip.cache.preparing { await Task.yield() }
    let faces = try #require(strip.cache.faces)
    for (face, color) in [(faces.paper, [0, 255, 0]), (faces.tracing, [0, 0, 255]), (faces.kept, [0, 0, 255])] {
      #expect(try face.pixel(atX: face.width / 2, y: face.height * 170 / 342).prefix(3).map(Int.init) == color)
    }
  }

  @MainActor private func strip(_ stop: PhotoStop) -> PhotoStrip {
    let strip = PhotoStrip()
    strip.install(stop: stop, layout: .init(), reduced: false, animated: false)
    return strip
  }

  /// A dark canvas with one line, which is green in dark mode and blue in light mode.
  @MainActor private func darkCanvas(hasPhoto: Bool, strip: PhotoStrip?) throws -> HostedView {
    let line = Path { $0.addLines([CGPoint(x: 50, y: 170), CGPoint(x: 240, y: 170)]) }
    return try HostedView(
      SharedCanvasView(
        paths: .constant([line]), pathMetadata: .constant([PathMetadata(isDot: false)]),
        currentPath: .constant(Path()), currentPathIsDot: .constant(false), isDrawing: .constant(false),
        strokeColor: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .green : .blue }),
        backdropImage: hasPhoto ? input(x: nil).image : nil, photoStrip: strip,
        onCommitStroke: {}, trailingHeader: { EmptyView() })
      .environment(\.colorScheme, .dark),
      size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE))
  }

  @MainActor
  @Test func anotherStepLengthDrawsOnlyThePicturesOnTheStripAgain() async throws {
    let cache = PhotoFaceCache()
    var value = input(x: 300)
    cache.prepare(value)
    while cache.preparing { await Task.yield() }
    cache.resize(to: .regular, scale: value.scale)
    #expect(!cache.preparing)
    cache.resize(to: .shortest, scale: value.scale)
    value.size = .shortest
    #expect(cache.preparing && cache.faces(matching: value, wiggling: false) != nil)
    while cache.preparing { await Task.yield() }
    #expect(cache.miniature?.sketch.width == 44 && cache.miniature?.kept.width == 80)
  }

  @MainActor
  @Test func anotherCanvasSizeKeepsTheFacesUntilTheirSharperPicturesAreReady() async throws {
    let cache = PhotoFaceCache()
    var value = input(x: 300)
    cache.prepare(value)
    while cache.preparing { await Task.yield() }
    let width = try #require(cache.faces?.kept.width)
    value.scale *= 2
    #expect(cache.faces(matching: value, wiggling: false) != nil)
    cache.resize(to: value.size, scale: value.scale)
    while cache.preparing { await Task.yield() }
    #expect(cache.faces?.kept.width == width * 2)
  }

  @MainActor
  @Test func goingBackToTheOldSizeStopsThePicturesOfTheOther() async throws {
    let cache = PhotoFaceCache()
    let value = input(x: 300)
    cache.prepare(value)
    while cache.preparing { await Task.yield() }
    let kept = try #require(cache.miniature?.kept)
    cache.resize(to: .shortest, scale: value.scale)
    cache.resize(to: value.size, scale: value.scale)
    #expect(!cache.preparing && cache.miniature?.kept === kept)
  }

  @MainActor
  @Test func thePageKeepsItsFacesWhenTheStripMovesToAnotherEdge() async throws {
    let photo = input(x: 300).image
    let strip = PhotoStrip()
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    let host = try HostedView(
      SharedCanvasView(
        paths: .constant([]), pathMetadata: .constant([]), currentPath: .constant(Path()),
        currentPathIsDot: .constant(false), isDrawing: .constant(false),
        backdropImage: photo, photoStrip: strip, onCommitStroke: {}, trailingHeader: { EmptyView() }),
      size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE))
    defer { host.close() }
    while strip.cache.faces == nil { try await Task.sleep(for: .milliseconds(10)) }
    let previous = try #require(strip.cache.miniature?.kept)
    strip.place(PhotoStripLayout(edge: .leading, size: .shortest))
    for _ in 0..<400 where strip.cache.miniature?.kept === previous {
      #expect(strip.cache.faces != nil)
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(strip.cache.miniature?.kept !== previous)
  }
}
