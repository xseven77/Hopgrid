import AppKit
import Foundation

/// A single selectable item inside the optional extension strip below the window layer.
public struct HopgridExtensionItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let isActive: Bool

    public init(id: String, title: String, subtitle: String? = nil, isActive: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.isActive = isActive
    }
}

/// Read-only snapshot handed to the extension when rendering its strip.
/// `selectedIndex == items.count` means the trailing "create" slot is selected.
public struct HopgridExtensionStripContext {
    public let items: [HopgridExtensionItem]
    public let selectedIndex: Int
    public let isFocused: Bool
    public let appName: String
    public let windowTitle: String
    public let canCreate: Bool
    public let isPinned: Bool
    public let isTopDownLayout: Bool
    public let shouldScrollToSelection: Bool
    public let hoverToSelect: Bool
    public let closeKeyLabel: String
    public let selectItem: @MainActor (Int, Bool) -> Void
    public let closeItem: @MainActor (Int) -> Void
    public let createItem: @MainActor (Bool) -> Void

    init(
        items: [HopgridExtensionItem],
        selectedIndex: Int,
        isFocused: Bool,
        appName: String,
        windowTitle: String,
        canCreate: Bool,
        isPinned: Bool,
        isTopDownLayout: Bool,
        shouldScrollToSelection: Bool,
        hoverToSelect: Bool,
        closeKeyLabel: String,
        selectItem: @escaping @MainActor (Int, Bool) -> Void,
        closeItem: @escaping @MainActor (Int) -> Void,
        createItem: @escaping @MainActor (Bool) -> Void
    ) {
        self.items = items
        self.selectedIndex = selectedIndex
        self.isFocused = isFocused
        self.appName = appName
        self.windowTitle = windowTitle
        self.canCreate = canCreate
        self.isPinned = isPinned
        self.isTopDownLayout = isTopDownLayout
        self.shouldScrollToSelection = shouldScrollToSelection
        self.hoverToSelect = hoverToSelect
        self.closeKeyLabel = closeKeyLabel
        self.selectItem = selectItem
        self.closeItem = closeItem
        self.createItem = createItem
    }
}

/// An extra category appended to the launcher's category bar by an extension.
public struct HopgridExtensionCategory: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let symbol: String?

    public init(id: String, title: String, symbol: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }
}

/// A launcher search result supplied by an extension.
public struct HopgridExtensionResult: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let badge: String?
    public let shortcutHint: String?
    public let icon: NSImage?
    public let score: Int
    public let copyText: String?

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        badge: String? = nil,
        shortcutHint: String? = nil,
        icon: NSImage? = nil,
        score: Int = 0,
        copyText: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.shortcutHint = shortcutHint
        self.icon = icon
        self.score = score
        self.copyText = copyText
    }
}
