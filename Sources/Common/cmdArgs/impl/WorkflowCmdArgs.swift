public struct UndoLayoutCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }

    public static let parser: CmdParser<Self> = .init(kind: .undoLayout, help: undo_layout_help_generated, flags: [:], posArgs: [])
}

public struct SceneCmdArgs: CmdArgs {
    public enum Action: String, CaseIterable, Sendable {
        case list, save, apply, delete
    }

    public var commonState: CmdArgsCommonState
    public var action: Lateinit<Action> = .uninitialized
    public var name: String?

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }

    public static let parser: CmdParser<Self> = .init(
        kind: .scene,
        help: scene_help_generated,
        flags: [:],
        posArgs: [
            newMandatoryPosArgParser(\.action, { .init(parseEnum($0.arg, Action.self), advanceBy: 1) }, placeholder: Action.unionLiteral),
            doubleDashArg(mandatory: false),
            ArgParser(\.name, upcastArgParserFun(consumeStrCliArg), context: PosArgParserContext(argPlaceholderIfMandatory: nil)),
        ],
    )
}

func parseSceneCmdArgs(_ args: StrArrSlice) -> ParsedCmd<SceneCmdArgs> {
    parseSpecificCmdArgs(SceneCmdArgs(rawArgs: args), args)
        .filter("'scene list' takes no name; save, apply and delete require a name") {
            ($0.action.val == .list) == ($0.name == nil) && $0.name?.isEmpty != true
        }
}

public struct DrawerCmdArgs: CmdArgs {
    public enum Action: String, CaseIterable, Sendable {
        case set, toggle, clear
    }

    public var commonState: CmdArgsCommonState
    public var action: Lateinit<Action> = .uninitialized

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }

    public static let parser: CmdParser<Self> = .init(
        kind: .drawer,
        help: drawer_help_generated,
        flags: ["--window-id": windowIdSubArgParser()],
        posArgs: [
            newMandatoryPosArgParser(\.action, { .init(parseEnum($0.arg, Action.self), advanceBy: 1) }, placeholder: Action.unionLiteral),
        ],
    )
}

func parseDrawerCmdArgs(_ args: StrArrSlice) -> ParsedCmd<DrawerCmdArgs> {
    parseSpecificCmdArgs(DrawerCmdArgs(rawArgs: args), args)
        .filter("--window-id is only supported by 'drawer set'") { $0.windowId == nil || $0.action.val == .set }
}

public struct PlacementCmdArgs: CmdArgs {
    public enum Action: String, CaseIterable, Sendable {
        case list, status, forget, forgetLast = "forget-last", reset, export
    }

    public var commonState: CmdArgsCommonState
    public var action: Lateinit<Action> = .uninitialized
    public var app: String?

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }

    public static let parser: CmdParser<Self> = .init(
        kind: .placement,
        help: placement_help_generated,
        flags: [:],
        posArgs: [
            newMandatoryPosArgParser(\.action, { .init(parseEnum($0.arg, Action.self), advanceBy: 1) }, placeholder: Action.unionLiteral),
            doubleDashArg(mandatory: false),
            ArgParser(\.app, upcastArgParserFun(consumeStrCliArg), context: PosArgParserContext(argPlaceholderIfMandatory: nil)),
        ],
    )
}

func parsePlacementCmdArgs(_ args: StrArrSlice) -> ParsedCmd<PlacementCmdArgs> {
    parseSpecificCmdArgs(PlacementCmdArgs(rawArgs: args), args)
        .filter("'placement forget' requires an app; the other actions take no app") {
            ($0.action.val == .forget) == ($0.app != nil) && $0.app?.isEmpty != true
        }
}

public struct ScratchpadCmdArgs: CmdArgs {
    public var commonState: CmdArgsCommonState
    public var app: Lateinit<String> = .uninitialized

    public init(rawArgs: StrArrSlice) { commonState = .init(rawArgs) }

    public static let parser: CmdParser<Self> = .init(
        kind: .scratchpad,
        help: scratchpad_help_generated,
        flags: [:],
        posArgs: [
            doubleDashArg(mandatory: false),
            newMandatoryPosArgParser(\.app, consumeStrCliArg, placeholder: "<app>"),
        ],
    )
}

func parseScratchpadCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ScratchpadCmdArgs> {
    parseSpecificCmdArgs(ScratchpadCmdArgs(rawArgs: args), args)
        .filter("Enter an app bundle id or name") { !$0.app.val.trim().isEmpty }
}
