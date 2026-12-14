import AppKit
import Foundation
import SwiftUI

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

    var onUpdateAvailabilityChanged: (() -> Void)?
    private var backgroundTimer: Timer?
    private var updatePromptPanel: NSPanel?
    private var lastPromptedVersion: String?
    private static let backgroundCheckInterval: TimeInterval = 12 * 3600

    var hasUnignoredUpdate: Bool {
        guard phase == .available, let release = latestRelease else { return false }
        return release.version != AppSettings.shared.ignoredUpdateVersion
    }

    func startBackgroundUpdateChecks() {
        scheduleBackgroundTimer()
        guard AppSettings.shared.autoCheckForUpdates else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self, AppSettings.shared.autoCheckForUpdates else { return }
            self.checkForUpdates(silent: true)
        }
    }

    func handleAutoCheckSettingChanged(_ enabled: Bool) {
        scheduleBackgroundTimer()
        if enabled {
            checkForUpdates(silent: true)
        } else {
            dismissUpdatePrompt()
        }
    }

    private func scheduleBackgroundTimer() {
        backgroundTimer?.invalidate()
        backgroundTimer = nil
        guard AppSettings.shared.autoCheckForUpdates, updatesConfigured else { return }
        backgroundTimer = Timer.scheduledTimer(withTimeInterval: Self.backgroundCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, AppSettings.shared.autoCheckForUpdates else { return }
                self.checkForUpdates(silent: true)
            }
        }
    }

    func ignoreCurrentUpdate() {
        if let version = latestRelease?.version {
            AppSettings.shared.ignoredUpdateVersion = version
        }
        dismissUpdatePrompt()
        objectWillChange.send()
        onUpdateAvailabilityChanged?()
    }

    func dismissUpdatePrompt() {
        updatePromptPanel?.close()
        updatePromptPanel = nil
    }

    private func presentUpdatePromptIfNeeded(for release: AppReleaseInfo) {
        guard AppSettings.shared.autoCheckForUpdates else { return }
        guard release.version != AppSettings.shared.ignoredUpdateVersion else { return }
        guard lastPromptedVersion != release.version else { return }
        lastPromptedVersion = release.version

        dismissUpdatePrompt()

        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = HopgridStrings.format("Update Available: v%@", release.version)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.appearance = AppSettings.shared.theme.nsAppearance

        let rootView = UpdateAvailablePromptView(
            release: release,
            currentVersion: currentVersion,
            onDownload: { [weak self] in
                self?.dismissUpdatePrompt()
                self?.downloadAndInstall()
            },
            onLater: { [weak self] in
                self?.dismissUpdatePrompt()
            },
            onSkip: { [weak self] in
                self?.ignoreCurrentUpdate()
            }
        )
        let host = NSHostingController(rootView: rootView)
        host.safeAreaRegions = []
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        panel.center()
        updatePromptPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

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
                return HopgridStrings.format("Last checked %@; check again anytime", HopgridStrings.formatShortTime(lastCheckedAt))
            }
            return HopgridStrings.text("Download updates from GitHub Releases.")
        case .checking:
            return HopgridStrings.text("Connecting to GitHub Releases…")
        case .upToDate:
            if let lastCheckedAt {
                return HopgridStrings.format("Up to date (checked %@)", HopgridStrings.formatShortTime(lastCheckedAt))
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
                    self.onUpdateAvailabilityChanged?()
                    if silent {
                        self.presentUpdatePromptIfNeeded(for: release)
                    }
                } else {
                    if !silent {
                        self.phase = .upToDate
                    }
                    self.onUpdateAvailabilityChanged?()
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

private struct UpdateAvailablePromptView: View {
    let release: AppReleaseInfo
    let currentVersion: String
    let onDownload: () -> Void
    let onLater: () -> Void
    let onSkip: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var trimmedNotes: String {
        release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text(HopgridStrings.format("Update Available: v%@", release.version))
                        .font(.system(size: 16, weight: .bold))
                    Text(HopgridStrings.format("Current v%@ → New v%@", currentVersion, release.version))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            if !trimmedNotes.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(trimmedNotes)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                }
                .frame(maxHeight: 112)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.8)
                )
            }

            HStack(spacing: 8) {
                Button(HopgridStrings.text("Skip this version"), action: onSkip)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(HopgridStrings.text("Later"), action: onLater)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .keyboardShortcut(.cancelAction)

                Button(HopgridStrings.text("Download Update"), action: onDownload)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(width: 400)
        .background(
            colorScheme == .dark
                ? Color(nsColor: .windowBackgroundColor)
                : Color(red: 0.965, green: 0.969, blue: 0.978)
        )
    }
}
