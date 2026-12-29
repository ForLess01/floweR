import Common
import Foundation

@MainActor var workflow = WindowWorkflow()

@MainActor
final class WindowWorkflow {
    @TaskLocal static var recordsUndo = true

    private var history: [UndoEntry] = []
    private var mouseCheckpoint: Checkpoint?
    private let maxUndoEntries = 20
    private var testScenes: [String: WorkScene] = [:]
    private var isChangingScene = false
    private let scenesKey = "flower.work-scenes.v1"
    private weak var drawer: Window?
    private weak var drawerReturnWindow: Window?
    private var drawerReturnWorkspace: String?
    private var isChangingDrawer = false

    var canUndo: Bool { !history.isEmpty }
    var hasDrawer: Bool { drawer?.isBound == true && drawer?.lifeStatus != .dead }

    func checkpoint(for kind: CmdKind) -> Checkpoint? {
        guard Self.recordsUndo else { return nil }
        switch kind {
            case .balanceSizes, .flattenWorkspaceTree, .joinWith, .layout, .move, .moveNodeToMonitor,
                 .moveNodeToWorkspace, .resize, .split, .swap:
                finishMouseChange()
                return Checkpoint()
            default:
                return nil
        }
    }

    func beginMouseChange() {
        if mouseCheckpoint == nil { mouseCheckpoint = Checkpoint() }
    }

    func finishMouseChange() {
        guard let checkpoint = mouseCheckpoint else { return }
        mouseCheckpoint = nil
        record(checkpoint)
    }

    func record(_ checkpoint: Checkpoint) {
        let before = checkpoint.layout.workspaces
        let after = WorkflowLayout().workspaces
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        guard !changed.isEmpty else { return }
        if history.count == maxUndoEntries { history.removeFirst() }
        history.append(UndoEntry(checkpoint: checkpoint, changed: changed))
    }

    func undo(_ io: CmdIo) -> BinaryExitCode {
        finishMouseChange()
        while let entry = history.popLast() {
            let live = managedWindows()
            let saved = entry.checkpoint.layout.workspaces
            let windows = saved.filter { entry.changed.contains($0.key) }.values.flatMap(\.windowIds)
            let matches = windows.compactMap { id -> (OpaqueWindowId, Window)? in
                guard let window = live[id], entry.checkpoint.windows[id]?.value === window else { return nil }
                return (id, window)
            }
            guard !matches.isEmpty else { continue }
            entry.checkpoint.layout.restore(Dictionary(uniqueKeysWithValues: matches), workspaceNames: entry.changed)
            return .succ
        }
        return .fail(io.err("There is no layout change to undo"))
    }

    func sceneNames() throws -> [String] {
        try scenes().keys.sorted()
    }

    func runScene(_ action: SceneCmdArgs.Action, name: String?, _ io: CmdIo) async -> BinaryExitCode {
        guard !isChangingScene else { return .fail(io.err("A scene operation is already running")) }
        isChangingScene = true
        defer { isChangingScene = false }
        do {
            var saved = try scenes()
            if action == .list {
                io.out(saved.keys.sorted())
                return .succ
            }
            guard let name, !name.isEmpty else { return .fail(io.err("Enter a scene name")) }
            switch action {
                case .list: return .succ
                case .delete:
                    guard saved.removeValue(forKey: name) != nil else { return .fail(io.err("Scene '\(name)' does not exist")) }
                    try storeScenes(saved)
                case .save:
                    let layout = WorkflowLayout()
                    let candidates = managedWindows()
                    let identities = await windowIdentities(candidates)
                    guard layout.workspaces == WorkflowLayout().workspaces, candidates == managedWindows() else {
                        return .fail(io.err("The layout changed while saving the scene. Try again."))
                    }
                    guard !identities.isEmpty else { return .fail(io.err("No managed windows to save")) }
                    saved[name] = WorkScene(layout: layout, identities: identities)
                    try storeScenes(saved)
                case .apply:
                    guard let scene = saved[name] else { return .fail(io.err("Scene '\(name)' does not exist")) }
                    let candidates = managedWindows()
                    let currentIdentities = await windowIdentities(candidates)
                    guard candidates == managedWindows() else {
                        return .fail(io.err("Open windows changed while applying the scene. Try again."))
                    }
                    let matches = matchWindowsByIdentity(saved: scene.identities, live: currentIdentities)
                        .compactMapValues { candidates[$0] }
                    guard !matches.isEmpty else { return .fail(io.err("No open windows uniquely match scene '\(name)'")) }
                    finishMouseChange()
                    let checkpoint = Checkpoint()
                    scene.layout.restore(matches)
                    if Self.recordsUndo { record(checkpoint) }
                    io.out("Restored \(matches.count) of \(scene.identities.count) windows")
            }
            return .succ
        } catch {
            return .fail(io.err("Couldn't access saved scenes: \(error.localizedDescription)"))
        }
    }

    private func scenes() throws -> [String: WorkScene] {
        if isUnitTest { return testScenes }
        guard let data = UserDefaults.standard.data(forKey: scenesKey) else { return [:] }
        return try JSONDecoder().decode([String: WorkScene].self, from: data)
    }

    private func storeScenes(_ scenes: [String: WorkScene]) throws {
        if isUnitTest {
            testScenes = scenes
        } else {
            UserDefaults.standard.set(try JSONEncoder().encode(scenes), forKey: scenesKey)
        }
    }

