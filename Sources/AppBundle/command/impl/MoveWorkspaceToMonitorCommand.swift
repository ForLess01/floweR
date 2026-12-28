import AppKit
import Common

struct MoveWorkspaceToMonitorCommand: Command {
    let args: MoveWorkspaceToMonitorCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let focusedWorkspace = target.workspace.primaryWorkspace
        if focusedWorkspace.isSpanned && Monitor.all.count > 1 {
            return .succ(io.err("Workspace '\(focusedWorkspace.name)' is enabled on all screens"))
        }
        let prevMonitor = focusedWorkspace.workspaceMonitorInfo

        switch args.target.val.resolve(prevMonitor, wrapAround: args.wrapAround) {
            case .success(let targetMonitor):
                if targetMonitor.persistentId == prevMonitor.persistentId {
                    return .succ
                }
                if moveOrSwapWorkspace(focusedWorkspace, to: targetMonitor) {
                    return .succ
                } else {
                    return .fail(io.err(
                        "Can't move workspace '\(focusedWorkspace.name)' to monitor '\(targetMonitor.name)'. workspace-to-monitor-force-assignment doesn't allow it",
                    ))
                }
            case .failure(let msg):
                return .fail(io.err(msg))
        }
    }
}

/// Moves `workspace` to `targetMonitor`. When `workspace` is currently visible on another monitor and
/// `targetMonitor`'s visible workspace can move back, swaps the two cleanly instead of leaving a stub workspace.
@MainActor
@discardableResult
func moveOrSwapWorkspace(_ workspace: Workspace, to targetMonitor: MonitorInfo) -> Bool {
    let workspace = workspace.primaryWorkspace
    if workspace.isSpanned && Monitor.all.count > 1 { return false }
    let prevMonitor = workspace.workspaceMonitorInfo
    if targetMonitor.persistentId == prevMonitor.persistentId { return true }

    let wasVisibleOnPrev = workspace.isVisible
    let targetVisible = targetMonitor.visibleWorkspace

    // Verify target monitor can accept `workspace` before mutating anything.
    if let forceAssigned = workspace.forceAssignedMonitorInfo,
       forceAssigned.persistentId != targetMonitor.persistentId
    {
        return false
    }

    let canSwap = wasVisibleOnPrev &&
        targetVisible != workspace &&
        !targetVisible.isSpanSlice &&
        !targetVisible.isSpanned &&
        (targetVisible.forceAssignedMonitorInfo == nil || targetVisible.forceAssignedMonitorInfo?.persistentId == prevMonitor.persistentId)

    guard targetMonitor.setVisibleWorkspace(workspace) else { return false }
    monitorTopology.recordManualWorkspaceAssignment(workspace, to: targetMonitor.toMonitorOrRearrangeMonitors())

    if wasVisibleOnPrev {
        if canSwap, prevMonitor.setVisibleWorkspace(targetVisible) {
            monitorTopology.recordManualWorkspaceAssignment(targetVisible, to: prevMonitor.toMonitorOrRearrangeMonitors())
        } else {
            let stubWorkspace = getStubWorkspace(for: prevMonitor)
            check(
                prevMonitor.setVisibleWorkspace(stubWorkspace),
                "getStubWorkspace generated incompatible stub workspace (\(stubWorkspace)) for the monitor (\(prevMonitor))",
            )
        }
    }
    return true
}
