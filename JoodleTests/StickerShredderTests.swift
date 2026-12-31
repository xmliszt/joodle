import CryptoKit
import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerShredderTests {
  private func image(narrow: Bool = false) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { renderer in
      UIColor.red.setFill()
      renderer.fill(CGRect(x: 58, y: 6, width: 12, height: 108))
      renderer.fill(CGRect(x: 49, y: 45, width: 30, height: 9))
      if !narrow {
        UIColor.blue.setFill()
        renderer.fill(CGRect(x: 8, y: 29, width: 22, height: 44))
        renderer.fill(CGRect(x: 92, y: 54, width: 28, height: 12))
      }
    }
  }

  @Test func cutsKeepEmptyLanesOffsetAndTheOriginalImageScale() throws {
    func cut(_ narrow: Bool) throws -> StickerCut {
      let source = try #require(image(narrow: narrow).cgImage)
      return try #require(StickerCut(image: source, side: 128, center: 214, inlet: CGPoint(x: 200, y: 600)))
    }
    let wide = try cut(false)
    let narrow = try cut(true)
    #expect(wide.aligned == CGRect(x: 150, y: 486, width: 128, height: 128))
    #expect(wide.height == 108)
    #expect(wide.strips.count > narrow.strips.count)
    #expect(narrow.strips.count <= 5)
    #expect(wide.strips.contains { $0.rect.contains(CGPoint(x: 164, y: -50)) })
    #expect(!narrow.strips.contains { $0.rect.minX < 199 || $0.rect.maxX > 229 })
    #expect(!wide.strips.contains { $0.rect.contains(CGPoint(x: 188, y: -50)) })
    for strip in wide.strips {
      #expect(abs(strip.contents.minX * 128 + 150 - strip.rect.minX) < 0.001)
      #expect(strip.contents.minY * 128 == 6)
      #expect(strip.contents.width * 128 == strip.rect.width)
      #expect(strip.rect.width < 8.76)
      #expect(wide.offset(lane: strip.lane, elapsed: 0.5) == CGAffineTransform(translationX: 0, y: 24))
      #expect(wide.offset(lane: strip.lane, elapsed: 1.5).ty > 350)
    }
  }

  private func item(_ sticker: SavedSticker) -> StickerBookItem {
    StickerBookItem(sticker: sticker, revision: .init(modified: .distantPast, digest: SHA256.hash(data: Data())))
  }

  private func stage() throws -> (UIWindow, StickerShredder, StickerBookPreview.Tile) {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let stage = StickerShredder(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    let tile = StickerBookPreview.Tile(frame: CGRect(x: 40, y: 40, width: 128, height: 128))
    tile.item = item(SavedSticker(finish: .outline, number: 1))
    tile.shredder = stage
    tile.art.image = image()
    tile.addSubview(tile.art)
    window.addSubview(tile)
    window.addSubview(stage)
    tile.layoutIfNeeded()
    stage.register(tile)
    return (window, stage, tile)
  }

  @Test(arguments: [false, true])
  func idleLiftCancellationResizeAndRehold(reduced: Bool) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    var paused = false
    tile.paused = Binding(get: { paused }, set: { paused = $0 })
    stage.reduceMotion = reduced
    stage.remove = { _ in Issue.record("Unexpected removal"); return false }
    stage.move(tile, to: stage.inlet)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(stage.subviews.isEmpty)
    stage.lift(tile, at: tile.center)
    #expect(stage.busy && paused && tile.art.isHidden)
    let machine = try #require(stage.subviews.first)
    #expect(machine.center.x == 200)
    #expect(machine.alpha == 1)
    let art = try #require(stage.subviews.last?.subviews.first)
    #expect(art.mask == nil && art.subviews.isEmpty)
    stage.move(tile, to: stage.inlet)
    #expect(machine.subviews.first?.alpha == 1)
    stage.move(tile, to: CGPoint(x: 12, y: 650))
    #expect(machine.subviews.first?.alpha == 0)
    stage.release(tile)
    stage.release(tile)
    stage.reset()
    #expect(!paused && !tile.art.isHidden)
    stage.lift(tile, at: tile.center)
    #expect(paused)
    tile.bounds.size = CGSize(width: 150, height: 150)
    tile.layoutIfNeeded()
    #expect(!stage.busy && !paused)
    stage.lift(tile, at: stage.inlet)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    stage.reset()
    #expect(!stage.busy && stage.subviews.isEmpty)
  }

  @Test(arguments: [CGSize(width: 402, height: 874), CGSize(width: 1210, height: 834)], [false, true])
  func scaleUpOverTheHousingAlwaysShredsOnRelease(size: CGSize, reduced: Bool) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    stage.bounds.size = size
    stage.reduceMotion = reduced
    let housing = stage.housing
    #expect(housing == (size.width == 402 ? CGRect(x: 71, y: 672, width: 260, height: 102)
      : CGRect(x: 475, y: 592, width: 260, height: 102)))
    let side = reduced ? 128 : 128 * min(1.11, StickerCut.width / 128)
    var removals = 0
    stage.remove = { _ in removals += 1; return true }

    func drop(at center: CGPoint, grab: CGFloat = 0, via path: [CGPoint] = []) throws -> Bool {
      let origin = tile.convert(CGPoint(x: 64, y: 64), to: stage)
      let start = CGPoint(x: origin.x + grab, y: origin.y)
      stage.lift(tile, at: start)
      let machine = try #require(stage.subviews.first)
      let highlight = try #require(machine.subviews.first)
      let art = try #require(stage.subviews.last?.subviews.first)
      #expect(machine.frame == housing)
      for point in path + [center] {
        stage.move(tile, to: CGPoint(x: point.x + grab, y: point.y))
      }
      #expect(hypot(art.center.x - center.x, art.center.y - center.y) < 0.001)
      let scaled = highlight.alpha == 1
      #expect(scaled == (machine.transform.a > 1) || reduced)
      let before = removals
      stage.release(tile)
      let shredded = removals == before + 1
      #expect(scaled == shredded)
      if shredded {
        #expect(abs(art.center.x - stage.inlet.x) < 0.5)
        #expect(abs(art.center.y - (stage.inlet.y - 50 * side / 128)) < 0.5)
      } else if !reduced {
        #expect(hypot(art.center.x - origin.x, art.center.y - origin.y) < 0.001)
      }
      stage.reset()
      return scaled
    }

    #expect(try drop(at: CGPoint(x: housing.minX, y: housing.midY), grab: -80))
    #expect(try drop(at: CGPoint(x: housing.maxX, y: housing.midY), grab: 80))
    #expect(try drop(at: CGPoint(x: housing.minX, y: housing.minY), grab: -80))
    #expect(try drop(at: CGPoint(x: housing.maxX - 20, y: housing.maxY - 10)))
    #expect(try !drop(at: CGPoint(x: housing.midX, y: housing.minY - 150)))
    #expect(try !drop(at: CGPoint(x: housing.midX, y: housing.minY - 61)))
    #expect(try !drop(at: CGPoint(x: housing.midX, y: housing.minY + 0.19 * side - side / 2)))
    #expect(try drop(at: CGPoint(x: housing.midX, y: housing.minY + 0.21 * side - side / 2)))
    #expect(try !drop(at: CGPoint(x: housing.minX - 75, y: housing.midY), grab: -80))

    func rest(at center: CGPoint) {
      let offset = stage.convert(center, to: tile)
      tile.frame.origin.x += offset.x - 64
      tile.frame.origin.y += offset.y - 64
    }
    rest(at: CGPoint(x: housing.midX, y: housing.minY + 24))
    let resting = tile.convert(CGPoint(x: 64, y: 64), to: stage)
    #expect(try !drop(at: resting))
    #expect(try !drop(at: CGPoint(x: resting.x + 6, y: resting.y + 6)))
    #expect(try !drop(at: resting, via: [CGPoint(x: resting.x + 9.9, y: resting.y)]))
    #expect(try drop(at: CGPoint(x: resting.x + 10, y: resting.y)))
    #expect(try drop(at: resting, via: [CGPoint(x: resting.x - 12, y: resting.y)]))
    #expect(try drop(at: stage.inlet))
    #expect(removals == 8)
  }

  @Test(arguments: [false, true])
  func releaseOnlyCommitsTheOriginalStickerOnce(succeeds: Bool) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    var attempts: [UUID] = []
    stage.remove = { item in attempts.append(item.sticker.id); return succeeds }
    let original = try #require(tile.item)
    stage.lift(tile, at: tile.center)
    stage.detach(tile)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(attempts.isEmpty)
    stage.lift(tile, at: tile.center)
    tile.item = item(SavedSticker(finish: .comic, number: 3))
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(attempts.isEmpty)
    stage.reset()
    tile.item = original
    stage.lift(tile, at: tile.center)
    tile.item = StickerBookItem(sticker: original.sticker,
      revision: .init(modified: .now, digest: SHA256.hash(data: Data([1]))))
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(attempts.isEmpty)
    stage.reset()
    tile.item = original
    stage.lift(tile, at: tile.center)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    stage.release(tile)
    #expect(attempts == [original.sticker.id])
    stage.reset()
    #expect(!tile.art.isHidden && !stage.busy)
  }
}

