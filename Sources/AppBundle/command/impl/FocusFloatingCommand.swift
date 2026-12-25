import AppKit
import Common

@MainActor private var floatingCycleWorkspaceName: String? = nil
@MainActor private var floatingCycleVisited: Set<OpaqueWindowId> = []

struct FocusFloatingCommand: Command {
    let args: FocusFloatingCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        let floating = workspace.floatingWindows.filter { $0.lifeStatus.isInhabited }
        guard !floating.isEmpty else {
            floatingCycleVisited = []
            floatingCycleWorkspaceName = nil
            return .fail(io.err("No floating windows on workspace '\(workspace.name)'"))
        }

        if floatingCycleWorkspaceName != workspace.name {
            floatingCycleWorkspaceName = workspace.name
            floatingCycleVisited = []
        }

        let current = target.windowOrNil
        if let current, current.isFloating {
            floatingCycleVisited.insert(current.windowId)
            if let nextFloating = floating.first(where: { !floatingCycleVisited.contains($0.windowId) }) {
                floatingCycleVisited.insert(nextFloating.windowId)
                return .from(bool: nextFloating.focusWindow())
            }
            floatingCycleVisited = []
            if let tiled = workspace.rootTilingContainer.mostRecentWindowRecursive {
                return .from(bool: tiled.focusWindow())
            }
            // Workspace only has floating windows: wrap to the next floating window if there are several
            if let currentIndex = floating.firstIndex(of: current), floating.count > 1 {
                let next = floating[(currentIndex + 1) % floating.count]
                floatingCycleVisited = [next.windowId]
                return .from(bool: next.focusWindow())
            }
            return .succ
        } else {
            let targetFloating = (workspace.floatingWindowsContainer.mostRecentInhabitedChild as? Window) ?? floating[0]
            floatingCycleVisited = [targetFloating.windowId]
            return .from(bool: targetFloating.focusWindow())
        }
    }
}

@MainActor func resetFloatingCycleStateForTests() {
    floatingCycleWorkspaceName = nil
    floatingCycleVisited = []
}
