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
