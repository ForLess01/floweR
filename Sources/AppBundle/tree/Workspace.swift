import AppKit
import Common

@MainActor private var workspaceNameToWorkspace: [String: Workspace] = [:]

private let spanSlicePrefix = "_rspace_span\u{1F}"
private let spanSliceSeparator: Character = "\u{1F}"

func makeSpanSliceName(owner: String, monitorId: String) -> String {
    "\(spanSlicePrefix)\(owner)\(spanSliceSeparator)\(monitorId)"
}

func parseSpanSliceName(_ name: String) -> (owner: String, monitorId: String)? {
    guard name.hasPrefix(spanSlicePrefix) else { return nil }
    let remainder = name.dropFirst(spanSlicePrefix.count)
    guard let sep = remainder.firstIndex(of: spanSliceSeparator) else { return nil }
    let owner = String(remainder[..<sep])
    let monitorId = String(remainder[remainder.index(after: sep)...])
    guard !owner.isEmpty, !monitorId.isEmpty else { return nil }
    return (owner, monitorId)
}

final class Workspace: TreeNode, NonLeafTreeNodeObject, Hashable, Comparable {
    let name: String
    /// Non-nil for internal per-monitor slices backing a multi-screen (spanned) workspace
    let spanOwnerName: String?
    let spanMonitorId: String?
    nonisolated private let nameLogicalSegments: StringLogicalSegments

    nonisolated var isSpanSlice: Bool { spanOwnerName != nil }
    nonisolated var logicalName: String { spanOwnerName ?? name }

    @MainActor private init(_ name: String, targetMonitor: Monitor? = nil) {
        self.name = name
        if let parsed = parseSpanSliceName(name) {
            self.spanOwnerName = parsed.owner
            self.spanMonitorId = parsed.monitorId
        } else {
            self.spanOwnerName = nil
            self.spanMonitorId = nil
        }
        self.nameLogicalSegments = name.toLogicalSegments()
        let container = (targetMonitor ?? mainMonitorInfo.toMonitorOrRearrangeMonitors()).getWorkspacesContainerOrCreate()
        super.init(parent: container, adaptiveWeight: 0, index: 0)
        if !isSpanSlice {
            check(forceAssignedMonitorInfo?.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().bindWorkspace(self) != false)
        }
    }

    @MainActor static var all: [Workspace] {
        workspaceNameToWorkspace.values.sorted()
    }

    /// Logical user-visible workspaces (excluding internal multi-screen slices)
    @MainActor static var userWorkspaces: [Workspace] {
        workspaceNameToWorkspace.values.filter { !$0.isSpanSlice }.sorted()
    }

    @MainActor static func get(byName name: String) -> Workspace {
        if let existing = workspaceNameToWorkspace[name] {
            return existing
        } else {
            let targetMonitor: Monitor? = parseSpanSliceName(name).flatMap { Monitor.byPersistentId($0.monitorId) }
            let workspace = Workspace(name, targetMonitor: targetMonitor)
            workspaceNameToWorkspace[name] = workspace
            return workspace
        }
    }

    @MainActor static func existing(byName name: String) -> Workspace? {
        workspaceNameToWorkspace[name]
    }

    @MainActor static func spanSlice(owner: String, on monitor: Monitor) -> Workspace {
        let sliceName = makeSpanSliceName(owner: owner, monitorId: monitor.info.persistentId)
        if let existing = workspaceNameToWorkspace[sliceName] {
            if existing.parent !== monitor.getWorkspacesContainerOrCreate() {
                existing.bind(to: monitor.getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: INDEX_BIND_LAST)
            }
            return existing
        }
        let slice = Workspace(sliceName, targetMonitor: monitor)
        workspaceNameToWorkspace[sliceName] = slice
        return slice
    }

    @MainActor static func spanSlices(for ownerName: String) -> [Workspace] {
        workspaceNameToWorkspace.values
            .filter { $0.spanOwnerName == ownerName }
            .sorted()
    }

    /// The primary workspace plus any active multi-screen slices for `logicalName`
    @MainActor static func family(for logicalName: String) -> [Workspace] {
        var result: [Workspace] = []
        if let primary = workspaceNameToWorkspace[logicalName] {
            result.append(primary)
        }
        result.append(contentsOf: spanSlices(for: logicalName))
        return result
    }

    @MainActor static func removeSpanSlice(_ slice: Workspace) {
        check(slice.isSpanSlice)
        workspaceNameToWorkspace.removeValue(forKey: slice.name)
        slice.unbindFromParent()
    }

    nonisolated static func < (lhs: Workspace, rhs: Workspace) -> Bool {
        lhs.nameLogicalSegments < rhs.nameLogicalSegments
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        workspaceMonitorInfo.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Workspace")
    }

    @MainActor
    var description: String {
        let description = [
            ("name", name),
            ("isVisible", String(isVisible)),
            ("isEffectivelyEmpty", String(isEffectivelyEmpty)),
            ("doKeepAlive", String(config.persistentWorkspaces.contains(name))),
        ].map { "\($0.0): \(String(describing: $0.1).singleQuoted)" }.joined(separator: ", ")
        return "Workspace(\(description))"
    }

    @MainActor static func forceAssignWorkspaces() {
        for wsName in config.workspaceToMonitorForceAssignment.keys {
            if monitorTopology.isSpanned(wsName) { continue }
            let ws = Workspace.get(byName: wsName)
            check(ws.forceAssignedMonitorInfo?.bindWorkspace(ws) != false)
        }
    }

    @MainActor static func garbageCollectUnusedWorkspaces() {
        for name in config.persistentWorkspaces {
            _ = get(byName: name) // Make sure that all persistent workspaces are "cached"
        }
        let focus = globalFocus
        let garbage = workspaceNameToWorkspace.values.filter { workspace in
            if workspace.isSpanSlice {
                let owner = workspace.logicalName
                let activeSpan = monitorTopology.isSpanned(owner) && Monitor.all.count > 1
                if activeSpan {
                    // Keep active span slices while their owner or slice is visible or has windows
                    let ownerWorkspace = Workspace.existing(byName: owner)
                    let familyVisible = workspace.isVisible || ownerWorkspace?.isVisible == true
                    return workspace.isEffectivelyEmpty && !familyVisible && workspace.name != focus.workspace.name
                }
                return workspace.isEffectivelyEmpty && !workspace.isVisible && workspace.name != focus.workspace.name
            }
            return !config.persistentWorkspaces.contains(workspace.name) &&
                workspace.isEffectivelyEmpty &&
                !workspace.isVisible &&
                workspace.name != focus.workspace.name &&
                !Workspace.spanSlices(for: workspace.name).contains { !$0.isEffectivelyEmpty || $0.isVisible }
        }
        for workspace in garbage {
            workspaceNameToWorkspace.removeValue(forKey: workspace.name)
            workspace.unbindFromParent()
        }
    }

    nonisolated static func == (lhs: Workspace, rhs: Workspace) -> Bool {
        check((lhs === rhs) == (lhs.name == rhs.name), "lhs: \(lhs) rhs: \(rhs)")
        return lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(name) }
}
