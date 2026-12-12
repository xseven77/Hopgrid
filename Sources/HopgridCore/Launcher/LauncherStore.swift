import AppKit
import Foundation
import SwiftUI

@MainActor
final class LauncherStore: ObservableObject {
    @Published var query: String = "" {
        didSet {
            if query != oldValue {
                refreshResults()
            }
        }
    }
    @Published var selectedCategory: LauncherCategory = .all {
        didSet {
            if selectedCategory != oldValue {
                refreshResults()
            }
        }
    }
    @Published var results: [LauncherResultItem] = []
    @Published var recentApps: [LauncherResultItem] = []
    @Published var selectedIndex: Int = -1
    @Published var isVisible: Bool = false
    @Published var isIndexing: Bool = false
    @Published var indexedAppCount: Int = 0
    @Published var indexedFileCount: Int = 0
    @Published var toastMessage: String?

    let indexer = FileSearchIndexer()

    /// Latest extension-provided results, keyed by item id, used for activation and copying.
    private var externalItems: [String: HopgridExtensionResult] = [:]

    /// Optional provider for running apps (supplied by SwitcherStore)
    var recentRunningAppsProvider: (() -> [LauncherResultItem])?
    var onOpenHopgridCommand: ((String) -> Void)?

    var onVisibilityChanged: ((Bool) -> Void)?
    var onExpandedStateChanged: ((Bool) -> Void)?
    var onToggleQuickLook: ((URL) -> Void)?
    var onCloseQuickLook: (() -> Void)?

    private var toastWorkItem: DispatchWorkItem?
    private var mouseLocationAtKeyboardSelection: NSPoint?
    var availableCategories: [LauncherCategory] {
        var result = LauncherCategory.builtIn.filter { category in
            category.id != LauncherCategory.files.id || AppSettings.shared.launcherFileSearchEnabled
        }
        var seen = Set(result.map(\.id))
        for category in HopgridApplication.extensions?.launcherExtensionCategories ?? [] where seen.insert(category.id).inserted {
            result.append(LauncherCategory(id: category.id, title: category.title))
        }
        return result
    }

    var isExpanded: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var selectedItem: LauncherResultItem? {
        let list = isExpanded ? results : recentApps
        guard list.indices.contains(selectedIndex) else { return nil }
        return list[selectedIndex]
    }

    init() {
        indexer.onIndexUpdated = { [weak self] appCount, fileCount, indexing in
            guard let self else { return }
            self.indexedAppCount = appCount
            self.indexedFileCount = fileCount
            self.isIndexing = indexing
            self.recentApps = self.buildQuickLaunchItems(limit: 5)
            if self.isVisible {
                self.refreshResults()
            }
        }
        reloadIndexerConfiguration()
    }

    func reloadIndexerConfiguration() {
        let settings = AppSettings.shared
        indexer.configure(
            folders: settings.launcherIndexedFolders,
            includeFiles: settings.launcherFileSearchEnabled
        )
        if !availableCategories.contains(selectedCategory) {
            selectedCategory = .all
        }
    }

