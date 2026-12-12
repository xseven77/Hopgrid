import AppKit
import ApplicationServices
import Foundation

enum FocusLevel: Equatable {
    case app
    case window
    case `extension`
}

public struct WindowItem: Identifiable {
    public let id: String
    let windowID: CGWindowID
    let ownerPID: pid_t
    public let title: String
    let axElement: AXUIElement?
    let isMinimized: Bool
    let isFullscreen: Bool
    let isPlaceholder: Bool
    let frame: CGRect
    var thumbnail: CGImage?

    init(
        id: String,
        windowID: CGWindowID,
        ownerPID: pid_t,
        title: String,
        axElement: AXUIElement?,
        isMinimized: Bool,
        isFullscreen: Bool,
        isPlaceholder: Bool = false,
        frame: CGRect,
        thumbnail: CGImage?
    ) {
        self.id = id
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.title = title
        self.axElement = axElement
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.isPlaceholder = isPlaceholder
        self.frame = frame
        self.thumbnail = thumbnail
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? HopgridStrings.text("Untitled window") : trimmed
    }
}

public struct AppGroup: Identifiable {
    public let id: pid_t
    public let pid: pid_t
    let bundleIdentifier: String?
    let name: String
    let icon: NSImage
    let runningApp: NSRunningApplication
    public var windows: [WindowItem]
}
