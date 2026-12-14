import AppKit
import Foundation
import ServiceManagement
import SwiftUI

enum PanelPosition: String, CaseIterable, Identifiable {
    case top
    case center
    case bottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .top: return HopgridStrings.text("Top")
        case .center: return HopgridStrings.text("Center")
        case .bottom: return HopgridStrings.text("Bottom")
        }
    }

    var symbolName: String {
        switch self {
        case .top: return "rectangle.topthird.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .bottom: return "rectangle.bottomthird.inset.filled"
        }
    }
}

enum LauncherPosition: String, CaseIterable, Identifiable {
    case top
    case upperMiddle
    case center
    case lowerMiddle
    case bottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .top: return HopgridStrings.text("Top")
        case .upperMiddle: return HopgridStrings.text("Upper middle")
        case .center: return HopgridStrings.text("Center")
        case .lowerMiddle: return HopgridStrings.text("Lower middle")
        case .bottom: return HopgridStrings.text("Bottom")
        }
    }

    var shortLabel: String {
        if HopgridStrings.isChinese {
            return label
        }
        switch self {
        case .top: return "T"
        case .upperMiddle: return "UM"
        case .center: return "C"
        case .lowerMiddle: return "LM"
        case .bottom: return "B"
        }
    }

    var isBottomUpLayout: Bool {
        self == .lowerMiddle || self == .bottom
    }
}

public enum WindowStyle: String, CaseIterable, Identifiable {
    case liquidGlass
    case frosted

    public var id: String { rawValue }

    var label: String {
        switch self {
        case .liquidGlass: return HopgridStrings.text("Liquid Glass")
        case .frosted: return HopgridStrings.text("Frosted glass")
        }
    }

    var symbolName: String {
        switch self {
        case .liquidGlass: return "drop.halffull"
        case .frosted: return "square.on.square"
        }
    }
}

enum StatusBarIconStyle: String, CaseIterable, Identifiable {
    case filled
    case outline

    public var id: String { rawValue }

    var label: String {
        switch self {
        case .filled: return HopgridStrings.text("Solid")
        case .outline: return HopgridStrings.text("Outline")
        }
    }

