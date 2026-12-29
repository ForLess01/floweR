import Common
import Foundation

@MainActor var monitorTopology = MonitorTopology()

struct MonitorTopologySnapshot: Codable, Equatable {
    // periphery:ignore - Used by Codable and Equatable conformance
    let monitorIds: [String]
    /// Logical workspace name -> physical monitor persistentId
    let workspaceToMonitorId: [String: String]
    /// Physical monitor persistentId -> visible logical workspace name
    let visibleWorkspaceByMonitorId: [String: String]
    let focusedMonitorId: String?
}

struct MonitorTopologyState: Codable, Equatable {
    var snapshots: [String: MonitorTopologySnapshot] = [:]
    var lastMonitorByWorkspace: [String: String] = [:]
    var lastVisibleByMonitor: [String: String] = [:]
    var spannedWorkspaces: Set<String> = []
    /// Logical spanned workspace name -> (windowId -> physical monitor persistentId)
    var spannedWindowMonitors: [String: [OpaqueWindowId: String]] = [:]
}

/// Tracks physical monitor topologies, restores workspace assignments on display reconnect,
/// and coordinates workspaces spanned across all connected displays.
@MainActor
final class MonitorTopology {
    private(set) var state = MonitorTopologyState()
    /// Physical monitor persistentId -> logical workspace visible before a spanned workspace took over
    private var preSpanVisibleWorkspace: [String: String] = [:]
    private var isApplyingTopology = false

    func reset() {
        state = MonitorTopologyState()
        preSpanVisibleWorkspace = [:]
        isApplyingTopology = false
    }

    func exportState() -> MonitorTopologyState {
        let monitors = Monitor.all
        if !monitors.isEmpty {
            recordCurrentTopology(monitors: monitors)
        }
        return state
    }

    func importState(
        _ persisted: MonitorTopologyState,
        windowIdMap: [OpaqueWindowId: OpaqueWindowId] = [:],
    ) {
        var remapped = persisted
        if !windowIdMap.isEmpty {
            var newSpannedWindowMonitors: [String: [OpaqueWindowId: String]] = [:]
            for (wsName, mapping) in persisted.spannedWindowMonitors {
                var wsMap: [OpaqueWindowId: String] = [:]
                for (savedId, monId) in mapping {
                    let liveId = windowIdMap[savedId] ?? savedId
                    wsMap[liveId] = monId
                }
                if !wsMap.isEmpty {
                    newSpannedWindowMonitors[wsName] = wsMap
                }
            }
            remapped.spannedWindowMonitors = newSpannedWindowMonitors
        }
        state = remapped
        let currentMonitors = Monitor.all
        if !currentMonitors.isEmpty {
            restoreTopologyAfterMonitorsChanged(previousMonitorIds: [], currentMonitors: currentMonitors)
        }
    }

    // MARK: - Spanned Workspaces

    func isSpanned(_ logicalWorkspaceName: String) -> Bool {
        state.spannedWorkspaces.contains(logicalWorkspaceName)
    }

    /// Enables or disables spanning `workspace` across all connected monitors.
    /// Enabling requires at least two connected monitors.
    @discardableResult
    func setSpanned(_ workspace: Workspace, enabled: Bool) -> Bool {
        let primary = workspace.primaryWorkspace
        let logicalName = primary.name
        let monitors = Monitor.all
        if enabled {
            guard monitors.count > 1 else { return false }
            state.spannedWorkspaces.insert(logicalName)
            for monitor in monitors where monitor.info.persistentId != primary.workspaceMonitorInfo.persistentId {
                _ = Workspace.spanSlice(owner: logicalName, on: monitor)
            }
            if primary.isVisible || Workspace.spanSlices(for: logicalName).contains(where: \.isVisible) ||
                globalFocus.workspace.logicalName == logicalName
            {
                activateSpannedIfNeeded(for: primary)
            }
            recordCurrentTopology(monitors: monitors)
            return true
        } else {
            guard state.spannedWorkspaces.remove(logicalName) != nil else { return false }
            state.spannedWindowMonitors.removeValue(forKey: logicalName)
            let slices = Workspace.spanSlices(for: logicalName)
            let affectedMonitorIds: [String] = slices.compactMap { slice in
                slice.isVisible ? slice.workspaceMonitorInfo.persistentId : nil
            }
            let focusWasOnSlice = globalFocus.workspace.spanOwnerName == logicalName
            for slice in slices {
                foldSlice(slice, into: primary, recordMonitorId: nil)
                Workspace.removeSpanSlice(slice)
            }
            isApplyingTopology = true
            defer { isApplyingTopology = false }
            for monId in affectedMonitorIds {
                guard let monitor = Monitor.byPersistentId(monId) else { continue }
                restorePreSpanWorkspace(on: monitor, excludingLogicalName: logicalName)
            }
            if focusWasOnSlice {
                _ = primary.focusWorkspace()
            }
            recordCurrentTopology(monitors: monitors)
            return true
        }
    }

