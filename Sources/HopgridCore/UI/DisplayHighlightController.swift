import AppKit
import QuartzCore

@MainActor
final class DisplayHighlightController {
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func flashIfFinished(for window: WindowItem) {
        guard panel == nil else { return }
        flash(for: window)
    }

    func flash(for window: WindowItem) {
        dismiss()
        guard !window.isPlaceholder else { return }
        var frame = window.frame
        if let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, window.windowID) as? [[String: Any]])?.first,
           let bounds = info[kCGWindowBounds as String] as? NSDictionary,
           let currentFrame = CGRect(dictionaryRepresentation: bounds) {
            frame = currentFrame
        }
        let screens = NSScreen.screens
        let displayFrames = screens.map { screen -> CGRect in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return .null }
            return CGDisplayBounds(number.uint32Value)
        }
        guard let index = Self.screenIndex(for: frame, in: displayFrames) else { return }
        let screen = screens[index]
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.animationBehavior = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isExcludedFromWindowsMenu = true
        panel.sharingType = .none
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let border = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        border.wantsLayer = true
        border.layer?.borderWidth = 8
        border.layer?.borderColor = NSColor(srgbRed: 1, green: 91.0 / 255, blue: 87.0 / 255, alpha: 1).cgColor
        panel.contentView = border
        panel.setFrame(screen.frame, display: true, animate: false)
        self.panel = panel
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, NSNumber(value: 0.8 / 1.4), 1]
        fade.duration = 1.4
        fade.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut)]
        border.layer?.opacity = 0
        border.layer?.add(fade, forKey: "displayHighlight")
        CATransaction.commit()
        panel.orderFrontRegardless()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// WindowServer coordinates share the same origin as CGDisplayBounds on every display.
    static func screenIndex(for windowFrame: CGRect, in displayFrames: [CGRect]) -> Int? {
        guard !windowFrame.isEmpty, !windowFrame.isInfinite, !windowFrame.isNull else { return nil }
        var bestIndex: Int?
        var largestArea: CGFloat = 0
        for (index, frame) in displayFrames.enumerated() {
            let intersection = windowFrame.intersection(frame)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > largestArea {
                largestArea = area
                bestIndex = index
            }
        }
        return bestIndex
    }
}
