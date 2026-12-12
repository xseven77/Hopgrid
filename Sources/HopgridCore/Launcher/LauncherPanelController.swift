import AppKit
import Carbon.HIToolbox
import Quartz
import SwiftUI

private final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class LauncherPanelController: NSObject, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let panel: LauncherPanel
    private let hostingView: PassThroughHostingView<LauncherView>
    private let store: LauncherStore
    private var keyMonitor: Any?
    private var collapseWorkItem: DispatchWorkItem?
    private var quickLookURL: URL?

    private static let horizontalMargin: CGFloat = 36
    private static let verticalMargin: CGFloat = 34
    private static let cardWidth: CGFloat = 680
    // Exact pixel-matched heights:
    // Compact card = 54 (header) + 1 + 76 (recent) + 1 + 38 (footer) = 170 -> + 68 margins = 238
    // Expanded card = 54 (header) + 1 + 36 (cats) + 332 (list) + 1 + 38 (footer) = 462 -> + 68 margins = 530
    private static let compactHeight: CGFloat = 238
    private static let expandedHeight: CGFloat = 530

    init(store: LauncherStore) {
        self.store = store
        var hostingRef: PassThroughHostingView<LauncherView>?
        let contentView = LauncherView(store: store) { cardFrameInSwiftUI in
            guard let hv = hostingRef else { return }
            hv.interactiveCardRect = cardFrameInSwiftUI
        }
        let hostingView = PassThroughHostingView(rootView: contentView)
        hostingView.sizingOptions = []
        hostingRef = hostingView
        self.hostingView = hostingView

        let totalWidth = Self.cardWidth + Self.horizontalMargin * 2
        let panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: totalWidth, height: Self.compactHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.appearance = AppSettings.shared.theme.nsAppearance
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle
        ]
        panel.contentView = hostingView
        self.panel = panel

        super.init()
        self.panel.delegate = self

        store.onVisibilityChanged = { [weak self] visible in
            if visible {
                self?.show()
            } else {
                self?.hide()
            }
        }
        store.onExpandedStateChanged = { [weak self] expanded in
            self?.updateHeight(expanded: expanded)
        }
        store.onToggleQuickLook = { [weak self] url in
            self?.toggleQuickLook(url: url)
        }
        store.onCloseQuickLook = { [weak self] in
            self?.closeQuickLook()
        }
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func show() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil

        let screen = activeScreen()
        let vf = screen.visibleFrame
        let totalWidth = Self.cardWidth + Self.horizontalMargin * 2
        let height = store.isExpanded ? Self.expandedHeight : Self.compactHeight
        let originX = vf.midX - totalWidth / 2
        let position = AppSettings.shared.launcherPosition
        let edgeInset: CGFloat = 20

        let originY: CGFloat = {
            switch position {
            case .top:
                let cardTopY = vf.maxY - edgeInset
                return (cardTopY + Self.verticalMargin) - height
            case .upperMiddle:
                let cardTopY = vf.maxY - vf.height * 0.20
                return (cardTopY + Self.verticalMargin) - height
            case .center:
                let expandedCardHeight = Self.expandedHeight - Self.verticalMargin * 2
                let compactCardHeight = Self.compactHeight - Self.verticalMargin * 2
                // Ensure expanded card will fit below without hitting bottom screen clamp and jumping
                let minSafeCardTopY = vf.minY + edgeInset + expandedCardHeight
                let desiredCardTopY = vf.midY + compactCardHeight / 2
                let cardTopY = min(vf.maxY - edgeInset, max(desiredCardTopY, minSafeCardTopY))
                return (cardTopY + Self.verticalMargin) - height
            case .lowerMiddle:
                let cardBottomY = vf.minY + vf.height * 0.20
                return cardBottomY - Self.verticalMargin
            case .bottom:
                let cardBottomY = vf.minY + edgeInset
                return cardBottomY - Self.verticalMargin
            }
        }()

        panel.setFrame(NSRect(x: originX, y: originY, width: totalWidth, height: height), display: true)
        panel.alphaValue = 0
        hostingView.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        if let field = panel.initialFirstResponder {
            panel.makeFirstResponder(field)
        }
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        closeQuickLook()

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.store.isVisible else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func updateHeight(expanded: Bool) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        guard panel.isVisible else { return }
        applyPanelHeight(expanded ? Self.expandedHeight : Self.compactHeight)
    }

    private func applyPanelHeight(_ desiredHeight: CGFloat) {
        var frame = panel.frame
        let heightDiff = desiredHeight - frame.height
        guard abs(heightDiff) > 0.5 else { return }

        if !AppSettings.shared.launcherPosition.isBottomUpLayout {
            // Top-down modes (上 / 上中 / 中): lock top edge (maxY) strictly, expand/shrink downward
            frame.origin.y -= heightDiff
        }
        // Bottom-up modes (下中 / 下): lock bottom edge (minY) strictly, expand/shrink upward
        frame.size.height = desiredHeight

        // Keep visible glass card cleanly within the panel's current screen bounds
        let center = NSPoint(x: frame.midX, y: frame.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? panel.screen {
            let vf = screen.visibleFrame
            let minOriginY = vf.minY + 14 - Self.verticalMargin
            let maxTopY = vf.maxY - 14 + Self.verticalMargin
            if frame.origin.y < minOriginY {
                frame.origin.y = minOriginY
            }
            if frame.maxY > maxTopY {
                frame.origin.y -= (frame.maxY - maxTopY)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: true)
        hostingView.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    // MARK: - Window Delegate

    func windowDidResignKey(_ notification: Notification) {
        // Keep launcher open if QuickLook preview panel took key focus
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            return
        }
        if store.isVisible {
            store.hide()
        }
    }

    // MARK: - Local Keyboard Navigation

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.store.isVisible else { return event }

            // Let macOS IME (e.g. Chinese Pinyin) handle Return/Esc/Arrows/Tab while composing marked text!
            if let editor = self.panel.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }

            let code = Int(event.keyCode)
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            switch code {
            case kVK_Escape:
                if let ql = QLPreviewPanel.shared(), ql.isVisible {
                    self.closeQuickLook()
                } else if !self.store.query.isEmpty {
                    self.store.query = ""
                } else {
                    self.store.hide()
                }
                return nil

            case kVK_DownArrow:
                self.store.moveSelection(delta: 1)
                self.syncQuickLookIfVisible()
                return nil

            case kVK_UpArrow:
                self.store.moveSelection(delta: -1)
                self.syncQuickLookIfVisible()
                return nil

            case kVK_RightArrow:
                if self.store.isExpanded {
                    self.store.stepCategory(delta: 1)
                } else {
                    self.store.moveSelection(delta: 1)
                }
                return nil

            case kVK_LeftArrow:
                if self.store.isExpanded {
                    self.store.stepCategory(delta: -1)
                } else {
                    self.store.moveSelection(delta: -1)
                }
                return nil

            case kVK_Tab:
                if self.store.isExpanded {
                    self.store.cycleCategory()
                    return nil
                }
                return event

            case kVK_Return, kVK_ANSI_KeypadEnter:
                if mods.contains(.command) {
                    self.store.revealSelectedInFinder()
                } else {
                    self.store.openSelected()
                }
                return nil

            case kVK_ANSI_Y where mods.contains(.command):
                self.store.toggleQuickLookSelected()
                return nil

            case kVK_ANSI_C where mods.contains(.command):
                // Only copy selected item path when user has no text selection in the search input
                if let editor = self.panel.firstResponder as? NSTextView, editor.selectedRange().length > 0 {
                    return event
                }
                self.store.copySelectedPath()
                return nil

            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    // MARK: - Native QuickLook (QLPreviewPanel)

    private func toggleQuickLook(url: URL) {
        guard let ql = QLPreviewPanel.shared() else { return }
        if ql.isVisible && quickLookURL == url {
            closeQuickLook()
            return
        }
        quickLookURL = url
        ql.dataSource = self
        ql.delegate = self
        ql.reloadData()
        ql.makeKeyAndOrderFront(nil)
    }

    private func syncQuickLookIfVisible() {
        guard let ql = QLPreviewPanel.shared(), ql.isVisible,
              let url = store.selectedItem?.previewableFileURL else { return }
        quickLookURL = url
        ql.reloadData()
    }

    private func closeQuickLook() {
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            ql.orderOut(nil)
        }
        quickLookURL = nil
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLookURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { quickLookURL as NSURL? }
    }

    private func activeScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }
}
