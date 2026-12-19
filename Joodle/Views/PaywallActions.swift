import StoreKit
import SwiftUI

@MainActor
@Observable
final class PaywallActions: Identifiable {
  private(set) var busy = false
  var errorMessage: String?
  var selectedProductID: String? {
    didSet {
      if oldValue != selectedProductID { invalidateSlide() }
    }
  }

  private(set) var awaitingPlan = false
  private var refreshWaiter: AsyncStream<Void>.Continuation?
  private let refresh: @MainActor () async -> Void
  private let ready: @MainActor (String, Bool) -> Bool
  private let timeout: Duration
  private let review: ReviewRequestManager
  private var slideProductID: String?
  private var dismissed = false
  private var requestID: UUID?
  private var task: Task<Void, Never>?

  init(timeout: Duration = .seconds(8), review: ReviewRequestManager? = nil,
       refresh: @escaping @MainActor () async -> Void = { await SubscriptionManager.shared.refreshSubscriptionFromStoreKit() },
       ready: @escaping @MainActor (String, Bool) -> Bool = PaywallActions.planReady) {
    self.timeout = timeout
    self.review = review ?? .shared
    self.refresh = refresh
    self.ready = ready
  }

  static func matchesProduct(_ productID: String, currentProductID: String?, purchasedProductIDs: Set<String>) -> Bool {
    guard let currentProductID, purchasedProductIDs.contains(currentProductID),
          purchasedProductIDs.contains(productID) else { return false }
    return productID == currentProductID ||
      (JoodleProducts.lifetimeIDs.contains(productID) && JoodleProducts.lifetimeIDs.contains(currentProductID))
  }

  private static func planReady(_ productID: String, inBillingGrace: Bool) -> Bool {
    let subscriptions = SubscriptionManager.shared
    let store = StoreKitManager.shared
    guard subscriptions.isSubscribed,
          matchesProduct(productID, currentProductID: store.currentProductID, purchasedProductIDs: store.purchasedProductIDs)
    else { return false }
    if JoodleProducts.lifetimeIDs.contains(productID) {
      return subscriptions.isLifetimeUser && store.hasLifetimePurchase
    }
    guard let expiry = subscriptions.subscriptionExpirationDate, inBillingGrace || expiry > Date() else { return false }
    return !subscriptions.isLifetimeUser && !store.hasLifetimePurchase && expiry == store.subscriptionExpirationDate
  }

  func sliderLoading(_ configuration: PaywallConfiguration, active: Bool) -> Bool {
    busy || (configuration.verifyStickerPurchase == nil && active)
  }

  static func eligibleProductID(_ id: String, promoActive: Bool) -> String? {
    if JoodleProducts.lifetimeIDs.contains(id), (id == JoodleProducts.lifetimePromo) != promoActive { return nil }
    return id
  }

  func reserve() -> UUID? {
    guard !dismissed, !busy else { return nil }
    let id = UUID()
    requestID = id
    busy = true
    return id
  }

  func reserveSlide(_ productID: String) -> UUID? {
    guard !awaitingPlan, selectedProductID == productID, let id = reserve() else { return nil }
    slideProductID = productID
    return id
  }

  func displayLifetime(_ id: String?) {
    guard let selectedProductID, JoodleProducts.lifetimeIDs.contains(selectedProductID) else { return }
    self.selectedProductID = id
  }

  func promotionChanged(active: Bool) {
    guard let slideProductID, Self.eligibleProductID(slideProductID, promoActive: active) == nil else { return }
    invalidateSlide()
  }

  func invalidateSlide() {
    guard slideProductID != nil else { return }
    task?.cancel()
    reset()
  }

  func beginPurchase(_ request: UUID, productID: String, selection: String?) -> Bool {
    guard isCurrent(request), slideProductID == productID, selection == productID else { return false }
    slideProductID = nil
    return true
  }

  func dismiss() {
    dismissed = true
    task?.cancel()
    reset()
  }

  private func reset() {
    task = nil
    slideProductID = nil
    requestID = nil
    busy = false
  }

  private func isCurrent(_ id: UUID?) -> Bool {
    !dismissed && !Task.isCancelled && id != nil && requestID == id
  }

  private func perform(_ id: UUID?, action: @escaping @MainActor () async -> Bool) async {
    guard let id, requestID == id, task == nil, !dismissed else { return }
    let work = Task {
      let completed = Task.isCancelled ? false : await action()
      if requestID == id, !completed { reset() }
    }
    task = work
    await withTaskCancellationHandler {
      await work.value
    } onCancel: {
      work.cancel()
    }
  }