extension StickerShredderTests {
  @Test func reflowMovesTheFirstRightStickerToTheLastLeftSlot() throws {
    let (window, stage, left) = try stage()
    defer { window.isHidden = true }
    let saved = (1...12).map { SavedSticker(finish: .outline, number: $0) }
    left.item = item(saved[5])
    let right = StickerBookPreview.Tile(frame: CGRect(x: 240, y: 160, width: 128, height: 128))
    right.item = item(saved[6])
    right.art.image = image()
    right.addSubview(right.art)
    window.addSubview(right)
    right.layoutIfNeeded()
    stage.register(right)
    let pages = StickerPages(stickers: 12, page: 0, spread: true)
    stage.reflow(from: saved, to: Array(saved.dropFirst()), pages: pages)
    let moving = try #require(stage.subviews.first as? UIImageView)
    #expect(moving.center == left.center)
    #expect(moving.image === right.art.image)
    #expect(right.art.isHidden)
    stage.reset()
    #expect(!right.art.isHidden && stage.subviews.isEmpty)
  }
}

extension StickerShredderTests {
  @Test func inkOverADividerShiftsOntoTheNearestLaneAndStillShreds() throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let sparse = UIGraphicsImageRenderer(size: tile.bounds.size, format: format).image { renderer in
      renderer.fill(CGRect(x: 64, y: 50, width: 1, height: 24))
    }
    let source = try #require(sparse.cgImage)
    let boundary = stage.inlet.x - StickerCut.width / 2 + 13 * StickerCut.pitch
    let open = try #require(StickerCut(image: source, side: 128, center: boundary - 5, inlet: stage.inlet))
    #expect(open.aligned.minX == boundary - 69)
    let centered = try #require(StickerCut(image: source, side: 128, center: boundary - 0.5, inlet: stage.inlet))
    #expect(centered.strips.map(\.lane) == [12])
    #expect(abs(centered.aligned.minX - (boundary - 64.5 - StickerCut.divider)) < 0.001)
    #expect(centered.aligned.minY == open.aligned.minY && centered.aligned.width == 128)
    let grazing = try #require(StickerCut(image: source, side: 128, center: boundary - 0.66, inlet: stage.inlet))
    #expect(grazing.strips.map(\.lane) == [12])
    #expect(abs(grazing.aligned.minX - (boundary - 64.66 - StickerCut.divider)) < 0.001)
    let pair = UIGraphicsImageRenderer(size: tile.bounds.size, format: format).image { renderer in
      renderer.fill(CGRect(x: 64, y: 50, width: 1, height: 24))
      renderer.fill(CGRect(x: 73, y: 50, width: 1, height: 24))
    }
    let pairSource = try #require(pair.cgImage)
    let twoLines = try #require(StickerCut(image: pairSource, side: 128, center: 185.93, inlet: stage.inlet))
    #expect(twoLines.strips.map(\.lane) == [11, 12])
    #expect(abs(twoLines.aligned.minX - (121.93 + StickerCut.divider)) < 0.001)
    let left = stage.inlet.x - StickerCut.width / 2
    let clamped = try #require(StickerCut(image: source, side: 32, center: left - 60, inlet: stage.inlet))
    #expect(clamped.strips.map(\.lane) == [0])
    #expect(abs(clamped.aligned.minX - (left - 16 + StickerCut.divider)) < 0.001)
    tile.art.image = UIGraphicsImageRenderer(size: tile.bounds.size, format: format).image { renderer in
      renderer.fill(CGRect(x: 68, y: 50, width: 1, height: 24))
    }
    stage.reduceMotion = true
    var removals = 0
    stage.remove = { _ in removals += 1; return true }
    stage.lift(tile, at: tile.center)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(removals == 1)
    stage.reset()
  }

  @Test(arguments: [CGSize(width: 167, height: 500.0 / 3), CGSize(width: 500.0 / 3, height: 167)])
  func aShinyStickerShredsInATileThatIsOnePixelFromSquare(size: CGSize) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    tile.bounds.size = size
    tile.layoutIfNeeded()
    tile.setReflection(mask: try #require(image().cgImage), moving: true)
    let frozen = try #require(tile.frozenImage).size
    #expect(frozen.width == frozen.height)
    #expect(frozen.width >= size.width && frozen.height >= size.height)
    var removals = 0
    stage.remove = { _ in removals += 1; return true }
    stage.lift(tile, at: tile.center)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(removals == 1)
    stage.reset()
  }

  @Test(arguments: [6, 12], [false, true])
  func onlyTheIncomingStickerFadesAfterTheLastVisibleSlotIsDeleted(capacity: Int, reduced: Bool) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    stage.reduceMotion = reduced
    let saved = (0...capacity).map { SavedSticker(finish: .original, number: $0) }
    let pages = StickerPages(stickers: saved.count, page: 0, spread: capacity == 12)
    var remaining = saved
    remaining.remove(at: capacity - 1)
    #expect(tile.art.layer.animation(forKey: "reflow") == nil)
    stage.reflow(from: saved, to: remaining, pages: pages)
    tile.item = item(saved[0])
    stage.register(tile)
    #expect(tile.art.layer.animation(forKey: "reflow") == nil)
    tile.item = item(saved[capacity])
    stage.register(tile)
    #expect(tile.art.layer.animation(forKey: "reflow")?.duration == 0.33)
    tile.art.layer.removeAllAnimations()
    stage.register(tile)
    #expect(tile.art.layer.animation(forKey: "reflow") == nil)
    stage.reflow(from: saved, to: remaining, pages: pages)
    stage.reset()
    stage.register(tile)
    #expect(tile.art.layer.animation(forKey: "reflow") == nil)
  }

  @Test func collectionRefreshCancelsOnlyAnUncommittedLift() async throws {
    let (window, stage, tile) = try stage()
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer {
      window.isHidden = true
      try? FileManager.default.removeItem(at: directory)
    }
    let store = try StickerCollection(container: directory)
    let other = try StickerCollection(container: directory)
    for _ in 0..<3 {
      let url = store.directory.appending(path: "\(UUID().uuidString).original.png")
      try #require(image().pngData()).write(to: url)
    }
    let old = try await StickerPack().refreshed(from: store)
    try #require(old.savedStickers.count == 3)
    let first = old.savedStickers[0]
    let second = old.savedStickers[1]
    let selected = StickerBookItem(sticker: second, revision: try #require(old.revision(for: second)))
    tile.item = selected
    let pages = StickerPages(stickers: 3, page: 0, spread: false)
    stage.remove = { _ in Issue.record("Stale release"); return false }
    stage.lift(tile, at: tile.center)
    try other.remove(first)
    let updated = try await old.refreshed(from: store)
    stage.reflow(from: old.savedStickers, to: updated.savedStickers, pages: pages)
    #expect(!tile.lifted && !tile.art.isHidden)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(try store.stickers().count == 2)

    let posters = StickerBookPosters()
    stage.reduceMotion = true
    stage.remove = { item in
      do {
        try posters.remove(item, from: store, in: updated)
        return true
      } catch {
        Issue.record(error)
        return false
      }
    }
    stage.lift(tile, at: tile.center)
    stage.move(tile, to: stage.inlet)
    stage.release(tile)
    #expect(posters.isRemoved(selected))
    let confirmed = try await updated.refreshed(from: store)
    stage.reflow(from: updated.savedStickers, to: confirmed.savedStickers, pages: pages)
    #expect(stage.busy)
    let deadline = ContinuousClock.now + .seconds(2)
    while stage.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    #expect(!stage.busy)
    #expect(posters.refreshed(from: updated, to: updated, in: store).isRemoved(selected))
    #expect(!posters.refreshed(from: updated, to: confirmed, in: store).isRemoved(selected))
    #expect(try store.stickers().count == 1)
  }

  @Test func removedRevisionStaysHiddenUntilAScanNoLongerListsIt() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try StickerCollection(container: directory)
    for _ in 0..<3 {
      try #require(image().pngData()).write(to: store.directory.appending(path: "\(UUID().uuidString).original.png"))
    }
    let old = try await StickerPack().refreshed(from: store)
    let first = old.savedStickers[0]
    let second = old.savedStickers[1]
    try #require(image(narrow: true).pngData()).write(to: store.url(for: second))
    let stale = try await old.refreshed(from: store)
    #expect(stale.revision(for: second) != old.revision(for: second))
    let selected = StickerBookItem(sticker: first, revision: try #require(old.revision(for: first)))
    let posters = StickerBookPosters()
    try posters.remove(selected, from: store, in: old)
    let held = posters.refreshed(from: old, to: stale, in: store)
    #expect(held.isRemoved(selected))
    let confirmed = try await stale.refreshed(from: store)
    #expect(!confirmed.savedStickers.contains { $0.id == first.id })
    let settled = held.refreshed(from: stale, to: confirmed, in: store)
    #expect(!settled.isRemoved(selected))
    try #require(image().pngData()).write(to: store.url(for: first))
    let restored = try await confirmed.refreshed(from: store)
    let replacement = StickerBookItem(sticker: first, revision: try #require(restored.revision(for: first)))
    #expect(!held.refreshed(from: stale, to: restored, in: store).isRemoved(replacement))
  }
}
