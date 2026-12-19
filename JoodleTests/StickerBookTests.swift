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

  @Test func shareInsetsApplyToEachPageAfterSplittingTheSpread() {
    let book = CGRect(x: 0, y: 10, width: 900, height: 620)
    var context = LayoutContext.placeholder
    context.size = book.size
    let spread = StickerBookLayout.spread(size: book.size, context: context)
    #expect(spread)
    let pages = StickerPages(stickers: 17, page: 0, spread: spread, sharing: 6)
    for leading in [0.0, 84.0] {
      let insets = EdgeInsets(top: 24, leading: leading, bottom: 16, trailing: 84 - leading)
      let left = StickerPageLayout.anchor(index: 0, pages: pages, book: book, insets: insets)
      let right = StickerPageLayout.anchor(index: 6, pages: pages, book: book, insets: insets)
      #expect(abs(left.midX - (leading + 98.82)) < 0.001)
      #expect(abs(right.midX - (450 + leading + 98.82)) < 0.001)
      #expect(abs(right.midY - 138.4) < 0.001)
      #expect(abs(right.width - 159.21) < 0.001)
    }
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

  @Test func peelFoldsOnlyTheVisibleEdgeAndLeavesTheBackgroundTransparent() throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { renderer in
      UIColor.red.setFill()
      renderer.fill(CGRect(x: 25, y: 15, width: 50, height: 50))
    }
    let view = UIImageView(image: image)
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
    let peel = try #require(StickerPeel(image: image, id: id, bounds: view.bounds))
    peel.attach(to: view)
    peel.setLifted(true)
    let preview = UIGraphicsImageRenderer(size: image.size, format: format).image { renderer in
      view.layer.render(in: renderer.cgContext)
    }
    let path = try #require(StickerPeel.visiblePath(preview, in: CGRect(x: 0, y: 0, width: 200, height: 200)))
    #expect(path.contains(CGPoint(x: 100, y: 80)))
    #expect(!path.contains(CGPoint(x: 20, y: 20)))
    #expect(!path.contains(CGPoint(x: 145, y: 125)))
    let peeled = try #require(preview.cgImage)
    let context = try #require(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
      bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(peeled, in: CGRect(x: 0, y: 0, width: 100, height: 100))
    let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    #expect(pixels[(40 * 100 + 50) * 4] == 255)
    #expect(pixels[(40 * 100 + 50) * 4 + 1] == 0)
    #expect(pixels[(63 * 100 + 73) * 4 + 3] == 0)
    #expect(pixels[(57 * 100 + 66) * 4 + 1] > 100)
    #expect(pixels[(10 * 100 + 10) * 4 + 3] == 0)
    #expect(pixels[(90 * 100 + 90) * 4 + 3] == 0)
  }

  @Test(arguments: 0...3)
  func stickerIdentitySelectsOneCornerAndReturnsItIntact(_ corner: Int) throws {
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    let image = renderer.image { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 25, y: 15, width: 50, height: 50))
    }
    let view = UIImageView(image: image)
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(corner)"))
    let corners = [CGPoint(x: 73, y: 63), CGPoint(x: 27, y: 63),
                   CGPoint(x: 73, y: 17), CGPoint(x: 27, y: 17)]

    func visibleCorners() throws -> [Int] {
      let frame = renderer.image { view.layer.render(in: $0.cgContext) }
      let path = try #require(StickerPeel.visiblePath(frame, in: bounds))
      return corners.indices.filter { path.contains(corners[$0]) }
    }

    for _ in 0..<2 {
      let peel = try #require(StickerPeel(image: image, id: id, bounds: bounds))
      peel.attach(to: view)
      #expect(try visibleCorners() == [0, 1, 2, 3])
      peel.setLifted(true)
      #expect(try visibleCorners() == corners.indices.filter { $0 != corner })
      peel.setLifted(false)
      #expect(try visibleCorners() == [0, 1, 2, 3])
      peel.remove()
      #expect(view.mask == nil)
      #expect(view.subviews.isEmpty)
      #expect(view.image === image)
    }
  }

  @Test(arguments: 0...3)
  func disconnectedDotsKeepTheirInkInsideThePreview(_ corner: Int) throws {
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(corner)"))
    let x: CGFloat = corner.isMultiple(of: 2) ? 1 : -1
    let y: CGFloat = corner < 2 ? 1 : -1
    let selected = CGPoint(x: 64 + x * 42, y: 64 + y * 42)
    let opposite = CGPoint(x: 64 - x * 42, y: 64 - y * 42)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format)
    let image = renderer.image { context in
      for dot in [selected, opposite] {
        context.cgContext.fillEllipse(in: CGRect(x: dot.x - 6, y: dot.y - 6, width: 12, height: 12))
      }
    }
    let view = UIImageView(image: image)
    let peel = try #require(StickerPeel(image: image, id: id, bounds: view.bounds))
    let preview = try #require(StickerPeel.visiblePath(image, in: view.bounds, peel: peel))
    peel.attach(to: view)
    for lifted in [true, false] {
      peel.setLifted(lifted)
      let frame = renderer.image { context in
        preview.addClip()
        view.layer.render(in: context.cgContext)
      }
      let visible = try #require(StickerPeel.visiblePath(frame, in: view.bounds))
      #expect(visible.contains(selected))
      #expect(visible.contains(opposite))
      #expect(!visible.contains(CGPoint(x: 64, y: 64)))
    }
  }

  @Test(arguments: 0...3, [3, 4, 0])
  func previewContainsTheReflectedInkThroughoutTheFold(corner: Int, dotRadius: Int) throws {
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(corner)"))
    let bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
    let diagonal = dotRadius == 3
    let center = diagonal ? CGPoint(x: 95, y: 99) : CGPoint(x: 32, y: 84)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    let image = renderer.image { renderer in
      let context = renderer.cgContext
      context.translateBy(x: 64, y: 64)
      context.scaleBy(x: corner & 1 == 0 ? 1 : -1, y: corner & 2 == 0 ? 1 : -1)
      context.translateBy(x: -64, y: -64)
      context.setLineCap(.round)
      context.setLineWidth(diagonal ? 6 : 8)
      context.move(to: diagonal ? CGPoint(x: 52, y: 15) : CGPoint(x: 10, y: 28))
      context.addLine(to: diagonal ? CGPoint(x: 111, y: 79) : CGPoint(x: 88, y: 28))
      context.strokePath()
      if dotRadius > 0 {
        let radius = CGFloat(dotRadius)
        context.fillEllipse(in: CGRect(origin: center, size: .zero).insetBy(dx: -radius, dy: -radius))
      }
    }
    let view = UIImageView(image: image)
    let peel = try #require(StickerPeel(image: image, id: id, bounds: bounds))
    let preview = try #require(StickerPeel.visiblePath(image, in: bounds, peel: peel))
    peel.attach(to: view)

    func ink(through clip: UIBezierPath? = nil) throws -> Set<Int> {
      let context = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
        bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.translateBy(x: 0, y: bounds.height)
      context.scaleBy(x: 1, y: -1)
      if let clip {
        context.addPath(clip.cgPath)
        context.clip()
      }
      view.layer.render(in: context)
      let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
      return Set((0..<(128 * 128)).filter { pixels[$0 * 4 + 3] > 160 })
    }

    let flat = try ink(through: preview)
    let flatPath = try #require(StickerPeel.visiblePath(image, in: bounds))
    for progress in [0.25, 0.5, 0.75, 1, 0.6, 0.3, 0] {
      peel.setProgress(progress)
      let visible = try ink(through: preview)
      let reflected = try ink()
      #expect(reflected.subtracting(visible).isEmpty)
      #expect(!visible.contains(64 * 128 + 64))
      if dotRadius > 0 {
        let x = corner & 1 == 0 ? Int(center.x) : 127 - Int(center.x)
        let y = corner & 2 == 0 ? Int(center.y) : 127 - Int(center.y)
        #expect(visible.contains(y * 128 + x))
      } else if progress == 1 {
        let clipped = try ink(through: flatPath)
        #expect(!visible.subtracting(clipped).isEmpty)
      }
      if progress == 0 { #expect(visible == flat) }
    }
  }

  @Test(arguments: 0...3, [false, true])
  func peelKeepsReflectedInkInsideTheImage(corner: Int, faintMark: Bool) throws {
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(corner)"))
    let bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let mirrorX = corner & 1 != 0
    let mirrorY = corner & 2 != 0
    let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { renderer in
      let context = renderer.cgContext
      context.translateBy(x: mirrorX ? 128 : 0, y: mirrorY ? 128 : 0)
      context.scaleBy(x: mirrorX ? -1 : 1, y: mirrorY ? -1 : 1)
      if faintMark {
        context.fill(CGRect(x: 20, y: 7, width: 92, height: 8))
        context.setAlpha(30.0 / 255)
        context.fill(CGRect(x: 121, y: 1, width: 3, height: 3))
      } else {
        context.fill(CGRect(x: 8, y: 8, width: 112, height: 8))
      }
    }
    let view = UIImageView(image: image)
    let peel = try #require(StickerPeel(image: image, id: id, bounds: bounds))
    let preview = try #require(StickerPeel.visiblePath(image, in: bounds, peel: peel))
    peel.attach(to: view)
    for progress in [0.0, 0.5, 1, 0.5, 0] {
      peel.setProgress(progress)
      let context = try #require(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
        bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.translateBy(x: 0, y: bounds.height)
      context.scaleBy(x: 1, y: -1)
      context.addPath(preview.cgPath)
      context.clip()
      view.layer.render(in: context)
      let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
      func alpha(_ x: Int, _ y: Int) -> UInt8 {
        let index = (mirrorY ? 127 - y : y) * 128 + (mirrorX ? 127 - x : x)
        return pixels[index * 4 + 3]
      }
      if faintMark {
        if progress == 1 {
          #expect(alpha(121, 1) > 30)
        } else {
          #expect(alpha(122, 2) >= 25)
        }
      } else {
        #expect(alpha(110, progress == 1 ? 1 : 9) > 200)
      }
    }
  }

  @Test(arguments: [false, true])
  func resizingAndReholdingKeepPlaybackPausedUntilTheCurrentMenuEnds(reduceMotion: Bool) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100)).image { context in
      context.fill(CGRect(x: 20, y: 20, width: 60, height: 60))
    }
    let url = URL(filePath: "/00000000-0000-0000-0000-000000000000.original.png")
    var paused = false
    let preview = StickerBookPreview(url: url, image: image, darkBacking: false, share: {}, delete: {},
      paused: Binding(get: { paused }, set: { paused = $0 }))
    let host = UIHostingController(rootView: preview.frame(width: 100, height: 100))
    window.addSubview(host.view)
    host.view.layoutIfNeeded()

    func tile(in parent: UIView) -> StickerBookPreview.Tile? {
      if let tile = parent as? StickerBookPreview.Tile { return tile }
      return parent.subviews.lazy.compactMap { tile(in: $0) }.first
    }

    let view = try #require(tile(in: host.view))
    let interaction = try #require(view.interactions.compactMap { $0 as? UIContextMenuInteraction }.first)
    let coordinator = try #require(interaction.delegate as? StickerBookPreview.Coordinator)

    coordinator.reduceMotion = reduceMotion

    func lift() throws -> UIContextMenuConfiguration {
      let menu = try #require(coordinator.contextMenuInteraction(interaction, configurationForMenuAtLocation: .zero))
      let target = coordinator.contextMenuInteraction(interaction, configuration: menu,
        highlightPreviewForItemWithIdentifier: menu.identifier)
      #expect(target?.view === view.art)
      #expect((view.art.mask == nil) == reduceMotion)
      #expect(paused)
      return menu
    }

    let first = try lift()
    let enlarged = CGSize(width: 160, height: 160)
    view.bounds.size = enlarged
    view.layoutIfNeeded()
    #expect(view.dismissing)
    #expect(view.art.bounds.size == image.size)
    #expect(view.art.image === image)
    #expect(paused)
    let animator = MenuAnimator()
    coordinator.contextMenuInteraction(interaction, willEndFor: first, animator: animator)
    #expect(view.art.bounds.size == image.size)
    animator.completion?()
    #expect(view.art.bounds.size == enlarged)
    #expect(!paused)

    let second = try lift()
    let stale = MenuAnimator()
    coordinator.contextMenuInteraction(interaction, willEndFor: second, animator: stale)
    let third = try lift()
    stale.completion?()
    #expect((view.art.mask == nil) == reduceMotion)
    #expect(paused)
    view.bounds.size = image.size
    let target = coordinator.contextMenuInteraction(interaction, configuration: third,
      dismissalPreviewForItemWithIdentifier: third.identifier)
    #expect(target?.view.bounds.size == enlarged)
    view.layoutIfNeeded()
    #expect(view.dismissing)
    #expect(view.art.bounds.size == enlarged)
    #expect(paused)
    coordinator.contextMenuInteraction(interaction, willEndFor: third, animator: nil)
    #expect(!paused)
    #expect(view.art.mask == nil)
    #expect(view.art.subviews.isEmpty)
    #expect(view.art.bounds.size == image.size)
    #expect(view.art.image === image)
  }

  @Test func shinyTracksOnlyWhileVisibleAndResumesAfterThePeelSettles() throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let tile = StickerBookPreview.Tile()
    let mask = try #require(StickerRenderer.foil.cgImage)
    tile.reflectionMask = mask
    #expect(tile.samples == nil)
    window.addSubview(tile)
    #expect(tile.samples != nil)
    tile.preview = UIPreviewParameters()
    #expect(tile.samples == nil)
    tile.resetPreview()
    #expect(tile.samples != nil)
    tile.preview = UIPreviewParameters()
    tile.reflectionMask = nil
    tile.resetPreview()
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
    let source = try #require(StickerSource(doodles: [doodle], index: 0, ink: .black))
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

  private final class MenuAnimator: NSObject, UIContextMenuInteractionAnimating {
    var previewViewController: UIViewController? { nil }
    var completion: (() -> Void)?

    func addAnimations(_ animations: @escaping () -> Void) { animations() }
    func addCompletion(_ completion: @escaping () -> Void) { self.completion = completion }
  }
}
