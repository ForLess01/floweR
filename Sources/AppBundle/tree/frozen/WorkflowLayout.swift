import Common

struct WorkflowLayout: Codable {
    let workspaces: [String: WorkspaceLayout]
    private let focusedWorkspace: String
    private let focusedWindow: OpaqueWindowId?

    @MainActor init() {
        workspaces = Dictionary(uniqueKeysWithValues: Workspace.all.map { ($0.name, WorkspaceLayout($0)) })
        focusedWorkspace = globalFocus.workspace.name
        focusedWindow = globalFocus.windowOrNil?.windowId
    }

    @MainActor func restore(_ windows: [OpaqueWindowId: Window], workspaceNames: Set<String>? = nil) {
        // Detach every matched window before rebuilding any destination, including cross-workspace moves.
        for window in windows.values {
            window.unbindFromParent()
        }
        for name in workspaces.keys.sorted() {
            guard let saved = workspaces[name] else { continue }
            let restoreForUndo = workspaceNames?.contains(name) == true
            let tiled = saved.root.windowIds.contains { windows[$0] != nil }
            let floating = saved.floating.compactMap { windows[$0] }
            guard restoreForUndo || tiled || !floating.isEmpty else { continue }
            let current = Workspace.get(byName: name)
            if restoreForUndo || tiled {
                let previousRoot = current.rootTilingContainer
                let extraNodes = previousRoot.children.map { ($0, $0.getWeight(previousRoot.orientation)) }
                previousRoot.unbindFromParent()
                let root = saved.root.restore(to: current, windows: windows)
                for (node, weight) in extraNodes {
                    node.bind(to: root, adaptiveWeight: weight, index: INDEX_BIND_LAST)
                }
            }
            for window in floating {
                window.bindAsFloatingWindow(to: current)
            }
            if let recent = saved.mostRecent.flatMap({ windows[$0] }) {
                recent.markAsMostRecentChild()
            }
        }
        if let focused = focusedWindow.flatMap({ windows[$0] }) {
            _ = focused.focusWindow()
        } else if workspaceNames != nil {
            _ = Workspace.get(byName: focusedWorkspace).focusWorkspace()
        }
    }
}

struct WorkspaceLayout: Codable, Equatable {
    let root: FrozenContainer
    let floating: [OpaqueWindowId]
    let mostRecent: OpaqueWindowId?

    @MainActor init(_ workspace: Workspace) {
        root = FrozenContainer(workspace.rootTilingContainer)
        floating = workspace.existingFloatingWindows.map(\.windowId)
        mostRecent = workspace.mostRecentWindowRecursive?.windowId
    }

    var windowIds: [OpaqueWindowId] { root.windowIds + floating }
}

extension FrozenContainer {
    fileprivate var windowIds: [OpaqueWindowId] {
        children.flatMap { child in
            switch child {
                case .window(let window): [window.id]
                case .container(let container): container.windowIds
            }
        }
    }

    @MainActor fileprivate func restore(to parent: NonLeafTreeNodeObject, windows: [OpaqueWindowId: Window]) -> TilingContainer {
        let container = TilingContainer(parent: parent, adaptiveWeight: weight, orientation, layout, index: INDEX_BIND_LAST)
        var restored: [Int: TreeNode] = [:]
        for (index, child) in children.enumerated() {
            switch child {
                case .window(let saved):
                    guard let window = windows[saved.id] else { continue }
                    window.bind(to: container, adaptiveWeight: saved.weight, index: INDEX_BIND_LAST)
                    restored[index] = window
                case .container(let nested):
                    guard nested.windowIds.contains(where: { windows[$0] != nil }) else { continue }
                    restored[index] = nested.restore(to: container, windows: windows)
            }
        }
        for index in childIndicesInMruOrder.reversed() {
            restored[index]?.markAsMostRecentChild()
        }
        return container
    }
}
