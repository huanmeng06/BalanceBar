import Foundation

/// What a quota reminder needs beyond the displayed reading.
struct SnapshotNotificationContext: Equatable {
    /// The provider's website and API hosts. One relay often serves several API
    /// addresses, so sharing any of them, together with an equal balance, marks
    /// two API keys as drawing on the same wallet.
    var walletSites: Set<String> = []
    /// The website the user configured for the provider, never its API address.
    var websiteURL: URL?
    var accountEmail: String?
}
