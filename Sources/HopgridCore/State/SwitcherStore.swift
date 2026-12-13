import AppKit
import Foundation
import SwiftUI

@MainActor
final class SwitcherStore: ObservableObject {
    @Published var appGroups: [AppGroup] = []
    // Pointer selection must not move the content beneath the cursor.
    private(set) var selectionFollowsPointer = false

    @Published var selectedAppIndex: Int = 0
    @Published var selectedWindowIndex: Int = 0
    @Published var selectedExtensionIndex: Int = 0
    @Published var focusLevel: FocusLevel = .app
    @Published var isVisible: Bool = false
    @Published var isPinned: Bool = false
    @Published var isTopDownLayout: Bool = false
    @Published var hasAccessibilityPermission: Bool = PermissionManager.isAccessibilityTrusted
    @Published var hasScreenRecordingPermission: Bool = PermissionManager.isScreenRecordingGranted
    @Published private(set) var extensionItems: [HopgridExtensionItem] = []
    @Published private(set) var extensionCanCreate: Bool = false

    let discovery: WindowDiscovery
    let thumbnailEngine = ThumbnailEngine()

    var onVisibilityChanged: ((Bool) -> Void)?
    var onExtensionStripChanged: ((Bool) -> Void)?
    var onPinnedChanged: ((Bool) -> Void)?
    var onFocusPanel: (() -> Void)?
    var onPreparePinnedOpenAtMouseZone: (() -> Void)?
    var onRepositionPinnedPanelIfPointerOutside: (() -> Bool)?
    var onOpenSettings: (() -> Void)?

    private var thumbnailTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private var extensionRequestToken: UUID = UUID()
    private var explicitExtensionSelection: Bool = false
    private var suppressNextReleaseCommit: Bool = false

