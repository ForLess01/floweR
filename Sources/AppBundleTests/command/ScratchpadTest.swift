@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ScratchpadTest {
    init() { setUpWorkspacesForTests() }

    @Test func parsesScratchpadCommand() {
        assertEquals(parseCommand("scratchpad").errorOrNil, "ERROR: Argument '<app>' is mandatory")
        #expect(parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrNil?.flatten().singleOrNil() is ScratchpadCommand)
        #expect(parseCommand("scratchpad -- QuickTime").cmdOrNil?.flatten().singleOrNil() is ScratchpadCommand)
    }

    @Test func peekFromOtherWorkspaceResizesTiledWindowAndReturnsOnSecondToggle() async throws {
        let whatsapp = ScratchpadTestApp(pid: 501, bundleId: "net.whatsapp.WhatsApp", name: "\u{200E}WhatsApp")
        let wsT = Workspace.get(byName: "T")
        let ws1 = Workspace.get(byName: "1")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let waWin = TestWindow.new(
            id: 2,
            parent: ws1.rootTilingContainer,
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            app: whatsapp,
        )
        check(rulo.focusWindow())

        // First toggle: brings WhatsApp floating and resized to comfortable peek bounds on T
        let showRes = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(showRes.exitCode.rawValue, 0)
        assertEquals(waWin.nodeWorkspace?.name, "T")
        assertEquals(waWin.isFloating, true)
        assertEquals(globalFocus.windowOrNil, waWin)
        assertEquals(scratchpad.hasActivePeek, true)
        let peekRect = try #require(try await waWin.getAxRect(.nonCancellable))
        #expect(peekRect.width < 1920 * 0.85)
        #expect(peekRect.height < 1080 * 0.85)

        // Second toggle: returns WhatsApp tiled to workspace 1 and restores focus to RULO
        let hideRes = await parseCommand("scratchpad WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(hideRes.exitCode.rawValue, 0)
        assertEquals(waWin.nodeWorkspace?.name, "1")
        assertEquals(waWin.isFloating, false)
        assertEquals(globalFocus.windowOrNil, rulo)
        assertEquals(scratchpad.hasActivePeek, false)
    }

    @Test func autoReturnsWhenFocusingBackToWorkWindowOrSwitchingWorkspace() async {
        let whatsapp = ScratchpadTestApp(pid: 502, bundleId: "net.whatsapp.WhatsApp", name: "WhatsApp")
        let wsT = Workspace.get(byName: "T")
        let ws1 = Workspace.get(byName: "1")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let waWin = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: whatsapp)
        check(rulo.focusWindow())

        _ = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(waWin.nodeWorkspace?.name, "T")

        // Clicking/focusing back onto RULO dismisses WhatsApp back to workspace 1
        check(rulo.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(waWin.nodeWorkspace?.name, "1")
        assertEquals(waWin.isFloating, false)
        assertEquals(scratchpad.hasActivePeek, false)

        // Peek again, then switch workspace to S -> WhatsApp returns to 1 automatically
        _ = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(waWin.nodeWorkspace?.name, "T")
        check(Workspace.get(byName: "S").focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(waWin.nodeWorkspace?.name, "1")
        assertEquals(scratchpad.hasActivePeek, false)
    }

    @Test func staysOpenForSameAppDialogAndIgnoresFocusFollowsMouse() async {
        let whatsapp = ScratchpadTestApp(pid: 503, bundleId: "net.whatsapp.WhatsApp", name: "WhatsApp")
        let wsT = Workspace.get(byName: "T")
        let ws1 = Workspace.get(byName: "1")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let waWin = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: whatsapp)
        check(rulo.focusWindow())

        _ = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(scratchpad.hasActivePeek, true)

        // Same-app dialog opening on T keeps peek alive
        let waDialog = TestWindow.new(id: 3, parent: wsT.floatingWindowsContainer, app: whatsapp)
        check(waDialog.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(waWin.nodeWorkspace?.name, "T")
        assertEquals(scratchpad.hasActivePeek, true)

        // focusFollowsMouse hovering over RULO must NOT dismiss the peek
        await $refreshSessionEvent.withValue(.focusFollowsMouse) {
            check(rulo.focusWindow())
            await checkOnFocusChangedCallbacks_nonCancellable()
        }
        assertEquals(waWin.nodeWorkspace?.name, "T")
        assertEquals(scratchpad.hasActivePeek, true)
    }

    @Test func focusesInPlaceWhenAlreadyOnAppsHomeWorkspace() async {
        let whatsapp = ScratchpadTestApp(pid: 504, bundleId: "net.whatsapp.WhatsApp", name: "WhatsApp")
        let ws1 = Workspace.get(byName: "1")
        let other = TestWindow.new(id: 1, parent: ws1.rootTilingContainer)
        let waWin = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: whatsapp)
        check(other.focusWindow())

        let res = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(res.exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil, waWin)
        assertEquals(waWin.isFloating, false)
        assertEquals(scratchpad.hasActivePeek, false)
    }

    @Test func switchingToSecondScratchpadReturnsFirstCleanly() async {
        let whatsapp = ScratchpadTestApp(pid: 505, bundleId: "net.whatsapp.WhatsApp", name: "WhatsApp")
        let quicktime = ScratchpadTestApp(pid: 506, bundleId: "com.apple.QuickTimePlayerX", name: "QuickTime Player")
        let wsT = Workspace.get(byName: "T")
        let ws1 = Workspace.get(byName: "1")
        let ws2 = Workspace.get(byName: "2")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let waWin = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: whatsapp)
        let qtWin = TestWindow.new(id: 3, parent: ws2.floatingWindowsContainer, app: quicktime)
        check(rulo.focusWindow())

        _ = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(waWin.nodeWorkspace?.name, "T")

        _ = await parseCommand("scratchpad com.apple.QuickTimePlayerX").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(waWin.nodeWorkspace?.name, "1")
        assertEquals(waWin.isFloating, false)
        assertEquals(qtWin.nodeWorkspace?.name, "T")
        assertEquals(qtWin.isFloating, true)
    }

    @Test func userKeepingWindowCancelsAutoReturn() async {
        let whatsapp = ScratchpadTestApp(pid: 507, bundleId: "net.whatsapp.WhatsApp", name: "WhatsApp")
        let wsT = Workspace.get(byName: "T")
        let ws1 = Workspace.get(byName: "1")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let waWin = TestWindow.new(id: 2, parent: ws1.rootTilingContainer, app: whatsapp)
        check(rulo.focusWindow())

        _ = await parseCommand("scratchpad net.whatsapp.WhatsApp").cmdOrDie.run(.defaultEnv, .emptyStdin)
        // User explicitly tiles WhatsApp into T -> keeps it here permanently
        waWin.bind(to: wsT.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)

        check(rulo.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(waWin.nodeWorkspace?.name, "T")
        assertEquals(scratchpad.hasActivePeek, false)
    }

    @Test func minimizedWindowUnminimizesForPeekAndReMinimizesOnDismiss() async {
        let quicktime = ScratchpadTestApp(pid: 508, bundleId: "com.apple.QuickTimePlayerX", name: "QuickTime Player")
        let wsT = Workspace.get(byName: "T")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        let qtWin = TestWindow.new(id: 2, parent: macosMinimizedWindowsContainer, app: quicktime)
        qtWin.isMinimizedForTest = true
        qtWin.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
        check(rulo.focusWindow())

        let showRes = await parseCommand("scratchpad com.apple.QuickTimePlayerX").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(showRes.exitCode.rawValue, 0)
        assertEquals(qtWin.isMinimizedForTest, false)
        assertEquals(qtWin.nodeWorkspace?.name, "T")
        assertEquals(qtWin.isFloating, true)

        check(rulo.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(qtWin.isMinimizedForTest, true)
        #expect(qtWin.parent === macosMinimizedWindowsContainer)
    }

    @Test func closedAppLaunchesAdoptsWindowAndMinimizesOnDismiss() async {
        let quicktime = ScratchpadTestApp(pid: 509, bundleId: "com.apple.QuickTimePlayerX", name: "QuickTime Player")
        let wsT = Workspace.get(byName: "T")
        let rulo = TestWindow.new(id: 1, parent: wsT.rootTilingContainer)
        check(rulo.focusWindow())

        var launchedQuery: String?
        scratchpad.launchAppForTests = { query in
            launchedQuery = query
            return true
        }

        let res = await parseCommand("scratchpad com.apple.QuickTimePlayerX").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(res.exitCode.rawValue, 0)
        assertEquals(launchedQuery, "com.apple.QuickTimePlayerX")

        // App finishes launching and opens a new window
        let qtWin = TestWindow.new(id: 10, parent: wsT.rootTilingContainer, app: quicktime)
        let adopted = await scratchpad.adoptLaunchedWindowIfNeeded(qtWin)
        assertEquals(adopted, true)
        assertEquals(qtWin.isFloating, true)
        assertEquals(qtWin.nodeWorkspace?.name, "T")

        // Focusing back on RULO minimizes the launched app instead of killing it
        check(rulo.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(qtWin.isMinimizedForTest, true)
        #expect(qtWin.parent === macosMinimizedWindowsContainer)
    }
}

private final class ScratchpadTestApp: AbstractApp {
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

    nonisolated static func == (lhs: ScratchpadTestApp, rhs: ScratchpadTestApp) -> Bool { lhs.pid == rhs.pid }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(pid) }
}
