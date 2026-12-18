import Common
import Foundation

@MainActor var placementLearner = PlacementLearner()

/// Learns which workspace each app's new windows go to, from the user's own moves.
///
/// When the last three moves of an app's windows went to the same workspace, new windows of that app
/// open there. Moves made by RSpace itself (config rules, session restore, scenes, undo, the drawer)
/// don't count. Config rules always win: once a rule moves an app's window, that app is never learned.
/// Moving an automatically placed window away within a minute is a strike, and two strikes forget the app.
@MainActor
final class PlacementLearner {
    /// False while RSpace moves windows on its own, so those moves don't teach anything
    @TaskLocal static var learnsFromMoves = true

    struct Placement: Codable, Equatable {
        let app: String
        let appName: String
        let workspace: String
    }

    private struct Streak: Codable {
        let workspace: String
        var count: Int
    }

    private struct State: Codable {
        /// Most recently learned last
        var placements: [Placement] = []
        var streaks: [String: Streak] = [:]
    }

    private struct AutoPlacement {
        let app: String
        let workspace: String
        let at: Date
    }

    private let storageKey = "rspace.learned-placement.v1"
    private let movesToLearn = 3
    private let strikesToForget = 2
    private let strikeWindow: TimeInterval = 60

    private var state = State()
    private var strikes: [String: Int] = [:]
    private var autoPlaced: [OpaqueWindowId: AutoPlacement] = [:]
    private var configPlacedApps: Set<String> = []

    var now: () -> Date = Date.init
    /// Storage used by unit tests instead of the app preferences
    private(set) var testStore: Data?
    private(set) var lastNotice: String?

    init(testStore: Data? = nil) {
        self.testStore = testStore
        let data = isUnitTest ? testStore : UserDefaults.standard.data(forKey: storageKey)
        if let data, let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        }
    }

    var learnedPlacements: [Placement] { state.placements }

    /// Call after the user moved `window` to another workspace
    func recordManualMove(_ window: Window, to workspace: Workspace) {
        guard Self.learnsFromMoves, let app = window.app.rawAppBundleId, !configPlacedApps.contains(app) else { return }
        if let placed = autoPlaced.removeValue(forKey: window.windowId),
           now().timeIntervalSince(placed.at) <= strikeWindow,
           placed.workspace != workspace.name,
           placement(for: app)?.workspace == placed.workspace
        {
            strikes[app, default: 0] += 1
            if strikes[app, default: 0] >= strikesToForget, let forgotten = remove(app) {
                notify("RSpace forgot where \(forgotten.appName) opens")
            }
        }
        var streak = state.streaks[app].flatMap { $0.workspace == workspace.name ? $0 : nil } ?? Streak(workspace: workspace.name, count: 0)
        streak.count += 1
        state.streaks[app] = streak
        if streak.count >= movesToLearn && placement(for: app)?.workspace != workspace.name {
            _ = remove(app)
            let learned = Placement(app: app, appName: window.app.name ?? app, workspace: workspace.name)
            state.placements.append(learned)
            strikes[app] = nil
            notify("\(learned.appName) now opens on workspace \(learned.workspace)" + undoHint)
        }
        persist()
    }

    /// Call after the config callbacks ran for a newly detected window
    /// `mayPlace` is false for windows that were already open, which are never moved
    func windowDetected(_ window: Window, ruleMovesWindow: Bool, mayPlace: Bool) {
        guard let app = window.app.rawAppBundleId, let current = window.nodeWorkspace else { return }
        if ruleMovesWindow {
            configPlacedApps.insert(app)
            if remove(app) != nil { persist() }
            return
        }
        guard mayPlace, !configPlacedApps.contains(app), let learned = placement(for: app), current.name != learned.workspace else { return }
        let target = Workspace.get(byName: learned.workspace)
        let container: NonLeafTreeNodeObject = window.isFloating ? target.floatingWindowsContainer : target.rootTilingContainer
        window.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        // Entries older than the strike window can no longer become strikes
        autoPlaced = autoPlaced.filter { now().timeIntervalSince($0.value.at) <= strikeWindow }
        autoPlaced[window.windowId] = AutoPlacement(app: app, workspace: learned.workspace, at: now())
    }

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
        persist()
        notify("RSpace forgot where \(forgotten.appName) opens")
        return forgotten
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

    private func placement(for app: String) -> Placement? {
        state.placements.first { $0.app == app }
    }

    /// Removes the app's placement and the moves that taught it, so the next move doesn't relearn it at once
    private func remove(_ app: String) -> Placement? {
        let removed = placement(for: app)
        state.placements.removeAll { $0.app == app }
        state.streaks[app] = nil
        strikes[app] = nil
        return removed
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        if isUnitTest {
            testStore = data
        } else {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func notify(_ text: String) {
        lastNotice = text
        if !isUnitTest { NoticePanel.shared.show(text) }
    }

    private var undoHint: String {
        let binding = config.modes[mainModeId]?.bindings.values.first { binding in
            binding.commands.shellOfCommandsDescription == "placement forget-last"
        }
        return binding.map { " · \($0.descriptionWithKeyNotation) to undo" } ?? ""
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
