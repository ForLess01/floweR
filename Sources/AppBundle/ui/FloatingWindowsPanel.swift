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
/// Dragging the pill moves it out of the way, and its fixed place attracts it back like a magnet.
public final class FloatingWindowsPanel: NSPanelHud {
    @MainActor public static let shared = FloatingWindowsPanel()

    private let margin: CGFloat = 6
    private let refreshDebounce: Duration = .milliseconds(70)
    /// Smaller moves are clicks
    private let dragThreshold: CGFloat = 4
    let model = FloatingWindowsModel()
    var settings = PillSettings()
    private var refreshTask: Task<(), Never>?
    private var hideTask: Task<(), Never>?
    private var pressedAt: CGPoint?
    private var drag: Drag?
    private var settleTask: Task<(), Never>?
    /// Not the location of the event, which is relative to where the panel was when the event happened
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }

    private struct Drag {
        let mouse: CGPoint
        let panel: CGPoint
        let card: CGPoint
        let space: PillSpace
        let home: CGPoint
        var spot: UnitPoint
        var isCaught: Bool
    }

    override private init() {
        super.init()
        isOpaque = false
        // Don't set ignoresMouseEvents, not even to false. That makes the clear part of the panel block clicks.
        hasShadow = false // The pill draws its own shadow
        let hostingView = NSHostingView(rootView: FloatingWindowsPillView(
            model: model,
            onSelect: { [weak self] windowId in self?.focusWindow(windowId) },
            onCycle: { [weak self] in self?.cycleFloating() },
        ))
        hostingView.sizingOptions = []
        // Fixed plain NSView container prevents SwiftUI/AppKit constraint-pass resize crashes.
        let container = NSView(frame: NSRect(origin: .zero, size: model.orientation.panelSize))
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        setContentSize(model.orientation.panelSize)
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
    func update(items: [FloatingWindowItem], shortcutHint: String?) {
        // The pill stays under the mouse until you drop it
        let spot = drag == nil ? restingSpot : model.spot
        let orientation = drag == nil ? config.floatingWindowsIndicatorOrientation : model.orientation
        if model.items == items && model.shortcutHint == shortcutHint && model.spot == spot && model.orientation == orientation {
            if !items.isEmpty { moveToRestingPlace() }
            return
        }
        hideTask?.cancel()
        model.spot = spot
        model.orientation = orientation
        model.shortcutHint = shortcutHint
        if items.isEmpty {
            guard !model.items.isEmpty else {
                hide()
                return
            }
            withAnimation(FloatingPillMotion.exit) { model.items = [] }
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(FloatingPillMotion.exitSeconds))
                guard let self, !Task.isCancelled, self.model.items.isEmpty else { return }
                self.hide()
            }
        } else {
            let wasEmpty = model.items.isEmpty
            moveToRestingPlace()
            orderFrontRegardless()
            withAnimation(wasEmpty ? FloatingPillMotion.enter : FloatingPillMotion.change) {
                model.items = items
            }
        }
    }

    @MainActor
    private func hide() {
        // A hidden panel may never get the mouse up event
        pressedAt = nil
        drag = nil
        stopSettling()
        orderOut(nil)
    }

    // MARK: Place

    @MainActor
    private var homeSpot: UnitPoint { floatingIndicatorPosition(noticePosition: config.noticePosition).anchor }

    @MainActor
    private var restingSpot: UnitPoint { settings.draggedSpot ?? homeSpot }

    /// Where the panel can be on the focused monitor
    @MainActor
    private var panelSpace: PillSpace? {
        let id = globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        guard let screen = NSScreen.screens.getOrNil(atIndex: id - 1) ?? NSScreen.screens.first else { return nil }
        return PillSpace(area: screen.visibleFrame.insetBy(dx: margin, dy: margin), size: model.orientation.panelSize)
    }

    /// Where the card can be in `area`, which is either the panel or the place for the panel
    @MainActor
    private func cardSpace(in area: CGRect) -> PillSpace {
        let padding = FloatingWindowsPillView.padding
        return PillSpace(area: area.insetBy(dx: padding.width, dy: padding.height), size: model.cardSize)
    }

    /// Rounded like AppKit does it, so that it can be compared with the current frame
    @MainActor
    private var restingFrame: CGRect? {
        guard let space = panelSpace else { return nil }
        let origin = space.origin(model.spot)
        return CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: space.size)
    }

    @MainActor
    private func moveToRestingPlace() {
        guard drag == nil, settleTask == nil, let restingFrame, restingFrame != frame else { return }
        setFrame(restingFrame, display: true)
    }

    // MARK: Drag

    /// Handles drags before the chips see them, so that you can grab the pill anywhere
    override public func sendEvent(_ event: NSEvent) {
        switch event.type {
            case .leftMouseDown:
                pressedAt = mouseLocation()
                super.sendEvent(event)
            case .leftMouseDragged:
                let mouse = mouseLocation()
                if drag == nil, let pressedAt, hypot(mouse.x - pressedAt.x, mouse.y - pressedAt.y) >= dragThreshold {
                    startDrag(from: pressedAt)
                    if drag != nil { releaseOutside(event) }
                }
                if drag == nil { super.sendEvent(event) } else { moveDrag(to: mouse) }
            case .leftMouseUp:
                pressedAt = nil
                if drag == nil { super.sendEvent(event) } else { endDrag() }
            default:
                super.sendEvent(event)
        }
    }

    /// Ends the press of a chip without clicking it
    @MainActor
    private func releaseOutside(_ event: NSEvent) {
        let release = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: CGPoint(x: -10_000, y: -10_000),
            modifierFlags: event.modifierFlags,
            timestamp: event.timestamp,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: event.eventNumber,
            clickCount: 1,
            pressure: 0,
        )
        if let release { super.sendEvent(release) }
    }

    @MainActor
    private func startDrag(from mouse: CGPoint) {
        guard !model.items.isEmpty, model.cardSize != .zero, let panelSpace else { return }
        stopSettling()
        let space = cardSpace(in: panelSpace.area)
        let card = cardSpace(in: frame).origin(model.spot)
        let home = space.origin(homeSpot)
        drag = Drag(
            mouse: mouse, panel: frame.origin, card: card, space: space, home: home,
            spot: model.spot, isCaught: PillMagnet.pull(card, to: home).isCaught,
        )
    }

    @MainActor
    private func moveDrag(to mouse: CGPoint) {
        guard let drag else { return }
        let wanted = CGPoint(x: drag.card.x + mouse.x - drag.mouse.x, y: drag.card.y + mouse.y - drag.mouse.y)
        let spot = drag.space.spot(wanted)
        self.drag?.spot = spot
        let (card, isCaught) = PillMagnet.pull(drag.space.origin(spot), to: drag.home)
        setFrameOrigin(CGPoint(x: drag.panel.x + card.x - drag.card.x, y: drag.panel.y + card.y - drag.card.y))
        if isCaught != drag.isCaught {
            self.drag?.isCaught = isCaught
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    @MainActor
    private func endDrag() {
        guard let drag else { return }
        self.drag = nil
        let card = cardSpace(in: frame).origin(model.spot)
        settings.draggedSpot = drag.isCaught ? nil : drag.spot
        // The card moves inside of the panel when the spot changes. Move the panel the other way, so that the card stays in place.
        model.spot = restingSpot
        let moved = cardSpace(in: frame).origin(model.spot)
        setFrameOrigin(CGPoint(x: frame.minX + card.x - moved.x, y: frame.minY + card.y - moved.y))
        settle()
    }

    /// The last bit of the way to the fixed place. A task, because grabbing the pill again must be able to cancel it.
    @MainActor
    private func settle() {
        guard let target = restingFrame, target != frame else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return moveToRestingPlace() }
        let (from, start) = (frame.origin, ContinuousClock.now)
        settleTask = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(8))
                guard let self, !Task.isCancelled else { return }
                let progress = (ContinuousClock.now - start) / FloatingPillMotion.settleDuration
                if progress >= 1 { break }
                let share = PillMagnet.settle(progress)
                self.setFrameOrigin(CGPoint(x: from.x + (target.minX - from.x) * share, y: from.y + (target.minY - from.y) * share))
            }
            self?.stopSettling()
            self?.moveToRestingPlace()
        }
    }

    @MainActor
    private func stopSettling() {
        settleTask?.cancel()
        settleTask = nil
    }

    // MARK: Actions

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
    /// Where the card is in the free space of the panel. The panel is at the same spot of the screen.
    @Published var spot: UnitPoint = .bottom
    @Published var orientation: FloatingIndicatorOrientation = .horizontal
    /// Reported by the view, so it isn't published
    var cardSize: CGSize = .zero
}

