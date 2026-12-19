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

enum StickerAccess {
  case premium, free, unresolved

  typealias Reader = @MainActor () -> StickerAccess

  @MainActor
  static func current() -> Self { SubscriptionManager.shared.stickerAccess }

  static func resolve(lifetime: Bool, subscriptionEnd: Date?, trialEnd: Date?,
                      entitlement: StoreKitManager.EntitlementRead, now: Date = .now) -> Self {
    if lifetime || (trialEnd ?? .distantPast) > now { return .premium }
    if entitlement.confirmedFree { return .free }
    if (subscriptionEnd ?? .distantPast) > now || (entitlement.billingGraceEnd ?? .distantPast) > now {
      return .premium
    }
    return .unresolved
  }

  @MainActor
  static func wait(timeout: Duration = .seconds(8), current: Reader, connected: () -> Bool,
                   started: () -> ContinuousClock.Instant?, refresh: @escaping @MainActor () async -> Void) async -> Self {
    let deadline = ContinuousClock.now + timeout
    var requested = false
    while !Task.isCancelled, ContinuousClock.now < deadline {
      let access = current()
      if access != .unresolved { return access }
      let waiting = started().map { $0 + timeout > .now } ?? false
      if connected(), !waiting {
        guard !requested else { return .unresolved }
        requested = true
        Task { await refresh() }
      }
      do {
        try await Task.sleep(until: min(deadline, .now + .milliseconds(100)), clock: .continuous)
      } catch {
        break
      }
    }
    return .unresolved
  }
}

extension StickerCollection {
  struct LimitReached: Error {
    let access: StickerAccess
  }

  private static let lastNumberKey = "lastIssuedStickerNumber"

  @MainActor
  func add(_ image: UIImage, finish: StickerFinish, strokeCount: Int? = nil,
           preferences: UserDefaults = .standard, access: StickerAccess.Reader = StickerAccess.current) throws -> SavedSticker {
    guard let png = image.pngData(),
      let pixels = image.cgImage, pixels.width == StickerRenderer.side, pixels.height == StickerRenderer.side
    else { throw CocoaError(.fileWriteUnknown) }
    return try add(png: png, finish: finish, strokeCount: strokeCount, preferences: preferences,
                   access: access)
  }

  @MainActor
  func add(_ animation: StickerAnimation, preferences: UserDefaults = .standard,
           access: StickerAccess.Reader = StickerAccess.current) throws -> SavedSticker {
    try add(png: animation.png, finish: animation.finish, strokeCount: animation.strokeCount,
            preferences: preferences, access: access)
  }

  @MainActor
  private func add(png: Data, finish: StickerFinish, strokeCount: Int?, preferences: UserDefaults,
                   access: StickerAccess.Reader) throws -> SavedSticker {
    let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
    func checkLimit(_ status: StickerAccess) throws {
      guard status != .premium else { return }
      var readable = 0
      for url in urls {
        guard let sticker = SavedSticker(url: url), let file = StickerFile(sticker, at: url),
              StickerPack.read(file, at: url) != nil else { continue }
        readable += 1
        if readable == StickerPages.capacity { throw LimitReached(access: status) }
      }
    }

    let status = urls.count >= StickerPages.capacity ? access() : nil
    if let status { try checkLimit(status) }
    let highest = urls.lazy.compactMap { SavedSticker(url: $0)?.number }.max() ?? 0
    let lastNumber = max(highest, preferences.integer(forKey: Self.lastNumberKey))
    if status == .premium { try checkLimit(access()) }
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
