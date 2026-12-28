import AppKit
import Common
import SwiftUI

struct FloatingWindowItem: Equatable, Identifiable {
    let windowId: OpaqueWindowId
    let app: AppBadge
    let title: String

    var id: OpaqueWindowId { windowId }

    /// Prefers an informative window title, falling back to the app name
    var displayLabel: String {
        let trimmed = title.trim()
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare(app.name) == .orderedSame {
            return app.name
        }
        return trimmed
    }
}

/// Compact clickable glass pill on the focused monitor that appears ONLY when one or more
/// floating windows or dialogs on the visible workspace are covered behind another window.
/// Clicking a chip brings that window straight to the front without stealing focus beforehand.
public final class FloatingWindowsPanel: NSPanelHud {
    @MainActor public static let shared = FloatingWindowsPanel()

    private let size = NSSize(width: 640, height: 84)
    private let margin: CGFloat = 6
    private let refreshDebounce: Duration = .milliseconds(70)
    private let model = FloatingWindowsModel()
    private var refreshTask: Task<(), Never>?
    private var hideTask: Task<(), Never>?

    override private init() {
        super.init()
        isOpaque = false
        ignoresMouseEvents = false
        hasShadow = false // The pill draws its own shadow
        let hostingView = NSHostingView(rootView: FloatingWindowsPillView(
            model: model,
            onSelect: { [weak self] windowId in self?.focusWindow(windowId) },
            onCycle: { [weak self] in self?.cycleFloating() },
        ))
        hostingView.sizingOptions = []
        // Fixed plain NSView container prevents SwiftUI/AppKit constraint-pass resize crashes.
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        setContentSize(size)
        contentView = container
    }

    /// Schedules a debounced check of real on-screen occlusion on the focused workspace.
    @MainActor
    func scheduleRefresh() {
        if isUnitTest { return }
        refreshTask?.cancel()
        guard TrayMenuModel.shared.isEnabled && config.showFloatingWindowsIndicator else {
            update(items: [], shortcutHint: nil)
            return
        }
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.refreshDebounce ?? .milliseconds(70))
            guard let self, !Task.isCancelled else { return }
            await self.refreshNow()
        }
    }

    @MainActor
    func hideImmediately() {
        refreshTask?.cancel()
        update(items: [], shortcutHint: nil)
    }

    @MainActor
    private func refreshNow() async {
        guard TrayMenuModel.shared.isEnabled && config.showFloatingWindowsIndicator else {
            update(items: [], shortcutHint: nil)
            return
        }
        let workspace = globalFocus.workspace
        let floating = workspace.existingFloatingWindows.filter {
            $0.lifeStatus.isInhabited && !$0.isHiddenInCorner && !scratchpad.isActivePeekWindow($0)
        }
        guard !floating.isEmpty else {
            update(items: [], shortcutHint: nil)
            return
        }

        let floatingPairs: [(window: Window, nativeId: UInt32)] = floating.compactMap { window in
            guard let nativeId = window.macAppUnsafe.nativeWindowId(of: window.windowId) else { return nil }
            return (window, nativeId)
        }
        guard !floatingPairs.isEmpty else {
            update(items: [], shortcutHint: nil)
            return
        }

        let visibleManagedIds: Set<UInt32> = Set(
            globalUnsortedMonitorInfos
                .flatMap { $0.visibleWorkspace.allLeafWindowsRecursive }
                .compactMap { $0.macAppUnsafe.nativeWindowId(of: $0.windowId) },
        )

        let onScreen = await snapshotOnScreenWindows()
        guard !Task.isCancelled else { return }
        guard TrayMenuModel.shared.isEnabled && config.showFloatingWindowsIndicator else {
            update(items: [], shortcutHint: nil)
            return
        }
        guard globalFocus.workspace == workspace else { return }

        let occludedNativeIds = occludedFloatingWindowIds(
            floatingIds: floatingPairs.map(\.nativeId),
            occluderIds: visibleManagedIds,
            onScreenFrontToBack: onScreen,
        )
        guard !occludedNativeIds.isEmpty else {
            update(items: [], shortcutHint: nil)
            return
        }

        let occludedWindows = floatingPairs.filter { occludedNativeIds.contains($0.nativeId) }.map(\.window)
        var items: [FloatingWindowItem] = []
        items.reserveCapacity(occludedWindows.count)
        for window in occludedWindows {
            let title = (try? await window.getTitle(.cancellable)) ?? ""
            guard !Task.isCancelled else { return }
            items.append(FloatingWindowItem(windowId: window.windowId, app: AppBadge(window.app), title: title))
        }
        guard globalFocus.workspace == workspace else { return }
        update(items: items, shortcutHint: focusFloatingShortcutHint())
    }

    @MainActor
    private func update(items: [FloatingWindowItem], shortcutHint: String?) {
        let position = floatingIndicatorPosition(noticePosition: config.noticePosition)
        if model.items == items && model.shortcutHint == shortcutHint && model.position == position {
            if !items.isEmpty { moveToFocusedMonitor(position: position) }
            return
        }
        hideTask?.cancel()
        model.position = position
        model.shortcutHint = shortcutHint
        if items.isEmpty {
            guard !model.items.isEmpty else {
                orderOut(nil)
                return
            }
            withAnimation(FloatingPillMotion.exit) { model.items = [] }
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(FloatingPillMotion.exitSeconds))
                guard let self, !Task.isCancelled, self.model.items.isEmpty else { return }
                self.orderOut(nil)
            }
        } else {
            let wasEmpty = model.items.isEmpty
            moveToFocusedMonitor(position: position)
            orderFrontRegardless()
            withAnimation(wasEmpty ? FloatingPillMotion.enter : FloatingPillMotion.change) {
                model.items = items
            }
        }
    }

    @MainActor
    private func moveToFocusedMonitor(position: NoticePosition) {
        let id = globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        guard let screen = NSScreen.screens.getOrNil(atIndex: id - 1) ?? NSScreen.screens.first else { return }
        let frame = position.frame(size, in: screen.visibleFrame, margin: margin)
        if frame != self.frame { setFrame(frame, display: true) }
    }

    @MainActor
    private func focusWindow(_ windowId: OpaqueWindowId) {
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        // Optimistically remove the clicked window so feedback feels instantaneous
        let remaining = model.items.filter { $0.windowId != windowId }
        update(items: remaining, shortcutHint: model.shortcutHint)
        Task.startUnstructured { @MainActor in
            try await runLightSession(.menuBarButton, token) {
                _ = Window.get(byId: windowId)?.focusWindow()
            }
        }
    }

    @MainActor
    private func cycleFloating() {
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        Task.startUnstructured { @MainActor in
            try await runLightSession(.menuBarButton, token) {
                _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
            }
        }
    }
}

