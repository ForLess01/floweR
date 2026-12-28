import Common
import Foundation

@MainActor var placementLearner = PlacementLearner()

/// Learns where each app belongs and how many windows the user wants in sight, and places new windows accordingly.
///
/// Evidence, from strongest to weakest: the user moves a window to a workspace, and the user works with a window
/// where it is. See PlacementHabits for how it adds up. Moves made by RSpace itself (config rules, session restore,
/// scenes, undo, the drawer) aren't evidence, and a move that is undone or corrected right away is taken back.
///
/// Config rules always decide the home of an app: once a rule moves an app's window, that app is never learned.
/// Whatever the home is, a new window never opens on a workspace that has no readable spot left.
@MainActor
final class PlacementLearner {
    /// False while RSpace moves windows on its own, so those moves don't teach anything
    @TaskLocal static var learnsFromMoves = true

    struct Placement: Codable, Equatable {
        let app: String
        let appName: String
        let workspace: String

        var badge: AppBadge { AppBadge(bundleId: app, name: appName) }
    }

    private struct State: Codable {
        /// Most recently learned last
        var placements: [Placement] = []
        var habits = PlacementHabits()
        /// Display size -> most windows in sight
        var windowLimits: [String: Int] = [:]
    }

    /// What 0.0.6 saved
    private struct LegacyState: Codable {
        struct Streak: Codable {
            let workspace: String
            let count: Int
        }
        let placements: [Placement]
        let streaks: [String: Streak]
    }

    private struct AutoPlacement {
        let workspace: String
        let at: Date
    }

    /// The last move of a window, kept so it can be taken back
    private struct ManualMove {
        let app: String?
        let from: String?
        let to: String
        let at: Date
        /// Where the app opened before the move
        let homeBefore: String?
        /// The automatic placement that the move rejected
        let rejected: AutoPlacement?
        /// How the move changed each score
        let addedToTarget: Double
        let addedToSource: Double
        let votes: [(vote: PlacementHabits.CrowdingVote, display: String, windows: Int, added: Double)]
    }

    private struct Stay {
        let workspace: String
        let since: Date
        var countedAt: Date?
    }

    private let storageKey = "rspace.learned-placement.v2"
    private let legacyStorageKey = "rspace.learned-placement.v1"
    private let moveScore: Double = 1
    private let stayScore: Double = 0.5
    /// Share of a workspace's score that is lost when the user moves a window away from it
    private let lossWhenMovedAway: Double = 0.1
    private let lossWhenRejected: Double = 0.5
    /// Moving a window again within this time corrects the previous move or an automatic placement
    private let correctionWindow: TimeInterval = 60
    private let stayToCount: TimeInterval = 10 * 60
    private let stayCountsAgainAfter: TimeInterval = 12 * 60 * 60
    /// How long a new window may still be moved when it turns out not to fit
    private let settlingTime: TimeInterval = 15

    private var state = State()
    private var autoPlaced: [OpaqueWindowId: AutoPlacement] = [:]
    private var lastMoves: [OpaqueWindowId: ManualMove] = [:]
    private var stays: [OpaqueWindowId: Stay] = [:]
    private var justOpened: [OpaqueWindowId: Date] = [:]
    /// Windows that are where they are only because their workspace was full. That says nothing about their home.
    private var overflowed: Set<OpaqueWindowId> = []
    private var configPlacedApps: Set<String> = []

    var now: () -> Date = Date.init
    /// Storage used by unit tests instead of the app preferences
    private(set) var testStore: Data?
    private(set) var lastNotice: String?

