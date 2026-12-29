import Common

struct MoveNodeToWorkspaceCommand: Command {
    let args: MoveNodeToWorkspaceCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        let subjectWs = window.nodeWorkspace
        let targetWorkspace: Workspace
        switch args.target.val {
            case .relative(let nextPrev):
                guard let subjectWs else { return .fail(io.err("Window \(window.windowId) doesn't belong to any workspace")) }
                let ws = getNextPrevWorkspace(
                    current: subjectWs,
                    isNext: nextPrev == .next,
                    wrapAround: args.wrapAround,
                    stdin: args.useStdin ? io.readStdin() : nil,
                    target: target,
                )
                guard let ws = ws.getOrNil(appendErrorTo: &io.stderr) else { return .fail }
                targetWorkspace = ws
            case .direct(let name):
                let primary = Workspace.get(byName: name.raw)
                if window.nodeWorkspace?.logicalName == primary.name {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("Window '\(window.windowId)' already belongs to workspace '\(primary.name)'. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                targetWorkspace = monitorTopology.destinationWorkspace(
                    for: primary,
                    preferredMonitorId: window.nodeMonitorInfo?.persistentId,
                )
        }
        return moveWindowToWorkspace(window, targetWorkspace, io, focusFollowsWindow: args.focusFollowsWindow, failIfNoop: args.failIfNoop)
    }
}

@MainActor
func moveWindowToWorkspace(_ window: Window, _ targetWorkspace: Workspace, _ io: CmdIo, focusFollowsWindow: Bool, failIfNoop: Bool, index: Int = INDEX_BIND_LAST) -> BinaryExitCode {
    if window.nodeWorkspace == targetWorkspace {
        return switch failIfNoop {
            case true: .fail
            case false:
                .succ(io.err("Window '\(window.windowId)' already belongs to workspace '\(targetWorkspace.name)'. Tip: use --fail-if-noop to exit with non-zero code"))
        }
    }
    let targetContainer: NonLeafTreeNodeObject = window.isFloating
        ? targetWorkspace.floatingWindowsContainer
        : targetWorkspace.rootTilingContainer
    let sourceWorkspace = window.nodeWorkspace
    window.bind(to: targetContainer, adaptiveWeight: WEIGHT_AUTO, index: index)
    // The user decides where the window goes, even to a full workspace. floweR only picks the most comfortable spot there.
    if config.avoidCrowdedWorkspaces && index == INDEX_BIND_LAST && window.parent is TilingContainer,
       let spot = targetWorkspace.leastCrowdedSpot(for: window)
    {
        window.bindAsTile(at: spot)
    }
    placementLearner.recordManualMove(window, from: sourceWorkspace, to: targetWorkspace)
    return .from(bool: focusFollowsWindow ? window.focusWindow() : true)
}
