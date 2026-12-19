import StoreKit
import SwiftUI

@MainActor
@Observable
final class PaywallActions {
  private(set) var busy = false
  var errorMessage: String?
  private var purchaseCheck: Task<StickerPurchase, Never>?

  func sliderLoading(_ configuration: PaywallConfiguration, active: Bool) -> Bool {
    busy || (configuration.verifyStickerPurchase == nil && active)
  }

  func beginPurchase(_ configuration: PaywallConfiguration, active: Bool) async -> Bool {
    guard !busy else { return false }
    guard let verify = configuration.verifyStickerPurchase else {
      if active { configuration.onPurchaseComplete?() }
      busy = !active
      return !active
    }

    busy = true
    let check = Task { await verify() }
    purchaseCheck = check
    let purchase = await check.value
    purchaseCheck = nil
    guard !check.isCancelled else { busy = false; return false }
    switch purchase {
    case .premium:
      configuration.onPurchaseComplete?()
      return false
    case .free:
      return true
    case .unresolved:
      unavailable()
      return false
    }
  }

  func cancelPurchaseCheck() {
    purchaseCheck?.cancel()
  }

  func purchaseDidNotComplete() {
    busy = false
  }

  func redeem(_ result: Result<Void, Error>, configuration: PaywallConfiguration, active: @autoclosure () -> Bool,
              refresh: () async -> Void) async {
    await restore(configuration, active: active()) { verify in
      do {
        if verify != nil { try result.get() }
        await refresh()
        return .success(try await verify?() != nil)
      } catch {
        return .failure(error)
      }
    }
  }

  func restore(_ configuration: PaywallConfiguration, active: @autoclosure () -> Bool,
               sync: (StoreKitManager.RestoreVerification?) async -> Result<Bool, Error>) async {
    guard let verify = configuration.verifyStickerPurchase else {
      _ = await sync(nil)
      if active() { configuration.onRestoreComplete?() }
      return
    }
    guard !busy else { return }
    busy = true
    let result = await sync {
      switch await verify() {
      case .premium(let productID): return productID
      case .free: return nil
      case .unresolved: throw StoreError.failedVerification
      }
    }
    switch result {
    case .success(true):
      configuration.onRestoreComplete?()
    case .success(false):
      errorMessage = String(localized: "No active subscription")
      busy = false
    case .failure(StoreKitError.userCancelled), .failure(is CancellationError):
      busy = false
    case .failure:
      unavailable()
    }
  }

  private func unavailable() {
    errorMessage = String(localized: "A system error occurred. Please try again later.")
    busy = false
  }
}
