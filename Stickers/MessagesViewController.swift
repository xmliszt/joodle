import Messages
import UIKit

final class MessagesViewController: MSMessagesAppViewController {
  private let browser = StickerBrowser(stickerSize: .regular)
  private let status = UILabel()
  private var observer: DispatchSourceFileSystemObject?

  override func viewDidLoad() {
    super.viewDidLoad()
    addChild(browser)
    browser.view.frame = view.bounds
    browser.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(browser.view)
    browser.didMove(toParent: self)

    status.font = .preferredFont(forTextStyle: .body)
    status.adjustsFontForContentSizeCategory = true
    status.numberOfLines = 0
    status.textAlignment = .center
    status.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(status)
    NSLayoutConstraint.activate([
      status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      status.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      status.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
    ])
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

  private func refresh() {
    do {
      let collection = try StickerCollection()
      if observer == nil { observe(collection.directory) }
      browser.stickers = try collection.stickers().compactMap { sticker in
        try? MSSticker(contentsOfFileURL: collection.url(for: sticker), localizedDescription: sticker.finish.label)
      }
      status.text = String(localized: "No stickers yet. Choose a drawing in Joodle and tap the sticker icon to the left of the date.")
    } catch {
      status.text = String(localized: "Couldn’t load stickers.")
    }
    status.isHidden = !browser.stickers.isEmpty
    browser.stickerBrowserView.reloadData()
  }

  private func observe(_ directory: URL) {
    let descriptor = open(directory.path, O_EVTONLY)
    guard descriptor >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: .write, queue: .main
    )
    source.setEventHandler { [weak self] in self?.refresh() }
    source.setCancelHandler { close(descriptor) }
    source.resume()
    observer = source
  }

  deinit {
    observer?.cancel()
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
