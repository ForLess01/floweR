import Common

struct UndoLayoutCommand: Command {
    let args: UndoLayoutCmdArgs
    let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard !serverArgs.isReadOnly else { return .fail(io.err("Can't change layout in read-only mode")) }
        return workflow.undo(io)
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
