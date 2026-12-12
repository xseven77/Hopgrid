import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var pollTimer: Timer?
    private let store: SwitcherStore
    private let onRefreshPermissions: () -> Void
    private let onResetPermissions: () -> Void
    private let onComplete: (_ launchSwitcher: Bool) -> Void

    init(
        store: SwitcherStore,
        onRefreshPermissions: @escaping () -> Void,
        onResetPermissions: @escaping () -> Void,
        onComplete: @escaping (_ launchSwitcher: Bool) -> Void
    ) {
        self.store = store
        self.onRefreshPermissions = onRefreshPermissions
        self.onResetPermissions = onResetPermissions
        self.onComplete = onComplete
    }

    func show() {
        let targetWindow: NSWindow
        if let existing = window {
            targetWindow = existing
        } else {
            let rootView = OnboardingView(
                store: store,
                onRefreshPermissions: onRefreshPermissions,
                onResetPermissions: onResetPermissions,
                onFinish: { [weak self] launchSwitcher in
                    self?.finish(launchSwitcher: launchSwitcher)
                }
            )
            let hostingController = NSHostingController(rootView: rootView)

            let newWindow = NSWindow(contentViewController: hostingController)
            newWindow.title = HopgridStrings.text("Welcome to Hopgrid")
            newWindow.titleVisibility = .hidden
            newWindow.titlebarAppearsTransparent = true
            newWindow.styleMask = [.titled, .closable, .fullSizeContentView]
            newWindow.isMovableByWindowBackground = true
            newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            newWindow.setContentSize(NSSize(width: 580, height: 616))
            newWindow.center()
            newWindow.isReleasedWhenClosed = false
            newWindow.appearance = AppSettings.shared.theme.nsAppearance
            newWindow.delegate = self

            self.window = newWindow
            targetWindow = newWindow
        }

        onRefreshPermissions()
        startPolling()
        bringToFront(targetWindow)
    }

    func close() {
        stopPolling()
        window?.orderOut(nil)
    }

    private func finish(launchSwitcher: Bool) {
        AppSettings.shared.hasCompletedOnboarding = true
        close()
        onComplete(launchSwitcher)
    }

    private func bringToFront(_ window: NSWindow) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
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

    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onRefreshPermissions()
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func windowWillClose(_ notification: Notification) {
        stopPolling()
    }
}
