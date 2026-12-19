import Combine
import StoreKit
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
    var expirationDate: Date? = nil
    var ownership: Transaction.OwnershipType = .purchased
    var revocationDate: Date? = nil
    var isUpgraded = false
  }

  private typealias Entry = VerificationResult<Purchase>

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
    let configuration = PaywallConfiguration(verifyStickerPurchase: { access }, onPurchaseComplete: { completions += 1 })
    let actions = PaywallActions()
    #expect(!actions.sliderLoading(configuration, active: true))
    #expect(await actions.beginPurchase(configuration, active: true))
    #expect(actions.sliderLoading(configuration, active: true))
    #expect(!(await actions.beginPurchase(configuration, active: true)))
    actions.purchaseDidNotComplete()
    access = .unresolved
    #expect(!(await actions.beginPurchase(configuration, active: true)))
    #expect(actions.errorMessage != nil && completions == 0)
    #expect(!actions.sliderLoading(configuration, active: true))
    actions.errorMessage = nil
    access = .premium(JoodleProducts.lifetime)
    #expect(!(await actions.beginPurchase(configuration, active: false)))
    #expect(!(await actions.beginPurchase(configuration, active: false)))
    #expect(completions == 1 && actions.errorMessage == nil)
  }

  @Test func leavingDuringPurchaseVerificationDoesNotStartAPurchase() async {
    let actions = PaywallActions()
    let configuration = PaywallConfiguration(verifyStickerPurchase: {
      actions.cancelPurchaseCheck()
      return .free
    })
    #expect(!(await actions.beginPurchase(configuration, active: false)))
    #expect(!actions.busy && actions.errorMessage == nil)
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
      let configuration = PaywallConfiguration(verifyStickerPurchase: {
        await StickerPurchase.read(AsyncStream { output in
          for entry in entries { output.yield(entry) }
          output.finish()
        })
      }, onRestoreComplete: { restored += 1 })
      let actions = PaywallActions()
      for expected in [nil, JoodleProducts.yearly] {
        await actions.restore(configuration, active: true) { verify in
          #expect(verify != nil && actions.busy)
          if let expected { entries.append(.verified(Purchase(productID: expected))) }
          do {
            let result = try await StoreKitManager.restoreResult(
              verify: verify, active: true, productID: JoodleProducts.monthly
            )
            #expect(result.productID == expected)
            #expect(result.success == (expected != nil))
            return .success(result.success)
          } catch {
            Issue.record(error)
            return .failure(error)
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
    let configuration = PaywallConfiguration(verifyStickerPurchase: {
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
      do {
        _ = try await StoreKitManager.restoreResult(verify: verify, active: true, productID: JoodleProducts.monthly)
        Issue.record("Unresolved purchase reached analytics as a completed lookup")
        return .success(true)
      } catch {
        return .failure(error)
      }
    }
    #expect(!actions.busy && actions.errorMessage != nil && reads == 1)
  }

  @Test func redemptionRequiresCurrentAccessAndBlocksConcurrentPurchaseAndRestore() async {
    let actions = PaywallActions()
    var access = StickerPurchase.free
    var restored = 0
    let configuration = PaywallConfiguration(verifyStickerPurchase: { access }, onRestoreComplete: { restored += 1 })
    await actions.redeem(.success(()), configuration: configuration, active: true) {
      #expect(!(await actions.beginPurchase(configuration, active: true)))
      await actions.restore(configuration, active: true) { _ in
        Issue.record("Concurrent sync")
        return .success(true)
      }
    }
    #expect(restored == 0 && !actions.busy)
    access = .unresolved
    actions.errorMessage = nil
    await actions.redeem(.success(()), configuration: configuration, active: true) {}
    #expect(restored == 0 && !actions.busy && actions.errorMessage != nil)
    actions.errorMessage = nil
    access = .premium(JoodleProducts.yearly)
    await actions.redeem(.failure(StoreKitError.userCancelled), configuration: configuration, active: true) {}
    #expect(restored == 0 && !actions.busy && actions.errorMessage == nil)
    access = .free
    await actions.redeem(.success(()), configuration: configuration, active: false) {
      access = .premium(JoodleProducts.yearly)
    }
    #expect(restored == 1)
  }

  @Test func otherPaywallsStillUseTheSharedFlagAfterRefresh() async throws {
    let actions = PaywallActions()
    var completed = 0
    let configuration = PaywallConfiguration(onPurchaseComplete: { completed += 1 }, onRestoreComplete: { completed += 1 })
    #expect(actions.sliderLoading(configuration, active: true))
    #expect(!(await actions.beginPurchase(configuration, active: true)))
    #expect(completed == 1)
    var active = false
    await actions.restore(configuration, active: active) { verify in
      #expect(verify == nil)
      active = true
      return .success(true)
    }
    #expect(completed == 2)
    await actions.redeem(.success(()), configuration: configuration, active: active) { active = false }
    #expect(completed == 2)
    #expect(await actions.beginPurchase(configuration, active: false))
    let result = try await StoreKitManager.restoreResult(verify: nil, active: true, productID: JoodleProducts.monthly)
    #expect(result.success && result.productID == JoodleProducts.monthly)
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
    #expect(StandalonePaywallView.stickerLimit.verifyStickerPurchase != nil)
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

  @Test func acceptedFormatStaysFrozenButRetryUsesVisibleAnimatedSelection() async throws {
    let paths = [0, 300, 150].map { y in
      PathData(points: [CGPoint(x: 0, y: y), CGPoint(x: 300, y: y)])
    }
    let drawing = Doodle(drawingData: try JSONEncoder().encode(paths))
    let source = try #require(StickerSource(doodles: [drawing], index: 0, ink: .blue))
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