    func makeImage(pointSize: CGFloat = 18) -> NSImage {
        let scale = pointSize / 18.0
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.scaleBy(x: scale, y: scale)
            // Slightly scale down within the 18pt canvas to match native macOS menu bar icon optical weight
            ctx.translateBy(x: 9.0, y: 9.0)
            ctx.scaleBy(x: 0.95, y: 0.95)
            ctx.translateBy(x: -9.0, y: -9.0)

            // Clean 2-Layer Window + App Dock silhouette (1:1 match with main AppIcon)
            let windowRect = CGRect(x: 2.0, y: 8.6, width: 14.0, height: 7.4)
            let dockRect = CGRect(x: 1.2, y: 1.8, width: 15.6, height: 5.4)
            let windowPath = CGPath(roundedRect: windowRect, cornerWidth: 2.0, cornerHeight: 2.0, transform: nil)
            let dockPath = CGPath(roundedRect: dockRect, cornerWidth: 2.1, cornerHeight: 2.1, transform: nil)

            let tiles: [(x: CGFloat, y: CGFloat, s: CGFloat)] = [
                (x: 3.35, y: 3.3, s: 2.4),
                (x: 7.55, y: 3.05, s: 2.9),
                (x: 12.25, y: 3.3, s: 2.4)
            ]

            switch self {
            case .filled:
                // Top Window Card (solid full-opacity template with 3 punched-out traffic light dots)
                ctx.addPath(windowPath)
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillPath()

                ctx.saveGState()
                ctx.setBlendMode(.destinationOut)
                for idx in 0..<3 {
                    let dot = CGRect(x: 3.7 + CGFloat(idx) * 1.65, y: 13.65, width: 1.05, height: 1.05)
                    ctx.fillEllipse(in: dot)
                }
                ctx.restoreGState()

                // Bottom App Dock Pill (solid with 3 punched-out app tiles)
                ctx.addPath(dockPath)
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillPath()

                ctx.saveGState()
                ctx.setBlendMode(.destinationOut)
                for t in tiles {
                    let r = CGRect(x: t.x, y: t.y, width: t.s, height: t.s)
                    let p = CGPath(roundedRect: r, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil)
                    ctx.addPath(p)
                    ctx.fillPath()
                }
                ctx.restoreGState()

            case .outline:
                let strokeW: CGFloat = 1.35

                // Top Window Card outline + 3 solid traffic light dots
                ctx.addPath(windowPath)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.setLineWidth(strokeW)
                ctx.strokePath()

                for idx in 0..<3 {
                    let dot = CGRect(x: 4.0 + CGFloat(idx) * 1.55, y: 13.45, width: 0.95, height: 0.95)
                    ctx.setFillColor(NSColor.black.cgColor)
                    ctx.fillEllipse(in: dot)
                }

                // Bottom App Dock Pill outline + 3 solid app tiles
                ctx.addPath(dockPath)
                ctx.setStrokeColor(NSColor.black.cgColor)
                ctx.setLineWidth(strokeW)
                ctx.strokePath()

                for (idx, t) in tiles.enumerated() {
                    let s: CGFloat = idx == 1 ? 2.25 : 1.8
                    let r = CGRect(
                        x: t.x + (t.s - s) / 2,
                        y: dockRect.midY - s / 2,
                        width: s,
                        height: s
                    )
                    let p = CGPath(roundedRect: r, cornerWidth: 0.6, cornerHeight: 0.6, transform: nil)
                    ctx.addPath(p)
                    ctx.setFillColor(NSColor.black.cgColor)
                    ctx.fillPath()
                }
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}

public enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .system: return "desktopcomputer"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var tooltip: String {
        switch self {
        case .system: return HopgridStrings.text("System")
        case .light: return HopgridStrings.text("Light")
        case .dark: return HopgridStrings.text("Dark")
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    @AppStorage("appTheme") var themeRawValue: String = AppTheme.system.rawValue {
        didSet { applyTheme() }
    }
    @AppStorage("appLanguage") public var languageRawValue: String = AppLanguage.system.rawValue
    @Published public private(set) var languageRevision: Int = 0
    @AppStorage("statusBarIconStyle") var statusBarIconStyleRawValue: String = StatusBarIconStyle.filled.rawValue
    @AppStorage("windowStyle") var windowStyleRawValue: String = WindowStyle.liquidGlass.rawValue
    @AppStorage("glassIntensity") public var glassIntensity: Double = 0.50
    @AppStorage("panelPosition") var panelPositionRawValue: String = PanelPosition.center.rawValue
    @AppStorage("hoverToSelect") var hoverToSelect: Bool = true
    @AppStorage("selectNextAppOnOpen") var selectNextAppOnOpen: Bool = false
    @AppStorage("hasCompletedOnboarding") var hasCompletedOnboarding: Bool = false
    @AppStorage("launcherFileSearchEnabled") var launcherFileSearchEnabled: Bool = true {
        didSet { onLauncherConfigChanged?() }
    }
    @AppStorage("launcherPosition") var launcherPositionRawValue: String = LauncherPosition.upperMiddle.rawValue
    @AppStorage("autoCheckForUpdates") public var autoCheckForUpdates: Bool = true
    @AppStorage("ignoredUpdateVersion") public var ignoredUpdateVersion: String = ""

    @Published private(set) var launchAtLoginEnabled: Bool = AppSettings.isLaunchAtLoginRegistered
    @Published private(set) var launchAtLoginErrorMessage: String?
    @Published private(set) var excludedAppBundleIDs: [String] = []
    @Published private(set) var hotkeyBindings: HotkeyBindings = .default
    @Published private(set) var launcherIndexedFolders: [String] = []

    var onStatusBarIconStyleChanged: ((StatusBarIconStyle) -> Void)?
    var onLanguageChanged: (() -> Void)?
    var onPanelPositionChanged: ((PanelPosition) -> Void)?
    var onExcludedAppsChanged: (() -> Void)?
    var onHotkeyBindingsChanged: ((HotkeyBindings) -> Void)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?
    var onLauncherConfigChanged: (() -> Void)?

    private static let excludedAppsDefaultsKey = "excludedAppBundleIDs"
    private static let hotkeyBindingsDefaultsKey = "hotkeyBindings"
    private static let launcherFoldersDefaultsKey = "launcherIndexedFolders"

    private init() {
        self.excludedAppBundleIDs = Self.loadExcludedAppBundleIDs()
        self.hotkeyBindings = Self.loadHotkeyBindings()
        self.launcherIndexedFolders = Self.loadLauncherFolders()
    }

    public func setRecordingShortcut(_ recording: Bool) {
        onShortcutRecordingChanged?(recording)
    }

    @discardableResult
    func updateTriggerShortcut(_ trigger: TriggerShortcut) -> String? {
        let normalized = TriggerShortcut(keyCode: trigger.keyCode, modifiers: trigger.normalizedModifiers)
        if normalized == hotkeyBindings.launcherTrigger {
            return HopgridStrings.format("Conflicts with \"%@\". Choose another shortcut.", HopgridStrings.text("Open quick search"))
        }
        var updated = hotkeyBindings
        updated.trigger = normalized
        hotkeyBindings = updated
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(updated)
        return nil
    }

    @discardableResult
    func updateLauncherTrigger(_ trigger: TriggerShortcut) -> String? {
        let normalized = TriggerShortcut(keyCode: trigger.keyCode, modifiers: trigger.normalizedModifiers)
        if normalized == hotkeyBindings.trigger {
            return HopgridStrings.format("Conflicts with \"%@\". Choose another shortcut.", HopgridStrings.text("Switch apps (L1)"))
        }
        var updated = hotkeyBindings
        updated.launcherTrigger = normalized
        hotkeyBindings = updated
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(updated)
        return nil
    }

    func setLauncherEnabled(_ enabled: Bool) {
        var updated = hotkeyBindings
        updated.launcherEnabled = enabled
        hotkeyBindings = updated
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(updated)
    }

    func addLauncherFolder(_ path: String) {
        let home = NSHomeDirectory()
        let displayPath: String
        if path == home {
            displayPath = "~"
        } else if path.hasPrefix(home + "/") {
            displayPath = "~" + String(path.dropFirst(home.count))
        } else {
            displayPath = path
        }
        guard !displayPath.isEmpty, !launcherIndexedFolders.contains(displayPath) else { return }
        launcherIndexedFolders.append(displayPath)
        UserDefaults.standard.set(launcherIndexedFolders, forKey: Self.launcherFoldersDefaultsKey)
        onLauncherConfigChanged?()
    }

    func removeLauncherFolder(_ path: String) {
        guard launcherIndexedFolders.contains(path) else { return }
        launcherIndexedFolders.removeAll { $0 == path }
        UserDefaults.standard.set(launcherIndexedFolders, forKey: Self.launcherFoldersDefaultsKey)
        onLauncherConfigChanged?()
    }

    private static func loadLauncherFolders() -> [String] {
        if let saved = UserDefaults.standard.stringArray(forKey: launcherFoldersDefaultsKey) {
            return saved
        }
        return ["~/Desktop", "~/Documents", "~/Downloads"]
    }

    @discardableResult
    func updatePanelShortcut(_ slot: PanelShortcutSlot, keyCode: Int) -> String? {
        if KeyCodeFormatter.isReservedNavigationKey(keyCode) {
            return HopgridStrings.text("This key is reserved for navigation.")
        }
        if let conflict = hotkeyBindings.conflictingSlot(for: keyCode, excluding: slot) {
            return HopgridStrings.format("Conflicts with \"%@\". Choose another shortcut.", conflict.title)
        }
        var updated = hotkeyBindings
        updated.setKeyCode(keyCode, for: slot)
        hotkeyBindings = updated
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(updated)
        return nil
    }

    func setDoubleTapModifierToPin(_ enabled: Bool) {
        var updated = hotkeyBindings
        updated.doubleTapModifierToPin = enabled
        hotkeyBindings = updated
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(updated)
    }

    func resetHotkeysToDefault() {
        hotkeyBindings = .default
        saveHotkeyBindings()
        onHotkeyBindingsChanged?(.default)
    }

    private static func loadHotkeyBindings() -> HotkeyBindings {
        guard let data = UserDefaults.standard.data(forKey: hotkeyBindingsDefaultsKey),
              let decoded = try? JSONDecoder().decode(HotkeyBindings.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveHotkeyBindings() {
        if let data = try? JSONEncoder().encode(hotkeyBindings) {
            UserDefaults.standard.set(data, forKey: Self.hotkeyBindingsDefaultsKey)
        }
    }

    var excludedAppBundleIDSet: Set<String> {
        Set(excludedAppBundleIDs)
    }

    func isAppExcluded(bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return excludedAppBundleIDs.contains(bundleID)
    }

    func addExcludedApp(bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != Bundle.main.bundleIdentifier,
              !excludedAppBundleIDs.contains(trimmed) else { return }
        excludedAppBundleIDs.append(trimmed)
        saveExcludedAppBundleIDs()
        onExcludedAppsChanged?()
    }

    func removeExcludedApp(bundleID: String) {
        guard excludedAppBundleIDs.contains(bundleID) else { return }
        excludedAppBundleIDs.removeAll { $0 == bundleID }
        saveExcludedAppBundleIDs()
        onExcludedAppsChanged?()
    }

    func clearExcludedApps() {
        guard !excludedAppBundleIDs.isEmpty else { return }
        excludedAppBundleIDs.removeAll()
        saveExcludedAppBundleIDs()
        onExcludedAppsChanged?()
    }

    private static func loadExcludedAppBundleIDs() -> [String] {
        guard let list = UserDefaults.standard.stringArray(forKey: excludedAppsDefaultsKey) else {
            return []
        }
        var seen = Set<String>()
        return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func saveExcludedAppBundleIDs() {
        UserDefaults.standard.set(excludedAppBundleIDs, forKey: Self.excludedAppsDefaultsKey)
    }

    static var isLaunchAtLoginRegistered: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval:
            return true
        default:
            return false
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginErrorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginErrorMessage = HopgridStrings.format("Failed to update launch at login: %@", error.localizedDescription)
        }
        launchAtLoginEnabled = Self.isLaunchAtLoginRegistered
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginErrorMessage = nil
        launchAtLoginEnabled = Self.isLaunchAtLoginRegistered
    }

    var statusBarIconStyle: StatusBarIconStyle {
        get { StatusBarIconStyle(rawValue: statusBarIconStyleRawValue) ?? .filled }
        set {
            statusBarIconStyleRawValue = newValue.rawValue
            objectWillChange.send()
            onStatusBarIconStyleChanged?(newValue)
        }
    }

    public var windowStyle: WindowStyle {
        get { WindowStyle(rawValue: windowStyleRawValue) ?? .liquidGlass }
        set {
            windowStyleRawValue = newValue.rawValue
            objectWillChange.send()
        }
    }

    public var language: AppLanguage {
        get { AppLanguage(rawValue: languageRawValue) ?? .system }
        set {
            guard languageRawValue != newValue.rawValue else { return }
            languageRawValue = newValue.rawValue
            UserDefaults.standard.set(newValue.rawValue, forKey: HopgridStrings.languageDefaultsKey)
            switch newValue {
            case .system:
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            case .zhHans:
                UserDefaults.standard.set(["zh-Hans"], forKey: "AppleLanguages")
            case .en:
                UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
            }
            languageRevision += 1
            objectWillChange.send()
            onLanguageChanged?()
            NotificationCenter.default.post(name: .hopgridLanguageDidChange, object: newValue)
        }
    }

    var panelPosition: PanelPosition {
        get { PanelPosition(rawValue: panelPositionRawValue) ?? .center }
        set {
            panelPositionRawValue = newValue.rawValue
            objectWillChange.send()
            onPanelPositionChanged?(newValue)
        }
    }

    var launcherPosition: LauncherPosition {
        get { LauncherPosition(rawValue: launcherPositionRawValue) ?? .upperMiddle }
        set {
            launcherPositionRawValue = newValue.rawValue
            objectWillChange.send()
        }
    }

    func setPanelPositionWithoutRelayout(_ position: PanelPosition) {
        guard panelPositionRawValue != position.rawValue else { return }
        panelPositionRawValue = position.rawValue
        objectWillChange.send()
    }

    public var theme: AppTheme {
        get { AppTheme(rawValue: themeRawValue) ?? .system }
        set {
            themeRawValue = newValue.rawValue
            objectWillChange.send()
            applyTheme()
        }
    }

    func applyTheme() {
        let appearance = theme.nsAppearance
        // Keep NSApp.appearance nil so macOS NSStatusBarWindow (menu bar icon) always follows the system menu bar appearance.
        NSApp?.appearance = nil
        for window in NSApp?.windows ?? [] {
            if String(describing: type(of: window)).contains("NSStatusBar") {
                window.appearance = nil
                continue
            }
            window.appearance = appearance
        }
    }
}
