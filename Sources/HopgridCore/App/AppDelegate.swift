import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var updateMenuItem: NSMenuItem?
    private var updateMenuSeparator: NSMenuItem?
    private var openMenuItem: NSMenuItem?
    private var launcherMenuItem: NSMenuItem?
    private var settingsMenuItem: NSMenuItem?
    private var benefitsMenuItem: NSMenuItem?
    private var quitMenuItem: NSMenuItem?
    private var permissionTimer: Timer?

    private let store = SwitcherStore()
    private let launcherStore = LauncherStore()
    private var panelController: SwitcherPanelController?
    private var launcherPanelController: LauncherPanelController?
    private var settingsController: SettingsWindowController?
    private var onboardingController: OnboardingWindowController?
    private var hotkeyManager: HotkeyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        AppSettings.shared.applyTheme()

        let panelController = SwitcherPanelController(store: store)
        self.panelController = panelController

        let launcherPanelController = LauncherPanelController(store: launcherStore)
        self.launcherPanelController = launcherPanelController

        launcherStore.recentRunningAppsProvider = { [weak self] in
            guard let self else { return [] }
            let home = NSHomeDirectory()
            return self.store.appGroups.compactMap { group -> LauncherResultItem? in
                guard let path = group.runningApp.bundleURL?.path else { return nil }
                let standardized = (path as NSString).standardizingPath
                let parent = (standardized as NSString).deletingLastPathComponent.replacingOccurrences(of: home, with: "~")
                return LauncherResultItem(
                    id: "app::\(standardized)",
                    title: group.name,
                    subtitle: parent,
                    badge: HopgridStrings.text("Applications"),
                    shortcutHint: nil,
                    icon: group.icon,
                    kind: .application(path: standardized),
                    score: 90
                )
            }
        }
        launcherStore.onOpenHopgridCommand = { [weak self] commandID in
            switch commandID {
            case "store":
                self?.settingsController?.show(tab: .store)
            default:
                self?.settingsController?.show()
            }
        }
        AppSettings.shared.onLauncherConfigChanged = { [weak self] in
            self?.launcherStore.reloadIndexerConfiguration()
        }

        store.onVisibilityChanged = { [weak panelController] visible in
            if visible {
                panelController?.show()
            } else {
                panelController?.hide()
            }
        }

        store.onPinnedChanged = { [weak panelController] pinned in
            panelController?.setPinned(pinned)
        }

        store.onExtensionStripChanged = { [weak panelController] hasExtension in
            panelController?.updateHeight(hasExtension: hasExtension)
        }

        store.onFocusPanel = { [weak panelController] in
            panelController?.focusPanel()
        }

        store.onPreparePinnedOpenAtMouseZone = { [weak panelController] in
            panelController?.syncPanelPositionToMouseZone()
        }

        store.onRepositionPinnedPanelIfPointerOutside = { [weak panelController] in
            panelController?.repositionToMouseIfOutsidePanel() ?? false
        }

        AppSettings.shared.onPanelPositionChanged = { [weak panelController] position in
            panelController?.updatePosition(position)
        }

        AppSettings.shared.onExcludedAppsChanged = { [weak self] in
            self?.store.handleExcludedAppsChanged()
        }

        store.onOpenSettings = { [weak self] in
            self?.openSettings()
        }

        self.onboardingController = OnboardingWindowController(
            store: store,
            onRefreshPermissions: { [weak self] in
                self?.refreshPermissionStatus()
            },
            onResetPermissions: { [weak self] in
                self?.resetPermissionsAndRelaunch()
            },
            onComplete: { [weak self] launchSwitcher in
                self?.refreshPermissionStatus()
                if launchSwitcher {
                    self?.store.open(stepForward: false, interactiveTest: true, pinned: false)
                }
            }
        )

        self.settingsController = SettingsWindowController(
            store: store,
            launcherStore: launcherStore,
            onRefreshPermissions: { [weak self] in
                self?.refreshPermissionStatus()
            },
            onResetPermissions: { [weak self] in
                self?.resetPermissionsAndRelaunch()
            },
            onTestSwitcher: { [weak self] in
                self?.showSwitcherForTest()
            },
            onShowOnboarding: { [weak self] in
                self?.onboardingController?.show()
            }
        )

        setupStatusItem()
        if let provider = HopgridApplication.provider {
            provider.prepareForStartup { [weak self] in self?.finishStartup() }
        } else {
            finishStartup()
        }

        AppUpdateController.shared.onUpdateAvailabilityChanged = { [weak self] in
            self?.refreshUpdateMenuItem()
        }
        AppUpdateController.shared.startBackgroundUpdateChecks()
    }

    private func finishStartup() {
        setupHotkeyManager()

        let needsOnboarding = !AppSettings.shared.hasCompletedOnboarding
            || !PermissionManager.isAccessibilityTrusted
        if needsOnboarding {
            startPermissionPolling()
            onboardingController?.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if store.isVisible {
            panelController?.focusPanel()
        } else {
            store.open(stepForward: false, interactiveTest: true, pinned: false)
        }
        return false
    }

    func showStoreSettings() {
        settingsController?.show(tab: .store)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "Hopgrid")
        let openItem = NSMenuItem(title: HopgridStrings.text("Open Switcher"), action: #selector(openSwitcherFromDockOrMenu), keyEquivalent: "")
        openItem.target = self
        appMenu.addItem(openItem)

        let settingsItem = NSMenuItem(title: HopgridStrings.text("Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: HopgridStrings.text("Quit Hopgrid"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu

        // Standard Edit menu so ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z work in every TextField, SecureField, and WKWebView
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: HopgridStrings.text("Edit"))
        editMenu.addItem(withTitle: HopgridStrings.text("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: HopgridStrings.text("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: HopgridStrings.text("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: HopgridStrings.text("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: HopgridStrings.text("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: HopgridStrings.text("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSwitcherFromDockOrMenu() {
        if store.isVisible {
            panelController?.focusPanel()
        } else {
            store.open(stepForward: false, interactiveTest: true, pinned: false)
        }
    }

    private func setupHotkeyManager() {
        let manager = HotkeyManager(
            bindings: AppSettings.shared.hotkeyBindings,
            extensionShortcuts: HopgridApplication.extensions?.extensionShortcuts ?? [:],
            isSwitcherVisible: { [weak self] in
                self?.store.isVisible ?? false
            },
            isSwitcherPinned: { [weak self] in
                self?.store.isPinned ?? false
            },
            isLauncherVisible: { [weak self] in
                self?.launcherStore.isVisible ?? false
            },
            onAction: { [weak self] action in
                Task { @MainActor in
                    guard let self else { return }
                    switch action {
                    case .toggleLauncher:
                        if self.store.isVisible && !self.store.isPinned {
                            self.store.hide()
                        }
                        self.launcherStore.toggle()
                    case .performExtensionAction(let id):
                        if self.launcherStore.isVisible {
                            self.launcherStore.hide()
                        }
                        HopgridApplication.extensions?.performExtensionAction(id: id)
                    default:
                        if self.launcherStore.isVisible {
                            self.launcherStore.hide()
                        }
                        self.store.handle(action)
                    }
                }
            }
        )
        manager.supportsPinning = HopgridApplication.extensions != nil
        manager.extensionKeyHandler = { [weak self] keyCode, flags in
            guard let self, self.store.focusLevel == .extension else { return false }
            return HopgridApplication.extensions?.handleExtensionPanelKey(keyCode, flags: flags) ?? false
        }

        // Provide switcher selection context to extensions for panel key handling
        HopgridApplication.extensions?.installPanelKeyContext { [weak self] in
            guard let self else { return (nil, nil) }
            return (self.store.selectedApp, self.store.selectedWindow)
        }

        self.hotkeyManager = manager

        AppSettings.shared.onHotkeyBindingsChanged = { [weak self] bindings in
            self?.hotkeyManager?.updateBindings(bindings)
            self?.updateStatusItemShortcutDisplay(bindings)
        }
        AppSettings.shared.onShortcutRecordingChanged = { [weak self] isRecording in
            self?.hotkeyManager?.isPausedForRecording = isRecording
        }

        _ = manager.start()
    }

    private func refreshPermissionStatus() {
        let trusted = PermissionManager.isAccessibilityTrusted
        let screenGranted = PermissionManager.isScreenRecordingGranted

        store.hasAccessibilityPermission = trusted
        store.hasScreenRecordingPermission = screenGranted

        if trusted && hotkeyManager?.isRunning == false {
            _ = hotkeyManager?.start()
        } else if !trusted {
            startPermissionPolling()
        }
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                let trusted = PermissionManager.isAccessibilityTrusted
                self.store.hasAccessibilityPermission = trusted
                self.store.hasScreenRecordingPermission = PermissionManager.isScreenRecordingGranted

                if trusted {
                    _ = self.hotkeyManager?.start()
                    timer.invalidate()
                }
            }
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = AppSettings.shared.statusBarIconStyle.makeImage()
            button.toolTip = "Hopgrid (⌥ + Tab)"
        }

        AppSettings.shared.onStatusBarIconStyleChanged = { [weak self] style in
            self?.statusItem?.button?.image = style.makeImage()
        }

        AppSettings.shared.onLanguageChanged = { [weak self] in
            self?.refreshLocalizedMenus()
        }

        let menu = NSMenu()

        let updateItem = NSMenuItem(title: "", action: #selector(downloadAvailableUpdate), keyEquivalent: "")
        updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        updateItem.target = self
        updateItem.isHidden = true
        menu.addItem(updateItem)
        self.updateMenuItem = updateItem

        let updateSep = NSMenuItem.separator()
        updateSep.isHidden = true
        menu.addItem(updateSep)
        self.updateMenuSeparator = updateSep

        let openItem = NSMenuItem(title: HopgridStrings.text("menu.switcher"), action: #selector(showSwitcherForTest), keyEquivalent: "\t")
        openItem.keyEquivalentModifierMask = [.option]
        openItem.image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
        openItem.target = self
        menu.addItem(openItem)
        self.openMenuItem = openItem

        let launcherItem = NSMenuItem(title: HopgridStrings.text("menu.search"), action: #selector(toggleLauncherFromMenu), keyEquivalent: " ")
        launcherItem.keyEquivalentModifierMask = [.option]
        launcherItem.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        launcherItem.target = self
        menu.addItem(launcherItem)
        self.launcherMenuItem = launcherItem

        let settingsItem = NSMenuItem(title: HopgridStrings.text("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.option]
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsItem.target = self
        menu.addItem(settingsItem)
        self.settingsMenuItem = settingsItem

        let benefits = NSMenuItem(title: HopgridStrings.text("sidebar.benefits"),
                                  action: #selector(showBenefitsSettings), keyEquivalent: "")
        benefits.image = NSImage(systemSymbolName: "crown", accessibilityDescription: nil)
        benefits.target = self
        menu.addItem(benefits)
        self.benefitsMenuItem = benefits

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: HopgridStrings.text("menu.quit"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        quitItem.target = self
        menu.addItem(quitItem)
        self.quitMenuItem = quitItem

        HopgridApplication.provider?.installControls(in: menu) { [weak self, weak benefits] in
            benefits?.isHidden = HopgridApplication.settingsPage?.showsBenefitsInStatusMenu == false
            guard let self else { return }
            let enabled = HopgridApplication.extensions != nil
            self.hotkeyManager?.supportsPinning = enabled
            self.hotkeyManager?.updateExtensionShortcuts(HopgridApplication.extensions?.extensionShortcuts ?? [:])
            if !enabled && self.store.isPinned { self.store.hide() }
            if !self.launcherStore.availableCategories.contains(self.launcherStore.selectedCategory) {
                self.launcherStore.selectedCategory = .all
            }
            self.launcherStore.refreshResults()
            self.store.extensionConfigurationDidChange()
            self.store.objectWillChange.send()
        }
        benefits.isHidden = HopgridApplication.settingsPage?.showsBenefitsInStatusMenu == false
        item.menu = menu
        statusItem = item
        updateStatusItemShortcutDisplay(AppSettings.shared.hotkeyBindings)
        refreshUpdateMenuItem()
    }

    private func refreshUpdateMenuItem() {
        let updater = AppUpdateController.shared
        if updater.phase == .available, let release = updater.latestRelease {
            updateMenuItem?.title = HopgridStrings.format("Update available: v%@", release.version)
            updateMenuItem?.isHidden = false
            updateMenuSeparator?.isHidden = false
        } else {
            updateMenuItem?.isHidden = true
            updateMenuSeparator?.isHidden = true
        }
    }

    @objc private func downloadAvailableUpdate() {
        AppUpdateController.shared.downloadAndInstall()
    }

    private func updateStatusItemShortcutDisplay(_ bindings: HotkeyBindings) {
        statusItem?.button?.toolTip = "Hopgrid (\(bindings.trigger.compactDisplay))"
        openMenuItem?.keyEquivalent = KeyCodeFormatter.menuKeyEquivalent(for: bindings.trigger.keyCode)
        openMenuItem?.keyEquivalentModifierMask = bindings.trigger.nsModifierMask
        launcherMenuItem?.keyEquivalent = KeyCodeFormatter.menuKeyEquivalent(for: bindings.launcherTrigger.keyCode)
        launcherMenuItem?.keyEquivalentModifierMask = bindings.launcherTrigger.nsModifierMask
        settingsMenuItem?.keyEquivalent = KeyCodeFormatter.menuKeyEquivalent(for: bindings.openSettingsKeyCode)
        settingsMenuItem?.keyEquivalentModifierMask = [bindings.trigger.primaryModifier.nsEventFlag]
    }

    @objc private func toggleLauncherFromMenu() {
        launcherStore.toggle()
    }

    func showExtensionSettings() {
        guard HopgridApplication.settingsPage != nil else { return }
        settingsController?.show(tab: .extensionPage)
    }

    @objc func showBenefitsSettings() {
        settingsController?.show(tab: .benefits)
    }

    @objc private func openSettings() {
        settingsController?.show()
    }

    private func refreshLocalizedMenus() {
        setupMainMenu()
        openMenuItem?.title = HopgridStrings.text("menu.switcher")
        launcherMenuItem?.title = HopgridStrings.text("menu.search")
        settingsMenuItem?.title = HopgridStrings.text("menu.settings")
        benefitsMenuItem?.title = HopgridStrings.text("sidebar.benefits")
        quitMenuItem?.title = HopgridStrings.text("menu.quit")
        refreshUpdateMenuItem()
        launcherStore.refreshResults()
        store.objectWillChange.send()
    }

    @objc private func showSwitcherForTest() {
        if store.isVisible {
            store.hide()
        } else {
            store.open(stepForward: false, interactiveTest: true, pinned: false)
        }
    }

    private func resetPermissionsAndRelaunch() {
        // Stop CGEventTap FIRST so macOS WindowServer never stalls on keyboard input
        hotkeyManager?.stop()
        permissionTimer?.invalidate()
        permissionTimer = nil
        store.hide()
        AppSettings.shared.hasCompletedOnboarding = false
        PermissionManager.resetAllPermissionsAndRelaunch()
    }

    @objc private func quitApp() {
        hotkeyManager?.stop()
        NSApp.terminate(nil)
    }
}
