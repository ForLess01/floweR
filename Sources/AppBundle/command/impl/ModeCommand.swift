import AppKit
import Common

struct ModeCommand: Command {
    let args: ModeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let mode = args.targetMode.val
        guard config.modes[mode] != nil else {
            return .fail(io.err("Unknown binding mode \(mode.singleQuoted)"))
        }
        await activateMode_nonCancellable(mode)
        return .succ
    }
}
