import AppKit
import Common
import Foundation

@MainActor var scratchpad = ScratchpadManager()

/// Ephemeral scratchpad ("peek") manager.
///
/// Brings an app temporarily floating over the current workspace and automatically returns it
/// to its previous state (its original workspace & tiled/floating mode, or minimized) when:
/// - the user toggles the same scratchpad shortcut again,
/// - focus moves to a different app on the workspace (e.g. clicking back into work), or
/// - the user switches to another workspace.
///
/// If the user explicitly keeps the window (tiles it or moves it to another workspace), auto-return cancels.
@MainActor
final class ScratchpadManager {
    enum Origin {
        case workspace(name: String, wasFloating: Bool, previousFrame: Rect?)
        case minimized(wasFloating: Bool)
        case launched
    }

    private struct ActivePeek {
        weak var window: Window?
        let windowId: OpaqueWindowId
        let appPid: Int32
        let query: String
        let peekWorkspaceName: String
        let origin: Origin
        let returnWindowId: OpaqueWindowId?
    }

    private struct PendingLaunch {
        let query: String
        let peekWorkspaceName: String
        let returnWindowId: OpaqueWindowId?
        let startedAt: Date
    }

    private var activePeek: ActivePeek?
    private var pendingLaunch: PendingLaunch?
    private var isTransitioning = false
    private let launchTimeout: TimeInterval = 10

    var now: () -> Date = Date.init
    /// Test hook to simulate launching a closed app without opening a real macOS application
    var launchAppForTests: ((String) -> Bool)?

    var hasActivePeek: Bool {
        guard let peek = activePeek,
              let window = peek.window,
              window.isBound,
              window.lifeStatus != .dead
        else { return false }
        return true
    }

    var activePeekWindowId: OpaqueWindowId? {
        hasActivePeek ? activePeek?.windowId : nil
    }

    func isActivePeekWindow(_ window: Window) -> Bool {
        activePeekWindowId == window.windowId
    }

    func reset() {
        activePeek = nil
        pendingLaunch = nil
        isTransitioning = false
        launchAppForTests = nil
        now = Date.init
    }

    // MARK: - Toggle

    func toggle(app rawQuery: String, _ io: CmdIo) async -> BinaryExitCode {
        let query = rawQuery.trim()
        guard !query.isEmpty else { return .fail(io.err("Enter an app bundle id or name")) }
        guard !isTransitioning else { return .fail(io.err("Scratchpad is already changing")) }

        // Drop stale peek if its window closed or was detached.
        if let peek = activePeek,
           peek.window == nil || peek.window?.isBound == false || peek.window?.lifeStatus == .dead
        {
            activePeek = nil
        }

        // Toggling the same active scratchpad dismisses it and restores previous focus.
        if let peek = activePeek,
           let peekWindow = peek.window,
           matches(app: peekWindow.app, query: query) || peek.query.caseInsensitiveCompare(query) == .orderedSame
        {
            await dismissActivePeek(restoreReturnFocus: true)
            return .succ
        }

        // Only one active scratchpad at a time: return any other active peek first.
        if activePeek != nil {
            await dismissActivePeek(restoreReturnFocus: false)
        }

        let targetWorkspace = globalFocus.workspace
        let returnWindowId = globalFocus.windowOrNil?.windowId

        // If the app already lives on the current workspace (and is not minimized), just focus it
        // without turning it into a temporary peek.
        if let local = findLocalWindow(matching: query, on: targetWorkspace) {
            _ = local.focusWindow()
            local.nativeFocus()
            return .succ
        }

        // Look for an existing window on another workspace, minimized, or hidden.
        if let candidate = findSummonableWindow(matching: query, excluding: targetWorkspace) {
            return await enterPeek(
                window: candidate.window,
                origin: candidate.origin,
                query: query,
                targetWorkspace: targetWorkspace,
                returnWindowId: returnWindowId,
                io: io,
            )
        }

        // App has no open window: launch it and adopt the first window that opens.
        if launchApp(matching: query) {
            pendingLaunch = PendingLaunch(
                query: query,
                peekWorkspaceName: targetWorkspace.logicalName,
                returnWindowId: returnWindowId,
                startedAt: now(),
            )
            return .succ
        }

        return .fail(io.err("Couldn't find or launch '\(query)'"))
    }

    /// Adopts a newly opened window if the user just invoked `scratchpad <app>` while the app was closed.
    /// Returns true when adopted so normal placement rules don't move it away.
    @discardableResult
    func adoptLaunchedWindowIfNeeded(_ window: Window) async -> Bool {
        guard let pending = pendingLaunch else { return false }
        if now().timeIntervalSince(pending.startedAt) > launchTimeout {
            pendingLaunch = nil
            return false
        }
        guard matches(app: window.app, query: pending.query) else { return false }
        pendingLaunch = nil
        let targetWorkspace = Workspace.get(byName: pending.peekWorkspaceName)
        let currentWorkspace = globalFocus.workspace
        let destination = currentWorkspace.logicalName == targetWorkspace.logicalName ? currentWorkspace : targetWorkspace
        _ = await enterPeek(
            window: window,
            origin: .launched,
            query: pending.query,
            targetWorkspace: destination,
            returnWindowId: pending.returnWindowId,
            io: CmdIoImpl.emptyStdinIgnoringOut,
        )
        return true
    }

