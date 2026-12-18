import SwiftUI

struct StickerPages: Equatable {
  static let capacity = 6
  let count: Int
  let stride: Int
  let first: Int

  init(stickers: Int, page: Int, spread: Bool, sharing index: Int? = nil) {
    count = max(1, (stickers + Self.capacity - 1) / Self.capacity)
    stride = spread ? 2 : 1
    let selected = index.map { $0 / Self.capacity } ?? page
    first = max(0, min(selected, count - 1)) / stride * stride
  }

  var previous: Int? { first > 0 ? first - stride : nil }
  var next: Int? { first + stride < count ? first + stride : nil }

  func target(forward: Bool, turning: Bool) -> Int? {
    guard !turning else { return nil }
    return forward ? next : previous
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

struct StickerPageLayout {
  let size: CGSize

  var side: CGFloat { min(size.width * 0.435, size.height * 0.30) }

  func center(slot: Int) -> CGPoint {
    let column = slot.isMultiple(of: 2) ? 0.27 : 0.73
    let row = [0.18, 0.19, 0.48, 0.5, 0.79, 0.8][slot]
    return CGPoint(x: size.width * column, y: size.height * row)
  }

  static func anchor(index: Int, pages: StickerPages, book: CGRect) -> CGRect {
    let layout = StickerPageLayout(size: CGSize(width: book.width / CGFloat(pages.stride), height: book.height))
    let column = index / StickerPages.capacity - pages.first
    let point = layout.center(slot: index % StickerPages.capacity)
    let x = book.minX + CGFloat(column) * layout.size.width + point.x
    return CGRect(x: x - layout.side / 2, y: book.minY + point.y - layout.side / 2,
                  width: layout.side, height: layout.side).intersection(book)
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

struct StickerBinding: View {
  let spread: Bool

  var body: some View {
    GeometryReader { proxy in
      ForEach(0..<8, id: \.self) { index in
        Capsule()
          .fill(LinearGradient(colors: [.gray, .white, .gray], startPoint: .top, endPoint: .bottom))
          .stroke(.black.opacity(0.4), lineWidth: 0.7)
          .frame(width: 25, height: 6)
          .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
          .position(x: spread ? proxy.size.width / 2 : 7, y: proxy.size.height * (CGFloat(index) + 0.5) / 8)
      }
    }
    .allowsHitTesting(false).accessibilityHidden(true)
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
      let page: UIViewController
      if let contentIndex = parent.pages.contentIndex(face: index) {
        page = UIHostingController(rootView: parent.content(contentIndex))
      } else {
        page = UIHostingController(rootView: StickerPaper())
      }
      page.view.tag = index
      page.view.backgroundColor = .clear
      return page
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
      parent.turning = true
      turning = true
    }

    func pageViewController(_ book: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
      turning = false
      if completed, let first = book.viewControllers?.first?.view.tag { parent.page = first / 2 * parent.pages.stride }
      else { display(book) }
    }
  }
}
