import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct PhotoStripTests {
  @Test func stripSoundIgnoresSamplesLessThanFourMillisecondsApart() {
    #expect(PhotoStrip.soundSpeed(distance: 2, elapsed: 0.0039) == nil)
    #expect(PhotoStrip.soundSpeed(distance: -2, elapsed: 0.004) == 500)
  }

  private func strip(_ stop: PhotoStop = .tracing, reduced: Bool = false) -> PhotoStrip {
    let strip = PhotoStrip()
    strip.install(stop: stop, layout: .init(), reduced: reduced, animated: false)
    return strip
  }

  @Test func aPullDuringOpeningTracksTheMovingCanvasEdge() async throws {
    let context = LayoutFixture.iPhone17.context
    let camera = CameraReferenceContext()
    @Bindable var strip = camera.strip
    strip.visible = false
    let canvas = DynamicIslandExpandedView(
      isExpanded: $strip.visible,
      content: { Color.white.frame(height: 420) }, photoContext: camera
    )
    .environment(\.layoutContext, context)
    .environment(\.layoutSpec, LayoutSpec.resolve(context))
    let host = try HostedView(canvas, size: context.size)
    defer { host.close(); strip.reset() }
    try await Task.sleep(for: .milliseconds(100))
    strip.visible = true
    try await Task.sleep(for: .milliseconds(50))
    camera.backdropImage = UIImage(systemName: "photo")
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    try await Task.sleep(for: .milliseconds(50))
    strip.drag(500)
    let start = try #require(strip.pull.hold)
    #expect(start.rim > 0)
    for _ in 0..<40 where strip.travel == start.start {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(strip.travel != start.start)
  }

  @Test func theTutorialCanvasStaysCenteredAsItCloses() async throws {
    let context = LayoutFixture.iPadPro11.context
    @Bindable var state = PhotoStrip()
    var frames = [CGRect]()
    let canvas = DynamicIslandExpandedView(
      isExpanded: $state.visible, content: { Color.white.frame(height: 560) },
      tutorialAnchorID: "drawingCanvas", dismissOnTapOutside: false
    )
    .environment(\.layoutContext, context)
    .environment(\.layoutSpec, LayoutSpec.resolve(context))
    .onPreferenceChange(HighlightFramePreferenceKey.self) { anchors in
      if let frame = anchors["drawingCanvas"] { frames.append(frame) }
    }
    let host = try HostedView(canvas, size: context.size)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(180))
    let open = try #require(frames.last)
    frames.removeAll()
    state.visible = false
    try await Task.sleep(for: .milliseconds(500))
    let closing = frames.filter { $0.height > 0 && $0.height < open.height }
    #expect(!closing.isEmpty)
    #expect(closing.allSatisfy { abs($0.midY - open.midY) <= 0.5 })
  }

  private struct Slot: View {
    let camera: CameraReferenceContext
    let moved: (CGFloat?) -> Void

    var body: some View {
      let open = camera.strip.visible
      let bottom = camera.strip.layout.edge == .bottom
      let held = camera.strip.held
      PhotoCanvasControls(camera: camera, isExpanded: open, inFront: true, radius: open ? 40 : 0)
        .animation(.linear(duration: 0.4), value: open)
        .overlayPreferenceValue(FeatureTipReservedArea.self) { area in
          GeometryReader { proxy in
            Color.clear.onChange(of: area.map { proxy[$0].midY }, initial: true) { _, y in moved(y) }
          }
        }
        .frame(width: bottom ? (held ? 107 : 108) : 240, height: !bottom && held ? 100 : 280)
    }
  }

  @Test func theStripAppearsWhenTheCameraStopsAfterThePhotoArrives() async throws {
    let camera = CameraReferenceContext()
    camera.mode = .live
    camera.backdropImage = UIImage(systemName: "photo")
    camera.strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    var visible = false
    // Hold the radius at its last animation frame. Only the camera changes from here.
    let slot = PhotoCanvasControls(camera: camera, isExpanded: true, inFront: true, radius: 40).body
      .overlayPreferenceValue(FeatureTipReservedArea.self) { area in
        Color.clear.onChange(of: area != nil, initial: true) { _, shown in visible = shown }
      }
    let host = try HostedView(slot, size: CGSize(width: 240, height: 280))
    defer { host.close(); camera.reset() }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!visible)
    withAnimation(.easeInOut(duration: 0.2)) { camera.mode = .idle }
    for _ in 0..<50 where !visible { try await Task.sleep(for: .milliseconds(10)) }
    #expect(visible)
  }

  @Test func leavingTheCameraRestoresTheStripAndRingForThePreviousPhoto() async throws {
    let camera = CameraReferenceContext()
    camera.backdropImage = UIImage(systemName: "photo")
    camera.strip.install(stop: .kept, layout: .init(), reduced: false, animated: false)
    camera.mode = .live
    let defaults = try #require(UserDefaults(suiteName: "PhotoStripTests-\(UUID())"))
    let tips = FeatureTipManager(defaults: defaults)
    var visible: Bool?
    let slot = Slot(camera: camera) { visible = $0 != nil }
    let host = try HostedView(slot.environment(\.featureTipManager, tips), size: CGSize(width: 240, height: 280))
    defer { host.close(); camera.reset() }
    for _ in 0..<50 where visible == nil { try await Task.sleep(for: .milliseconds(10)) }
    try #require(visible == false && tips.activeTip == nil)
    withAnimation(.easeInOut(duration: 0.2)) { camera.mode = .idle }
    for _ in 0..<50 where visible != true || tips.activeTip == nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(visible == true)
    #expect(tips.activeTip?.anchorID == FeatureTipDefinitions.AnchorID.photoRotationBelt)
  }

  @Test func theSlotFollowsTheGrowingCornerAndHidesOnAShortEdge() async throws {
    let camera = CameraReferenceContext()
    camera.backdropImage = UIImage(systemName: "photo")
    let strip = camera.strip
    strip.install(stop: .tracing, layout: .init(edge: .leading, centerY: 0), reduced: false, animated: false)
    strip.visible = false
    var centers = [CGFloat?]()
    let slot = Slot(camera: camera) { centers.append($0) }
    let host = try HostedView(slot, size: CGSize(width: 240, height: 280))
    defer { host.close(); strip.reset() }
    try await Task.sleep(for: .milliseconds(100))
    strip.visible = true
    for _ in 0..<100 where centers.last != .some(94) { try await Task.sleep(for: .milliseconds(20)) }
    let shown = centers.compactMap { $0 }
    #expect(shown.contains { (55...93).contains($0) })
    #expect(shown.last == 94)
    func checkShortEdge() async throws {
      strip.drag(0)
      for _ in 0..<100 where centers.last != .some(nil) { try await Task.sleep(for: .milliseconds(20)) }
      #expect(centers.last == .some(nil))
    }
    try await checkShortEdge()
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    for _ in 0..<100 where centers.last == .some(nil) { try await Task.sleep(for: .milliseconds(20)) }
    #expect(centers.last != .some(nil))
    try await checkShortEdge()
  }

  @Test func theFirstHintKeepsOtherTipsWaitingUntilTheStripSettles() {
    let strip = strip()
    var drawings = 0
    strip.hint.begin(count: &drawings, now: Date())
    #expect(strip.holdsFeatureTips)
    strip.drag(0)
    strip.drag(80)
    #expect(strip.hint.used && strip.holdsFeatureTips)
    strip.release(80)
    #expect(strip.holdsFeatureTips)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(!strip.holdsFeatureTips)
    strip.reset()
  }

  @Test(arguments: [true, false])
  func adjustingTheStripUpdatesTheCheckmarkBeforeItSettles(reduced: Bool) async {
    let strip = strip(reduced: reduced)
    defer { strip.reset() }
    strip.hasLines = true
    await confirmation("Checkmark label changed") { changed in
      withObservationTracking {
        _ = strip.saveLabel
      } onChange: { changed() }

      strip.adjust(by: 1)
    }
    #expect(strip.saveLabel == Text("Save photo and lines"))
  }

  @Test func theCheckmarkSaysThatItDeletesASavedDoodleWithoutLines() {
    let strip = strip(.kept)
    #expect(strip.saveLabel == Text("Nothing to save"))
    strip.editsDoodle = true
    #expect(strip.saveLabel == Text("Delete Doodle"))
    #expect(strip.saveHint == Text("Nothing to save"))
    strip.hasLines = true
    #expect(strip.saveLabel == Text("Save photo and lines"))
    strip.reset()
  }

  @Test func savesTheClosestFaceOnlyAfterThePullFinishes() {
    let strip = strip()
    strip.drag(20)
    strip.drag(82)
    var stops = [PhotoStop]()
    strip.prepareSave { stops.append(strip.settled) }
    strip.drag(5)
    #expect(stops.isEmpty)
    #expect(!strip.held)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(stops == [.kept])
    strip.advance(to: CACurrentMediaTime() + 2)
    #expect(stops.count == 1)
  }

  @Test(arguments: 0...2)
  func anInterruptedStrokeEndsOnceAndAllowsTheStripToMove(pointCount: Int) {
    let strip = strip()
    strip.drawing = true
    let drawing = Binding(get: { strip.drawing }, set: { strip.drawing = $0 })
    var path = Path()
    if pointCount > 0 { path.move(to: .zero) }
    if pointCount > 1 { path.addLine(to: CGPoint(x: 8, y: 12)) }
    let draft = Binding(get: { path }, set: { path = $0 })
    var saved = [Path]()
    strip.adjustmentChanged(true)
    finishInterruptedStroke(drawing: drawing, path: draft) { saved.append(path) }
    strip.adjustmentChanged(false)
    finishInterruptedStroke(drawing: drawing, path: draft) { saved.append(path) }
    #expect(saved == (pointCount > 1 ? [path] : []))
    #expect(path.isEmpty == (pointCount < 2))
    strip.drag(20)
    #expect(strip.held)
    strip.reset()
  }

  @Test(arguments: ["no tick", "late tick", "waiting for faces"])
  func aSuccessfulSaveDismissesExactlyOnceEvenIfCleanupRunsFirst(_ timing: String) {
    let strip = strip(.kept)
    var dismissals = 0
    strip.prepareSave { strip.withdraw { dismissals += 1 } }
    if timing == "waiting for faces" {
      strip.cache.prepare(.init(
        image: UIImage(), position: .init(zoom: 1, rotation: .zero, offset: .zero),
        lines: [], dots: [], paper: .white, accent: .red, photoAccent: .red, scale: 1))
    }
    if timing != "no tick" { strip.advance(to: CACurrentMediaTime() + 1) }
    if timing == "late tick" { #expect(dismissals == 1) }
    strip.reset()
    #expect(dismissals == 1)
    strip.advance(to: CACurrentMediaTime() + 2)
    strip.reset()
    #expect(dismissals == 1)
  }

  @Test func foldsTracingToPaperAndFinishesDespiteChangingReduceMotion() {
    let strip = strip(reduced: true)
    #expect(strip.blend == SIMD3(0, 1, 0))
    strip.drag(5)
    #expect(strip.blend == SIMD3(0, 1, 0))
    var saved = false
    strip.prepareSave { saved = true }
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(!saved)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.reduced = false
    strip.advance(to: CACurrentMediaTime() + 2)
    #expect(strip.settled == .paper)
    #expect(strip.blend == nil)
    #expect(saved)
  }

  @Test func penDownInterruptsTheSpringButCannotOverrideAHeldStripOrASave() {
    let strip = strip(.paper, reduced: true)
    strip.drag(2)
    strip.settleForDrawing()
    #expect(strip.held)
    strip.release(2)
    strip.settleForDrawing()
    #expect(!strip.moving)
    #expect(strip.settled == .tracing)
    #expect(strip.blend == SIMD3(0, 1, 0))
    strip.prepareSave {}
    strip.settleForDrawing()
    #expect(strip.moving)
    strip.reset()
  }

  @Test func adjustmentReleaseDelaysTheHintAndDraggingRetiresIt() {
    let strip = strip()
    var count = 0
    strip.hint.begin(count: &count, now: .distantPast)
    strip.adjustmentChanged(true)
    #expect(strip.adjusting)
    let start = Date()
    strip.adjustmentChanged(false)
    #expect(!strip.adjusting && strip.hint.ready.timeIntervalSince(start) >= 3)
    strip.drawing = true
    strip.drag(20)
    #expect(!strip.held && strip.hint.arrow)
    strip.drawing = false
    strip.drag(20)
    #expect(!strip.hint.light)
    strip.reset()
  }

  @Test func saveUsesTheFlightDestinationAndTheNearestHeldStop() {
    let strip = strip()
    strip.adjust(by: 1)
    #expect(strip.saveStop == .kept)
    strip.drag(30)
    strip.drag(-110)
    #expect(strip.saveStop == .paper)
    strip.reset()
  }

  @Test(arguments: [CGFloat(0), 2.75, 12, 23.5, 24])
  func theRingKeepsItsInnerEdgeOnTheGlassAsItsWidthChanges(width: CGFloat) {
    let frame = CGRect(x: -24, y: -24, width: 422, height: 527)
    let shape = RotationBand(bandWidth: width, innerCornerRadius: 56)
    let band = shape.path(in: frame)
    let outline = shape.paths(in: frame).outline
    #expect(outline.boundingRect == CGRect(x: -width, y: -width, width: 374 + 2 * width, height: 479 + 2 * width))
    #expect(outline.contains(CGPoint(x: 187, y: 240), eoFill: true))
    #expect(!band.contains(CGPoint(x: 187, y: 240), eoFill: true))
    for edge in [
      (CGPoint(x: 0, y: 240), CGVector(dx: -1, dy: 0)),
      (CGPoint(x: 374, y: 240), CGVector(dx: 1, dy: 0)),
      (CGPoint(x: 187, y: 0), CGVector(dx: 0, dy: -1)),
      (CGPoint(x: 187, y: 479), CGVector(dx: 0, dy: 1)),
    ] {
      func contains(_ distance: CGFloat) -> Bool {
        let point = CGPoint(x: edge.0.x + distance * edge.1.dx, y: edge.0.y + distance * edge.1.dy)
        return band.contains(point, eoFill: true)
      }
      #expect(!contains(-0.25))
      #expect(contains(0.25) == (width > 0))
      #expect(contains(width - 0.25) == (width > 0))
      #expect(!contains(width + 0.25))
    }
  }

  @Test func closingTheRingKeepsItClosedThroughSpringReboundAndAllowsANewPull() {
    let strip = strip()
    strip.adjust(by: -1)
    #expect(!strip.showAdjustments)
    let start = CACurrentMediaTime()
    strip.advance(to: start + 0.25)
    #expect(strip.band == 0)
    strip.advance(to: start + 0.52)
    #expect(strip.travel > 0 && strip.band == 0 && !strip.showAdjustments)
    strip.advance(to: start + 1)
    strip.drag(12)
    strip.drag(66)
    #expect(strip.showAdjustments && strip.band > 0)
    strip.drag(20)
    #expect(!strip.showAdjustments && strip.band > 0)
    strip.reset()
    #expect(strip.showAdjustments)
  }

  @Test func aLateRenderHoldsTheLiveFaceUntilTheImagesArrive() {
    let strip = strip()
    strip.cache.prepare(.init(
      image: UIImage(), position: .init(zoom: 1, rotation: .zero, offset: .zero),
      lines: [], dots: [], paper: .white, accent: .red, photoAccent: .red, scale: 1))
    strip.adjust(by: 1)
    strip.waitForFaces()
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.moving && strip.settled == .tracing)
    strip.reset()
  }

  @Test(arguments: [true, false])
  func aHeldStripMovesWhileRenderingAndResumesAtTheFingerWhenReady(reduced: Bool) async {
    let strip = strip(reduced: reduced)
    strip.drag(20)
    strip.cache.prepare(.init(
      image: UIImage(), position: .init(zoom: 1, rotation: .zero, offset: .zero),
      lines: [], dots: [], paper: .white, accent: .red, photoAccent: .red, scale: 1))
    strip.waitForFaces()
    strip.drag(84)
    let distance = strip.travel
    #expect(distance > 162 && strip.settled == .tracing)
    #expect(strip.blend == SIMD3(0, 1, 0))
    while strip.cache.preparing { await Task.yield() }
    #expect(strip.cache.faces != nil)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.held && strip.travel == distance && strip.progress == distance / 108)
    #expect((strip.blend != nil) == reduced)
    strip.reset()
  }

  @Test func aRenderArrivingAfterTheSpringDissolvesFor150Milliseconds() {
    let strip = strip()
    strip.adjust(by: 1)
    strip.waitForFaces()
    let ready = CACurrentMediaTime() + 1
    strip.advance(to: ready)
    #expect(strip.blend == SIMD3(0, 1, 0))
    strip.advance(to: ready + 0.075)
    #expect(abs((strip.blend?.z ?? 0) - 0.5) < 0.01)
    strip.advance(to: ready + 0.2)
    #expect(strip.blend == nil && strip.settled == .kept && !strip.moving)
  }

  @Test func backgroundingResolvesAHoldAndAFlightWithoutWaitingForTheDisplay() {
    let strip = strip()
    strip.drag(30)
    strip.drag(103)
    strip.settleForBackground()
    #expect(strip.settled == .kept && !strip.held && !strip.moving)
    strip.adjust(by: -1)
    strip.settleForBackground()
    #expect(strip.settled == .tracing && !strip.moving)
  }

  @Test func failedSaveRestoresTracingAndBackgroundingCannotCancelItsCompletion() {
    let strip = strip()
    var called = false
    strip.prepareSave { called = true }
    strip.settleForBackground()
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(called && strip.settled == .paper)
    strip.cancelSave()
    #expect(!strip.saving && !strip.moving && strip.settled == .tracing)
  }

  private static let sideways = PhotoStripLayout(
    edge: .leading, pitch: 57, outward: 0, centerY: 300, crossedRuler: .leading)

  @Test(arguments: [(CGFloat(64), PhotoStop.kept), (10, .tracing), (-70, .paper)])
  func movingToAnotherEdgeEndsAPullAtItsNearestStopFromTheSameShareOfTheWay(pulled: CGFloat, stop: PhotoStop) {
    let strip = strip()
    strip.drag(0)
    strip.drag(pulled)
    let share = strip.travel / 108, band = strip.band
    strip.place(Self.sideways)
    #expect(!strip.held && strip.moving)
    #expect(abs(strip.travel / 57 - share) < 0.02 && abs(strip.band - band) < 0.5)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.settled == stop && strip.travel == CGFloat(stop.rawValue) * 57 && !strip.moving)
    #expect(strip.showAdjustments == (stop != .paper))
  }

  @Test(arguments: [sideways, nil])
  func aTurnUnderAPullEndsItAtTheStopItHadBeforeTheCanvasMoved(layout: PhotoStripLayout?) {
    let strip = strip()
    strip.setRim(-500)
    strip.drag(0)
    strip.drag(60)
    #expect(strip.selected == .kept)
    strip.setRim(-280)
    strip.place(layout)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.settled == .kept && strip.showAdjustments)
  }

  @Test func aPullTheSystemInterruptsEndsAtTheStopTheFingerWasAt() {
    let strip = strip()
    strip.setRim(-500)
    strip.drag(0)
    strip.drag(60)
    strip.setRim(-280)
    strip.cancel()
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.settled == .kept)
  }

  @Test func theFingerThatWasPullingCannotPullAtTheNewEdgeUntilItLifts() {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.drag(-300)
    #expect(!strip.held)
    strip.cancel()
    strip.drag(-300)
    #expect(strip.held)
    strip.reset()
  }

  @Test func aFoldThatMovesTheStripTwiceStillWaitsForTheFingerToLift() {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    strip.place(Self.sideways)
    strip.place(PhotoStripLayout())
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.drag(300)
    #expect(!strip.held)
    strip.release(300)
    strip.drag(300)
    #expect(strip.held)
    strip.reset()
  }

  @Test func aPullWorksAgainAfterTheStripWasHiddenUnderTheFinger() {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    strip.place(Self.sideways)
    strip.place(nil)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.drag(0)
    #expect(strip.held)
    strip.reset()
  }

  @Test func aFailedSaveLetsTheCardOutAgain() {
    let strip = strip(.kept)
    strip.slipIn(true)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.prepareSave {}
    strip.cancelSave()
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 0 && strip.settled == .kept)
  }

  @Test func aStripAtRestStaysAtItsStopWhenItsEdgeChanges() {
    let strip = strip(.kept)
    strip.place(Self.sideways)
    #expect(strip.settled == .kept && strip.travel == 114 && strip.progress == 2 && !strip.moving)
    strip.place(PhotoStripLayout())
    #expect(strip.travel == 216 && strip.layout.edge == .bottom)
  }

  @Test(arguments: [
    PhotoStripLayout(edge: .leading), PhotoStripLayout(pitch: 57),
  ])
  func aPullEndsWhenOnlyTheEdgeOrOnlyTheStepChanges(layout: PhotoStripLayout) {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    strip.place(layout)
    #expect(!strip.held)
    strip.reset()
  }

  @Test func reducedMotionReachesTheNearestStopOfAnotherEdgeInAShortFade() {
    let strip = PhotoStrip()
    strip.install(stop: .tracing, layout: .init(), reduced: true, animated: false)
    strip.drag(0)
    strip.drag(70)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 0.2)
    #expect(strip.settled == .kept && !strip.moving)
  }

  @Test func theCardHidesUntilTheCanvasHasTurnedAndThenComesOutAtTheNewEdge() {
    let strip = strip(.kept)
    let start = CACurrentMediaTime()
    strip.place(Self.sideways)
    #expect(strip.slip == 1)
    strip.advance(to: start + 0.3)
    #expect(strip.slip == 1)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 0 && strip.exposed == 114)
  }

  @Test func theCardComesOutByItselfAfterATurnAtRest() async throws {
    let strip = strip(.kept)
    strip.place(Self.sideways)
    for _ in 0..<200 where strip.slip > 0 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(strip.slip == 0)
  }

  @Test func aShortGlideStaysShortWhenTheEdgeChanges() {
    let strip = strip()
    strip.glide(to: .kept, duration: 0.12)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 0.2)
    #expect(!strip.moving && strip.travel == 114)
  }

  @Test func aSaveStillFinishesWhenTheEdgeChangesOnTheWay() {
    let strip = strip()
    var saves = 0
    strip.prepareSave { saves += 1 }
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(saves == 1 && strip.settled == .paper)
  }

  @Test func resizingAWindowKeepsThePullUnderTheFinger() {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    var layout = PhotoStripLayout()
    layout.outward = 0
    strip.place(layout)
    strip.drag(400)
    #expect(strip.held && strip.travel == 216)
    strip.reset()
  }

  @Test func noRoomHidesTheStripAtTheNearestStopAndRoomBringsItBack() {
    let strip = strip()
    strip.drag(0)
    strip.drag(70)
    strip.place(nil)
    #expect(!strip.visible && !strip.held)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.settled == .kept && strip.active)
    strip.place(PhotoStripLayout())
    #expect(strip.visible && strip.settled == .kept)
    strip.reset()
    strip.visible = true
    strip.place(nil)
    #expect(strip.visible)
  }

  @Test func theCrossedRulerSlipsTheCardInWithoutTheRingAndLetsItOutAtTheSameStop() {
    let strip = strip(.kept)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 1)
    let exposed = strip.exposed
    strip.adjustmentChanged(true, at: .trailing)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.exposed == exposed && !strip.holdsFeatureTips)
    strip.adjustmentChanged(false, at: .trailing)
    strip.adjustmentChanged(true, at: .leading)
    for _ in 0..<2 { strip.advance(to: CACurrentMediaTime() + 1) }
    #expect(strip.exposed == 0 && strip.band == 24 && strip.settled == .kept && strip.holdsFeatureTips)
    strip.drag(0)
    #expect(!strip.held)
    strip.adjustmentChanged(false, at: .leading)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.exposed == exposed && strip.settled == .kept && !strip.holdsFeatureTips)
  }

  @Test func slippingInEndsAPullAndAStrokeCannotLeaveTheCardHalfway() async throws {
    let strip = strip()
    strip.place(PhotoStripLayout(stopAtAutoTraceLevels: .tracing))
    strip.autoTraceLevelsOpen = false
    strip.drag(0)
    strip.drag(70)
    strip.autoTraceLevelsOpen = false
    #expect(strip.held)
    strip.autoTraceLevelsOpen = true
    #expect(!strip.held && strip.moving)
    strip.settleForDrawing()
    strip.drag(70)
    #expect(!strip.held)
    try await Task.sleep(for: .milliseconds(500))
    #expect(strip.settled == .kept && strip.exposed == 0)
    strip.place(Self.sideways)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.exposed == 114 && strip.settled == .kept)
    strip.reset()
    strip.autoTraceLevelsOpen = true
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 0)
  }

  @Test func theAutoTraceLevelsSlipTheCardInOnlyAtAStopWhereItReachesThem() {
    let strip = PhotoStrip()
    func advance() { strip.advance(to: CACurrentMediaTime() + 1) }
    strip.install(
      stop: .tracing, layout: PhotoStripLayout(stopAtAutoTraceLevels: .kept), reduced: false, animated: false)
    strip.autoTraceLevelsOpen = true
    advance()
    #expect(strip.slip == 0)
    strip.adjust(by: 1)
    advance()
    advance()
    #expect(strip.settled == .kept && strip.slip == 1)
    strip.autoTraceLevelsOpen = false
    advance()
    #expect(strip.settled == .kept && strip.slip == 0)
    strip.place(PhotoStripLayout())
    strip.autoTraceLevelsOpen = true
    advance()
    #expect(strip.slip == 0)
    strip.place(PhotoStripLayout(stopAtAutoTraceLevels: .kept))
    advance()
    #expect(strip.slip == 1)
    strip.place(PhotoStripLayout())
    advance()
    #expect(strip.slip == 0)
    strip.reset()
  }

  @Test func anotherStepLengthLetsTheCardOutAgain() {
    let strip = strip(.kept)
    strip.slipIn(true)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.place(PhotoStripLayout(pitch: 57))
    #expect(strip.slip == 0)
    strip.slipIn(true)
    strip.place(PhotoStripLayout())
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 0)
  }

  @Test func aNewPhotoStartsWithTheCardOutAndReadyToPull() {
    let strip = strip()
    strip.drag(0)
    strip.drag(20)
    strip.slipIn(true)
    strip.advance(to: CACurrentMediaTime() + 1)
    strip.reset()
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    #expect(strip.slip == 0)
    strip.drag(0)
    #expect(strip.held)
    strip.slipIn(true)
    strip.reset()
    strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 0)
  }

  @Test func theCardKeepsSlippingAfterTheStripHasSettled() {
    let strip = strip(.kept)
    let start = CACurrentMediaTime()
    strip.slipIn(true)
    strip.advance(to: start + 0.1)
    #expect(strip.slip > 0 && strip.slip < 1)
    strip.advance(to: CACurrentMediaTime() + 1)
    #expect(strip.slip == 1)
  }
}
