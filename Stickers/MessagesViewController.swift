import Messages
import SwiftUI

final class MessagesViewController: MSMessagesAppViewController {
  private let browser = StickerBrowser(stickerSize: .regular)
  private lazy var status = UIHostingController(rootView: statusView)
  private var observer: DispatchSourceFileSystemObject?
  private var refreshTask: Task<Void, Never>?
  private var pack = StickerPack()

  private var statusView: StickerStatus {
    StickerStatus(status: pack.status) { [weak self] in self?.refresh() }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let stack = UIStackView()
    stack.axis = .vertical
    stack.distribution = .fillEqually
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    let safeArea = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: safeArea.topAnchor),
      stack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
    ])
    for child in [status, browser] {
      addChild(child)
      stack.addArrangedSubview(child.view)
      child.didMove(toParent: self)
    }
    status.view.isHidden = true
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    refresh()
  }

  override func willBecomeActive(with conversation: MSConversation) {
    super.willBecomeActive(with: conversation)
    loadViewIfNeeded()
    refresh()
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    stopRefreshing()
  }

  override func didResignActive(with conversation: MSConversation) {
    super.didResignActive(with: conversation)
    stopRefreshing()
  }

  private func stopRefreshing() {
    refreshTask?.cancel()
    observer?.cancel()
    observer = nil
  }

  private func refresh() {
    refreshTask?.cancel()
    refreshTask = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(70))
        guard let self else { return }
        let collection = try StickerCollection()
        if observer == nil { observe(collection.directory) }
        let updated = try await pack.refreshed(from: collection)
        try Task.checkCancellation()
        display(updated)
      } catch {
        if !Task.isCancelled { self?.display(StickerPack()) }
      }
    }
  }

  private func display(_ updated: StickerPack) {
    pack = updated
    browser.stickers = pack.stickers
    browser.view.isHidden = pack.stickers.isEmpty
    browser.stickerBrowserView.reloadData()
    status.rootView = statusView
    status.view.isHidden = pack.status == .loaded
  }

  private func observe(_ directory: URL) {
    let descriptor = open(directory.path, O_EVTONLY)
    guard descriptor >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main
    )
    source.setEventHandler { [weak self] in
      guard let self, let observer, !observer.isCancelled else { return }
      if !observer.data.isDisjoint(with: [.delete, .rename]) {
        observer.cancel()
        self.observer = nil
      }
      refresh()
    }
    source.setCancelHandler { close(descriptor) }
    source.resume()
    observer = source
  }

  deinit {
    refreshTask?.cancel()
    observer?.cancel()
  }
}

private struct StickerStatus: View {
  let status: StickerPack.Status
  let retry: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      ScrollView {
        switch status {
        case .empty:
          Text("No stickers yet. Choose a drawing in Joodle and tap the sticker icon to the left of the date.")
        case .partial:
          Text("Some stickers couldn’t load.")
        case .failed:
          Text("Couldn’t load stickers.")
        case .loaded:
          EmptyView()
        }
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      if status == .failed || status == .partial {
        Button(action: retry) {
          Text("Retry").frame(minWidth: 44, minHeight: 44)
        }
        .layoutPriority(1)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
  }
}

private final class StickerBrowser: MSStickerBrowserViewController {
  var stickers: [MSSticker] = []

  override func numberOfStickers(in stickerBrowserView: MSStickerBrowserView) -> Int {
    stickers.count
  }

  override func stickerBrowserView(_ stickerBrowserView: MSStickerBrowserView, stickerAt index: Int) -> MSSticker {
    stickers[index]
  }
}
