import SwiftUI

struct StickerPages: Equatable {
  static let capacity = 6
  let count: Int
  let stride: Int
  let selection: Int
  let first: Int

  init(stickers: Int, page: Int, spread: Bool, sharing index: Int? = nil) {
    count = max(1, (stickers + Self.capacity - 1) / Self.capacity)
    stride = spread ? 2 : 1
    let selected = index.map { $0 / Self.capacity } ?? page
    selection = max(0, min(selected, count - 1))
    first = selection / stride * stride
  }

  var previous: Int? { first > 0 ? first - stride : nil }
  var next: Int? { first + stride < count ? first + stride : nil }

  func target(forward: Bool, turning: Bool) -> Int? {
    guard !turning else { return nil }
    return forward ? next : previous
  }

  func edgeTurn(at x: CGFloat, width: CGFloat, page: Int) -> Bool? {
    let edge = width * CGFloat(stride) * 0.18
    if page.isMultiple(of: stride), x < edge { return false }
    if (page + 1).isMultiple(of: stride), x > width - edge { return true }
    return nil
  }

  var firstFace: Int { first * 2 / stride }
  var faceCount: Int { (count + stride - 1) / stride * 2 }

  func contentIndex(face: Int) -> Int? {
    guard face >= 0, face < faceCount else { return nil }
    if stride == 1 { return face.isMultiple(of: 2) ? face / 2 : nil }
    return face < count ? face : nil
  }

  var label: String {
    let start = (first + 1).formatted()
    let range = stride == 2 && first + 1 < count ? "\(start) – \((first + 2).formatted())" : start
    return String(localized: "\(range) of \(count)")
  }
}

struct StickerBookLayout: Equatable {
  let bounds: CGRect
  let spread: Bool
  let insets: EdgeInsets

  static func spread(size: CGSize, context: LayoutContext) -> Bool {
    (context.idiom == .pad || context.layoutClass == .wide)
      && size.width >= 700 && size.width > size.height
  }

  /// Return where the stickers start, clear of the back button.
  static func pageTop(topInset: CGFloat, spread: Bool, context: LayoutContext) -> CGFloat {
    let clearance: CGFloat = 24
    guard context.idiom == .phone else { return spread ? clearance : topInset }
    // The status bar runs down the Duo's side, so nothing above keeps the page off the button.
    return LayoutSpec.resolve(context).controlsInSensorBar ? clearance : topInset
  }
}

struct StickerPageLayout {
  let content: CGRect
  /// Side of a sticker, the same on both pages of a spread.
  let side: CGFloat

  /// Lay out `page`, number `column` of the `stride` pages side by side. Only the
  /// book's outer edges have side `insets`; its pages meet without any.
  init(page: CGRect, column: Int, stride: Int, insets: EdgeInsets) {
    content = page.inset(by: UIEdgeInsets(
      top: insets.top, left: column == 0 ? insets.leading : 0,
      bottom: insets.bottom, right: column == stride - 1 ? insets.trailing : 0))
    side = min((page.width - insets.leading - insets.trailing) * 0.435, content.height * 0.30)
  }

  func center(slot: Int) -> CGPoint {
    let column = slot.isMultiple(of: 2) ? 0.27 : 0.73
    let row = [0.18, 0.19, 0.48, 0.5, 0.79, 0.8][slot]
    return CGPoint(x: content.minX + content.width * column, y: content.minY + content.height * row)
  }

  static func anchor(index: Int, pages: StickerPages, book: CGRect, insets: EdgeInsets = EdgeInsets()) -> CGRect {
    let column = index / StickerPages.capacity - pages.first
    let width = book.width / CGFloat(pages.stride)
    let page = CGRect(x: book.minX + CGFloat(column) * width, y: book.minY, width: width, height: book.height)
    let layout = StickerPageLayout(page: page, column: column, stride: pages.stride, insets: insets)
    let point = layout.center(slot: index % StickerPages.capacity)
    return CGRect(x: point.x - layout.side / 2, y: point.y - layout.side / 2,
                  width: layout.side, height: layout.side).intersection(layout.content)
  }
}

