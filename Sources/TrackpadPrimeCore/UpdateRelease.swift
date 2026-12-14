import Foundation

/// The parts of a GitHub release that the updater uses.
public struct UpdateRelease: Equatable, Sendable {
    public let version: String
    public let downloadURL: URL
    public let pageURL: URL

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let html_url: URL
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    /// Reads GitHub's `releases/latest` response. Accepts only a published,
    /// numbered release whose archive and page are HTTPS github.com links.
    public init?(gitHubJSON data: Data, assetName: String = "Trackpad-Prime.zip") {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.draft != true, payload.prerelease != true else { return nil }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        guard AppVersion.parts(version) != nil,
              let asset = payload.assets.first(where: { $0.name == assetName }),
              Self.isGitHub(asset.browser_download_url), Self.isGitHub(payload.html_url) else { return nil }
        self.version = version
        downloadURL = asset.browser_download_url
        pageURL = payload.html_url
    }

    private static func isGitHub(_ url: URL) -> Bool { url.scheme == "https" && url.host == "github.com" }
}

public enum AppVersion {
    /// "1.4.0" becomes [1, 4, 0]. Anything but dot-separated digits is nil.
    public static func parts(_ version: String) -> [Int]? {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(fields.count),
              fields.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        return fields.compactMap { Int($0) }
    }

    /// Numeric comparison: 1.10 is newer than 1.9, and 1.4 equals 1.4.0.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let new = parts(candidate), let old = parts(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}
