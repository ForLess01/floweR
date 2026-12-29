@testable import AppBundle
import AppKit
import Combine
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TrayMenuModelTest {
    init() { setUpWorkspacesForTests() }

    @Test func aRefreshThatChangesNothingDoesntRedrawTheMenuBar() {
        check(Workspace.get(byName: "1").focusWorkspace())
        TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        updateTrayText()
        var published = 0
        let subscription = TrayMenuModel.shared.objectWillChange.sink { published += 1 }
        defer { subscription.cancel() }

        updateTrayText()
        assertEquals(published, 0)

        check(Workspace.get(byName: "2").focusWorkspace())
        updateTrayText()
        assertEquals(TrayMenuModel.shared.trayText, "2")
        #expect(published > 0)
    }

    @Test func anAppWithSeveralWindowsHasOneIcon() {
        let workspace = Workspace.get(byName: "1")
        check(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        assertEquals(workspace.appBadges, [AppBadge(TestApp.shared)])
        updateTrayText()
        assertEquals(TrayMenuModel.shared.workspaces.first { $0.name == "1" }?.apps, [AppBadge(TestApp.shared)])
    }

    @Test func theSettingsPopupFollowsTheConfig() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "flower-popup-\(UUID().uuidString).toml")
        try "config-version = 2\nnotice-position = 'center'\nshow-workspace-notice = false\n[mode.main.binding]\n".write(to: file, atomically: true, encoding: .utf8)
        let (previousUrl, previousMode, previousSettings) = (configUrl, activeMode, TrayMenuModel.shared.popupSettings)
        defer {
            try? FileManager.default.removeItem(at: file)
            (configUrl, activeMode, TrayMenuModel.shared.popupSettings) = (previousUrl, previousMode, previousSettings)
        }
        #expect(await reloadConfig_nonCancellable(args: ReloadConfigCmdArgs(rawArgs: []).with(\.noGui, true), forceConfigUrl: file).isOk)
        assertEquals(TrayMenuModel.shared.popupSettings.noticePosition, .center)
        assertEquals(TrayMenuModel.shared.popupSettings.showWorkspaceNotice, false)
    }

    /// macOS gives 16-bit icons, which made the menu bar image opaque in light mode
    @Test func iconsAreSmallBitmapsWithTransparency() throws {
        let icon = AppIcons.icon(AppBadge(bundleId: "com.apple.finder", name: "Finder"))
        let bitmap = try #require(icon.representations.singleOrNil() as? NSBitmapImageRep)
        assertEquals(bitmap.bitsPerSample, 8)
        assertEquals(bitmap.pixelsWide, 96)
        assertEquals(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        #expect(bitmap.colorAt(x: 48, y: 48)?.alphaComponent == 1)
    }
}
