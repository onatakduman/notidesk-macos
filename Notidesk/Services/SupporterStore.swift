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
    /// Something to know that isn't an error (waiting for approval, nothing to restore).
    private(set) var notice: String?
    /// The App Store couldn't be asked for the product; `load()` tries again.
    private(set) var lookupFailed = false

    /// The Mac App Store and TestFlight builds carry a receipt; the DMG build doesn't.
    static let isStoreBuild: Bool = {
        guard let receipt = Bundle.main.appStoreReceiptURL else { return false }
        return FileManager.default.fileExists(atPath: receipt.path)
    }()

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

    /// Whether Settings shows the section. In a store build always, also when the price
    /// couldn't be loaded: "Restore Purchases" must be there, and the lookup is tried again.
    var isOffered: Bool { product != nil || isSupporter || Self.isStoreBuild }

    /// Looks up the product. A failed lookup used to hide the purchase until the next start.
    func load() async {
        do {
            if let found = try await Product.products(for: [Self.productID]).first { product = found }
            lookupFailed = product == nil
        } catch {
            Log.error("Supporter product lookup failed", error)
            lookupFailed = product == nil
        }
        await refreshEntitlement()
    }

    /// For moments when the store may be reachable again (About opens, the app becomes active).
    func loadIfNeeded() async {
        guard product == nil, !isSupporter, Self.isStoreBuild else { return }
        await load()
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
        if owned { (errorMessage, notice) = (nil, nil) }
        if let toReport {
            // Not awaited: a slow RevenueCat must not hold up the purchase UI.
            Task { await RevenueCatReporter.report(transactionID: toReport) }
        }
    }

    func purchase() async {
        guard let product, !isPurchasing else { return }
        isPurchasing = true
        (errorMessage, notice) = (nil, nil)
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
                notice = String(localized: "The purchase is waiting for approval.")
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
        (errorMessage, notice) = (nil, nil)
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            if !isSupporter {
                notice = String(localized: "No earlier purchase was found for this Apple Account.")
            }
            await loadIfNeeded()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            Log.error("Restoring purchases failed", error)
            errorMessage = error.localizedDescription
        }
    }
}
