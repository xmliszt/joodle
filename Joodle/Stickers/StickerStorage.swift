import StoreKit
import UIKit

extension Notification.Name {
  static let stickerCollectionDidChange = Notification.Name("stickerCollectionDidChange")
}

extension SavedSticker {
  fileprivate var strokeCountKey: String { "stickerStrokeCount.\(id.uuidString)" }

  func strokeCount(in preferences: UserDefaults = .standard) -> Int? {
    guard let count = preferences.object(forKey: strokeCountKey) as? Int, count > 0 else { return nil }
    return count
  }
}

protocol StickerEntitlement {
  var productID: String { get }
  var expirationDate: Date? { get }
  var stickerOfferType: Transaction.OfferType? { get }
  var stickerPaymentMode: Transaction.Offer.PaymentMode? { get }
  var stickerOfferID: String? { get }
  var revocationDate: Date? { get }
  var isUpgraded: Bool { get }
}

extension Transaction: StickerEntitlement {
  var stickerOfferType: OfferType? { offer?.type }
  var stickerPaymentMode: Offer.PaymentMode? { offer?.paymentMode }
  var stickerOfferID: String? { offer?.id }
}

struct VerifiedStickerPurchase: Equatable, Sendable {
  let productID: String
  let inBillingGrace: Bool
  let isTrial: Bool
  let isOfferCode: Bool
  let offerCodeID: String?

  private init(_ transaction: some StickerEntitlement) {
    productID = transaction.productID
    let expirationDate = JoodleProducts.lifetimeIDs.contains(productID) ? nil : transaction.expirationDate
    inBillingGrace = expirationDate.map { $0 <= Date() } ?? false
    isTrial = transaction.stickerOfferType == .introductory && transaction.stickerPaymentMode == .freeTrial
    isOfferCode = transaction.stickerOfferType == .code
    offerCodeID = isOfferCode ? transaction.stickerOfferID : nil
  }

  static func matches(_ id: String) -> Bool {
    id == JoodleProducts.monthly || id == JoodleProducts.yearly || JoodleProducts.lifetimeIDs.contains(id)
  }

  static func verified<Entry: StickerEntitlement>(_ result: VerificationResult<Entry>) -> Self? {
    guard case .verified(let transaction) = result, matches(transaction.productID),
          transaction.revocationDate == nil, !transaction.isUpgraded,
          JoodleProducts.lifetimeIDs.contains(transaction.productID) || transaction.expirationDate != nil
    else { return nil }
    return Self(transaction)
  }
}

enum StickerAccess: Sendable {
  case premium, free, unresolved

  typealias Reader = @MainActor () -> StickerAccess

  static func verify() async -> Self {
    await StickerPurchase.verify().access
  }
}

enum StickerPurchase: Sendable, Equatable {
  case premium(VerifiedStickerPurchase), free, unresolved

  var access: StickerAccess {
    switch self {
    case .premium: .premium
    case .free: .free
    case .unresolved: .unresolved
    }
  }

  static func read<Entries: AsyncSequence, Entry: StickerEntitlement>(
    _ entries: Entries, preferLifetime: Bool = false, onVerified: (Entry) async -> Void = { _ in }
  ) async -> Self
    where Entries.Element == VerificationResult<Entry> {
    var access = Self.free
    do {
      for try await result in entries {
        guard !Task.isCancelled else { return .unresolved }
        switch result {
        case .verified(let transaction):
          if let purchase = VerifiedStickerPurchase.verified(result) {
            await onVerified(transaction)
            if !preferLifetime || JoodleProducts.lifetimeIDs.contains(purchase.productID) { return .premium(purchase) }
            if case .premium = access { continue }
            access = .premium(purchase)
          }
        case .unverified(let transaction, _):
          if VerifiedStickerPurchase.matches(transaction.productID), access == .free { access = .unresolved }
        }
      }
    } catch {
      return .unresolved
    }
    return Task.isCancelled ? .unresolved : access
  }