@MainActor
private enum FloatingPillMotion {
    static let fade: AnyTransition = unsafe .opacity
    static func slide(_ spot: UnitPoint) -> AnyTransition {
        fade.combined(with: .scale(scale: 0.95, anchor: spot)).combined(with: .offset(y: 8))
    }

    static let exitSeconds: TimeInterval = 0.14
    static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    static let change = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: exitSeconds)
    static let settleDuration: Duration = .milliseconds(260)
}

struct FloatingWindowsPillView: View {
    @ObservedObject var model: FloatingWindowsModel
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Room for the shadow
    static let padding = CGSize(width: 18, height: 16)

    var body: some View {
        SpotLayout(spot: model.spot) {
            if !model.items.isEmpty {
                FloatingWindowsPillCard(
                    items: model.items,
                    shortcutHint: model.shortcutHint,
                    orientation: model.orientation,
                    onSelect: onSelect,
                    onCycle: onCycle,
                )
                .onGeometryChange(for: CGSize.self, of: \.size) { model.cardSize = $0 }
                .transition(reduceMotion ? FloatingPillMotion.fade : FloatingPillMotion.slide(model.spot))
            }
        }
        .padding(.horizontal, Self.padding.width)
        .padding(.vertical, Self.padding.height)
    }
}

/// Fills the available space and puts its content at a spot of the free space
private struct SpotLayout: SwiftUI.Layout {
    let spot: UnitPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let point = CGPoint(x: bounds.minX + bounds.width * spot.x, y: bounds.minY + bounds.height * spot.y)
        for subview in subviews { subview.place(at: point, anchor: spot, proposal: ProposedViewSize(bounds.size)) }
    }
}

