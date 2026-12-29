import Common
import Foundation

@MainActor var windowSession = WindowSession()

/// Remembers the window arrangement across floweR restarts.
///
/// The session is saved shortly after every layout change and restored once at startup,
/// before the startup layout runs. Windows are matched by their macOS window id while the
/// Mac hasn't rebooted, because the id stays the same as long as the app keeps the window open.
/// After a reboot macOS reuses window ids, so only app and title are trusted.
@MainActor
final class WindowSession {
    private let storageKey = "flower.session.v1"
    private let saveDelay: Duration = .seconds(1)

    private var isRestoreDone = false
    private var saveTask: Task<(), Never>?
    private var lastSavedLayout: [String: WorkspaceLayout]?
    private var lastSavedTopology: MonitorTopologyState?

    /// Storage used by unit tests instead of the app preferences
    private(set) var testStore: Data?
    var bootDateForTests: Date?

    init(testStore: Data? = nil) {
        self.testStore = testStore
    }

    /// Restores the saved arrangement. Returns true when at least one window was put back.
    /// Saving stays disabled until this runs, so the fresh startup layout can't overwrite the previous session.
    func restore() async -> Bool {
        defer { isRestoreDone = true }
        guard let session = load() else { return false }
        let live = managedWindows()
        var matches: [OpaqueWindowId: Window] = [:]
        if session.savedAt > bootDate && !config.experimentalNativeTabs {
            for (id, app) in session.apps {
                if let window = live[id], appKey(window) == app { matches[id] = window }
            }
        }
        let matchedLiveIds = Set(matches.values.map(\.windowId))
        let unmatchedSaved = session.identities.filter { matches[$0.key] == nil }
        let unmatchedLive = live.filter { !matchedLiveIds.contains($0.key) }
        if !unmatchedSaved.isEmpty && !unmatchedLive.isEmpty {
            let liveIdentities = await windowIdentities(unmatchedLive)
            // Windows may close while titles are read
            let stillLive = managedWindows()
            for (savedId, liveId) in matchWindowsByIdentity(saved: unmatchedSaved, live: liveIdentities) {
                if let window = stillLive[liveId] { matches[savedId] = window }
            }
        }
        matches = matches.filter { $0.value.isBound && $0.value.lifeStatus != .dead }
        guard !matches.isEmpty else { return false }
        session.layout.restore(matches)
        if let topology = session.topology {
            let windowIdMap = Dictionary(uniqueKeysWithValues: matches.map { ($0.key, $0.value.windowId) })
            monitorTopology.importState(topology, windowIdMap: windowIdMap)
        }
        return true
    }

    /// Saves the current arrangement after a short delay, so a burst of changes is written once
    func scheduleSave() {
        guard isRestoreDone, !isUnitTest else { return }
        saveTask?.cancel()
        saveTask = Task.startUnstructured { @MainActor [weak self] in
            try? await Task.sleep(for: self?.saveDelay ?? .seconds(1))
            guard let self, !Task.isCancelled else { return }
            await self.save()
        }
    }

    func save() async {
        guard isRestoreDone, !scratchpad.hasActivePeek else { return }
        let layout = WorkflowLayout()
        let topology = monitorTopology.exportState()
        guard layout.workspaces != lastSavedLayout || topology != lastSavedTopology else { return }
        let windows = managedWindows()
        let identities = await windowIdentities(windows)
        // The layout changed while reading titles. The next scheduled save will catch up.
        guard !Task.isCancelled, layout.workspaces == WorkflowLayout().workspaces else { return }
        let session = SavedSession(
            layout: layout,
            apps: windows.compactMapValues(appKey),
            identities: identities,
            savedAt: Date(),
            topology: topology,
        )
        guard let data = try? JSONEncoder().encode(session) else { return }
        if isUnitTest {
            testStore = data
        } else {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        lastSavedLayout = layout.workspaces
        lastSavedTopology = topology
    }

    private func load() -> SavedSession? {
        let data = isUnitTest ? testStore : UserDefaults.standard.data(forKey: storageKey)
        return data.flatMap { try? JSONDecoder().decode(SavedSession.self, from: $0) }
    }

    private var bootDate: Date {
        bootDateForTests ?? systemBootDate() ?? .distantFuture
    }
}

/// When the Mac last started. `ProcessInfo.systemUptime` can't be used: it doesn't count sleep,
/// so the date it gives moves forward after every sleep. Nil when the kernel can't tell,
/// and then window ids aren't trusted.
func systemBootDate() -> Date? {
    var bootTime = timeval()
    var size = MemoryLayout<timeval>.size
    guard unsafe sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0, bootTime.tv_sec > 0 else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(bootTime.tv_sec) + TimeInterval(bootTime.tv_usec) / 1_000_000)
}

private struct SavedSession: Codable {
    let layout: WorkflowLayout
    /// App of each window, so a reused window id can't put another app's window in its place
    let apps: [OpaqueWindowId: String]
    let identities: [OpaqueWindowId: SceneWindowIdentity]
    let savedAt: Date
    let topology: MonitorTopologyState?
}

@MainActor private func appKey(_ window: Window) -> String? {
    window.app.rawAppBundleId ?? window.app.execPath
}

/// Lays out the focused workspace when floweR starts without a saved session.
/// Up to three windows share one row when they fit. More windows go into a grid, so they don't overlap
/// like they would in an accordion and don't shrink into narrow columns. Windows that still don't fit
/// go to other workspaces.
@MainActor
func arrangeStartupLayout(_ workspace: Workspace) {
    let root = workspace.rootTilingContainer
    root.layout = .tiles
    var nodes = root.children
    let grid = workspace.readableGrid
    // The root container lines up columns, or rows when it's vertical
    let (maxLines, maxPerLine) = root.orientation == .h ? (grid.columns, grid.rows) : (grid.rows, grid.columns)
    if config.avoidCrowdedWorkspaces {
        for window in nodes.dropFirst(maxLines * maxPerLine).filterIsInstance(of: Window.self) {
            placementLearner.moveToWorkspaceWithRoom(window, from: workspace)
        }
        nodes = root.children
    }
    guard nodes.count > (config.avoidCrowdedWorkspaces ? min(maxLines, 3) : 3) else { return }
    var lines = Int(Double(nodes.count).squareRoot().rounded(.up))
    if config.avoidCrowdedWorkspaces {
        lines = max(min(lines, maxLines), Int((Double(nodes.count) / Double(maxPerLine)).rounded(.up)))
    }
    let perLine = Int((Double(nodes.count) / Double(lines)).rounded(.up))
    for node in nodes {
        node.unbindFromParent()
    }
    for line in stride(from: 0, to: nodes.count, by: perLine).map({ Array(nodes[$0 ..< min($0 + perLine, nodes.count)]) }) {
        if let single = line.singleOrNil() {
            single.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            continue
        }
        let container = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, root.orientation.opposite, .tiles, index: INDEX_BIND_LAST)
        for node in line {
            node.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
    }
}
