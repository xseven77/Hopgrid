import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private final class WindowDragNSView: NSView {
    private var dragStartMouseLocation: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var dragStartWindowSize: NSSize = .zero
    private var isDraggingWindow: Bool = false
    private var isPointerInside: Bool = false
    private var lastSnappedX: Bool = false
    private var lastSnappedY: Bool = false
    private var lastDragScreenID: CGDirectDisplayID?
    private var trackingAreaRef: NSTrackingArea?
    var onHoverChanged: ((Bool) -> Void)?
    var currentTopDownProvider: (() -> Bool)?
    var onNearTopChanged: ((Bool) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        onHoverChanged?(true)
        if !isDraggingWindow {
            NSCursor.openHand.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if isPointerInside && !isDraggingWindow {
            NSCursor.openHand.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isDraggingWindow {
            NSCursor.closedHand.set()
        } else if isPointerInside {
            NSCursor.openHand.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        onHoverChanged?(false)
        if !isDraggingWindow {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        window.makeKey()
        isDraggingWindow = true
        lastSnappedX = false
        lastSnappedY = false
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window.frame.origin
        dragStartWindowSize = window.frame.size
        lastDragScreenID = Self.displayID(for: window.screen)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingWindow, let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseLocation.x
        let dy = current.y - dragStartMouseLocation.y
        var nextOrigin = NSPoint(
            x: dragStartWindowOrigin.x + dx,
            y: dragStartWindowOrigin.y + dy
        )

        // Magnetic snap to active screen edges & horizontal center (multi-monitor aware)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(current) }) ?? window.screen {
            let vf = screen.visibleFrame
            let horizontalPadding: CGFloat = 36
            let verticalPadding: CGFloat = 34
            let cardMinX: CGFloat = horizontalPadding
            let cardMaxX: CGFloat = max(horizontalPadding + 1, window.frame.width - horizontalPadding)
            let cardMidX: CGFloat = window.frame.width / 2
            let cardMinY: CGFloat = verticalPadding
            let cardMaxY: CGFloat = max(verticalPadding + 1, window.frame.height - verticalPadding)

            let snapThreshold: CGFloat = 34
            let centerThreshold: CGFloat = 20
            let edgeInset: CGFloat = 18

            let visMinX = nextOrigin.x + cardMinX
            let visMaxX = nextOrigin.x + cardMaxX
            let visMidX = nextOrigin.x + cardMidX
            let visMinY = nextOrigin.y + cardMinY
            let visMaxY = nextOrigin.y + cardMaxY

            var snappedX = false
            var snappedY = false

            // Horizontal snap: left edge -> right edge -> screen center (strictly symmetric 18pt inset)
            if abs(visMinX - (vf.minX + edgeInset)) < snapThreshold {
                nextOrigin.x = vf.minX + edgeInset - cardMinX
                snappedX = true
            } else if abs(visMaxX - (vf.maxX - edgeInset)) < snapThreshold {
                nextOrigin.x = vf.maxX - edgeInset - cardMaxX
                snappedX = true
            } else if abs(visMidX - vf.midX) < centerThreshold {
                nextOrigin.x = vf.midX - cardMidX
                snappedX = true
            }

            // Vertical snap: bottom edge -> top edge
            if abs(visMinY - (vf.minY + edgeInset)) < snapThreshold {
                nextOrigin.y = vf.minY + edgeInset - cardMinY
                snappedY = true
            } else if abs(visMaxY - (vf.maxY - edgeInset)) < snapThreshold {
                nextOrigin.y = vf.maxY - edgeInset - cardMaxY
                snappedY = true
            }

            // Subtle macOS trackpad alignment haptic on snap entry
            if (snappedX && !lastSnappedX) || (snappedY && !lastSnappedY) {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            lastSnappedX = snappedX
            lastSnappedY = snappedY
        }

        window.setFrame(NSRect(origin: nextOrigin, size: dragStartWindowSize), display: true)

        // If dragged onto a different display, immediately re-assert window on the new display Space
        if let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(current) }) {
            let newDisplayID = Self.displayID(for: activeScreen)
            if newDisplayID != lastDragScreenID {
                lastDragScreenID = newDisplayID
                window.orderFrontRegardless()
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingWindow {
            isDraggingWindow = false
            if let window {
                let current = NSEvent.mouseLocation
                var finalOrigin = window.frame.origin

                // Ensure the visible glass card is cleanly inside the target screen's visibleFrame
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(current) }) ?? window.screen {
                    let vf = screen.visibleFrame
                    let edgeInset: CGFloat = 18
                    let cardMinX: CGFloat = 36
                    let cardMaxX: CGFloat = max(37, dragStartWindowSize.width - 36)
                    let cardMinY: CGFloat = 34
                    let cardMaxY: CGFloat = max(35, dragStartWindowSize.height - 34)

                    let minOriginX = vf.minX + edgeInset - cardMinX
                    let maxOriginX = vf.maxX - edgeInset - cardMaxX
                    if minOriginX <= maxOriginX {
                        finalOrigin.x = min(max(finalOrigin.x, minOriginX), maxOriginX)
                    } else {
                        finalOrigin.x = vf.midX - dragStartWindowSize.width / 2
                    }

                    let minOriginY = vf.minY + edgeInset - cardMinY
                    let maxOriginY = vf.maxY - edgeInset - cardMaxY
                    if minOriginY <= maxOriginY {
                        finalOrigin.y = min(max(finalOrigin.y, minOriginY), maxOriginY)
                    }

                    // Auto-flip layout to top-down when docked near the top edge of the screen
                    let finalVisMaxY = finalOrigin.y + cardMaxY
                    let isNearTopEdge = (vf.maxY - finalVisMaxY) < 120

                    if let wasTopDown = currentTopDownProvider?(), wasTopDown != isNearTopEdge {
                        onNearTopChanged?(isNearTopEdge)
                    }
                }

                window.setFrame(NSRect(origin: finalOrigin, size: dragStartWindowSize), display: true)
                window.orderFrontRegardless()
                if window.canBecomeKey {
                    window.makeKey()
                }
                window.contentView?.needsLayout = true
                window.contentView?.needsDisplay = true
                window.invalidateShadow()
            }
            if isPointerInside {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    private static func displayID(for screen: NSScreen?) -> CGDirectDisplayID? {
        guard let num = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }
}

public struct WindowDragArea: NSViewRepresentable {
    public init(onHoverChanged: ((Bool) -> Void)? = nil, currentTopDownProvider: (() -> Bool)? = nil, onNearTopChanged: ((Bool) -> Void)? = nil) {
        self.onHoverChanged = onHoverChanged
        self.currentTopDownProvider = currentTopDownProvider
        self.onNearTopChanged = onNearTopChanged
    }

    var onHoverChanged: ((Bool) -> Void)? = nil
    var currentTopDownProvider: (() -> Bool)? = nil
    var onNearTopChanged: ((Bool) -> Void)? = nil

    public func makeNSView(context: Context) -> NSView {
        let view = WindowDragNSView()
        view.onHoverChanged = onHoverChanged
        view.currentTopDownProvider = currentTopDownProvider
        view.onNearTopChanged = onNearTopChanged
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let dragView = nsView as? WindowDragNSView {
            dragView.onHoverChanged = onHoverChanged
            dragView.currentTopDownProvider = currentTopDownProvider
            dragView.onNearTopChanged = onNearTopChanged
        }
    }
}

struct SwitcherView: View {
    @ObservedObject var store: SwitcherStore
    @ObservedObject var settings = AppSettings.shared
    var onCardFrameChanged: ((CGRect) -> Void)? = nil
    @State private var isHoveringDragBar: Bool = false
    @State private var displayHighlight = DisplayHighlightController()
    @State private var appHoverIntent = LayerHoverIntent()
    @State private var windowLayerFrame: CGRect = .zero
    @State private var windowHoverIntent = LayerHoverIntent()
    @State private var extensionLayerFrame: CGRect = .zero
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var isTopDown: Bool {
        store.isTopDownLayout
    }

    var body: some View {
        let cardCornerRadius: CGFloat = settings.windowStyle == .liquidGlass ? 28 : 20

        VStack(spacing: 0) {
            if !isTopDown { expandingExtensionLayer }

            VStack(spacing: 12) {
                if isTopDown {
                    footerHints
                    appDockLayer
                    HopgridHairline(inset: 4, opacity: isDark ? 0.09 : 0.065)
                    if let activeApp = store.selectedApp {
                        windowLayer(for: activeApp)
                    }
                } else {
                    if let activeApp = store.selectedApp {
                        windowLayer(for: activeApp)
                    }
                    HopgridHairline(inset: 4, opacity: isDark ? 0.09 : 0.065)
                    appDockLayer
                    footerHints
                }
            }

            if isTopDown { expandingExtensionLayer }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
        .overlay(alignment: .top) {
            if store.isPinned {
                ZStack {
                    WindowDragArea(
                        onHoverChanged: { hovering in
                            withAnimation(.easeInOut(duration: 0.14)) {
                                isHoveringDragBar = hovering
                            }
                        },
                        currentTopDownProvider: { store.isTopDownLayout },
                        onNearTopChanged: { nearTop in
                            var t = Transaction()
                            t.disablesAnimations = true
                            withTransaction(t) {
                                store.isTopDownLayout = nearTop
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Capsule()
                        .fill(Color.primary.opacity(isHoveringDragBar ? (isDark ? 0.55 : 0.42) : (isDark ? 0.30 : 0.22)))
                        .frame(width: isHoveringDragBar ? 64 : 44, height: 4.5)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .contentShape(Rectangle())
                .zIndex(10)
            }
        }
        .hopgridGlassSurface(style: settings.windowStyle, intensity: settings.glassIntensity, isDark: isDark)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        onCardFrameChanged?(geo.frame(in: .named("SwitcherRootSpace")))
                    }
                    .onChange(of: geo.frame(in: .named("SwitcherRootSpace"))) { _, newFrame in
                        onCardFrameChanged?(newFrame)
                    }
            }
        )
        .animation(.easeOut(duration: 0.2), value: settings.windowStyle)
        .animation(nil, value: store.shouldShowExtensionStrip)
        .padding(.horizontal, 36)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTopDown ? .top : .bottom)
        .coordinateSpace(name: "SwitcherRootSpace")
        .onChange(of: highlightedWindowID) { _, id in
            if id != nil, let window = store.selectedWindow {
                displayHighlight.flash(for: window)
            } else {
                displayHighlight.dismiss()
            }
        }
        .onDisappear {
            displayHighlight.dismiss()
            appHoverIntent.reset()
            windowHoverIntent.reset()
        }
        .onChange(of: store.isVisible) { _, _ in
            appHoverIntent.reset()
            windowHoverIntent.reset()
        }
        .onChange(of: store.appGroups.map(\.id)) { _, _ in
            appHoverIntent.reset()
            windowHoverIntent.reset()
        }
        .onChange(of: settings.hoverToSelect) { _, _ in
            appHoverIntent.reset()
            windowHoverIntent.reset()
        }
        .onChange(of: store.selectedApp?.id) { _, _ in windowHoverIntent.reset() }
        .onChange(of: store.selectedApp?.windows.map(\.id)) { _, _ in windowHoverIntent.reset() }
        .onChange(of: store.shouldShowExtensionStrip) { _, _ in windowHoverIntent.reset() }
        .onChange(of: store.focusLevel) { _, level in
            if level != .window { windowHoverIntent.reset() }
        }
        .onChange(of: store.selectionFollowsPointer) { _, followsPointer in
            if !followsPointer {
                appHoverIntent.reset()
                windowHoverIntent.reset()
            }
        }
    }

    private var expandingExtensionLayer: some View {
        let height = store.shouldShowExtensionStrip ? store.extensionStripExtraHeight : 0
        return VStack(spacing: 12) {
            if let extensions = HopgridApplication.extensions {
                if isTopDown { HopgridHairline(inset: 4, opacity: isDark ? 0.09 : 0.065) }
                extensions.makeExtensionStripView(context: store.extensionContext)
                    .frame(height: extensions.extensionStripHeight)
                if !isTopDown { HopgridHairline(inset: 4, opacity: isDark ? 0.09 : 0.065) }
            }
        }
        .padding(isTopDown ? .top : .bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: height, alignment: isTopDown ? .top : .bottom)
        .clipped()
        .allowsHitTesting(store.shouldShowExtensionStrip)
        .accessibilityHidden(!store.shouldShowExtensionStrip)
        .animation(nil, value: height)
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { extensionLayerFrame = geometry.frame(in: .named("SwitcherRootSpace")) }
                .onChange(of: geometry.frame(in: .named("SwitcherRootSpace"))) { _, frame in
                    extensionLayerFrame = frame
                }
        })
        .onHover { inside in
            if inside { windowHoverIntent.reset() }
        }
    }

    private var highlightedWindowID: String? {
        store.isVisible && store.focusLevel == .window ? store.selectedWindow?.id : nil
    }

    // MARK: - L2: Windows of Selected App

    @ViewBuilder
    private func windowLayer(for app: AppGroup) -> some View {
        let isFocused = store.focusLevel == .window

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: app.icon)
                    .resizable()
                    .frame(width: 20, height: 20)

                Text(app.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)

                let realWindowCount = app.windows.filter { !$0.isPlaceholder }.count
                Text(realWindowCount > 0 ? HopgridStrings.format("%d windows", realWindowCount) : HopgridStrings.text("Running in background"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(isDark ? 0.08 : 0.06), in: Capsule())

                if app.windows.count > 1 {
                    let modSymbol = settings.hotkeyBindings.trigger.primaryModifier.symbol
                    let cycleKey = KeyCodeFormatter.compactLabel(for: settings.hotkeyBindings.cycleWindowKeyCode)
                    HStack(spacing: 4) {
                        keycap("\(modSymbol) + \(cycleKey)")
                        Text(HopgridStrings.text("Switch windows"))
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if !store.hasScreenRecordingPermission {
                    Button(action: {
                        PermissionManager.requestScreenRecordingIfNeeded()
                        PermissionManager.openScreenRecordingSettings()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.dashed.badge.record")
                            Text(HopgridStrings.text("Allow screen recording to show live previews"))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.pointerPlain)
                    .pointerCursor()
                }

                if !store.hasAccessibilityPermission {
                    Text(HopgridStrings.text("Accessibility access required"))
                        .font(.system(size: 11))
                        .foregroundStyle(.red.opacity(0.9))
                }
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(app.windows.enumerated()), id: \.element.id) { index, window in
                            let isSelected = index == store.selectedWindowIndex
                            WindowCardView(
                                app: app,
                                window: window,
                                isSelected: isSelected,
                                isWindowLevelFocused: isFocused
                            )
                            .id(window.id)
                            .onContinuousHover(coordinateSpace: .named("SwitcherRootSpace")) { phase in
                                guard settings.hoverToSelect else { return }
                                switch phase {
                                case .active(let point):
                                    windowHoverIntent.move(to: point, index: index,
                                                           selectedIndex: store.selectedWindowIndex,
                                                           target: store.shouldShowExtensionStrip ? extensionLayerFrame : .zero) { selectedIndex in
                                        guard store.isVisible, settings.hoverToSelect else { return }
                                        let previousWindowID = highlightedWindowID
                                        store.selectWindow(at: selectedIndex)
                                        // Re-entering the selected card does not change its ID.
                                        // Restart a completed flash without extending an active one.
                                        if let window = store.selectedWindow, previousWindowID == highlightedWindowID {
                                            displayHighlight.flashIfFinished(for: window)
                                        }
                                    }
                                case .ended:
                                    windowHoverIntent.leave(index: index)
                                }
                            }
                            .materialWaveTap(cornerRadius: 13, isDark: isDark, actionDelay: store.isPinned ? 0 : 0.06) {
                                windowHoverIntent.reset()
                                store.selectWindow(at: index, commitImmediately: true)
                            }
                            .pointerCursor()
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(HorizontalWheelScrolling())
                }
                .onChange(of: store.selectedWindowIndex) { _, newIndex in
                    guard !store.selectionFollowsPointer else { return }
                    if app.windows.indices.contains(newIndex) {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            proxy.scrollTo(app.windows[newIndex].id, anchor: .center)
                        }
                    }
                }
                .onChange(of: store.focusLevel) { _, newLevel in
                    guard !store.selectionFollowsPointer else { return }
                    if newLevel == .window, app.windows.indices.contains(store.selectedWindowIndex) {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            proxy.scrollTo(app.windows[store.selectedWindowIndex].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(height: 224)
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { windowLayerFrame = geometry.frame(in: .named("SwitcherRootSpace")) }
                .onChange(of: geometry.frame(in: .named("SwitcherRootSpace"))) { _, frame in
                    windowLayerFrame = frame
                    appHoverIntent.reset()
                }
        })
        .onHover { inside in
            if inside { appHoverIntent.reset() }
        }
    }

    // MARK: - L1: Grouped App Icons Row

    private var appDockLayer: some View {
        let isFocused = store.focusLevel == .app

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(store.appGroups.enumerated()), id: \.element.id) { index, group in
                        let isSelected = index == store.selectedAppIndex
                        AppIconTile(
                            group: group,
                            isSelected: isSelected,
                            isAppLevelFocused: isFocused,
                            showCountBadge: true
                        )
                        .id(group.id)
                        .onContinuousHover(coordinateSpace: .named("SwitcherRootSpace")) { phase in
                            guard settings.hoverToSelect else { return }
                            switch phase {
                            case .active(let point):
                                appHoverIntent.move(to: point, index: index,
                                                    selectedIndex: store.selectedAppIndex,
                                                    target: windowLayerFrame) { selectedIndex in
                                    guard store.isVisible, settings.hoverToSelect else { return }
                                    store.selectApp(at: selectedIndex)
                                }
                            case .ended:
                                appHoverIntent.leave(index: index)
                            }
                        }
                        .materialWaveTap(cornerRadius: 16, isDark: isDark, actionDelay: store.isPinned ? 0 : 0.06) {
                            appHoverIntent.reset()
                            store.selectApp(at: index)
                            store.commitSelection()
                        }
                        .pointerCursor()
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(HorizontalWheelScrolling())
            }
            .onChange(of: store.selectedAppIndex) { _, newIndex in
                guard !store.selectionFollowsPointer else { return }
                appHoverIntent.reset()
                if store.appGroups.indices.contains(newIndex) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        proxy.scrollTo(store.appGroups[newIndex].id, anchor: .center)
                    }
                }
            }
            .onChange(of: store.focusLevel) { _, newLevel in
                guard !store.selectionFollowsPointer else { return }
                if newLevel == .app, store.appGroups.indices.contains(store.selectedAppIndex) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        proxy.scrollTo(store.appGroups[store.selectedAppIndex].id, anchor: .center)
                    }
                }
            }
        }
        .frame(height: 124)
    }

    private var footerHints: some View {
        let bindings = settings.hotkeyBindings
        let primarySymbol = bindings.trigger.primaryModifier.symbol
        let cycleKey = KeyCodeFormatter.compactLabel(for: bindings.cycleWindowKeyCode)
        let closeKey = KeyCodeFormatter.compactLabel(for: bindings.closeKeyCode)
        let minKey = KeyCodeFormatter.compactLabel(for: bindings.minimizeKeyCode)
        let quitKey = KeyCodeFormatter.compactLabel(for: bindings.quitAppKeyCode)
        let settingsKey = KeyCodeFormatter.compactLabel(for: bindings.openSettingsKeyCode)
        let pinKey = KeyCodeFormatter.compactLabel(for: bindings.togglePinKeyCode)

        return HStack(spacing: 10) {
            hintChips([bindings.trigger.compactDisplay], HopgridStrings.text("Switch apps"))
            hintChips(["\(primarySymbol) + \(cycleKey)"], HopgridStrings.text("Switch windows"))
            hintChips(["↑", "↓"], HopgridStrings.text("Change level"))
            hintChips(["←", "→"], HopgridStrings.text("Select item"))
            hintChips([closeKey, minKey, quitKey], HopgridStrings.text("Close / Minimize / Quit"))
            Spacer()

            if !store.isPinned {
                hintChips([bindings.trigger.holdModifierHint], HopgridStrings.text("Focus"))
                hintChips(["Esc"], HopgridStrings.text("Cancel"))
            }

            MaterialWavePill(
                isAccent: false,
                isDark: isDark,
                actionDelay: 0.08,
                action: { store.handle(.openSettings) }
            ) {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(HopgridStrings.text("Settings"))
                    keycap(settingsKey)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
            }
            .help(HopgridStrings.format("Open Hopgrid Settings (%@ + %@)", primarySymbol, settingsKey))

            if HopgridApplication.extensions != nil {
                MaterialWavePill(
                    isAccent: store.isPinned,
                    isDark: isDark,
                    actionDelay: store.isPinned ? 0.08 : 0,
                    action: { store.togglePin() }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: store.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 12)
                        Text(HopgridStrings.text("Pin"))
                        keycap(pinKey)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                }
                .help(store.isPinned
                      ? HopgridStrings.format("Unpin and hide panel (%@ + %@ / double-tap %@)", primarySymbol, pinKey, primarySymbol)
                      : HopgridStrings.format("Pin panel on screen (%@)", pinKey))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(height: 24)
    }

    private func hintChips(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 3) {
                ForEach(keys, id: \.self) { key in
                    keycap(key)
                }
            }
            Text(label)
        }
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Color.primary.opacity(isDark ? 0.11 : 0.07),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
    }
}

