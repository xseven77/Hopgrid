import AppKit
import Foundation

enum AppUpdatePhase: Equatable {
    case idle
    case checking
    case upToDate
    case available
    case downloading
    case installing
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }
}

struct AppReleaseInfo: Equatable {
    let tagName: String
    let version: String
    let name: String
    let releaseNotes: String
    let htmlURL: URL
    let downloadURL: URL
    let assetName: String
    let assetSize: Int64
}

@MainActor
final class AppUpdateController: ObservableObject {
    static let shared = AppUpdateController()

    private let repository = Bundle.main.object(forInfoDictionaryKey: "HopgridReleaseRepository") as? String
    var updatesConfigured: Bool { repository != nil }

    @Published private(set) var phase: AppUpdatePhase = .idle
    @Published private(set) var latestRelease: AppReleaseInfo?
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var lastCheckedAt: Date?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    var statusLine: String {
        guard updatesConfigured else {
            return HopgridStrings.text("Updates are not configured for this build.")
        }
        switch phase {
        case .idle:
            if let lastCheckedAt {
                return HopgridStrings.format("Last checked %@; check again anytime", Self.timeFormatter.string(from: lastCheckedAt))
            }
            return HopgridStrings.text("Download updates from GitHub Releases.")
        case .checking:
            return HopgridStrings.text("Connecting to GitHub Releases…")
        case .upToDate:
            if let lastCheckedAt {
                return HopgridStrings.format("Up to date (checked %@)", Self.timeFormatter.string(from: lastCheckedAt))
            }
            return HopgridStrings.text("Up to date")
        case .available:
            if let latestRelease {
                return HopgridStrings.format("Version v%@ is available to download", latestRelease.version)
            }
            return HopgridStrings.text("An update is available to download")
        case .downloading:
            let percent = Int((downloadProgress * 100).rounded())
            if let latestRelease {
                return HopgridStrings.format("Downloading v%@… %d%%", latestRelease.version, percent)
            }
            return HopgridStrings.format("Downloading installer… %d%%", percent)
        case .installing:
            return HopgridStrings.text("Installing update…")
        case .failed(let message):
            return message
        }
    }

    var primaryActionTitle: String {
        switch phase {
        case .checking:
            return HopgridStrings.text("Checking…")
        case .available:
            return HopgridStrings.text("Download Update")
        case .downloading:
            return HopgridStrings.text("Downloading…")
        case .installing:
            return HopgridStrings.text("Installing…")
        case .failed:
            return HopgridStrings.text("Check again")
        default:
            return HopgridStrings.text("Check for Updates")
        }
    }

    var primaryActionSystemImage: String {
        switch phase {
        case .available:
            return "arrow.down.circle.fill"
        case .failed:
            return "arrow.clockwise"
        default:
            return "arrow.triangle.2.circlepath"
        }
    }

    func openReleasesPage() {
        guard let repository, let page = URL(string: "https://github.com/\(repository)/releases") else { return }
        NSWorkspace.shared.open(latestRelease?.htmlURL ?? page)
    }

    func performPrimaryAction() {
        if case .available = phase {
            downloadAndInstall()
        } else {
            checkForUpdates(silent: false)
        }
    }

    func checkForUpdates(silent: Bool = false) {
        guard !phase.isBusy, let repository,
              let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return }

        if !silent {
            phase = .checking
            latestRelease = nil
            downloadProgress = 0
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await self.fetchLatestRelease(from: url)
                self.lastCheckedAt = Date()
                self.latestRelease = release

                if Self.compareVersions(release.version, self.currentVersion) > 0 {
                    self.phase = .available
                } else if !silent {
                    self.phase = .upToDate
                }
            } catch {
                if !silent {
                    self.phase = .failed(Self.checkFailureMessage(for: error))
                }
            }
        }
    }

    func downloadAndInstall() {
        guard case .available = phase, let release = latestRelease else { return }
        guard !phase.isBusy else { return }

        NSWorkspace.shared.open(release.downloadURL)
    }

    private static func checkFailureMessage(for error: Error) -> String {
        if let updateError = error as? AppUpdateError, let detail = updateError.errorDescription {
            return HopgridStrings.format("Check failed: %@", detail)
        }
        return HopgridStrings.format("Check failed: %@", error.localizedDescription)
    }


    private func fetchLatestRelease(from url: URL) async throws -> AppReleaseInfo {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.network
        }
        if http.statusCode == 404 {
            throw AppUpdateError.noPublishedRelease
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }

        let edition = Bundle.main.object(forInfoDictionaryKey: "HopgridEdition") as? String
        return try Self.releaseInfo(from: data, edition: edition)
    }

    static func releaseInfo(from data: Data, edition: String?) throws -> AppReleaseInfo {
        guard let edition, ["Free", "Pro"].contains(edition) else {
            throw AppUpdateError.unknownEdition
        }
        let decoded = try JSONDecoder().decode(GitHubLatestReleaseDTO.self, from: data)
        let version = Self.normalizeVersion(decoded.tagName)
        guard let htmlURL = URL(string: decoded.htmlURL) else {
            throw AppUpdateError.invalidRelease
        }

        let filename = "Hopgrid-\(edition)-\(version).dmg"
        let dmgAsset = decoded.assets.first { $0.name == filename }

        guard let dmgAsset, let downloadURL = URL(string: dmgAsset.browserDownloadURL) else {
            throw AppUpdateError.missingDMG
        }

        return AppReleaseInfo(
            tagName: decoded.tagName,
            version: version,
            name: decoded.name ?? decoded.tagName,
            releaseNotes: decoded.body ?? "",
            htmlURL: htmlURL,
            downloadURL: downloadURL,
            assetName: dmgAsset.name,
            assetSize: dmgAsset.size
        )
    }

    static func normalizeVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("v") {
            value.removeFirst()
        }
        return value
    }

    /// Returns 1 if lhs > rhs, -1 if lhs < rhs, 0 if equal.
    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let left = normalizeVersion(lhs).split(separator: ".").compactMap { Int($0) }
        let right = normalizeVersion(rhs).split(separator: ".").compactMap { Int($0) }
        let count = max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l > r { return 1 }
            if l < r { return -1 }
        }
        return 0
    }
}

enum AppUpdateError: LocalizedError {
    case network
    case noPublishedRelease
    case httpStatus(Int)
    case invalidRelease
    case unknownEdition
    case missingDMG
    case missingAppInDMG
    case shellFailed(String)

    var errorDescription: String? {
        switch self {
        case .network:
            return HopgridStrings.text("Network unavailable. Try again later.")
        case .noPublishedRelease:
            return HopgridStrings.text("No release available")
        case .httpStatus(let code):
            return HopgridStrings.format("GitHub returned an error (HTTP %d). Try again later.", code)
        case .unknownEdition:
            return HopgridStrings.text("Cannot identify the installed edition.")
        case .invalidRelease:
            return HopgridStrings.text("Invalid release information")
        case .missingDMG:
            return HopgridStrings.text("Disk image missing from release")
        case .missingAppInDMG:
            return HopgridStrings.text("Hopgrid.app was missing from the disk image")
        case .shellFailed(let detail):
            return detail
        }
    }
}

private struct GitHubLatestReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let assets: [GitHubAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case assets
    }
}

private struct GitHubAssetDTO: Decodable {
    let name: String
    let size: Int64
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
    }
}
