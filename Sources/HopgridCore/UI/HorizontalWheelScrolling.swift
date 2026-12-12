import AppKit
import SwiftUI

/// Attach inside a horizontal scroll view so vertical wheel input uses native scrolling.
public struct HorizontalWheelScrolling: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        HorizontalWheelView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}
}

final class HorizontalWheelView: NSView {
    private var eventMonitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        guard window != nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let scrollView = self.enclosingScrollView,
                  event.window === self.window,
                  !self.isHiddenOrHasHiddenAncestor,
                  scrollView.visibleRect.contains(scrollView.convert(event.locationInWindow, from: nil)),
                  let horizontalEvent = Self.horizontalEvent(from: event) else { return event }
            scrollView.scrollWheel(with: horizontalEvent)
            return nil
        }
    }

    deinit {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
    }

    static func horizontalEvent(from event: NSEvent) -> NSEvent? {
        // Leave native horizontal and diagonal gestures to the scroll view.
        guard event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              let original = event.cgEvent, let translated = original.copy() else { return nil }
        // Preserve line, fixed-point and precise pixel deltas, including their signs.
        for (vertical, horizontal) in [
            (CGEventField.scrollWheelEventDeltaAxis1, CGEventField.scrollWheelEventDeltaAxis2),
            (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2),
            (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2)
        ] {
            translated.setIntegerValueField(horizontal, value: original.getIntegerValueField(vertical))
            translated.setIntegerValueField(vertical, value: 0)
        }
        return NSEvent(cgEvent: translated)
    }
}