    func runDrawer(_ action: DrawerCmdArgs.Action, target: Window?, _ io: CmdIo) async -> BinaryExitCode {
        guard !isChangingDrawer else { return .fail(io.err("The drawer is already changing")) }
        isChangingDrawer = true
        defer { isChangingDrawer = false }
        switch action {
            case .set:
                guard let target, target.isFloating, !target.isFullscreen else {
                    return .fail(io.err("Select a floating window to assign to the drawer"))
                }
                if let drawer, hasDrawer, drawer !== target, drawer.parent === macosMinimizedWindowsContainer {
                    return .fail(io.err("Show the current drawer window before replacing it"))
                }
                drawer = target
                drawerReturnWindow = nil
                drawerReturnWorkspace = nil
            case .clear:
                if let drawer, hasDrawer, drawer.parent === macosMinimizedWindowsContainer {
                    guard await showDrawer(drawer, io) else { return .fail }
                }
                drawer = nil
                drawerReturnWindow = nil
                drawerReturnWorkspace = nil
            case .toggle:
                guard let drawer, hasDrawer else { return .fail(io.err("Assign a floating window with 'drawer set' first")) }
                if drawer.isFloating && globalFocus.windowOrNil === drawer {
                    guard let workspaceName = drawer.nodeWorkspace?.name, await drawer.requestNativeMinimized(true), hasDrawer else {
                        return .fail(io.err("Couldn't hide the drawer window"))
                    }
                    drawer.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
                    drawer.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    guard globalFocus.workspace.name == workspaceName else { return .succ }
                    if let previous = drawerReturnWindow, previous.nodeWorkspace?.name == drawerReturnWorkspace,
                       previous.focusWindow()
                    {
                        break
                    }
                    _ = Workspace.get(byName: drawerReturnWorkspace ?? workspaceName).focusWorkspace()
                } else if !(await showDrawer(drawer, io)) {
                    return .fail
                }
        }
        return .succ
    }

    private func showDrawer(_ window: Window, _ io: CmdIo) async -> Bool {
        if window.parent === macosMinimizedWindowsContainer {
            guard await window.requestNativeMinimized(false), hasDrawer else {
                io.err("Couldn't show the drawer window")
                return false
            }
        } else if !window.isFloating || window.isFullscreen {
            io.err("The drawer window must be floating and outside fullscreen")
            return false
        }
        let previous = globalFocus
        drawerReturnWindow = previous.windowOrNil
        drawerReturnWorkspace = previous.workspace.name
        window.layoutReason = .standard
        if window.nodeWorkspace !== previous.workspace {
            window.bindAsFloatingWindow(to: previous.workspace)
        }
        return window.focusWindow()
    }
}

@MainActor
struct Checkpoint {
    let layout = WorkflowLayout()
    fileprivate let windows = managedWindows().mapValues(WeakWindow.init)
}

private struct UndoEntry {
    let checkpoint: Checkpoint
    let changed: Set<String>
}

private final class WeakWindow {
    weak var value: Window?
    init(_ window: Window) { value = window }
}

private struct WorkScene: Codable {
    let layout: WorkflowLayout
    let identities: [OpaqueWindowId: SceneWindowIdentity]
}

struct SceneWindowIdentity: Codable, Hashable {
    // periphery:ignore - Used by Codable and Hashable conformance
    let app: String
    // periphery:ignore - Used by Codable and Hashable conformance
    let title: String
}

@MainActor func managedWindows() -> [OpaqueWindowId: Window] {
    Dictionary(uniqueKeysWithValues: Workspace.all.flatMap { workspace in
        (workspace.rootTilingContainer.allLeafWindowsRecursive + workspace.existingFloatingWindows)
            .filter { $0.lifeStatus != .dead }
            .map { ($0.windowId, $0) }
    })
}

@MainActor func windowIdentities(_ windows: [OpaqueWindowId: Window]) async -> [OpaqueWindowId: SceneWindowIdentity] {
    let identities = try? await windows.mapConcurrentlyOnMain(.nonCancellable) { id, window -> (OpaqueWindowId, SceneWindowIdentity)? in
        guard let app = window.app.rawAppBundleId ?? window.app.execPath,
              let title = try? await window.getTitle(.nonCancellable)
        else { return nil }
        return (id, SceneWindowIdentity(app: app, title: title))
    }
    return Dictionary(uniqueKeysWithValues: (identities ?? []).compactMap { $0 })
}

/// Pairs saved window ids with live window ids that have the same app and title.
/// Identities shared by several windows on either side are ambiguous and stay unmatched.
func matchWindowsByIdentity(
    saved: [OpaqueWindowId: SceneWindowIdentity],
    live: [OpaqueWindowId: SceneWindowIdentity],
) -> [OpaqueWindowId: OpaqueWindowId] {
    let savedGroups = Dictionary(grouping: saved.keys) { saved[$0] }
    let liveGroups = Dictionary(grouping: live.keys) { live[$0] }
    var matches: [OpaqueWindowId: OpaqueWindowId] = [:]
    for (identity, savedIds) in savedGroups {
        if let savedId = savedIds.singleOrNil(), let liveId = liveGroups[identity]?.singleOrNil() {
            matches[savedId] = liveId
        }
    }
    return matches
}
