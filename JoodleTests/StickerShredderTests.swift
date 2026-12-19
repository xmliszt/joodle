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

  private func stage() throws -> (UIWindow, StickerShredder, StickerBookPreview.Tile) {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let stage = StickerShredder(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    let tile = StickerBookPreview.Tile(frame: CGRect(x: 40, y: 40, width: 128, height: 128))
    tile.sticker = SavedSticker(finish: .outline, number: 1)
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
    stage.release(tile, at: stage.inlet)
    #expect(stage.subviews.isEmpty)
    stage.lift(tile, at: tile.center)
    #expect(stage.busy && paused && tile.art.isHidden)
    let machine = try #require(stage.subviews.first)
    #expect(machine.center.x == 200)
    #expect(machine.alpha == 1)
    let art = try #require(stage.subviews.last?.subviews.first)
    #expect((art.mask == nil) == reduced)
    stage.move(tile, to: stage.inlet)
    #expect(machine.subviews.first?.alpha == 1)
    stage.move(tile, to: CGPoint(x: 12, y: 650))
    #expect(machine.subviews.first?.alpha == 0)
    stage.release(tile, at: CGPoint(x: 12, y: 650))
    stage.release(tile, at: stage.inlet)
    stage.reset()
    #expect(!paused && !tile.art.isHidden)
    stage.lift(tile, at: tile.center)
    #expect(paused)
    tile.bounds.size = CGSize(width: 150, height: 150)
    tile.layoutIfNeeded()
    #expect(!stage.busy && !paused)
    stage.lift(tile, at: stage.inlet)
    stage.release(tile, at: stage.inlet)
    stage.reset()
    #expect(!stage.busy && stage.subviews.isEmpty)
  }

  @Test(arguments: [false, true])
  func releaseOnlyCommitsTheOriginalStickerOnce(succeeds: Bool) throws {
    let (window, stage, tile) = try stage()
    defer { window.isHidden = true }
    var attempts: [UUID] = []
    stage.remove = { sticker in attempts.append(sticker.id); return succeeds }
    let sticker = try #require(tile.sticker)
    stage.lift(tile, at: tile.center)
    stage.detach(tile)
    stage.release(tile, at: stage.inlet)
    #expect(attempts.isEmpty)
    stage.lift(tile, at: tile.center)
    tile.sticker = SavedSticker(finish: .comic, number: 3)
    stage.release(tile, at: stage.inlet)
    #expect(attempts.isEmpty)
    stage.reset()
    tile.sticker = sticker
    stage.lift(tile, at: tile.center)
    stage.release(tile, at: stage.inlet)
    stage.release(tile, at: stage.inlet)
    #expect(attempts == [sticker.id])
    stage.reset()
    #expect(!tile.art.isHidden && !stage.busy)
  }
}

extension StickerShredderTests {
  @Test func reflowMovesTheFirstRightStickerToTheLastLeftSlot() throws {
    let (window, stage, left) = try stage()
    defer { window.isHidden = true }
    let saved = (1...12).map { SavedSticker(finish: .outline, number: $0) }
    left.sticker = saved[5]
    let right = StickerBookPreview.Tile(frame: CGRect(x: 240, y: 160, width: 128, height: 128))
    right.sticker = saved[6]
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