private struct MaterialWavePill<Content: View>: View {
    let isAccent: Bool
    let isDark: Bool
    let actionDelay: TimeInterval
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovering: Bool = false
    @State private var wavePoint: CGPoint = .zero
    @State private var waveScale: CGFloat = 0.05
    @State private var waveOpacity: Double = 0
    @State private var waveID: Int = 0

    var body: some View {
        content()
            .foregroundStyle(isAccent ? Color.white : .primary.opacity(0.88))
            .background(
                ZStack {
                    Capsule()
                        .fill(
                            isAccent
                                ? Color.accentColor
                                : Color.primary.opacity(
                                    isHovering
                                        ? (isDark ? 0.16 : 0.11)
                                        : (isDark ? 0.10 : 0.06)
                                )
                        )

                    GeometryReader { geo in
                        let maxDim = max(geo.size.width, geo.size.height) * 2.2
                        Circle()
                            .fill(isAccent ? Color.white : Color.primary)
                            .frame(width: maxDim, height: maxDim)
                            .scaleEffect(waveScale)
                            .opacity(waveOpacity)
                            .position(wavePoint)
                            .id(waveID)
                            .allowsHitTesting(false)
                    }
                    .clipShape(Capsule())
                }
            )
            .animation(.easeInOut(duration: 0.14), value: isAccent)
            .animation(.easeInOut(duration: 0.12), value: isHovering)
            .contentShape(Capsule())
            .pointerCursor()
            .onHover { hovering in
                isHovering = hovering
            }
            .gesture(
                SpatialTapGesture(coordinateSpace: .local)
                    .onEnded { value in
                        triggerWave(at: value.location)
                        if actionDelay > 0 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + actionDelay) {
                                action()
                            }
                        } else {
                            action()
                        }
                    }
            )
    }

    private func triggerWave(at point: CGPoint) {
        waveID += 1
        wavePoint = point
        waveScale = 0.05
        waveOpacity = isAccent ? 0.36 : (isDark ? 0.28 : 0.20)

        withAnimation(.easeOut(duration: 0.38)) {
            waveScale = 1.0
            waveOpacity = 0.0
        }
    }
}

