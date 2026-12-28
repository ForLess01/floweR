import AppKit
import Common

struct SummonWorkspaceCommand: Command {
    let args: SummonWorkspaceCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let workspace = Workspace.get(byName: args.target.val.raw)
        let monitor = globalFocus.workspace.workspaceMonitorInfo
        if monitor.visibleWorkspace.logicalName == workspace.name {
            if workspace.isSpanned && Monitor.all.count > 1 &&
                Monitor.all.contains(where: { $0.info.visibleWorkspace.logicalName != workspace.name })
            {
                monitorTopology.activateSpannedIfNeeded(for: workspace)
                return .succ
            }
            return switch args.failIfNoop {
                case true: .fail
                case false:
                    .succ(io.err("Workspace '\(workspace.name)' is already visible on the focused monitor. Tip: use --fail-if-noop to exit with non-zero code"))
            }
        }
        if workspace.isSpanned && Monitor.all.count > 1 {
            let dest = monitorTopology.destinationWorkspace(for: workspace, preferredMonitorId: monitor.persistentId)
            return .from(bool: dest.focusWorkspace())
        }
        if moveOrSwapWorkspace(workspace, to: monitor) {
            return .from(bool: workspace.focusWorkspace())
        } else {
            return .fail(io.err("Can't move workspace '\(workspace.name)' to monitor '\(monitor.name)'. workspace-to-monitor-force-assignment doesn't allow it"))
        }
    }
}