/// Keeps the floating-window pill clear of NoticePanel by sitting at bottom-center unless notices are already there.
func floatingIndicatorPosition(noticePosition: NoticePosition) -> NoticePosition {
    noticePosition == .bottomCenter ? .bottomRight : .bottomCenter
}

@MainActor
func focusFloatingShortcutHint() -> String? {
    let binding = config.modes[mainModeId]?.bindings.values.first { binding in
        binding.commands.shellOfCommandsDescription == "focus-floating"
    }
    return binding?.descriptionWithKeyNotation
}

@MainActor
final class FloatingWindowsModel: ObservableObject {
    @Published var items: [FloatingWindowItem] = []
    @Published var shortcutHint: String? = nil
    @Published var position: NoticePosition = .bottomCenter
}

@MainActor
private enum FloatingPillMotion {
    static let fade: AnyTransition = unsafe .opacity
    static func slide(_ position: NoticePosition) -> AnyTransition {
        fade.combined(with: .scale(scale: 0.95, anchor: position.anchor)).combined(with: .offset(y: 8))
    }

    static let exitSeconds: TimeInterval = 0.14
    static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    static let change = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: exitSeconds)
}

struct FloatingWindowsPillView: View {
    @ObservedObject var model: FloatingWindowsModel
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: model.position.alignment) {
            Color.clear.allowsHitTesting(false)
            if !model.items.isEmpty {
                FloatingWindowsPillCard(
                    items: model.items,
                    shortcutHint: model.shortcutHint,
                    onSelect: onSelect,
                    onCycle: onCycle,
                )
                .transition(reduceMotion ? FloatingPillMotion.fade : FloatingPillMotion.slide(model.position))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16) // Room for the shadow
    }
}

struct FloatingWindowsPillCard: View {
    let items: [FloatingWindowItem]
    let shortcutHint: String?
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void

    private let maxVisible = 4

    private var maxLabelWidth: CGFloat {
        switch items.count {
            case 1: 220
            case 2: 145
            default: 115
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .padding(.trailing, 2)
                .accessibilityHidden(true)

            ForEach(items.prefix(maxVisible)) { item in
                Button { onSelect(item.windowId) } label: {
                    HStack(spacing: 6) {
                        AppIconView(app: item.app, size: 19)
                        CappedWidth(maxWidth: maxLabelWidth) {
                            Text(item.displayLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
                .buttonStyle(FloatingChipButtonStyle())
                .help("Bring \(item.app.name) — \(item.displayLabel) to front")
                .accessibilityLabel("Show hidden floating window \(item.displayLabel) from \(item.app.name)")
            }

            if items.count > maxVisible {
                Button(action: onCycle) {
                    Text("+\(items.count - maxVisible)")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                }
                .buttonStyle(FloatingChipButtonStyle())
                .help("Cycle through \(items.count) hidden floating windows")
            }

            if let shortcutHint {
                Text(shortcutHint)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.08), in: Capsule())
                    .padding(.leading, 2)
                    .padding(.trailing, 2)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
}

private struct FloatingChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .contentShape(Capsule())
                .background(.primary.opacity(opacity), in: Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.14), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }

        private var opacity: Double {
            if configuration.isPressed { return 0.18 }
            if isHovered { return 0.10 }
            return 0.04
        }
    }
}

/// Hugs short content tightly while capping long content at `maxWidth` so labels truncate instead of stretching.
private struct CappedWidth: SwiftUI.Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let limit = min(proposal.width ?? maxWidth, maxWidth)
        return subview.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
