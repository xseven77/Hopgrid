import AppKit
import CoreServices
import Darwin
import Foundation

struct LauncherCategory: Equatable, Identifiable {
    let id: String
    let title: String

    static let all = LauncherCategory(id: "all", title: "All")
    static let apps = LauncherCategory(id: "apps", title: "Apps")
    static let files = LauncherCategory(id: "files", title: "Local files")

    static let builtIn: [LauncherCategory] = [.all, .apps, .files]
}

public enum LauncherItemKind: Equatable {
    case hopgridCommand(id: String)
    case application(path: String)
    case file(path: String, isDirectory: Bool)
    case external(id: String)
}

public struct LauncherResultItem: Identifiable {
    public let id: String
    let title: String
    let subtitle: String
    let badge: String
    let shortcutHint: String?
    let icon: NSImage
    let kind: LauncherItemKind
    let score: Int

    public init(id: String, title: String, subtitle: String, badge: String, shortcutHint: String?,
                icon: NSImage, kind: LauncherItemKind, score: Int) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.shortcutHint = shortcutHint
        self.icon = icon
        self.kind = kind
        self.score = score
    }

    var fileURL: URL? {
        switch kind {
        case .application(let path):
            return URL(fileURLWithPath: path)
        case .file(let path, _):
            return URL(fileURLWithPath: path)
        case .hopgridCommand, .external:
            return nil
        }
    }

    var previewableFileURL: URL? {
        if case .file(let path, let isDirectory) = kind, !isDirectory {
            return URL(fileURLWithPath: path)
        }
        return nil
    }
}

/// High-performance local App + File search indexer built on BSD fts_open,
/// macOS FSEvents incremental monitoring, 61 KB O(1) Hanzi Pinyin table, and 64-bit bitmask prefiltering.
final class FileSearchIndexer: @unchecked Sendable {
    struct IndexedEntry {
        let title: String
        let path: String
        let displaySubtitle: String
        let searchable: String
        let initials: String
        let mask: UInt64
        let isApp: Bool
        let isDirectory: Bool
    }

    private let indexQueue = DispatchQueue(label: "com.hopgrid.launcher.indexer", qos: .userInitiated)
    private let lock = NSLock()

    private var appEntries: [IndexedEntry] = []
    private var fileEntries: [IndexedEntry] = []
    private var usageCounts: [String: Int] = [:]
    private var fsEventStream: FSEventStreamRef?
    private var watchedFolders: [String] = []
    private var includeFiles: Bool = true
    private var pendingReindexWork: DispatchWorkItem?

    var onIndexUpdated: ((_ appCount: Int, _ fileCount: Int, _ isIndexing: Bool) -> Void)?

    private static let usageDefaultsKey = "launcherUsageCounts"

    private static let appSearchRoots: [String] = [
        "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Cryptexes/App/System/Applications",
        NSHomeDirectory() + "/Applications"
    ]

