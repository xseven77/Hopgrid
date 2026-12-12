import Foundation
import CoreGraphics

/// Keeps the current selection while the pointer travels toward the next layer.
@MainActor
final class LayerHoverIntent {
    private var origin: CGPoint?
    private var previousPoint: CGPoint?
    private var pendingIndex: Int?
    private var hoveredIndex: Int?
    private var pendingTask: Task<Void, Never>?

    func move(to point: CGPoint, index: Int, selectedIndex: Int, target: CGRect,
              select: @escaping (Int) -> Void) {
        let isEntering = hoveredIndex != index
        hoveredIndex = index
        let previous = previousPoint
        previousPoint = point
        if index == selectedIndex {
            cancelPending()
            origin = point
            if isEntering { select(index) }
            return
        }
        if let origin, let previous,
           Self.isTravelingTowardTarget(point, from: origin, previous: previous, target: target) {
            guard pendingIndex != index else { return }
            cancelPending()
            pendingIndex = index
            pendingTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, self.pendingIndex == index else { return }
                self.cancelPending()
                self.origin = self.previousPoint
                select(index)
            }
            return
        }
        cancelPending()
        origin = point
        select(index)
    }

    func leave(index: Int) {
        if hoveredIndex == index { hoveredIndex = nil }
        if pendingIndex == index { cancelPending() }
    }

    func reset() {
        cancelPending()
        hoveredIndex = nil
        origin = nil
        previousPoint = nil
    }

    private func cancelPending() {
        pendingTask?.cancel()
        pendingTask = nil
        pendingIndex = nil
    }

    static func isTravelingTowardTarget(_ point: CGPoint, from origin: CGPoint,
                                         previous: CGPoint, target: CGRect) -> Bool {
        guard !target.isEmpty, !target.contains(origin) else { return false }
        let edgeY = origin.y < target.minY ? target.minY : target.maxY
        let distance = edgeY - origin.y
        guard distance != 0, (point.y - previous.y) * distance > 0 else { return false }
        let progress = (point.y - origin.y) / distance
        guard progress > 0, progress <= 1 else { return false }
        let left = origin.x + (target.minX - origin.x) * progress
        let right = origin.x + (target.maxX - origin.x) * progress
        return point.x >= left && point.x <= right
    }
}
