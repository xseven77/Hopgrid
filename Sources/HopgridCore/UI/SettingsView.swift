import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case extensionPage
    case appearance = "外观与通用"
    case launcher = "搜索启动器"
    case store = "应用商店"
    case permissions = "权限与状态"
    case shortcuts = "快捷键"
    case blacklist = "应用黑名单"
    case benefits
    case about = "关于"

    var id: String { rawValue }

    @MainActor var title: String {
        let key: String
        switch self {
        case .extensionPage: return HopgridApplication.settingsPage?.settingsTitle ?? ""
        case .appearance: key = "sidebar.appearance"
        case .launcher: key = "sidebar.launcher"
        case .store: key = "sidebar.store"
        case .permissions: key = "sidebar.permissions"
        case .shortcuts: key = "sidebar.shortcuts"
        case .blacklist: key = "sidebar.excludedApps"
        case .benefits: key = "sidebar.benefits"
        case .about: key = "sidebar.about"
        }
        return HopgridStrings.text(key)
    }

    @MainActor var systemImage: String {
        switch self {
        case .extensionPage: return HopgridApplication.settingsPage?.settingsSymbol ?? "person"
        case .appearance: return "gearshape"
        case .launcher: return "magnifyingglass"
        case .store: return "square.grid.2x2"
        case .permissions: return "checkmark.shield"
        case .shortcuts: return "command"
        case .blacklist: return "eye.slash"
        case .benefits: return "crown"
        case .about: return "info.circle"
        }
    }
}

@MainActor
final class SettingsNavigationState: ObservableObject {
    @Published var selectedTab: SettingsTab = HopgridApplication.settingsPage == nil ? .appearance : .extensionPage
}

struct SettingsView: View {
    @ObservedObject var store: SwitcherStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var navState: SettingsNavigationState
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var updater = AppUpdateController.shared

    let onRefreshPermissions: () -> Void
    let onResetPermissions: () -> Void
    let onTestSwitcher: () -> Void
    let onShowOnboarding: () -> Void

    @State private var isResettingPermissions: Bool = false
    @State private var runningAppsForBlacklist: [BlacklistAppCandidate] = []
    @State private var recordingTarget: ShortcutRecordingTarget? = nil
    @State private var shortcutErrorMessage: String? = nil
    @State private var keyMonitor: Any? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var canvasBackground: Color {
        colorScheme == .dark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(red: 0.962, green: 0.966, blue: 0.976)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color.white.opacity(0.88)
    }

