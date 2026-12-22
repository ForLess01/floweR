/// The config options that the menu bar popup can change
struct PopupSettings: Equatable {
    var startAtLogin: Bool
    var avoidCrowdedWorkspaces: Bool
    var showWorkspaceNotice: Bool
    var noticePosition: NoticePosition
}

extension PopupSettings {
    init(_ config: Config) {
        startAtLogin = config.startAtLogin
        avoidCrowdedWorkspaces = config.avoidCrowdedWorkspaces
        showWorkspaceNotice = config.showWorkspaceNotice
        noticePosition = config.noticePosition
    }
}
