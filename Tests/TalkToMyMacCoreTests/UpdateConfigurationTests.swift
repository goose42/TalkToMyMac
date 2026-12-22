import XCTest
@testable import TalkToMyMacCore

final class UpdateConfigurationTests: XCTestCase {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()

    private func info(feed: Any? = "https://example.com/appcast.xml", key: Any?, local: Bool? = nil) -> [String: Any] {
        var info: [String: Any] = [:]
        info["SUFeedURL"] = feed
        info["SUPublicEDKey"] = key
        info["TTMAllowsLocalUpdateFeed"] = local
        return info
    }

    func testReadsReleaseBuild() {
        let config = UpdateConfiguration(info: info(key: key))
        XCTAssertEqual(config?.feedURL.absoluteString, "https://example.com/appcast.xml")
    }

    func testSourceBuildHasNoUpdates() {
        XCTAssertNil(UpdateConfiguration(info: [:]))
    }

    func testNeedsBothFeedAndKey() {
        XCTAssertNil(UpdateConfiguration(info: info(key: nil)))
        XCTAssertNil(UpdateConfiguration(info: info(feed: nil, key: key)))
    }

    func testRejectsMalformedKey() {
        XCTAssertNil(UpdateConfiguration(info: info(key: "")))
        XCTAssertNil(UpdateConfiguration(info: info(key: "not base64!")))
        XCTAssertNil(UpdateConfiguration(info: info(key: Data(repeating: 7, count: 16).base64EncodedString())))
    }

    func testRejectsInsecureFeed() {
        XCTAssertNil(UpdateConfiguration(info: info(feed: "http://example.com/appcast.xml", key: key)))
        XCTAssertNil(UpdateConfiguration(info: info(feed: "file:///tmp/appcast.xml", key: key)))
        XCTAssertNil(UpdateConfiguration(info: info(feed: "https://", key: key)))
    }

    func testLocalFeedNeedsExplicitException() {
        let feed = "http://127.0.0.1:8000/appcast.xml"
        XCTAssertNil(UpdateConfiguration(info: info(feed: feed, key: key)))
        XCTAssertNotNil(UpdateConfiguration(info: info(feed: feed, key: key, local: true)))
    }

    func testLocalExceptionDoesNotAllowOtherHosts() {
        XCTAssertNil(UpdateConfiguration(info: info(feed: "http://example.com/appcast.xml", key: key, local: true)))
    }
}
