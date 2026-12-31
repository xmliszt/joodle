import Combine
import StoreKit
import Testing
import struct SwiftUI.Binding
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
      _ = try store.add(image, finish: .original, preferences: preferences, access: { .free })
    }
    let draft = StickerAnimationPreview()
    let mouth = StickerMouth(frame: CGRect(x: 20, y: 40, width: 240, height: 260))
    var changes = 0
    let observer = NotificationCenter.default.publisher(for: .stickerCollectionDidChange).sink { _ in changes += 1 }
    defer { observer.cancel() }
    var limits = 0
    var announcements = 0
    var insertion = StickerInsertion()
    @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
      insertion.save(draft, trigger: trigger, image: image, strokeCount: 2, store: { other },
                     preferences: preferences, onLimit: { limits += 1 },
                     announce: { _ in announcements += 1 })
    }
    func save(_ trigger: StickerInsertion.Trigger) {
      submit(trigger)
      if let id = insertion.verificationID { submit(.verified(id, .free)) }
    }
    func drop(_ point: CGPoint?) {
      insertion.lift(draft)
      insertion.hover(true, reduceMotion: true)
      save(.release(point, mouth))
    }
    var first = StickerInsertion()
    first.save(draft, image: image, store: { store }, preferences: preferences,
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
    let source = try #require(StickerSource(doodles: [drawing], index: 0, ink: .blue, style: .light))
    let images = try await StickerPreviews.render(source)
    let image = try #require(images.images[.comic])
    var draft = StickerAnimationPreview(finish: .comic, enabled: true)
    draft.complete(await draft.check(images.animationDrawing), for: draft.id)
    let animated = try #require(draft.selected)
    var insertion = StickerInsertion()
    var limits = 0
    var announcements = 0
    func save(premium: Bool) -> SavedSticker? {
      @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       onLimit: { limits += 1 }, announce: { _ in announcements += 1 })
      }
      submit(.add)
      if let id = insertion.verificationID { submit(.verified(id, premium ? .premium : .free)) }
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
      let sixth = try store.add(image, finish: .original, preferences: preferences, access: { .free })
      #expect(sixth.number == 71)
      #expect(throws: StickerCollection.LimitReached.self) {
        try store.add(image, finish: .original, preferences: preferences, access: { .free })
      }
      #expect(try Data(contentsOf: corrupt) == bytes)
    }
  }

  @Test func twoWindowsCompeteForOneSlot() async throws {
    try await withCollection { store, preferences, image in
      let other = try StickerCollection(container: store.directory.deletingLastPathComponent())
      let attempts = [store, other].map { collection in
        Task { @MainActor in
          var insertion = StickerInsertion()
          var limited = false
          let draft = StickerAnimationPreview()
          @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
            insertion.save(draft, trigger: trigger, image: image, store: { collection }, preferences: preferences,
                           onLimit: { limited = true }, announce: { _ in })
          }
          submit(.add)
          if let id = insertion.verificationID {
            submit(.verified(id, await Self.read([])))
          }
          return (insertion.finish()?.number, limited)
        }
      }
      var saved: [Int] = []
      var limits = 0
      for attempt in attempts {
        let (number, limited) = await attempt.value
        if let number { saved.append(number) }
        if limited { limits += 1 }
      }
      #expect(saved == [6] && limits == 1)
      #expect(try store.stickers().count == 6)
    }
  }

  @Test func deleteRequestKeepsASameNameReplacement() async throws {
    try await withCollection { store, preferences, _ in
      let sticker = try #require(try store.stickers().first)
      let url = store.url(for: sticker)
      let date = Date(timeIntervalSince1970: 1_800_000_000)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
      let pack = try await StickerPack().refreshed(from: store)
      let selected = StickerBookItem(sticker: sticker, revision: try #require(pack.revision(for: sticker)))
      let replacement = try #require(try StickerRenderer(
        drawingData: JSONEncoder().encode([PathData(points: [.zero, CGPoint(x: 100, y: 40)])]), inkColor: .red
      ).image(for: .original).pngData())
      try replacement.write(to: url, options: .atomic)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
      let refreshed = try await pack.refreshed(from: store)
      let posters = StickerBookPosters()
      for snapshot in [pack, refreshed] {
        #expect(throws: CocoaError.self) {
          try posters.remove(selected, from: store, in: snapshot, preferences: preferences)
        }
      }
      #expect(!posters.isRemoved(selected))
      #expect(try Data(contentsOf: url) == replacement)
      let current = StickerBookItem(sticker: sticker, revision: try #require(refreshed.revision(for: sticker)))
      try posters.remove(current, from: store, in: refreshed, preferences: preferences)
      #expect(posters.isRemoved(current) && !FileManager.default.fileExists(atPath: url.path))
    }
  }

  @Test func transparentPosterCountsTowardTheLimitAndCanBeDeleted() async throws {
    try await withCollection { store, preferences, image in
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let side = CGFloat(StickerRenderer.side)
      let blank = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in }
      let sticker = SavedSticker(finish: .original, number: 99)
      let url = store.url(for: sticker)
      try #require(blank.pngData()).write(to: url)
      let pack = try await StickerPack().refreshed(from: store)
      #expect(pack.savedStickers.count == 6 && pack.status == .loaded)
      #expect(await StickerPoster.load(url: url, finish: .original) == nil)
      #expect(throws: StickerCollection.LimitReached.self) {
        try store.add(image, finish: .original, preferences: preferences, access: { .free })
      }
      let item = StickerBookItem(sticker: sticker, revision: try #require(pack.revision(for: sticker)))
      try StickerBookPosters().remove(item, from: store, in: pack, preferences: preferences)
      _ = try store.add(image, finish: .original, preferences: preferences, access: { .free })
      #expect(try store.stickers().count == 6)
    }
  }

  @Test func sameDateReplacementInvalidatesBookAndReopensSixthSlot() async throws {
    try await withCollection { store, preferences, image in
      let sixth = try store.add(image, finish: .original, preferences: preferences)
      let url = store.url(for: sixth)
      let date = Date(timeIntervalSince1970: 1_800_000_000)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
      let pack = try await StickerPack().refreshed(from: store)
      #expect(pack.modifiedDate(for: sixth) == date)
      let other = try #require(try StickerRenderer(
        drawingData: JSONEncoder().encode([PathData(points: [.zero, CGPoint(x: 100, y: 40)])]), inkColor: .red
      ).image(for: .original).pngData())
      try other.write(to: url, options: .atomic)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
      let changed = try await pack.refreshed(from: store)
      #expect(changed.revision(for: sixth) != pack.revision(for: sixth))
      #expect(changed.modifiedDate(for: sixth) == date)
      let corrupt = Data(repeating: 0, count: other.count)
      try corrupt.write(to: url)
      try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
      #expect(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
      let refreshed = try await changed.refreshed(from: store)
      #expect(refreshed.savedStickers.count == 5 && refreshed.status == .partial)
      let replacement = try store.add(image, finish: .outline, preferences: preferences, access: { .free })
      #expect(replacement.number == 7)
      #expect(try Data(contentsOf: url) == corrupt)
      let full = try await refreshed.refreshed(from: store)
      #expect(full.savedStickers.count == 6)
    }
  }

  private struct Purchase: StickerEntitlement, Sendable {
    let productID: String
    var stickerOfferType: Transaction.OfferType?
    var stickerPaymentMode: Transaction.Offer.PaymentMode?
    var stickerOfferID: String?
    var expirationDate: Date? = .distantFuture
    var ownership: Transaction.OwnershipType = .purchased
    var revocationDate: Date? = nil
    var isUpgraded = false
  }

  @Test func verifiedPurchaseBlocksClaimBeforeSubscriptionRefresh() {
    var purchases = VerifiedTrialPurchases()
    let now = Date()
    let end = now.addingTimeInterval(60)
    var monthly = Purchase(productID: JoodleProducts.monthly, expirationDate: end)
    purchases.record(monthly, id: 1, now: now)
    #expect(purchases.blocksTrial(at: now))
    #expect(!purchases.blocksTrial(at: end))
    monthly.isUpgraded = true
    purchases.record(monthly, id: 1, now: now)
    #expect(!purchases.blocksTrial(at: now))
    var lifetime = Purchase(productID: JoodleProducts.lifetimePromo, expirationDate: nil)
    purchases.record(lifetime, id: 2, now: now)
    purchases.record(Purchase(productID: "other"), id: 3, now: now)
    #expect(purchases.blocksTrial(at: end))
    lifetime.revocationDate = now
    purchases.record(lifetime, id: 2, now: now)
    #expect(!purchases.blocksTrial(at: now))
    let grace = Purchase(productID: JoodleProducts.monthly, expirationDate: now.addingTimeInterval(-60))
    purchases.record(grace, id: 1, now: now, graceEnd: end)
    purchases.record(grace, id: 1, now: now)
    #expect(purchases.blocksTrial(at: now))
    #expect(!purchases.blocksTrial(at: end))
  }

  private typealias Entry = VerificationResult<Purchase>

  private static func verified(_ productID: String) async -> StickerPurchase {
    await StickerPurchase.read(AsyncStream<Entry> { output in
      output.yield(Entry.verified(Purchase(productID: productID)))
      output.finish()
    })
  }

  private static func read(_ entries: [Entry]) async -> StickerAccess {
    await StickerPurchase.verify {
      await StickerPurchase.read(AsyncStream { continuation in
        for entry in entries { continuation.yield(entry) }
        continuation.finish()
      })
    }.access
  }

  @Test func purchaseRechecksStickerAccessEvenWhenBillingRetryLooksActive() async {
    var access = StickerPurchase.free
    var completions = 0
    var attempts = 0
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in access }, onPurchaseComplete: { completions += 1 })
    let actions = PaywallActions(refresh: {}, ready: { _, _ in true })
    @MainActor func slide(active: Bool) async {
      await actions.purchase(configuration, request: actions.reserve(), productID: JoodleProducts.yearly,
                             selection: { JoodleProducts.yearly }, active: active) {
        attempts += 1
        #expect(actions.sliderLoading(configuration, active: true))
        #expect(actions.reserve() == nil)
        return false
      }
    }
    #expect(!actions.sliderLoading(configuration, active: true))
    await slide(active: true)
    #expect(attempts == 1 && !actions.busy)
    access = .unresolved
    await slide(active: true)
    #expect(actions.errorMessage != nil && completions == 0)
    #expect(!actions.sliderLoading(configuration, active: true))
    actions.errorMessage = nil
    access = await Self.verified(JoodleProducts.lifetime)
    await slide(active: false)
    await slide(active: false)
    #expect(completions == 1 && actions.errorMessage == nil && attempts == 1)
  }

  @Test func leavingDuringPurchaseVerificationDoesNotStartAPurchase() async {
    let actions = PaywallActions()
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      actions.dismiss()
      return .free
    })
    await actions.purchase(configuration, request: actions.reserve(), productID: JoodleProducts.yearly,
                           selection: { JoodleProducts.yearly }, active: false) {
      Issue.record("Purchase after dismissal")
      return true
    }
    #expect(!actions.busy && actions.errorMessage == nil)
  }

  @Test func dismissBeforeSlideCallbackSkipsVerificationAndPurchase() async throws {
    let actions = PaywallActions()
    let request = try #require(actions.reserve())
    actions.dismiss()
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      Issue.record("Verification after dismissal")
      return .free
    })
    await actions.purchase(configuration, request: request, productID: JoodleProducts.yearly,
                           selection: { JoodleProducts.yearly }, active: false) {
      Issue.record("Purchase after dismissal")
      return true
    }
    #expect(!actions.busy && actions.reserve() == nil)
  }

  @Test(arguments: [JoodleProducts.yearly, JoodleProducts.lifetimePromo, JoodleProducts.lifetime])
  func changingPlanOrPromotionDuringVerificationRequiresAnotherSlide(product: String) async throws {
    let actions = PaywallActions()
    var selected = product
    var promoActive = product == JoodleProducts.lifetimePromo
    var reads = 0
    var purchases: [String] = []
    let configuration = PaywallConfiguration(verifyStickerPurchase: { preferLifetime in
      #expect(preferLifetime)
      reads += 1
      if reads == 1 {
        if product == JoodleProducts.yearly { selected = JoodleProducts.monthly }
        else { promoActive.toggle() }
      }
      return .free
    })
    @MainActor func slide(_ id: UUID, _ productID: String) async {
      await actions.purchase(configuration, request: id, productID: productID, selection: {
        PaywallActions.eligibleProductID(selected, promoActive: promoActive)
      }, active: false) {
        purchases.append(productID)
        return false
      }
    }
    let first = try #require(actions.reserve())
    await slide(first, product)
    #expect(purchases.isEmpty && !actions.busy && actions.errorMessage == nil)
    selected = JoodleProducts.monthly
    let second = try #require(actions.reserve())
    await slide(first, selected)
    #expect(actions.busy && reads == 1 && purchases.isEmpty)
    await slide(second, selected)
    #expect(purchases == [JoodleProducts.monthly] && reads == 2 && !actions.busy)
  }

  @Test(arguments: ["delay", "verification", "beforePurchase", "promotion", "dismiss", "cancel"])
  func invalidatedStickerSlideCannotStartStoreKit(phase: String) async throws {
    let actions = PaywallActions()
    let plan = phase == "promotion" ? JoodleProducts.lifetimePromo : JoodleProducts.yearly
    let selection = Binding(get: { actions.selectedProductID }, set: { actions.selectedProductID = $0 })
    selection.wrappedValue = plan
    let first = try #require(actions.reserveSlide(plan))
    var calls = 0
    var reads = 0
    @MainActor func changeAndReturn() {
      selection.wrappedValue = JoodleProducts.monthly
      selection.wrappedValue = plan
    }
    if phase == "delay" { changeAndReturn() }
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      reads += 1
      switch phase {
      case "verification": changeAndReturn()
      case "promotion":
        selection.wrappedValue = JoodleProducts.lifetime
        selection.wrappedValue = plan
      case "dismiss": actions.dismiss()
      case "cancel": withUnsafeCurrentTask { $0?.cancel() }
      default: break
      }
      return .free
    })
    await actions.purchase(configuration, request: first, productID: plan,
                           selection: { selection.wrappedValue }, active: false) {
      if phase == "beforePurchase" { changeAndReturn() }
      if actions.beginPurchase(first, productID: plan, selection: selection.wrappedValue) { calls += 1 }
      return false
    }
    #expect(reads == (phase == "delay" ? 0 : 1))
    #expect(calls == 0 && !actions.sliderLoading(configuration, active: false))
    if phase == "dismiss" {
      #expect(actions.reserveSlide(plan) == nil)
      return
    }
    let retry = try #require(actions.reserveSlide(plan))
    #expect(!actions.beginPurchase(first, productID: plan, selection: plan))
    #expect(actions.beginPurchase(retry, productID: plan, selection: plan))
    #expect(!actions.beginPurchase(retry, productID: plan, selection: plan))
    changeAndReturn()
    #expect(actions.busy)
  }

  @Test func restoreNeedsANewEntitlementAndNeverReplaysTheBlockedAdd() async throws {
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .comic, preferences: preferences)
      var insertion = StickerInsertion()
      var limits = 0
      let draft = StickerAnimationPreview()
      @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       onLimit: { limits += 1 }, announce: { _ in })
      }
      submit(.add)
      let id = try #require(insertion.verificationID)
      submit(.verified(id, .free))
      #expect(limits == 1 && insertion.verificationID == nil)
      var entries: [Entry] = []
      var restored = 0
      let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
        await StickerPurchase.read(AsyncStream { output in
          for entry in entries { output.yield(entry) }
          output.finish()
        })
      }, onRestoreComplete: { restored += 1 })
      let actions = PaywallActions(refresh: {}, ready: { _, _ in true })
      for expected in [nil, JoodleProducts.yearly] {
        await actions.restore(configuration, active: true) { verify in
          #expect(verify != nil)
          #expect(actions.busy)
          if let expected { entries.append(.verified(Purchase(productID: expected))) }
          return await StoreKitManager.restoreResult(
            verify: verify, sync: {}, refresh: {}, sharedStatus: { (true, JoodleProducts.monthly) }
          ) { success, productID in
            #expect(productID == expected)
            #expect(success == (expected != nil))
          }
        }
        #expect(restored == (expected == nil ? 0 : 1))
        #expect((actions.errorMessage != nil) == (expected == nil))
        actions.errorMessage = nil
      }
      submit(.verified(id, .premium))
      #expect(try store.stickers().count == 6)
      submit(.add)
      let next = try #require(insertion.verificationID)
      submit(.verified(next, await Self.read(entries)))
      #expect(insertion.finish()?.number == 7)
    }
  }

  @Test func cancelledFailedAndUnverifiedRestoresLeaveControlsUsable() async {
    var reads = 0
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      reads += 1
      return .unresolved
    }, onRestoreComplete: { Issue.record("Unexpected restore") })
    let actions = PaywallActions()
    await actions.restore(configuration, active: true) { _ in .failure(StoreKitError.userCancelled) }
    #expect(!actions.busy && actions.errorMessage == nil)
    await actions.restore(configuration, active: true) { _ in .failure(URLError(.notConnectedToInternet)) }
    #expect(!actions.busy && actions.errorMessage != nil && reads == 0)
    actions.errorMessage = nil
    await actions.restore(configuration, active: true) { verify in
      await StoreKitManager.restoreResult(
        verify: verify, sync: {}, refresh: {}, sharedStatus: { (true, JoodleProducts.monthly) }
      ) { _, _ in
        Issue.record("Unresolved purchase reached analytics as a completed lookup")
      }
    }
    #expect(!actions.busy && actions.errorMessage != nil && reads == 1)
  }

  @Test func redemptionRequiresCurrentAccessAndBlocksConcurrentPurchaseAndRestore() async {
    let actions = PaywallActions(refresh: {}, ready: { _, _ in true })
    var access = StickerPurchase.free
    var restored = 0
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      #expect(actions.reserve() == nil)
      await actions.restore(PaywallConfiguration(verifyStickerPurchase: { _ in .free }), active: true) { _ in
        Issue.record("Concurrent sync")
        return .success(true)
      }
      return access
    }, onRestoreComplete: { restored += 1 })
    await actions.redeem(.success(()), request: actions.reserve(), configuration: configuration, active: true) {}.value
    #expect(restored == 0 && !actions.busy && actions.errorMessage == nil)
    access = .unresolved
    await actions.redeem(.success(()), request: actions.reserve(), configuration: configuration, active: true) {}.value
    #expect(restored == 0 && !actions.busy && actions.errorMessage != nil)
    actions.errorMessage = nil
    access = await Self.verified(JoodleProducts.yearly)
    await actions.redeem(.failure(StoreKitError.userCancelled), request: actions.reserve(), configuration: configuration, active: true) {}.value
    #expect(restored == 0 && !actions.busy && actions.errorMessage == nil)
    await actions.redeem(.success(()), request: actions.reserve(), configuration: configuration, active: false) {}.value
    #expect(restored == 1)
  }

  @Test(arguments: [JoodleProducts.lifetime, JoodleProducts.lifetimePromo])
  func lifetimeOwnershipUsesVerifiedIDsWithoutACatalog(plan: String) {
    let other = plan == JoodleProducts.lifetime ? JoodleProducts.lifetimePromo : JoodleProducts.lifetime
    #expect(PaywallActions.matchesProduct(plan, currentProductID: plan, purchasedProductIDs: [plan]))
    #expect(PaywallActions.matchesProduct(plan, currentProductID: other, purchasedProductIDs: [plan, other]))
    #expect(!PaywallActions.matchesProduct(plan, currentProductID: other, purchasedProductIDs: [plan]))
    #expect(!PaywallActions.matchesProduct(plan, currentProductID: other, purchasedProductIDs: [other]))
    #expect(!PaywallActions.matchesProduct(plan, currentProductID: nil, purchasedProductIDs: [plan]))
    #expect(!PaywallActions.matchesProduct(JoodleProducts.monthly, currentProductID: plan,
                                          purchasedProductIDs: [plan, JoodleProducts.monthly]))
  }

  @Test(arguments: ["purchase", "restore", "redemption", "owned"],
        [JoodleProducts.monthly, JoodleProducts.lifetime, JoodleProducts.lifetimePromo])
  func waitsForSharedPlanBeforeSuccess(action: String, plan: String) async throws {
    let (waiting, release) = AsyncStream<Void>.makeStream()
    let (started, signal) = AsyncStream<Void>.makeStream()
    var ready = false
    var events: [String] = []
    var completed: [String] = []
    let actions = PaywallActions(refresh: {
      signal.finish()
      for await _ in waiting {}
      ready = true
    }, ready: { ready && $0 == plan && !$1 })
    let configuration = PaywallConfiguration(verifyStickerPurchase: { preferLifetime in
      #expect(preferLifetime)
      if action == "purchase" { return .free }
      return await StickerPurchase.read(AsyncStream<Entry> { output in
        output.yield(.verified(Purchase(productID: JoodleProducts.monthly)))
        output.yield(.verified(Purchase(productID: JoodleProducts.yearly, ownership: .familyShared)))
        if plan != JoodleProducts.monthly { output.yield(.verified(Purchase(productID: plan))) }
        output.finish()
      }, preferLifetime: preferLifetime)
    }, onPurchaseComplete: { completed.append("owned") }, onRestoreComplete: { completed.append("restore") })
    let work = Task {
      defer { signal.finish() }
      switch action {
      case "restore":
        await actions.restore(configuration, active: false) { verify in
          await StoreKitManager.restoreResult(
            verify: verify, sync: {}, refresh: { Issue.record("Duplicate refresh") }, sharedStatus: { (false, nil) }
          ) { _, id in events.append(id ?? "") }
        }
      case "redemption":
        await actions.redeem(.success(()), request: actions.reserve(), configuration: configuration,
                             active: false) { Issue.record("Legacy refresh") }.value
      default:
        actions.selectedProductID = plan
        let request = try #require(actions.reserveSlide(plan))
        await actions.purchase(configuration, request: request, productID: plan, selection: { plan }, active: false,
                               celebrate: { completed.append("purchase") }) {
          #expect(actions.beginPurchase(request, productID: plan, selection: plan))
          return (try? StoreKitManager.confirmStickerPurchase(
            Entry.verified(Purchase(productID: plan)), productID: plan
          ) { events.append($0.productID) }) != nil
        }
      }
    }
    for await _ in started {}
    #expect(actions.busy && !ready && completed.isEmpty)
    #expect(events == (action == "purchase" || action == "restore" ? [plan] : []))
    #expect(actions.reserve() == nil)
    release.finish()
    try await work.value
    #expect(ready && completed == [action == "redemption" ? "restore" : action])
    #expect(actions.errorMessage == nil)
  }

  @Test(arguments: ["timeout", "dismiss", "cancel", "missing"])
  func verifiedChargeCannotBeRepeatedWhileSyncing(outcome: String) async throws {
    let plan = JoodleProducts.monthly
    let (waiting, release) = AsyncStream<Void>.makeStream()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (finished, finish) = AsyncStream<Void>.makeStream()
    var ready = false
    var attempts = 0
    var completed = 0
    var access = StickerPurchase.free
    var refreshes = 0
    let (checking, checked) = AsyncStream<Void>.makeStream()
    let actions = PaywallActions(timeout: outcome == "timeout" ? .zero : .seconds(8), refresh: {
      refreshes += 1
      signal.finish()
      if outcome != "missing" { for await _ in waiting {} }
      #expect(!Task.isCancelled)
      finish.finish()
    }, ready: { id, _ in
      if case .premium = access { checked.finish() }
      return ready && id == plan
    })
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in access }, onPurchaseComplete: {
      Issue.record("Unexpected completion")
    }, onRestoreComplete: { completed += 1 })
    actions.selectedProductID = plan
    let request = try #require(actions.reserveSlide(plan))
    let work = Task {
      await actions.purchase(configuration, request: request, productID: plan, selection: { plan }, active: false,
                             celebrate: { Issue.record("Premature celebration") }) {
        attempts += 1
        return actions.beginPurchase(request, productID: plan, selection: plan)
      }
    }
    for await _ in started {}
    if outcome == "dismiss" { actions.dismiss() }
    if outcome == "cancel" { work.cancel() }
    await work.value
    #expect(!actions.busy && actions.errorMessage == nil && actions.awaitingPlan)
    actions.selectedProductID = JoodleProducts.lifetime
    #expect(actions.reserveSlide(JoodleProducts.lifetime) == nil)
    await actions.purchase(configuration, request: request, productID: plan, selection: { plan }, active: false) {
      attempts += 1
      return true
    }
    await actions.retry(configuration)
    #expect(!actions.busy && completed == 0 && attempts == 1)
    access = await StickerPurchase.read(AsyncStream<Entry> { output in
      output.yield(.verified(Purchase(productID: plan)))
      output.yield(.verified(Purchase(productID: JoodleProducts.yearly, ownership: .familyShared)))
      output.finish()
    }, preferLifetime: true)
    if outcome == "timeout" {
      await actions.retry(configuration)
      #expect(refreshes == 1 && !actions.busy)
    }
    if outcome == "cancel" {
      let retry = Task {
        defer { checked.finish() }
        await actions.retry(configuration)
      }
      for await _ in checking {}
      #expect(actions.busy && completed == 0)
      ready = true
      await retry.value
    } else {
      ready = true
      await actions.retry(configuration)
    }
    #expect(completed == (outcome == "dismiss" ? 0 : 1))
    #expect(refreshes == 1)
    release.finish()
    for await _ in finished {}
    #expect(completed == (outcome == "dismiss" ? 0 : 1))
    #expect(attempts == 1 && actions.errorMessage == nil)
  }

  @Test(arguments: [true, false])
  func dismissalDuringRestoreOrRedemptionIgnoresLatePremium(restore: Bool) async {
    let actions = PaywallActions()
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      actions.dismiss()
      return await Self.verified(JoodleProducts.lifetime)
    }, onRestoreComplete: { Issue.record("Completion after dismissal") })
    if restore {
      await actions.restore(configuration, active: false) { verify in
        await StoreKitManager.restoreResult(
          verify: verify, sync: {}, refresh: {}, sharedStatus: { (false, nil) }
        ) { _, _ in
          Issue.record("Cancelled restore reported a result")
        }
      }
    } else {
      await actions.redeem(.success(()), request: actions.reserve(), configuration: configuration, active: false) {}.value
    }
    #expect(!actions.busy && actions.errorMessage == nil)
  }

  @Test func verifiedPurchaseRecordsTransactionOfferDetails() throws {
    var events: [VerifiedStickerPurchase] = []
    let yearly = Purchase(productID: JoodleProducts.yearly, stickerOfferType: .code, stickerOfferID: "gift")
    let trial = Purchase(productID: JoodleProducts.monthly, stickerOfferType: .introductory,
                         stickerPaymentMode: .freeTrial, stickerOfferID: "intro")
    for purchase in [yearly, trial] {
      _ = try StoreKitManager.confirmStickerPurchase(Entry.verified(purchase), productID: purchase.productID) {
        events.append($0)
      }
    }
    #expect(events.count == 2)
    let event = try #require(events.first)
    #expect(event.productID == JoodleProducts.yearly && event.isOfferCode && event.offerCodeID == "gift")
    #expect(!event.isTrial)
    let intro = try #require(events.last)
    #expect(intro.isTrial && !intro.isOfferCode && intro.offerCodeID == nil)
  }

  @Test func promoEligibilityCanReturnBeforeTheFinalPurchaseCheck() throws {
    let actions = PaywallActions()
    let plan = JoodleProducts.lifetimePromo
    actions.selectedProductID = plan
    let request = try #require(actions.reserveSlide(plan))
    actions.promotionChanged(active: false)
    actions.promotionChanged(active: true)
    #expect(!actions.beginPurchase(request, productID: plan, selection: plan))
    #expect(!actions.busy)
  }

  @Test func invalidPurchaseCannotRecordSuccess() {
    let id = JoodleProducts.monthly
    let results: [Entry] = [
      .unverified(Purchase(productID: id), .invalidSignature),
      .verified(Purchase(productID: "unrelated")),
      .verified(Purchase(productID: JoodleProducts.yearly)),
      .verified(Purchase(productID: id, expirationDate: nil)),
      .verified(Purchase(productID: id, expirationDate: .distantPast)),
      .verified(Purchase(productID: id, revocationDate: .now)),
      .verified(Purchase(productID: id, isUpgraded: true))
    ]
    for result in results {
      #expect(throws: StoreError.self) {
        _ = try StoreKitManager.confirmStickerPurchase(result, productID: id) { _ in
          Issue.record("Invalid purchase reached success analytics")
        }
      }
    }
  }

  @Test func restoreRecordsOnlyVerifiedOutcomesAndPrefersLifetime() async {
    var events: [String?] = []
    let subscription = Entry.verified(Purchase(productID: JoodleProducts.monthly))
    let unverified = Entry.unverified(Purchase(productID: JoodleProducts.yearly), .invalidSignature)
    let lifetime = Entry.verified(Purchase(productID: JoodleProducts.lifetimePromo))
    let family = Entry.verified(Purchase(productID: JoodleProducts.yearly, ownership: .familyShared))
    for entries in [[unverified], [], [subscription, unverified], [family, subscription], [subscription, lifetime]] {
      let actions = PaywallActions(refresh: {}, ready: { _, _ in true })
      let configuration = PaywallConfiguration(verifyStickerPurchase: { preferLifetime in
        await StickerPurchase.read(AsyncStream { output in
          for entry in entries { output.yield(entry) }
          output.finish()
        }, preferLifetime: preferLifetime)
      })
      await actions.restore(configuration, active: true) { verify in
        await StoreKitManager.restoreResult(
          verify: verify, sync: {}, refresh: {}, sharedStatus: { (true, JoodleProducts.yearly) }
        ) { success, id in
          #expect(success == (id != nil))
          events.append(id)
        }
      }
    }
    #expect(events == [nil, JoodleProducts.monthly, JoodleProducts.yearly, JoodleProducts.lifetimePromo])
  }

  @Test func verifiedStickerRestoreBlocksTrialBeforeThePlanRefresh() async {
    let now = Date()
    var purchases = VerifiedTrialPurchases()
    var refreshed = false
    let actions = PaywallActions(refresh: {
      #expect(purchases.blocksTrial(at: now))
      refreshed = true
    }, ready: { _, _ in true })
    let configuration = PaywallConfiguration(verifyStickerPurchase: { preferLifetime in
      let entries = AsyncStream<Entry> { output in
        output.yield(.verified(Purchase(productID: JoodleProducts.lifetime)))
        output.finish()
      }
      return await StickerPurchase.read(entries, preferLifetime: preferLifetime) { transaction in
        purchases.record(transaction, id: 1, now: now)
      }
    })
    #expect(!purchases.blocksTrial(at: now))
    await actions.restore(configuration, active: true) { verify in
      await StoreKitManager.restoreResult(verify: verify, sync: {}, refresh: {}, sharedStatus: { (false, nil) }) { _, _ in }
    }
    #expect(refreshed)
    #expect(purchases.blocksTrial(at: now))
  }

  @Test(arguments: [true, false])
  func cancelledSyncAndTimedOutRestoreDoNotReportNoPurchases(cancel: Bool) async {
    let actions = PaywallActions()
    var reads = 0
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in
      reads += 1
      return await StickerPurchase.verify(timeout: .zero) { .free }
    })
    await actions.restore(configuration, active: true) { verify in
      await StoreKitManager.restoreResult(
        verify: verify, sync: { if cancel { throw StoreKitError.userCancelled } },
        refresh: {}, sharedStatus: { (true, JoodleProducts.monthly) }
      ) { _, _ in Issue.record("Incomplete restore reached analytics") }
    }
    #expect(reads == (cancel ? 0 : 1))
    #expect(!actions.busy && (actions.errorMessage == nil) == cancel)
  }

  @Test func otherPaywallsStillUseTheSharedFlagAfterRefresh() async throws {
    let actions = PaywallActions()
    var completed = 0
    let configuration = PaywallConfiguration(onPurchaseComplete: { completed += 1 }, onRestoreComplete: { completed += 1 })
    #expect(actions.sliderLoading(configuration, active: true))
    await actions.purchase(configuration, request: nil, productID: JoodleProducts.yearly,
                           selection: { nil }, active: true) {
      Issue.record("Unexpected purchase")
      return true
    }
    #expect(completed == 1)
    var active = false
    await actions.restore(configuration, active: active) { verify in
      #expect(verify == nil)
      active = true
      return .success(true)
    }
    #expect(completed == 2)
    await actions.redeem(.success(()), request: nil, configuration: configuration, active: active) { active = false }.value
    #expect(completed == 2)
    await actions.purchase(configuration, request: nil, productID: JoodleProducts.yearly,
                           selection: { nil }, active: false) { true }
    #expect(actions.busy)
    var events: [Bool] = []
    let result = await StoreKitManager.restoreResult(
      verify: nil, sync: {}, refresh: { active = true }, sharedStatus: { (active, JoodleProducts.monthly) }
    ) { success, id in
      #expect(id == JoodleProducts.monthly)
      events.append(success)
    }
    #expect(try result.get())
    _ = await StoreKitManager.restoreResult(
      verify: nil, sync: { throw StoreKitError.userCancelled }, refresh: {}, sharedStatus: { (true, nil) }
    ) { success, _ in events.append(success) }
    #expect(events == [true, false])
  }

  @Test func activeAndBillingGraceSubscriptionsAndLifetimeAreCurrent() async {
    let active = Purchase(productID: JoodleProducts.monthly, expirationDate: .distantFuture)
    let grace = Purchase(productID: JoodleProducts.yearly, expirationDate: .distantPast)
    #expect(await Self.read([.verified(active)]) == .premium)
    #expect(await Self.read([.verified(grace)]) == .premium)
    for id in [JoodleProducts.lifetime, JoodleProducts.lifetimePromo] {
      #expect(await Self.read([.verified(Purchase(productID: id))]) == .premium)
    }
  }

  @Test func familyEntitlementWinsAmongIneligibleEntries() async {
    let family = Purchase(productID: JoodleProducts.yearly, ownership: .familyShared)
    let ineligible: [Entry] = [
      .verified(Purchase(productID: "unrelated")),
      .unverified(Purchase(productID: "unrelated"), .invalidSignature),
      .verified(Purchase(productID: JoodleProducts.monthly, isUpgraded: true)),
      .verified(Purchase(productID: JoodleProducts.lifetime, revocationDate: .distantPast))
    ]
    #expect(await Self.read(ineligible) == .free)
    let incomplete = ineligible + [.unverified(Purchase(productID: JoodleProducts.monthly), .invalidSignature)]
    #expect(await Self.read(incomplete) == .unresolved)
    #expect(await Self.read(incomplete + [.verified(family)]) == .premium)
  }

  @Test func lapsedOrRevokedPurchasesAreAbsentFromNextRead() async {
    #expect(await Self.read([]) == .free)
    for id in [JoodleProducts.yearly, JoodleProducts.lifetime] {
      #expect(await Self.read([.verified(Purchase(productID: id))]) == .premium)
      #expect(await Self.read([]) == .free)
      #expect(await Self.read([.unverified(Purchase(productID: id), .invalidSignature)]) == .unresolved)
    }
    let failed = AsyncThrowingStream<Entry, Error> { $0.finish(throwing: CocoaError(.fileReadUnknown)) }
    #expect(await StickerPurchase.read(failed) == .unresolved)
    #expect(StandalonePaywallView.stickerLimit(actions: PaywallActions()).verifyStickerPurchase != nil)
    #expect(StandalonePaywallView(source: "widget").verifyStickerPurchase == nil)
  }

  @Test(arguments: [true, false])
  func cancelledOrTimedOutReadNeverConfirmsFree(cancel: Bool) async {
    let (entries, output) = AsyncStream<Entry>.makeStream()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let wait = Task {
      await StickerPurchase.verify(timeout: cancel ? .seconds(8) : .milliseconds(20)) {
        signal.finish()
        return await StickerPurchase.read(entries)
      }
    }
    for await _ in started {}
    if cancel { wait.cancel() }
    #expect(await wait.value == .unresolved)
    output.finish()
  }

  @Test func trialAppliesOnlyAtCapacityAndIsCheckedAtCommit() async throws {
    try await withCollection { store, preferences, image in
      var insertion = StickerInsertion()
      let draft = StickerAnimationPreview()
      var end = Date.distantPast
      var checks = 0
      @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       trialEnd: { checks += 1; return end }, announce: { _ in })
      }
      submit(.add)
      #expect(insertion.finish()?.number == 6 && checks == 0)
      submit(.add)
      let id = try #require(insertion.verificationID)
      end = .distantFuture
      submit(.verified(id, .free))
      #expect(insertion.finish()?.number == 7)
      submit(.add)
      #expect(insertion.finish()?.number == 8)
      end = .distantPast
      submit(.add)
      #expect(insertion.verificationID != nil && insertion.addition == nil)
    }
  }

  @Test(arguments: [true, false])
  func delayedLaunchReadBelongsOnlyToItsAdd(paid: Bool) async throws {
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .comic, preferences: preferences)
      var insertion = StickerInsertion()
      let draft = StickerAnimationPreview()
      var limits = 0
      @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       onLimit: { limits += 1 }, announce: { _ in })
      }
      submit(.add)
      let id = try #require(insertion.verificationID)
      let (entries, output) = AsyncStream<Entry>.makeStream()
      let (started, signal) = AsyncStream<Void>.makeStream()
      let read = Task {
        await StickerPurchase.verify {
          signal.finish()
          return await StickerPurchase.read(entries)
        }
      }
      for await _ in started {}
      submit(.add)
      #expect(insertion.verificationID == id && limits == 0)
      #expect(try store.stickers().count == 6)
      if paid { output.yield(.verified(Purchase(productID: JoodleProducts.yearly))) }
      output.finish()
      submit(.verified(id, await read.value.access))
      #expect(limits == (paid ? 0 : 1))
      #expect(insertion.finish()?.number == (paid ? 7 : nil))
      submit(.verified(id, .premium))
      #expect(try store.stickers().count == (paid ? 7 : 6))
      submit(.add)
      let next = try #require(insertion.verificationID)
      submit(.verified(next, await Self.read([])))
      #expect(limits == (paid ? 1 : 2))
    }
  }

  @Test func departureRetryAndDeletionRecheckTheCurrentRequest() async throws {
    try await withCollection { store, preferences, image in
      let sixth = try store.add(image, finish: .comic, preferences: preferences)
      var insertion = StickerInsertion()
      var draft = StickerAnimationPreview()
      var limits = 0
      @MainActor func submit(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       onLimit: { limits += 1 }, announce: { _ in })
      }
      submit(.add)
      let cancelled = try #require(insertion.verificationID)
      insertion.cancel()
      submit(.verified(cancelled, .premium))
      submit(.add)
      let expired = try #require(insertion.verificationID)
      submit(.verified(cancelled, .free))
      #expect(insertion.verificationID == expired)
      let unverified = Entry.unverified(Purchase(productID: JoodleProducts.yearly), .invalidSignature)
      submit(.verified(expired, await Self.read([unverified])))
      #expect(insertion.failed && insertion.selection == nil)
      draft.select(.outline)
      submit(.add)
      let pending = try #require(insertion.verificationID)
      submit(.verified(expired, .premium))
      #expect(try store.stickers().count == 6)
      try store.remove(sixth, preferences: preferences)
      submit(.verified(pending, await Self.read([])))
      let saved = try #require(insertion.addition)
      _ = insertion.finish()
      #expect(saved.number == 7 && saved.finish == .outline)
      submit(.verified(pending, .premium))
      #expect(insertion.verificationID == nil && limits == 0)
      #expect(try store.stickers().count == 6)
    }
  }

  @Test(arguments: [StickerAccess.premium, .free])
  func dropRejectsChangedPileAfterRelease(access: StickerAccess) async throws {
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .comic, preferences: preferences)
      let contents = StickerContents()
      await contents.reload(store: store)
      let mouth = StickerMouth(frame: CGRect(x: 20, y: 40, width: 240, height: 260))
      var insertion = StickerInsertion()
      let draft = StickerAnimationPreview()
      insertion.lift(draft, contents: contents)
      insertion.hover(true, reduceMotion: true)
      insertion.save(draft, trigger: .release(mouth.center(), mouth), image: image, store: { store },
                     preferences: preferences)
      let pending = try #require(insertion.verificationID)
      contents.invalidate()
      await contents.reload(store: store)
      insertion.save(draft, trigger: .verified(pending, access), image: image, store: { store }, preferences: preferences,
                     onLimit: { Issue.record("Stale drop opened the sheet") }, announce: { _ in Issue.record("Stale save") })
      #expect(insertion.verificationID == nil && insertion.addition == nil && !insertion.failed)
      #expect(try store.stickers().count == 6)
    }
  }

  @Test(arguments: [false, true])
  func pendingAddSavesOneStillAndKeepsPowerUntilEligibilityResolves(eligible: Bool) async throws {
    try await withCollection { store, preferences, image in
      var draft = StickerAnimationPreview(enabled: true)
      draft.complete(.success(StickerAnimation(finish: .original, strokeCount: 2, frameCount: 2, png: Data())), for: draft.id)
      draft.select(.outline)
      var insertion = StickerInsertion()
      for _ in 0..<2 {
        insertion.save(draft, image: image, store: { store }, preferences: preferences, announce: { _ in })
      }
      let completed = insertion.finish()
      let saved = try #require(completed)
      #expect(try store.stickers().count == 6)
      #expect(saved.finish == .outline)
      #expect(try Data(contentsOf: store.url(for: saved)) == image.pngData())
      #expect(insertion.controls(draft).enabled)
      #expect(!draft.ready)
      let result = StickerAnimation(finish: .outline, strokeCount: 2, frameCount: 2, png: Data())
      draft.complete(eligible ? .success(result) : .failure(.tooComplex), for: draft.id)
      #expect(draft.enabled == eligible)
      #expect(draft.ready == eligible)
      let repeated = insertion.finish()
      #expect(repeated == nil)
    }
  }

  @Test func acceptedFormatStaysFrozenButRetryUsesVisibleAnimatedSelection() async throws {
    let paths = [0, 300, 150].map { y in
      PathData(points: [CGPoint(x: 0, y: y), CGPoint(x: 300, y: y)])
    }
    let drawing = Doodle(drawingData: try JSONEncoder().encode(paths))
    let source = try #require(StickerSource(doodles: [drawing], index: 0, ink: .blue, style: .light))
    let images = try await StickerPreviews.render(source)
    let image = try #require(images.images[.comic])
    try await withCollection { store, preferences, _ in
      _ = try store.add(image, finish: .comic, preferences: preferences)
      var draft = StickerAnimationPreview(finish: .comic, enabled: true)
      var insertion = StickerInsertion()
      insertion.save(draft, image: image, store: { store }, preferences: preferences)
      let id = try #require(insertion.verificationID)
      var accepted = insertion
      draft.complete(await draft.check(images.animationDrawing), for: draft.id)
      let animated = try #require(draft.selected)
      accepted.save(draft, trigger: .verified(id, .premium), image: image, store: { store }, preferences: preferences,
                    announce: { _ in })
      let still = try #require(accepted.addition)
      #expect(try Data(contentsOf: store.url(for: still)) == image.pngData())
      insertion.save(draft, trigger: .verified(id, .unresolved), image: image, store: { store }, preferences: preferences)
      #expect(insertion.selection == nil && insertion.controls(draft).ready)
      insertion.save(draft, image: image, store: { store }, preferences: preferences)
      let retryID = try #require(insertion.verificationID)
      insertion.save(draft, trigger: .verified(retryID, .premium), image: image, store: { store }, preferences: preferences,
                     announce: { _ in })
      let retry = try #require(insertion.addition)
      #expect(try Data(contentsOf: store.url(for: retry)) == animated.png)
    }
  }
}
