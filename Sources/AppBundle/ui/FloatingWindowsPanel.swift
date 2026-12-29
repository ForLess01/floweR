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
    private var settleTarget: CGRect?
    /// Not the location of the event, which is relative to where the panel was when the event happened
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }

    private struct Drag {
        let mouse: CGPoint
        let panel: CGPoint
        let card: CGPoint
        let space: PillSpace
        let magnets: PillMagnets
        var spot: UnitPoint
        var snap: PillMagnets.Snap?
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
            onHover: { [weak self] in self?.hover($0) },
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
        refreshTask = Task.startUnstructured { @MainActor [weak self] in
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
        let orientation = drag == nil ? config.floatingWindowsIndicatorOrientation : model.orientation
        let spot = drag == nil ? restingSpot(orientation) : model.spot
        if model.items == items && model.shortcutHint == shortcutHint && model.spot == spot && model.orientation == orientation {
            if !items.isEmpty { moveToRestingPlace() }
            return
        }
        hideTask?.cancel()
        model.spot = spot
        if model.orientation != orientation {
            model.orientation = orientation
            model.isExpanded = false
        }
        model.shortcutHint = shortcutHint
        if items.isEmpty {
            guard !model.items.isEmpty else {
                hide()
                return
            }
            withAnimation(FloatingPillMotion.exit) { model.items = [] }
            hideTask = Task.startUnstructured { @MainActor [weak self] in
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
        model.isExpanded = false
        stopSettling()
        orderOut(nil)
    }

    // MARK: Place

    @MainActor
    private func magnets(_ orientation: FloatingIndicatorOrientation) -> PillMagnets {
        PillMagnets(orientation: orientation, noticePosition: config.noticePosition)
    }

    @MainActor
    private func restingSpot(_ orientation: FloatingIndicatorOrientation) -> UnitPoint {
        settings[orientation] ?? magnets(orientation).home
    }

    /// Where the panel can be on the focused monitor
    @MainActor
    private var panelSpace: PillSpace? {
        let id = globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        guard let screen = NSScreen.screens.getOrNil(atIndex: id - 1) ?? NSScreen.screens.first else { return nil }
        let margin = model.orientation.panelMargin
        return PillSpace(area: screen.visibleFrame.insetBy(dx: margin.width, dy: margin.height), size: model.orientation.panelSize)
    }

    /// Where the card can be in `area`, which is either the panel or the place for the panel
    @MainActor
    private func cardSpace(in area: CGRect) -> PillSpace {
        let room = FloatingIndicatorOrientation.shadowRoom
        return PillSpace(area: area.insetBy(dx: room.width, dy: room.height), size: model.closedCardSize)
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
        guard drag == nil, let restingFrame, restingFrame != settleTarget else { return }
        stopSettling()
        if restingFrame != frame { setFrame(restingFrame, display: true) }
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
            location: CGPoint(x: -10000, y: -10000),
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
        var card = cardSpace(in: frame).origin(model.spot)
        var panel = frame.origin
        if model.isExpanded {
            // You move the closed bar. When you grab it by a title, the bar comes to the mouse.
            model.isExpanded = false
            if !(card.x ... card.x + space.size.width).contains(mouse.x) {
                let shift = mouse.x - card.x - space.size.width / 2
                card.x += shift
                panel.x += shift
            }
        }
        let magnets = magnets(model.orientation)
        drag = Drag(mouse: mouse, panel: panel, card: card, space: space, magnets: magnets, spot: model.spot, snap: magnets.attract(card, in: space).snap)
    }

    @MainActor
    private func moveDrag(to mouse: CGPoint) {
        guard let drag else { return }
        let wanted = CGPoint(x: drag.card.x + mouse.x - drag.mouse.x, y: drag.card.y + mouse.y - drag.mouse.y)
        let (card, spot, snap) = drag.magnets.attract(wanted, in: drag.space)
        self.drag?.spot = spot
        self.drag?.snap = snap
        setFrameOrigin(CGPoint(x: drag.panel.x + card.x - drag.card.x, y: drag.panel.y + card.y - drag.card.y))
        if snap != drag.snap {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    @MainActor
    private func endDrag() {
        guard let drag else { return }
        self.drag = nil
        let card = cardSpace(in: frame).origin(model.spot)
        settings[model.orientation] = drag.spot == drag.magnets.home ? nil : drag.spot
        // The card moves inside of the panel when the spot changes. Move the panel the other way, so that the card stays in place.
        model.spot = drag.spot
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
        settleTarget = target
        settleTask = Task.startUnstructured { @MainActor [weak self] in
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
        settleTarget = nil
    }

    // MARK: Actions

    /// Opens the vertical bar to show the titles. It stays closed while you drag it and right after you drop it.
    @MainActor
    func hover(_ isInside: Bool) {
        let isExpanded = isInside && model.orientation == .vertical
        if drag != nil || model.isExpanded == isExpanded { return }
        let isAnimated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(isAnimated ? (isExpanded ? FloatingPillMotion.open : FloatingPillMotion.change) : nil) { model.isExpanded = isExpanded }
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
    /// Where the card is in the free space of the panel. The panel is at the same spot of the screen.
    @Published var spot: UnitPoint = .bottom
    @Published var orientation: FloatingIndicatorOrientation = .horizontal
    /// Whether the vertical bar shows the titles
    @Published var isExpanded = false
    /// Reported by the view, so it isn't published
    var cardSize: CGSize = .zero

    /// The titles don't count for the place of the vertical bar, because it's closed most of the time
    var closedCardSize: CGSize {
        switch orientation {
            case .horizontal: cardSize
            case .vertical: CGSize(width: FloatingWindowsPillCard.barWidth, height: cardSize.height)
        }
    }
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
    /// The delay skips the hovers of a mouse that only passes by
    static let open = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.22).delay(0.08)
    static let settleDuration: Duration = .milliseconds(260)
}

struct FloatingWindowsPillView: View {
    @ObservedObject var model: FloatingWindowsModel
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void
    let onHover: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SpotLayout(spot: model.spot, closedWidth: model.orientation == .vertical ? FloatingWindowsPillCard.barWidth : nil) {
            if !model.items.isEmpty {
                FloatingWindowsPillCard(
                    items: model.items,
                    shortcutHint: model.shortcutHint,
                    orientation: model.orientation,
                    isExpanded: model.isExpanded,
                    opensToTheLeft: model.spot.x > 0.5,
                    onSelect: onSelect,
                    onCycle: onCycle,
                )
                .onHover(perform: onHover)
                .onGeometryChange(for: CGSize.self, of: \.size) { model.cardSize = $0 }
                .transition(reduceMotion ? FloatingPillMotion.fade : FloatingPillMotion.slide(model.spot))
            }
        }
        .padding(.horizontal, FloatingIndicatorOrientation.shadowRoom.width)
        .padding(.vertical, FloatingIndicatorOrientation.shadowRoom.height)
    }
}

/// Fills the available space and puts its content at a spot of the free space
private struct SpotLayout: SwiftUI.Layout {
    let spot: UnitPoint
    /// Content that is wider than this grows away from the closest side, and this part of it stays in place
    let closedWidth: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(bounds.size))
            let width = closedWidth ?? size.width
            let left = bounds.minX + spot.x * (bounds.width - width)
            let point = CGPoint(x: spot.x > 0.5 ? left + width : left, y: bounds.minY + spot.y * (bounds.height - size.height))
            subview.place(at: point, anchor: spot.x > 0.5 ? .topTrailing : .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

struct FloatingWindowsPillCard: View {
    let items: [FloatingWindowItem]
    let shortcutHint: String?
    let orientation: FloatingIndicatorOrientation
    /// Only for the vertical bar: whether it shows the titles, and on which side of the icons
    var isExpanded = false
    var opensToTheLeft = true
    let onSelect: (OpaqueWindowId) -> Void
    let onCycle: () -> Void

    /// As thick as the horizontal pill
    static let barWidth: CGFloat = 37
    private let chipSize: CGFloat = 27
    private let maxVisible = 4
    /// Not continuous, because that leaves marks on the border when the shape is a full capsule
    private let shape = RoundedRectangle(cornerRadius: barWidth / 2, style: .circular)

    private var maxLabelWidth: CGFloat {
        switch items.count {
            case _ where orientation == .vertical: 170
            case 1: 220
            case 2: 145
            default: 115
        }
    }

    var body: some View {
        Group {
            switch orientation {
                case .horizontal: horizontal
                case .vertical: vertical
            }
        }
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }

    private var horizontal: some View {
        HStack(spacing: 5) {
            icon.padding(.leading, 4).padding(.trailing, 2)
            ForEach(items.prefix(maxVisible)) { item in
                chip(item) {
                    HStack(spacing: 6) {
                        AppIconView(app: item.app, size: 19)
                        title(item)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
            }
            if items.count > maxVisible {
                overflow { overflowCount.padding(.horizontal, 7).padding(.vertical, 4) }
            }
            hint
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }

    /// The icons never move when it opens, so you can go straight to one of them
    private var vertical: some View {
        VStack(alignment: side.horizontal, spacing: 4) {
            row(height: 18) { icon } title: { hint }
            ForEach(items.prefix(maxVisible)) { item in
                chip(item) {
                    row(height: chipSize) { AppIconView(app: item.app, size: 19) } title: { title(item) }
                }
            }
            if items.count > maxVisible {
                overflow { overflowCount.frame(width: chipSize, height: 20) }
            }
        }
        .fixedSize() // Rows are as wide as the widest one, not as the panel
        .padding(5)
        .clipShape(shape) // The titles are already there while it opens
    }

    private var side: Alignment { opensToTheLeft ? .trailing : .leading }

    private func row(height: CGFloat, @ViewBuilder icon: () -> some View, @ViewBuilder title: () -> some View) -> some View {
        HStack(spacing: 0) {
            if isExpanded && opensToTheLeft { title().padding(.leading, 10).padding(.trailing, 2) }
            icon().frame(width: chipSize)
            if isExpanded && !opensToTheLeft { title().padding(.leading, 2).padding(.trailing, 10) }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: side)
    }

    private var icon: some View {
        Image(systemName: "macwindow.on.rectangle")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private func title(_ item: FloatingWindowItem) -> some View {
        CappedWidth(maxWidth: maxLabelWidth) {
            Text(item.displayLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func chip(_ item: FloatingWindowItem, @ViewBuilder label: () -> some View) -> some View {
        Button(action: { onSelect(item.windowId) }, label: label)
            .buttonStyle(FloatingChipButtonStyle())
            .help("Bring \(item.app.name) — \(item.displayLabel) to front")
            .accessibilityLabel("Show hidden floating window \(item.displayLabel) from \(item.app.name)")
    }

    private func overflow(@ViewBuilder label: () -> some View) -> some View {
        Button(action: onCycle, label: label)
            .buttonStyle(FloatingChipButtonStyle())
            .help("Cycle through \(items.count) hidden floating windows")
    }

    private var overflowCount: some View {
        Text("+\(items.count - maxVisible)")
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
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
