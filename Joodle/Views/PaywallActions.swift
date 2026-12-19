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

  private var slideProductID: String?
  private var dismissed = false
  private var requestID: UUID?
  private var task: Task<Void, Never>?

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
    guard selectedProductID == productID, let id = reserve() else { return nil }
    slideProductID = productID
    return id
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

  func purchase(_ configuration: PaywallConfiguration, request: UUID?, productID: String,
                selection: @escaping () -> String?, active: Bool,
                buy: @escaping @MainActor () async -> Bool) async {
    guard let verify = configuration.verifyStickerPurchase else {
      guard !busy else { return }
      if active {
        configuration.onPurchaseComplete?()
      } else {
        busy = true
        busy = await buy()
      }
      return
    }
    await perform(request) {
      guard selection() == productID else { return false }
      let purchase = await verify(false)
      guard self.isCurrent(request) else { return false }
      switch purchase {
      case .premium:
        configuration.onPurchaseComplete?()
        return true
      case .free:
        guard selection() == productID else { return false }
        return await buy()
      case .unresolved:
        self.unavailable()
        return false
      }
    }
  }

  func redeem(_ result: Result<Void, Error>, request: UUID?, configuration: PaywallConfiguration,
              active: @autoclosure () -> Bool, refresh: @escaping @MainActor () async -> Void) async {
    guard let verify = configuration.verifyStickerPurchase else {
      await refresh()
      if active() { configuration.onRestoreComplete?() }
      return
    }
    await perform(request) {
      do {
        try result.get()
        let purchase = await verify(false)
        Task { await refresh() }
        guard self.isCurrent(request) else { return false }
        switch purchase {
        case .premium:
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

  func restore(_ configuration: PaywallConfiguration, active: @autoclosure () -> Bool,
               sync: @escaping @MainActor (StoreKitManager.RestoreVerification?) async -> Result<Bool, Error>) async {
    guard let verify = configuration.verifyStickerPurchase else {
      _ = await sync(nil)
      if active() { configuration.onRestoreComplete?() }
      return
    }
    let request = reserve()
    await perform(request) {
      let result = await sync {
        try Task.checkCancellation()
        switch await verify(true) {
        case .premium(let purchase): return purchase.productID
        case .free: return nil
        case .unresolved: throw StoreError.failedVerification
        }
      }
      guard self.isCurrent(request) else { return false }
      switch result {
      case .success(true):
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