    private var hairlineColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.075)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            HopgridHairline(axis: .vertical)
            detailCanvas
        }
        .id(settings.languageRevision)
        .ignoresSafeArea()
        .frame(minWidth: 760, idealWidth: 820, maxWidth: .infinity, minHeight: 600, idealHeight: 1004, maxHeight: .infinity)
        .onAppear {
            settings.applyTheme()
            settings.refreshLaunchAtLoginStatus()
            onRefreshPermissions()
        }
        .onChange(of: navState.selectedTab) { _, _ in
            stopShortcutRecording()
        }
        .onDisappear {
            stopShortcutRecording()
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: HopgridStrings.appName)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(HopgridStrings.text("Settings"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 38)
            .padding(.bottom, 14)

            ForEach(SettingsTab.allCases.filter { $0 != .extensionPage || HopgridApplication.settingsPage != nil }) { tab in
                let isSelected = navState.selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        navState.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .frame(width: 18)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                        Text(tab.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if tab == .permissions && (!store.hasAccessibilityPermission || !store.hasScreenRecordingPermission) {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                        } else if tab == .blacklist && !settings.excludedAppBundleIDs.isEmpty {
                            Text("\(settings.excludedAppBundleIDs.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        } else if tab == .about && updater.phase == .available {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.07) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pointerPlain)
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(width: 188)
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                VisualEffectBackground(material: .sidebar, blendingMode: .behindWindow)
                SettingsWindowDragSurface()
            }
        )
    }

    // MARK: - Detail Canvas

    private var detailCanvas: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 22) {
                if updater.hasUnignoredUpdate, let release = updater.latestRelease {
                    updateAvailableBanner(release: release)
                }
                switch navState.selectedTab {
                case .extensionPage:
                    HopgridApplication.settingsPage?.makeSettingsPage()
                case .appearance:
                    appearancePage
                    HopgridApplication.settingsPage?.makeGeneralSettingsSection()
                case .launcher:
                    launcherPage
                case .store:
                    if let page = HopgridApplication.settingsPage {
                        page.makeStorePage()
                    } else {
                        ProShowcase(showBenefits: { navState.selectedTab = .benefits })
                    }
                case .benefits:
                    if let page = HopgridApplication.settingsPage {
                        page.makeBenefitsPage()
                    } else {
                        ProShowcase()
                    }
                case .permissions:
                    permissionsPage
                    HopgridApplication.settingsPage?.makePermissionSettingsSection()
                case .shortcuts:
                    shortcutsPage
                    HopgridApplication.settingsPage?.makeShortcutSettingsSection()
                case .blacklist:
                    blacklistPage
                case .about:
                    aboutPage
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 36)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                ZStack {
                    SettingsWindowDragSurface()
                    OverlayScrollerConfigurator()
                }
            )
        }
        .id(navState.selectedTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                canvasBackground
                SettingsWindowDragSurface()
            }
        )
    }

    // MARK: - Page 1: Appearance & General

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 20) {
            sectionBlock(title: HopgridStrings.text("Appearance")) {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Theme"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Apply to settings and the switcher"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        ThemeSegmentedControl(selection: Binding(
                            get: { settings.theme },
                            set: { settings.theme = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    cardDivider

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Language"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Choose the display language for Hopgrid."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        LanguageSegmentedControl(selection: Binding(
                            get: { settings.language },
                            set: { settings.language = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    cardDivider

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Menu bar icon"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Choose a solid or outlined menu bar icon."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        StatusBarIconStyleControl(selection: Binding(
                            get: { settings.statusBarIconStyle },
                            set: { settings.statusBarIconStyle = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    cardDivider

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Panel style"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Choose a native glass or frosted panel."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        WindowStyleControl(selection: Binding(
                            get: { settings.windowStyle },
                            set: { settings.windowStyle = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    cardDivider

                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(settings.windowStyle == .liquidGlass ? HopgridStrings.text("Glass intensity") : HopgridStrings.text("Frosted glass intensity"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Adjust the glass contrast."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Text(HopgridStrings.text("Clear"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Slider(value: $settings.glassIntensity, in: 0...1)
                                .frame(width: 136)
                            Text("\(Int((settings.glassIntensity * 100).rounded()))%")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    cardDivider

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Panel position"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Top and bottom positions expand to the screen width."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        PanelPositionControl(selection: Binding(
                            get: { settings.panelPosition },
                            set: { settings.panelPosition = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }

            sectionBlock(title: HopgridStrings.text("Panel interaction")) {
                VStack(spacing: 0) {
                    toggleRow(
                        title: HopgridStrings.text("Select next app on open"),
                        subtitle: HopgridStrings.text("Stay on the current app to browse its windows."),
                        isOn: $settings.selectNextAppOnOpen
                    )
                    cardDivider
                    toggleRow(
                        title: HopgridStrings.text("Select on hover"),
                        subtitle: HopgridStrings.text("Hover over an app or window to select it."),
                        isOn: $settings.hoverToSelect
                    )
                }
            }

            sectionBlock(title: HopgridStrings.text("Preferences")) {
                VStack(spacing: 0) {
                    toggleRow(
                        title: HopgridStrings.text("Launch at login"),
                        subtitle: settings.launchAtLoginErrorMessage ?? HopgridStrings.text("Add Hopgrid to macOS login items."),
                        isOn: Binding(
                            get: { settings.launchAtLoginEnabled },
                            set: { settings.setLaunchAtLogin($0) }
                        )
                    )
                    cardDivider
                    toggleRow(
                        title: HopgridStrings.text("Automatically check for updates"),
                        subtitle: HopgridStrings.text("Silently check for new versions and notify you when an update is ready."),
                        isOn: Binding(
                            get: { settings.autoCheckForUpdates },
                            set: { enabled in
                                settings.autoCheckForUpdates = enabled
                                AppUpdateController.shared.handleAutoCheckSettingChanged(enabled)
                            }
                        )
                    )
                }
            }
        }
    }

    private func updateAvailableBanner(release: AppReleaseInfo) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(HopgridStrings.format("Update Available: v%@", release.version))
                    .font(.system(size: 13, weight: .semibold))
                Text(HopgridStrings.format("Current v%@ → New v%@", updater.currentVersion, release.version))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(HopgridStrings.text("Skip")) {
                updater.ignoreCurrentUpdate()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)

            Button {
                updater.downloadAndInstall()
            } label: {
                Text(HopgridStrings.text("Download Update"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.pointerPlain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.22), lineWidth: 1)
        )
    }

    // MARK: - Page 1.5: Launcher

    private var launcherPage: some View {
        let bindings = settings.hotkeyBindings
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text(HopgridStrings.text("Search launcher"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    launcherStore.open()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(HopgridStrings.text("Open search"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.bottom, -10)

            sectionCard {
                VStack(spacing: 0) {
                    toggleRow(
                        title: HopgridStrings.text("Enable launcher"),
                        subtitle: HopgridStrings.text("Search apps and files, with Chinese pinyin matching."),
                        isOn: Binding(
                            get: { settings.hotkeyBindings.launcherEnabled },
                            set: { settings.setLauncherEnabled($0) }
                        )
                    )
                    cardDivider
                    editableShortcutRow(
                        title: HopgridStrings.text("Launcher shortcut"),
                        subtitle: HopgridStrings.text("Use Option, Control, or Command (default ⌥ + Space)."),
                        tokens: bindings.launcherTrigger.displayTokens,
                        target: .launcherTrigger
                    )
                    cardDivider
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("Launcher position"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("At lower positions the search results expand upward."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        LauncherPositionControl(selection: Binding(
                            get: { settings.launcherPosition },
                            set: { settings.launcherPosition = $0 }
                        ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    cardDivider
                    toggleRow(
                        title: HopgridStrings.text("Search local files and folders"),
                        subtitle: HopgridStrings.text("Keep the file index updated as folders change."),
                        isOn: $settings.launcherFileSearchEnabled
                    )
                }
            }

            HStack(alignment: .center) {
                Text(HopgridStrings.text("Indexed folders"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(
                    launcherStore.isIndexing
                        ? HopgridStrings.text("Indexing…")
                        : HopgridStrings.format("Indexed %d apps · %d files", launcherStore.indexedAppCount, launcherStore.indexedFileCount)
                )
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.06), in: Capsule())

                Spacer()

                Button {
                    launcherStore.rebuildIndex()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(HopgridStrings.text("Reindex"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cardBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 1))
                }
                .buttonStyle(.pointerPlain)

                Button {
                    pickFolderForLauncherIndex()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text(HopgridStrings.text("Add folder…"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.bottom, -10)

            sectionCard {
                if settings.launcherIndexedFolders.isEmpty {
                    Text(HopgridStrings.text("Add a folder to start indexing files."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(settings.launcherIndexedFolders.enumerated()), id: \.element) { index, folder in
                            HStack(spacing: 12) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 24)
                                Text(folder)
                                    .font(.system(size: 13, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    settings.removeLauncherFolder(folder)
                                } label: {
                                    Text(HopgridStrings.text("Remove"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.pointerPlain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            if index < settings.launcherIndexedFolders.count - 1 {
                                cardDivider
                            }
                        }
                    }
                }
            }
        }
    }

    private func pickFolderForLauncherIndex() {
        let panel = NSOpenPanel()
        panel.title = HopgridStrings.text("Select a folder to index")
        panel.prompt = HopgridStrings.text("Add folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())

        if panel.runModal() == .OK {
            for url in panel.urls {
                settings.addLauncherFolder(url.path)
            }
        }
    }

    // MARK: - Page 2: Permissions

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text(HopgridStrings.text("System permissions"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    onShowOnboarding()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                        Text(HopgridStrings.text("Permission guide"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.pointerPlain)

                Button {
                    onRefreshPermissions()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                        Text(HopgridStrings.text("Refresh status"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cardBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 1))
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.bottom, -10)

            sectionCard {
                VStack(spacing: 0) {
                    permissionRow(
                        title: HopgridStrings.text("Accessibility"),
                        badge: HopgridStrings.text("Required"),
                        subtitle: HopgridStrings.text("Use global shortcuts and focus windows."),
                        granted: store.hasAccessibilityPermission
                    ) {
                        PermissionManager.requestAccessibilityIfNeeded(prompt: true)
                        PermissionManager.openAccessibilitySettings()
                    }
                    cardDivider
                    permissionRow(
                        title: HopgridStrings.text("Screen Recording"),
                        badge: HopgridStrings.text("Live preview"),
                        subtitle: HopgridStrings.text("Show window previews using ScreenCaptureKit."),
                        granted: store.hasScreenRecordingPermission
                    ) {
                        PermissionManager.requestScreenRecordingIfNeeded()
                        PermissionManager.openScreenRecordingSettings()
                    }
                    cardDivider

                    permissionRow(
                        title: HopgridStrings.text("Files and Folders"),
                        badge: HopgridStrings.text("Local file search"),
                        subtitle: HopgridStrings.text("Allow indexing in selected folders."),
                        granted: PermissionManager.areLauncherFoldersReadable(settings.launcherIndexedFolders)
                    ) {
                        PermissionManager.openFilesAndFoldersSettings()
                    }

                    cardDivider

                    HStack(spacing: 14) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 9, height: 9)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(HopgridStrings.text("App Management"))
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text(HopgridStrings.text("App updates"))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            ExpandableSubtitle(text: HopgridStrings.text("Manage app installation permissions in System Settings."))
                        }

                        Spacer()

                        Button {
                            PermissionManager.openAppManagementSettings()
                        } label: {
                            Text(HopgridStrings.text("Open Settings"))
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.pointerPlain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.orange)

                VStack(alignment: .leading, spacing: 3) {
                    Text(HopgridStrings.text("Permissions enabled but the app still asks?"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(HopgridStrings.text("If permissions no longer work after updating, reset and grant them again."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    guard !isResettingPermissions else { return }
                    isResettingPermissions = true
                    onResetPermissions()
                } label: {
                    HStack(spacing: 4) {
                        if isResettingPermissions {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                                .frame(width: 11, height: 11)
                        } else {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(isResettingPermissions ? HopgridStrings.text("Restarting…") : HopgridStrings.text("Reset and restart"))
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.pointerPlain)
                .disabled(isResettingPermissions)
            }
            .padding(14)
            .background(Color.orange.opacity(colorScheme == .dark ? 0.10 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
            )
        }
    }

    // MARK: - Page 3: Shortcuts

    private var shortcutsPage: some View {
        let bindings = settings.hotkeyBindings
        let primarySymbol = bindings.trigger.primaryModifier.symbol
        let isDefault = bindings == .default

        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text(HopgridStrings.text("Select a shortcut to record it. Press Esc to cancel."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    stopShortcutRecording()
                    shortcutErrorMessage = nil
                    settings.resetHotkeysToDefault()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(HopgridStrings.text("Restore defaults"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(isDefault ? Color.secondary.opacity(0.6) : Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cardBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 1))
                }
                .buttonStyle(.pointerPlain)
                .disabled(isDefault)
            }
            .padding(.bottom, -10)

            if let errorMessage = shortcutErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
                )
            }

            sectionBlock(title: HopgridStrings.text("Activation and navigation")) {
                VStack(spacing: 0) {
                    editableShortcutRow(
                        title: HopgridStrings.text("Open launcher"),
                        subtitle: HopgridStrings.text("Open search from anywhere (default ⌥ + Space)."),
                        tokens: bindings.launcherTrigger.displayTokens,
                        target: .launcherTrigger
                    )
                    cardDivider
                    editableShortcutRow(
                        title: HopgridStrings.text("Open panel / Switch apps (L1)"),
                        subtitle: HopgridStrings.text("Hold Option, Control, or Command. Release to focus the selection."),
                        tokens: bindings.trigger.displayTokens,
                        target: .trigger
                    )
                    cardDivider
                    shortcutRow(title: HopgridStrings.text("Switch apps in reverse (L1)"), keys: bindings.trigger.reverseDisplayTokens)
                    cardDivider
                    editableShortcutRow(
                        title: PanelShortcutSlot.cycleWindow.title,
                        subtitle: HopgridStrings.format("Hold %@ or press this key while pinned to switch windows", primarySymbol),
                        tokens: [primarySymbol, KeyCodeFormatter.displayLabel(for: bindings.cycleWindowKeyCode)],
                        target: .panel(.cycleWindow)
                    )
                    if HopgridApplication.extensions != nil {
                        cardDivider
                        toggleRow(
                            title: HopgridStrings.format("Double-tap %@ to pin/unpin panel", primarySymbol),
                            subtitle: HopgridStrings.text("Double-tap the primary modifier to pin the switcher."),
                            isOn: Binding(
                                get: { settings.hotkeyBindings.doubleTapModifierToPin },
                                set: { settings.setDoubleTapModifierToPin($0) }
                            )
                        )
                    }
                    cardDivider
                    shortcutRow(title: HopgridStrings.text("Navigate levels and items"), keys: ["↑", "↓", "←", "→"])
                    cardDivider
                    shortcutRow(title: HopgridStrings.text("Confirm / Cancel"), keys: [bindings.trigger.holdModifierHint, "Esc"])
                }
            }

            sectionBlock(title: HopgridStrings.text("Panel shortcuts")) {
                VStack(spacing: 0) {
                    editableShortcutRow(
                        title: PanelShortcutSlot.close.title,
                        tokens: [KeyCodeFormatter.displayLabel(for: bindings.closeKeyCode)],
                        target: .panel(.close)
                    )
                    cardDivider
                    editableShortcutRow(
                        title: PanelShortcutSlot.minimize.title,
                        tokens: [KeyCodeFormatter.displayLabel(for: bindings.minimizeKeyCode)],
                        target: .panel(.minimize)
                    )
                    cardDivider
                    editableShortcutRow(
                        title: PanelShortcutSlot.quitApp.title,
                        tokens: [KeyCodeFormatter.displayLabel(for: bindings.quitAppKeyCode)],
                        target: .panel(.quitApp)
                    )
                    cardDivider
                    editableShortcutRow(
                        title: PanelShortcutSlot.openSettings.title,
                        tokens: [primarySymbol, KeyCodeFormatter.displayLabel(for: bindings.openSettingsKeyCode)],
                        target: .panel(.openSettings)
                    )
                    if HopgridApplication.extensions != nil {
                        cardDivider
                        editableShortcutRow(
                            title: PanelShortcutSlot.togglePin.title,
                            tokens: [primarySymbol, KeyCodeFormatter.displayLabel(for: bindings.togglePinKeyCode)],
                            target: .panel(.togglePin)
                        )
                    }
                }
            }
        }
    }

    private func editableShortcutRow(
        title: String,
        subtitle: String? = nil,
        tokens: [String],
        target: ShortcutRecordingTarget
    ) -> some View {
        let isRecording = recordingTarget == target
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                if isRecording {
                    stopShortcutRecording()
                } else {
                    startShortcutRecording(target)
                }
            } label: {
                if isRecording {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                        Text((target == .trigger || target == .launcherTrigger) ? HopgridStrings.text("Press a shortcut…") : HopgridStrings.text("Press a key…"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor.opacity(0.13))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1)
                    )
                } else {
                    HStack(spacing: 4) {
                        ForEach(Array(tokens.enumerated()), id: \.offset) { _, key in
                            Text(key)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.06))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(hairlineColor, lineWidth: 0.8)
                                )
                        }
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.pointerPlain)
            .help(HopgridStrings.text("Record a new shortcut"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10.5)
    }

    private func startShortcutRecording(_ target: ShortcutRecordingTarget) {
        stopShortcutRecording()
        recordingTarget = target
        shortcutErrorMessage = nil
        settings.setRecordingShortcut(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let code = Int(event.keyCode)
            if code == kVK_Escape {
                stopShortcutRecording()
                return nil
            }

            switch target {
            case .trigger:
                let mods = TriggerModifier.from(nsFlags: event.modifierFlags)
                if mods.isEmpty {
                    shortcutErrorMessage = HopgridStrings.text("Include Option, Control, or Command in the shortcut.")
                    return nil
                }
                if let error = settings.updateTriggerShortcut(TriggerShortcut(keyCode: code, modifiers: mods)) {
                    shortcutErrorMessage = error
                } else {
                    shortcutErrorMessage = nil
                    stopShortcutRecording()
                }
                return nil

            case .launcherTrigger:
                let mods = TriggerModifier.from(nsFlags: event.modifierFlags)
                if mods.isEmpty {
                    shortcutErrorMessage = HopgridStrings.text("Include Option, Control, or Command in the launcher shortcut.")
                    return nil
                }
                if let error = settings.updateLauncherTrigger(TriggerShortcut(keyCode: code, modifiers: mods)) {
                    shortcutErrorMessage = error
                } else {
                    shortcutErrorMessage = nil
                    stopShortcutRecording()
                }
                return nil

            case .panel(let slot):
                if let error = settings.updatePanelShortcut(slot, keyCode: code) {
                    shortcutErrorMessage = error
                } else {
                    shortcutErrorMessage = nil
                    stopShortcutRecording()
                }
                return nil
            }
        }
    }

    private func stopShortcutRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        recordingTarget = nil
        settings.setRecordingShortcut(false)
    }

    // MARK: - Page 4: App Blacklist

    private var blacklistPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text(HopgridStrings.text("Excluded apps"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if !settings.excludedAppBundleIDs.isEmpty {
                    Button {
                        settings.clearExcludedApps()
                    } label: {
                        Text(HopgridStrings.text("Remove all"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(cardBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 1))
                    }
                    .buttonStyle(.pointerPlain)
                }

                Button {
                    pickApplicationForBlacklist()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text(HopgridStrings.text("Add from Applications…"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.bottom, -10)

            sectionCard {
                if settings.excludedAppBundleIDs.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(HopgridStrings.text("No excluded apps"))
                                .font(.system(size: 13.5, weight: .medium))
                            Text(HopgridStrings.text("Choose an app to exclude it from the switcher."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(settings.excludedAppBundleIDs.enumerated()), id: \.element) { index, bundleID in
                            let info = resolveAppInfo(for: bundleID)
                            HStack(spacing: 12) {
                                Image(nsImage: info.icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(info.name)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .lineLimit(1)
                                    Text(bundleID)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        settings.removeExcludedApp(bundleID: bundleID)
                                    }
                                } label: {
                                    Text(HopgridStrings.text("Remove"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4.5)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.pointerPlain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            if index < settings.excludedAppBundleIDs.count - 1 {
                                cardDivider
                            }
                        }
                    }
                }
            }

            HStack(alignment: .center) {
                Text(HopgridStrings.text("Running applications"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    refreshRunningAppsForBlacklist()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                        Text(HopgridStrings.text("Refresh list"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cardBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 1))
                }
                .buttonStyle(.pointerPlain)
            }
            .padding(.bottom, -10)

            sectionCard {
                if runningAppsForBlacklist.isEmpty {
                    Text(HopgridStrings.text("No other running apps"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(runningAppsForBlacklist.enumerated()), id: \.element.id) { index, app in
                            let isExcluded = settings.isAppExcluded(bundleID: app.bundleID)
                            HStack(spacing: 12) {
                                Image(nsImage: app.icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 26, height: 26)
                                    .opacity(isExcluded ? 0.5 : 1.0)

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(app.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(isExcluded ? .secondary : .primary)
                                        .lineLimit(1)
                                    Text(app.bundleID)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        if isExcluded {
                                            settings.removeExcludedApp(bundleID: app.bundleID)
                                        } else {
                                            settings.addExcludedApp(bundleID: app.bundleID)
                                        }
                                    }
                                } label: {
                                    Text(isExcluded ? HopgridStrings.text("Excluded") : HopgridStrings.text("Exclude"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(isExcluded ? Color.secondary : Color.accentColor)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 4.5)
                                        .background(
                                            Capsule().fill(isExcluded ? Color.primary.opacity(0.06) : Color.accentColor.opacity(0.13))
                                        )
                                }
                                .buttonStyle(.pointerPlain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)

                            if index < runningAppsForBlacklist.count - 1 {
                                cardDivider
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            refreshRunningAppsForBlacklist()
        }
    }

    private func refreshRunningAppsForBlacklist() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let selfBundleID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> BlacklistAppCandidate? in
            guard app.activationPolicy == .regular,
                  app.processIdentifier != selfPID,
                  !app.isTerminated,
                  let bundleID = app.bundleIdentifier,
                  bundleID != selfBundleID,
                  seen.insert(bundleID).inserted else {
                return nil
            }
            let name = app.localizedName ?? bundleID
            let icon = app.icon ?? NSWorkspace.shared.icon(forFile: "/Applications")
            return BlacklistAppCandidate(bundleID: bundleID, name: name, icon: icon)
        }
        runningAppsForBlacklist = apps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func resolveAppInfo(for bundleID: String) -> (name: String, icon: NSImage) {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            let name = running.localizedName ?? bundleID
            let icon = running.icon ?? NSWorkspace.shared.icon(forFile: "/Applications")
            return (name, icon)
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: appURL.path)
                .replacingOccurrences(of: ".app", with: "")
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            return (name, icon)
        }
        return (bundleID, NSWorkspace.shared.icon(forFile: "/Applications"))
    }

    private func pickApplicationForBlacklist() {
        let panel = NSOpenPanel()
        panel.title = HopgridStrings.text("Select an app to exclude")
        panel.prompt = HopgridStrings.text("Exclude app")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK {
            for url in panel.urls {
                if let bundleID = Bundle(url: url)?.bundleIdentifier {
                    settings.addExcludedApp(bundleID: bundleID)
                }
            }
        }
    }

    // MARK: - Page 5: About

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            sectionCard {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 60, height: 60)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(verbatim: HopgridStrings.appName)
                                .font(.system(size: 18, weight: .bold))
                            Text("v\(updater.currentVersion) (\(updater.currentBuild))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        Text(HopgridStrings.text("Window switcher for macOS 14 and later"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(18)
            }

            sectionBlock(title: HopgridStrings.text("Updates")) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(HopgridStrings.text("Software update"))
                                    .font(.system(size: 13.5, weight: .semibold))
                                if updater.phase == .available, let release = updater.latestRelease {
                                    Text(HopgridStrings.format("New v%@", release.version))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                } else if updater.phase == .upToDate {
                                    Text(HopgridStrings.text("Latest"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.14), in: Capsule())
                                }
                            }
                            Text(updater.statusLine)
                                .font(.system(size: 11.5))
                                .foregroundStyle(isUpdateFailed ? Color.red.opacity(0.9) : Color.secondary)
                                .lineLimit(2)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button {
                                updater.openReleasesPage()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 11))
                                    Text("Releases")
                                }
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.pointerPlain)

                            Button {
                                updater.performPrimaryAction()
                            } label: {
                                HStack(spacing: 5) {
                                    if updater.phase.isBusy {
                                        ProgressView()
                                            .controlSize(.small)
                                            .scaleEffect(0.72)
                                            .frame(width: 12, height: 12)
                                    } else {
                                        Image(systemName: updater.primaryActionSystemImage)
                                            .font(.system(size: 11.5, weight: .semibold))
                                    }
                                    Text(updater.primaryActionTitle)
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Color.accentColor.opacity(updater.phase.isBusy ? 0.72 : 1.0),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            }
                            .buttonStyle(.pointerPlain)
                            .disabled(updater.phase.isBusy)
                        }
                        .disabled(!updater.updatesConfigured)
                    }

                    if updater.phase == .downloading || updater.phase == .installing {
                        VStack(alignment: .leading, spacing: 5) {
                            ProgressView(value: updater.phase == .installing ? 1.0 : updater.downloadProgress)
                                .progressViewStyle(.linear)
                                .tint(Color.accentColor)
                            Text(updater.phase == .installing ? HopgridStrings.text("Preparing to restart…") : HopgridStrings.format("Downloading %d%%", Int((updater.downloadProgress * 100).rounded())))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if updater.phase == .available,
                       let release = updater.latestRelease,
                       !release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HopgridHairline()

                        VStack(alignment: .leading, spacing: 6) {
                            Text(HopgridStrings.format("v%@ release notes", release.version))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            ScrollView {
                                Text(release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 150)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private var isUpdateFailed: Bool {
        if case .failed = updater.phase { return true }
        return false
    }

    // MARK: - Reusable Components

    private func sectionBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            sectionCard(content: content)
        }
    }

    private func sectionCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hairlineColor, lineWidth: 1)
            )
    }

    private var cardDivider: some View {
        HopgridHairline()
            .padding(.leading, 16)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func permissionRow(
        title: String,
        badge: String,
        subtitle: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 14) {
            Circle()
                .fill(granted ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
                .shadow(color: (granted ? Color.green : Color.orange).opacity(0.45), radius: 4)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(badge)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    Text(granted ? HopgridStrings.text("Granted") : HopgridStrings.text("Not granted"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(granted ? .green : .orange)
                }
                ExpandableSubtitle(text: subtitle)
            }

            Spacer()

            Button(action: action) {
                Text(granted ? HopgridStrings.text("Open Settings") : HopgridStrings.text("Grant permission"))
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(granted ? Color.primary.opacity(0.06) : Color.accentColor.opacity(0.14))
                    )
                    .foregroundStyle(granted ? Color.primary : Color.accentColor)
            }
            .buttonStyle(.pointerPlain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func shortcutRow(title: String, keys: [String]) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(hairlineColor, lineWidth: 0.8)
                        )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

private final class SettingsDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private struct SettingsWindowDragSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        SettingsDragNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class OverlayScrollerHelperView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyOverlayScroller()
    }

    override func layout() {
        super.layout()
        applyOverlayScroller()
    }

    private func applyOverlayScroller() {
        guard let scrollView = enclosingScrollView else { return }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        scrollView.autohidesScrollers = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
    }
}

public struct OverlayScrollerConfigurator: NSViewRepresentable {
    public init() {}
    public func makeNSView(context: Context) -> NSView {
        OverlayScrollerHelperView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? OverlayScrollerHelperView)?.needsLayout = true
    }
}

// MARK: - Shared Pill Segmented Thumb

private struct SegmentedPillThumb: View {
    let isSelected: Bool
    let id: String
    let namespace: Namespace.ID
    let colorScheme: ColorScheme

    var body: some View {
        if isSelected {
            let fillColor: Color = colorScheme == .dark ? Color.white.opacity(0.18) : Color.white
            let shadowColor: Color = Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10)
            Capsule()
                .fill(fillColor)
                .shadow(color: shadowColor, radius: 3, y: 1)
                .matchedGeometryEffect(id: id, in: namespace)
        }
    }
}

// MARK: - Pill-Shaped 3-Way Panel Position Control (Top / Center / Bottom)

private struct PanelPositionControl: View {
    @Binding var selection: PanelPosition
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelPosition.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: option.symbolName)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                        Text(option.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 58, minHeight: 26, maxHeight: 26)
                    .background {
                        SegmentedPillThumb(isSelected: isSelected, id: "panelPositionThumb", namespace: thumbNamespace, colorScheme: colorScheme)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}

// MARK: - Pill-Shaped 2-Way Window Style Control (Liquid Glass / Frosted)

private struct WindowStyleControl: View {
    @Binding var selection: WindowStyle
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(WindowStyle.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: option.symbolName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                        Text(option.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 82, minHeight: 26, maxHeight: 26)
                    .background {
                        SegmentedPillThumb(isSelected: isSelected, id: "windowStyleThumb", namespace: thumbNamespace, colorScheme: colorScheme)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}

// MARK: - Pill-Shaped 2-Way Status Bar Icon Style Control (Filled / Outline)

private struct StatusBarIconStyleControl: View {
    @Binding var selection: StatusBarIconStyle
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(StatusBarIconStyle.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(nsImage: option.makeImage(pointSize: 15))
                            .renderingMode(.template)
                            .foregroundStyle(isSelected ? .primary : .secondary)
                        Text(option.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 68, minHeight: 26, maxHeight: 26)
                    .background {
                        SegmentedPillThumb(isSelected: isSelected, id: "iconStyleThumb", namespace: thumbNamespace, colorScheme: colorScheme)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}

// MARK: - Pill-Shaped 3-Way Theme Control (System / Light / Dark)

private struct ThemeSegmentedControl: View {
    @Binding var selection: AppTheme
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTheme.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.18) : Color.white)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "themeThumb", in: thumbNamespace)
                        }

                        Image(systemName: option.symbolName)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                    .frame(width: 34, height: 26)
                    .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
                .help(option.tooltip)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}


// MARK: - Pill-Shaped 3-Way Language Control (System / 简体中文 / English)

private struct LanguageSegmentedControl: View {
    @Binding var selection: AppLanguage
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppLanguage.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    Text(option.label)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 64, minHeight: 26, maxHeight: 26)
                        .background {
                            SegmentedPillThumb(isSelected: isSelected, id: "languageThumb", namespace: thumbNamespace, colorScheme: colorScheme)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}

private struct BlacklistAppCandidate: Identifiable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let icon: NSImage
}

private enum ShortcutRecordingTarget: Equatable {
    case trigger
    case launcherTrigger
    case panel(PanelShortcutSlot)
}

private struct LauncherPositionControl: View {
    @Binding var selection: LauncherPosition
    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LauncherPosition.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    Text(option.shortLabel)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .frame(width: 40, height: 26)
                        .background {
                            SegmentedPillThumb(isSelected: isSelected, id: "launcherPosThumb", namespace: thumbNamespace, colorScheme: colorScheme)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pointerPlain)
                .help(option.label)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.8)
        )
    }
}