    // MARK: - Auto-return on focus / workspace change

    func handleFocusChanged(to newFocus: LiveFocus) async {
        guard !isTransitioning else { return }
        guard refreshSessionEvent?.isFocusFollowsMouse != true else { return }
        guard let peek = activePeek else { return }
        guard let peekWindow = peek.window, peekWindow.isBound, peekWindow.lifeStatus != .dead else {
            activePeek = nil
            return
        }

        // If the user explicitly tiled the window or moved it to another workspace, they chose to keep it.
        if !peekWindow.isFloating || peekWindow.nodeWorkspace?.logicalName != peek.peekWorkspaceName {
            activePeek = nil
            return
        }

        // Stay open while focus remains on the peek window or another window/dialog of the same app on the same workspace.
        if newFocus.workspace.logicalName == peek.peekWorkspaceName,
           let focusedWindow = newFocus.windowOrNil,
           focusedWindow.windowId == peek.windowId || focusedWindow.app.pid == peek.appPid
        {
            return
        }

        await dismissActivePeek(restoreReturnFocus: false)
    }

    func dismissActivePeek(restoreReturnFocus: Bool) async {
        guard !isTransitioning, let peek = activePeek else { return }
        activePeek = nil
        isTransitioning = true
        defer { isTransitioning = false }

        guard let window = peek.window, window.isBound, window.lifeStatus != .dead else { return }

        // Only return if the window is still floating on the peek workspace.
        guard window.isFloating, window.nodeWorkspace?.logicalName == peek.peekWorkspaceName else { return }

        await PlacementLearner.$learnsFromMoves.withValue(false) {
            switch peek.origin {
                case .workspace(let originName, let wasFloating, let previousFrame):
                    let destination = Workspace.get(byName: originName)
                    if wasFloating {
                        window.bindAsFloatingWindow(to: destination)
                        if let previousFrame {
                            window.setAxFrame(previousFrame.topLeftCorner, previousFrame.size)
                            window.lastFloatingSize = previousFrame.size
                        }
                    } else {
                        window.bind(to: destination.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                    }
                case .minimized(let wasFloating):
                    if await window.requestNativeMinimized(true) {
                        window.layoutReason = .macos(prevParentKind: wasFloating ? .floatingWindowsContainer : .tilingContainer)
                        window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    }
                case .launched:
                    if await window.requestNativeMinimized(true) {
                        window.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
                        window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    }
            }
        }

        if restoreReturnFocus {
            if let returnId = peek.returnWindowId,
               let returnWindow = Window.get(byId: returnId),
               returnWindow.nodeWorkspace?.logicalName == peek.peekWorkspaceName,
               returnWindow.focusWindow()
            {
                returnWindow.nativeFocus()
            } else {
                let ws = Workspace.get(byName: peek.peekWorkspaceName)
                _ = ws.focusWorkspace()
                globalFocus.windowOrNil?.nativeFocus()
            }
        }
        windowSession.scheduleSave()
    }

    // MARK: - Internals

    private func enterPeek(
        window: Window,
        origin: Origin,
        query: String,
        targetWorkspace: Workspace,
        returnWindowId: OpaqueWindowId?,
        io: CmdIo,
    ) async -> BinaryExitCode {
        isTransitioning = true
        defer { isTransitioning = false }

        if window.parent === macosMinimizedWindowsContainer {
            guard await window.requestNativeMinimized(false) else {
                return .fail(io.err("Couldn't show minimized window for '\(query)'"))
            }
        }
        if window.parent is MacosHiddenAppsWindowsContainer {
            (window.app as? MacApp)?.nsApp.unhide()
        }

        let previousRect: Rect? = switch origin {
            case .workspace(_, _, let rect): rect
            case .minimized, .launched: try? await window.getAxRect(.nonCancellable)
        }
        let cameFromFloating: Bool = switch origin {
            case .workspace(_, let wasFloating, _): wasFloating
            case .minimized(let wasFloating): wasFloating
            case .launched: false
        }

        window.layoutReason = .standard
        window.isFullscreen = false

        PlacementLearner.$learnsFromMoves.withValue(false) {
            window.bindAsFloatingWindow(to: targetWorkspace)
        }
        (window as? MacWindow)?.unhideFromCorner()
        positionPeekWindow(window, on: targetWorkspace, cameFromFloating: cameFromFloating, previousRect: previousRect)

        activePeek = ActivePeek(
            window: window,
            windowId: window.windowId,
            appPid: window.app.pid,
            query: query,
            peekWorkspaceName: targetWorkspace.logicalName,
            origin: origin,
            returnWindowId: returnWindowId,
        )

        _ = window.focusWindow()
        window.nativeFocus()
        return .succ
    }

    private func positionPeekWindow(
        _ window: Window,
        on workspace: Workspace,
        cameFromFloating: Bool,
        previousRect: Rect?,
    ) {
        let screen = workspace.workspaceMonitorInfo.visibleRect
        let shouldResizeToPeek: Bool
        if !cameFromFloating {
            shouldResizeToPeek = true
        } else if let previousRect {
            shouldResizeToPeek = previousRect.width >= screen.width * 0.88 && previousRect.height >= screen.height * 0.88
        } else {
            shouldResizeToPeek = false
        }

        if shouldResizeToPeek {
            let maxWidth = max(screen.width - 80, 320)
            let maxHeight = max(screen.height - 80, 280)
            let width = min(max(screen.width * 0.72, 680), maxWidth)
            let height = min(max(screen.height * 0.75, 520), maxHeight)
            let origin = Point(
                x: screen.topLeftX + (screen.width - width) / 2,
                y: screen.topLeftY + (screen.height - height) / 2,
            )
            let size = CGSize(width: width, height: height)
            window.setAxFrame(origin, size)
            window.lastFloatingSize = size
        } else if let previousRect {
            let width = min(previousRect.width, screen.width)
            let height = min(previousRect.height, screen.height)
            let x = (screen.topLeftX + (screen.width - width) / 2)
                .coerce(in: screen.minX ... max(screen.minX, screen.maxX - width))
            let y = (screen.topLeftY + (screen.height - height) / 2)
                .coerce(in: screen.minY ... max(screen.minY, screen.maxY - height))
            window.setAxFrame(Point(x: x, y: y), nil)
        }
    }

    private func findLocalWindow(matching query: String, on workspace: Workspace) -> Window? {
        let windows = workspace.logicalFamily.flatMap { ws in
            ws.existingFloatingWindows + ws.rootTilingContainer.allInhabitedLeafWindowsRecursive
        }
        return windows.first { $0.lifeStatus.isInhabited && matches(app: $0.app, query: query) }
    }

    private func findSummonableWindow(matching query: String, excluding currentWorkspace: Workspace) -> (window: Window, origin: Origin)? {
        // 1. Prefer windows on other workspaces.
        for ws in Workspace.all where ws.logicalName != currentWorkspace.logicalName {
            let candidates = ws.existingFloatingWindows + ws.rootTilingContainer.allInhabitedLeafWindowsRecursive
            if let window = candidates.first(where: { $0.lifeStatus.isInhabited && matches(app: $0.app, query: query) }) {
                let frame = window.lastAppliedLayoutPhysicalRect ?? window.lastFloatingSize.map { size in
                    Rect(topLeftX: 0, topLeftY: 0, width: size.width, height: size.height)
                }
                return (window, .workspace(name: ws.name, wasFloating: window.isFloating, previousFrame: window.isFloating ? frame : nil))
            }
        }

        // 2. Minimized windows.
        for window in macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self)
            where window.lifeStatus != .dead && matches(app: window.app, query: query)
        {
            let wasFloating: Bool = if case .macos(let prevKind) = window.layoutReason {
                prevKind == .floatingWindowsContainer
            } else {
                true
            }
            return (window, .minimized(wasFloating: wasFloating))
        }

        // 3. Hidden app windows.
        for ws in Workspace.all {
            let hidden = ws.children.filterIsInstance(of: MacosHiddenAppsWindowsContainer.self)
                .flatMap { $0.children.filterIsInstance(of: Window.self) }
            if let window = hidden.first(where: { $0.lifeStatus != .dead && matches(app: $0.app, query: query) }) {
                let wasFloating: Bool = if case .macos(let prevKind) = window.layoutReason {
                    prevKind == .floatingWindowsContainer
                } else {
                    false
                }
                return (window, .workspace(name: ws.name, wasFloating: wasFloating, previousFrame: nil))
            }
        }

        return nil
    }

    private func launchApp(matching query: String) -> Bool {
        if let launchAppForTests {
            return launchAppForTests(query)
        }
        if isUnitTest { return false }
        let url: URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query)
            ?? [
                URL(filePath: "/Applications/\(query).app"),
                URL(filePath: "/System/Applications/\(query).app"),
                FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications/\(query).app"),
            ].first(where: { FileManager.default.fileExists(atPath: $0.path) })
        guard let url else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
        return true
    }

    func matches(app: any AbstractApp, query: String) -> Bool {
        let normalizedQuery = cleanAppLabel(query)
        guard !normalizedQuery.isEmpty else { return false }
        if let bundleId = app.rawAppBundleId, bundleId.caseInsensitiveCompare(normalizedQuery) == .orderedSame {
            return true
        }
        if let name = app.name {
            let cleaned = cleanAppLabel(name)
            if cleaned.caseInsensitiveCompare(normalizedQuery) == .orderedSame {
                return true
            }
        }
        return false
    }

    /// Strips invisible Unicode directional marks (e.g. U+200E in WhatsApp's display name) and whitespace
    private func cleanAppLabel(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint }).trim()
    }
}