    /// Shows `workspace` across every connected monitor when it is marked as spanned.
    func activateSpannedIfNeeded(for workspace: Workspace) {
        guard !isApplyingTopology else { return }
        let logicalName = workspace.logicalName
        let monitors = Monitor.all
        guard monitors.count > 1, isSpanned(logicalName) else { return }
        let primary = workspace.primaryWorkspace
        guard let primaryMonitorId = primary.nodeMonitorInfo?.persistentId else { return }

        isApplyingTopology = true
        defer { isApplyingTopology = false }

        for monitor in monitors {
            let monId = monitor.info.persistentId
            if monId == primaryMonitorId {
                _ = monitor.getWorkspacesContainerOrCreate().setVisibleWorkspace(primary)
            } else {
                let currentVisible = monitor.info.visibleWorkspace
                if currentVisible.logicalName != logicalName {
                    preSpanVisibleWorkspace[monId] = currentVisible.logicalName
                }
                let slice = Workspace.spanSlice(owner: logicalName, on: monitor)
                _ = monitor.getWorkspacesContainerOrCreate().setVisibleWorkspace(slice)
            }
        }
    }

    /// Called after focus moves from `oldWorkspace` to `newWorkspace`.
    // periphery:ignore:parameters oldWorkspace
    func handleFocusChanged(from oldWorkspace: Workspace, to newWorkspace: Workspace) {
        guard !isApplyingTopology else { return }
        let monitors = Monitor.all
        guard monitors.count > 1 else { return }

        if isSpanned(newWorkspace.logicalName) {
            activateSpannedIfNeeded(for: newWorkspace)
            return
        }

        // Leaving a spanned workspace's primary monitor restores other monitors still showing its slices.
        isApplyingTopology = true
        defer { isApplyingTopology = false }
        for spannedName in state.spannedWorkspaces {
            guard let primary = Workspace.existing(byName: spannedName), !primary.isVisible else { continue }
            for slice in Workspace.spanSlices(for: spannedName) where slice.isVisible {
                guard let monitor = slice.nodeMonitorInfo.flatMap({ Monitor.byPersistentId($0.persistentId) }) else { continue }
                restorePreSpanWorkspace(on: monitor, excludingLogicalName: spannedName)
            }
        }
    }

    /// Returns the best slice/primary of `target` for placing a window coming from `preferredMonitorId`.
    func destinationWorkspace(for target: Workspace, preferredMonitorId: String?) -> Workspace {
        let logicalName = target.logicalName
        guard Monitor.all.count > 1, isSpanned(logicalName), let preferredMonitorId else {
            return target
        }
        let primary = target.primaryWorkspace
        if primary.workspaceMonitorInfo.persistentId == preferredMonitorId {
            return primary
        }
        if let monitor = Monitor.byPersistentId(preferredMonitorId) {
            return Workspace.spanSlice(owner: logicalName, on: monitor)
        }
        return primary
    }

    // MARK: - Topology Recording & Recovery

