import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerBookTests {
  @Test func edgeTapsScaleWithTheBookAndSkipTheBinding() {
    let phone = StickerPages(stickers: 17, page: 1, spread: false)
    #expect(phone.edgeTurn(at: 60, width: 400, page: 1) == false)
    #expect(phone.edgeTurn(at: 340, width: 400, page: 1) == true)
    #expect(phone.edgeTurn(at: 100, width: 400, page: 1) == nil)
    let spread = StickerPages(stickers: 25, page: 2, spread: true)
    #expect(spread.edgeTurn(at: 160, width: 500, page: 2) == false)
    #expect(spread.edgeTurn(at: 340, width: 500, page: 3) == true)
    #expect(spread.edgeTurn(at: 480, width: 500, page: 2) == nil)
    #expect(spread.edgeTurn(at: 20, width: 500, page: 3) == nil)
  }

  @Test func sideInsetsApplyOnlyToTheOuterEdgesOfASpread() {
    let book = CGRect(x: 0, y: 10, width: 900, height: 620)
    var context = LayoutContext.placeholder
    context.size = book.size
    let spread = StickerBookLayout.spread(size: book.size, context: context)
    #expect(spread)
    let pages = StickerPages(stickers: 17, page: 0, spread: spread, sharing: 6)
    for leading in [0.0, 84.0] {
      let trailing = 84 - leading
      let insets = EdgeInsets(top: 24, leading: leading, bottom: 16, trailing: trailing)
      let left = StickerPageLayout.anchor(index: 0, pages: pages, book: book, insets: insets)
      let right = StickerPageLayout.anchor(index: 6, pages: pages, book: book, insets: insets)
      #expect(abs(left.midX - (leading + (450 - leading) * 0.27)) < 0.001)
      #expect(abs(right.midX - (450 + (450 - trailing) * 0.27)) < 0.001)
      #expect(abs(left.width - right.width) < 0.001)
      #expect(abs(right.midY - 138.4) < 0.001)
      #expect(abs(right.width - 159.21) < 0.001)
    }
  }

  @Test(arguments: [
    (LayoutFixture.iPhone17, false, 59.0), (.duoCover, false, 24), (.iPadMini, false, 0), (.iPadMini.landscape, true, 24),
  ])
  func stickerPagesLeaveRoomAtTheTopForTheBackButton(on fixture: LayoutFixture, spread: Bool, expected: CGFloat) {
    let topInset = fixture.idiom == .phone ? fixture.safeArea.top : 0
    let top = StickerBookLayout.pageTop(topInset: topInset, spread: spread, context: fixture.context)
    #expect(top == expected)
  }

  @Test func wideWindowsUseTheResolvedSpreadWhenSharing() {
    var context = LayoutContext.placeholder
    context.idiom = .pad
    let small = CGRect(x: 20, y: 18, width: 640, height: 400)
    let spread = StickerBookLayout.spread(size: small.size, context: context)
    #expect(!spread)
    let pages = StickerPages(stickers: 17, page: 0, spread: spread, sharing: 6)
    let anchor = StickerPageLayout.anchor(index: 6, pages: pages, book: small)
    #expect(abs(anchor.midX - 192.8) < 0.001)
    #expect(StickerBookLayout.spread(size: CGSize(width: 900, height: 620), context: context))
  }

  @Test func closingSharePreservesTheRightPageWhenReturningToPortrait() {
    let sharing = StickerPages(stickers: 25, page: 2, spread: true, sharing: 20)
    #expect(sharing.first == 2)
    let closed = StickerPages(stickers: 25, page: sharing.selection, spread: true)
    let portrait = StickerPages(stickers: 25, page: closed.selection, spread: false)
    #expect(portrait.first == 3)
    let book = CGRect(x: 10, y: 8, width: 800, height: 1100)
    let anchor = StickerPageLayout.anchor(index: 20, pages: portrait, book: book)
    #expect(book.contains(anchor))
    #expect(anchor.midX == 226)
    #expect(StickerPages(stickers: 18, page: portrait.selection, spread: false).selection == 2)
  }

  @Test func shinyTracksOnlyWhileVisibleAndResumesAfterTheLiftSettles() throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let tile = StickerBookPreview.Tile()
    let mask = try #require(StickerRenderer.foil.cgImage)
    tile.reflectionMask = mask
    #expect(tile.samples == nil)
    window.addSubview(tile)
    #expect(tile.samples != nil)
    tile.lifted = true
    #expect(tile.samples == nil)
    tile.lifted = false
    #expect(tile.samples != nil)
    tile.lifted = true
    tile.reflectionMask = nil
    tile.lifted = false
    #expect(tile.samples == nil)
    tile.reflectionMask = mask
    #expect(tile.samples != nil)
    tile.removeFromSuperview()
    #expect(tile.samples == nil)
  }

  private var shinyDrawing: [PathData] {
    [
      PathData(points: [
        CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0), CGPoint(x: 300, y: 300),
        CGPoint(x: 0, y: 300), CGPoint(x: 0, y: 0),
      ]),
      PathData(points: [CGPoint(x: 150, y: 150)]),
    ]
  }

  @Test func savedShinyMatchesEditorTiltWithoutMovingInkOrFillingTransparentPixels() async throws {
    let renderer = try StickerRenderer(drawingData: JSONEncoder().encode(shinyDrawing), inkColor: .black)
    let url = FileManager.default.temporaryDirectory.appending(path: SavedSticker(finish: .shiny, number: 1).filename)
    let png = try #require(renderer.image(for: .shiny).pngData())
    try png.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let poster = try #require(await StickerPoster.load(url: url, finish: .shiny))
    let tile = StickerBookPreview.Tile()
    tile.art.image = poster.image
    tile.art.bounds.size = poster.image.size
    let mask = try #require(poster.reflectionMask)
    tile.reflectionMask = mask
    let editor = ShinyPreview.FoilView(image: renderer.image(for: .shiny, reflection: nil))
    editor.showReflection(mask: renderer.reflectionMask().cgImage)

    func pixels(_ view: ShinyPreview.FoilView, tilt: Double) throws -> [UInt32] {
      view.tilt = StickerTilt(x: tilt, y: -0.6, z: -0.6)
      view.layoutIfNeeded()
      let side = StickerRenderer.side
      let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      view.layer.render(in: context)
      let data = try #require(context.data?.assumingMemoryBound(to: UInt32.self))
      return Array(UnsafeBufferPointer(start: data, count: side * side))
    }

    let left = try pixels(tile.art, tilt: -0.5)
    let right = try pixels(tile.art, tilt: 0.5)
    #expect(zip(left, right).filter { $0 != $1 }.count > 30_000)
    let editorLeft = try pixels(editor, tilt: -0.5)
    let editorRight = try pixels(editor, tilt: 0.5)
    for column in [0, 30, 80, 160, 204, 300, 375, 407] {
      let index = 204 * StickerRenderer.side + column
      #expect(left[index] == editorLeft[index])
      #expect(right[index] == editorRight[index])
    }
    tile.reflectionMask = nil
    let still = try pixels(tile.art, tilt: -0.5)
    #expect(try pixels(tile.art, tilt: 0.5) == still)
    #expect(try Data(contentsOf: url) == png)
    let original = try #require(await StickerPoster.load(url: url, finish: .original))
    #expect(original.reflectionMask == nil)
  }

  @Test(arguments: [false, true])
  func shinyAnimationMasksFollowEachFrameWithinThePlaybackBudget(reduced: Bool) async throws {
    let doodle = Doodle(drawingData: try JSONEncoder().encode(shinyDrawing))
    let source = try #require(StickerSource(doodles: [doodle], index: 0, ink: .black, style: .light))
    let full = try await StickerAnimation.render(source, finish: .shiny)
    let animation = reduced ? try await StickerAnimation.render(source, finish: .shiny, byteLimit: full.png.count) : full
    let url = FileManager.default.temporaryDirectory.appending(path: SavedSticker(finish: .shiny, number: 1).filename)
    try animation.png.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let frames = try await StickerFrameDecoder().frames(for: url)
    try #require(frames.count == 2)
    var bytes = 0
    for (index, frame) in frames.enumerated() {
      let image = try #require(frame.image.cgImage)
      let mask = try #require(frame.reflectionMask)
      bytes += image.bytesPerRow * image.height + mask.bytesPerRow * mask.height
      #expect(mask.width == image.width)
      let pixels = try #require(mask.dataProvider?.data)
      let alpha = try #require(CFDataGetBytePtr(pixels))
      let middle = mask.height / 2 * mask.bytesPerRow
      #expect(alpha[middle] == 0)
      #expect(alpha[middle + mask.width / 4] == 255)
      #expect(alpha[middle + mask.width / 2] == (index == 0 ? 255 : 0))
    }
    #expect(bytes <= 2_097_152)
    #expect(try Data(contentsOf: url) == animation.png)
  }
}
