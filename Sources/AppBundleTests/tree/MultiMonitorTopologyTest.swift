@testable import AppBundle
import AppKit
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MultiMonitorTopologyTest {
    init() { setUpWorkspacesForTests() }

    private func makeDisplay(
        id: String,
        screenIndex: Int,
        name: String,
        x: CGFloat,
        y: CGFloat = 0,
        width: CGFloat = 1920,
        height: CGFloat = 1080,
        isMain: Bool = false,
    ) -> FakeMonitorInfo {
        let rect = Rect(topLeftX: x, topLeftY: y, width: width, height: height)
        return FakeMonitorInfo(
            monitorAppKitNsScreenScreensId: screenIndex,
            persistentId: id,
            name: name,
            rect: rect,
            visibleRect: rect,
            isMain: isMain,
        )
    }

    private func setDisplays(_ displays: [FakeMonitorInfo]) {
        testMonitorInfos = displays
        gcMonitors(displays)
    }

    @Test func physicalIdentitySurvivesOriginAndMainSwap() {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, width: 1512, height: 982, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1512, width: 2560, height: 1440, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let code = Workspace.get(byName: "Code")
        TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        TestWindow.new(id: 2, parent: code.rootTilingContainer)
        check(builtin.setVisibleWorkspace(slack))
        check(dell.setVisibleWorkspace(code))
        let builtinMon = builtin.toMonitorOrRearrangeMonitors()
        let dellMon = dell.toMonitorOrRearrangeMonitors()

        // macOS promotes Dell to main (0, 0) and shifts Built-in to the left (-1512, 0).
        let dellAsMain = makeDisplay(id: "uuid:dell", screenIndex: 1, name: "Dell", x: 0, width: 2560, height: 1440, isMain: true)
        let builtinLeft = makeDisplay(id: "uuid:builtin", screenIndex: 2, name: "Built-in", x: -1512, width: 1512, height: 982, isMain: false)
        setDisplays([dellAsMain, builtinLeft])

        #expect(dellAsMain.toMonitorOrRearrangeMonitors() === dellMon)
        #expect(builtinLeft.toMonitorOrRearrangeMonitors() === builtinMon)
        assertEquals(code.workspaceMonitorInfo.persistentId, "uuid:dell")
        assertEquals(slack.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(dellAsMain.visibleWorkspace.name, "Code")
        assertEquals(builtinLeft.visibleWorkspace.name, "Slack")
    }

    @Test func disconnectAndReconnectRestoresWorkspacesAndVisibleScreens() {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, width: 1512, height: 982, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1512, width: 2560, height: 1440, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let music = Workspace.get(byName: "Music")
        let code = Workspace.get(byName: "Code")
        let browser = Workspace.get(byName: "Browser")
        TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        TestWindow.new(id: 2, parent: music.rootTilingContainer)
        TestWindow.new(id: 3, parent: code.rootTilingContainer)
        TestWindow.new(id: 4, parent: browser.rootTilingContainer)

        check(builtin.bindWorkspace(music))
        check(builtin.setVisibleWorkspace(slack))
        check(dell.bindWorkspace(browser))
        check(dell.setVisibleWorkspace(code))
        check(code.focusWorkspace())

        // Unplug Dell
        setDisplays([builtin])
        assertEquals(code.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(browser.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(slack.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(music.workspaceMonitorInfo.persistentId, "uuid:builtin")

        // Reconnect Dell
        setDisplays([builtin, dell])
        assertEquals(code.workspaceMonitorInfo.persistentId, "uuid:dell")
        assertEquals(browser.workspaceMonitorInfo.persistentId, "uuid:dell")
        assertEquals(slack.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(music.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(dell.visibleWorkspace.name, "Code")
        assertEquals(builtin.visibleWorkspace.name, "Slack")
        assertEquals(globalFocus.workspace.name, "Code")
    }

    @Test func moveWorkspaceToMonitorAndSummonWorkspaceSwapCleanly() async {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1920, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let code = Workspace.get(byName: "Code")
        TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        TestWindow.new(id: 2, parent: code.rootTilingContainer)
        check(builtin.setVisibleWorkspace(slack))
        check(dell.setVisibleWorkspace(code))
        check(code.focusWorkspace())

        // Moving Code from Dell to Built-in swaps Slack onto Dell instead of leaving Dell on a stub.
        let moveRes = await parseCommand("move-workspace-to-monitor --wrap-around next").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(moveRes.exitCode.rawValue, 0)
        assertEquals(builtin.visibleWorkspace.name, "Code")
        assertEquals(dell.visibleWorkspace.name, "Slack")

        // Summoning Slack while focused on Built-in swaps Code back to Dell.
        check(code.focusWorkspace())
        let summonRes = await parseCommand("summon-workspace Slack").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(summonRes.exitCode.rawValue, 0)
        assertEquals(builtin.visibleWorkspace.name, "Slack")
        assertEquals(dell.visibleWorkspace.name, "Code")
        assertEquals(globalFocus.workspace.name, "Slack")
    }

    @Test func proportionalTileWeightsSurviveMonitorResize() async throws {
        let wide = makeDisplay(id: "uuid:wide", screenIndex: 1, name: "Wide", x: 0, width: 2560, height: 1440, isMain: true)
        setDisplays([wide])

        let ws = Workspace.get(byName: "Code")
        check(wide.setVisibleWorkspace(ws))
        let w1 = TestWindow.new(id: 1, parent: ws.rootTilingContainer, adaptiveWeight: 75)
        let w2 = TestWindow.new(id: 2, parent: ws.rootTilingContainer, adaptiveWeight: 25)
        try await ws.layoutWorkspace()
        assertEquals(w1.getWeight(.h), 1920)
        assertEquals(w2.getWeight(.h), 640)

        // Collapse to smaller laptop display
        let laptop = makeDisplay(id: "uuid:wide", screenIndex: 1, name: "Wide", x: 0, width: 1440, height: 900, isMain: true)
        setDisplays([laptop])
        try await ws.layoutWorkspace()
        assertEquals(w1.getWeight(.h), 1080)
        assertEquals(w2.getWeight(.h), 360)

        // Return to wide display — exact 75/25 ratio is preserved
        setDisplays([wide])
        try await ws.layoutWorkspace()
        assertEquals(w1.getWeight(.h), 1920)
        assertEquals(w2.getWeight(.h), 640)
    }

    @Test func spannedWorkspaceCannotEnableOnSingleMonitor() {
        let ws = Workspace.get(byName: "T")
        check(ws.focusWorkspace())
        assertEquals(monitorTopology.setSpanned(ws, enabled: true), false)
        assertEquals(ws.isSpanned, false)
        updateTrayText()
        assertEquals(TrayMenuModel.shared.monitorCount, 1)
        assertEquals(TrayMenuModel.shared.isFocusedWorkspaceSpanned, false)
    }

    @Test func spannedWorkspaceSpansBothScreensFocusesSlicesAndRestoresOnExit() async {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1920, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let code = Workspace.get(byName: "Code")
        let t = Workspace.get(byName: "T")
        TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        TestWindow.new(id: 2, parent: code.rootTilingContainer)
        let tWin1 = TestWindow.new(id: 3, parent: t.rootTilingContainer)
        check(builtin.setVisibleWorkspace(slack))
        check(dell.bindWorkspace(t))
        check(dell.setVisibleWorkspace(code))
        check(t.focusWorkspace())

        // Enable spanning for T
        assertEquals(monitorTopology.setSpanned(t, enabled: true), true)
        assertEquals(dell.visibleWorkspace.logicalName, "T")
        assertEquals(builtin.visibleWorkspace.logicalName, "T")
        #expect(builtin.visibleWorkspace.isSpanSlice)

        // User-facing workspace list never leaks internal slice names
        assertEquals(Workspace.userWorkspaces.map(\.name).contains(where: { $0.hasPrefix("_flower_span") }), false)
        updateTrayText()
        assertEquals(TrayMenuModel.shared.trayText, "T ⇄")
        assertEquals(TrayMenuModel.shared.monitorCount, 2)
        assertEquals(TrayMenuModel.shared.focusedWorkspaceName, "T")
        assertEquals(TrayMenuModel.shared.isFocusedWorkspaceSpanned, true)
        assertEquals(TrayMenuModel.shared.workspaces.first(where: { $0.name == "T" })?.isSpanned, true)

        // Focus can move to Built-in's empty slice of T
        let focusLeft = await parseCommand("focus-monitor left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(focusLeft.exitCode.rawValue, 0)
        assertEquals(globalFocus.workspace.logicalName, "T")
        assertEquals(globalFocus.workspace.workspaceMonitorInfo.persistentId, "uuid:builtin")

        // Moving a window from Dell to Built-in keeps it in logical workspace T
        check(tWin1.focusWindow())
        let moveWin = await parseCommand("move-node-to-monitor left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(moveWin.exitCode.rawValue, 0)
        assertEquals(tWin1.nodeMonitorInfo?.persistentId, "uuid:builtin")
        assertEquals(tWin1.nodeWorkspace?.logicalName, "T")

        // list-windows --workspace T finds windows across all slices of T
        let listRes = await parseCommand("list-windows --workspace T").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(listRes.exitCode.rawValue, 0)
        assertEquals(listRes.stdout.count, 1)

        // Temporarily focusing Slack on Built-in keeps T on Dell and preserves spanned flag
        check(slack.focusWorkspace())
        assertEquals(builtin.visibleWorkspace.name, "Slack")
        assertEquals(dell.visibleWorkspace.logicalName, "T")
        assertEquals(t.isSpanned, true)

        // Returning to T re-spans both monitors
        check(t.focusWorkspace())
        assertEquals(dell.visibleWorkspace.logicalName, "T")
        assertEquals(builtin.visibleWorkspace.logicalName, "T")

        // Leaving T's primary monitor (switching Dell to Code) restores Built-in back to Slack
        check(code.focusWorkspace())
        assertEquals(dell.visibleWorkspace.name, "Code")
        assertEquals(builtin.visibleWorkspace.name, "Slack")
    }

    @Test func spannedWorkspaceDisconnectReconnectVsManualDisable() {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1920, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let t = Workspace.get(byName: "T")
        TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        let wDell = TestWindow.new(id: 10, parent: t.rootTilingContainer)
        check(builtin.setVisibleWorkspace(slack))
        check(dell.setVisibleWorkspace(t))
        check(t.focusWorkspace())
        assertEquals(monitorTopology.setSpanned(t, enabled: true), true)

        // Put a second window on Built-in's slice of T
        let builtinSlice = builtin.visibleWorkspace
        let wBuiltin = TestWindow.new(id: 11, parent: builtinSlice.rootTilingContainer)
        assertEquals(wDell.nodeMonitorInfo?.persistentId, "uuid:dell")
        assertEquals(wBuiltin.nodeMonitorInfo?.persistentId, "uuid:builtin")

        // Disconnect Dell (primary monitor of T!): both windows fold cleanly into T on Built-in, spanned flag stays true
        setDisplays([builtin])
        assertEquals(t.isSpanned, true)
        assertEquals(Workspace.all.filter(\.isSpanSlice).count, 0)
        assertEquals(wDell.nodeWorkspace?.name, "T")
        assertEquals(wBuiltin.nodeWorkspace?.name, "T")

        // Reconnect Dell: wDell returns to Dell, wBuiltin returns to Built-in, both show T
        setDisplays([builtin, dell])
        assertEquals(wDell.nodeMonitorInfo?.persistentId, "uuid:dell")
        assertEquals(wBuiltin.nodeMonitorInfo?.persistentId, "uuid:builtin")
        assertEquals(dell.visibleWorkspace.logicalName, "T")
        assertEquals(builtin.visibleWorkspace.logicalName, "T")

        // Manually disable spanning: windows merge into primary T, Built-in restores Slack, no slices left
        assertEquals(monitorTopology.setSpanned(t, enabled: false), true)
        assertEquals(t.isSpanned, false)
        assertEquals(Workspace.all.filter(\.isSpanSlice).count, 0)
        assertEquals(wDell.nodeWorkspace?.name, "T")
        assertEquals(wBuiltin.nodeWorkspace?.name, "T")
        assertEquals(wDell.nodeMonitorInfo?.persistentId, "uuid:dell")
        assertEquals(wBuiltin.nodeMonitorInfo?.persistentId, "uuid:dell")
        assertEquals(builtin.visibleWorkspace.name, "Slack")
    }

    @Test func avoidCrowdedWorkspacesUsesOtherScreenOfSpannedWorkspaceFirst() {
        config.avoidCrowdedWorkspaces = true
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, width: 1200, height: 800, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1200, width: 1200, height: 800, isMain: false)
        setDisplays([builtin, dell])

        let t = Workspace.get(byName: "T")
        check(dell.setVisibleWorkspace(t))
        check(t.focusWorkspace())
        assertEquals(monitorTopology.setSpanned(t, enabled: true), true)

        // Fill Dell's slice of T until no roomy spot remains on Dell
        var id: UInt64 = 1
        while id <= 20 {
            let probe = TestWindow.new(id: OpaqueWindowId(id), parent: t.rootTilingContainer)
            id += 1
            if let spot = t.roomySpot(for: probe) {
                probe.bindAsTile(at: spot)
            } else {
                // `probe` itself no longer fits on Dell: run windowDetected and verify it spills to Built-in's slice of T
                placementLearner.windowDetected(probe, ruleMovesWindow: false, mayPlace: true)
                assertEquals(probe.nodeWorkspace?.logicalName, "T")
                assertEquals(probe.nodeMonitorInfo?.persistentId, "uuid:builtin")
                return
            }
        }
        Issue.record("Expected Dell's slice of T to fill before 20 windows")
    }

    @Test func windowSessionRestoresMultiMonitorTopologyAndSpannedWindows() async {
        let builtin = makeDisplay(id: "uuid:builtin", screenIndex: 1, name: "Built-in", x: 0, isMain: true)
        let dell = makeDisplay(id: "uuid:dell", screenIndex: 2, name: "Dell", x: 1920, isMain: false)
        setDisplays([builtin, dell])

        let slack = Workspace.get(byName: "Slack")
        let t = Workspace.get(byName: "T")
        let wSlack = TestWindow.new(id: 1, parent: slack.rootTilingContainer)
        wSlack.titleForTest = "Slack"
        let wTDell = TestWindow.new(id: 2, parent: t.rootTilingContainer)
        wTDell.titleForTest = "Editor"
        check(builtin.setVisibleWorkspace(slack))
        check(dell.setVisibleWorkspace(t))
        check(t.focusWorkspace())
        assertEquals(monitorTopology.setSpanned(t, enabled: true), true)
        let wTBuiltin = TestWindow.new(id: 3, parent: builtin.visibleWorkspace.rootTilingContainer)
        wTBuiltin.titleForTest = "Terminal"

        let session = WindowSession()
        assertEquals(await session.restore(), false)
        await session.save()
        assertNotNil(session.testStore)

        // Simulate restart: reset tree and topology, put all windows into one workspace on Built-in
        monitorTopology.reset()
        for ws in Workspace.all {
            for child in ws.children { child.unbindFromParent() }
        }
        for slice in Workspace.all where slice.isSpanSlice {
            Workspace.removeSpanSlice(slice)
        }
        let fresh = Workspace.get(byName: "1")
        check(builtin.setVisibleWorkspace(fresh))
        for w in [wSlack, wTDell, wTBuiltin] {
            w.bind(to: fresh.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }

        let restarted = WindowSession(testStore: session.testStore)
        assertEquals(await restarted.restore(), true)

        assertEquals(slack.workspaceMonitorInfo.persistentId, "uuid:builtin")
        assertEquals(t.isSpanned, true)
        assertEquals(wTDell.nodeMonitorInfo?.persistentId, "uuid:dell")
        assertEquals(wTBuiltin.nodeMonitorInfo?.persistentId, "uuid:builtin")
        assertEquals(wTDell.nodeWorkspace?.logicalName, "T")
        assertEquals(wTBuiltin.nodeWorkspace?.logicalName, "T")
        assertEquals(dell.visibleWorkspace.logicalName, "T")
        assertEquals(builtin.visibleWorkspace.logicalName, "T")
    }
}

private struct FakeMonitorInfo: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let persistentId: String
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool

    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
}