    func recordCurrentTopology(monitors: [Monitor]) {
        guard !isApplyingTopology, !monitors.isEmpty else { return }
        let monitorIds = monitors.map(\.info.persistentId).sorted()
        let key = topologyKey(monitorIds)

        var workspaceToMonitorId: [String: String] = [:]
        for ws in Workspace.userWorkspaces {
            guard let monId = ws.nodeMonitorInfo?.persistentId else { continue }
            workspaceToMonitorId[ws.name] = monId
            if monitors.count > 1 {
                state.lastMonitorByWorkspace[ws.name] = monId
            }
        }

        var visibleByMonitorId: [String: String] = [:]
        for monitor in monitors {
            let monId = monitor.info.persistentId
            let container = monitor.getWorkspacesContainerOrCreate()
            if let visibleName = container.visibleWorkspaceNameOrStale,
               let visibleWs = Workspace.existing(byName: visibleName),
               visibleWs.parent === container
            {
                let logical = visibleWs.logicalName
                visibleByMonitorId[monId] = logical
                if monitors.count > 1 {
                    state.lastVisibleByMonitor[monId] = logical
                }
            }
        }

        // Capture per-window monitor affinity for spanned workspaces while multiple displays are attached.
        if monitors.count > 1 {
            for spannedName in state.spannedWorkspaces {
                let family = Workspace.family(for: spannedName)
                guard !family.isEmpty else { continue }
                var mapping = state.spannedWindowMonitors[spannedName] ?? [:]
                let liveFamilyIds = Set(family.flatMap(\.allLeafWindowsRecursive).map(\.windowId))
                // Preserve mappings for windows not currently alive? Keep only live ones if any exist,
                // or keep existing mappings for windows temporarily folded.
                for ws in family {
                    guard let monId = ws.nodeMonitorInfo?.persistentId else { continue }
                    for window in ws.allLeafWindowsRecursive {
                        mapping[window.windowId] = monId
                    }
                }
                if !liveFamilyIds.isEmpty {
                    mapping = mapping.filter { liveFamilyIds.contains($0.key) }
                }
                if !mapping.isEmpty {
                    state.spannedWindowMonitors[spannedName] = mapping
                }
            }
        }

        let focusedMonId = globalFocus.workspace.nodeMonitorInfo?.persistentId
        state.snapshots[key] = MonitorTopologySnapshot(
            monitorIds: monitorIds,
            workspaceToMonitorId: workspaceToMonitorId,
            visibleWorkspaceByMonitorId: visibleByMonitorId,
            focusedMonitorId: focusedMonId,
        )
    }

    /// Records the user explicitly assigning `workspace` to `monitor`, updating topology memory immediately.
    func recordManualWorkspaceAssignment(_ workspace: Workspace, to monitor: Monitor) {
        guard !workspace.isSpanSlice else { return }
        if Monitor.all.count > 1 {
            state.lastMonitorByWorkspace[workspace.name] = monitor.info.persistentId
            recordCurrentTopology(monitors: Monitor.all)
        }
    }