    init(discovery: WindowDiscovery = WindowDiscovery()) {
        self.discovery = discovery
        self.discovery.onWorkspaceChanged = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.isVisible && self.isPinned {
                    self.refreshLiveWhilePinned()
                } else {
                    self.scheduleBackgroundPrewarm(delay: 0.12)
                }
            }
        }
        scheduleBackgroundPrewarm(delay: 0.2)
    }

    var selectedApp: AppGroup? {
        guard appGroups.indices.contains(selectedAppIndex) else { return nil }
        return appGroups[selectedAppIndex]
    }

    var selectedWindow: WindowItem? {
        guard let app = selectedApp, app.windows.indices.contains(selectedWindowIndex) else {
            return nil
        }
        return app.windows[selectedWindowIndex]
    }

    var selectedExtensionItem: HopgridExtensionItem? {
        guard extensionItems.indices.contains(selectedExtensionIndex) else { return nil }
        return extensionItems[selectedExtensionIndex]
    }

    var isCreateExtensionSelected: Bool {
        extensionCanCreate && !extensionItems.isEmpty && selectedExtensionIndex == extensionItems.count
    }

    var shouldShowExtensionStrip: Bool {
        guard let extensions = HopgridApplication.extensions else { return false }
        return extensions.extensionStripHeight > 0 && !extensionItems.isEmpty
    }

    var extensionStripExtraHeight: CGFloat {
        guard shouldShowExtensionStrip, let extensions = HopgridApplication.extensions else { return 0 }
        return extensions.extensionStripHeight + 26
    }

    var extensionContext: HopgridExtensionStripContext {
        HopgridExtensionStripContext(
            items: extensionItems,
            selectedIndex: selectedExtensionIndex,
            isFocused: focusLevel == .extension,
            appName: selectedApp?.name ?? "",
            windowTitle: selectedWindow?.displayTitle ?? "",
            canCreate: extensionCanCreate,
            isPinned: isPinned,
            isTopDownLayout: isTopDownLayout,
            shouldScrollToSelection: !selectionFollowsPointer,
            hoverToSelect: AppSettings.shared.hoverToSelect,
            closeKeyLabel: KeyCodeFormatter.displayLabel(for: AppSettings.shared.hotkeyBindings.closeKeyCode),
            selectItem: { [weak self] index, commit in
                self?.selectExtensionItem(at: index, commitImmediately: commit)
            },
            closeItem: { [weak self] index in
                self?.closeExtensionItem(at: index)
            },
            createItem: { [weak self] _ in
                self?.createExtensionItem()
            }
        )
    }

    func handle(_ action: HotkeyAction) {
        selectionFollowsPointer = false
        switch action {
        case .triggerOrStepApp(let forward):
            if !isVisible {
                open(stepForward: forward)
            } else {
                // Option + Tab ALWAYS switches L1 Apps only
                if isPinned {
                    onFocusPanel?()
                }
                stepApp(delta: forward ? 1 : -1)
            }
        case .moveHorizontal(let delta):
            stepHorizontal(delta: delta)
        case .moveVertical(let delta):
            stepVertical(delta: delta)
        case .cycleWindow(let forward):
            if isPinned {
                onFocusPanel?()
            }
            cycleWindowInCurrentApp(delta: forward ? 1 : -1)
        case .commit:
            commitSelection()
        case .cancel:
            hide()
        case .closeSelectedWindow:
            if focusLevel == .extension, !isCreateExtensionSelected, selectedExtensionItem != nil {
                closeExtensionItem(at: selectedExtensionIndex)
            } else {
                closeSelectedWindow()
            }
        case .minimizeSelectedWindow:
            minimizeSelectedWindow()
        case .quitSelectedApp:
            quitSelectedApp()
        case .openSettings:
            if !isPinned {
                hide()
            }
            onOpenSettings?()
        case .togglePin:
            togglePin()
        case .focusPinnedPanel:
            guard HopgridApplication.extensions != nil else { return }
            if !isVisible {
                onPreparePinnedOpenAtMouseZone?()
                open(stepForward: false, interactiveTest: true, pinned: true)
            } else if isPinned {
                if onRepositionPinnedPanelIfPointerOutside?() != true {
                    hide()
                }
            } else {
                isPinned = true
                onPinnedChanged?(true)
                onFocusPanel?()
            }
        case .toggleLauncher, .performExtensionAction:
            break
        }
    }

    func open(stepForward: Bool = true, interactiveTest: Bool = false, pinned: Bool = false) {
        selectionFollowsPointer = false
        prewarmTask?.cancel()
        hasAccessibilityPermission = PermissionManager.isAccessibilityTrusted
        hasScreenRecordingPermission = PermissionManager.isScreenRecordingGranted

        let excluded = AppSettings.shared.excludedAppBundleIDSet
        let freshGroups = discovery.fetchAppGroups(excludedBundleIDs: excluded)
        let fallbackGroups = appGroups.filter { group in
            group.pid != getpid() && !(group.bundleIdentifier.map { excluded.contains($0) } ?? false)
        }
        let resolvedGroups = freshGroups.isEmpty ? fallbackGroups : carryOverCachedData(into: freshGroups, from: appGroups)
        guard !resolvedGroups.isEmpty else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            appGroups = resolvedGroups
            focusLevel = .app
            selectedWindowIndex = 0
            explicitExtensionSelection = false
            suppressNextReleaseCommit = false
            isPinned = pinned && HopgridApplication.extensions != nil
            isTopDownLayout = (AppSettings.shared.panelPosition == .top)

            let defaultIndex = resolvedGroups.firstIndex(where: { $0.pid != getpid() }) ?? 0
            if interactiveTest || resolvedGroups.count == 1 || !AppSettings.shared.selectNextAppOnOpen {
                selectedAppIndex = defaultIndex
            } else {
                selectedAppIndex = stepForward ? 1 : (resolvedGroups.count - 1)
            }
        }

        if !isVisible {
            isVisible = true
            onVisibilityChanged?(true)
        }
        onPinnedChanged?(isPinned)
        reloadExtensionForSelection()
        refreshThumbnails(prioritizingSelectedApp: true)
    }

    func togglePin() {
        guard HopgridApplication.extensions != nil else { return }
        if isPinned {
            hide()
        } else {
            isPinned = true
            onPinnedChanged?(true)
        }
    }

    func hide() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        extensionRequestToken = UUID()
        explicitExtensionSelection = false
        suppressNextReleaseCommit = false
        isPinned = false
        onPinnedChanged?(false)
        guard isVisible else { return }
        isVisible = false
        onVisibilityChanged?(false)
    }

    func commitSelection() {
        guard isVisible else { return }
        if suppressNextReleaseCommit {
            suppressNextReleaseCommit = false
            if !isPinned {
                hide()
            }
            return
        }
        if focusLevel == .extension && isCreateExtensionSelected {
            createExtensionItem()
            return
        }

        let targetApp = selectedApp
        let targetWindow = selectedWindow
        let targetExtensionItem = (focusLevel == .extension) ? selectedExtensionItem : nil
        let stayOpen = isPinned

        if !stayOpen {
            hide()
        }

        if let app = targetApp {
            let wasMinimized = targetWindow?.isMinimized ?? false
            if wasMinimized && stayOpen,
               appGroups.indices.contains(selectedAppIndex),
               appGroups[selectedAppIndex].windows.indices.contains(selectedWindowIndex) {
                var updated = appGroups
                let old = updated[selectedAppIndex].windows[selectedWindowIndex]
                updated[selectedAppIndex].windows[selectedWindowIndex] = WindowItem(
                    id: old.id,
                    windowID: old.windowID,
                    ownerPID: old.ownerPID,
                    title: old.title,
                    axElement: old.axElement,
                    isMinimized: false,
                    isFullscreen: old.isFullscreen,
                    frame: old.frame,
                    thumbnail: old.thumbnail
                )
                appGroups = updated
            }

            if let item = targetExtensionItem, let window = targetWindow, let extensions = HopgridApplication.extensions {
                discovery.recordActivation(pid: app.pid, windowID: targetWindow?.windowID)
                if wasMinimized {
                    discovery.unminimize(app: app, window: window)
                }
                extensions.activateExtensionItem(item, in: app, window: window) { [weak self] in
                    guard let self, self.isVisible else { return }
                    self.reloadExtensionForSelection()
                    self.refreshThumbnailsForSelectedApp()
                }
            } else {
                discovery.focus(app: app, window: targetWindow)
                if stayOpen {
                    if wasMinimized {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                            guard let self, self.isVisible else { return }
                            self.refreshThumbnailsForSelectedApp()
                        }
                    } else {
                        refreshThumbnailsForSelectedApp()
                    }
                }
            }
        }
        if !stayOpen {
            scheduleBackgroundPrewarm(delay: 0.15)
        }
    }

    func selectApp(at index: Int) {
        guard appGroups.indices.contains(index) else { return }
        selectionFollowsPointer = true
        suppressNextReleaseCommit = false
        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
            selectedAppIndex = index
            selectedWindowIndex = 0
            focusLevel = .app
            explicitExtensionSelection = false
        }
        refreshThumbnailsForSelectedApp()
        reloadExtensionForSelection()
    }

    func selectWindow(at index: Int, commitImmediately: Bool = false) {
        guard let app = selectedApp, app.windows.indices.contains(index) else { return }
        selectionFollowsPointer = true
        suppressNextReleaseCommit = false
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
            selectedWindowIndex = index
            focusLevel = .window
            explicitExtensionSelection = false
        }
        reloadExtensionForSelection()
        if commitImmediately {
            commitSelection()
        }
    }

    func selectExtensionItem(at index: Int, commitImmediately: Bool = false) {
        let totalSlots = extensionItems.count + (extensionCanCreate ? 1 : 0)
        guard index >= 0, index < totalSlots else { return }
        selectionFollowsPointer = true
        suppressNextReleaseCommit = false
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
            selectedExtensionIndex = index
            focusLevel = .extension
            explicitExtensionSelection = true
        }
        if commitImmediately {
            if isCreateExtensionSelected {
                createExtensionItem()
            } else {
                commitSelection()
            }
        }
    }

    func closeExtensionItem(at index: Int) {
        guard let app = selectedApp, let window = selectedWindow,
              let extensions = HopgridApplication.extensions,
              extensionItems.indices.contains(index) else { return }
        let item = extensionItems[index]
        extensions.closeExtensionItem(item, in: app, window: window) { [weak self] in
            guard let self, self.isVisible else { return }
            self.reloadExtensionForSelection()
        }
    }

    func createExtensionItem() {
        guard let app = selectedApp, let window = selectedWindow,
              let extensions = HopgridApplication.extensions, extensionCanCreate else { return }
        let stayOpen = isPinned
        if !stayOpen {
            hide()
        }
        discovery.recordActivation(pid: app.pid, windowID: window.windowID)
        extensions.createExtensionItem(in: app, window: window) { [weak self] in
            guard let self, self.isVisible else { return }
            self.reloadExtensionForSelection()
        }
        if !stayOpen {
            scheduleBackgroundPrewarm(delay: 0.2)
        }
    }

    private func stepApp(delta: Int) {
        guard !appGroups.isEmpty else { return }
        suppressNextReleaseCommit = false
        let nextIndex = (selectedAppIndex + delta + appGroups.count) % appGroups.count
        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
            focusLevel = .app
            selectedAppIndex = nextIndex
            selectedWindowIndex = 0
            explicitExtensionSelection = false
        }
        refreshThumbnailsForSelectedApp()
        reloadExtensionForSelection()
    }

    private func stepHorizontal(delta: Int) {
        guard !appGroups.isEmpty else { return }
        suppressNextReleaseCommit = false
        switch focusLevel {
        case .app:
            stepApp(delta: delta)
        case .window:
            guard let count = selectedApp?.windows.count, count > 0 else { return }
            let nextWindowIndex = (selectedWindowIndex + delta + count) % count
            withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                selectedWindowIndex = nextWindowIndex
                explicitExtensionSelection = false
            }
            reloadExtensionForSelection()
        case .extension:
            let totalSlots = extensionItems.count + (extensionCanCreate ? 1 : 0)
            guard totalSlots > 0 else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                selectedExtensionIndex = (selectedExtensionIndex + delta + totalSlots) % totalSlots
                explicitExtensionSelection = true
            }
        }
    }

    private func stepVertical(delta: Int) {
        guard let app = selectedApp, !app.windows.isEmpty else { return }
        // Match visual arrow direction: in top-down layout, Down moves L1 -> L2 -> L3
        let effectiveDelta = isTopDownLayout ? -delta : delta
        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
            if effectiveDelta > 0 {
                switch focusLevel {
                case .app:
                    focusLevel = .window
                case .window:
                    if !extensionItems.isEmpty {
                        focusLevel = .extension
                        explicitExtensionSelection = true
                    }
                case .extension:
                    break
                }
            } else {
                switch focusLevel {
                case .extension:
                    focusLevel = .window
                    explicitExtensionSelection = false
                case .window:
                    focusLevel = .app
                case .app:
                    break
                }
            }
        }
    }

    private func cycleWindowInCurrentApp(delta: Int) {
        guard let app = selectedApp, !app.windows.isEmpty else { return }
        suppressNextReleaseCommit = false
        let nextWindowIndex: Int = {
            if focusLevel == .app || focusLevel == .extension {
                return app.windows.count > 1
                    ? (selectedWindowIndex + delta + app.windows.count) % app.windows.count
                    : selectedWindowIndex
            } else {
                return (selectedWindowIndex + delta + app.windows.count) % app.windows.count
            }
        }()
        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
            explicitExtensionSelection = false
            focusLevel = .window
            selectedWindowIndex = nextWindowIndex
        }
        reloadExtensionForSelection()
    }

    // MARK: - Extension Strip

    func reloadExtensionForSelection() {
        let token = UUID()
        extensionRequestToken = token
        let wasVisible = shouldShowExtensionStrip

        guard let extensions = HopgridApplication.extensions, let app = selectedApp, let window = selectedWindow else {
            applyExtensionItems([], canCreate: false, wasVisible: wasVisible)
            return
        }

        extensionCanCreate = extensions.canCreateExtensionItem(for: window)
        let synchronous = extensions.extensionItems(for: app, window: window)
        applyExtensionItems(synchronous, canCreate: extensionCanCreate, wasVisible: wasVisible)

        extensions.refreshExtensionItems(for: app, window: window) { [weak self] items in
            guard let self, self.extensionRequestToken == token, HopgridApplication.extensions != nil else { return }
            self.applyExtensionItems(items, canCreate: self.extensionCanCreate, wasVisible: self.shouldShowExtensionStrip)
        }
    }

    private func applyExtensionItems(_ items: [HopgridExtensionItem], canCreate: Bool, wasVisible: Bool) {
        extensionCanCreate = canCreate
        if explicitExtensionSelection {
            if let current = selectedExtensionItem,
               let preserved = items.firstIndex(where: { $0.id == current.id }) {
                selectedExtensionIndex = preserved
            } else if isCreateExtensionSelected && canCreate {
                selectedExtensionIndex = items.count
            } else {
                selectedExtensionIndex = min(selectedExtensionIndex, max(0, items.count - 1))
            }
        } else if let active = items.firstIndex(where: \.isActive) {
            selectedExtensionIndex = active
        } else {
            selectedExtensionIndex = 0
        }
        selectedExtensionIndex = max(0, min(selectedExtensionIndex, items.count))
        if items.isEmpty && focusLevel == .extension {
            focusLevel = .window
            explicitExtensionSelection = false
        }
        extensionItems = items
        if wasVisible != shouldShowExtensionStrip {
            onExtensionStripChanged?(shouldShowExtensionStrip)
        }
    }

    /// Re-evaluates the strip after an extension's availability or configuration changes.
    func extensionConfigurationDidChange() {
        guard HopgridApplication.extensions != nil else {
            let wasVisible = shouldShowExtensionStrip
            extensionRequestToken = UUID()
            extensionItems = []
            extensionCanCreate = false
            selectedExtensionIndex = 0
            explicitExtensionSelection = false
            if focusLevel == .extension { focusLevel = .window }
            if wasVisible { onExtensionStripChanged?(false) }
            return
        }
        reloadExtensionForSelection()
    }

    // MARK: - Background Prewarm & Data Carry-Over

    private func refreshLiveWhilePinned() {
        prewarmTask?.cancel()
        prewarmTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled, self.isVisible, self.isPinned else { return }
            let currentSelectedPID = self.selectedApp?.pid
            let currentSelectedWinID = self.selectedWindow?.id

            let fresh = self.discovery.fetchAppGroups(excludedBundleIDs: AppSettings.shared.excludedAppBundleIDSet)
            guard !fresh.isEmpty else { self.hide(); return }
            let merged = self.carryOverCachedData(into: fresh, from: self.appGroups)
            let stableGroups = self.stabilizePinnedOrder(fresh: merged, existing: self.appGroups)

            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.appGroups = stableGroups
                if let pid = currentSelectedPID, let idx = stableGroups.firstIndex(where: { $0.pid == pid }) {
                    self.selectedAppIndex = idx
                    if let wid = currentSelectedWinID,
                       let wIdx = stableGroups[idx].windows.firstIndex(where: { $0.id == wid }) {
                        self.selectedWindowIndex = wIdx
                    } else {
                        self.selectedWindowIndex = min(self.selectedWindowIndex, max(0, stableGroups[idx].windows.count - 1))
                    }
                } else {
                    self.selectedAppIndex = min(self.selectedAppIndex, max(0, stableGroups.count - 1))
                    self.selectedWindowIndex = 0
                }
            }
            self.refreshThumbnailsForSelectedApp()
            self.reloadExtensionForSelection()
        }
    }

    private func stabilizePinnedOrder(fresh: [AppGroup], existing: [AppGroup]) -> [AppGroup] {
        HopgridApplication.extensions?.orderWhilePinned(fresh: fresh, existing: existing) ?? fresh
    }

    private func scheduleBackgroundPrewarm(delay: TimeInterval) {
        prewarmTask?.cancel()
        prewarmTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.isVisible else { return }
            let sorted = self.discovery.fetchAppGroups(excludedBundleIDs: AppSettings.shared.excludedAppBundleIDSet)
            guard !sorted.isEmpty, !self.isVisible else { return }
            let merged = self.carryOverCachedData(into: sorted, from: self.appGroups)

            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.appGroups = merged
                self.selectedAppIndex = 0
                self.selectedWindowIndex = 0
                self.focusLevel = .app
            }
        }
    }

    private func carryOverCachedData(into newGroups: [AppGroup], from oldGroups: [AppGroup]) -> [AppGroup] {
        var existingThumbnails: [CGWindowID: CGImage] = [:]

        for group in oldGroups {
            for win in group.windows {
                if let thumb = win.thumbnail, win.windowID != 0 {
                    existingThumbnails[win.windowID] = thumb
                }
            }
        }

        guard !existingThumbnails.isEmpty else { return newGroups }

        var result = newGroups
        for gIdx in result.indices {
            for wIdx in result[gIdx].windows.indices {
                let win = result[gIdx].windows[wIdx]
                if let thumb = existingThumbnails[win.windowID] {
                    result[gIdx].windows[wIdx].thumbnail = thumb
                }
            }
        }
        return result
    }

    // MARK: - Thumbnails

    private func refreshThumbnails(prioritizingSelectedApp: Bool) {
        thumbnailTask?.cancel()
        let currentGroups = appGroups
        let activeIdx = selectedAppIndex

        thumbnailTask = Task { [weak self] in
            guard let self else { return }

            var cachedMap: [CGWindowID: CGImage] = [:]
            for group in currentGroups {
                for win in group.windows where win.windowID != 0 {
                    if let img = await self.thumbnailEngine.cachedThumbnail(for: win.windowID) {
                        cachedMap[win.windowID] = img
                    }
                }
            }
            if !Task.isCancelled, !cachedMap.isEmpty {
                self.applyThumbnails(cachedMap)
            }

            guard PermissionManager.isScreenRecordingGranted else { return }

            if prioritizingSelectedApp, currentGroups.indices.contains(activeIdx) {
                let activeIDs = currentGroups[activeIdx].windows
                    .filter { !$0.isMinimized }
                    .map(\.windowID)
                let activeCaptured = await self.thumbnailEngine.captureThumbnails(for: activeIDs)
                if !Task.isCancelled, !activeCaptured.isEmpty {
                    self.applyThumbnails(activeCaptured)
                }
            }

            var otherIDs: [CGWindowID] = []
            for (idx, group) in currentGroups.enumerated() where idx != activeIdx {
                otherIDs.append(contentsOf: group.windows.filter { !$0.isMinimized }.map(\.windowID))
            }
            if !otherIDs.isEmpty, !Task.isCancelled {
                let othersCaptured = await self.thumbnailEngine.captureThumbnails(for: otherIDs)
                if !Task.isCancelled, !othersCaptured.isEmpty {
                    self.applyThumbnails(othersCaptured)
                }
            }

            let allValidIDs = Set(currentGroups.flatMap { $0.windows.map(\.windowID) })
            await self.thumbnailEngine.pruneCache(keeping: allValidIDs)
        }
    }

    private func refreshThumbnailsForSelectedApp() {
        guard PermissionManager.isScreenRecordingGranted else { return }
        guard let app = selectedApp else { return }
        let ids = app.windows.filter { !$0.isMinimized }.map(\.windowID)
        guard !ids.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let captured = await self.thumbnailEngine.captureThumbnails(for: ids)
            if !captured.isEmpty, self.isVisible {
                self.applyThumbnails(captured)
            }
        }
    }

    private func applyThumbnails(_ thumbnails: [CGWindowID: CGImage]) {
        guard !thumbnails.isEmpty else { return }
        var updated = appGroups
        var changed = false
        for gIdx in updated.indices {
            for wIdx in updated[gIdx].windows.indices {
                let wid = updated[gIdx].windows[wIdx].windowID
                if let img = thumbnails[wid] {
                    updated[gIdx].windows[wIdx].thumbnail = img
                    changed = true
                }
            }
        }
        if changed {
            appGroups = updated
        }
    }

    // MARK: - Window Actions

    private func closeSelectedWindow() {
        guard let window = selectedWindow else { return }
        suppressNextReleaseCommit = true
        discovery.close(window: window)
        refreshAfterMutation()
    }

    private func minimizeSelectedWindow() {
        guard let app = selectedApp, let window = selectedWindow else { return }
        suppressNextReleaseCommit = true

        let targetMinimized = !window.isMinimized
        if targetMinimized {
            guard discovery.minimize(window: window) else { return }
        } else {
            discovery.unminimize(app: app, window: window)
        }

        // Immediately update minimized badge while preserving crisp thumbnail
        if appGroups.indices.contains(selectedAppIndex),
           appGroups[selectedAppIndex].windows.indices.contains(selectedWindowIndex) {
            var updated = appGroups
            let old = updated[selectedAppIndex].windows[selectedWindowIndex]
            updated[selectedAppIndex].windows[selectedWindowIndex] = WindowItem(
                id: old.id,
                windowID: old.windowID,
                ownerPID: old.ownerPID,
                title: old.title,
                axElement: old.axElement,
                isMinimized: targetMinimized,
                isFullscreen: old.isFullscreen,
                frame: old.frame,
                thumbnail: old.thumbnail
            )
            withAnimation(.easeOut(duration: 0.16)) {
                appGroups = updated
            }
        }

        if !targetMinimized {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, self.isVisible else { return }
                self.refreshThumbnailsForSelectedApp()
            }
        }
    }

    private func quitSelectedApp() {
        guard let app = selectedApp, app.pid != getpid() else { return }
        let targetPID = app.pid
        suppressNextReleaseCommit = true
        discovery.quit(app: app)
        refreshAfterMutation()
        // Some apps take slightly longer to terminate gracefully; follow up once if still listed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.isVisible else { return }
            if self.appGroups.contains(where: { $0.pid == targetPID }) {
                self.refreshAfterMutation()
            }
        }
    }

    func handleExcludedAppsChanged() {
        if isVisible {
            let fresh = discovery.fetchAppGroups(excludedBundleIDs: AppSettings.shared.excludedAppBundleIDSet)
            if fresh.isEmpty {
                hide()
                return
            }
            let merged = carryOverCachedData(into: fresh, from: appGroups)
            let resolved = isPinned ? stabilizePinnedOrder(fresh: merged, existing: appGroups) : merged
            appGroups = resolved
            selectedAppIndex = min(selectedAppIndex, resolved.count - 1)
            let winCount = resolved[selectedAppIndex].windows.count
            selectedWindowIndex = min(selectedWindowIndex, max(0, winCount - 1))
            reloadExtensionForSelection()
            refreshThumbnails(prioritizingSelectedApp: true)
        } else {
            scheduleBackgroundPrewarm(delay: 0.05)
        }
    }

    private func refreshAfterMutation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.isVisible else { return }
            let groups = self.discovery.fetchAppGroups(excludedBundleIDs: AppSettings.shared.excludedAppBundleIDSet)
            if groups.isEmpty {
                self.hide()
                return
            }
            let merged = self.carryOverCachedData(into: groups, from: self.appGroups)
            let resolved = self.isPinned ? self.stabilizePinnedOrder(fresh: merged, existing: self.appGroups) : merged
            self.appGroups = resolved
            self.selectedAppIndex = min(self.selectedAppIndex, resolved.count - 1)
            let winCount = resolved[self.selectedAppIndex].windows.count
            self.selectedWindowIndex = min(self.selectedWindowIndex, max(0, winCount - 1))
            self.refreshThumbnails(prioritizingSelectedApp: true)
            self.reloadExtensionForSelection()
        }
    }
}