    init(testStore: Data? = nil, legacyTestStore: Data? = nil) {
        self.testStore = testStore
        let data = isUnitTest ? testStore : UserDefaults.standard.data(forKey: storageKey)
        let legacyData = isUnitTest ? legacyTestStore : UserDefaults.standard.data(forKey: legacyStorageKey)
        if let data, let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        } else if let legacyData, let legacy = try? JSONDecoder().decode(LegacyState.self, from: legacyData) {
            migrate(legacy)
        }
    }

    var learnedPlacements: [Placement] { state.placements }

    // MARK: Evidence

    /// Call after the user moved `window` to another workspace
    func recordManualMove(_ window: Window, from source: Workspace?, to target: Workspace) {
        guard Self.learnsFromMoves, source?.logicalName != target.logicalName else { return }
        let id = window.windowId
        let now = now()
        var source = source?.logicalName
        let targetName = target.logicalName
        overflowed.remove(id)
        justOpened[id] = nil
        stays[id] = Stay(workspace: targetName, since: now)

        // Passing through a workspace, or going back and forth, is one decision
        var reverted: ManualMove?
        if let last = lastMoves.removeValue(forKey: id), last.to == source, now.timeIntervalSince(last.at) <= correctionWindow {
            takeBack(last)
            reverted = last
            source = last.from
        }
        let app = config.matchesSummonOnActivate(window.app)
            ? nil
            : window.app.rawAppBundleId.flatMap { configPlacedApps.contains($0) ? nil : $0 }
        let placed = autoPlaced.removeValue(forKey: id).flatMap { now.timeIntervalSince($0.at) <= correctionWindow ? $0 : nil }
        let rejected = (reverted?.rejected ?? placed).flatMap { $0.workspace == source ? $0 : nil }
        guard source != targetName else {
            autoPlaced[id] = rejected // Back where RSpace put it
            conclude(app, window.app.name, reverted: reverted)
            return
        }

        let votes = crowdingVotes(window, app: app, from: source, to: target, now)
        var addedToSource: Double = 0
        var addedToTarget: Double = 0
        if let app {
            if let source {
                let loss = rejected != nil ? lossWhenRejected : lossWhenMovedAway
                addedToSource = state.habits.add(-loss * state.habits.score(app: app, workspace: source, now: now), app: app, workspace: source, now: now)
            }
            addedToTarget = state.habits.add(moveScore, app: app, workspace: targetName, now: now)
        }
        lastMoves[id] = ManualMove(
            app: app, from: source, to: targetName, at: now, homeBefore: reverted?.homeBefore ?? app.flatMap(placement)?.workspace, rejected: rejected,
            addedToTarget: addedToTarget, addedToSource: addedToSource, votes: votes,
        )
        conclude(app, window.app.name, reverted: reverted)
    }

    /// Call when the user is working with `window`
    func windowUsed(_ window: Window) {
        guard !scratchpad.isActivePeekWindow(window) else { return }
        guard window.parent is TilingContainer, let workspace = window.nodeWorkspace else { return }
        let logicalName = workspace.logicalName
        let now = now()
        guard var stay = stays[window.windowId], stay.workspace == logicalName else {
            stays[window.windowId] = Stay(workspace: logicalName, since: now)
            return
        }
        guard now.timeIntervalSince(stay.since) >= stayToCount else { return }
        if let countedAt = stay.countedAt, now.timeIntervalSince(countedAt) < stayCountsAgainAfter { return }
        stay.countedAt = now
        stays[window.windowId] = stay

        let count = workspace.visibleTileCount
        if count > 1 { state.habits.vote(.fine, stayScore, display: displayKey(workspace), windows: count, now: now) }
        let app = config.matchesSummonOnActivate(window.app)
            ? nil
            : window.app.rawAppBundleId.flatMap { configPlacedApps.contains($0) || overflowed.contains(window.windowId) ? nil : $0 }
        if let app { state.habits.add(stayScore, app: app, workspace: logicalName, now: now) }
        conclude(app, window.app.name)
    }

    /// Runs `undo` and takes back the moves that it reverted
    func takingBackUndoneMoves<T>(_ undo: () -> T) -> T {
        func isWhereMoved(_ id: OpaqueWindowId, _ move: ManualMove) -> Bool { Window.get(byId: id)?.nodeWorkspace?.name == move.to }
        // Windows that already left in some other way have nothing to do with this undo
        let movesBefore = lastMoves.filter { isWhereMoved($0.key, $0.value) }
        let result = undo()
        for (id, move) in movesBefore where !isWhereMoved(id, move) {
            guard let window = Window.get(byId: id), let workspace = window.nodeWorkspace else { continue }
            lastMoves[id] = nil
            stays[id] = Stay(workspace: workspace.name, since: now())
            takeBack(move)
            conclude(move.app, window.app.name, reverted: move)
        }
        return result
    }

    /// Call after the `on-window-detected` rules changed, so apps whose rule is gone can be learned again
    func rulesChanged() async {
        configPlacedApps = []
        for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) {
            guard let app = window.app.rawAppBundleId, !configPlacedApps.contains(app) else { continue }
            if await config.onWindowDetected.movesWindow(window) { configPlacedApps.insert(app) }
        }
    }

    private func crowdingVotes(
        _ window: Window, app: String?, from source: String?, to target: Workspace, _ now: Date,
    ) -> [(vote: PlacementHabits.CrowdingVote, display: String, windows: Int, added: Double)] {
        guard window.parent is TilingContainer else { return [] }
        let countAfter = target.visibleTileCount
        if countAfter > 1 {
            let display = displayKey(target)
            return [(.fine, display, countAfter, state.habits.vote(.fine, moveScore, display: display, windows: countAfter, now: now))]
        }
        // The user gave the window its own workspace. When that's the app's home, it says nothing about crowding.
        guard let source, app.flatMap(placement)?.workspace != target.name else { return [] }
        let sourceWorkspace = Workspace.get(byName: source)
        let countBefore = sourceWorkspace.visibleTileCount + 1
        guard countBefore > 1 else { return [] }
        let display = displayKey(sourceWorkspace)
        return [(.tooMany, display, countBefore, state.habits.vote(.tooMany, moveScore, display: display, windows: countBefore, now: now))]
    }

    private func takeBack(_ move: ManualMove) {
        let now = now()
        if let app = move.app {
            state.habits.add(-move.addedToTarget, app: app, workspace: move.to, now: now)
            if let from = move.from { state.habits.add(-move.addedToSource, app: app, workspace: from, now: now) }
        }
        for vote in move.votes {
            state.habits.vote(vote.vote, -vote.added, display: vote.display, windows: vote.windows, now: now)
        }
    }

    /// Updates what is learned from the evidence, tells the user when it changed, and saves it.
    /// A placement learned from the `reverted` move doesn't get the benefit of already being learned.
    private func conclude(_ app: String?, _ appName: String?, reverted: ManualMove? = nil) {
        for display in state.habits.crowding.keys {
            let limit = state.habits.windowLimit(display: display, now: now())
            guard limit != state.windowLimits[display] else { continue }
            state.windowLimits[display] = limit
            if let limit { notify("RSpace now keeps up to \(limit) windows per workspace on this display") }
        }
        if let app {
            let old = placement(for: app)
            let home = state.habits.home(app: app, current: reverted == nil ? old?.workspace : reverted?.homeBefore, now: now())
            if home != old?.workspace {
                state.placements.removeAll { $0.app == app }
                if let home {
                    let learned = Placement(app: app, appName: appName ?? app, workspace: home)
                    state.placements.append(learned)
                    notify("\(learned.appName) now opens on workspace \(home)", detail: undoHint, app: learned.badge, workspace: home)
                } else if let old {
                    notify("RSpace forgot where \(old.appName) opens", app: old.badge)
                }
            }
        }
        persist()
    }

    // MARK: Placing new windows

    /// Call after the config callbacks ran for a newly detected window.
    /// `mayPlace` is false for windows that were already open, which are never moved.
    /// `isDialog` is true for windows that macOS opened as dialogs, which stay with the window they belong to.
    func windowDetected(_ window: Window, ruleMovesWindow: Bool, mayPlace: Bool, isDialog: Bool = false) {
        guard let current = window.nodeWorkspace else { return }
        dropClosedWindows()
        let app = window.app.rawAppBundleId
        if ruleMovesWindow, let app {
            configPlacedApps.insert(app)
            if remove(app) != nil || state.habits.apps[app] != nil {
                state.habits.forget(app: app)
                persist()
            }
        }
        guard mayPlace, !isDialog else { return }
        let learned = config.matchesSummonOnActivate(window.app)
            ? nil
            : app.flatMap { configPlacedApps.contains($0) ? nil : placement(for: $0) }
        let home = learned.map { Workspace.get(byName: $0.workspace) } ?? current

        if window.parent is TilingContainer && config.avoidCrowdedWorkspaces {
            justOpened[window.windowId] = now()
            // Rules are explicit, so what RSpace guessed about crowding doesn't apply to them
            openWithRoom(window, in: home, maxWindows: ruleMovesWindow ? nil : windowLimit(home))
        } else if home !== current {
            let container: NonLeafTreeNodeObject = window.isFloating ? home.floatingWindowsContainer : home.rootTilingContainer
            window.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        if learned != nil && home !== current && window.nodeWorkspace === home {
            autoPlaced[window.windowId] = AutoPlacement(workspace: home.name, at: now())
        }
    }

    /// Call when RSpace learned that `window` needs more space than its tile had.
    /// If the windows don't fit anymore, the one that just opened there goes to a workspace with room.
    func minimumSizeLearned(_ window: Window) {
        guard config.avoidCrowdedWorkspaces, let workspace = window.nodeWorkspace, workspace.hasOverflowingTiles else { return }
        let now = now()
        justOpened = justOpened.filter { now.timeIntervalSince($0.value) <= settlingTime }
        let newest = workspace.rootTilingContainer.allLeafWindowsRecursive
            .compactMap { window in justOpened[window.windowId].map { (window: window, at: $0) } }
            .max { $0.at < $1.at }
        guard let newest else { return }
        openWithRoom(newest.window, in: workspace, maxWindows: nil)
    }

    /// Moves the windows that don't fit `workspace` to other workspaces. Only for the startup layout.
    func moveToWorkspaceWithRoom(_ window: Window, from full: Workspace) {
        guard let (workspace, spot) = workspaceWithRoom(for: window, except: full) else { return }
        overflowed.insert(window.windowId)
        window.bindAsTile(at: spot)
        check(window.nodeWorkspace === workspace)
    }

    private func openWithRoom(_ window: Window, in home: Workspace, maxWindows: Int?) {
        if let spot = home.roomySpot(for: window, maxWindows: maxWindows) {
            window.bindAsTile(at: spot)
            return
        }
        // If `home` spans multiple displays, try its other monitor slices before overflowing to another workspace.
        if monitorTopology.isSpanned(home.logicalName) {
            let siblings = home.logicalFamily.filter { $0 !== home }
            for sibling in siblings {
                let limit = maxWindows == nil ? nil : windowLimit(sibling)
                if let spot = sibling.roomySpot(for: window, maxWindows: limit) {
                    window.bindAsTile(at: spot)
                    return
                }
            }
        }
        moveToWorkspaceWithRoom(window, from: home)
        guard let opened = window.nodeWorkspace, opened.logicalName != home.logicalName else { return }
        let app = AppBadge(window.app)
        notify("Workspace \(home.logicalName) is full", detail: "\(app.name) opened on \(opened.logicalName)", app: app, workspace: opened.logicalName)
    }

    /// In order: other workspaces where the user keeps this app, empty workspaces, and the least busy one with room.
    /// Workspaces that config rules give to other apps are never used, and learned homes of other apps only when needed.
    private func workspaceWithRoom(for window: Window, except full: Workspace) -> (Workspace, TileSpot)? {
        let app = window.app.rawAppBundleId
        let reserved = config.onWindowDetected.targetWorkspaces
        let homes = Set(state.placements.filter { $0.app != app }.map(\.workspace))
        let existing = Workspace.userWorkspaces.filter { $0.logicalName != full.logicalName && !reserved.contains($0.name) }
        let known = app.map { state.habits.ranking(app: $0, now: now()) }?.filter { $0.score >= moveScore / 2 }.map(\.workspace) ?? []

        let empty = existing.filter(\.isEffectivelyEmpty)
        let names = Set(Workspace.userWorkspaces.map(\.name)).union(reserved)
        func unused(_ numbers: some Sequence<Int>) -> [String] { numbers.map(String.init).filter { !names.contains($0) } }
        let candidates: [String] =
            known.filter { $0 != full.logicalName && !reserved.contains($0) } +
            empty.filter { $0.isVisible && !homes.contains($0.name) }.map(\.name) +
            (empty.filter { !homes.contains($0.name) }.map(\.name) + unused(1 ... 9)).sorted { $0.toLogicalSegments() < $1.toLogicalSegments() } +
            existing.filter { !$0.isEffectivelyEmpty }.sorted { $0.visibleTileCount < $1.visibleTileCount }.map(\.name) +
            empty.map(\.name) +
            unused(10 ... 10 + names.count)
        for name in candidates {
            let workspace = Workspace.get(byName: name)
            if let spot = workspace.roomySpot(for: window, maxWindows: windowLimit(workspace)) { return (workspace, spot) }
        }
        return nil
    }

    private func windowLimit(_ workspace: Workspace) -> Int? { state.windowLimits[displayKey(workspace)] }

    private func displayKey(_ workspace: Workspace) -> String {
        let monitor = workspace.workspaceMonitorInfo
        return "\(Int(monitor.width))x\(Int(monitor.height))"
    }

    private func dropClosedWindows() {
        let now = now()
        func isOpen(_ id: OpaqueWindowId) -> Bool { Window.get(byId: id) != nil }
        autoPlaced = autoPlaced.filter { now.timeIntervalSince($0.value.at) <= correctionWindow }
        justOpened = justOpened.filter { now.timeIntervalSince($0.value) <= settlingTime }
        lastMoves = lastMoves.filter { isOpen($0.key) }
        stays = stays.filter { isOpen($0.key) }
        overflowed = overflowed.filter(isOpen)
    }

    // MARK: Commands

    /// Forgets the most recently learned placement
    func forgetLast() -> Placement? {
        guard let last = state.placements.last else {
            notify("RSpace hasn't learned any placement yet")
            return nil
        }
        return forget(app: last.app)
    }

    /// Forgets an app, by bundle id or by name
    func forget(app: String) -> Placement? {
        let match = state.placements.first { $0.app == app } ?? state.placements.first { $0.appName.caseInsensitiveCompare(app) == .orderedSame }
        guard let match, let forgotten = remove(match.app) else { return nil }
        // Also the evidence, so the next move doesn't relearn it at once
        state.habits.forget(app: match.app)
        lastMoves = lastMoves.filter { $0.value.app != match.app }
        persist()
        notify("RSpace forgot where \(forgotten.appName) opens", app: forgotten.badge)
        return forgotten
    }

    /// Forgets everything
    func reset() {
        state = State()
        autoPlaced = [:]
        lastMoves = [:]
        stays = [:]
        persist()
        notify("RSpace forgot everything it learned about your windows")
    }

    /// What RSpace has seen so far, one line per app and per display
    func statusLines() -> [String] {
        let now = now()
        let apps = state.habits.apps.keys.sorted().map { app in
            let evidence = state.habits.ranking(app: app, now: now)
                .map { "\($0.workspace): \(($0.score * 10).rounded() / 10)" }
                .joined(separator: ", ")
            return "\(app) | \(placement(for: app).map { "opens on \($0.workspace)" } ?? "learning") | \(evidence)"
        }
        let limits = state.windowLimits.sorted { $0.key < $1.key }.map { "display \($0.key) | up to \($0.value) windows per workspace" }
        return apps + limits
    }

    func exportToml() -> String {
        state.placements.map { placement in
            """
            [[on-window-detected]]
                if.app-id = \(tomlString(placement.app))
                run = \(tomlString("move-node-to-workspace \(placement.workspace)"))
            """
        }.joined(separator: "\n\n")
    }

    // MARK: State

    private func placement(for app: String) -> Placement? {
        state.placements.first { $0.app == app }
    }

    private func remove(_ app: String) -> Placement? {
        let removed = placement(for: app)
        state.placements.removeAll { $0.app == app }
        return removed
    }

    private func migrate(_ legacy: LegacyState) {
        state.placements = legacy.placements
        for placement in legacy.placements {
            state.habits.add(PlacementHabits.Score.cap, app: placement.app, workspace: placement.workspace, now: now())
        }
        for (app, streak) in legacy.streaks where placement(for: app) == nil {
            state.habits.add(Double(streak.count), app: app, workspace: streak.workspace, now: now())
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        if isUnitTest {
            testStore = data
        } else {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func notify(_ title: String, detail: String? = nil, app: AppBadge? = nil, workspace: String? = nil) {
        let notice = Notice(content: .message(title: title, detail: detail, app: app, workspace: workspace))
        lastNotice = notice.text
        if !isUnitTest { NoticePanel.shared.show(notice) }
    }

    private var undoHint: String? {
        let binding = config.modes[mainModeId]?.bindings.values.first { binding in
            binding.commands.shellOfCommandsDescription == "placement forget-last"
        }
        return binding.map { "\($0.descriptionWithKeyNotation) to undo" }
    }
}

extension [WindowDetectedCallback] {
    /// True when a matching rule moves the window to a workspace or monitor
    @MainActor
    func movesWindow(_ window: Window) async -> Bool {
        for callback in self where await callback.matches(window) {
            if callback.movesWindow { return true }
            if !callback.checkFurtherCallbacks { return false }
        }
        return false
    }

    /// Workspaces that the rules give to some app
    @MainActor
    var targetWorkspaces: Set<String> {
        flatMap { $0.run.flatten() }
            .compactMap { ($0 as? MoveNodeToWorkspaceCommand)?.args.target.val.workspaceNameOrNil()?.raw }
            .toSet()
    }
}

extension WindowDetectedCallback {
    var movesWindow: Bool {
        run.flatten().contains { $0 is MoveNodeToWorkspaceCommand || $0 is MoveNodeToMonitorCommand }
    }
}

/// TOML literal string, or a basic string when the value contains a single quote
private func tomlString(_ value: String) -> String {
    if !value.contains("'") && !value.contains("\n") { return "'\(value)'" }
    let escaped = value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
    return "\"\(escaped)\""
}