private struct WindowCardView: View {
    let app: AppGroup
    let window: WindowItem
    let isSelected: Bool
    let isWindowLevelFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var isStrongFocus: Bool { isSelected && isWindowLevelFocused }
    private let previewHeight: CGFloat = 148

    private var realAspectRatio: CGFloat {
        if let cgImage = window.thumbnail, cgImage.width > 0, cgImage.height > 0 {
            return CGFloat(cgImage.width) / CGFloat(cgImage.height)
        }
        if window.frame.width > 1, window.frame.height > 1 {
            return window.frame.width / window.frame.height
        }
        return 16.0 / 10.0
    }

    private var previewWidth: CGFloat {
        let rawWidth = previewHeight * realAspectRatio
        return min(max(rawWidth, 100), 330)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let cgImage = window.thumbnail {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: previewWidth, height: previewHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .shadow(color: .black.opacity(isDark ? 0.38 : 0.16), radius: 6, y: 2)
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color.white.opacity(isSelected ? 0.12 : 0.06), Color.black.opacity(0.24)]
                                    : [Color.black.opacity(isSelected ? 0.06 : 0.04), Color.black.opacity(0.09)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            VStack(spacing: 6) {
                                HStack(spacing: 4) {
                                    Circle().fill(Color.red.opacity(0.65)).frame(width: 6, height: 6)
                                    Circle().fill(Color.yellow.opacity(0.65)).frame(width: 6, height: 6)
                                    Circle().fill(Color.green.opacity(0.65)).frame(width: 6, height: 6)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.top, 7)

                                Spacer()
                                Image(nsImage: app.icon)
                                    .resizable()
                                    .frame(width: 38, height: 38)
                                    .opacity(0.9)
                                Spacer()
                            }
                        )
                }

