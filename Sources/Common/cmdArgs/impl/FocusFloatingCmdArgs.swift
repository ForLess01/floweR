public struct FocusFloatingCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .focusFloating,
        help: focus_floating_help_generated,
        flags: [:],
        posArgs: [],
    )
}
