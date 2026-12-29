import AppKit
import Common
import SwiftUI

/// A short notice on the focused monitor that closes itself, like the volume HUD. The config says where it appears.
/// It never takes focus or clicks, so it doesn't interrupt anything.
public final class NoticePanel: NSPanelHud {
    @MainActor public static let shared = NoticePanel()

    private let size = NSSize(width: 640, height: 120)
    /// Added to the room for the shadow, which is part of the panel
    private let margin: CGFloat = 8
    private var queue = NoticeQueue()
    private let model = NoticeModel()
    private var timer: Task<(), Never>?

    override private init() {
        super.init()
        ignoresMouseEvents = true
        hasShadow = false // The card draws its own, because the window is bigger than the card
        let hostingView = NSHostingView(rootView: NoticeView(model: model))
        hostingView.sizingOptions = []
        // Never make the hosting view the content view itself. In a SwiftUI app it then resizes the window to fit
        // the card, even without sizing options, and AppKit crashes the app when that repeats in one layout pass.
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        setContentSize(size)
        contentView = container
    }

    @MainActor
    func show(_ notice: Notice) {
        if queue.show(notice) { present() }
    }

    @MainActor
    private func present() {
        guard let notice = queue.current else { return }
        if model.position != config.noticePosition { model.position = config.noticePosition }
        moveToFocusedMonitor()
        orderFrontRegardless()
        withAnimation(model.notice == nil ? NoticeMotion.enter(notice) : NoticeMotion.change) { model.notice = notice }
        timer?.cancel()
        timer = Task.startUnstructured { @MainActor [weak self] in
            guard let seconds = self?.queue.visibleSeconds else { return }
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            queue.advance()
            if queue.current != nil { return present() }
            withAnimation(NoticeMotion.exit) { self.model.notice = nil }
            try? await Task.sleep(for: .seconds(NoticeMotion.exitSeconds))
            if !Task.isCancelled { orderOut(nil) }
        }
    }

    @MainActor
    private func moveToFocusedMonitor() {
        let id = globalFocus.workspace.workspaceMonitorInfo.monitorAppKitNsScreenScreensId
        guard let screen = NSScreen.screens.getOrNil(atIndex: id - 1) ?? NSScreen.screens.first else { return }
        let frame = model.position.frame(size, in: screen.visibleFrame, margin: margin)
        if frame != self.frame { setFrame(frame, display: true) }
    }
}

@MainActor
final class NoticeModel: ObservableObject {
    @Published var notice: Notice?
    @Published var position: NoticePosition = .topCenter
}

/// Fast at the start and soft at the end. Leaving is faster than entering.
@MainActor
private enum NoticeMotion {
    static let fade: AnyTransition = unsafe .opacity
    static func slide(_ position: NoticePosition) -> AnyTransition {
        fade.combined(with: .scale(scale: 0.96, anchor: position.anchor)).combined(with: .offset(position.enterOffset))
    }
    static let pop: AnyTransition = fade.combined(with: .scale(scale: 0.85))

    static let exitSeconds: TimeInterval = 0.14
    static let exit = curve(exitSeconds)
    static let change = curve(0.18)
    /// Switching workspaces happens all day, so it must feel instant
    static func enter(_ notice: Notice) -> Animation { curve(notice.isMessage ? 0.26 : 0.12) }
    private static func curve(_ duration: TimeInterval) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: duration) }
}

struct NoticeView: View {
    @ObservedObject var model: NoticeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: model.position.alignment) {
            Color.clear
            if let notice = model.notice {
                NoticeCard(notice: notice).transition(reduceMotion ? NoticeMotion.fade : NoticeMotion.slide(model.position))
            }
        }
        .padding(24) // Room for the shadow
    }
}

struct NoticeCard: View {
    let notice: Notice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let maxIcons = 8

    var body: some View {
        HStack(spacing: 12) {
            switch notice.content {
                case .workspace(let name, let apps):
                    WorkspaceBadge(name: name)
                    if apps.isEmpty {
                        Text("Empty").foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 6) {
                            ForEach(apps.prefix(maxIcons)) { app in
                                AppIconView(app: app, size: 28).transition(reduceMotion ? NoticeMotion.fade : NoticeMotion.pop)
                            }
                            if apps.count > maxIcons {
                                Text("+\(apps.count - maxIcons)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                case .message(let title, let detail, let app, let workspace):
                    if let app { AppIconView(app: app, size: 34) }
                    if app != nil && workspace != nil {
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    }
                    if let workspace { WorkspaceBadge(name: workspace) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fontWeight(.semibold)
                        if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.leading, 12)
        .padding(.trailing, notice.isMessage ? 18 : 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 1) }
        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.text)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }
}

struct WorkspaceBadge: View {
    let name: String
    var size: CGFloat = 30

    var body: some View {
        Text(name)
            .font(.system(size: size / 2, weight: .bold, design: .rounded))
            .lineLimit(1)
            .contentTransition(.numericText())
            .padding(.horizontal, size / 4)
            .frame(minWidth: size, minHeight: size)
            .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct AppIconView: View {
    let app: AppBadge
    let size: CGFloat

    var body: some View {
        Image(nsImage: AppIcons.icon(app)).resizable().interpolation(.high).frame(width: size, height: size)
    }
}
