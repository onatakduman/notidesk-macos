import Foundation
import StoreKit
import Observation

/// The optional "Notidesk Supporter" in-app purchase: a one-time, non-consumable
/// thank-you. It unlocks nothing; every feature stays free. Owning it only shows a
/// supporter badge in Settings.
///
/// Only the Mac App Store build can sell it. The Developer ID (DMG) build has no
/// App Store products, so `product` stays nil there and the UI hides the offer.
@MainActor
@Observable
final class SupporterStore {
    static let productID = "com.onatakduman.notidesk.supporter"

    private(set) var product: Product?
    private(set) var isSupporter = false
    private(set) var isPurchasing = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = Task { [weak self] in
            // Purchases made on another Mac, refunds, and Ask to Buy approvals.
            for await update in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self.refreshEntitlement()
            }
        }
        Task { await load() }
    }

    deinit { updatesTask?.cancel() }

    /// The product can be offered: we are in an App Store build and it loaded.
    var isAvailable: Bool { product != nil }

    func load() async {
        do {
            product = try await Product.products(for: [Self.productID]).first
        } catch {
            Log.error("Supporter product lookup failed", error)
            product = nil
        }
        await refreshEntitlement()
    }

    func refreshEntitlement() async {
        var owned = false
        var toReport: UInt64?
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement,
               transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                owned = true
                // Purchases against the local Notidesk.storekit file aren't real.
                if transaction.environment != .xcode { toReport = transaction.id }
            }
        }
        isSupporter = owned
        if let toReport {
            // Not awaited: a slow RevenueCat must not hold up the purchase UI.
            Task { await RevenueCatReporter.report(transactionID: toReport) }
        }
    }

    func purchase() async {
        guard let product, !isPurchasing else { return }
        isPurchasing = true
        errorMessage = nil
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                } else {
                    errorMessage = String(localized: "The App Store couldn't verify the purchase.")
                }
                await refreshEntitlement()
            case .pending:
                errorMessage = String(localized: "The purchase is waiting for approval.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            Log.error("Supporter purchase failed", error)
            errorMessage = error.localizedDescription
        }
    }

    /// Restore Purchases: asks the App Store to sync this Apple Account's transactions.
    func restore() async {
        errorMessage = nil
        do {
            try await AppStore.sync()
        } catch {
            Log.error("Restoring purchases failed", error)
            errorMessage = error.localizedDescription
        }
        await refreshEntitlement()
    }
}
