import AppKit
import Security
import TrackpadPrimeCore

/// Checks GitHub for a newer release and installs it in place. A download is
/// installed only when its code signature satisfies this app's designated
/// requirement, so only builds signed with the same release certificate apply.
/// That same requirement is what keeps the Accessibility permission valid.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, upToDate, downloading, installing
        case available(UpdateRelease)
        case failed(String)
    }

    struct Failure: Error { let message: String }

    static let latestRelease = URL(string: "https://api.github.com/repos/yanko-belov/trackpad-prime/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/yanko-belov/trackpad-prime/releases/latest")!

    @Published private(set) var state = State.idle
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// Ad-hoc builds pin one exact binary, so no other build can satisfy them.
    let canInstall = Updater.hasStableSignature()
    private let session = URLSession(configuration: .ephemeral)
    private var nextCheck = Date().addingTimeInterval(30)
    private var autoInstallTried: String?
    /// Set by the app model. Relaunching waits until no gesture is in progress.
    var isIdle: () -> Bool = { true }

    var isBusy: Bool { [.checking, .downloading, .installing].contains(state) }

    var summary: String {
        switch state {
        case .idle: return "Trackpad Prime \(currentVersion)"
        case .checking: return "Checking for updates…"
        case .upToDate: return "Trackpad Prime \(currentVersion) is up to date."
        case .available(let release):
            return canInstall ? "Version \(release.version) is available."
                : "Version \(release.version) is available. This build can’t install it itself."
        case .downloading: return "Downloading the update…"
        case .installing: return "Installing the update…"
        case .failed(let message): return message
        }
    }

    /// Call about once a second. Checks once a day, and installs a found
    /// update only while no gesture is in progress.
    func tick(installAutomatically: Bool, idle: Bool) {
        if !isBusy, Date() >= nextCheck { Task { await check() } }
        if installAutomatically, canInstall, idle, case .available(let release) = state,
           autoInstallTried != release.version {
            autoInstallTried = release.version
            Task { await install(release) }
        }
    }

    func check() async {
        guard !isBusy else { return }
        state = .checking
        nextCheck = Date().addingTimeInterval(3600)
        do {
            var request = URLRequest(url: Self.latestRelease, timeoutInterval: 30)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = UpdateRelease(gitHubJSON: data) else {
                throw Failure(message: "GitHub has no release this version can use.")
            }
            nextCheck = Date().addingTimeInterval(86_400)
            state = AppVersion.isNewer(release.version, than: currentVersion) ? .available(release) : .upToDate
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    func install(_ release: UpdateRelease) async {
        guard canInstall, !isBusy else { return }
        state = .downloading
        let target = Bundle.main.bundleURL
        do {
            let (archive, response) = try await session.download(for: URLRequest(url: release.downloadURL, timeoutInterval: 300))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at: archive)
                throw Failure(message: "The update didn’t download. Try again later.")
            }
            state = .installing
            try await Task.detached(priority: .utility) {
                try Updater.replace(target, archive: archive, version: release.version)
            }.value
        } catch {
            state = .failed(Self.describe(error))
            return
        }
        while !isIdle() { try? await Task.sleep(nanoseconds: 500_000_000) }
        do {
            try Self.relaunch(target)
            NSApplication.shared.terminate(nil)
        } catch {
            state = .failed("Version \(release.version) is installed. Quit and reopen Trackpad Prime to finish.")
        }
    }

    /// Unpacks the archive beside the app, checks identity, version, and
    /// signature, then swaps the bundle. Any failure leaves the app untouched.
    nonisolated static func replace(_ target: URL, archive: URL, version: String) throws {
        let files = FileManager.default
        defer { try? files.removeItem(at: archive) }
        let size = (try? files.attributesOfItem(atPath: archive.path)[.size] as? Int) ?? 0
        guard size > 0, size < 64 << 20 else { throw Failure(message: "The update has an unexpected size, so it wasn’t installed.") }
        let folder = target.deletingLastPathComponent()
        guard files.isWritableFile(atPath: folder.path) else {
            throw Failure(message: "Trackpad Prime can’t update itself in \(folder.path). Download the update instead.")
        }
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? files.removeItem(at: work) }
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", archive.path, work.path])
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Failure(message: "The update couldn’t be unpacked.") }
        let candidate = work.appendingPathComponent("Trackpad Prime.app")
        let info = NSDictionary(contentsOf: candidate.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == version else {
            throw Failure(message: "The download isn’t Trackpad Prime \(version), so it wasn’t installed.")
        }
        try verifySignature(of: candidate)
        _ = try files.replaceItemAt(target, withItemAt: candidate)
    }

    nonisolated static func verifySignature(of candidate: URL) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode))
        guard let own = ownCode(), SecCodeCopyDesignatedRequirement(own, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw Failure(message: "The update isn’t signed with the Trackpad Prime release certificate, so it wasn’t installed.")
        }
    }

    nonisolated static func hasStableSignature() -> Bool {
        var info: CFDictionary?
        guard let own = ownCode(),
              SecCodeCopySigningInformation(own, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)), &info) == errSecSuccess,
              let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32 else { return false }
        return flags & SecCodeSignatureFlags.adhoc.rawValue == 0
    }

    nonisolated private static func ownCode() -> SecStaticCode? {
        var running: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// Reopens the replaced bundle after this process exits.
    private static func relaunch(_ app: URL) throws {
        let script = #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open "$2""#
        try Process.run(URL(fileURLWithPath: "/bin/sh"),
                        arguments: ["-c", script, "sh", String(getpid()), app.path])
    }

    private static func describe(_ error: Error) -> String {
        if let failure = error as? Failure { return failure.message }
        if error is URLError { return "Couldn’t reach GitHub. Trackpad Prime will try again later." }
        return error.localizedDescription
    }
}
