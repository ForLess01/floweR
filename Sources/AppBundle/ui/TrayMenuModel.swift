import AppKit
import Common

public final class TrayMenuModel: ObservableObject {
    @MainActor public static let shared = TrayMenuModel()

    private init() {}

    @Published var trayText: String = ""
    @Published var trayItems: [TrayItem] = []
    /// Is "layouting" enabled
    @Published var isEnabled: Bool = true
    @Published var workspaces: [WorkspaceViewModel] = []
    @Published var monitorCount: Int = 1
    @Published var focusedWorkspaceName: String = ""
    @Published var isFocusedWorkspaceSpanned: Bool = false
    @Published var menuBarSettings: MenuBarSettings = MenuBarSettings()
    @Published var popupSettings: PopupSettings = PopupSettings(Config())
    @Published var appSettings: AppSettingsSnapshot = AppSettingsSnapshot(Config())
    @Published var configPath: String = ""
    @Published var lastReloadConfigContainedWarnings: Bool = false
    @Published var axPermissionStatus: AxPermissionStatus = .waiting
}

enum AxPermissionStatus: Equatable {
    case granted
    case waiting
    case settingsOpened
}

@MainActor func updateTrayText() {
    let sortedMonitors = globalSortedMonitorInfos
    let focus = globalFocus
    let focusedLogicalName = focus.workspace.logicalName
    let model = TrayMenuModel.shared
    // This runs on every refresh. Publishing an equal value would still redraw the menu bar item.
    func publish<T: Equatable>(_ path: ReferenceWritableKeyPath<TrayMenuModel, T>, _ value: T) {
        if model[keyPath: path] != value { model[keyPath: path] = value }
    }

    let modePrefix = activeMode?.takeIf { $0 != mainModeId }?.first.map { "(\($0.uppercased())) " } ?? ""
    let allMonitorsShowingFocusedSpanned = sortedMonitors.count > 1 &&
        monitorTopology.isSpanned(focusedLogicalName) &&
        sortedMonitors.allSatisfy { $0.visibleWorkspace.logicalName == focusedLogicalName }

    let trayText: String
    if allMonitorsShowingFocusedSpanned {
        let hasFullscreen = focus.workspace.logicalFamily.contains { $0.allLeafWindowsRecursive.contains(where: \.isFullscreen) }
        let name = hasFullscreen ? "[\(focusedLogicalName)]" : focusedLogicalName
        trayText = "\(modePrefix)\(name) ⇄"
    } else {
        trayText = modePrefix +
            sortedMonitors
            .lazy
            .map {
                let visibleWs = $0.visibleWorkspace
                let hasFullscreenWindows = visibleWs.allLeafWindowsRecursive.contains { $0.isFullscreen }
                let logicalName = visibleWs.logicalName
                let visibleWorkspaceName = hasFullscreenWindows ? "[\(logicalName)]" : logicalName
                return (visibleWs == focus.workspace && sortedMonitors.count > 1 ? "*" : "") + visibleWorkspaceName
            }
            .joined(separator: " │ ")
    }
    publish(\.trayText, trayText)
    publish(\.monitorCount, sortedMonitors.count)
    publish(\.focusedWorkspaceName, focusedLogicalName)
    publish(\.isFocusedWorkspaceSpanned, monitorTopology.isSpanned(focusedLogicalName))
    publish(\.workspaces, Workspace.userWorkspaces.map { workspace in
        let family = workspace.logicalFamily
        let isSpanned = monitorTopology.isSpanned(workspace.name)
        let isVisible = family.contains(where: \.isVisible)
        let hasFullscreenWindows = family.contains { $0.allLeafWindowsRecursive.contains(where: \.isFullscreen) }
        let floatingCount = family.sumOfInt { $0.existingFloatingWindows.count(where: { $0.lifeStatus.isInhabited }) }
        let monitorName: String? =
            if sortedMonitors.count > 1 {
                if isSpanned {
                    "All Screens"
                } else if isVisible {
                    workspace.workspaceMonitorInfo.name
                } else {
                    nil
                }
            } else {
                nil
            }
        return WorkspaceViewModel(
            name: workspace.name,
            monitorName: monitorName,
            isFocused: focusedLogicalName == workspace.name,
            isEffectivelyEmpty: family.allSatisfy(\.isEffectivelyEmpty),
            isVisible: isVisible,
            isSpanned: isSpanned,
            hasFullscreenWindows: hasFullscreenWindows,
            floatingCount: floatingCount,
            apps: workspace.logicalAppBadges,
        )
    })

    var items: [TrayItem]
    if allMonitorsShowingFocusedSpanned {
        let hasFullscreen = focus.workspace.logicalFamily.contains { $0.allLeafWindowsRecursive.contains(where: \.isFullscreen) }
        items = [
            TrayItem(
                type: .workspace,
                name: focusedLogicalName,
                isActive: true,
                isSpanned: true,
                hasFullscreenWindows: hasFullscreen,
            ),
        ]
    } else {
        items = sortedMonitors.enumerated().map { idx, monitor in
            let visibleWs = monitor.visibleWorkspace
            let hasFullscreenWindows = visibleWs.allLeafWindowsRecursive.contains { $0.isFullscreen }
            return TrayItem(
                type: .workspace,
                name: visibleWs.logicalName,
                isActive: visibleWs == focus.workspace,
                isSpanned: monitorTopology.isSpanned(visibleWs.logicalName),
                hasFullscreenWindows: hasFullscreenWindows,
                uniqueKey: "\(idx)",
            )
        }
    }
    let mode = activeMode?.takeIf { $0 != mainModeId }?.first.map {
        TrayItem(type: .mode, name: $0.uppercased(), isActive: true, hasFullscreenWindows: false)
    }
    if let mode {
        items.insert(mode, at: 0)
    }
    publish(\.trayItems, items)
}

struct WorkspaceViewModel: Hashable {
    let name: String
    /// Only when the workspace is on the screen (or spanned) and there are several monitors
    let monitorName: String?
    let isFocused: Bool
    let isEffectivelyEmpty: Bool
    let isVisible: Bool
    let isSpanned: Bool
    let hasFullscreenWindows: Bool
    let floatingCount: Int
    let apps: [AppBadge]
}

enum TrayItemType: String, Hashable {
    case mode
    case workspace
}

private let validLetters = "A" ... "Z"

struct TrayItem: Hashable, Identifiable {
    let type: TrayItemType
    let name: String
    let isActive: Bool
    var isSpanned: Bool = false
    let hasFullscreenWindows: Bool
    var uniqueKey: String = ""
    var systemImageName: String? {
        // System image type is only valid for numbers 0 to 50 and single capital char workspace name
        switch Int(name) {
            case let number?: if !(0 ... 50).contains(number) { return nil }
            case nil where name.count == 1: if !validLetters.contains(name) { return nil }
            default: return nil
        }
        let lowercasedName = name.lowercased()
        return switch type {
            case .mode: "\(lowercasedName).circle"
            case .workspace where isActive: "\(lowercasedName).square.fill"
            case .workspace: "\(lowercasedName).square"
        }
    }
    var id: String {
        return type.rawValue + name + (uniqueKey.isEmpty ? "" : "-\(uniqueKey)")
    }
}
