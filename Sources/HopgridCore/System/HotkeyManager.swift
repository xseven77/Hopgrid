import AppKit
import Carbon.HIToolbox
import CoreGraphics

enum HotkeyAction {
    case triggerOrStepApp(forward: Bool)
    case moveHorizontal(delta: Int)
    case moveVertical(delta: Int)
    case cycleWindow(forward: Bool)
    case commit
    case cancel
    case closeSelectedWindow
    case minimizeSelectedWindow
    case quitSelectedApp
    case openSettings
    case togglePin
    case focusPinnedPanel
    case toggleLauncher
    case performExtensionAction(id: String)
}

final class HotkeyManager {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isSwitcherVisibleProvider: () -> Bool
    private var isLauncherVisibleProvider: () -> Bool
    var supportsPinning = false
    /// Extension fallback invoked on the main actor after all core bindings miss while the switcher is visible.
    var extensionKeyHandler: (@MainActor (Int, CGEventFlags) -> Bool)?
    private var isSwitcherPinnedProvider: () -> Bool
    private var onAction: (HotkeyAction) -> Void
    private var bindings: HotkeyBindings
    private var extensionShortcuts: [String: HopgridShortcutTrigger] = [:]

    var isPausedForRecording: Bool = false {
        didSet {
            if isPausedForRecording {
                resetTapState()
                holdDidNavigateWhilePinned = false
            }
        }
    }

    private struct ModifierTapState {
        var wasDown: Bool = false
        var pressedCleanly: Bool = false
        var lastTapTime: TimeInterval = 0
    }

    // Independent 0ms double-tap modifier detection per modifier
    private var tapStates: [TriggerModifier: ModifierTapState] = [:]
    private var swallowedKeyUpCode: Int?
    // Tracks whether user actually navigated while holding trigger modifier in pinned mode
    private var holdDidNavigateWhilePinned: Bool = false
    // Bridges the async gap between trigger keyDown and SwitcherStore.open() setting isVisible = true
    private var pendingHoldTrigger: Bool = false

    var isRunning: Bool {
        eventTap != nil
    }

    init(
        bindings: HotkeyBindings = .default,
        extensionShortcuts: [String: HopgridShortcutTrigger] = [:],
        isSwitcherVisible: @escaping () -> Bool,
        isSwitcherPinned: @escaping () -> Bool,
        isLauncherVisible: @escaping () -> Bool = { false },
        onAction: @escaping (HotkeyAction) -> Void
    ) {
        self.bindings = bindings
        self.extensionShortcuts = extensionShortcuts
        self.isSwitcherVisibleProvider = isSwitcherVisible
        self.isSwitcherPinnedProvider = isSwitcherPinned
        self.isLauncherVisibleProvider = isLauncherVisible
        self.onAction = onAction
    }

    func updateBindings(_ newBindings: HotkeyBindings) {
        self.bindings = newBindings
        resetTapState()
        holdDidNavigateWhilePinned = false
        pendingHoldTrigger = false
    }

    func updateExtensionShortcuts(_ shortcuts: [String: HopgridShortcutTrigger]) {
        self.extensionShortcuts = shortcuts
        resetTapState()
    }

    private func resetTapState() {
        tapStates.removeAll()
    }

    deinit {
        stop()
    }

