import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Opt in a custom panel without exposing transient overlays in the switcher.
@MainActor public protocol SwitchablePanelDelegate: NSWindowDelegate {
    func closeFromSwitcher()
}

final class WindowDiscovery {
    private var mruPIDs: [pid_t] = []
    private var mruWindowIDs: [CGWindowID] = []
    private let mruLock = NSLock()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var windowObservers: [NSObjectProtocol] = []
    var onWorkspaceChanged: (() -> Void)?

    init() {
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            recordActivation(pid: frontmost.processIdentifier)
        }
        let nc = NSWorkspace.shared.notificationCenter
        let activateObs = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.recordActivation(pid: app.processIdentifier)
            }
            self?.onWorkspaceChanged?()
        }
        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onWorkspaceChanged?()
        }
        let terminateObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.onWorkspaceChanged?()
        }
        workspaceObservers = [activateObs, launchObs, terminateObs]
        windowObservers = [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                           NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let window = note.object as? NSWindow, Self.isUserWindow(window) else { return }
                    if name == NSWindow.didBecomeKeyNotification, window.windowNumber > 0 {
                        self?.recordActivation(pid: getpid(), windowID: CGWindowID(window.windowNumber))
                    }
                    self?.onWorkspaceChanged?()
                }
            }
        }
    }

    deinit {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    func recordActivation(pid: pid_t, windowID: CGWindowID? = nil) {
        mruLock.lock()
        defer { mruLock.unlock() }
        mruPIDs.removeAll { $0 == pid }
        mruPIDs.insert(pid, at: 0)
        if let wid = windowID, wid != 0 {
            mruWindowIDs.removeAll { $0 == wid }
            mruWindowIDs.insert(wid, at: 0)
        }
    }

    @MainActor private static func isUserWindow(_ window: NSWindow) -> Bool {
        if window is NSPanel { return window.delegate is SwitchablePanelDelegate }
        return window.styleMask.contains([.titled, .closable]) && window.parent == nil && !window.isSheet
    }

    @MainActor private func ownWindows() -> [WindowItem] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSApp.windows.compactMap { window in
            guard Self.isUserWindow(window), window.windowNumber > 0,
                  window.isVisible || window.isMiniaturized else { return nil }
            let id = CGWindowID(window.windowNumber)
            var frame = window.frame
            frame.origin.y = top - frame.maxY
            return WindowItem(id: "local-\(id)", windowID: id, ownerPID: getpid(),
                              title: window.title, axElement: nil, isMinimized: window.isMiniaturized,
                              isFullscreen: window.styleMask.contains(.fullScreen), frame: frame, thumbnail: nil)
        }
    }

    @MainActor private func localWindow(_ item: WindowItem) -> NSWindow? {
        guard let window = NSApp.window(withWindowNumber: Int(item.windowID)),
              Self.isUserWindow(window), window.isVisible || window.isMiniaturized else { return nil }
        return window
    }

    @MainActor func fetchAppGroups(excludedBundleIDs: Set<String> = []) -> [AppGroup] {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSWorkspace.shared.runningApplications.filter { app in
            (app.processIdentifier == selfPID || app.activationPolicy == .regular) &&
            !app.isTerminated &&
            !(app.bundleIdentifier.map { excludedBundleIDs.contains($0) } ?? false)
        }

        let cgWindowsByPID = fetchCGWindowsByPID()
        let axTrusted = PermissionManager.isAccessibilityTrusted

        var groups: [AppGroup] = []
        for app in runningApps {
            let pid = app.processIdentifier
            let name = app.localizedName ?? "Unknown"
            let icon = app.icon ?? NSWorkspace.shared.icon(forFile: "/Applications")
            let bundleID = app.bundleIdentifier

            var windows: [WindowItem] = []
            if pid == selfPID {
                windows = ownWindows()
            } else if axTrusted {
                windows = fetchAXWindows(for: pid, cgLookup: cgWindowsByPID[pid] ?? [:])
                if windows.isEmpty {
                    // Running regular app with all windows closed (e.g., Calendar, WeChat):
                    // show a clean "background running" reopen card instead of mislabeling as minimized.
                    windows = [
                        WindowItem(
                            id: "reopen-\(pid)",
                            windowID: 0,
                            ownerPID: pid,
                            title: HopgridStrings.text("Running in background · Select to reopen"),
                            axElement: nil,
                            isMinimized: false,
                            isFullscreen: false,
                            isPlaceholder: true,
                            frame: CGRect(x: 0, y: 0, width: 160, height: 100),
                            thumbnail: nil
                        )
                    ]
                }
            } else if let cgList = cgWindowsByPID[pid], !cgList.isEmpty {
                windows = cgList.values
                    .sorted { $0.order < $1.order }
                    .map { info in
                        WindowItem(
                            id: "cg-\(info.windowID)",
                            windowID: info.windowID,
                            ownerPID: pid,
                            title: info.title.isEmpty ? name : info.title,
                            axElement: nil,
                            isMinimized: !info.isOnScreen,
                            isFullscreen: false,
                            frame: info.bounds,
                            thumbnail: nil
                        )
                    }
            }

            guard !windows.isEmpty else { continue }

            let mruWindows = currentMRUWindows()
            if !mruWindows.isEmpty {
                windows.sort { lhs, rhs in
                    let lIdx = mruWindows.firstIndex(of: lhs.windowID) ?? Int.max
                    let rIdx = mruWindows.firstIndex(of: rhs.windowID) ?? Int.max
                    return lIdx < rIdx
                }
            }

            groups.append(
                AppGroup(
                    id: pid,
                    pid: pid,
                    bundleIdentifier: bundleID,
                    name: name,
                    icon: icon,
                    runningApp: app,
                    windows: windows
                )
            )
        }

        let mruSnapshot = currentMRUOrder()
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        groups.sort { lhs, rhs in
            let lFront = lhs.pid == frontmostPID
            let rFront = rhs.pid == frontmostPID
            if lFront != rFront { return lFront }

            let lIdx = mruSnapshot.firstIndex(of: lhs.pid) ?? Int.max
            let rIdx = mruSnapshot.firstIndex(of: rhs.pid) ?? Int.max
            if lIdx != rIdx {
                return lIdx < rIdx
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return groups
    }

    @MainActor func focus(app: AppGroup, window: WindowItem?) {
        recordActivation(pid: app.pid, windowID: window?.windowID)

        if app.runningApp.isHidden {
            app.runningApp.unhide()
        }

        if app.pid == getpid() {
            guard let window = window ?? app.windows.first, let target = localWindow(window) else { return }
            if target.isMiniaturized { target.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
            return
        }

        // For apps running in background with no open windows (e.g. WeChat, Calendar after Cmd+W),
        // send macOS reopen via NSWorkspace.openApplication so the app reopens its main window!
        if window == nil || window?.isPlaceholder == true || window?.axElement == nil {
            if let bundleURL = app.runningApp.bundleURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in }
            }
            app.runningApp.activate()
            return
        }

        var wasMinimized = window?.isMinimized ?? false
        if let axWindow = window?.axElement {
            let liveMinimized = copyBoolAttribute(axWindow, attribute: kAXMinimizedAttribute) ?? false
            if liveMinimized || wasMinimized {
                wasMinimized = true
                AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        }

        let axApp = AXUIElementCreateApplication(app.pid)
        AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)

        if !app.runningApp.activate(), let bundleURL = app.runningApp.bundleURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in }
        }

        if wasMinimized, let axWindow = window?.axElement {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                _ = app.runningApp.activate()
            }
        }
    }

    @MainActor func close(window: WindowItem) {
        if window.ownerPID == getpid() {
            guard let target = localWindow(window) else { return }
            if let delegate = target.delegate as? SwitchablePanelDelegate {
                delegate.closeFromSwitcher()
            } else {
                target.performClose(nil)
            }
            return
        }
        guard let axWindow = window.axElement else { return }
        var closeButtonRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axWindow, kAXCloseButtonAttribute as CFString, &closeButtonRef)
        if err == .success, let button = closeButtonRef {
            AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
        }
    }

    @MainActor func minimize(window: WindowItem) -> Bool {
        if window.ownerPID == getpid() {
            guard let target = localWindow(window), target.styleMask.contains(.miniaturizable) else { return false }
            target.miniaturize(nil)
            return true
        }
        guard let axWindow = window.axElement else { return false }
        return AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    @MainActor func unminimize(app: AppGroup, window: WindowItem) {
        if window.ownerPID == getpid() {
            focus(app: app, window: window)
            return
        }
        guard let axWindow = window.axElement else { return }
        AXUIElementSetAttributeValue(axWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(axWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(axWindow, kAXRaiseAction as CFString)
        if app.runningApp.isHidden {
            app.runningApp.unhide()
        }
        app.runningApp.activate()
    }

    func quit(app: AppGroup) {
        guard app.pid != getpid() else { return }
        _ = app.runningApp.terminate()
    }

    // MARK: - Private Helpers

    private struct CGWindowInfoRecord {
        let windowID: CGWindowID
        let title: String
        let bounds: CGRect
        let isOnScreen: Bool
        let order: Int
    }

    private func currentMRUOrder() -> [pid_t] {
        mruLock.lock()
        defer { mruLock.unlock() }
        return mruPIDs
    }

    private func currentMRUWindows() -> [CGWindowID] {
        mruLock.lock()
        defer { mruLock.unlock() }
        return mruWindowIDs
    }

    private func fetchCGWindowsByPID() -> [pid_t: [CGWindowID: CGWindowInfoRecord]] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }

        var result: [pid_t: [CGWindowID: CGWindowInfoRecord]] = [:]
        for (index, dict) in rawList.enumerated() {
            guard
                let layer = dict[kCGWindowLayer as String] as? Int, layer == 0,
                let pid = dict[kCGWindowOwnerPID as String] as? pid_t,
                let wid = dict[kCGWindowNumber as String] as? CGWindowID,
                let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict),
                bounds.width >= 80, bounds.height >= 60
            else {
                continue
            }

            let alpha = (dict[kCGWindowAlpha as String] as? Double) ?? 1.0
            if alpha <= 0.01 { continue }

            let title = (dict[kCGWindowName as String] as? String) ?? ""
            let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? Bool) ?? false

            // Skip off-screen titleless helper/popup windows (e.g. Chrome omnibox dropdown)
            if !isOnScreen && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }

            let record = CGWindowInfoRecord(
                windowID: wid,
                title: title,
                bounds: bounds,
                isOnScreen: isOnScreen,
                order: index
            )
            result[pid, default: [:]][wid] = record
        }
        return result
    }

    private func fetchAXWindows(for pid: pid_t, cgLookup: [CGWindowID: CGWindowInfoRecord]) -> [WindowItem] {
        let appAX = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appAX, 0.15)

        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &value)
        guard result == .success, let axWindows = value as? [AXUIElement] else {
            return []
        }

        var items: [WindowItem] = []
        var seenWindowIDs = Set<CGWindowID>()

        for (idx, axWin) in axWindows.enumerated() {
            let role = copyStringAttribute(axWin, attribute: kAXRoleAttribute)
            if role != kAXWindowRole { continue }

            // Strictly allow only real standard windows or dialogs (exclude floating/omnibox/helper popups)
            guard let subrole = copyStringAttribute(axWin, attribute: kAXSubroleAttribute),
                  subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole else {
                continue
            }

            // Exclude auxiliary windows that have neither standard window buttons nor a title
            let axTitle = copyStringAttribute(axWin, attribute: kAXTitleAttribute) ?? ""
            let hasWindowChrome = hasAttribute(axWin, attribute: kAXCloseButtonAttribute)
                || hasAttribute(axWin, attribute: kAXMinimizeButtonAttribute)
            if !hasWindowChrome && axTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }

            var wid: CGWindowID = 0
            _ = _AXUIElementGetWindow(axWin, &wid)
            if wid != 0 {
                if seenWindowIDs.contains(wid) { continue }
                seenWindowIDs.insert(wid)
            }

            let size = copySizeAttribute(axWin)
            if size.width < 120 || size.height < 80 { continue }

            let position = copyPointAttribute(axWin)
            let cgTitle = wid != 0 ? (cgLookup[wid]?.title ?? "") : ""
            let title = !axTitle.isEmpty ? axTitle : cgTitle

            let isMinimized = copyBoolAttribute(axWin, attribute: kAXMinimizedAttribute) ?? false
            let isFullscreen = copyBoolAttribute(axWin, attribute: "AXFullScreen") ?? false

            items.append(
                WindowItem(
                    id: wid != 0 ? "ax-\(wid)" : "ax-\(pid)-\(idx)",
                    windowID: wid,
                    ownerPID: pid,
                    title: title,
                    axElement: axWin,
                    isMinimized: isMinimized,
                    isFullscreen: isFullscreen,
                    frame: CGRect(origin: position, size: size),
                    thumbnail: nil
                )
            )
        }

        return items
    }

    private func copyStringAttribute(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func hasAttribute(_ element: AXUIElement, attribute: String) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success && value != nil
    }

    private func copyBoolAttribute(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? Bool
    }

    private func copySizeAttribute(_ element: AXUIElement) -> CGSize {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let axValue = value else {
            return .zero
        }
        var size = CGSize.zero
        AXValueGetValue(axValue as! AXValue, .cgSize, &size)
        return size
    }

    private func copyPointAttribute(_ element: AXUIElement) -> CGPoint {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let axValue = value else {
            return .zero
        }
        var point = CGPoint.zero
        AXValueGetValue(axValue as! AXValue, .cgPoint, &point)
        return point
    }
}