    func rebuildIndex() {
        indexer.rebuildNow()
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            open()
        }
    }

    func open() {
        mouseLocationAtKeyboardSelection = nil
        query = ""
        selectedCategory = .all
        selectedIndex = -1
        recentApps = buildQuickLaunchItems(limit: 5)
        results = []
        isVisible = true
        onVisibilityChanged?(true)
        onExpandedStateChanged?(false)
        HopgridApplication.extensions?.refreshLauncherExtensionData { [weak self] in
            guard let self, self.isVisible else { return }
            self.refreshResults()
        }
    }

    private func buildQuickLaunchItems(limit: Int) -> [LauncherResultItem] {
        var result: [LauncherResultItem] = []
        var seenIDs = Set<String>()

        func appendUnique(_ items: [LauncherResultItem]) {
            for item in items {
                guard result.count < limit else { return }
                if seenIDs.insert(item.id).inserted {
                    result.append(item)
                }
            }
        }

        externalItems.removeAll()
        let quickItems = HopgridApplication.extensions?.launcherQuickItems ?? []
        appendUnique(quickItems.map { hit in
            externalItems[hit.id] = hit
            return LauncherResultItem(id: "ext::\(hit.id)", title: hit.title,
                subtitle: hit.subtitle ?? "", badge: hit.badge ?? "", shortcutHint: hit.shortcutHint,
                icon: hit.icon ?? NSImage(), kind: .external(id: hit.id), score: hit.score)
        })
        // 2. Frequently launched apps from Hopgrid Launcher history
        appendUnique(indexer.frequentlyUsedApps(limit: limit))
        // 3. Real-time MRU running apps already tracked by Hopgrid
        if let runningMRU = recentRunningAppsProvider?() {
            appendUnique(runningMRU)
        }
        // 4. Final fallback if fewer than `limit` apps exist
        if result.count < limit {
            appendUnique(indexer.topRecentApps(limit: limit))
        }
        return result
    }

    func hide() {
        onCloseQuickLook?()
        guard isVisible else { return }
        isVisible = false
        onVisibilityChanged?(false)
    }

    func moveSelection(delta: Int) {
        let count = isExpanded ? results.count : recentApps.count
        guard count > 0 else { return }
        mouseLocationAtKeyboardSelection = NSEvent.mouseLocation
        if selectedIndex < 0 {
            selectedIndex = delta > 0 ? 0 : (count - 1)
        } else {
            selectedIndex = (selectedIndex + delta + count) % count
        }
    }

    func selectFromPointer(at index: Int) {
        let location = NSEvent.mouseLocation
        if let previous = mouseLocationAtKeyboardSelection, previous == location { return }
        mouseLocationAtKeyboardSelection = nil
        let count = isExpanded ? results.count : recentApps.count
        guard (0..<count).contains(index) else { return }
        selectedIndex = index
    }

    func cycleCategory() {
        stepCategory(delta: 1)
    }

    func stepCategory(delta: Int) {
        let all = availableCategories
        guard let idx = all.firstIndex(of: selectedCategory) else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
            selectedCategory = all[(idx + delta + all.count) % all.count]
        }
    }

    func refreshResults() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            recentApps = buildQuickLaunchItems(limit: 5)
            results = []
            selectedIndex = -1
            onExpandedStateChanged?(false)
            return
        }

        var combined: [LauncherResultItem] = []

        // 1.5 Built-in Hopgrid Commands (Settings / App Store)
        if selectedCategory == .all || selectedCategory == .apps {
            combined.append(contentsOf: searchBuiltInCommands(query: trimmed))
        }

        // 2. Installed Apps & Local Files (sub-millisecond bitmask + Pinyin index)
        if selectedCategory == .all || selectedCategory == .apps || selectedCategory == .files {
            let localHits = indexer.search(query: trimmed, category: selectedCategory, limit: 24)
            combined.append(contentsOf: localHits)
        }

        // 3. Extension-provided results
        externalItems.removeAll()
        if let extensions = HopgridApplication.extensions {
            let builtInIDs = Set(LauncherCategory.builtIn.map(\.id))
            let isExtensionCategory = !builtInIDs.contains(selectedCategory.id)
            if selectedCategory == .all || isExtensionCategory {
                let categoryID = isExtensionCategory ? selectedCategory.id : nil
                let hits = extensions.searchLauncherExtension(query: trimmed, categoryID: categoryID)
                for hit in hits {
                    externalItems[hit.id] = hit
                    let icon = hit.icon ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
                        ?? NSImage()
                    combined.append(
                        LauncherResultItem(
                            id: "ext::\(hit.id)",
                            title: hit.title,
                            subtitle: hit.subtitle ?? "",
                            badge: hit.badge ?? "",
                            shortcutHint: hit.shortcutHint,
                            icon: icon,
                            kind: .external(id: hit.id),
                            score: hit.score
                        )
                    )
                }
            }
        }

        combined.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.count < rhs.title.count
        }

        let limited = Array(combined.prefix(24))
        results = limited
        if limited.isEmpty {
            selectedIndex = -1
        } else if selectedIndex < 0 || selectedIndex >= limited.count {
            selectedIndex = 0
        }
        onExpandedStateChanged?(true)
    }

    func openItem(_ item: LauncherResultItem) {
        hide()
        switch item.kind {
        case .hopgridCommand(let commandID):
            onOpenHopgridCommand?(commandID)

        case .application(let path):
            indexer.recordLaunch(for: path)
            let url = URL(fileURLWithPath: path)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }

        case .file(let path, _):
            indexer.recordLaunch(for: path)
            NSWorkspace.shared.open(URL(fileURLWithPath: path))

        case .external(let id):
            if let external = externalItems[id] {
                _ = HopgridApplication.extensions?.activateLauncherExtensionResult(external)
            }
        }
    }

    func openSelected() {
        guard let item = selectedItem else { return }
        openItem(item)
    }

    func revealSelectedInFinder() {
        guard let url = selectedItem?.fileURL else { return }
        hide()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copySelectedPath() {
        guard let item = selectedItem else { return }
        let textToCopy: String? = {
            switch item.kind {
            case .application(let path), .file(let path, _):
                return path
            case .external(let id):
                return externalItems[id]?.copyText ?? item.title
            case .hopgridCommand:
                return item.title
            }
        }()
        guard let textToCopy else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textToCopy, forType: .string)
        showToast(HopgridStrings.text("Path copied"))
    }

    func toggleQuickLookSelected() {
        guard let url = selectedItem?.previewableFileURL else { return }
        onToggleQuickLook?(url)
    }

    private func showToast(_ message: String) {
        toastWorkItem?.cancel()
        toastMessage = message
        let work = DispatchWorkItem { [weak self] in
            self?.toastMessage = nil
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func searchBuiltInCommands(query rawQuery: String) -> [LauncherResultItem] {
        let q = rawQuery.lowercased()
        let qMask = PinyinTable.queryMask(for: q)
        let appIcon = NSApp.applicationIconImage ?? NSWorkspace.shared.icon(forFile: "/Applications")

        let commands: [(id: String, title: String, subtitle: String, alias: String, shortcut: String?)] = [
            (
                id: "settings",
                title: HopgridStrings.text("Hopgrid Settings"),
                subtitle: HopgridStrings.text("Open Hopgrid preferences, shortcuts, and permissions"),
                alias: "设置 sz shezhi settings preferences config hopgrid",
                shortcut: "⌥ + ,"
            ),
            (
                id: "store",
                title: HopgridStrings.text("Hopgrid App Store"),
                subtitle: HopgridStrings.text("Open the App Store."),
                alias: "应用商店 商店 yysd sd store hopgrid",
                shortcut: nil
            )
        ]

        var hits: [LauncherResultItem] = []
        for cmd in commands {
            let keys = PinyinTable.shared.extractSearchKeys(for: cmd.title, extraAlias: cmd.alias)
            if qMask != 0 && (keys.mask & qMask) != qMask { continue }
            var score = 0
            if !keys.initials.isEmpty && keys.initials.hasPrefix(q) {
                score = 112
            } else if keys.searchable.hasPrefix(q) {
                score = 115
            } else if keys.searchable.contains(" " + q) {
                score = 108
            } else if keys.searchable.contains(q) {
                score = 92
            }
            guard score > 0 else { continue }

            hits.append(
                LauncherResultItem(
                    id: "cmd::\(cmd.id)",
                    title: cmd.title,
                    subtitle: cmd.subtitle,
                    badge: "Hopgrid",
                    shortcutHint: cmd.shortcut,
                    icon: appIcon,
                    kind: .hopgridCommand(id: cmd.id),
                    score: score + 25
                )
            )
        }
        return hits
    }

}
