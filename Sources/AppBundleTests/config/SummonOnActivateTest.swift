@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SummonOnActivateTest {
    init() { setUpWorkspacesForTests() }

    @Test func parsesSummonOnActivateAppsFromConfig() {
        let result = parseConfig("""
            summon-on-activate-apps = ['com.apple.Safari', 'Notes']
            """)
        assertEquals(result.errors, [])
        assertEquals(result.config.summonOnActivateApps, ["com.apple.Safari", "Notes"])
    }

    @Test func configEditorWritesAndUpdatesStringArrayOption() {
        let initial = """
            config-version = 2
            start-at-login = true
            """
        let added = setConfigOption("summon-on-activate-apps", to: .stringArray(["com.apple.Safari"]), in: initial)
        switch added {
            case .success(let toml):
                #expect(toml.contains("summon-on-activate-apps = ['com.apple.Safari']"))
                let updated = setConfigOption("summon-on-activate-apps", to: .stringArray(["com.apple.Safari", "com.apple.Notes"]), in: toml)
                switch updated {
                    case .success(let updatedToml):
                        #expect(updatedToml.contains("summon-on-activate-apps = ['com.apple.Safari', 'com.apple.Notes']"))
                    case .failure(let err):
                        Issue.record("Expected update to succeed: \(err)")
                }
            case .failure(let err):
                Issue.record("Expected insert to succeed: \(err)")
        }
    }

    @Test func summonsHiddenConfiguredAppToCurrentWorkspaceOnDockActivation() {
        let safariApp = SummonTestApp(pid: 901, bundleId: "com.apple.Safari", name: "Safari")
        config.summonOnActivateApps = ["com.apple.Safari"]

        let ws1 = Workspace.get(byName: "1")
        let wsB = Workspace.get(byName: "B")
        let codeWin = TestWindow.new(id: 1, parent: ws1.rootTilingContainer)
        let safariWin = TestWindow.new(id: 2, parent: wsB.rootTilingContainer, app: safariApp)
        check(codeWin.focusWindow())
        assertEquals(globalFocus.workspace.name, "1")
        assertEquals(safariWin.nodeWorkspace?.name, "B")
        assertEquals(wsB.isVisible, false)

        $refreshSessionEvent.withValue(.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue)) {
            updateFocusCache(safariWin)
        }

        assertEquals(safariWin.nodeWorkspace?.name, "1")
        assertEquals(globalFocus.workspace.name, "1")
        assertEquals(globalFocus.windowOrNil, safariWin)
    }

    @Test func summonsFloatingWindowKeepingFloatingState() {
        let safariApp = SummonTestApp(pid: 902, bundleId: "com.apple.Safari", name: "Safari")
        config.summonOnActivateApps = ["Safari"]

        let ws1 = Workspace.get(byName: "1")
        let wsB = Workspace.get(byName: "B")
        let codeWin = TestWindow.new(id: 1, parent: ws1.rootTilingContainer)
        let safariWin = TestWindow.new(id: 2, parent: wsB.floatingWindowsContainer, app: safariApp)
        check(codeWin.focusWindow())

        $refreshSessionEvent.withValue(.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue)) {
            updateFocusCache(safariWin)
        }

        assertEquals(safariWin.nodeWorkspace?.name, "1")
        assertEquals(safariWin.isFloating, true)
        assertEquals(globalFocus.workspace.name, "1")
    }

    @Test func doesNotYankWindowAlreadyVisibleOnAnotherMonitor() {
        let m1 = SummonTestMonitor(monitorAppKitNsScreenScreensId: 1, persistentId: "uuid:m1", name: "M1", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), isMain: true)
        let m2 = SummonTestMonitor(monitorAppKitNsScreenScreensId: 2, persistentId: "uuid:m2", name: "M2", rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080), isMain: false)
        testMonitorInfos = [m1, m2]
        gcMonitors([m1, m2])

        let safariApp = SummonTestApp(pid: 903, bundleId: "com.apple.Safari", name: "Safari")
        config.summonOnActivateApps = ["com.apple.Safari"]

        let ws1 = Workspace.get(byName: "1")
        let wsB = Workspace.get(byName: "B")
        check(m1.setVisibleWorkspace(ws1))
        check(m2.setVisibleWorkspace(wsB))
        let codeWin = TestWindow.new(id: 1, parent: ws1.rootTilingContainer)
        let safariWin = TestWindow.new(id: 2, parent: wsB.rootTilingContainer, app: safariApp)
        check(codeWin.focusWindow())
        assertEquals(wsB.isVisible, true)

        $refreshSessionEvent.withValue(.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue)) {
            updateFocusCache(safariWin)
        }

        // Clicking visible Safari on M2 focuses it on M2 without pulling it to M1
        assertEquals(safariWin.nodeWorkspace?.name, "B")
        assertEquals(globalFocus.workspace.name, "B")
    }

    @Test func doesNotSummonOnKeyboardWorkspaceSwitch() {
        let safariApp = SummonTestApp(pid: 904, bundleId: "com.apple.Safari", name: "Safari")
        config.summonOnActivateApps = ["com.apple.Safari"]

        let ws1 = Workspace.get(byName: "1")
        let wsB = Workspace.get(byName: "B")
        let codeWin = TestWindow.new(id: 1, parent: ws1.rootTilingContainer)
        let safariWin = TestWindow.new(id: 2, parent: wsB.rootTilingContainer, app: safariApp)
        check(codeWin.focusWindow())

        $refreshSessionEvent.withValue(.hotkeyBinding) {
            updateFocusCache(safariWin)
        }

        assertEquals(safariWin.nodeWorkspace?.name, "B")
    }

    @Test func summonsWhenLeftMouseUpOrAxReplacesDockActivationSession() {
        let finderApp = SummonTestApp(pid: 906, bundleId: "com.apple.finder", name: "Finder")
        config.summonOnActivateApps = ["com.apple.Safari", "com.apple.finder"]

        let wsT = Workspace.get(byName: "T")
        let wsS = Workspace.get(byName: "S")
        let termWin = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let finderWin = TestWindow.new(id: 2, parent: wsS.floatingWindowsContainer, app: finderApp)
        check(termWin.focusWindow())

        // Simulate macOS Dock click where leftMouseUp cancels didActivateApplicationNotification
        $refreshSessionEvent.withValue(.globalObserverLeftMouseUp) {
            updateFocusCache(finderWin)
        }

        assertEquals(finderWin.nodeWorkspace?.name, "T")
        assertEquals(finderWin.isFloating, true)
        assertEquals(globalFocus.workspace.name, "T")

        // Move back to S and simulate AX focus notification cancelling the activation refresh
        finderWin.bindAsFloatingWindow(to: wsS)
        check(termWin.focusWindow())
        $refreshSessionEvent.withValue(.ax(kAXFocusedWindowChangedNotification)) {
            updateFocusCache(finderWin)
        }

        assertEquals(finderWin.nodeWorkspace?.name, "T")
        assertEquals(finderWin.isFloating, true)
        assertEquals(globalFocus.workspace.name, "T")
    }

    @Test func placementLearnerDoesNotRelocateSummonOnActivateApps() {
        let safariApp = SummonTestApp(pid: 905, bundleId: "com.apple.Safari", name: "Safari")
        let ws1 = Workspace.get(byName: "1")
        let wsB = Workspace.get(byName: "B")
        let w1 = TestWindow.new(id: 1, parent: ws1.rootTilingContainer, app: safariApp)
        // Teach a habit before enabling summon-on-activate
        placementLearner.recordManualMove(w1, from: ws1, to: wsB)
        w1.bind(to: wsB.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let w2 = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: safariApp)
        placementLearner.recordManualMove(w2, from: ws1, to: wsB)

        config.summonOnActivateApps = ["com.apple.Safari"]
        let newcomer = TestWindow.new(id: 3, parent: ws1.rootTilingContainer, app: safariApp)
        placementLearner.windowDetected(newcomer, ruleMovesWindow: false, mayPlace: true)
        assertEquals(newcomer.nodeWorkspace?.name, "1")
    }
}

private final class SummonTestApp: AbstractApp {
    let pid: Int32
    let rawAppBundleId: String?
    let name: String?
    let execPath: String? = nil
    let bundlePath: String? = nil

    init(pid: Int32, bundleId: String?, name: String?) {
        self.pid = pid
        self.rawAppBundleId = bundleId
        self.name = name
    }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? { nil }

    nonisolated static func == (lhs: SummonTestApp, rhs: SummonTestApp) -> Bool { lhs.pid == rhs.pid }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(pid) }
}

private struct SummonTestMonitor: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let persistentId: String
    let name: String
    let rect: Rect
    var visibleRect: Rect { rect }
    let isMain: Bool
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
}
