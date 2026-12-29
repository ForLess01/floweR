import Foundation

/// What a floating notice says
struct Notice: Equatable {
    enum Content: Equatable {
        /// The user switched to a workspace
        case workspace(name: String, apps: [AppBadge])
        /// floweR did or learned something. `app` and `workspace` are what it is about.
        case message(title: String, detail: String?, app: AppBadge?, workspace: String?)
    }

    let content: Content

    var isMessage: Bool {
        if case .message = content { true } else { false }
    }

    var text: String {
        switch content {
            case .workspace(let name, let apps): ([name] + apps.map(\.name)).joined(separator: " · ")
            case .message(let title, let detail, _, _): [title, detail].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

/// Decides which notice is on the screen.
/// Messages are read one after another. Switching workspaces is frequent, so it only replaces itself and never hides a message.
struct NoticeQueue {
    private(set) var current: Notice?
    private(set) var pending: [Notice] = []
    private let maxPending = 3

    /// Returns true when `current` changed
    mutating func show(_ notice: Notice) -> Bool {
        if current?.isMessage == true {
            if notice.isMessage && notice != current && !pending.contains(notice) {
                pending.append(notice)
                if pending.count > maxPending { pending.removeFirst() }
            }
            return false
        }
        current = notice
        return true
    }

    /// Call when `current` was on the screen long enough
    mutating func advance() {
        current = pending.isEmpty ? nil : pending.removeFirst()
    }

    var visibleSeconds: TimeInterval {
        guard current?.isMessage == true else { return 0.9 }
        return pending.isEmpty ? 4 : 2.5
    }
}
