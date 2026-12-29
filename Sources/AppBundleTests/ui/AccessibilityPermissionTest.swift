@testable import AppBundle
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct AccessibilityPermissionTest {
    @Test func startupGrantsImmediatelyWhenAlreadyTrusted() async {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var events: [String] = []
        let client = AccessibilityPermissionClient(
            isTrusted: { prompt in
                events.append("isTrusted:\(prompt)")
                return true
            },
            resetStaleEntry: { events.append("reset") },
            openURL: { _ in
                events.append("openURL")
                return true
            },
            sleep: { events.append("sleep") },
        )

        await waitForAccessibilityPermission_nonCancellable(client: client)

        assertEquals(TrayMenuModel.shared.axPermissionStatus, .granted)
        assertEquals(events, ["isTrusted:false"])
    }

    @Test func startupResetsBeforePromptingAndPollsUntilGranted() async {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var events: [String] = []
        var pollChecks = 0
        let client = AccessibilityPermissionClient(
            isTrusted: { prompt in
                events.append("isTrusted:\(prompt)")
                if prompt { return false }
                pollChecks += 1
                // First check is initial check (false), second is after 1st sleep (false), third is after 2nd sleep (true)
                return pollChecks >= 3
            },
            resetStaleEntry: { events.append("reset") },
            openURL: { _ in true },
            sleep: { events.append("sleep") },
        )

        await waitForAccessibilityPermission_nonCancellable(client: client)

        assertEquals(TrayMenuModel.shared.axPermissionStatus, .granted)
        assertEquals(events, [
            "isTrusted:false",
            "reset",
            "isTrusted:true",
            "sleep",
            "isTrusted:false",
            "sleep",
            "isTrusted:false",
        ])
    }

    @Test func openSettingsPromptsAndOpensPrimaryAccessibilityURL() {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var events: [String] = []
        var openedURLs: [URL] = []
        let client = AccessibilityPermissionClient(
            isTrusted: { prompt in
                events.append("isTrusted:\(prompt)")
                return false
            },
            resetStaleEntry: { events.append("reset") },
            openURL: { url in
                openedURLs.append(url)
                return true
            },
            sleep: {},
        )

        let result = requestAccessibilityPermissionAndOpenSettings(client: client)

        assertEquals(result, .openedSettings)
        assertEquals(TrayMenuModel.shared.axPermissionStatus, .settingsOpened)
        assertEquals(events, ["isTrusted:false", "isTrusted:true"])
        assertEquals(openedURLs, [accessibilitySettingsURLs[0]])
    }

    @Test func openSettingsFallsBackToNextURLWhenFirstFails() {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var openedURLs: [URL] = []
        let client = AccessibilityPermissionClient(
            isTrusted: { _ in false },
            resetStaleEntry: {},
            openURL: { url in
                openedURLs.append(url)
                return openedURLs.count == 2
            },
            sleep: {},
        )

        let result = requestAccessibilityPermissionAndOpenSettings(client: client)

        assertEquals(result, .openedSettings)
        assertEquals(TrayMenuModel.shared.axPermissionStatus, .settingsOpened)
        assertEquals(openedURLs, [accessibilitySettingsURLs[0], accessibilitySettingsURLs[1]])
    }

    @Test func openSettingsReportsFailureWhenAllURLsFail() {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var openedURLs: [URL] = []
        let client = AccessibilityPermissionClient(
            isTrusted: { _ in false },
            resetStaleEntry: {},
            openURL: { url in
                openedURLs.append(url)
                return false
            },
            sleep: {},
        )

        let result = requestAccessibilityPermissionAndOpenSettings(client: client)

        assertEquals(result, .failedToOpenSettings)
        assertEquals(TrayMenuModel.shared.axPermissionStatus, .waiting)
        assertEquals(openedURLs, accessibilitySettingsURLs)
    }

    @Test func openSettingsGrantsImmediatelyIfAlreadyTrusted() {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var opened = false
        let client = AccessibilityPermissionClient(
            isTrusted: { _ in true },
            resetStaleEntry: {},
            openURL: { _ in
                opened = true
                return true
            },
            sleep: {},
        )

        let result = requestAccessibilityPermissionAndOpenSettings(client: client)

        assertEquals(result, .granted)
        assertEquals(TrayMenuModel.shared.axPermissionStatus, .granted)
        assertEquals(opened, false)
    }

    @Test func resetAndOpenSettingsResetsBeforePromptingAndOpensURL() async {
        let previous = TrayMenuModel.shared.axPermissionStatus
        defer { TrayMenuModel.shared.axPermissionStatus = previous }
        TrayMenuModel.shared.axPermissionStatus = .waiting

        var events: [String] = []
        let client = AccessibilityPermissionClient(
            isTrusted: { prompt in
                events.append("isTrusted:\(prompt)")
                return false
            },
            resetStaleEntry: { events.append("reset") },
            openURL: { url in
                events.append("open:\(url.absoluteString)")
                return true
            },
            sleep: {},
        )

        let result = await resetAccessibilityAndOpenSettings(client: client)

        assertEquals(result, .openedSettings)
        assertEquals(TrayMenuModel.shared.axPermissionStatus, .settingsOpened)
        assertEquals(events, [
            "reset",
            "isTrusted:false",
            "isTrusted:true",
            "open:\(accessibilitySettingsURLs[0].absoluteString)",
        ])
    }

    @Test func guidePanelAndSettingsWindowInstantiateWithValidCollectionBehavior() {
        let guidePanel = AccessibilityGuideController.shared.makePanel()
        #expect(guidePanel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!guidePanel.collectionBehavior.contains(.moveToActiveSpace))
        #expect(guidePanel.frame.width == 360)
        #expect(guidePanel.frame.height >= 180)

        let settingsWindow = SettingsWindowController.shared.makeWindow()
        assertEquals(settingsWindow.identifier?.rawValue, settingsWindowId)
        #expect(settingsWindow.styleMask.contains(.fullSizeContentView))
        #expect(settingsWindow.titleVisibility == .hidden)
        #expect(settingsWindow.titlebarAppearsTransparent == true)
        #expect(settingsWindow.collectionBehavior.contains(.moveToActiveSpace))
        #expect(!settingsWindow.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(settingsWindow.isReleasedWhenClosed == false)
    }
}
