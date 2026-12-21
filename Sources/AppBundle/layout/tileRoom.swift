import AppKit
import Common

// Decides whether one more window fits a workspace without making any tile too small to read, and where to put it.
// It lays out the workspace on paper, the same way layoutRecursive.swift does, so nothing moves on the screen
// until a good spot is found.

/// Tiles smaller than this are considered crowded
let readableTileSize = CGSize(width: 700, height: 500)

enum TileSpot {
    /// Where the window already is
    case current
    /// Next to the other children of a container
    case beside(TilingContainer, index: Int)
    /// Shares the tile of another window, split across the direction of its container
    case splitting(Window)
}

private indirect enum TilePlan {
    /// `id` is nil for the window that is being placed
    case window(id: OpaqueWindowId?, minimum: CGSize)
    case container(Orientation, Layout, [(weight: CGFloat, node: TilePlan)])

    /// Windows seen at the same time. An accordion shows one at a time.
    var visibleWindows: Int {
        switch self {
            case .window: 1
            case .container(_, .accordion, _): 1
            case .container(_, .tiles, let children): children.sumOfInt { $0.node.visibleWindows }
        }
    }
}

private struct PlannedTile {
    let id: OpaqueWindowId?
    let minimum: CGSize
    let size: CGSize

    var isReadable: Bool { size.width >= readableTileSize.width && size.height >= readableTileSize.height }
    /// The app refuses to shrink to this size, so the window would cover its neighbours
    var overflows: Bool { size.width < minimum.width - tileSizeTolerance || size.height < minimum.height - tileSizeTolerance }
    /// 1 or more is comfortable
    var comfort: CGFloat {
        min(size.width / max(readableTileSize.width, minimum.width), size.height / max(readableTileSize.height, minimum.height))
    }
}

private struct TileMetrics {
    let size: CGSize
    let gaps: ResolvedGaps.Inner
    let accordionPadding: CGFloat

    @MainActor
    init(_ workspace: Workspace) {
        let monitor = workspace.workspaceMonitorInfo
        let rect = monitor.visibleRectPaddedByOuterGaps
        size = CGSize(width: rect.width, height: rect.height - 1)
        gaps = ResolvedGaps(gaps: config.gaps, monitor: monitor).inner
        accordionPadding = CGFloat(config.accordionPadding)
    }

    func gap(_ orientation: Orientation) -> CGFloat { CGFloat(gaps.get(orientation)) }

    func tiles(_ plan: TilePlan, _ size: CGSize) -> [PlannedTile] {
        switch plan {
            case .window(let id, let minimum):
                return [PlannedTile(id: id, minimum: minimum, size: size)]
            case .container(let orientation, .accordion, let children):
                let padding = children.count > 1 ? 2 * accordionPadding : 0
                let childSize = size.with(orientation, size.get(orientation) - padding)
                return children.flatMap { tiles($0.node, childSize) }
            case .container(let orientation, .tiles, let children):
                let total = size.get(orientation)
                let gap = gap(orientation)
                let gaps = children.indices.map { i in gap - (i == 0 ? gap / 2 : 0) - (i == children.count - 1 ? gap / 2 : 0) }
                let delta = (total - children.map(\.weight).reduce(0, +)) / CGFloat(children.count)
                let sizes = fitTileSizes(
                    weights: children.map { $0.weight + delta },
                    minimums: children.enumerated().map { i, child in
                        let minimum = minimumLength(child.node, orientation)
                        return minimum > 0 ? minimum + gaps[i] : 0
                    },
                    total: total,
                )
                return children.enumerated().flatMap { i, child in tiles(child.node, size.with(orientation, sizes[i] - gaps[i])) }
        }
    }