    /// Reconciles all workspaces on a departing monitor before it is removed.
    func reconcileDisconnectedMonitor(_ oldMonitor: Monitor, into mainMonitor: Monitor) {
        let oldMonId = oldMonitor.info.persistentId
        let mainMonId = mainMonitor.info.persistentId
        let mainContainer = mainMonitor.getWorkspacesContainerOrCreate()
        let oldWorkspaces = oldMonitor.children
            .filterIsInstance(of: WorkspacesContainer.self)
            .flatMap { $0.children.filterIsInstance(of: Workspace.self) }

        // First record windows on any primary spanned workspace that lived on oldMonitor.
        for ws in oldWorkspaces where !ws.isSpanSlice && isSpanned(ws.name) {
            for window in ws.allLeafWindowsRecursive {
                state.spannedWindowMonitors[ws.name, default: [:]][window.windowId] = oldMonId
            }
        }

        // Fold departing span slices into their owner workspace.
        for slice in oldWorkspaces where slice.isSpanSlice {
            let owner = Workspace.existing(byName: slice.logicalName) ?? Workspace.get(byName: slice.logicalName)
            foldSlice(slice, into: owner, recordMonitorId: oldMonId)
            Workspace.removeSpanSlice(slice)
        }

        // Move remaining normal workspaces onto mainMonitor.
        for ws in oldWorkspaces where !ws.isSpanSlice {
            // If mainMonitor already holds a span slice for this same spanned workspace, fold it into ws first.
            if isSpanned(ws.name) {
                let existingMainSlices = Workspace.spanSlices(for: ws.name)
                    .filter { $0.nodeMonitorInfo?.persistentId == mainMonId }
                for mainSlice in existingMainSlices {
                    foldSlice(mainSlice, into: ws, recordMonitorId: mainMonId)
                    Workspace.removeSpanSlice(mainSlice)
                }
            }
            ws.bind(to: mainContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }
    }

    /// Restores saved monitor assignments, spanned slices, and visible workspaces after a display topology change.
    func restoreTopologyAfterMonitorsChanged(previousMonitorIds: Set<String>, currentMonitors: [Monitor]) {
        guard !isApplyingTopology, !currentMonitors.isEmpty else { return }
        isApplyingTopology = true
        defer { isApplyingTopology = false }

        let monitorsById = Dictionary(uniqueKeysWithValues: currentMonitors.map { ($0.info.persistentId, $0) })
        let currentIds = Set(monitorsById.keys)
        let addedIds = currentIds.subtracting(previousMonitorIds)

        // When collapsing to a single monitor, fold any remaining span slices cleanly.
        if currentMonitors.count == 1, let singleMonitor = currentMonitors.first {
            for slice in Workspace.all where slice.isSpanSlice {
                let owner = Workspace.existing(byName: slice.logicalName) ?? Workspace.get(byName: slice.logicalName)
                foldSlice(slice, into: owner, recordMonitorId: slice.spanMonitorId ?? singleMonitor.info.persistentId)
                Workspace.removeSpanSlice(slice)
            }
            let container = singleMonitor.getWorkspacesContainerOrCreate()
            if let currentVisible = container.visibleWorkspaceNameOrStale,
               let parsed = parseSpanSliceName(currentVisible)
            {
                let owner = Workspace.get(byName: parsed.owner)
                _ = container.setVisibleWorkspace(owner)
            }
            return
        }

        guard !addedIds.isEmpty else { return }

        let key = topologyKey(Array(currentIds))
        let snapshot = state.snapshots[key]

        // 1. Restore user workspaces to their remembered physical monitors.
        for ws in Workspace.userWorkspaces {
            if ws.forceAssignedMonitorInfo != nil { continue }
            let targetMonId: String? =
                if let snapMonId = snapshot?.workspaceToMonitorId[ws.name], monitorsById[snapMonId] != nil {
                    snapMonId
                } else if let lastMonId = state.lastMonitorByWorkspace[ws.name],
                          addedIds.contains(lastMonId),
                          monitorsById[lastMonId] != nil
                {
                    lastMonId
                } else {
                    nil
                }
            if let targetMonId, let targetMonitor = monitorsById[targetMonId] {
                if ws.nodeMonitorInfo?.persistentId != targetMonId {
                    _ = targetMonitor.getWorkspacesContainerOrCreate().bindWorkspace(ws)
                }
            }
        }

        // 2. Restore spanned workspaces: recreate slices on other monitors and return windows to their displays.
        for spannedName in state.spannedWorkspaces {
            guard let primary = Workspace.existing(byName: spannedName) else { continue }
            let primaryMonId = primary.workspaceMonitorInfo.persistentId
            for monitor in currentMonitors where monitor.info.persistentId != primaryMonId {
                _ = Workspace.spanSlice(owner: spannedName, on: monitor)
            }
            restoreSpannedWindows(for: spannedName, primary: primary, monitorsById: monitorsById)
        }

        // 3. Restore which workspace is visible on each monitor.
        for monitor in currentMonitors {
            let monId = monitor.info.persistentId
            let desiredName: String? =
                snapshot?.visibleWorkspaceByMonitorId[monId]
                    ?? (addedIds.contains(monId) ? state.lastVisibleByMonitor[monId] : nil)
            guard let desiredName else { continue }
            let container = monitor.getWorkspacesContainerOrCreate()
            if isSpanned(desiredName) {
                let primary = Workspace.existing(byName: desiredName) ?? Workspace.get(byName: desiredName)
                if primary.workspaceMonitorInfo.persistentId == monId {
                    _ = container.setVisibleWorkspace(primary)
                } else {
                    let slice = Workspace.spanSlice(owner: desiredName, on: monitor)
                    _ = container.setVisibleWorkspace(slice)
                }
            } else if let ws = Workspace.existing(byName: desiredName),
                      ws.workspaceMonitorInfo.persistentId == monId
            {
                _ = container.setVisibleWorkspace(ws)
            }
        }

        // 4. Restore focus to the remembered focused monitor if available.
        if let focusedMonId = snapshot?.focusedMonitorId,
           let focusedMonitor = monitorsById[focusedMonId]
        {
            _ = focusedMonitor.info.visibleWorkspace.focusWorkspace()
        }
    }

    // MARK: - Helpers

    private func restorePreSpanWorkspace(on monitor: Monitor, excludingLogicalName: String) {
        let monId = monitor.info.persistentId
        let container = monitor.getWorkspacesContainerOrCreate()
        if let prevName = preSpanVisibleWorkspace.removeValue(forKey: monId),
           prevName != excludingLogicalName,
           !isSpanned(prevName),
           let prevWs = Workspace.existing(byName: prevName),
           prevWs.nodeMonitorInfo?.persistentId == monId
        {
            _ = container.setVisibleWorkspace(prevWs)
            return
        }
        let stub = getStubWorkspace(for: monitor.info)
        _ = container.setVisibleWorkspace(stub)
    }

    private func foldSlice(_ slice: Workspace, into target: Workspace, recordMonitorId: String?) {
        if let recordMonitorId {
            for window in slice.allLeafWindowsRecursive {
                state.spannedWindowMonitors[target.logicalName, default: [:]][window.windowId] = recordMonitorId
            }
        }
        let sliceRoot = slice.children.filterIsInstance(of: TilingContainer.self).first
        if let sliceRoot, !sliceRoot.children.isEmpty {
            let targetRoot = target.rootTilingContainer
            let targetWasEmpty = targetRoot.children.isEmpty
            if targetWasEmpty {
                targetRoot.changeOrientation(sliceRoot.orientation)
                targetRoot.layout = sliceRoot.layout
            }
            for child in Array(sliceRoot.children) {
                child.bind(to: targetRoot, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            }
        }
        for window in Array(slice.existingFloatingWindows) {
            window.bindAsFloatingWindow(to: target)
        }
        if let fullscreen = slice.children.filterIsInstance(of: MacosFullscreenWindowsContainer.self).first {
            for window in Array(fullscreen.children.filterIsInstance(of: Window.self)) {
                window.bind(to: target.macOsNativeFullscreenWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            }
        }
        if let hidden = slice.children.filterIsInstance(of: MacosHiddenAppsWindowsContainer.self).first {
            for window in Array(hidden.children.filterIsInstance(of: Window.self)) {
                window.bind(to: target.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            }
        }
    }

    private func restoreSpannedWindows(
        for logicalName: String,
        primary: Workspace,
        monitorsById: [String: Monitor],
    ) {
        guard let saved = state.spannedWindowMonitors[logicalName], !saved.isEmpty else { return }
        let primaryMonId = primary.workspaceMonitorInfo.persistentId
        let family = Workspace.family(for: logicalName)
        let windows = family.flatMap(\.allLeafWindowsRecursive)
        for window in windows {
            guard let desiredMonId = saved[window.windowId],
                  let desiredMonitor = monitorsById[desiredMonId],
                  window.nodeMonitorInfo?.persistentId != desiredMonId
            else { continue }
            let destination: Workspace = desiredMonId == primaryMonId
                ? primary
                : Workspace.spanSlice(owner: logicalName, on: desiredMonitor)
            if window.isFloating {
                window.bindAsFloatingWindow(to: destination)
            } else if window.parent is TilingContainer {
                window.bind(to: destination.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            }
        }
    }

    private func topologyKey(_ monitorIds: [String]) -> String {
        monitorIds.sorted().joined(separator: "\u{1F}")
    }
}
