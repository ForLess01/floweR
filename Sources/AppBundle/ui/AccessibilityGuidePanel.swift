import AppKit
import Common
import SwiftUI

/// Floating macOS-native guided setup panel for Accessibility permission.
/// Stays visible alongside System Settings so the user never loses instructions when System Settings activates.
@MainActor
final class AccessibilityGuideController {
    static let shared = AccessibilityGuideController()

    private var panel: NSPanel?

    private init() {}

    func show() {
        guard !isUnitTest, TrayMenuModel.shared.axPermissionStatus != .granted else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        positionBesideSystemSettings(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func makePanel(displayAppName: String = flowerAppName) -> NSPanel {
        let panel = AccessibilityGuidePanel()
        let guide = AccessibilityGuideView(
            displayAppName: displayAppName,
            onDismiss: { [weak self] in self?.hide() },
            onResize: { [weak panel] height in
                // After the current layout pass. Resizing in the middle of it starts another pass inside of it.
                Task.startUnstructured { @MainActor in panel?.setHeight(height) }
            },
        )
        .environmentObject(TrayMenuModel.shared)
        let measured = NSHostingController(rootView: guide).sizeThatFits(in: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
        let size = NSSize(width: 360, height: ceil(measured.height))

        // Never let SwiftUI resize the window. When the content changes quickly, its animated resize lays out the window
        // again from inside of a layout pass, until the stack overflows. See NoticePanel too.
        let hostingView = NSHostingView(rootView: guide.frame(maxHeight: .infinity, alignment: .top))
        hostingView.sizingOptions = []
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        panel.setContentSize(size)
        panel.contentView = container
        return panel
    }

    private func positionBesideSystemSettings(_ panel: NSPanel) {
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        let margin: CGFloat = 28
        let x = screenFrame.maxX - size.width - margin
        let y = min(
            max(screenFrame.minY + margin, screenFrame.midY - size.height / 2 + 40),
            screenFrame.maxY - size.height - margin,
        )
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private final class AccessibilityGuidePanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 380),
            styleMask: [.nonactivatingPanel, .borderless, .utilityWindow],
            backing: .buffered,
            defer: false,
        )
        level = .floating
        // Note: .canJoinAllSpaces and .moveToActiveSpace are mutually exclusive in AppKit and raise NSInvalidArgumentException if combined.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Keeps the top edge in place
    func setHeight(_ height: CGFloat) {
        let height = ceil(height)
        if height <= 0 || height == frame.height { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
    }
}

private struct AccessibilityGuideView: View {
    @EnvironmentObject var viewModel: TrayMenuModel
    let displayAppName: String
    let onDismiss: () -> Void
    let onResize: (CGFloat) -> Void

    @State private var actionError: String?
    @State private var isResetting = false
    @State private var showTroubleshooting = false

    private var isGranted: Bool { viewModel.axPermissionStatus == .granted }
    private var settingsOpened: Bool { viewModel.axPermissionStatus == .settingsOpened }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if isGranted {
                grantedView
            } else {
                stepsView
                primaryAction
                troubleshootingSection
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { onResize(geometry.size.height) }
                    .onChangeCompat(of: geometry.size.height) { onResize($0) }
            }
        }
        .onChangeCompat(of: viewModel.axPermissionStatus) { status in
            if status == .granted {
                Task.startUnstructured { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1600))
                    if TrayMenuModel.shared.axPermissionStatus == .granted {
                        onDismiss()
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                appIcon
                    .frame(width: 44, height: 44)
                Image(systemName: isGranted ? "checkmark.circle.fill" : "lock.shield.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(isGranted ? Color.green : Color.accentColor, in: Circle())
                    .overlay { Circle().strokeBorder(.background, lineWidth: 1.5) }
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(isGranted ? "\(displayAppName) is Ready" : "Set up \(displayAppName)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(isGranted
                    ? "Accessibility permission is enabled."
                    : "Follow these quick steps. This guide stays visible next to System Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Hide guide")
            .accessibilityLabel("Hide guide")
        }
    }

    private var stepsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            GuideStepCard(
                number: 1,
                title: "Open Accessibility Settings",
                detail: "Jumps directly to Privacy & Security → Accessibility.",
                state: settingsOpened ? .completed : .active,
            )

            GuideStepCard(
                number: 2,
                title: "Turn on \(displayAppName)",
                detail: "Find \(displayAppName) in the list and switch the toggle on.",
                state: settingsOpened ? .active : .upcoming,
            ) {
                SystemSettingsTogglePreview(appName: displayAppName)
            }

            GuideStepCard(
                number: 3,
                title: "Automatic activation",
                detail: "\(displayAppName) detects permission immediately — no restart needed.",
                state: .upcoming,
            )
        }
    }

    private var primaryAction: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                switch requestAccessibilityPermissionAndOpenSettings() {
                    case .granted:
                        actionError = nil
                    case .openedSettings:
                        actionError = nil
                    case .failedToOpenSettings:
                        actionError = "Couldn't open System Settings. Open Privacy & Security → Accessibility manually."
                }
            } label: {
                HStack(spacing: 6) {
                    Text(settingsOpened ? "Open Accessibility Settings Again" : "Open Accessibility Settings")
                    Image(systemName: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(GuidePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)

            if let actionError {
                Label(actionError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var troubleshootingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showTroubleshooting.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showTroubleshooting ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Toggle already enabled or \(displayAppName) not listed?")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if showTroubleshooting {
                VStack(alignment: .leading, spacing: 8) {
                    Text("After an update, macOS can keep a stale permission entry. Resetting registers this version cleanly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        guard !isResetting else { return }
                        isResetting = true
                        Task.startUnstructured { @MainActor in
                            let result = await resetAccessibilityAndOpenSettings()
                            isResetting = false
                            if result == .failedToOpenSettings {
                                actionError = "Couldn't open System Settings. Open Privacy & Security → Accessibility manually."
                            } else {
                                actionError = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isResetting {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            Text("Reset Entry & Re-open Settings")
                        }
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isResetting)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var grantedView: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 28))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility Granted")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(displayAppName) is now managing your workspaces.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.green.opacity(0.25), lineWidth: 1)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if isGranted {
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                ProgressView()
                    .controlSize(.mini)
                Text(settingsOpened ? "Waiting for toggle in System Settings…" : "Waiting for Accessibility permission…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Quit") {
                    Task.startUnstructured {
                        terminationHandler?.beforeTermination()
                        terminateApp()
                    }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = NSApp?.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
        }
    }
}

private enum GuideStepState {
    case upcoming
    case active
    case completed
}

private struct GuideStepCard<Extra: View>: View {
    let number: Int
    let title: String
    let detail: String
    let state: GuideStepState
    @ViewBuilder let extra: () -> Extra

    init(
        number: Int,
        title: String,
        detail: String,
        state: GuideStepState,
        @ViewBuilder extra: @escaping () -> Extra = { EmptyView() },
    ) {
        self.number = number
        self.title = title
        self.detail = detail
        self.state = state
        self.extra = extra
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            stepBadge
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(state == .upcoming ? .secondary : .primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                extra()
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(backgroundStyle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderStyle, lineWidth: 1)
        }
    }

    private var backgroundStyle: Color {
        switch state {
            case .active: Color.accentColor.opacity(0.09)
            case .completed: Color.green.opacity(0.06)
            case .upcoming: Color.primary.opacity(0.04)
        }
    }

    private var borderStyle: Color {
        switch state {
            case .active: Color.accentColor.opacity(0.32)
            case .completed: Color.green.opacity(0.24)
            case .upcoming: Color.primary.opacity(0.07)
        }
    }

    @ViewBuilder
    private var stepBadge: some View {
        switch state {
            case .completed:
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Color.green, in: Circle())
            case .active:
                Text("\(number)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Color.accentColor, in: Circle())
            case .upcoming:
                Text("\(number)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(.primary.opacity(0.10), in: Circle())
        }
    }
}

/// Miniature visual cue showing the exact macOS Accessibility row the user should toggle on.
private struct SystemSettingsTogglePreview: View {
    let appName: String

    var body: some View {
        HStack(spacing: 8) {
            if let icon = NSApp?.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 20, height: 20)
            }
            Text(appName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 30, height: 17)
                Circle()
                    .fill(.white)
                    .frame(width: 13, height: 13)
                    .padding(2)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.primary.opacity(0.10), lineWidth: 1)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example row in System Settings showing \(appName) switched on")
    }
}

private struct GuidePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.white.opacity(isHovered && !configuration.isPressed ? 0.10 : 0))
                        }
                        .opacity(configuration.isPressed ? 0.85 : 1)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                }
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { isHovered = $0 }
        }
    }
}
