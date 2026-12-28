import Common
import Foundation

extension WorkspacesContainer {
    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool {
        if !bindWorkspace(workspace) { return false }
        if visibleWorkspaceNameOrStale == workspace.name { return true }
        prevVisibleWorkspaceName = visibleWorkspaceNameOrStale
        visibleWorkspaceNameOrStale = workspace.name
        return true
    }

    @MainActor func getVisibleWorkspaceOrCreate(parent: Monitor) -> Workspace {
        let workspace = children.filterIsInstance(of: Workspace.self).first { $0.name == visibleWorkspaceNameOrStale }?
            .takeIf { $0.parent === self }
        if let workspace { return workspace }

        let stub = getStubWorkspace(forPoint: parent.info.rect.topLeftCorner)
        check(setVisibleWorkspace(stub))
        return stub
    }

    @MainActor func bindWorkspace(_ workspace: Workspace) -> Bool {
        guard let parent = parent as? Monitor else { return false }
        if !isValidAssignment(workspace: workspace, monitor: parent.info) { return false }
        workspace.bind(to: self, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        return true
    }
}

// The returned workspace must be invisible and it must belong to the requested monitor
@MainActor func getStubWorkspace(for monitor: MonitorInfo) -> Workspace { // todo revisit this API
    getStubWorkspace(forPoint: monitor.rect.topLeftCorner)
}

// todo accepting point parameter looks suboptimal
@MainActor private func getStubWorkspace(forPoint point: Point) -> Workspace {
    let monitor = point.monitorApproximation.toMonitorOrRearrangeMonitors()
    let container = monitor.getWorkspacesContainerOrCreate()
    if let prev = container.prevVisibleWorkspaceName.flatMap({ Workspace.existing(byName: $0) }),
       !prev.isSpanSlice && !prev.isVisible && prev.workspaceMonitorInfo.persistentId == monitor.info.persistentId && prev.forceAssignedMonitorInfo == nil
    {
        return prev
    }
    if let candidate = container._mruChildren.lazy.compactMap({ $0 as? Workspace }).first(where: { !$0.isSpanSlice && !$0.isVisible })
        ?? container.children.filterIsInstance(of: Workspace.self).first(where: { !$0.isSpanSlice && !$0.isVisible })
    {
        return candidate
    }
    return (1 ... Int.max).lazy
        .map { Workspace.get(byName: String($0)) }
        .first { !$0.isSpanSlice && $0.isEffectivelyEmpty && !$0.isVisible && !config.persistentWorkspaces.contains($0.name) && $0.forceAssignedMonitorInfo == nil }
        .orDie("Can't create empty workspace")
}

@MainActor private func isValidAssignment(workspace: Workspace, monitor: MonitorInfo) -> Bool {
    if let spanMonitorId = workspace.spanMonitorId {
        return spanMonitorId == monitor.persistentId
    }
    return switch workspace.forceAssignedMonitorInfo {
        case let forceAssigned? where forceAssigned.persistentId != monitor.persistentId: false
        default: true
    }
}
