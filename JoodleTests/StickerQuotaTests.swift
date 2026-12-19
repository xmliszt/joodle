import Combine
import StoreKit
import StoreKitTest
import Testing
import UIKit
@testable import Joodle

@MainActor
@Suite(.serialized)
struct StickerQuotaTests {
  private func makeImage() throws -> UIImage {
    let data = try JSONEncoder().encode([PathData(points: [.zero, CGPoint(x: 200, y: 200)])])
    return try StickerRenderer(drawingData: data, inkColor: .blue).image(for: .original)
  }

  private func withCollection(_ test: (StickerCollection, UserDefaults, UIImage) async throws -> Void) async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let image = try makeImage()
    for _ in 0..<5 {
      _ = try store.add(image, finish: .original, preferences: preferences)
    }
    try await test(store, preferences, image)
  }

  @Test func freePageIsSharedByWindowsAndDeletingReopensOneSlot() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let other = try StickerCollection(container: container)
    let image = try makeImage()
    let legacy = store.directory.appending(path: "\(UUID().uuidString).original.png")
    try #require(image.pngData()).write(to: legacy)
    try Data().write(to: store.directory.appending(path: "ignored.png"))
    for _ in 1..<5 {
      _ = try store.add(image, finish: .original, preferences: preferences, hasPremiumAccess: false)
    }
    let draft = StickerAnimationPreview()
    let mouth = StickerMouth(frame: CGRect(x: 20, y: 40, width: 240, height: 260))
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: .stickerCollectionDidChange).sink { _ in changes += 1 }
    defer { observer.cancel() }
    var limits = 0
    var announcements = 0
    var insertion = StickerInsertion()
    func submit(_ trigger: StickerInsertion.Trigger) {
      insertion.save(draft, trigger: trigger, image: image, strokeCount: 2, store: { other },
                     preferences: preferences, hasPremiumAccess: false, onLimit: { limits += 1 },
                     announce: { _ in announcements += 1 })
    }
    func save(_ trigger: StickerInsertion.Trigger) {
      submit(trigger)
      if let id = insertion.verificationID { submit(.verified(id)) }
    }
    func drop(_ point: CGPoint?) {
      insertion.lift(draft)
      insertion.hover(true, reduceMotion: true)
      save(.release(point, mouth))
    }
    var first = StickerInsertion()
    first.save(draft, image: image, store: { store }, preferences: preferences, hasPremiumAccess: false,
               announce: { _ in announcements += 1 })
    save(.add)
    let sixth = try #require(first.addition)
    let full = try store.stickers()
    #expect(full.count == 6 && StickerPages.capacity == 6)
    #expect(limits == 1)
    drop(nil)
    drop(.zero)
    #expect(limits == 1)
    drop(mouth.center())
    save(.add)
    #expect(limits == 3 && announcements == 1 && changes == 1)
    #expect(insertion.phase == .editing && insertion.aperture == .closed && !insertion.failed)
    #expect(insertion.addition == nil && insertion.modified == nil && insertion.selection == nil)
    #expect(try store.stickers().map(\.id) == full.map(\.id))

    try store.remove(sixth, preferences: preferences)
    drop(mouth.center())
    let replacement = try #require(insertion.addition)
    #expect(replacement.number == 6 && replacement.strokeCount(in: preferences) == 2)
    #expect(try store.stickers().count == 6)
    #expect(limits == 3 && announcements == 2 && changes == 3)
  }

  @Test func explicitSaveUsesCurrentAccessAfterUpgradeDowngradeAndRestore() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: container.lastPathComponent))
    defer {
      preferences.removePersistentDomain(forName: container.lastPathComponent)
      try? FileManager.default.removeItem(at: container)
    }
    let store = try StickerCollection(container: container)
    let lines = [0, 300, 150].map { y in
      PathData(points: [CGPoint(x: 0, y: y), CGPoint(x: 300, y: y)])
    }
    let drawing = Doodle(drawingData: try JSONEncoder().encode(lines))
    let source = try #require(StickerSource(doodles: [drawing], index: 0, ink: .blue))
    let images = try await StickerPreviews.render(source)
    let image = try #require(images.images[.comic])
    var draft = StickerAnimationPreview(finish: .comic, enabled: true)
    draft.complete(await draft.check(images.animationDrawing), for: draft.id)
    let animated = try #require(draft.selected)
    var insertion = StickerInsertion()
    var limits = 0
    var announcements = 0
    func save(premium: Bool) -> SavedSticker? {
      func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       hasPremiumAccess: premium, onLimit: { limits += 1 }, announce: { _ in announcements += 1 })
      }
      submit(.add)
      if let id = insertion.verificationID { submit(.verified(id)) }
      return insertion.finish()
    }
    for _ in 0..<6 { _ = try #require(save(premium: false)) }
    #expect(save(premium: false) == nil)
    #expect(limits == 1 && !insertion.failed && announcements == 6)
    #expect(try store.stickers().count == 6)
    for _ in 6..<21 { _ = try #require(save(premium: true)) }
    #expect(save(premium: false) == nil)
    #expect(limits == 2 && !insertion.failed && announcements == 21)
    let pack = try await StickerPack().refreshed(from: store)
    #expect(pack.savedStickers.count == 21 && pack.stickers.count == 21)
    let pile = try await StickerPreview.loadPile(store: store)
    #expect(pile.count == 20)
    let oldest = try #require(pack.savedStickers.last)
    #expect(try Data(contentsOf: store.url(for: oldest)) == animated.png)
    for sticker in pack.savedStickers.prefix(15) { try store.remove(sticker, preferences: preferences) }
    #expect(save(premium: false) == nil)
    #expect(try store.stickers().count == 6)
    let restored = try #require(save(premium: true))
    #expect(restored.number == 22 && announcements == 22 && limits == 3)
    #expect(try Data(contentsOf: store.url(for: restored)) == animated.png)
  }

  @Test func corruptFileReservesNumberButNoSlot() async throws {
    try await withCollection { store, preferences, image in
      let corrupt = store.url(for: SavedSticker(finish: .comic, number: 70))
      let bytes = Data("not a PNG".utf8)
      try bytes.write(to: corrupt)
      let pack = try await StickerPack().refreshed(from: store)
      #expect(pack.savedStickers.count == 5)
      let sixth = try store.add(image, finish: .original, preferences: preferences, hasPremiumAccess: false)
      #expect(sixth.number == 71)
      #expect(throws: StickerCollection.LimitReached.self) {
        try store.add(image, finish: .original, preferences: preferences, hasPremiumAccess: false)
      }
      #expect(try Data(contentsOf: corrupt) == bytes)
    }
  }

  @Test func twoWindowsCompeteForOneSlot() async throws {
    try await withCollection { store, preferences, image in
      let other = try StickerCollection(container: store.directory.deletingLastPathComponent())
      let attempts = [store, other].map { collection in
        Task { @MainActor in
          do {
            return try collection.add(image, finish: .comic, preferences: preferences, hasPremiumAccess: false).number
          } catch is StickerCollection.LimitReached {
            return nil
          }
        }
      }
      var saved: [Int] = []
      for attempt in attempts {
        if let number = try await attempt.value { saved.append(number) }
      }
      #expect(saved == [6])
      #expect(try store.stickers().count == 6)
    }
  }

  @Test func pendingRequestChecksIdentityAndLiveCount() async throws {
    try await withCollection { store, preferences, image in
      let sixth = try store.add(image, finish: .comic, preferences: preferences)
      var insertion = StickerInsertion()
      let draft = StickerAnimationPreview()
      var limits = 0
      @MainActor func save(_ trigger: StickerInsertion.Trigger = .add) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       hasPremiumAccess: false, onLimit: { limits += 1 }, announce: { _ in })
      }
      save()
      let cancelled = try #require(insertion.verificationID)
      save()
      #expect(insertion.verificationID == cancelled)
      insertion.cancel()
      save()
      let expired = try #require(insertion.verificationID)
      save(.verified(cancelled))
      #expect(insertion.verificationID == expired)
      insertion.timeOut(expired)
      #expect(insertion.failed)
      save(.verified(expired))
      #expect(limits == 0)
      save()
      let free = try #require(insertion.verificationID)
      save(.verified(free))
      #expect(limits == 1)
      #expect(try store.stickers().count == 6)
      save()
      let pending = try #require(insertion.verificationID)
      try store.remove(sixth, preferences: preferences)
      save(.verified(free))
      save(.verified(pending))
      #expect(insertion.finish()?.number == 7)
      save(.verified(pending))
      #expect(insertion.verificationID == nil && limits == 1)
      #expect(try store.stickers().count == 6)
    }
  }

  #if targetEnvironment(simulator)
  @Test(.enabled(if: ProcessInfo.processInfo.environment["JOODLE_STOREKIT_TESTS"] == "1"))
  func defaultAccessDuringStartupAndAfterUpgrade() async throws {
    let session = try SKTestSession(configurationFileNamed: "Store")
    session.disableDialogs = true
    session.clearTransactions()
    defer {
      session.clearTransactions()
      session.resetToDefaultState()
    }
    let manager = SubscriptionManager.shared
    await StoreKitManager.shared.loadProducts()
    await manager.refreshSubscriptionFromStoreKit()
    try #require(!manager.hasPremiumAccess)
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .original, preferences: preferences)
      let grace = GracePeriodManager.shared
      grace.setGracePeriodStart(Date())
      let trial = try store.add(image, finish: .comic, preferences: preferences)
      grace.resetGracePeriod()
      try store.remove(trial, preferences: preferences)
      manager.subscriptionExpirationDate = Date().addingTimeInterval(-30)
      var insertion = StickerInsertion()
      let draft = StickerAnimationPreview()
      var limits = 0
      @MainActor func save(_ trigger: StickerInsertion.Trigger = .add) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       onLimit: { limits += 1 }, announce: { _ in })
      }
      save()
      let id = try #require(insertion.verificationID)
      let purchase = try await session.buyProduct(identifier: JoodleProducts.monthly)
      try #require(purchase.environment == .xcode)
      await StickerInsertion.verifyAccess()
      save(.verified(id))
      #expect(insertion.finish()?.number == 8)
      save(.verified(id))
      #expect(limits == 0 && insertion.addition == nil)
      session.billingGracePeriodIsEnabled = true
      session.shouldEnterBillingRetryOnRenewal = true
      try session.forceRenewalOfSubscription(productIdentifier: JoodleProducts.monthly)
      let subscription = try #require(StoreKitManager.shared.monthlyProduct?.subscription)
      let statuses = try await subscription.status
      #expect(statuses.contains { $0.state == .inGracePeriod })
      await manager.refreshSubscriptionFromStoreKit()
      save()
      #expect(insertion.finish()?.number == 9)
      session.clearTransactions()
      await manager.refreshSubscriptionFromStoreKit()
      try #require(!manager.hasPremiumAccess)
      save()
      let blocked = try #require(insertion.verificationID)
      await StickerInsertion.verifyAccess()
      save(.verified(blocked))
      #expect(limits == 1)
      let upgrade = try await session.buyProduct(identifier: JoodleProducts.yearly)
      try #require(upgrade.environment == .xcode)
      await manager.refreshSubscriptionFromStoreKit()
      save(.verified(blocked))
      #expect(try store.stickers().count == 8)
      save()
      #expect(insertion.finish()?.number == 10)
    }
  }
  #endif
}