    /// Same as `TreeNode.minTileLength`, for a planned layout
    private func minimumLength(_ plan: TilePlan, _ orientation: Orientation) -> CGFloat {
        switch plan {
            case .window(_, let minimum): return minimum.get(orientation)
            case .container(let own, let layout, let children):
                let minimums = children.map { minimumLength($0.node, orientation) }
                let largest = minimums.max() ?? 0
                if own != orientation { return largest }
                return switch layout {
                    case .tiles: minimums.reduce(0, +) + gap(orientation) * CGFloat(children.count - 1)
                    case .accordion: largest + (children.count > 1 ? 2 * accordionPadding : 0)
                }
        }
    }
}

extension CGSize {
    fileprivate func get(_ orientation: Orientation) -> CGFloat { orientation == .h ? width : height }
    fileprivate func with(_ orientation: Orientation, _ value: CGFloat) -> CGSize {
        orientation == .h ? CGSize(width: value, height: height) : CGSize(width: width, height: value)
    }
}

extension Workspace {
    /// The first spot for `window` that keeps every tile readable, or nil when the workspace is full.
    /// `maxWindows` lowers how many windows may be seen at once.
    @MainActor
    func roomySpot(for window: Window, maxWindows: Int? = nil) -> TileSpot? {
        let metrics = TileMetrics(self)
        let before = tiles(without: window, metrics)
        func roomyTiles(_ spot: TileSpot) -> [PlannedTile]? {
            guard let plan = plan(placing: window, at: spot) else { return nil }
            if let maxWindows, plan.visibleWindows > max(maxWindows, 1) { return nil }
            let tiles = metrics.tiles(plan, metrics.size)
            return isRoomy(tiles, before: before) ? tiles : nil
        }
        let spots = spots(for: window)
        // The usual spot wins when it's good enough, so the layout only changes when it has to
        if let usual = spots.first, roomyTiles(usual) != nil { return usual }
        return spots
            .compactMap { spot in roomyTiles(spot).map { (spot: spot, comfort: comfortOfNewTile($0)) } }
            .max { $0.comfort < $1.comfort }?.spot
    }

    /// The least crowded spot for a window that must go to this workspace anyway
    @MainActor
    func leastCrowdedSpot(for window: Window) -> TileSpot? {
        let metrics = TileMetrics(self)
        func worst(_ spot: TileSpot) -> CGFloat {
            plan(placing: window, at: spot).flatMap { metrics.tiles($0, metrics.size).map(\.comfort).min() } ?? 0
        }
        return roomySpot(for: window) ?? spots(for: window).max { worst($0) < worst($1) }
    }

    /// True when an app refuses to shrink to its tile, so windows cover each other
    @MainActor
    var hasOverflowingTiles: Bool {
        let metrics = TileMetrics(self)
        return tiles(without: nil, metrics).contains(where: \.overflows)
    }

    /// Windows seen at the same time in the tiling layout
    @MainActor
    var visibleTileCount: Int { plan(of: rootTilingContainer, placing: nil, at: nil)?.visibleWindows ?? 0 }

    /// How many columns and rows of readable tiles fit
    @MainActor
    var readableGrid: (columns: Int, rows: Int) {
        let metrics = TileMetrics(self)
        func count(_ orientation: Orientation) -> Int {
            let gap = metrics.gap(orientation)
            return max(1, Int((metrics.size.get(orientation) + gap) / (readableTileSize.get(orientation) + gap)))
        }
        return (count(.h), count(.v))
    }

    @MainActor
    private func tiles(without window: Window?, _ metrics: TileMetrics) -> [PlannedTile] {
        plan(of: rootTilingContainer, placing: window, at: nil).map { metrics.tiles($0, metrics.size) } ?? []
    }

    private func isRoomy(_ tiles: [PlannedTile], before: [PlannedTile]) -> Bool {
        if before.isEmpty { return true } // One window alone is never crowded
        let sizesBefore = Dictionary(before.map { ($0.id, $0.size) }, uniquingKeysWith: { first, _ in first })
        return tiles.allSatisfy { tile in
            // Tiles that were already small, like a chat the user narrowed, are fine as long as they don't shrink
            if tile.id != nil, let old = sizesBefore[tile.id], tile.size.width >= old.width - 1, tile.size.height >= old.height - 1 {
                return true
            }
            return tile.isReadable && !tile.overflows
        }
    }

