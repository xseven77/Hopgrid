import CoreGraphics
import Foundation
import ScreenCaptureKit

actor ThumbnailEngine {
    private var cache: [CGWindowID: CGImage] = [:]
    private var inFlight: Set<CGWindowID> = []

    func cachedThumbnail(for windowID: CGWindowID) -> CGImage? {
        guard windowID != 0 else { return nil }
        return cache[windowID]
    }

    func captureThumbnails(for windowIDs: [CGWindowID]) async -> [CGWindowID: CGImage] {
        let validIDs = Set(windowIDs.filter { $0 != 0 })
        guard !validIDs.isEmpty else { return [:] }
        guard PermissionManager.isScreenRecordingGranted else { return [:] }

        let targetIDs = validIDs.subtracting(inFlight)
        guard !targetIDs.isEmpty else { return [:] }
        inFlight.formUnion(targetIDs)
        defer { inFlight.subtract(targetIDs) }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let scWindowsByID = Dictionary(
                content.windows.map { ($0.windowID, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            var captured: [CGWindowID: CGImage] = [:]
            await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
                for wid in targetIDs {
                    guard let scWindow = scWindowsByID[wid] else { continue }
                    group.addTask {
                        let image = await Self.captureSingle(scWindow: scWindow)
                        return (wid, image)
                    }
                }

                for await (wid, image) in group {
                    if let image {
                        captured[wid] = image
                    }
                }
            }

            for (wid, image) in captured {
                cache[wid] = image
            }
            return captured
        } catch {
            return [:]
        }
    }

    func pruneCache(keeping validWindowIDs: Set<CGWindowID>) {
        cache = cache.filter { validWindowIDs.contains($0.key) }
    }

    private static func captureSingle(scWindow: SCWindow) async -> CGImage? {
        let frame = scWindow.frame
        guard frame.width > 1, frame.height > 1 else { return nil }

        let maxDimension: CGFloat = 680
        let scale = min(maxDimension / frame.width, maxDimension / frame.height, 1.0)
        let targetWidth = max(120, Int((frame.width * scale).rounded()))
        let targetHeight = max(120, Int((frame.height * scale).rounded()))

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.width = targetWidth
        config.height = targetHeight
        config.scalesToFit = true
        config.showsCursor = false

        return try? await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
    }
}
