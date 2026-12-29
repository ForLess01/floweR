/// The config options that the menu bar popup can change
struct PopupSettings: Equatable {
    var startAtLogin: Bool
    var avoidCrowdedWorkspaces: Bool
    var showWorkspaceNotice: Bool
    var showFloatingWindowsIndicator: Bool
    var floatingWindowsIndicatorOrientation: FloatingIndicatorOrientation
    var noticePosition: NoticePosition
}

extension PopupSettings {
    init(_ config: Config) {
        startAtLogin = config.startAtLogin
        avoidCrowdedWorkspaces = config.avoidCrowdedWorkspaces
        showWorkspaceNotice = config.showWorkspaceNotice
        showFloatingWindowsIndicator = config.showFloatingWindowsIndicator
        floatingWindowsIndicatorOrientation = config.floatingWindowsIndicatorOrientation
        noticePosition = config.noticePosition
    }
}

enum GapValueSnapshot: Equatable {
    case constant(Int)
    case perMonitor(defaultValue: Int)

    init(_ dynamic: DynamicConfigValue<Int>) {
        switch dynamic {
            case .constant(let value): self = .constant(value)
            case .perMonitor(_, let defaultValue): self = .perMonitor(defaultValue: defaultValue)
        }
    }
}

struct ScratchpadShortcutSnapshot: Equatable, Hashable, Identifiable {
    let mode: String
    let keyNotation: String
    let appQuery: String

    var id: String { "\(mode):\(keyNotation):\(appQuery)" }
}

/// Full config snapshot rendered by the native Settings window.
struct AppSettingsSnapshot: Equatable {
    var startAtLogin: Bool
    var autoReloadConfig: Bool
    var focusFollowsMouse: Bool
    var automaticallyUnhideMacosHiddenApps: Bool
    var keyMappingPreset: KeyMapping.Preset

    var defaultRootContainerLayout: Layout
    var defaultRootContainerOrientation: DefaultContainerOrientation
    var accordionPadding: Int
    var avoidCrowdedWorkspaces: Bool
    var floatWindowsWithoutFullscreenButton: Bool
    var enableNormalizationFlattenContainers: Bool
    var enableNormalizationOppositeOrientation: Bool

    var gapInnerHorizontal: GapValueSnapshot
    var gapInnerVertical: GapValueSnapshot
    var gapOuterTop: GapValueSnapshot
    var gapOuterBottom: GapValueSnapshot
    var gapOuterLeft: GapValueSnapshot
    var gapOuterRight: GapValueSnapshot

    var showWorkspaceNotice: Bool
    var noticePosition: NoticePosition
    var showFloatingWindowsIndicator: Bool
    var floatingWindowsIndicatorOrientation: FloatingIndicatorOrientation

    var summonOnActivateApps: [String]
    var scratchpadShortcuts: [ScratchpadShortcutSnapshot]
}

extension AppSettingsSnapshot {
    init(_ config: Config) {
        startAtLogin = config.startAtLogin
        autoReloadConfig = config.autoReloadConfig
        focusFollowsMouse = config.focusFollowsMouse.enabled
        automaticallyUnhideMacosHiddenApps = config.automaticallyUnhideMacosHiddenApps
        keyMappingPreset = config.keyMapping.preset

        defaultRootContainerLayout = config.defaultRootContainerLayout
        defaultRootContainerOrientation = config.defaultRootContainerOrientation
        accordionPadding = config.accordionPadding
        avoidCrowdedWorkspaces = config.avoidCrowdedWorkspaces
        floatWindowsWithoutFullscreenButton = config.floatWindowsWithoutFullscreenButton
        enableNormalizationFlattenContainers = config.enableNormalizationFlattenContainers
        enableNormalizationOppositeOrientation = config.enableNormalizationOppositeOrientationForNestedContainers

        gapInnerHorizontal = GapValueSnapshot(config.gaps.inner.horizontal)
        gapInnerVertical = GapValueSnapshot(config.gaps.inner.vertical)
        gapOuterTop = GapValueSnapshot(config.gaps.outer.top)
        gapOuterBottom = GapValueSnapshot(config.gaps.outer.bottom)
        gapOuterLeft = GapValueSnapshot(config.gaps.outer.left)
        gapOuterRight = GapValueSnapshot(config.gaps.outer.right)

        showWorkspaceNotice = config.showWorkspaceNotice
        noticePosition = config.noticePosition
        showFloatingWindowsIndicator = config.showFloatingWindowsIndicator
        floatingWindowsIndicatorOrientation = config.floatingWindowsIndicatorOrientation

        summonOnActivateApps = config.summonOnActivateApps
        scratchpadShortcuts = config.modes
            .sorted { $0.key < $1.key }
            .flatMap { modeName, mode in
                mode.bindings.values.compactMap { binding -> ScratchpadShortcutSnapshot? in
                    guard let command = firstScratchpadCommand(in: binding.commands) else {
                        return nil
                    }
                    return ScratchpadShortcutSnapshot(
                        mode: modeName,
                        keyNotation: binding.descriptionWithKeyNotation,
                        appQuery: command.args.app.val,
                    )
                }
            }
            .sorted { ($0.mode, $0.keyNotation) < ($1.mode, $1.keyNotation) }
    }
}

private func firstScratchpadCommand(in shell: Shell<any Command>) -> ScratchpadCommand? {
    switch shell {
        case .empty: nil
        case .cmd(let command): command as? ScratchpadCommand
        case .pipe(let items), .and(let items), .or(let items), .seq(let items):
            items.lazy.compactMap(firstScratchpadCommand(in:)).first
    }
}
