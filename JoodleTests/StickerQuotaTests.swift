import Combine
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
    func submit(_ trigger: StickerInsertion.Trigger) {
      insertion.save(draft, trigger: trigger, image: image, strokeCount: 2, store: { other },
                     preferences: preferences, access: { .free }, onLimit: { limits += 1 },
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
    first.save(draft, image: image, store: { store }, preferences: preferences, access: { .free },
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
                       access: { premium ? .premium : .free }, onLimit: { limits += 1 }, announce: { _ in announcements += 1 })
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
          do {
            return try collection.add(image, finish: .comic, preferences: preferences, access: { .free }).number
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
        let insertionAccess: StickerAccess = insertion.verificationID == nil ? .unresolved : .free
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       access: { insertionAccess }, onLimit: { limits += 1 }, announce: { _ in })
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

  @Test func expiryWhileRefreshingNeedsEvidenceAtWrite() async throws {
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .original, preferences: preferences)
      let expiry = Date.now
      var entitlement = StoreKitManager.EntitlementRead()
      let pending = entitlement.begin()
      func access() -> StickerAccess {
        .resolve(lifetime: false, subscriptionEnd: expiry, trialEnd: nil, entitlement: entitlement, now: expiry)
      }
      var insertion = StickerInsertion()
      var limits = 0
      let draft = StickerAnimationPreview()
      @MainActor func save(_ trigger: StickerInsertion.Trigger) {
        insertion.save(draft, trigger: trigger, image: image, store: { store }, preferences: preferences,
                       access: access, onLimit: { limits += 1 }, announce: { _ in })
      }
      save(.add)
      let id = try #require(insertion.verificationID)
      #expect(limits == 0 && insertion.addition == nil)
      #expect(entitlement.finish(pending, purchased: false, complete: true, graceEnd: nil) == true)
      save(.verified(id))
      #expect(limits == 1 && insertion.verificationID == nil)
      #expect(try store.stickers().count == 6)
      let grace = entitlement.begin()
      #expect(entitlement.finish(grace, purchased: true, complete: true, graceEnd: expiry.addingTimeInterval(60)) == true)
      save(.add)
      #expect(insertion.finish()?.number == 7 && limits == 1)
    }
  }

  @Test func lifetimeTrialPaidAndVerifiedBillingGraceRespectTheirEndDates() {
    let now = Date.now
    let later = now.addingTimeInterval(10)
    var entitlement = StoreKitManager.EntitlementRead()
    func access(lifetime: Bool = false, trial: Date? = nil, paid: Date? = nil, at date: Date = now) -> StickerAccess {
      .resolve(lifetime: lifetime, subscriptionEnd: paid, trialEnd: trial, entitlement: entitlement, now: date)
    }
    #expect(access(lifetime: true) == .premium)
    #expect(access(trial: later) == .premium)
    #expect(access(paid: later) == .premium)
    #expect(access(trial: now, paid: now) == .unresolved)
    let grace = entitlement.begin()
    #expect(entitlement.finish(grace, purchased: true, complete: true, graceEnd: later) == true)
    #expect(access(paid: now) == .premium)
    #expect(access(paid: now, at: later) == .unresolved)
  }

  @Test func coldLaunchWaitsForConnectivityAndPaidEvidence() async {
    var connected = false
    var paidUntil: Date?
    var refreshes = 0
    let access = await StickerAccess.wait(current: {
      .resolve(lifetime: false, subscriptionEnd: paidUntil, trialEnd: nil, entitlement: .init())
    }, connected: {
      defer { connected = true }
      return connected
    }, started: { nil }, refresh: {
      #expect(connected)
      refreshes += 1
      paidUntil = .distantFuture
    })
    #expect(access == .premium && refreshes == 1)
  }

  @Test func unavailableAndAlreadyFreeDoNotStartExtraChecks() async {
    var refreshes = 0
    let offline = await StickerAccess.wait(timeout: .milliseconds(10), current: { .unresolved },
                                         connected: { false }, started: { nil }, refresh: { refreshes += 1 })
    #expect(offline == .unresolved && refreshes == 0)
    let free = await StickerAccess.wait(current: { .free }, connected: { true }, started: { nil },
                                        refresh: { refreshes += 1 })
    #expect(free == .free && refreshes == 0)
    let unavailable = await StickerAccess.wait(current: { .unresolved }, connected: { true }, started: { nil },
                                               refresh: { refreshes += 1 })
    #expect(unavailable == .unresolved && refreshes == 1)
    #expect(StandalonePaywallView.stickerLimit.verifiedFree)
    #expect(!StandalonePaywallView(source: "widget").verifiedFree)
  }

  @Test func onlyCurrentCompleteReadsCanConfirmFree() async {
    var entitlement = StoreKitManager.EntitlementRead()
    let incomplete = entitlement.begin()
    #expect(entitlement.finish(incomplete, purchased: false, complete: false, graceEnd: nil) == false)
    #expect(!entitlement.confirmedFree)
    let cancelled = entitlement.begin()
    let task = Task { @MainActor in
      entitlement.finish(cancelled, purchased: false, complete: true, graceEnd: nil)
    }
    task.cancel()
    #expect(await !task.value)
    #expect(!entitlement.confirmedFree)
    let slow = entitlement.begin()
    let latest = entitlement.begin()
    #expect(entitlement.finish(latest, purchased: false, complete: true, graceEnd: nil) == true)
    #expect(entitlement.finish(slow, purchased: true, complete: true, graceEnd: .distantFuture) == false)
    #expect(entitlement.confirmedFree && entitlement.billingGraceEnd == nil)
  }

  @Test func laterRefreshResolvesBeforeSlowReadAndRejectsItsStaleEmptyResult() async {
    var entitlement = StoreKitManager.EntitlementRead()
    let (gate, release) = AsyncStream<Void>.makeStream()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (finished, done) = AsyncStream<Void>.makeStream()
    let waiter = Task { @MainActor in
      await StickerAccess.wait(current: {
        .resolve(lifetime: false, subscriptionEnd: nil, trialEnd: nil, entitlement: entitlement)
      }, connected: { true }, started: { entitlement.started }, refresh: {
        let slow = entitlement.begin()
        signal.finish()
        for await _ in gate {}
        #expect(!Task.isCancelled)
        #expect(entitlement.finish(slow, purchased: false, complete: true, graceEnd: nil) == false)
        done.finish()
      })
    }
    for await _ in started {}
    let later = entitlement.begin()
    #expect(entitlement.finish(later, purchased: true, complete: true, graceEnd: .distantFuture) == true)
    #expect(await waiter.value == .premium)
    release.finish()
    for await _ in finished {}
    #expect(!entitlement.confirmedFree)
  }

  @Test(arguments: [true, false])
  func cancelledOrTimedOutWaitDoesNotCancelSharedRefresh(cancel: Bool) async {
    let (gate, release) = AsyncStream<Void>.makeStream()
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (finished, done) = AsyncStream<Void>.makeStream()
    let waiter = Task { @MainActor in
      await StickerAccess.wait(timeout: cancel ? .seconds(8) : .milliseconds(50), current: { .unresolved },
                               connected: { true }, started: { nil }, refresh: {
        signal.finish()
        for await _ in gate {}
        #expect(!Task.isCancelled)
        done.finish()
      })
    }
    for await _ in started {}
    if cancel { waiter.cancel() }
    #expect(await waiter.value == .unresolved)
    release.finish()
    for await _ in finished {}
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
      insertion.save(draft, image: image, store: { store }, preferences: preferences, access: { .unresolved })
      let id = try #require(insertion.verificationID)
      var accepted = insertion
      draft.complete(await draft.check(images.animationDrawing), for: draft.id)
      let animated = try #require(draft.selected)
      accepted.save(draft, trigger: .verified(id), image: image, store: { store }, preferences: preferences,
                    access: { .premium }, announce: { _ in })
      let still = try #require(accepted.addition)
      #expect(try Data(contentsOf: store.url(for: still)) == image.pngData())
      insertion.timeOut(id)
      #expect(insertion.selection == nil && insertion.controls(draft).ready)
      insertion.save(draft, image: image, store: { store }, preferences: preferences, access: { .premium },
                     announce: { _ in })
      let retry = try #require(insertion.addition)
      #expect(try Data(contentsOf: store.url(for: retry)) == animated.png)
    }
  }

  @Test func expiredDuringNumberingAndUnavailableCompletionLeaveRetry() async throws {
    try await withCollection { store, preferences, image in
      _ = try store.add(image, finish: .original, preferences: preferences)
      var reads = 0
      var insertion = StickerInsertion()
      var limits = 0
      let draft = StickerAnimationPreview()
      insertion.save(draft, image: image, store: { store }, preferences: preferences, access: {
        reads += 1
        return reads == 1 ? .premium : .unresolved
      }, onLimit: { limits += 1 })
      let id = try #require(insertion.verificationID)
      insertion.save(draft, trigger: .verified(id), image: image, store: { store }, preferences: preferences,
                     access: { .unresolved }, onLimit: { limits += 1 })
      #expect(insertion.failed && insertion.selection == nil && insertion.verificationID == nil)
      insertion.save(draft, trigger: .verified(id), image: image, store: { store }, preferences: preferences,
                     access: { .premium }, onLimit: { limits += 1 })
      #expect(try store.stickers().count == 6)
      #expect(limits == 0)
    }
  }

  @Test func retryCanSupersedeStalledRefreshAndConfirmFree() async {
    var entitlement = StoreKitManager.EntitlementRead()
    let stalled = entitlement.begin(at: .now - .seconds(10))
    let result = await StickerAccess.wait(current: {
      .resolve(lifetime: false, subscriptionEnd: nil, trialEnd: nil, entitlement: entitlement)
    }, connected: { true }, started: { entitlement.started }, refresh: {
      let next = entitlement.begin()
      #expect(entitlement.finish(next, purchased: false, complete: true, graceEnd: nil) == true)
    })
    #expect(result == .free)
    #expect(entitlement.finish(stalled, purchased: true, complete: true, graceEnd: .distantFuture) == false)
    #expect(StickerAccess.resolve(lifetime: false, subscriptionEnd: .distantFuture, trialEnd: nil,
                                  entitlement: entitlement) == .free)
  }
}