    private func comfortOfNewTile(_ tiles: [PlannedTile]) -> CGFloat {
        tiles.first { $0.id == nil }?.comfort ?? 0
    }

    /// All the places where the window can go. The usual one comes first.
    @MainActor
    private func spots(for window: Window) -> [TileSpot] {
        var result: [TileSpot] = []
        if window.nodeWorkspace === self && window.parent is TilingContainer {
            result.append(.current)
        } else if let (parent, index) = mostRecentWindowRecursive?.nearestAliveTilingParent() {
            result.append(.beside(parent, index: index + 1))
        }
        let containers = [rootTilingContainer] + rootTilingContainer.aliveContainersRecursive
        result += containers.map { .beside($0, index: INDEX_BIND_LAST) }
        result += rootTilingContainer.allInhabitedLeafWindowsRecursive
            .filter { other in
                guard other != window, let parent = other.parent as? TilingContainer else { return false }
                return parent.lifeStatus == .alive && parent.layout == .tiles
            }
            .map { .splitting($0) }
        return result
    }

    @MainActor
    private func plan(placing window: Window, at spot: TileSpot) -> TilePlan? {
        plan(of: rootTilingContainer, placing: window, at: spot)
    }

    @MainActor
    private func plan(of node: TreeNode, placing window: Window?, at spot: TileSpot?) -> TilePlan? {
        switch node.tilingTreeNodeCasesOrDie() {
            case .window(let other):
                if other == window {
                    if case .current = spot { return .window(id: nil, minimum: other.minTileSize) }
                    return nil
                }
                let tile = TilePlan.window(id: other.windowId, minimum: other.minTileSize)
                guard let window, case .splitting(let shared) = spot, shared == other, let parent = other.parent as? TilingContainer else { return tile }
                return .container(parent.orientation.opposite, .tiles, [(1, tile), (1, .window(id: nil, minimum: window.minTileSize))])
            case .tilingContainer(let container):
                var children = container.inhabitedChildren.compactMap { child in
                    plan(of: child, placing: window, at: spot).map { (weight: child.getWeight(container.orientation), node: $0) }
                }
                if let window, case .beside(let parent, let index) = spot, parent === container {
                    // The same weight that WEIGHT_AUTO gives
                    let weight = children.isEmpty ? 1 : children.map(\.weight).reduce(0, +) / CGFloat(children.count)
                    let position = index == INDEX_BIND_LAST ? children.count : min(index, children.count)
                    children.insert((weight, .window(id: nil, minimum: window.minTileSize)), at: position)
                }
                return children.isEmpty ? nil : .container(container.orientation, container.layout, children)
        }
    }
}

extension TilingContainer {
    fileprivate var aliveContainersRecursive: [TilingContainer] {
        children.filterIsInstance(of: TilingContainer.self).flatMap { child in
            (child.lifeStatus == .alive ? [child] : []) + child.aliveContainersRecursive
        }
    }
}

extension Window {
    @MainActor
    func bindAsTile(at spot: TileSpot) {
        switch spot {
            case .current: break
            case .beside(let parent, let index):
                unbindFromParent()
                bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index == INDEX_BIND_LAST ? index : min(index, parent.children.count))
            case .splitting(let other):
                guard let parent = other.parent as? TilingContainer else { return }
                unbindFromParent()
                let binding = other.unbindFromParent()
                let container = TilingContainer(
                    parent: binding.parent,
                    adaptiveWeight: binding.adaptiveWeight,
                    parent.orientation.opposite,
                    .tiles,
                    index: binding.index,
                )
                other.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
    }
}
