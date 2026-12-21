import AppKit
import Common

// Keeps tiles from overlapping when an app refuses to shrink below its own minimum size.
// macOS doesn't expose a window's minimum size, so RSpace learns it: after laying out a tile,
// it reads the window's actual size back, and when the window stayed bigger than its tile,
// the next layout gives that tile enough room and takes the space from its siblings.

/// Differences up to this size are rounding, not a minimum size
let tileSizeTolerance: CGFloat = 2
/// Time for asynchronous apps (Electron, etc.) to apply the requested size before it's read back
private let tileFitCheckDelay: Duration = .milliseconds(300)
/// Second look before learning a new minimum, for apps that are slow to apply a smaller size
private let tileFitConfirmDelay: Duration = .milliseconds(700)

/// Distributes `total` among tiles in proportion to `weights`, but never below `minimums`.
/// Tiles that would end up below their minimum get exactly their minimum, and the rest is shared by the others.
/// When the minimums don't fit in `total`, returns `weights` unchanged, so overlapping is unavoidable.
func fitTileSizes(weights: [CGFloat], minimums: [CGFloat], total: CGFloat) -> [CGFloat] {
    guard minimums.contains(where: { $0 > 0 }), minimums.reduce(0, +) <= total else { return weights }
    var fixed = Set<Int>()
    while true {
        let flexible = weights.indices.filter { !fixed.contains($0) }
        let free = total - fixed.map { minimums[$0] }.reduce(0, +)
        let flexibleWeight = flexible.map { max(weights[$0], 0) }.reduce(0, +)
        var sizes = weights
        for i in fixed { sizes[i] = minimums[i] }
        for i in flexible {
            sizes[i] = flexibleWeight > 0 ? max(weights[i], 0) * free / flexibleWeight : free / CGFloat(flexible.count)
        }
        let violated = flexible.filter { sizes[$0] < minimums[$0] }
        if violated.isEmpty { return sizes }
        fixed.formUnion(violated)
    }
}

extension TreeNode {
    /// The smallest length this node can take along `orientation` without any window overflowing its tile
    @MainActor
    func minTileLength(_ orientation: Orientation, innerGap: CGFloat, accordionPadding: CGFloat) -> CGFloat {
        switch nodeCases {
            case .window(let window):
                return orientation == .h ? window.minTileSize.width : window.minTileSize.height
            case .tilingContainer(let container):
                let children = container.inhabitedChildren
                if children.isEmpty { return 0 }
                let minimums = children.map { $0.minTileLength(orientation, innerGap: innerGap, accordionPadding: accordionPadding) }
                if container.orientation != orientation { return minimums.max() ?? 0 }
                return switch container.layout {
                    case .tiles: minimums.reduce(0, +) + innerGap * CGFloat(children.count - 1)
                    case .accordion: (minimums.max() ?? 0) + (children.count > 1 ? 2 * accordionPadding : 0)
                }
            default:
                return 0
        }
    }
}

extension Window {
    /// Updates `minTileSize` from a frame request and the size the app actually took.
    /// Returns true when the learned minimum changed.
    @MainActor
    func learnMinTileSize(requested: CGSize, actual: CGSize) -> Bool {
        let old = minTileSize
        minTileSize = CGSize(
            width: learnedMinimum(old.width, requested: requested.width, actual: actual.width),
            height: learnedMinimum(old.height, requested: requested.height, actual: actual.height),
        )
        return minTileSize != old
    }

    /// Schedules a check that the window really fits the tile it was just given
    @MainActor
    func verifyTileFitIfNeeded(_ requested: CGSize) {
        guard lastRequestedTileSize != requested else { return }
        lastRequestedTileSize = requested
        tileFitTask?.cancel()
        if isUnitTest { return }
        tileFitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: tileFitCheckDelay)
            guard let self, !Task.isCancelled else { return }
            await self.checkTileFit(requested)
        }
    }

    @MainActor
    func checkTileFit(_ requested: CGSize) async {
        guard var actual = await readTiledSize(requested) else { return }
        if overflows(actual, requested) {
            // Slow apps may still be shrinking. Confirm before trusting a new minimum,
            // otherwise the window's old size could be learned as its minimum for good.
            if !isUnitTest { try? await Task.sleep(for: tileFitConfirmDelay) }
            guard !Task.isCancelled, let confirmed = await readTiledSize(requested) else { return }
            actual = confirmed
        }
        if learnMinTileSize(requested: requested, actual: actual) {
            placementLearner.minimumSizeLearned(self)
            if !isUnitTest { scheduleCancellableCompleteRefreshSession(.windowMinimumSize) }
        }
    }

    /// Reads the window's size, or nil when the window is no longer tiled at `requested`
    @MainActor
    private func readTiledSize(_ requested: CGSize) async -> CGSize? {
        guard isStillTiledAt(requested), let rect = try? await getAxRect(.cancellable) else { return nil }
        // The layout may have changed while reading the window size
        guard isStillTiledAt(requested) else { return nil }
        return CGSize(width: rect.width, height: rect.height)
    }

    @MainActor
    private func isStillTiledAt(_ requested: CGSize) -> Bool {
        isBound && lifeStatus != .dead && parent is TilingContainer && !isFullscreen &&
            windowId != currentlyManipulatedWithMouseWindowId && lastRequestedTileSize == requested
    }
}

private func overflows(_ actual: CGSize, _ requested: CGSize) -> Bool {
    actual.width > requested.width + tileSizeTolerance || actual.height > requested.height + tileSizeTolerance
}

private func learnedMinimum(_ current: CGFloat, requested: CGFloat, actual: CGFloat) -> CGFloat {
    if actual > requested + tileSizeTolerance { return max(current, actual) }
    // The window accepted this size, so its minimum is at most this big
    if requested < current { return max(min(current, actual), 0) }
    return current
}