    @discardableResult
    func start() -> Bool {
        if eventTap != nil { return true }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
                return manager.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handleEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if AXIsProcessTrusted(), let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                stop()
            }
            return Unmanaged.passUnretained(event)
        }

        if isPausedForRecording {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let isShiftDown = flags.contains(.maskShift)
        let isCommandDown = flags.contains(.maskCommand)
        let isControlDown = flags.contains(.maskControl)
        let visible = isSwitcherVisibleProvider()
        let pinned = isSwitcherPinnedProvider()
        let holdDown = bindings.trigger.areHoldModifiersDown(flags)
        let primaryMod = bindings.trigger.primaryModifier

        if type == .flagsChanged {
            let now = ProcessInfo.processInfo.systemUptime

            for mod in TriggerModifier.allCases {
                let isModDown = flags.contains(mod.cgEventFlag)
                let otherModsDown = isShiftDown || TriggerModifier.allCases.contains { other in
                    other != mod && flags.contains(other.cgEventFlag)
                }

                var st = tapStates[mod] ?? ModifierTapState()
                if isModDown && !st.wasDown {
                    st.pressedCleanly = !otherModsDown
                } else if !isModDown && st.wasDown {
                    if st.pressedCleanly && !otherModsDown {
                        if (now - st.lastTapTime) < 0.34 {
                            st.lastTapTime = 0
                            // Priority 1: Extension bound to double-tap of this modifier
                            if let actionID = extensionShortcuts.first(where: { $0.value == .doubleTap(mod) })?.key {
                                DispatchQueue.main.async { [weak self] in
                                    self?.onAction(.performExtensionAction(id: actionID))
                                }
                            } else if supportsPinning && mod == primaryMod && bindings.doubleTapModifierToPin {
                                DispatchQueue.main.async { [weak self] in
                                    self?.onAction(.focusPinnedPanel)
                                }
                            }
                        } else {
                            st.lastTapTime = now
                        }
                    }
                    st.pressedCleanly = false
                } else if otherModsDown {
                    st.pressedCleanly = false
                }
                st.wasDown = isModDown
                tapStates[mod] = st
            }

            if (visible || pendingHoldTrigger) && !holdDown {
                pendingHoldTrigger = false
                if !pinned {
                    DispatchQueue.main.async { [weak self] in
                        self?.onAction(.commit)
                    }
                } else if holdDidNavigateWhilePinned {
                    holdDidNavigateWhilePinned = false
                    DispatchQueue.main.async { [weak self] in
                        self?.onAction(.commit)
                    }
                }
            }
            if !holdDown {
                pendingHoldTrigger = false
                holdDidNavigateWhilePinned = false
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .keyUp {
            let upCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if let expected = swallowedKeyUpCode, expected == upCode {
                swallowedKeyUpCode = nil
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        // Any key pressed while any modifier is down disqualifies a clean modifier-only tap
        for mod in TriggerModifier.allCases where flags.contains(mod.cgEventFlag) {
            tapStates[mod]?.pressedCleanly = false
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // Extension global shortcuts
        if !isShiftDown && !isAutoRepeat {
            for (actionID, trigger) in extensionShortcuts {
                if case .combo(let shortcut) = trigger, shortcut.matches(keyCode: keyCode, flags: flags) {
                    holdDidNavigateWhilePinned = false
                    DispatchQueue.main.async { [weak self] in
                        self?.onAction(.performExtensionAction(id: actionID))
                    }
                    return nil
                }
            }
        }

        // Global Launcher hotkey (default Option + Space)
        if bindings.launcherEnabled && !isShiftDown && !isAutoRepeat && bindings.launcherTrigger.matches(keyCode: keyCode, flags: flags) {
            holdDidNavigateWhilePinned = false
            swallowedKeyUpCode = keyCode
            DispatchQueue.main.async { [weak self] in
                self?.onAction(.toggleLauncher)
            }
            return nil
        }

        // Main trigger hotkey ALWAYS switches L1 Apps
        if bindings.trigger.matches(keyCode: keyCode, flags: flags) {
            let forward = !isShiftDown
            pendingHoldTrigger = true
            if visible && pinned {
                holdDidNavigateWhilePinned = true
            }
            DispatchQueue.main.async { [weak self] in
                self?.onAction(.triggerOrStepApp(forward: forward))
            }
            return nil
        }

        guard visible && !isLauncherVisibleProvider() else {
            return Unmanaged.passUnretained(event)
        }

        // When pinned on screen, allow plain navigation keys when Hopgrid itself is active;
        // pass through normal typing when the user is working in another app (unless trigger modifier is held).
        if pinned && !holdDown && !NSApp.isActive {
            return Unmanaged.passUnretained(event)
        }

        // Intercept fixed navigation keys while the switcher is active
        switch keyCode {
        case kVK_Tab:
            // Plain Tab / Shift+Tab when pinned & Hopgrid is focused
            if pinned && NSApp.isActive && !isCommandDown && !isControlDown {
                let forward = !isShiftDown
                DispatchQueue.main.async { [weak self] in
                    self?.onAction(.triggerOrStepApp(forward: forward))
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        case kVK_Escape:
            pendingHoldTrigger = false
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.cancel) }
            return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            pendingHoldTrigger = false
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.commit) }
            return nil
        case kVK_RightArrow:
            if pinned && holdDown { holdDidNavigateWhilePinned = true }
            DispatchQueue.main.async { [weak self] in self?.onAction(.moveHorizontal(delta: 1)) }
            return nil
        case kVK_LeftArrow:
            if pinned && holdDown { holdDidNavigateWhilePinned = true }
            DispatchQueue.main.async { [weak self] in self?.onAction(.moveHorizontal(delta: -1)) }
            return nil
        case kVK_UpArrow:
            if pinned && holdDown { holdDidNavigateWhilePinned = true }
            DispatchQueue.main.async { [weak self] in self?.onAction(.moveVertical(delta: 1)) }
            return nil
        case kVK_DownArrow:
            if pinned && holdDown { holdDidNavigateWhilePinned = true }
            DispatchQueue.main.async { [weak self] in self?.onAction(.moveVertical(delta: -1)) }
            return nil
        default:
            break
        }

        // Dynamic customizable panel action keys
        if keyCode == bindings.cycleWindowKeyCode {
            if pinned && holdDown { holdDidNavigateWhilePinned = true }
            let forward = !isShiftDown
            DispatchQueue.main.async { [weak self] in self?.onAction(.cycleWindow(forward: forward)) }
            return nil
        }
        if keyCode == bindings.closeKeyCode {
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.closeSelectedWindow) }
            return nil
        }
        if keyCode == bindings.minimizeKeyCode {
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.minimizeSelectedWindow) }
            return nil
        }
        if keyCode == bindings.quitAppKeyCode {
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.quitSelectedApp) }
            return nil
        }
        if keyCode == bindings.openSettingsKeyCode {
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.openSettings) }
            return nil
        }
        if supportsPinning && keyCode == bindings.togglePinKeyCode {
            holdDidNavigateWhilePinned = false
            DispatchQueue.main.async { [weak self] in self?.onAction(.togglePin) }
            return nil
        }

        if let handler = extensionKeyHandler {
            // The event tap callback runs on the main run loop.
            if MainActor.assumeIsolated({ handler(keyCode, flags) }) {
                swallowedKeyUpCode = keyCode
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }
}
