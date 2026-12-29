import Foundation

/// What the user's behaviour says about where apps belong and how many windows are too many.
/// It only keeps scores and turns them into conclusions. PlacementLearner decides what counts as evidence.
///
/// Scores fade with time, so new habits replace old ones, and they are capped, so a long habit can still be changed.
struct PlacementHabits: Codable, Equatable {
    struct Score: Codable, Equatable {
        fileprivate(set) var value: Double
        fileprivate(set) var at: Date

        static let halfLife: TimeInterval = 30 * 24 * 60 * 60
        static let cap: Double = 3

        func value(at now: Date) -> Double {
            value * pow(0.5, max(0, now.timeIntervalSince(at)) / Self.halfLife)
        }
    }

    /// How many windows the user keeps in sight on one display
    struct Crowding: Codable, Equatable {
        /// By window count: the user took a window out to give it an empty workspace
        fileprivate(set) var tooMany: [Int: Score] = [:]
        /// By window count: the user put a window there, or worked with that many
        fileprivate(set) var fine: [Int: Score] = [:]
    }

    enum CrowdingVote: Codable { case tooMany, fine }

    /// Bundle id -> workspace -> score
    private(set) var apps: [String: [String: Score]] = [:]
    /// Display size -> scores
    private(set) var crowding: [String: Crowding] = [:]

    /// One move and working there afterwards, or two moves, are enough. One move alone isn't.
    private static let scoreToLearn: Double = 1.7
    /// Share of the app's evidence that a workspace needs to be learned
    private static let shareToLearn: Double = 0.6
    /// A learned workspace is kept until its share gets lower than this, so one exception doesn't forget it
    private static let shareToKeep: Double = 0.4
    private static let votesToLimit: Double = 2.5

    // MARK: Apps

    /// Returns how much was really added, because scores are capped
    @discardableResult
    mutating func add(_ amount: Double, app: String, workspace: String, now: Date) -> Double {
        let old = score(app: app, workspace: workspace, now: now)
        let new = min(max(old + amount, 0), Score.cap)
        apps[app, default: [:]][workspace] = new > 0.01 ? Score(value: new, at: now) : nil
        if apps[app]?.isEmpty == true { apps[app] = nil }
        return new - old
    }

    func score(app: String, workspace: String, now: Date) -> Double {
        apps[app]?[workspace]?.value(at: now) ?? 0
    }

    /// Workspaces of the app, the strongest first
    func ranking(app: String, now: Date) -> [(workspace: String, score: Double)] {
        (apps[app] ?? [:])
            .map { (workspace: $0.key, score: $0.value.value(at: now)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.workspace < $1.workspace }
    }

    /// The workspace where the app belongs, given the one learned so far
    func home(app: String, current: String?, now: Date) -> String? {
        let ranking = ranking(app: app, now: now)
        let total = ranking.map(\.score).reduce(0, +)
        guard total > 0, let best = ranking.first else { return nil }
        if best.score >= Self.scoreToLearn && best.score / total >= Self.shareToLearn { return best.workspace }
        guard let current, score(app: app, workspace: current, now: now) / total >= Self.shareToKeep else { return nil }
        return current
    }

    mutating func forget(app: String) { apps[app] = nil }

    // MARK: Crowding

    /// Returns how much was really added, because scores are capped
    @discardableResult
    mutating func vote(_ vote: CrowdingVote, _ amount: Double, display: String, windows: Int, now: Date) -> Double {
        var entry = crowding[display] ?? Crowding()
        func apply(_ scores: inout [Int: Score]) -> Double {
            let old = scores[windows]?.value(at: now) ?? 0
            let new = min(max(old + amount, 0), Score.cap)
            scores[windows] = new > 0.01 ? Score(value: new, at: now) : nil
            return new - old
        }
        let added = switch vote {
            case .tooMany: apply(&entry.tooMany)
            case .fine: apply(&entry.fine)
        }
        crowding[display] = entry
        return added
    }

    /// The most windows the user wants in sight on this display, or nil when there isn't enough evidence.
    /// It's never less than two: one app per workspace is learned as the home of each app instead.
    func windowLimit(display: String, now: Date) -> Int? {
        guard let entry = crowding[display] else { return nil }
        // If N windows are too many, more than N are too. If N are fine, fewer than N are too.
        let largest = max(entry.tooMany.keys.max() ?? 0, entry.fine.keys.max() ?? 0, 3)
        let tooMany = (3 ... largest).first { count in
            let against = entry.tooMany.filter { $0.key <= count }.values.lazy.map { $0.value(at: now) }.reduce(0, +)
            let inFavor = entry.fine.filter { $0.key >= count }.values.lazy.map { $0.value(at: now) }.reduce(0, +)
            return against - inFavor >= Self.votesToLimit
        }
        return tooMany.map { $0 - 1 }
    }
}