                if window.isMinimized || window.isFullscreen || window.isPlaceholder {
                    VStack {
                        HStack {
                            Spacer()
                            Text(window.isPlaceholder ? HopgridStrings.text("Running in background") : (window.isMinimized ? HopgridStrings.text("Minimized") : HopgridStrings.text("Full screen")))
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (window.isPlaceholder ? Color.accentColor.opacity(0.72) : Color.black.opacity(0.58)),
                                    in: Capsule()
                                )
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }
                    .padding(6)
                }
            }
            .frame(width: previewWidth, height: previewHeight)

            Text(window.displayTitle)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: previewWidth, alignment: .leading)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    isStrongFocus
                        ? Color.accentColor.opacity(isDark ? 0.26 : 0.16)
                        : (isSelected ? Color.primary.opacity(isDark ? 0.10 : 0.07) : Color.primary.opacity(isDark ? 0.04 : 0.035))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isStrongFocus
                        ? Color.accentColor
                        : (isSelected ? Color.primary.opacity(0.28) : Color.primary.opacity(isDark ? 0.10 : 0.08)),
                    lineWidth: isStrongFocus ? 2.4 : 1
                )
        )
        .shadow(color: isStrongFocus ? Color.accentColor.opacity(0.32) : .clear, radius: 8, y: 2)
        .scaleEffect(isStrongFocus ? 1.025 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.82), value: isStrongFocus)
    }
}

private struct AppIconTile: View {
    let group: AppGroup
    let isSelected: Bool
    let isAppLevelFocused: Bool
    let showCountBadge: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var isStrongFocus: Bool { isSelected && isAppLevelFocused }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: group.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 76, height: 76)

                let realCount = group.windows.filter { !$0.isPlaceholder }.count
                if showCountBadge && realCount > 1 {
                    Text("\(realCount)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(isStrongFocus ? Color.accentColor : Color.black.opacity(0.65))
                        )
                        .offset(x: 4, y: -2)
                }
            }

            Text(group.name)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .frame(width: 88)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    isStrongFocus
                        ? Color.primary.opacity(isDark ? 0.06 : 0.035)
                        : (isSelected ? Color.primary.opacity(isDark ? 0.035 : 0.02) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isStrongFocus
                        ? Color.accentColor
                        : (isSelected ? Color.primary.opacity(0.22) : Color.clear),
                    lineWidth: isStrongFocus ? 2.2 : 1.1
                )
        )
        .scaleEffect(isStrongFocus ? 1.05 : (isSelected ? 1.02 : 1.0))
        .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isStrongFocus)
    }
}
