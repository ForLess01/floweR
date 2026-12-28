import Common

struct UndoLayoutCommand: Command {
    let args: UndoLayoutCmdArgs
    let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard !serverArgs.isReadOnly else { return .fail(io.err("Can't change layout in read-only mode")) }
        return placementLearner.takingBackUndoneMoves { workflow.undo(io) }
    }
}

struct SceneCommand: Command {
    let args: SceneCmdArgs
    var shouldResetClosedWindowsCache: Bool { args.action.val == .apply }

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        if args.action.val == .apply && serverArgs.isReadOnly { return .fail(io.err("Can't apply a scene in read-only mode")) }
        return await workflow.runScene(args.action.val, name: args.name, io)
    }
}

struct DrawerCommand: Command {
    let args: DrawerCmdArgs
    var shouldResetClosedWindowsCache: Bool { args.action.val != .set }

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard !serverArgs.isReadOnly else { return .fail(io.err("Can't use the drawer in read-only mode")) }
        var target: Window?
        if args.action.val == .set {
            guard let selection = args.resolveTargetOrReportError(env, io) else { return .fail }
            target = selection.windowOrNil
        }
        return await workflow.runDrawer(args.action.val, target: target, io)
    }
}

struct ScratchpadCommand: Command {
    let args: ScratchpadCmdArgs
    let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard !serverArgs.isReadOnly else { return .fail(io.err("Can't use scratchpad in read-only mode")) }
        return await scratchpad.toggle(app: args.app.val, io)
    }
}

struct PlacementCommand: Command {
    let args: PlacementCmdArgs
    let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        switch args.action.val {
            case .list:
                for placement in placementLearner.learnedPlacements {
                    io.out("\(placement.app) | \(placement.appName) | \(placement.workspace)")
                }
                return .succ
            case .status:
                io.out(placementLearner.statusLines())
                return .succ
            case .reset:
                placementLearner.reset()
                return .succ
            case .export:
                let toml = placementLearner.exportToml()
                if !toml.isEmpty { io.out(toml) }
                return .succ
            case .forget:
                let app = args.app.orDie()
                guard placementLearner.forget(app: app) != nil else {
                    return .fail(io.err("RSpace hasn't learned where '\(app)' opens"))
                }
                return .succ
            case .forgetLast:
                guard placementLearner.forgetLast() != nil else {
                    return .fail(io.err("RSpace hasn't learned any placement yet"))
                }
                return .succ
        }
    }
}