struct FloatingWindowsPillCard: View {
    let items: [FloatingWindowItem]
    let shortcutHint: String?
    let orientation: FloatingIndicatorOrientation
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void

    private let maxVisible = 4
    private var isVertical: Bool { orientation == .vertical }
    /// A vertical card isn't a capsule, because the radius would grow with its height. This is the radius of the horizontal one.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18.5, style: isVertical ? .continuous : .circular) }

    private var maxLabelWidth: CGFloat {
        switch items.count {
            case _ where isVertical: 160
            case 1: 220
            case 2: 145
            default: 115
        }
    }

    var body: some View {
        Group {
            if isVertical {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        icon.padding(.leading, 9)
                        Spacer(minLength: 0)
                        overflow
                        hint
                    }
                    .frame(minHeight: 20)
                    chips
                }
                .fixedSize() // Chips are as wide as the widest one, not as the panel
            } else {
                HStack(spacing: 5) {
                    icon.padding(.leading, 4).padding(.trailing, 2)
                    chips
                    overflow
                    hint
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }

    private var icon: some View {
        Image(systemName: "macwindow.on.rectangle")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var chips: some View {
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
                .frame(maxWidth: isVertical ? .infinity : nil, alignment: .leading)
            }
            .buttonStyle(FloatingChipButtonStyle())
            .help("Bring \(item.app.name) — \(item.displayLabel) to front")
            .accessibilityLabel("Show hidden floating window \(item.displayLabel) from \(item.app.name)")
        }
    }

    @ViewBuilder
    private var overflow: some View {
        if items.count > maxVisible {
            Button(action: onCycle) {
                Text("+\(items.count - maxVisible)")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, isVertical ? 2 : 4)
            }
            .buttonStyle(FloatingChipButtonStyle())
            .help("Cycle through \(items.count) hidden floating windows")
        }
    }

    @ViewBuilder
    private var hint: some View {
        if let shortcutHint {
            Text(shortcutHint)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.08), in: Capsule())
                .padding(.horizontal, 2)
                .accessibilityHidden(true)
        }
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
