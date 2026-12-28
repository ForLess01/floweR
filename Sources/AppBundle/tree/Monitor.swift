import AppKit
import Common

@MainActor private var pointToMonitor: [Point: Monitor] = [:]
@MainActor private var idToMonitor: [String: Monitor] = [:]

final class Monitor: TreeNode, NonLeafTreeNodeObject {
    fileprivate var _info: MonitorInfo
    var info: MonitorInfo { _info }

    @MainActor fileprivate init(_ info: MonitorInfo) {
        self._info = info
        super.init(parent: NilTreeNode.instance, adaptiveWeight: 0, index: 0)
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        info.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Monitor")
    }

    @MainActor static var all: [Monitor] { Array(pointToMonitor.values) }

    @MainActor static func byPersistentId(_ persistentId: String) -> Monitor? {
        idToMonitor[persistentId]
    }
}

@MainActor private func rearrangeMonitors(_ currentMonitors: [MonitorInfo]) {
    let previousMonitorIds = Set(idToMonitor.keys)
    if !pointToMonitor.isEmpty {
        monitorTopology.recordCurrentTopology(monitors: Array(pointToMonitor.values))
    }

    var unmatchedOldById = idToMonitor
    var unmatchedNewById: [String: MonitorInfo] = [:]
    var newMonitors: [Monitor] = []

    // Pass 1: Match displays by stable physical identity, independent of origin coordinates.
    for info in currentMonitors {
        if let existing = unmatchedOldById.removeValue(forKey: info.persistentId) {
            existing._info = info
            newMonitors.append(existing)
        } else {
            unmatchedNewById[info.persistentId] = info
        }
    }

    // Pass 2: Fallback to mutual closest origin for displays whose identity could not be matched.
    var oldPointToMonitor: [Point: Monitor] = [:]
    for monitor in unmatchedOldById.values {
        oldPointToMonitor[monitor.info.rect.topLeftCorner] = monitor
    }
    var newMonitorPoints = unmatchedNewById.values.grouped(by: { $0.rect.topLeftCorner }).mapValues { $0.singleOrNil().orDie() }

    var newPointToClosestOldPoint = [Point: Point]()
    var oldPointToClosestNewPoint = [Point: Point]()

    for point in newMonitorPoints.keys {
        newPointToClosestOldPoint[point] = oldPointToMonitor.keys.minBy { ($0 - point).vectorLength }
    }

    for point in oldPointToMonitor.keys {
        oldPointToClosestNewPoint[point] = newMonitorPoints.keys.minBy { ($0 - point).vectorLength }
    }

    for (newPoint, closestOldPoint) in newPointToClosestOldPoint {
        if oldPointToClosestNewPoint[closestOldPoint] == newPoint { // Closest points of each other
            let monitor = oldPointToMonitor.removeValue(forKey: closestOldPoint).orDie()
            monitor._info = newMonitorPoints.removeValue(forKey: newPoint).orDie()
            newMonitors.append(monitor)
        }
    }

    let remainingOld = oldPointToMonitor.values.sortedBy { $0.info.rect.topLeftCorner.vectorLength }
    let remainingNew = newMonitorPoints.values.sortedBy { $0.rect.topLeftCorner.vectorLength }

    // Pair leftover old and new monitors in deterministic order before disconnecting excess ones.
    let pairCount = min(remainingOld.count, remainingNew.count)
    for j in 0 ..< pairCount {
        remainingOld[j]._info = remainingNew[j]
        newMonitors.append(remainingOld[j])
    }

    var i = pairCount
    while let monitorInfo = remainingNew.getOrNil(atIndex: i) {
        newMonitors.append(Monitor(monitorInfo))
        i += 1
    }

    // Rebuild lookup tables before reconciling disconnected monitors so Workspace/Monitor lookups see live monitors.
    pointToMonitor = [:]
    idToMonitor = [:]
    for monitor in newMonitors {
        pointToMonitor[monitor.info.rect.topLeftCorner] = monitor
        idToMonitor[monitor.info.persistentId] = monitor
    }

    let mainMonitor = newMonitors.first(where: { $0.info.isMain })
        ?? pointToMonitor[Point(x: 0, y: 0)]
        ?? newMonitors.first

    if remainingOld.count > pairCount, let mainMonitor {
        for disconnected in remainingOld[pairCount...].reversed() {
            monitorTopology.reconcileDisconnectedMonitor(disconnected, into: mainMonitor)
        }
    }

    let currentMonitorIds = Set(idToMonitor.keys)
    if previousMonitorIds != currentMonitorIds {
        monitorTopology.restoreTopologyAfterMonitorsChanged(
            previousMonitorIds: previousMonitorIds,
            currentMonitors: newMonitors,
        )
    }
}

extension MonitorInfo {
    @MainActor var visibleWorkspace: Workspace { // todo revisit this API
        let monitor = toMonitorOrRearrangeMonitors()
        return monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: monitor)
    }

    @MainActor func toMonitorOrRearrangeMonitors() -> Monitor {
        if let existing = idToMonitor[persistentId] ?? pointToMonitor[rect.topLeftCorner] {
            return existing
        }
        rearrangeMonitors(globalUnsortedMonitorInfos) // If monitor configuration changed
        // Normally, recursion should happen only once more because we must take the value from the cache
        // (Unless, monitor configuration data race happens)
        return self.toMonitorOrRearrangeMonitors()
    }

    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool { // todo revisit this API (new name: setVisibleWorkspace)
        let container = toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        return container.setVisibleWorkspace(workspace)
    }

    @MainActor func bindWorkspace(_ workspace: Workspace) -> Bool {
        return toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().bindWorkspace(workspace)
    }
}

@MainActor func gcMonitors(_ currentMonitors: [MonitorInfo] = globalUnsortedMonitorInfos) {
    // Screen information can be temporarily unavailable while displays are being reconfigured.
    guard !currentMonitors.isEmpty else { return }
    let needsRearrange = idToMonitor.count != currentMonitors.count || currentMonitors.contains { info in
        guard let existing = idToMonitor[info.persistentId] else { return true }
        return existing.info.rect.topLeftCorner != info.rect.topLeftCorner
    }
    if needsRearrange {
        rearrangeMonitors(currentMonitors)
    } else {
        for info in currentMonitors {
            idToMonitor[info.persistentId]?._info = info
        }
    }
}