    private static let skipDirectoryNames: Set<String> = [
        ".git", "node_modules", ".build", ".swiftpm", "Pods",
        "DerivedData", "Caches", ".Trash", "build", "dist",
        "__pycache__", ".venv", "venv", ".next", ".nuxt", "target"
    ]

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: Self.usageDefaultsKey) as? [String: Int] {
            self.usageCounts = saved
        }
    }

    deinit {
        stopFSEvents()
    }

    func configure(folders: [String], includeFiles: Bool) {
        let normalizedFolders = folders
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
        self.watchedFolders = normalizedFolders
        self.includeFiles = includeFiles

        rebuildIndex(folders: normalizedFolders, includeFiles: includeFiles)
        restartFSEvents(folders: includeFiles ? normalizedFolders : [])
    }

    func rebuildNow() {
        rebuildIndex(folders: watchedFolders, includeFiles: includeFiles)
    }

    func recordLaunch(for path: String) {
        lock.lock()
        let next = (usageCounts[path] ?? 0) + 1
        usageCounts[path] = next
        let snapshot = usageCounts
        lock.unlock()
        UserDefaults.standard.set(snapshot, forKey: Self.usageDefaultsKey)
    }

    func frequentlyUsedApps(limit: Int = 5) -> [LauncherResultItem] {
        lock.lock()
        let apps = appEntries
        let counts = usageCounts
        lock.unlock()

        return apps
            .filter { (counts[$0.path] ?? 0) > 0 }
            .sorted { (counts[$0.path] ?? 0) > (counts[$1.path] ?? 0) }
            .prefix(limit)
            .map { entry in
                makeResultItem(from: entry, score: 100 + (counts[entry.path] ?? 0))
            }
    }

    func topRecentApps(limit: Int = 6) -> [LauncherResultItem] {
        lock.lock()
        let apps = appEntries
        let counts = usageCounts
        lock.unlock()

        let sorted = apps.sorted { lhs, rhs in
            let lc = counts[lhs.path] ?? 0
            let rc = counts[rhs.path] ?? 0
            if lc != rc { return lc > rc }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        return sorted.prefix(limit).map { entry in
            makeResultItem(from: entry, score: 100 + (counts[entry.path] ?? 0))
        }
    }

    func search(query rawQuery: String, category: LauncherCategory, limit: Int = 24) -> [LauncherResultItem] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let qMask = PinyinTable.queryMask(for: q)

        lock.lock()
        let apps = appEntries
        let files = includeFiles ? fileEntries : []
        let counts = usageCounts
        lock.unlock()

        var scored: [(IndexedEntry, Int)] = []
        scored.reserveCapacity(64)

        if category.id == LauncherCategory.all.id || category.id == LauncherCategory.apps.id {
            scan(entries: apps, query: q, queryMask: qMask, usageCounts: counts, baseBoost: 30, into: &scored)
        }
        if category.id == LauncherCategory.all.id || category.id == LauncherCategory.files.id {
            scan(entries: files, query: q, queryMask: qMask, usageCounts: counts, baseBoost: 0, into: &scored)
        }

        scored.sort { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.title.count < rhs.0.title.count
        }

        return scored.prefix(limit).map { entry, score in
            makeResultItem(from: entry, score: score)
        }
    }

    // MARK: - Private Fast Scan & Ranking

    private func scan(
        entries: [IndexedEntry],
        query q: String,
        queryMask qMask: UInt64,
        usageCounts: [String: Int],
        baseBoost: Int,
        into scored: inout [(IndexedEntry, Int)]
    ) {
        let count = entries.count
        for i in 0..<count {
            let entry = entries[i]
            // 1-cycle 64-bit character+pinyin bloom prefilter
            if qMask != 0 && (entry.mask & qMask) != qMask {
                continue
            }

            var score = 0
            if !entry.initials.isEmpty {
                if entry.initials == q {
                    score = 105
                } else if entry.initials.hasPrefix(q) {
                    score = 92
                } else if entry.initials.contains(q) {
                    score = 68
                }
            }

            if score < 100 {
                if entry.searchable.hasPrefix(q) {
                    score = max(score, 96)
                } else if entry.searchable.contains(" " + q) {
                    score = max(score, 88)
                } else if entry.searchable.contains(q) {
                    score = max(score, 72)
                }
            }

            guard score > 0 else { continue }
            let freqBoost = min((usageCounts[entry.path] ?? 0) * 4, 24)
            scored.append((entry, score + baseBoost + freqBoost))
        }
    }

    private func makeResultItem(from entry: IndexedEntry, score: Int) -> LauncherResultItem {
        let icon = NSWorkspace.shared.icon(forFile: entry.path)
        if entry.isApp {
            return LauncherResultItem(
                id: "app::\(entry.path)",
                title: entry.title,
                subtitle: entry.displaySubtitle,
                badge: HopgridStrings.text("Applications"),
                shortcutHint: nil,
                icon: icon,
                kind: .application(path: entry.path),
                score: score
            )
        } else {
            return LauncherResultItem(
                id: "file::\(entry.path)",
                title: entry.title,
                subtitle: entry.displaySubtitle,
                badge: entry.isDirectory ? HopgridStrings.text("Folder") : HopgridStrings.text("File"),
                shortcutHint: nil,
                icon: icon,
                kind: .file(path: entry.path, isDirectory: entry.isDirectory),
                score: score
            )
        }
    }

    // MARK: - Background Crawling (BSD fts_open)

    private func rebuildIndex(folders: [String], includeFiles: Bool) {
        notifyUpdate(isIndexing: true)
        indexQueue.async { [weak self] in
            guard let self else { return }
            PinyinTable.shared.ensureLoaded()

            let crawledApps = Self.crawlApplications()
            let crawledFiles = includeFiles ? Self.crawlFiles(roots: folders, maxEntries: 150_000) : []

            self.lock.lock()
            self.appEntries = crawledApps
            self.fileEntries = crawledFiles
            self.lock.unlock()

            self.notifyUpdate(isIndexing: false)
        }
    }

    private func notifyUpdate(isIndexing: Bool) {
        lock.lock()
        let aCount = appEntries.count
        let fCount = fileEntries.count
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onIndexUpdated?(aCount, fCount, isIndexing)
        }
    }

    private static func crawlApplications() -> [IndexedEntry] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var results: [IndexedEntry] = []
        var seenPaths = Set<String>()

        for root in appSearchRoots {
            guard fm.fileExists(atPath: root) else { continue }
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }

            for item in items {
                let fullPath = (root as NSString).appendingPathComponent(item)
                if item.hasSuffix(".app") {
                    appendApp(at: fullPath, filename: item, fm: fm, home: home, seen: &seenPaths, into: &results)
                } else {
                    // Also check 1-level subfolders inside /Applications (e.g. /Applications/Utilities)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue,
                       let subItems = try? fm.contentsOfDirectory(atPath: fullPath) {
                        for sub in subItems where sub.hasSuffix(".app") {
                            let subPath = (fullPath as NSString).appendingPathComponent(sub)
                            appendApp(at: subPath, filename: sub, fm: fm, home: home, seen: &seenPaths, into: &results)
                        }
                    }
                }
            }
        }
        return results
    }

    private static func appendApp(
        at fullPath: String,
        filename: String,
        fm: FileManager,
        home: String,
        seen: inout Set<String>,
        into results: inout [IndexedEntry]
    ) {
        let standardized = (fullPath as NSString).standardizingPath
        guard seen.insert(standardized).inserted else { return }

        let rawStem = String(filename.dropLast(4))
        let fmDisplay = fm.displayName(atPath: standardized).replacingOccurrences(of: ".app", with: "")

        // Read macOS Spotlight localized display name + alternate names (e.g. "微信" + ["WeChat", "iCal"])
        var mdDisplayName: String?
        var alternateNames: [String] = []
        let url = URL(fileURLWithPath: standardized)
        if let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) {
            if let name = MDItemCopyAttribute(mdItem, kMDItemDisplayName) as? String, !name.isEmpty {
                mdDisplayName = name.replacingOccurrences(of: ".app", with: "")
            }
            if let alts = MDItemCopyAttribute(mdItem, "kMDItemAlternateNames" as CFString) as? [String] {
                alternateNames = alts.map { $0.replacingOccurrences(of: ".app", with: "") }
            }
        }

        // Also check zh-Hans/zh_CN InfoPlist.strings as fallback if MDItem wasn't populated
        var zhDisplayName: String?
        if mdDisplayName == nil {
            for lproj in ["zh-Hans.lproj", "zh_CN.lproj"] {
                let stringsPath = (standardized as NSString).appendingPathComponent("Contents/Resources/\(lproj)/InfoPlist.strings")
                if let dict = NSDictionary(contentsOfFile: stringsPath) {
                    if let name = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String), !name.isEmpty {
                        zhDisplayName = name
                        break
                    }
                }
            }
        }

        let displayTitle = mdDisplayName ?? zhDisplayName ?? (fmDisplay.isEmpty ? rawStem : fmDisplay)
        var aliasSet: [String] = [rawStem, fmDisplay]
        if let zhDisplayName { aliasSet.append(zhDisplayName) }
        aliasSet.append(contentsOf: alternateNames)
        let extraAlias = Array(Set(aliasSet.filter { !$0.isEmpty })).joined(separator: " ")

        let keys = PinyinTable.shared.extractSearchKeys(for: displayTitle, extraAlias: extraAlias)
        let parent = (standardized as NSString).deletingLastPathComponent.replacingOccurrences(of: home, with: "~")

        results.append(
            IndexedEntry(
                title: displayTitle,
                path: standardized,
                displaySubtitle: parent,
                searchable: keys.searchable,
                initials: keys.initials,
                mask: keys.mask,
                isApp: true,
                isDirectory: false
            )
        )
    }

    private static func crawlFiles(roots: [String], maxEntries: Int) -> [IndexedEntry] {
        guard !roots.isEmpty else { return [] }
        let home = NSHomeDirectory()
        var results: [IndexedEntry] = []
        results.reserveCapacity(16_384)

        var cStrings: [UnsafeMutablePointer<CChar>?] = roots.map { strdup($0) }
        cStrings.append(nil)
        defer {
            for ptr in cStrings {
                if let ptr { free(ptr) }
            }
        }

        guard let fts = cStrings.withUnsafeMutableBufferPointer({ buf in
            fts_open(buf.baseAddress, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT, nil)
        }) else {
            return results
        }
        defer { fts_close(fts) }

        while let entPtr = fts_read(fts) {
            let info = Int32(entPtr.pointee.fts_info)
            guard info == FTS_D || info == FTS_F || info == FTS_SL else { continue }

            let name = withUnsafePointer(to: &entPtr.pointee.fts_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entPtr.pointee.fts_namelen) + 1) {
                    String(cString: $0)
                }
            }

            if name.hasPrefix(".") {
                if info == FTS_D && entPtr.pointee.fts_level > 0 {
                    fts_set(fts, entPtr, FTS_SKIP)
                }
                continue
            }

            if info == FTS_D {
                if skipDirectoryNames.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") || name.hasSuffix(".framework") {
                    if entPtr.pointee.fts_level > 0 {
                        fts_set(fts, entPtr, FTS_SKIP)
                    }
                    if name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                        // Still index the project bundle itself, just don't crawl inside
                    } else {
                        continue
                    }
                }
            }

            guard entPtr.pointee.fts_level > 0 else { continue }
            let path = String(cString: entPtr.pointee.fts_path)
            let parent = (path as NSString).deletingLastPathComponent.replacingOccurrences(of: home, with: "~")
            let keys = PinyinTable.shared.extractSearchKeys(for: name)

            results.append(
                IndexedEntry(
                    title: name,
                    path: path,
                    displaySubtitle: parent,
                    searchable: keys.searchable,
                    initials: keys.initials,
                    mask: keys.mask,
                    isApp: false,
                    isDirectory: (info == FTS_D)
                )
            )
            if results.count >= maxEntries {
                break
            }
        }

        return results
    }

    // MARK: - FSEvents Incremental Watcher

    private func restartFSEvents(folders: [String]) {
        stopFSEvents()
        var watchPaths = ["/Applications", NSHomeDirectory() + "/Applications"]
            .filter { FileManager.default.fileExists(atPath: $0) }
        watchPaths.append(contentsOf: folders)
        guard !watchPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientInfo, _, _, _, _ in
            guard let clientInfo else { return }
            let indexer = Unmanaged<FileSearchIndexer>.fromOpaque(clientInfo).takeUnretainedValue()
            indexer.scheduleDebouncedReindex()
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            watchPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.2,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(stream, indexQueue)
        FSEventStreamStart(stream)
        self.fsEventStream = stream
    }

    private func stopFSEvents() {
        if let stream = fsEventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            fsEventStream = nil
        }
    }

    private func scheduleDebouncedReindex() {
        pendingReindexWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.rebuildIndex(folders: self.watchedFolders, includeFiles: self.includeFiles)
        }
        pendingReindexWork = work
        indexQueue.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}
