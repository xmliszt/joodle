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
    let preview = try #require(StickerPeel.visiblePath(image, in: view.bounds))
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

  @Test func resizingAndReholdingKeepPlaybackPausedUntilTheCurrentMenuEnds() throws {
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

    func lift() throws -> UIContextMenuConfiguration {
      let menu = try #require(coordinator.contextMenuInteraction(interaction, configurationForMenuAtLocation: .zero))
      let target = coordinator.contextMenuInteraction(interaction, configuration: menu,
        highlightPreviewForItemWithIdentifier: menu.identifier)
      #expect(target?.view === view)
      #expect(view.mask != nil)
      #expect(paused)
      return menu
    }

    let flatPath = try #require(StickerPeel.visiblePath(image, in: view.bounds))
    let first = try lift()
    view.bounds.size = CGSize(width: 160, height: 160)
    view.layoutIfNeeded()
    #expect(view.mask == nil)
    #expect(view.subviews.isEmpty)
    #expect(view.image === image)
    #expect(paused)
    let animator = MenuAnimator()
    coordinator.contextMenuInteraction(interaction, willEndFor: first, animator: animator)
    let second = try lift()
    animator.completion?()
    #expect(view.mask != nil)
    #expect(paused)
    view.bounds.size = image.size
    let target = coordinator.contextMenuInteraction(interaction, configuration: second,
      dismissalPreviewForItemWithIdentifier: second.identifier)
    #expect(target?.view.bounds.size == image.size)
    #expect(target?.parameters.visiblePath?.bounds == flatPath.bounds)
    #expect(view.mask == nil)
    #expect(paused)
    coordinator.contextMenuInteraction(interaction, willEndFor: second, animator: nil)
    #expect(!paused)
    #expect(view.image === image)
  }

  private final class MenuAnimator: NSObject, UIContextMenuInteractionAnimating {
    var previewViewController: UIViewController? { nil }
    var completion: (() -> Void)?

    func addAnimations(_ animations: @escaping () -> Void) { animations() }
    func addCompletion(_ completion: @escaping () -> Void) { self.completion = completion }
  }
}