  static func verify(timeout: Duration = .seconds(8),
                     lookup: @escaping @Sendable () async -> Self = { await read(Transaction.currentEntitlements) }) async -> Self {
    let deadline = ContinuousClock.now + timeout
    let (results, continuation) = AsyncStream<Self>.makeStream()
    let reader = Task { _ = continuation.yield(await lookup()) }
    let timer = Task {
      try await Task.sleep(until: deadline, clock: .continuous)
      continuation.finish()
    }
    defer {
      reader.cancel()
      timer.cancel()
      continuation.finish()
    }
    var iterator = results.makeAsyncIterator()
    guard let result = await iterator.next(), !Task.isCancelled, ContinuousClock.now < deadline else { return .unresolved }
    return result
  }
}

extension StickerCollection {
  struct LimitReached: Error {
    let access: StickerAccess
  }

  private static let lastNumberKey = "lastIssuedStickerNumber"

  @MainActor
  func add(_ image: UIImage, finish: StickerFinish, strokeCount: Int? = nil,
           preferences: UserDefaults = .standard, access: StickerAccess.Reader = { .unresolved }) throws -> SavedSticker {
    guard let fullSize = image.pngData(),
      let pixels = image.cgImage, pixels.width == StickerRenderer.side, pixels.height == StickerRenderer.side,
      let png = fullSize.count < 500_000 ? fullSize : StickerRenderer.reduced(image).pngData()
    else { throw CocoaError(.fileWriteUnknown) }
    return try add(png: png, finish: finish, strokeCount: strokeCount, preferences: preferences,
                   access: access)
  }

  @MainActor
  func add(_ animation: StickerAnimation, preferences: UserDefaults = .standard,
           access: StickerAccess.Reader = { .unresolved }) throws -> SavedSticker {
    try add(png: animation.png, finish: animation.finish, strokeCount: animation.strokeCount,
            preferences: preferences, access: access)
  }

  @MainActor
  private func add(png: Data, finish: StickerFinish, strokeCount: Int?, preferences: UserDefaults,
                   access: StickerAccess.Reader) throws -> SavedSticker {
    let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
    let highest = urls.lazy.compactMap { SavedSticker(url: $0)?.number }.max() ?? 0
    let lastNumber = max(highest, preferences.integer(forKey: Self.lastNumberKey))
    if urls.count >= StickerPages.capacity {
      var readable = 0
      for url in urls {
        guard let sticker = SavedSticker(url: url), let file = StickerFile(sticker, at: url),
              StickerPack.read(file, at: url) != nil else { continue }
        readable += 1
        if readable == StickerPages.capacity {
          let status = access()
          guard status == .premium else { throw LimitReached(access: status) }
          break
        }
      }
    }
    guard png.count < 500_000 else { throw CocoaError(.fileWriteUnknown) }
    guard lastNumber < Int.max else { throw CocoaError(.fileWriteUnknown) }
    try Task.checkCancellation()
    let sticker = SavedSticker(finish: finish, number: lastNumber + 1)
    try png.write(to: url(for: sticker), options: .atomic)
    if let strokeCount, strokeCount > 0 { preferences.set(strokeCount, forKey: sticker.strokeCountKey) }
    preferences.set(lastNumber + 1, forKey: Self.lastNumberKey)
    NotificationCenter.default.post(name: .stickerCollectionDidChange, object: directory)
    return sticker
  }

  @MainActor
  func remove(_ sticker: SavedSticker, preferences: UserDefaults = .standard) throws {
    let file = url(for: sticker)
    if let number = sticker.number, number > preferences.integer(forKey: Self.lastNumberKey) {
      preferences.set(number, forKey: Self.lastNumberKey)
    }
    do {
      let values = try file.resourceValues(forKeys: [.isRegularFileKey])
      guard values.isRegularFile == true else { throw CocoaError(.fileWriteUnknown) }
      try FileManager.default.removeItem(at: file)
    } catch let error as CocoaError {
      guard error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile else { throw error }
    }
    preferences.removeObject(forKey: sticker.strokeCountKey)
    NotificationCenter.default.post(name: .stickerCollectionDidChange, object: directory)
  }
}
