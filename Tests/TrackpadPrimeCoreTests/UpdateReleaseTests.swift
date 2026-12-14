import Foundation
import XCTest
@testable import TrackpadPrimeCore

final class UpdateReleaseTests: XCTestCase {
    private func release(tag: String = "v1.4.0", asset: String = "Trackpad-Prime.zip",
                         url: String = "https://github.com/yanko-belov/trackpad-prime/releases/download/v1.4.0/Trackpad-Prime.zip",
                         page: String = "https://github.com/yanko-belov/trackpad-prime/releases/tag/v1.4.0",
                         extra: String = "") -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"\#(page)",\#(extra)"assets":[{"name":"notes.txt","browser_download_url":"https://github.com/x/y"},{"name":"\#(asset)","browser_download_url":"\#(url)","size":3080116}]}"#.utf8)
    }

    func testVersionComparisonIsNumeric() {
        XCTAssertEqual(AppVersion.isNewer("1.4.0", than: "1.3.1"), true)
        XCTAssertEqual(AppVersion.isNewer("1.10", than: "1.9.9"), true)
        XCTAssertEqual(AppVersion.isNewer("2", than: "1.99"), true)
        XCTAssertEqual(AppVersion.isNewer("1.4", than: "1.4.0"), false)
        XCTAssertEqual(AppVersion.isNewer("1.3.9", than: "1.4.0"), false)
        XCTAssertEqual(AppVersion.isNewer("1.4.0", than: "1.4.0"), false)
    }

    func testMalformedVersionsNeverCountAsNewer() {
        for version in ["", "1..2", "1.4.0-beta", "+1.5", "-2", "1.4.0.0.1", "١.٥", "v1.5", "9999999.0"] {
            XCTAssertEqual(AppVersion.parts(version), nil, "\(version) must be rejected")
            XCTAssertEqual(AppVersion.isNewer(version, than: "1.0"), false, "\(version) must not offer an update")
        }
        XCTAssertEqual(AppVersion.isNewer("1.5", than: "garbage"), false)
    }

    func testReadsGitHubLatestRelease() {
        let parsed = UpdateRelease(gitHubJSON: release())
        XCTAssertEqual(parsed?.version, "1.4.0")
        XCTAssertEqual(parsed?.downloadURL.lastPathComponent, "Trackpad-Prime.zip")
        XCTAssertEqual(parsed?.pageURL.path, "/yanko-belov/trackpad-prime/releases/tag/v1.4.0")
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(tag: "1.5.2"))?.version, "1.5.2")
    }

    func testRejectsReleasesTheUpdaterMustNotInstall() {
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(asset: "Other.zip")), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(tag: "v1.5.0-beta")), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(url: "http://github.com/a/b/Trackpad-Prime.zip")), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(url: "https://example.com/Trackpad-Prime.zip")), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(page: "https://example.com/release")), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(extra: #""draft":true,"#)), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: release(extra: #""prerelease":true,"#)), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: Data(#"{"message":"Not Found"}"#.utf8)), nil)
        XCTAssertEqual(UpdateRelease(gitHubJSON: Data("not json".utf8)), nil)
    }

    func testUpdatePreferencesDefaultOnAndPersist() throws {
        let legacy = try JSONDecoder().decode(Configuration.self, from: Data(#"{"enabled":false}"#.utf8))
        XCTAssertEqual(legacy.checkForUpdates, true)
        XCTAssertEqual(legacy.installUpdatesAutomatically, true)
        var chosen = Configuration()
        chosen.checkForUpdates = false
        chosen.installUpdatesAutomatically = false
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(chosen)), chosen)
    }
}
