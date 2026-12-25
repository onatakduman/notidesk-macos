import Foundation
import RevenueCat

/// Reports the Supporter purchase to RevenueCat, so sales show up in its dashboard.
///
/// StoreKit still sells the product and decides who is a supporter (see
/// `SupporterStore`); RevenueCat only hears about it. The SDK is started only once
/// there is a purchase to report: for everyone else it never runs and makes no
/// network connection.
@MainActor
enum RevenueCatReporter {
    /// Public SDK key of the "Notidesk for Mac" app in RevenueCat ("appl_…"). It is
    /// made to ship inside apps and is not a secret. Empty turns reporting off.
    static let apiKey = "appl_CaWjplEkGTReRFVmSfPcJhloqmT"

    private static let reportedKey = "revenueCatReportedTransactionID"
    private static var isReporting = false

    /// Sends the purchase once. A failed attempt, for example while offline, is
    /// retried the next time entitlements are refreshed.
    static func report(transactionID: UInt64) async {
        let id = String(transactionID)
        guard apiKey.hasPrefix("appl_"), !isReporting,
              UserDefaults.standard.string(forKey: reportedKey) != id else { return }
        isReporting = true
        defer { isReporting = false }

        if !Purchases.isConfigured {
            Purchases.configure(with: Configuration.Builder(withAPIKey: apiKey)
                .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
                .build())
        }
        do {
            _ = try await Purchases.shared.syncPurchases()
            UserDefaults.standard.set(id, forKey: reportedKey)
        } catch {
            NSLog("RevenueCat sync failed: %@", error.localizedDescription)
        }
    }
}
