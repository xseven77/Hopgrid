import AppKit
import SwiftUI

@MainActor
public enum HopgridApplication {
    static var provider: (any HopgridExtensions)?
    static var extensions: (any HopgridExtensions)? {
        guard let provider, provider.isAvailable else { return nil }
        return provider
    }

    static var settingsPage: (any HopgridSettingsPage)? { provider as? any HopgridSettingsPage }

    public static func openBenefitsSettings() {
        (NSApp.delegate as? AppDelegate)?.showBenefitsSettings()
    }

    public static func openStoreSettings() {
        (NSApp.delegate as? AppDelegate)?.showStoreSettings()
    }

    public static func openExtensionSettings() {
        (NSApp.delegate as? AppDelegate)?.showExtensionSettings()
    }

    public static func run(extensions: (any HopgridExtensions)? = nil) {
        self.provider = extensions
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
public protocol HopgridExtensions: AnyObject {
    var isAvailable: Bool { get }
    func prepareForStartup(then proceed: @escaping () -> Void)
    func installControls(in menu: NSMenu, onChange: @escaping () -> Void)
    func orderWhilePinned(fresh: [AppGroup], existing: [AppGroup]) -> [AppGroup]

    // Optional extension strip hosted below the window layer.
    var extensionStripHeight: CGFloat { get }
    func extensionItems(for app: AppGroup, window: WindowItem) -> [HopgridExtensionItem]
    func canCreateExtensionItem(for window: WindowItem) -> Bool
    func refreshExtensionItems(for app: AppGroup, window: WindowItem, completion: @escaping @MainActor ([HopgridExtensionItem]) -> Void)
    func activateExtensionItem(_ item: HopgridExtensionItem, in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void)
    func closeExtensionItem(_ item: HopgridExtensionItem, in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void)
    func createExtensionItem(in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void)
    func makeExtensionStripView(context: HopgridExtensionStripContext) -> AnyView
    func handleExtensionPanelKey(_ keyCode: Int, flags: CGEventFlags) -> Bool
    func installPanelKeyContext(provider: @escaping @MainActor () -> (app: AppGroup?, window: WindowItem?))

    var extensionShortcuts: [String: HopgridShortcutTrigger] { get }
    func performExtensionAction(id: String)
    var launcherQuickItems: [HopgridExtensionResult] { get }

    // Optional launcher integration.
    var launcherExtensionCategories: [HopgridExtensionCategory] { get }
    var launcherSearchPlaceholder: String? { get }
    func refreshLauncherExtensionData(then completion: @escaping @MainActor () -> Void)
    func searchLauncherExtension(query: String, categoryID: String?) -> [HopgridExtensionResult]
    func activateLauncherExtensionResult(_ result: HopgridExtensionResult) -> Bool
}

@MainActor
public protocol HopgridSettingsPage {
    var showsBenefitsInStatusMenu: Bool { get }
    var settingsTitle: String { get }
    var settingsSymbol: String { get }
    func makeStorePage() -> AnyView
    func makeBenefitsPage() -> AnyView
    func makeSettingsPage() -> AnyView
    func makeGeneralSettingsSection() -> AnyView
    func makeShortcutSettingsSection() -> AnyView
    func makePermissionSettingsSection() -> AnyView
}

public extension HopgridSettingsPage {
    var showsBenefitsInStatusMenu: Bool { true }
    func makeGeneralSettingsSection() -> AnyView { AnyView(EmptyView()) }
    func makeShortcutSettingsSection() -> AnyView { AnyView(EmptyView()) }
    func makePermissionSettingsSection() -> AnyView { AnyView(EmptyView()) }
    func makeBenefitsPage() -> AnyView { AnyView(EmptyView()) }
    func makeStorePage() -> AnyView { AnyView(EmptyView()) }
}

public extension HopgridExtensions {
    var extensionShortcuts: [String: HopgridShortcutTrigger] { [:] }
    func performExtensionAction(id: String) {}
    var launcherQuickItems: [HopgridExtensionResult] { [] }

    func prepareForStartup(then proceed: @escaping () -> Void) { proceed() }

    var extensionStripHeight: CGFloat { 0 }
    func extensionItems(for app: AppGroup, window: WindowItem) -> [HopgridExtensionItem] { [] }
    func canCreateExtensionItem(for window: WindowItem) -> Bool { false }
    func refreshExtensionItems(for app: AppGroup, window: WindowItem, completion: @escaping @MainActor ([HopgridExtensionItem]) -> Void) {
        completion(extensionItems(for: app, window: window))
    }
    func activateExtensionItem(_ item: HopgridExtensionItem, in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void) { completion() }
    func closeExtensionItem(_ item: HopgridExtensionItem, in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void) { completion() }
    func createExtensionItem(in app: AppGroup, window: WindowItem, completion: @escaping @MainActor () -> Void) { completion() }
    func makeExtensionStripView(context: HopgridExtensionStripContext) -> AnyView { AnyView(EmptyView()) }
    func handleExtensionPanelKey(_ keyCode: Int, flags: CGEventFlags) -> Bool { false }
    func installPanelKeyContext(provider: @escaping @MainActor () -> (app: AppGroup?, window: WindowItem?)) {}

    var launcherExtensionCategories: [HopgridExtensionCategory] { [] }
    var launcherSearchPlaceholder: String? { nil }
    func refreshLauncherExtensionData(then completion: @escaping @MainActor () -> Void) { completion() }
    func searchLauncherExtension(query: String, categoryID: String?) -> [HopgridExtensionResult] { [] }
    func activateLauncherExtensionResult(_ result: HopgridExtensionResult) -> Bool { false }
}
