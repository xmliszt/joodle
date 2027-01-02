import CoreMotion
import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerPackTests {
  private let pouchSize = CGSize(width: 255, height: 300)

  @Test func pouchLightWaitsForFreshGravityOnEveryAppearance() {
    var readings: [Double] = []
    let samples = GravitySamples { readings.append($0?.x ?? 0) }
    func receive(_ x: Double, at time: TimeInterval) {
      samples.receive(CMAcceleration(x: x, y: 0, z: 0), at: time, smoothing: 0.3)
    }
    samples.start(after: 2)
    receive(-1, at: 1)
    receive(-1, at: 2)
    receive(.nan, at: 3)
    receive(0, at: 4)
    receive(1, at: .infinity)
    #expect(readings.isEmpty)
    receive(1, at: 5)
    receive(-1, at: 5)
    receive(-1, at: 4)
    #expect(readings == [1])
    samples.stop()
    #expect(readings == [1, 0])
    samples.start(after: 6)
    receive(-1, at: 6)
    receive(1, at: 7)
    #expect(readings == [1, 0, 1])
  }

  @Test func pouchLightSettlesAfterSharedGravityStopsChanging() {
    for orientation in [UIInterfaceOrientation.landscapeLeft, .landscapeRight] {
      var light = StickerLight()
      var updates = 0
      let samples = GravitySamples { gravity in
        guard let gravity else { return }
        let tilt = StickerTilt(x: gravity.x, y: gravity.y, z: gravity.z)
        if light.accept(tilt.pouchLight(in: orientation)) { updates += 1 }
      }
      func pitch(_ degrees: Double, at time: Int) {
        let angle = degrees * .pi / 180
        let x = orientation == .landscapeLeft ? cos(angle) : -cos(angle)
        samples.receive(CMAcceleration(x: x, y: 0, z: sin(angle)), at: Double(time), smoothing: 0.3)
      }
      pitch(4, at: 1)
      let first = light.value
      for time in 2...40 { pitch(1.2, at: time) }
      let angle = 1.2 * Double.pi / 180
      let expected = sin(angle) + 0.35 * (cos(angle) - 1)
      #expect(first != light.value)
      #expect(abs((light.value?.y ?? 0) - expected) <= 0.0001)
      let settled = updates
      for time in 41...100 { pitch(1.2, at: time) }
      #expect(updates == settled)
    }
  }

  @Test func dragAndReleaseKeepTheIncomingFinishMovingInTheSameDirection() {
    for direction in [-1, 1] {
      var track = StickerCarousel()
      let incoming = direction == 1 ? 1 : 4
      let sign = CGFloat(direction)
      for translation in [12.0, 45, 112] {
        track.track(translation: -sign * translation, stride: 180)
        let offset = StickerCarousel.distance(incoming, from: track.position)
        #expect(abs(offset * 180 - sign * (180 - translation)) < 0.001)
        #expect(track.target == 0)
      }
      let origin = track.position
      track.select(track.destination(velocity: 0, stride: 180), reduceMotion: false)
      #expect(track.position == origin)
      #expect(track.finish(at: track.target) == (direction == 1 ? .outline : .shiny))
      for sample in 1...20 {
        let previous = track.position
        track.settle(from: origin, fraction: CGFloat(sample) / 20)
        #expect(sign * (track.position - previous) >= 0)
        #expect(sign * track.position <= 1)
      }
      #expect(StickerCarousel.distance(incoming, from: track.position) == 0)
    }
  }

  @Test func repeatedSwipesCanCatchTheCurrentPositionAndWrap() {
    var track = StickerCarousel()
    track.select(4, reduceMotion: true)
    track.track(translation: -14, stride: 200)
    #expect(track.destination(velocity: -550, stride: 200) == 5)
    let start = track.position
    track.select(5, reduceMotion: false)
    track.settle(from: start, fraction: 0.25)
    let caught = track.position
    track.track(translation: 40, stride: 200)
    #expect(track.position == caught - 0.2)
    track.select(5, reduceMotion: true)
    #expect(track.finish(at: track.target) == .original)
    #expect(track.position == 5)
  }

  @Test func carouselTracksDragAndReleaseAcrossBothEnds() {
    for direction in [-1, 1] {
      var track = StickerCarousel()
      let start = direction == 1 ? 4 : 0
      track.select(start, reduceMotion: true)
      track.track(translation: CGFloat(-direction * 80), stride: 200)
      #expect(abs(track.position - (direction == 1 ? 4.4 : -0.4)) < 0.001)
      let origin = track.position
      track.select(track.destination(velocity: 0, stride: 200), reduceMotion: false)
      for step in 1...10 {
        track.settle(from: origin, fraction: CGFloat(step) / 10)
        #expect(direction == 1 ? track.position >= 4.4 : track.position <= -0.4)
      }
      #expect(track.position == (direction == 1 ? 5 : -1))
      #expect(track.finish(at: track.target) == (direction == 1 ? .original : .shiny))
    }
  }

  @Test func invertedInkMeetsTheSeamAtDifferentAngles() {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
      context.fill(CGRect(x: 32, y: 16, width: 64, height: 80))
    }
    let footprint = StickerFootprint(image: image.cgImage)
    for angle in [-15.0, 0, 15] {
      let limits = footprint.limits(angle: angle)
      let radians = abs(angle) * .pi / 180
      let rise = (0.375 * cos(radians) + 0.25 * sin(radians)) * 0.43 * 0.85
      #expect(abs(limits.minY - rise - 0.112) < 0.004)
      #expect(limits.maxY + (0.25 * cos(radians) + 0.25 * sin(radians)) * 0.43 * 0.85 <= 1)
    }
  }

  @Test func recentPileSkipsUnreadablePostersAndKeepsTwentyThumbnailsInOrder() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 408, height: 408), format: format)
    for index in 0..<22 {
      let sticker = SavedSticker(finish: .outline, number: index)
      let data = renderer.pngData { context in
        context.fill(CGRect(x: 0, y: 0, width: 50 + index * 12, height: 408))
      }
      try data.write(to: store.url(for: sticker))
    }
    let recent = try store.stickers()
    try Data().write(to: store.url(for: recent[1]))
    let pile = try await StickerPreview.loadPile(store: store)
    #expect(pile.count == 20)
    for (piece, sticker) in zip(pile, recent.filter({ $0.id != recent[1].id })) {
      let number = try #require(sticker.number)
      let width = piece.footprint.bounds(angle: 0).high.x / piece.footprint.width + 0.5
      #expect(abs(width - CGFloat(50 + number * 12) / 408) < 0.02)
      #expect(piece.poster.image.size.width == 256)
    }
  }

  private func piece(_ number: Int) throws -> StickerPiece {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
      context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    }
    let poster = try #require(StickerPoster(finish: .outline, frameCount: 1) { _ in image.cgImage })
    return StickerPiece(sticker: SavedSticker(finish: .outline, number: number), modified: nil,
                        poster: poster, footprint: StickerFootprint(strokeCount: number))
  }

  @Test(arguments: [1, 3])
  func stationaryReloadFillsVacatedCentersAfterBookDeletes(removed: Int) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let data = try #require(try piece(1).poster.image.pngData())
    for number in 1...(StickerContents.limit + removed) {
      try data.write(to: store.url(for: SavedSticker(finish: .outline, number: number)))
    }
    let contents = StickerContents()
    await contents.reload(store: store, reduceMotion: true)
    let before = contents.simulation.bodies
    let saved = try store.stickers()
    for sticker in saved.prefix(removed) {
      try FileManager.default.removeItem(at: store.url(for: sticker))
    }
    contents.invalidate()
    await contents.reload(store: store, reduceMotion: true)
    let bodies = contents.simulation.bodies
    #expect(bodies.map(\.id) == saved.dropFirst(removed).map(\.id))
    #expect(bodies.dropLast(removed).elementsEqual(before.dropFirst(removed)))
    #expect(Set(bodies.map(\.center)).count == StickerContents.limit)
  }

  @Test func stationaryAddsUseAvailableSpaceEvenAfterEviction() throws {
    let contents = StickerContents()
    for number in 1...45 {
      let previous = contents.simulation.bodies
      let added = try piece(number)
      contents.deposit(added, reduceMotion: true)
      let bodies = contents.simulation.bodies
      let first = try #require(bodies.first)
      #expect(first.id == added.id && first.velocity == .zero && first.angularVelocity == 0)
      #expect(bodies.count == min(20, number))
      #expect(bodies.map(\.id) == contents.posters.map(\.id))
      for (before, after) in zip(previous, bodies.dropFirst()) {
        #expect(before.id == after.id && before.center == after.center && before.angle == after.angle)
        #expect(before.footprint.acceleration == after.footprint.acceleration)
        #expect(hypot(first.center.x - after.center.x, first.center.y - after.center.y) > 0.06)
      }
    }
  }

  @Test(arguments: [4, 12])
  func settledResidentsFollowWallsOnHoverCancelAndDeposit(count: Int) throws {
    let contents = StickerContents()
    contents.replace(try (1...count).map(piece))
    let gravity = CGPoint(x: 0, y: 1)
    for _ in 0..<300 { _ = contents.simulation.advance(gravity: gravity, elapsed: 1 / 60) }
    #expect(contents.simulation.isResting(gravity: gravity))
    let settled = contents.simulation.bodies
    let width: CGFloat = count == 4 ? 0.29 : 0.25
    for cancel in [true, false] {
      contents.setOpen(true, reduceMotion: false)
      let hovering = contents.simulation.bodies
      #expect(contents.posters.map(\.id) == settled.map(\.id))
      #expect(hovering.map(\.id) == settled.map(\.id))
      #expect(hovering.allSatisfy { $0.footprint.width == width && $0.center.y == $0.limits.maxY })
      #expect(hovering.allSatisfy { $0.bounds == $0.footprint.bounds(angle: $0.angle) })
      if cancel {
        contents.setOpen(false, reduceMotion: false)
        #expect(contents.simulation.bodies == settled)
        for _ in 0..<60 { _ = contents.simulation.advance(gravity: gravity, elapsed: 1 / 60) }
      } else {
        contents.deposit(try piece(count + 1), reduceMotion: false)
        #expect(contents.simulation.bodies.dropFirst().elementsEqual(hovering))
        #expect(contents.simulation.bodies.first?.footprint.width == width)
        #expect(contents.simulation.bodies.first?.velocity.y == 0.9)
      }
    }
  }

  @Test func bookDeleteDuringLiftRejectsReleaseEvenAfterReload() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let data = try #require(try piece(1).poster.image.pngData())
    for number in 1...12 {
      try data.write(to: store.url(for: SavedSticker(finish: .outline, number: number)))
    }
    let contents = StickerContents()
    await contents.reload(store: store)
    let draft = StickerAnimationPreview()
    var insertion = StickerInsertion()
    insertion.lift(draft, contents: contents)
    insertion.hover(true, reduceMotion: true)
    #expect(insertion.phase == .lifting && contents.incomingWidth == 0.25)
    let newest = try #require(store.stickers().first)
    try FileManager.default.removeItem(at: store.url(for: newest))
    contents.invalidate()
    await contents.reload(store: store)
    #expect(contents.status == .loaded && contents.incomingWidth == 0.29)
    let mouth = StickerMouth(frame: CGRect(x: 30, y: 90, width: 240, height: 290))
    insertion.save(draft, trigger: .release(mouth.center(), mouth), image: UIImage(), store: {
      Issue.record("A stale release reached storage")
      return store
    })
    #expect(insertion.phase == .editing && !insertion.failed)
    #expect(try store.stickers().count == 11)
  }

  @Test func explicitReloadRechecksBytesWithUnchangedModificationDate() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = store.url(for: SavedSticker(finish: .outline, number: 1))
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    func replace(_ data: Data) throws {
      try data.write(to: url)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
    try replace(renderer.pngData { $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) })
    let contents = StickerContents()
    await contents.reload(store: store)
    let initial = try #require(contents.posters.first)
    let bodies = contents.simulation.bodies
    contents.invalidate()
    contents.didSave(loaded: true)
    await contents.reload(store: store)
    #expect(contents.posters.first?.poster.image === initial.poster.image)
    contents.invalidate()
    await contents.reload(store: store)
    #expect(contents.simulation.bodies == bodies)
    try replace(renderer.pngData { $0.fill(CGRect(x: 0, y: 0, width: 12, height: 64)) })
    contents.invalidate()
    await contents.reload(store: store)
    let replacement = try #require(contents.posters.first)
    #expect(replacement.modified == initial.modified && replacement.footprint.bounds(angle: 0).high.x < 0)
    try replace(Data())
    contents.invalidate()
    await contents.reload(store: store)
    #expect(contents.posters.isEmpty && contents.simulation.bodies.isEmpty)
  }

  @Test func pileRefreshChecksFilenameModificationAndReadability() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let sticker = SavedSticker(finish: .outline, number: 1)
    let url = store.url(for: sticker)
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
    try renderer.pngData { $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) }.write(to: url)
    let contents = StickerContents()
    await contents.reload(store: store)
    let initial = try #require(contents.posters.first)
    let center = contents.simulation.bodies.first?.center
    let modified = try #require(initial.modified).addingTimeInterval(5)
    try renderer.pngData { $0.fill(CGRect(x: 0, y: 0, width: 12, height: 64)) }.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    contents.invalidate()
    await contents.reload(store: store)
    let replacement = try #require(contents.posters.first)
    #expect(replacement.id == initial.id && replacement.poster.image !== initial.poster.image)
    #expect(replacement.footprint.bounds(angle: 0).high.x < 0)
    #expect(contents.simulation.bodies.first?.center == center)
    #expect(contents.simulation.bodies.first?.footprint == replacement.footprint)
    let renamed = store.directory.appending(path: "\(sticker.id.uuidString).1.original.png")
    try FileManager.default.moveItem(at: url, to: renamed)
    let loaded = try await StickerPreview.loadPile(store: store, reusing: contents.posters)
    let original = try #require(loaded.first)
    #expect(original.modified == replacement.modified && original.poster.backing != nil)
    #expect(original.poster.image !== replacement.poster.image)
    try Data().write(to: renamed)
    try FileManager.default.setAttributes([.modificationDate: modified.addingTimeInterval(5)], ofItemAtPath: renamed.path)
    #expect(try await StickerPreview.loadPile(store: store, reusing: loaded).isEmpty)
    try FileManager.default.removeItem(at: renamed)
    #expect(try await StickerPreview.loadPile(store: store, reusing: loaded).isEmpty)
  }

  @Test(arguments: [4, 12, 20])
  func insertionWaitsForSavedPileButNotAnimation(count: Int) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = try StickerCollection(container: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let data = try #require(try piece(1).poster.image.pngData())
    for number in 1...count {
      try data.write(to: store.url(for: SavedSticker(finish: .outline, number: number)))
    }
    let contents = StickerContents()
    let loading = Task { await contents.reload(store: store) }
    #expect(!contents.canInsert)
    await loading.value
    #expect(contents.status == .loaded && contents.canInsert)
    #expect(contents.posters.count == count)
    let residents = contents.posters.map(\.id)
    let draft = StickerAnimationPreview()
    #expect(draft.eligibility == nil && draft.addHint == "Adds a still sticker")
    contents.setOpen(true, reduceMotion: false)
    let width = contents.incomingWidth
    #expect(width == (count == 4 ? 0.29 : 0.25))
    #expect(contents.simulation.bodies.allSatisfy { $0.footprint.width == width })
    let incoming = try piece(count + 1)
    contents.invalidate()
    contents.deposit(incoming, reduceMotion: false)
    #expect(contents.posters.map(\.id) == [incoming.id] + residents.prefix(19))
    #expect(contents.simulation.bodies.allSatisfy { $0.footprint.width == width })
  }

  @Test func failedListingAllowsRetryAndOnlySuccessfulSavesAnnounce() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
    let store = try StickerCollection(container: directory)
    defer {
      preferences.removePersistentDomain(forName: directory.lastPathComponent)
      try? FileManager.default.removeItem(at: directory)
    }
    let data = try JSONEncoder().encode([PathData(points: [.zero])])
    let source = try #require(StickerSource(doodles: [Doodle(drawingData: data)], index: 0, ink: .blue, style: .light))
    let previews = try await StickerPreviews.render(source)
    let image = try #require(previews.images[.original])
    let original = try store.add(image, finish: .original, preferences: preferences)
    let backup = directory.appending(path: "Backup")
    try FileManager.default.moveItem(at: store.directory, to: backup)
    let contents = StickerContents()
    await contents.reload(store: store)
    #expect(contents.status == .failed && contents.canInsert)
    var draft = StickerAnimationPreview()
    var insertion = StickerInsertion()
    var spoken: [String] = []
    insertion.lift(draft, contents: contents)
    #expect(insertion.phase == .editing)
    func save(_ trigger: StickerInsertion.Trigger = .add) {
      insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                     announce: { spoken.append($0) })
    }
    save()
    #expect(insertion.failed && spoken.isEmpty)
    try FileManager.default.moveItem(at: backup, to: store.directory)
    await contents.reload(store: store)
    #expect(contents.status == .failed)
    save()
    save()
    let committed = insertion.finish()
    let retry = try #require(committed)
    #expect(insertion.finish() == nil)
    contents.invalidate()
    await contents.reload(store: store)
    #expect(contents.status == .loaded)
    #expect(Set(contents.posters.map(\.id)) == [original.id, retry.id])
    let success = String(localized: "Added to Joodle Stickers")
    #expect(spoken == [success])
    let mouth = StickerMouth(frame: CGRect(x: 30, y: 90, width: 240, height: 290))
    draft.complete(await draft.check(previews.animationDrawing), for: draft.id)
    #expect(throws: StickerAnimation.Failure.noMovement) { try draft.eligibility?.get() }
    insertion.lift(draft, contents: contents)
    insertion.hover(true, reduceMotion: true)
    save(.release(nil, mouth))
    #expect(spoken == [success])
    insertion.lift(draft, contents: contents)
    insertion.hover(true, reduceMotion: true)
    save(.release(mouth.center(), mouth))
    save(.release(mouth.center(), mouth))
    #expect(insertion.finish() != nil)
    save()
    #expect(spoken == [success, success, success])
    #expect(try store.stickers().count == 4)
  }

  @Test func depositSurvivesResizeEvictionAndRemovalByIdentity() throws {
    let contents = StickerContents()
    for count in 1...22 {
      let piece = try piece(count)
      let previous = contents.simulation.bodies
      let width: CGFloat = count <= 4 ? 0.43 : count <= 12 ? 0.29 : 0.25
      #expect(contents.incomingWidth == width)
      contents.deposit(piece, reduceMotion: false)
      let bodies = contents.simulation.bodies
      #expect(bodies.map(\.id) == contents.posters.map(\.id))
      #expect(bodies.count == min(20, count))
      #expect(bodies[0].id == piece.id)
      #expect(bodies[0].center == StickerSimulation.deposit)
      #expect(bodies[0].angle == StickerSimulation.depositAngle)
      #expect(bodies[0].velocity.y > 0)
      #expect(bodies.allSatisfy { $0.footprint.width == width })
      for (before, after) in zip(previous, bodies.dropFirst()) {
        #expect(before.id == after.id)
        #expect(before.footprint.acceleration == after.footprint.acceleration)
        #expect(before.center == after.center && before.velocity == after.velocity)
        #expect(before.angle == after.angle && before.balance == after.balance)
      }
      _ = contents.simulation.advance(gravity: CGPoint(x: 0.5, y: 0.8), elapsed: 1 / 60)
      let moved = contents.simulation.bodies
      #expect(moved[0].center.y > bodies[0].center.y)
      contents.deposit(piece, reduceMotion: false)
      #expect(contents.simulation.bodies == moved)
    }
    let kept = contents.simulation.bodies.filter { $0.id != contents.posters[5].id }
    contents.replace(contents.posters.filter { $0.id != contents.posters[5].id })
    #expect(contents.simulation.bodies == kept)
  }

  @Test func repeatedAddsKeepTheDraftAndReconcileWithBook() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let data = try JSONEncoder().encode([PathData(points: [.zero, CGPoint(x: 125, y: 54)])])
    let source = try #require(StickerSource(doodles: [Doodle(drawingData: data)], index: 0, ink: .blue, style: .light))
    let previews = try await StickerPreviews.render(source)
    var draft = StickerAnimationPreview()
    var insertion = StickerInsertion()
    let contents = StickerContents()
    for finish in [StickerFinish.original, .outline] {
      draft.select(finish)
      if finish == .outline {
        draft.complete(await draft.check(previews.animationDrawing), for: draft.id)
        draft.enabled = true
      }
      let image = try #require(previews.images[finish])
      let poster = try #require(StickerPoster(finish: finish, frameCount: 1) { _ in image.cgImage })
      for _ in 0..<2 {
        insertion.save(draft, image: image, strokeCount: previews.strokeCount, store: { store }, preferences: preferences)
      }
      if finish == .outline { insertion.insert() }
      let modified = insertion.modified
      let committed = insertion.finish()
      let saved = try #require(committed)
      #expect(insertion.phase == .editing && insertion.addition == nil)
      #expect(insertion.finish() == nil)
      #expect(saved.finish == finish && draft.ready == (finish == .outline))
      #expect(try Data(contentsOf: store.url(for: saved)) == (draft.selected?.png ?? image.pngData()))
      let footprint = StickerFootprint(image: image.cgImage, strokeCount: previews.strokeCount)
      contents.deposit(StickerPiece(sticker: saved, modified: modified, poster: poster, footprint: footprint), reduceMotion: true)
      let bodies = contents.simulation.bodies
      #expect(bodies[0].velocity == .zero && bodies[0].center != StickerSimulation.deposit)
      let loaded = try await StickerPreview.loadPile(store: store, preferences: preferences, reusing: contents.posters)
      #expect(loaded.first?.poster.image === poster.image)
      contents.replace(loaded)
      #expect(contents.simulation.bodies == bodies)
    }
    #expect(try store.stickers().count == 2)
    let newest = try #require(store.stickers().first)
    try store.remove(newest, preferences: preferences)
    let remaining = contents.simulation.bodies.last
    contents.replace(try await StickerPreview.loadPile(store: store, preferences: preferences))
    #expect(contents.simulation.bodies.count == 1)
    let reloaded = try #require(contents.simulation.bodies.first)
    #expect(reloaded.id == remaining?.id && reloaded.center == remaining?.center)
    #expect(reloaded.footprint.acceleration == remaining?.footprint.acceleration)
  }

  @Test func strokeCountSeparatesTravelBeforeContactRegardlessOfOrder() async throws {
    func piece(strokes: Int) async throws -> StickerFootprint {
      let line = PathData(points: [CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0)])
      let data = try JSONEncoder().encode(Array(repeating: line, count: strokes) + [PathData(points: [])])
      let source = try #require(StickerSource(doodles: [Doodle(drawingData: data)], index: 0, ink: .blue, style: .light))
      let previews = try await StickerPreviews.render(source)
      #expect(previews.strokeCount == strokes)
      let image = try #require(previews.images[.outline]?.cgImage)
      return StickerFootprint(image: image, strokeCount: previews.strokeCount)
    }
    let light = try await piece(strokes: 1)
    let heavy = try await piece(strokes: 31)
    #expect(light.limits(angle: 0) == heavy.limits(angle: 0))
    for pieces in [[light, heavy], [heavy, light]] {
      var pile = StickerSimulation()
      pile.resize(pieces)
      let start = pile.bodies
      for index in start.indices {
        pile.grab(at: start[index].center, size: pouchSize)
        pile.release(velocity: CGPoint(x: 0, y: -0.2))
      }
      #expect(pile.bodies.allSatisfy { $0.velocity.y == -0.2 })
      for _ in 0..<12 {
        let impact = pile.advance(gravity: CGPoint(x: 0, y: -0.8), elapsed: 1 / 60)
        #expect(!impact)
        #expect(pile.bodies.allSatisfy { $0.center.y > $0.limits.minY })
      }
      let fast = pieces.first == heavy ? 0 : 1
      let slow = 1 - fast
      let travel = start[fast].center.y - pile.bodies[fast].center.y
      #expect(travel > start[slow].center.y - pile.bodies[slow].center.y + 0.05)
      #expect(pile.bodies[slow].velocity.y - pile.bodies[fast].velocity.y > 0.45)
    }
  }

  @Test func accelerationIsBoundedAndContinuousAcrossCountsAndSmallTilts() {
    let values = (1...100).map { StickerFootprint(strokeCount: $0).acceleration }
    #expect(values.allSatisfy { (3.5...9).contains($0) })
    for (a, b) in zip(values, values.dropFirst()) {
      #expect(b >= a && b - a < 0.55)
    }
    #expect(StickerFootprint(strokeCount: Int.max).acceleration == values.last)
    for invalid in [Int.min, -1, 0] {
      #expect(StickerFootprint(strokeCount: invalid) == StickerFootprint())
    }
    func speed(_ tilt: CGFloat) -> CGFloat {
      var pile = StickerSimulation()
      pile.resize([StickerFootprint(strokeCount: Int.max)])
      _ = pile.advance(gravity: CGPoint(x: tilt, y: 0), elapsed: 1 / 60)
      return pile.bodies[0].velocity.x
    }
    #expect(speed(.nan) == 0 && speed(.infinity) == 0)
    #expect(speed(0.039) == 0 && speed(0.041) < 0.001)
    #expect(speed(-1) == -speed(1) && speed(1) == speed(2))
  }

  @Test func savedWeightsSurviveReloadAndMissingMetadataUsesTheStyledPoster() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let square = PathData(points: [.zero, CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 200), CGPoint(x: 0, y: 200), .zero])
    let data = try JSONEncoder().encode([square, PathData(points: [])])
    let source = try #require(StickerSource(doodles: [Doodle(drawingData: data)], index: 0, ink: .blue, style: .light))
    let previews = try await StickerPreviews.render(source)
    for finish in StickerFinish.allCases {
      let image = try #require(previews.images[finish])
      _ = try store.add(image, finish: finish, strokeCount: previews.strokeCount, preferences: preferences)
    }
    let request = StickerAnimationPreview(finish: .outline)
    let animation = try await request.check(previews.animationDrawing).get()
    let animated = try store.add(animation, preferences: preferences)
    let reloaded = try StickerCollection(container: container)
    let persisted = try #require(UserDefaults(suiteName: container.lastPathComponent))
    let pile = try await StickerPreview.loadPile(store: reloaded, preferences: persisted)
    #expect(pile.count == 6)
    #expect(pile.allSatisfy { $0.footprint.acceleration == 3.6 })
    try reloaded.remove(animated, preferences: preferences)
    #expect(animated.strokeCount(in: persisted) == nil)
    #expect(try reloaded.stickers().allSatisfy { $0.strokeCount(in: persisted) == 1 })
    preferences.removePersistentDomain(forName: container.lastPathComponent)
    let legacy = try await StickerPreview.loadPile(store: reloaded, preferences: persisted)
    #expect(legacy.count == 5)
    for piece in legacy {
      #expect(piece.footprint == StickerFootprint(image: piece.poster.image.cgImage))
      #expect((4.8...7.2).contains(piece.footprint.acceleration))
    }
    #expect(dot().acceleration < roundPiece().acceleration)
    #expect(roundPiece().acceleration < ring().acceleration)
  }

  @Test func twentyPiecesStartSpreadAcrossThePouchAndDragThroughEachOther() {
    var pile = StickerSimulation()
    pile.resize(Array(repeating: roundPiece(), count: 20))
    let start = pile.bodies
    #expect(start.count == 20)
    #expect(Set(start.map { Int($0.center.x * 4) }).count == 4)
    #expect(Set(start.map { Int($0.center.y * 6) }).count >= 4)
    #expect(start.allSatisfy { $0.footprint.width >= 0.24 })
    pile.grab(at: start[0].center, size: pouchSize)
    for other in start.dropFirst() {
      pile.drag(to: other.center)
      #expect(pile.bodies[0].center == other.center)
      let impact = pile.advance(gravity: .zero, elapsed: 1 / 60)
      #expect(!impact)
      #expect(pile.bodies.dropFirst() == start.dropFirst())
    }
    pile.release()
    let resting = pile.bodies
    for _ in 0..<60 {
      let impact = pile.advance(gravity: .zero, elapsed: 1 / 60)
      #expect(!impact)
    }
    #expect(pile.bodies == resting)
  }

  @Test func shallowTiltMovesLightPiecesToTheWallRegardlessOfNeighbors() {
    let up = CGPoint(x: 0, y: -0.065)
    let light = StickerFootprint(strokeCount: 1)
    var travel: [CGFloat] = []
    for neighbor in [light, StickerFootprint(strokeCount: 31)] {
      var pile = StickerSimulation()
      pile.resize([light, neighbor])
      let start = pile.bodies[0].center.y
      for _ in 0..<120 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
      travel.append(start - pile.bodies[0].center.y)
      #expect(!pile.isResting(gravity: up))
      for _ in 0..<1800 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
      #expect(pile.bodies.allSatisfy { $0.center.y == $0.limits.minY })
      #expect(pile.isResting(gravity: up))
    }
    #expect(travel[0] > 0.04)
    #expect(travel[0] == travel[1])
  }

  @Test func crossingTheDeadBandWakesNeutralAndSupportedPieces() {
    for count in [1, 20] {
      var pile = StickerSimulation()
      pile.resize(Array(repeating: StickerFootprint(strokeCount: 1), count: count))
      let y: CGFloat = count == 1 ? 0 : 0.8
      let quiet = CGPoint(x: 0.039, y: y)
      for _ in 0..<300 { _ = pile.advance(gravity: quiet, elapsed: 1 / 60) }
      #expect(pile.isResting(gravity: quiet))
      let right = CGPoint(x: 0.05, y: y)
      #expect(!pile.isResting(gravity: right))
      for _ in 0..<4200 { _ = pile.advance(gravity: right, elapsed: 1 / 60) }
      #expect(pile.bodies.allSatisfy { $0.center.x == $0.limits.maxX })
      #expect(pile.isResting(gravity: right))
      let left = CGPoint(x: -0.05, y: y)
      #expect(!pile.isResting(gravity: left))
      _ = pile.advance(gravity: left, elapsed: 1 / 60)
      #expect(pile.bodies.allSatisfy { $0.center.x < $0.limits.maxX })
    }
  }

  @Test func steadyAndDiagonalPilesSettleAndWake() {
    let down = CGPoint(x: 0, y: 1)
    let up = CGPoint(x: 0, y: -1)
    let diagonal = CGPoint(x: 0.6, y: 0.8)
    for count in [4, 6, 20] {
      var pile = StickerSimulation()
      pile.resize(Array(repeating: StickerFootprint(), count: count))
      let path = [down, up, .zero, CGPoint(x: 1, y: 0), .zero, CGPoint(x: -1, y: 0), .zero, diagonal]
      for gravity in path.prefix(count == 4 ? 1 : path.count) {
        for _ in 0..<600 { _ = pile.advance(gravity: gravity, elapsed: 1 / 60) }
        #expect(pile.isResting(gravity: gravity))
        let stopped = pile.bodies
        var impacts = 0
        for _ in 0..<120 {
          if pile.advance(gravity: gravity, elapsed: 1 / 60) { impacts += 1 }
        }
        #expect(impacts == 0)
        #expect(pile.bodies == stopped)
      }
      let start = pile.bodies
      #expect(!pile.isResting(gravity: up))
      for _ in 0..<60 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
      #expect(pile.bodies != start)
    }
  }

  @Test func loadingThePackStaysQuietUntilATiltGrabOrDeposit() {
    var pile = StickerSimulation()
    let first = (id: UUID(), footprint: roundPiece())
    pile.resize([first])
    for _ in 0..<180 { _ = pile.advance(gravity: CGPoint(x: 0, y: 1), elapsed: 1 / 60) }
    #expect(!pile.canSound)
    _ = pile.advance(gravity: CGPoint(x: 0, y: -1), elapsed: 1 / 60)
    #expect(pile.canSound)
    let second = (id: UUID(), footprint: roundPiece())
    pile.resize([second])
    #expect(!pile.canSound)
    pile.grab(at: pile.bodies[0].center, size: CGSize(width: 68, height: 80))
    #expect(pile.canSound)
    pile.resize([first])
    #expect(!pile.canSound)
    pile.resize([second, first], dropping: second.id)
    #expect(pile.canSound)
  }

  @Test func inversionMovesToOppositeWallWithoutReturningToAnAnchor() {
    var pile = StickerSimulation()
    pile.resize(Array(repeating: StickerFootprint(), count: 1))
    let down = StickerTilt(x: 0, y: -1, z: 0).gravity(in: .portrait)
    let up = StickerTilt(x: 0, y: 1, z: 0).gravity(in: .portrait)
    func impacts(_ gravity: CGPoint, frames: Int) -> Int {
      var count = 0
      for _ in 0..<frames {
        if pile.advance(gravity: gravity, elapsed: 1 / 60) { count += 1 }
      }
      return count
    }
    #expect(impacts(down, frames: 120) == 0)
    #expect(pile.bodies[0].center.y == pile.bodies[0].limits.maxY)
    #expect(impacts(up, frames: 120) == 1)
    #expect(pile.bodies[0].center.y == pile.bodies[0].limits.minY)
    #expect(impacts(up, frames: 240) == 0)
    #expect(pile.bodies[0].velocity == .zero)
    #expect(impacts(CGPoint(x: 1, y: 0), frames: 120) == 1)
    #expect(pile.bodies[0].center.x == pile.bodies[0].limits.maxX)
    #expect(impacts(down, frames: 120) == 1)
    let stopped = pile.bodies
    pile.resize(Array(repeating: StickerFootprint(), count: 1))
    #expect(impacts(.zero, frames: 120) == 0)
    #expect(pile.bodies == stopped)
  }

  @Test func simultaneousImpactsCoalesceAndElapsedTimeIsBounded() {
    var pile = StickerSimulation()
    pile.resize(Array(repeating: StickerFootprint(), count: 2))
    let up = CGPoint(x: 0, y: -1)
    let original = pile.bodies
    let impact = pile.advance(gravity: up, elapsed: 60)
    #expect(!impact)
    #expect(original[0].center.y - pile.bodies[0].center.y < 0.01)
    var impacts = 0
    for _ in 0..<120 {
      if pile.advance(gravity: up, elapsed: 1 / 60) { impacts += 1 }
    }
    #expect(impacts == 1)
    pile.resize(Array(repeating: StickerFootprint(), count: 20))
    for frame in 0..<360 {
      let angle = Double(frame) / 40
      _ = pile.advance(gravity: CGPoint(x: cos(angle), y: sin(angle)), elapsed: 1 / 60)
      #expect(pile.bodies.allSatisfy {
        ($0.limits.minX...$0.limits.maxX).contains($0.center.x) && ($0.limits.minY...$0.limits.maxY).contains($0.center.y)
          && abs($0.angle) <= 48 && abs($0.angularVelocity) <= 360
      })
    }
  }

  private func roundPiece() -> StickerFootprint {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128))
    let image = renderer.image { $0.cgContext.fillEllipse(in: CGRect(x: 8, y: 8, width: 112, height: 112)) }
    return StickerFootprint(image: image.cgImage)
  }

  @Test func incomingComicCannotAdvanceToPuffyDuringSettle() {
    var track = StickerCarousel()
    track.select(2, reduceMotion: false)
    track.settle(from: 0, fraction: 0.065 / 0.25)
    #expect(StickerCarousel.distance(2, from: track.position) > 0)
    #expect(track.adjacentPage(1) == nil)
    #expect(track.adjacentPage(-1) == nil)
    track.settle(from: 0, fraction: 1)
    #expect(track.finish(at: track.target) == .comic)
    #expect(track.adjacentPage(1) == 3)
    #expect(track.adjacentPage(-1) == 1)
  }

  private func dot() -> StickerFootprint {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { context in
      context.fill(CGRect(x: 61, y: 61, width: 6, height: 6))
    }
    return StickerFootprint(image: image.cgImage)
  }

  @Test func tinyInkHasAFortyFourPointTargetWithoutChangingItsWallsOrDragOffset() {
    var pile = StickerSimulation()
    pile.resize([dot()])
    let body = pile.bodies[0]
    let velocity = CGPoint(x: 1, y: 0)
    pile.grab(at: CGPoint(x: body.center.x + 23 / pouchSize.width, y: body.center.y), size: pouchSize)
    pile.release(velocity: velocity)
    #expect(pile.bodies[0] == body)
    let touch = CGPoint(x: body.center.x + 10 / pouchSize.width, y: body.center.y)
    pile.grab(at: touch, size: pouchSize)
    pile.drag(to: CGPoint(x: touch.x, y: touch.y - 0.2))
    pile.release()
    #expect(abs(pile.bodies[0].center.x - body.center.x) < 0.001)
    #expect(abs(pile.bodies[0].center.y - body.center.y + 0.2) < 0.001)
    #expect(pile.bodies[0].velocity == .zero)
    #expect(pile.bodies[0].limits == body.limits)
    #expect(body.limits.minX < 0.03)
    let corner = CGPoint(x: body.center.x - 21 / pouchSize.width, y: pile.bodies[0].center.y + 21 / pouchSize.height)
    pile.grab(at: corner, size: pouchSize)
    pile.release(velocity: velocity)
    #expect(pile.bodies[0].velocity == velocity)
  }

  @Test func releasedDotKeepsItsFullTargetAtTheBottomLeftCorner() {
    var pile = StickerSimulation()
    pile.resize([dot()])
    pile.grab(at: pile.bodies[0].center, size: pouchSize)
    pile.drag(to: CGPoint(x: 0, y: 1))
    pile.release()
    let body = pile.bodies[0]
    let velocity = CGPoint(x: 1, y: 0)
    for point in [CGPoint(x: 45, y: 270), CGPoint(x: 30, y: 255)] {
      pile.grab(at: CGPoint(x: point.x / pouchSize.width, y: point.y / pouchSize.height), size: pouchSize)
      pile.release(velocity: velocity)
      #expect(pile.bodies[0] == body)
    }
    let touch = CGPoint(x: body.center.x + 30 / pouchSize.width, y: body.center.y - 30 / pouchSize.height)
    pile.grab(at: touch, size: pouchSize)
    pile.drag(to: CGPoint(x: touch.x + 0.1, y: touch.y - 0.1))
    pile.release()
    #expect(abs(pile.bodies[0].center.x - body.center.x - 0.1) < 0.001)
    #expect(abs(pile.bodies[0].center.y - body.center.y + 0.1) < 0.001)
    #expect(pile.bodies[0].velocity == .zero)
  }

  @Test func nearerInkBeatsTheNearerCenter() {
    var pile = StickerSimulation()
    pile.resize([roundPiece(), dot()])
    let size = CGSize(width: 68, height: 80)
    let right = pile.bodies[1].center
    pile.grab(at: CGPoint(x: right.x - 12 / size.width, y: right.y), size: size)
    pile.release(velocity: CGPoint(x: 1, y: 0))
    #expect(pile.bodies[0].velocity.x == 1)
    #expect(pile.bodies[1].velocity == .zero)
  }

  @Test func overlappingTargetsPreferTheNearestInkInPoints() {
    var pile = StickerSimulation()
    pile.resize([dot(), dot()])
    let size = CGSize(width: 68, height: 80)
    let right = pile.bodies[1].center
    pile.grab(at: CGPoint(x: right.x - 10 / size.width, y: right.y), size: size)
    pile.release(velocity: CGPoint(x: 1, y: 0))
    #expect(pile.bodies[0].velocity == .zero)
    #expect(pile.bodies[1].velocity.x == 1)
  }

  @Test func directInkWinsOverAnEarlierExpandedTarget() {
    var pile = StickerSimulation()
    var piece = roundPiece()
    piece.width = 0.6
    pile.resize([dot(), piece])
    let size = CGSize(width: 68, height: 80)
    let right = pile.bodies[1].center
    pile.grab(at: CGPoint(x: right.x - 17 / size.width, y: right.y), size: size)
    pile.release(velocity: CGPoint(x: 1, y: 0))
    #expect(pile.bodies[0].velocity == .zero)
    #expect(pile.bodies[1].velocity.x == 1)
  }

  @Test func rotatedInkFollowsThePosterInsteadOfTheCanvasCenter() {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { context in
      context.fill(CGRect(x: 88, y: 56, width: 16, height: 16))
    }
    let footprint = StickerFootprint(image: image.cgImage)
    #expect(footprint.containsInk(at: CGPoint(x: 0, y: 0.091375), angle: 90))
    #expect(!footprint.containsInk(at: CGPoint(x: 0.1075, y: 0), angle: 90))
  }

  private func ring() -> StickerFootprint {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { context in
      context.cgContext.setLineWidth(12)
      context.cgContext.strokeEllipse(in: CGRect(x: 12, y: 12, width: 104, height: 104))
    }
    return StickerFootprint(image: image.cgImage)
  }

  @Test func ringOnlyGrabsOnInk() {
    var pile = StickerSimulation()
    pile.resize([ring()])
    let body = pile.bodies[0]
    let velocity = CGPoint(x: 1, y: 0)
    pile.grab(at: body.center, size: pouchSize)
    pile.release(velocity: velocity)
    #expect(pile.bodies[0] == body)
    pile.grab(at: CGPoint(x: body.center.x + 0.175, y: body.center.y), size: pouchSize)
    pile.release(velocity: velocity)
    #expect(pile.bodies[0].velocity == velocity)
  }

  @Test func inkBehindTheHoleWinsAndInkOnTopKeepsPriority() {
    var pile = StickerSimulation()
    let tiny = dot()
    pile.resize([tiny, tiny])
    let second = pile.bodies[1].center
    pile.grab(at: pile.bodies[0].center, size: pouchSize)
    pile.drag(to: CGPoint(x: second.x - 0.06, y: second.y))
    pile.release()
    pile.resize([ring(), tiny])
    pile.grab(at: second, size: pouchSize)
    pile.release(velocity: CGPoint(x: 1, y: 0))
    #expect(pile.bodies[0].velocity == .zero)
    #expect(pile.bodies[1].velocity.x == 1)
    pile.resize([roundPiece(), tiny])
    pile.grab(at: second, size: pouchSize)
    pile.release(velocity: CGPoint(x: -1, y: 0))
    #expect(pile.bodies[0].velocity.x == -1)
    #expect(pile.bodies[1].velocity.x == 1)
  }

  @Test func neighboringCardsMoveOneSlotThroughEitherWrap() throws {
    for direction in [-1, 1] {
      var track = StickerCarousel()
      for _ in 0..<11 {
        let origin = track.position
        let page = try #require(track.adjacentPage(direction))
        let incoming = track.finish(at: page)
        track.select(page, reduceMotion: false)
        track.settle(from: origin, fraction: 0.25)
        #expect((track.position - origin) * CGFloat(direction) > 0)
        #expect(abs(track.position - origin) < 1)
        track.settle(from: origin, fraction: 1)
        #expect(track.position == origin + CGFloat(direction))
        #expect(track.finish(at: track.target) == incoming)
      }
    }
  }

  @Test func transparentCornerMissesAndInkReleasesWithoutMomentumWhenMotionIsOff() {
    var pile = StickerSimulation()
    pile.resize([roundPiece()])
    let body = pile.bodies[0]
    let far = CGPoint(x: -2, y: 2)
    pile.grab(at: CGPoint(x: body.center.x + 0.18, y: body.center.y + 0.15), size: pouchSize)
    pile.drag(to: far)
    #expect(pile.bodies[0] == body)
    pile.grab(at: CGPoint(x: body.center.x + 0.05, y: body.center.y), size: pouchSize)
    pile.drag(to: CGPoint(x: 0.55, y: 0.5))
    #expect(pile.bodies[0].center == CGPoint(x: 0.5, y: 0.5))
    pile.drag(to: far)
    pile.release()
    #expect(pile.bodies[0].center == CGPoint(x: body.limits.minX, y: body.limits.maxY))
    #expect(pile.bodies[0].velocity == .zero)
    #expect(pile.bodies[0].angularVelocity == 0)
  }

  @Test func offCenterFlickSpinsPassesThroughAndBouncesOnlyAtTheWall() {
    var pile = StickerSimulation()
    pile.resize(Array(repeating: roundPiece(), count: 2))
    let start = pile.bodies[0].center
    pile.grab(at: CGPoint(x: start.x, y: start.y - 0.08), size: pouchSize)
    pile.drag(to: CGPoint(x: start.x, y: start.y - 0.15))
    pile.release(velocity: CGPoint(x: 90, y: 0))
    #expect(pile.bodies[0].velocity.x == 3)
    #expect(pile.bodies[0].angularVelocity > 0)
    var impacts = 0
    let other = pile.bodies[1]
    var crossed = false
    for _ in 0..<180 {
      if pile.advance(gravity: .zero, elapsed: 1 / 60) {
        #expect(crossed)
        #expect(pile.bodies[0].velocity.x < 0)
        impacts += 1
      }
      if pile.bodies[0].center.x > other.center.x { crossed = true }
      #expect(pile.bodies[1] == other)
    }
    #expect(crossed)
    #expect(impacts == 1)
    #expect(pile.isResting(gravity: .zero))
    #expect(pile.bodies.allSatisfy { $0.velocity == .zero && $0.angularVelocity == 0 })
  }

  @Test func offCenterWallContactAndTiltFollowInterfaceOrientation() {
    for orientation in [UIInterfaceOrientation.portrait, .landscapeLeft, .landscapeRight] {
      var pile = StickerSimulation()
      pile.resize([StickerFootprint()])
      let tilt = StickerTilt(x: 0, y: -1, z: 0)
      let gravity = tilt.gravity(in: orientation)
      let start = pile.bodies[0].center
      pile.grab(at: start, size: pouchSize)
      pile.release(velocity: CGPoint(x: gravity.x * 2, y: gravity.y * 2))
      var impactSpin: CGFloat = 0
      for _ in 0..<180 {
        if pile.advance(gravity: gravity, elapsed: 1 / 60) { impactSpin = pile.bodies[0].angularVelocity }
      }
      #expect(abs(impactSpin) > 20)
      #expect(pile.isResting(gravity: gravity))
      let settled = pile.bodies[0]
      if orientation == .portrait { #expect(settled.center.y == settled.limits.maxY) }
      if orientation == .landscapeLeft { #expect(settled.center.x == settled.limits.minX) }
      if orientation == .landscapeRight { #expect(settled.center.x == settled.limits.maxX) }
    }
  }

  @Test func paperTurnsIndependentlyAndCoastsAfterImpact() {
    var pile = StickerSimulation()
    pile.resize(Array(repeating: roundPiece(), count: 2))
    let down = CGPoint(x: 0, y: 1)
    let up = CGPoint(x: 0, y: -1)
    for _ in 0..<120 { _ = pile.advance(gravity: down, elapsed: 1 / 60) }
    let start = pile.bodies
    for _ in 0..<24 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    let falling = pile.bodies
    #expect(falling[0].center.y < falling[1].center.y)
    #expect(falling[0].angle > start[0].angle + 3)
    #expect(falling[1].angle < start[1].angle - 3)
    #expect(falling[0].angularVelocity > 0 && falling[1].angularVelocity < 0)
    for _ in 0..<18 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    let contact = pile.bodies
    #expect(contact[0].angularVelocity < 0 && contact[1].angularVelocity > 0)
    for _ in 0..<90 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    #expect(pile.isResting(gravity: up))
    #expect(pile.bodies[0].angle != contact[0].angle)
    #expect(pile.bodies.allSatisfy { $0.angularVelocity == 0 && $0.center.y == $0.limits.minY })
  }

  @Test func fullPileSettlesAfterFlickAndWakesForNewGravity() {
    var pile = StickerSimulation()
    pile.resize((0..<20).map { StickerFootprint(strokeCount: 1 + $0 * 5) })
    let down = CGPoint(x: 0, y: 1)
    pile.grab(at: pile.bodies[4].center, size: pouchSize)
    pile.release(velocity: CGPoint(x: 0.75, y: 1.2))
    var sideways = false
    for _ in 0..<180 {
      _ = pile.advance(gravity: down, elapsed: 1 / 60)
      if pile.bodies.prefix(4).contains(where: { abs($0.velocity.x) > 0.05 }) { sideways = true }
    }
    #expect(!sideways)
    #expect(pile.isResting(gravity: down))
    let stopped = pile.bodies
    var impacts = 0
    for _ in 0..<240 {
      if pile.advance(gravity: CGPoint(x: 0.005, y: 1), elapsed: 1 / 60) { impacts += 1 }
    }
    #expect(impacts == 0)
    #expect(pile.bodies == stopped)
    for gravity in [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0)] {
      #expect(!pile.isResting(gravity: gravity))
      for _ in 0..<300 { _ = pile.advance(gravity: gravity, elapsed: 1 / 60) }
      #expect(pile.isResting(gravity: gravity))
      #expect(pile.bodies.allSatisfy { $0.velocity == .zero && $0.angularVelocity == 0 })
    }
    #expect(pile.bodies.contains { $0.center.x == $0.limits.minX })
    #expect(pile.bodies != stopped)
  }

  @Test(arguments: [false, true])
  func tabletPanKeepsItsAxisWhileTheArmMoves(eligible: Bool) {
    let origin = CGPoint(x: 0, y: 44)
    func layout(_ size: CGSize, arm: Bool) -> StickerEditorLayout {
      StickerEditorLayout(size: size, regular: true, eligible: arm, tip: false, windowOrigin: origin,
                          padInsets: EdgeInsets(top: 44, leading: 0, bottom: 20, trailing: 0))
    }
    let portrait = layout(CGSize(width: 820, height: 1116), arm: eligible)
    let landscape = layout(CGSize(width: 1180, height: 756), arm: eligible)
    #expect(portrait.viewport != landscape.viewport)
    #expect(portrait.viewport != layout(CGSize(width: 748, height: 1116), arm: eligible).viewport)
    for before in [portrait, landscape] {
      let after = layout(before.viewport.frame.size, arm: !eligible)
      #expect(before.viewport == after.viewport)
      #expect(before.pouch.midX != after.pouch.midX)
      #expect((before.carousel.minX != after.carousel.minX) == before.vertical)
      let start = CGPoint(x: before.carousel.midX, y: before.carousel.midY + origin.y)
      let local = CGPoint(x: start.x - before.carousel.minX, y: start.y - origin.y - before.carousel.minY)
      let contact = StickerGesture.Contact(startInWindow: start, slot: before.slot(at: local))
      #expect(contact.slot == 0)
      let point = before.vertical ? CGPoint(x: start.x, y: start.y + 41) : CGPoint(x: start.x + 41, y: start.y)
      let delta = contact.translation(to: point)
      #expect(delta == (before.vertical ? CGPoint(x: 0, y: 41) : CGPoint(x: 41, y: 0)))
      #expect(StickerGesture.Route.resolve(delta, vertical: after.vertical, current: nil,
                                           fromCenter: contact.slot == 0, overPouch: false) == .swipe)
      let mouth = StickerMouth(frame: after.pouch)
      for depth in [0.2, 0.5, 0.9] {
        let drop = mouth.position(CGPoint(x: 0.5, y: depth))
        let window = CGPoint(x: drop.x, y: drop.y + origin.y)
        let location = after.position(inWindow: window)
        #expect(abs(location.y - drop.y) < 0.001)
        let over = mouth.accepts(location, opened: false)
        #expect(over)
        #expect(StickerGesture.Route.resolve(contact.translation(to: window), vertical: after.vertical, current: nil,
                                             fromCenter: true, overPouch: over) == .lift)
      }
    }
  }

  @Test func phonePanUsesTouchDownEvenWhenUIKitDeliversOnlyTheFinalPoint() {
    let layout = StickerEditorLayout(size: CGSize(width: 375, height: 647), regular: false, eligible: true,
                                     tip: false, windowOrigin: CGPoint(x: 0, y: 20))
    let contact = StickerGesture.Contact(startInWindow: CGPoint(x: 187.5, y: 520.5), slot: 0)
    let swipe = contact.translation(to: CGPoint(x: 120.5, y: 522))
    #expect(StickerGesture.Route.resolve(swipe, vertical: layout.vertical, current: nil,
                                         fromCenter: true, overPouch: false) == .swipe)
    let release = CGPoint(x: 172.5, y: 213.5)
    let delta = contact.translation(to: release)
    let over = StickerMouth(frame: layout.pouch).accepts(layout.position(inWindow: release), opened: false)
    #expect(delta == CGPoint(x: -15, y: -307))
    #expect(over)
    #expect(StickerGesture.Route.resolve(delta, vertical: layout.vertical, current: nil,
                                         fromCenter: true, overPouch: over) == .lift)
  }

  @Test func centerSwipeCanBecomeADropWithoutChangingTheSelectedFinish() {
    for vertical in [true, false] {
      let layout = StickerEditorLayout(size: vertical ? CGSize(width: 820, height: 1120) : CGSize(width: 375, height: 647),
                                       regular: vertical, eligible: true, tip: false)
      let start = vertical ? CGPoint(x: 495, y: 472) : CGPoint(x: 245, y: 460)
      let end = vertical ? CGPoint(x: 330, y: 751) : CGPoint(x: 60, y: 380)
      let local = CGPoint(x: start.x - layout.carousel.minX, y: start.y - layout.carousel.minY)
      #expect(layout.carousel.contains(start))
      #expect(layout.slot(at: local) == 0)
      #expect(layout.position(inWindow: start) == start)
      let mouth = StickerMouth(frame: layout.pouch)
      #expect(mouth.accepts(end, opened: false))
      let delta = CGPoint(x: end.x - start.x, y: end.y - start.y)
      let swipe = StickerGesture.Route.resolve(delta, vertical: vertical, current: nil, fromCenter: true, overPouch: false)
      #expect(swipe == .swipe)
      var track = StickerCarousel()
      track.select(1, reduceMotion: false)
      track.settle(from: 0, fraction: 0.55)
      track.track(translation: vertical ? delta.y : delta.x, stride: layout.stride)
      #expect(StickerGesture.Route.resolve(.zero, vertical: vertical, current: nil, fromCenter: true, overPouch: true) == .lift)
      for route in [nil, swipe] {
        #expect(StickerGesture.Route.resolve(delta, vertical: vertical, current: route, fromCenter: true, overPouch: true) == .lift)
      }
      #expect(StickerGesture.Route.resolve(.zero, vertical: vertical, current: .lift, fromCenter: true, overPouch: false) == .lift)
      track.select(track.target, reduceMotion: true)
      #expect(track.target == 1 && track.position == 1 && !track.dragging)
      #expect(track.finish(at: track.target) == .outline)
    }
  }

  @Test func onlyTheCenterCanLiftAndEitherNeighborCanSwipe() {
    for vertical in [true, false] {
      let layout = StickerEditorLayout(size: vertical ? CGSize(width: 820, height: 1120) : CGSize(width: 375, height: 647),
                                       regular: vertical, eligible: true, tip: false)
      #expect(StickerGesture.Route.resolve(.zero, vertical: vertical, current: nil, fromCenter: true, overPouch: false) == nil)
      for direction in [-1.0, 1.0] {
        let offset = direction * (vertical ? layout.carousel.height : layout.carousel.width) * 0.42
        let point = CGPoint(x: layout.carousel.width / 2 + (vertical ? 0 : offset),
                            y: layout.carousel.height / 2 + (vertical ? offset : 0))
        #expect(layout.slot(at: point) == Int(direction))
        let swipe = CGPoint(x: vertical ? 1 : direction * 8, y: vertical ? direction * 8 : 1)
        let lift = CGPoint(x: vertical ? -7 : direction * 8, y: vertical ? direction * 8 : -7)
        #expect(StickerGesture.Route.resolve(swipe, vertical: vertical, current: nil, fromCenter: true, overPouch: false) == .swipe)
        #expect(StickerGesture.Route.resolve(lift, vertical: vertical, current: nil, fromCenter: true, overPouch: false) == .lift)
        #expect(StickerGesture.Route.resolve(lift, vertical: vertical, current: nil, fromCenter: false, overPouch: true) == .swipe)
      }
    }
  }

  @Test(arguments: [false, true])
  func padCarouselFollowsWindowShapeAndKeepsFinishesReachable(eligible: Bool) {
    let insets = EdgeInsets(top: 44, leading: 0, bottom: 20, trailing: 0)
    for (width, height, vertical) in [(820, 1180, false), (1180, 820, true), (460, 480, false),
                                      (568, 515, true), (640, 672, false), (350, 800, false)] {
      let size = CGSize(width: CGFloat(width), height: CGFloat(height) - insets.top - insets.bottom)
      for tip in [false, true] {
        let layout = StickerEditorLayout(size: size, regular: width >= 600, eligible: eligible, tip: tip, padInsets: insets)
        let other = StickerEditorLayout(size: size, regular: width >= 600, eligible: !eligible, tip: tip, padInsets: insets)
        #expect(layout.pouch.size == other.pouch.size)
        let frame = layout.carousel
        #expect(layout.vertical == vertical)
        #expect(layout.side >= 44 && layout.edge >= 44)
        #expect(!layout.pouch.intersects(frame))
        #expect(!eligible || !layout.arm.intersects(frame))
        if vertical {
          #expect(frame.minY == -insets.top)
          #expect(frame.maxY == size.height + insets.bottom)
          #expect(frame.midY + insets.top == CGFloat(height) / 2)
          #expect(layout.label.midY == frame.midY)
          #expect(layout.pouch.maxX < frame.minX)
          let base = StickerEditorLayout(size: size, regular: true, eligible: eligible, tip: tip)
          #expect(layout.side == base.side)
          #expect(layout.pouch == base.pouch)
          #expect(layout.arm == base.arm)
        } else {
          #expect(frame.minY > layout.pouch.maxY)
          #expect(frame.midX == size.width / 2)
          #expect(frame.maxY == layout.label.minY)
          let reach = layout.side * (1 + StickerEditorLayout.neighborScale) / 2
          #expect((0...16).contains(layout.stride - reach))
          #expect(layout.stride * 2 - layout.side * StickerEditorLayout.neighborScale / 2 > frame.width / 2)
        }
        for slot in -1...1 {
          let distance = CGFloat(slot) * layout.stride
          let point = CGPoint(x: frame.width / 2 + (vertical ? 0 : distance),
                              y: frame.height / 2 + (vertical ? distance : 0))
          #expect(CGRect(origin: .zero, size: frame.size).contains(point))
          #expect(layout.slot(at: point) == slot)
        }
        var track = StickerCarousel()
        track.track(translation: -layout.stride, stride: layout.stride)
        #expect(track.destination(velocity: 0, stride: layout.stride) == 1)
      }
    }
  }

  @Test func editorFitsCompactAndRegularWindows() {
    for (width, height, regular, vertical) in [
      (375, 647, false, false), (350, 800, false, false), (440, 340, false, true),
      (600, 680, true, true), (820, 1120, true, true), (1150, 768, true, true)
    ] {
      let size = CGSize(width: width, height: height)
      let bounds = CGRect(origin: .zero, size: size)
      for tip in [true, false] {
        let layout = StickerEditorLayout(size: size, regular: regular, eligible: true, tip: tip)
        #expect(layout.vertical == vertical)
        for frame in [layout.pouch, layout.arm, layout.carousel, layout.label] {
          #expect(bounds.contains(frame))
          #expect(frame.minY >= 52)
        }
        #expect(!layout.pouch.intersects(layout.carousel))
        #expect(!layout.arm.intersects(layout.carousel))
        #expect(!layout.arm.intersects(layout.pouch))
        #expect(layout.arm.width >= 44 && layout.side >= 88)
        let still = StickerEditorLayout(size: size, regular: regular, eligible: false, tip: tip)
        #expect(still.pouch.size == layout.pouch.size)
        #expect(still.pouch.midX == size.width * (vertical ? 0.25 : 0.5))
      }
    }
  }

  @Test(arguments: [ThemeColor.orange, .rainbow])
  func retryUsesTheOrangeAccentWithSizeAppropriateContrast(theme: ThemeColor) {
    var environment = EnvironmentValues()
    environment.colorScheme = .light
    let fill = StickerPreview.buttonFill(for: theme).resolve(in: environment)
    #expect(fill == ThemeColor.orange.color.resolve(in: environment))
    let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
    #expect(StickerPreview.foreground(for: fill) == .black)
    #expect((luminance + 0.05) / 0.05 >= 4.5)
  }
}

private extension StickerSimulation {
  mutating func resize(_ footprints: [StickerFootprint]) {
    resize(footprints.enumerated().map { index, footprint in
      (bodies.indices.contains(index) ? bodies[index].id : UUID(), footprint)
    })
  }
}
