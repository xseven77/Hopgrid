import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: SwitcherStore
    private let launcherStore: LauncherStore
    private let navState = SettingsNavigationState()
    private let onRefreshPermissions: () -> Void
    private let onResetPermissions: () -> Void
    private let onTestSwitcher: () -> Void
    private let onShowOnboarding: () -> Void

    init(
        store: SwitcherStore,
        launcherStore: LauncherStore,
        onRefreshPermissions: @escaping () -> Void,
        onResetPermissions: @escaping () -> Void,
        onTestSwitcher: @escaping () -> Void,
        onShowOnboarding: @escaping () -> Void
    ) {
        self.store = store
        self.launcherStore = launcherStore
        self.onRefreshPermissions = onRefreshPermissions
        self.onResetPermissions = onResetPermissions
        self.onTestSwitcher = onTestSwitcher
        self.onShowOnboarding = onShowOnboarding
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            navState.selectedTab = tab
        }
        let targetWindow: NSWindow
        if let existing = window {
            targetWindow = existing
        } else {
            let rootView = SettingsView(
                store: store,
                launcherStore: launcherStore,
                navState: navState,
                onRefreshPermissions: onRefreshPermissions,
                onResetPermissions: onResetPermissions,
                onTestSwitcher: onTestSwitcher,
                onShowOnboarding: onShowOnboarding
            )
            let hostingController = NSHostingController(rootView: rootView)

            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.title = HopgridStrings.text("Hopgrid Settings")
            newWindow.titleVisibility = .hidden
            newWindow.titlebarAppearsTransparent = true
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            newWindow.isMovableByWindowBackground = true
            newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            newWindow.minSize = NSSize(width: 760, height: 600)
            let maxVisibleHeight = (NSScreen.main?.visibleFrame.height ?? 1080) - 48
            let initialHeight = min(1004, max(640, maxVisibleHeight))
            newWindow.setContentSize(NSSize(width: 820, height: initialHeight))
            newWindow.center()
            newWindow.isReleasedWhenClosed = false
            newWindow.appearance = AppSettings.shared.theme.nsAppearance
            newWindow.delegate = self

            self.window = newWindow
            targetWindow = newWindow
        }

        onRefreshPermissions()
        bringToFront(targetWindow)
    }

    private func bringToFront(_ window: NSWindow) {
        // Wait briefly for the NSStatusItem menu tracking session to finish unwinding
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
            window.level = .floating
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                window.level = .normal
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onRefreshPermissions()
    }
}
