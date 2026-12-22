import Foundation

/// Where a release build looks for updates, read from its Info.plist.
///
/// Only `make release` writes these keys. Copies built from source are signed with their own
/// certificate, so replacing one with a downloaded release would lose its permissions.
public struct UpdateConfiguration: Equatable, Sendable {
    public let feedURL: URL

    /// Lets `scripts/` test updates against a server on this Mac. Never set in a release.
    static let localFeedKey = "TTMAllowsLocalUpdateFeed"

    /// Nil when the build shouldn't update itself.
    public init?(info: [String: Any]) {
        guard let feed = info["SUFeedURL"] as? String, let url = URL(string: feed),
              let host = url.host(), !host.isEmpty,
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32
        else { return nil }

        let isLocalTest = info[Self.localFeedKey] as? Bool == true && url.scheme == "http" && host == "127.0.0.1"
        guard url.scheme == "https" || isLocalTest else { return nil }
        feedURL = url
    }
}
