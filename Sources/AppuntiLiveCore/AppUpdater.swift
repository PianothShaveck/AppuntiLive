import CryptoKit
import Foundation

public struct AppReleaseInfo: Equatable, Sendable {
    public let version: String
    public let tagName: String
    public let releaseNotes: String
    public let releasePageURL: URL
    public let zipAssetURL: URL?
    public let sha256AssetURL: URL?
    public let publishedAt: String?

    public init(
        version: String,
        tagName: String,
        releaseNotes: String,
        releasePageURL: URL,
        zipAssetURL: URL?,
        sha256AssetURL: URL?,
        publishedAt: String? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.releaseNotes = releaseNotes
        self.releasePageURL = releasePageURL
        self.zipAssetURL = zipAssetURL
        self.sha256AssetURL = sha256AssetURL
        self.publishedAt = publishedAt
    }
}

public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(AppReleaseInfo)
    case downloading(Double)
    case installing
    case failed(String)
}

public final class AppUpdater: @unchecked Sendable {
    public static let defaultRepository = "PianothShaveck/AppuntiLive"

    private let repository: String
    private let currentVersion: String
    private let session: URLSession

    public init(
        repository: String? = nil,
        currentVersion: String? = nil,
        session: URLSession = .shared
    ) {
        let plistRepo = Bundle.main.object(forInfoDictionaryKey: "AppuntiLiveGitHubRepo") as? String
        self.repository = repository ?? plistRepo ?? Self.defaultRepository
        let plistVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        self.currentVersion = currentVersion ?? plistVersion ?? "1.0.0"
        self.session = session
    }

    public var installedVersion: String { currentVersion }
    public var githubRepository: String { repository }

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parse(_ raw: String) -> [Int] {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
                .split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
            return clean.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parse(lhs)
        let b = parse(rhs)
        let count = max(a.count, b.count)
        for idx in 0..<count {
            let av = idx < a.count ? a[idx] : 0
            let bv = idx < b.count ? b[idx] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    public func checkLatestRelease() async throws -> AppReleaseInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AppuntiLive/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 {
            // No published releases yet — treat cleanly as up to date.
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "GitHub API HTTP \(http.statusCode)"
            ])
        }

        let decoded = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        let remoteVersion = decoded.tag_name.replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
        guard Self.compareSemVer(currentVersion, remoteVersion) == .orderedAscending else {
            return nil
        }

        let zipAsset = decoded.assets.first(where: {
            $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macos")
        }) ?? decoded.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })

        let shaAsset = decoded.assets.first(where: { $0.name.lowercased().hasSuffix(".sha256") })

        return AppReleaseInfo(
            version: remoteVersion,
            tagName: decoded.tag_name,
            releaseNotes: decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            releasePageURL: URL(string: decoded.html_url) ?? URL(string: "https://github.com/\(repository)/releases")!,
            zipAssetURL: zipAsset.flatMap { URL(string: $0.browser_download_url) },
            sha256AssetURL: shaAsset.flatMap { URL(string: $0.browser_download_url) },
            publishedAt: decoded.published_at
        )
    }

    /// Downloads the release `.zip`, optionally verifies `.sha256`, unpacks the `.app` bundle,
    /// and schedules a detached replacement + relaunch script.
    public func downloadAndInstall(
        release: AppReleaseInfo,
        appBundleURL: URL = Bundle.main.bundleURL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let zipURL = release.zipAssetURL else {
            throw NSError(domain: "AppUpdater", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No .zip package found in this release."
            ])
        }
        guard appBundleURL.pathExtension == "app" else {
            throw NSError(domain: "AppUpdater", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Automatic updates require running from AppuntiLive.app."
            ])
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("AppuntiLive-Update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        onProgress(0.1)
        let (downloadedZip, response) = try await session.download(from: zipURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Download failed (HTTP \(http.statusCode))."
            ])
        }
        onProgress(0.6)

        let stagedZip = stagingDir.appendingPathComponent("release.zip")
        try fm.moveItem(at: downloadedZip, to: stagedZip)

        if let shaURL = release.sha256AssetURL {
            if let (shaData, shaResp) = try? await session.data(from: shaURL),
               let http = shaResp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                let expected = String(decoding: shaData, as: UTF8.self)
                    .split(whereSeparator: \.isWhitespace).first
                    .map { String($0).lowercased() } ?? ""
                if expected.count == 64 {
                    let zipBytes = try Data(contentsOf: stagedZip)
                    let actual = SHA256.hash(data: zipBytes).map { String(format: "%02x", $0) }.joined()
                    guard actual == expected else {
                        try? fm.removeItem(at: stagingDir)
                        throw NSError(domain: "AppUpdater", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "SHA-256 checksum verification failed for this update."
                        ])
                    }
                }
            }
        }
        onProgress(0.75)

        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", stagedZip.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            try? fm.removeItem(at: stagingDir)
            throw NSError(domain: "AppUpdater", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Failed to extract update archive."
            ])
        }

        let extractedItems = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
        guard let newAppURL = extractedItems.first(where: { $0.pathExtension == "app" }) else {
            try? fm.removeItem(at: stagingDir)
            throw NSError(domain: "AppUpdater", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "App bundle not found in update archive."
            ])
        }
        onProgress(0.95)

        // Detached Python helper waits for this PID to exit, swaps the bundle cleanly, and relaunches.
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        import os, shutil, subprocess, sys, time
        pid, old_app, new_app, staging = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
        for _ in range(120):
            try:
                os.kill(pid, 0)
                time.sleep(0.25)
            except ProcessLookupError:
                break
        backup = old_app + ".backup"
        try:
            if os.path.exists(backup):
                shutil.rmtree(backup, ignore_errors=True)
            if os.path.exists(old_app):
                os.rename(old_app, backup)
            shutil.move(new_app, old_app)
            if os.path.exists(backup):
                shutil.rmtree(backup, ignore_errors=True)
            subprocess.Popen(["/usr/bin/open", old_app])
        except Exception:
            if os.path.exists(backup) and not os.path.exists(old_app):
                os.rename(backup, old_app)
            raise
        finally:
            shutil.rmtree(staging, ignore_errors=True)
        """
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        helper.arguments = ["-c", script, String(pid), appBundleURL.path, newAppURL.path, stagingDir.path]
        try helper.run()
        onProgress(1.0)
    }

    private struct GitHubReleaseDTO: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let html_url: String
        let body: String?
        let published_at: String?
        let assets: [Asset]
    }
}