struct StickerPaper: View {
  var left = false

  var body: some View {
    ZStack {
      Color(red: 1, green: 0.988, blue: 0.96)
      Image(decorative: "StickerPaper").resizable().opacity(0.31)
      LinearGradient(colors: [.clear, .brown.opacity(0.055)], startPoint: .top, endPoint: .bottomTrailing)
      LinearGradient(stops: [
        .init(color: .brown.opacity(0.48), location: 0),
        .init(color: .brown.opacity(0.16), location: 0.06),
        .init(color: .clear, location: 0.13),
      ], startPoint: left ? .trailing : .leading, endPoint: left ? .leading : .trailing)
    }
    .accessibilityHidden(true)
  }
}

struct StickerBook<Content: View>: UIViewControllerRepresentable {
  let pages: StickerPages
  @Binding var page: Int
  @Binding var turning: Bool
  @ViewBuilder let content: (Int) -> Content

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIViewController(context: Context) -> UIPageViewController {
    let spine: UIPageViewController.SpineLocation = pages.stride == 2 ? .mid : .min
    let book = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                    options: [.spineLocation: spine.rawValue])
    book.isDoubleSided = true
    book.delegate = context.coordinator
    book.dataSource = context.coordinator
    let visible = context.coordinator.controllers.prefix(pages.stride)
    book.setViewControllers(Array(visible), direction: .forward, animated: false)
    for gesture in book.gestureRecognizers where gesture is UITapGestureRecognizer {
      gesture.isEnabled = false
    }
    return book
  }

  func updateUIViewController(_ book: UIPageViewController, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    coordinator.display(book)
  }

  static func dismantleUIViewController(_ book: UIPageViewController, coordinator: Coordinator) {
    coordinator.detached = true
    book.delegate = nil
    book.dataSource = nil
  }

  @MainActor
  final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    var parent: StickerBook
    var detached = false
    private var turnStart: CFTimeInterval = 0
    private var turning = false {
      didSet {
        DispatchQueue.main.async { [weak self] in
          guard let self, !detached else { return }
          parent.turning = turning
        }
      }
    }

    init(_ parent: StickerBook) { self.parent = parent }

    var controllers: [UIViewController] {
      let pages = parent.pages
      return [controller(pages.firstFace), controller(pages.firstFace + 1)]
    }

    private func controller(_ index: Int) -> UIViewController {
      let page = UIHostingController(rootView: face(index))
      page.safeAreaRegions = []
      page.view.tag = index
      page.view.backgroundColor = .clear
      return page
    }

    @ViewBuilder
    private func face(_ index: Int) -> some View {
      if let contentIndex = parent.pages.contentIndex(face: index) {
        parent.content(contentIndex)
      } else {
        StickerPaper()
      }
    }

    func display(_ book: UIPageViewController) {
      guard !turning, let current = book.viewControllers?.first?.view.tag, current != parent.pages.firstFace else { return }
      turning = true
      book.view.isUserInteractionEnabled = false
      book.setViewControllers(controllers, direction: current < parent.pages.firstFace ? .forward : .reverse,
                              animated: true) { [weak self, weak book] _ in
        guard let self, !detached, let book else { return }
        book.view.isUserInteractionEnabled = true
        turning = false
        display(book)
      }
    }

    func pageViewController(_ book: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
      let index = page.view.tag - 1
      return index >= 0 ? controller(index) : nil
    }

    func pageViewController(_ book: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
      let index = page.view.tag + 1
      return index < parent.pages.faceCount ? controller(index) : nil
    }

    func pageViewController(_ book: UIPageViewController, willTransitionTo pending: [UIViewController]) {
      turnStart = CACurrentMediaTime()
      parent.turning = true
      turning = true
    }

    func pageViewController(_ book: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
      turning = false
      if completed, let first = book.viewControllers?.first?.view.tag {
        Sound.play(CACurrentMediaTime() - turnStart > 0.6 ? .pageSlow : .pageFast)
        parent.page = first / 2 * parent.pages.stride
      } else { display(book) }
    }
  }
}