  private func waitForPlan(_ productID: String, inBillingGrace: Bool = false, request: UUID?) async -> Bool {
    if awaitingPlan, isCurrent(request), ready(productID, inBillingGrace) { return true }
    awaitingPlan = true
    let deadline = ContinuousClock.now + timeout
    let (results, continuation) = AsyncStream<Void>.makeStream()
    if refreshWaiter == nil {
      review.startStoreOperation { [weak self, refresh] in
        await refresh()
        self?.refreshWaiter?.yield(())
        self?.refreshWaiter?.finish()
        self?.refreshWaiter = nil
      }
    }
    refreshWaiter = continuation
    let timer = Task {
      while ContinuousClock.now < deadline {
        try await Task.sleep(until: min(.now + .milliseconds(250), deadline), clock: .continuous)
        continuation.yield(())
      }
      continuation.finish()
    }
    defer {
      timer.cancel()
      continuation.finish()
    }
    for await _ in results {
      guard isCurrent(request), ContinuousClock.now < deadline else { return false }
      if ready(productID, inBillingGrace) { return true }
    }
    return false
  }

  func retry(_ configuration: PaywallConfiguration) async {
    guard awaitingPlan, let verify = configuration.verifyStickerPurchase else { return }
    let request = reserve()
    await perform(request) {
      guard case .premium(let purchase) = await verify(true), self.isCurrent(request),
            await self.waitForPlan(purchase.productID, inBillingGrace: purchase.inBillingGrace, request: request) else { return false }
      configuration.onRestoreComplete?()
      return true
    }
  }

  func purchase(_ configuration: PaywallConfiguration, request: UUID?, productID: String,
                selection: @escaping () -> String?, active: Bool,
                celebrate: @escaping @MainActor () -> Void = {},
                buy: @escaping @MainActor () async -> Bool) async {
    guard let verify = configuration.verifyStickerPurchase else {
      if let request {
        await perform(request) {
          guard self.beginPurchase(request, productID: productID, selection: selection()) else { return false }
          if active {
            configuration.onPurchaseComplete?()
          } else {
            guard await buy() else { return false }
            celebrate()
          }
          return true
        }
        return
      }
      guard !busy else { return }
      if active {
        configuration.onPurchaseComplete?()
      } else {
        busy = true
        busy = await buy()
        if busy { celebrate() }
      }
      return
    }
    await perform(request) {
      guard !self.awaitingPlan, selection() == productID else { return false }
      let purchase = await verify(true)
      guard self.isCurrent(request) else { return false }
      switch purchase {
      case .premium(let purchase):
        self.slideProductID = nil
        guard await self.waitForPlan(purchase.productID, inBillingGrace: purchase.inBillingGrace, request: request) else { return false }
        configuration.onPurchaseComplete?()
        return true
      case .free:
        guard selection() == productID, await buy(),
              await self.waitForPlan(productID, request: request) else { return false }
        celebrate()
        return true
      case .unresolved:
        self.unavailable()
        return false
      }
    }
  }

  @discardableResult
  func redeem(_ result: Result<Void, Error>, request: UUID?, configuration: PaywallConfiguration,
              active: @autoclosure @escaping () -> Bool,
              refresh: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    review.startStoreOperation { [self] in
      guard let verify = configuration.verifyStickerPurchase else {
        await refresh()
        if active() { configuration.onRestoreComplete?() }
        return
      }
      await perform(request) {
        do {
          try result.get()
          let purchase = await verify(true)
          guard self.isCurrent(request) else { return false }
          switch purchase {
          case .premium(let purchase):
            guard await self.waitForPlan(purchase.productID, inBillingGrace: purchase.inBillingGrace, request: request) else { return false }
            configuration.onRestoreComplete?()
            return true
          case .free:
            return false
          case .unresolved:
            throw StoreError.failedVerification
          }
        } catch {
          return self.failed(error)
        }
      }
    }
  }

  func restore(_ configuration: PaywallConfiguration, active: @autoclosure () -> Bool,
               sync: @escaping @MainActor (StoreKitManager.RestoreVerification?) async -> Result<Bool, Error>) async {
    guard let verify = configuration.verifyStickerPurchase else {
      _ = await sync(nil)
      if active() { configuration.onRestoreComplete?() }
      return
    }
    let request = reserve()
    await perform(request) {
      var restored: VerifiedStickerPurchase?
      let result = await sync {
        try Task.checkCancellation()
        switch await verify(true) {
        case .premium(let purchase):
          restored = purchase
          return purchase.productID
        case .free: return nil
        case .unresolved: throw StoreError.failedVerification
        }
      }
      guard self.isCurrent(request) else { return false }
      switch result {
      case .success(true):
        guard let restored,
              await self.waitForPlan(restored.productID, inBillingGrace: restored.inBillingGrace, request: request)
        else { return false }
        configuration.onRestoreComplete?()
        return true
      case .success(false):
        self.errorMessage = String(localized: "No active subscription")
        return false
      case .failure(let error):
        return self.failed(error)
      }
    }
  }

  private func failed(_ error: Error) -> Bool {
    switch error {
    case StoreKitError.userCancelled, is CancellationError: break
    default: unavailable()
    }
    return false
  }

  private func unavailable() {
    errorMessage = String(localized: "A system error occurred. Please try again later.")
  }
}
