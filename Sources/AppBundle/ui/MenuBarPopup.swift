import AppKit
import Common
import SwiftUI

/// What opens when you click the menu bar item
@MainActor
struct MenuBarPopup: View {
    enum Page: String, CaseIterable {
        case workspaces = "Workspaces"
        case settings = "Settings"
    }

    @EnvironmentObject var viewModel: TrayMenuModel
    @Environment(\.dismiss) private var dismiss
    @State var page: Page = .workspaces

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if viewModel.axPermissionStatus != .granted {
                permission
            } else {
                Picker("Page", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if viewModel.lastReloadConfigContainedWarnings && viewModel.isEnabled { warnings }
                switch page {
                    case .workspaces: WorkspacesPage(close: close)
                    case .settings: SettingsPage()
                }
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
    }

    private func close() {
        let popup = NSApp.keyWindow.flatMap { $0.identifier?.rawValue == messageWindowId ? nil : $0 }
        dismiss()
        // SwiftUI doesn't document that this closes a menu bar popup, so make sure
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            if let popup, popup.isVisible, popup.isKeyWindow { popup.close() }
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(aeroSpaceAppName) needs the Accessibility permission to move windows")
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow…") {
                viewModel.axPermissionStatus = .waitingWithPrompt
                close()
            }
        }
    }

    private var warnings: some View {
        Button {
            close()
            reloadConfigFromPopup(warningsAsErrors: true)
        } label: {
            Label("The config has warnings", systemImage: "exclamationmark.triangle.fill")
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if viewModel.axPermissionStatus == .granted, let token: RunSessionGuard = .isServerEnabled, !serverArgs.isReadOnly {
                workflowMenu(token).fixedSize()
            }
            Spacer()
            if viewModel.axPermissionStatus == .granted {
                FooterButton(viewModel.isEnabled ? "Pause \(aeroSpaceAppName)" : "Resume \(aeroSpaceAppName)", viewModel.isEnabled ? "pause.fill" : "play.fill", "E") {
                    Task.startUnstructured {
                        try await runLightSession(.menuBarButton, .forceRun) {
                            _ = await EnableCommand(args: EnableCmdArgs(rawArgs: [], targetState: .toggle)).run(.defaultEnv, .emptyStdin)
                        }
                    }
                }
                FooterButton("Reload config", "arrow.clockwise", "R") { reloadConfigFromPopup(warningsAsErrors: false) }
                    .disabled(!viewModel.isEnabled)
                FooterButton("Edit config file", "doc.text", ",") {
                    close()
                    openConfig()
                }
            }
            FooterButton("Quit \(aeroSpaceAppName)", "power", "Q") {
                Task.startUnstructured {
                    terminationHandler?.beforeTermination()
                    terminateApp()
                }
            }
        }
    }
}

@MainActor
private func reloadConfigFromPopup(warningsAsErrors: Bool) {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    Task.startUnstructured {
        try await runLightSession(.menuBarButton, token) {
            _ = await reloadConfig_nonCancellable(args: ReloadConfigCmdArgs(rawArgs: []).with(\.warningsAsErrors, warningsAsErrors))
        }
    }
}

// MARK: Workspaces

@MainActor
private struct WorkspacesPage: View {
    let close: () -> Void
    @EnvironmentObject var viewModel: TrayMenuModel

    var body: some View {
        if let token: RunSessionGuard = .isServerEnabled {
            if viewModel.monitorCount > 1 && !viewModel.focusedWorkspaceName.isEmpty {
                multiScreenHeader(token)
            }
            // A workspace on the screen is listed even without windows, so you always see where you are
            let used = viewModel.workspaces.filter { !$0.apps.isEmpty || $0.isVisible }
            let empty = viewModel.workspaces.filter { $0.apps.isEmpty && !$0.isVisible }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(used, id: \.name) { workspace in
                    HStack(spacing: 4) {
                        Button { focus(workspace, token) } label: { WorkspaceRow(workspace: workspace) }
                            .buttonStyle(HighlightButtonStyle(isOn: workspace.isFocused))
                        if viewModel.monitorCount > 1 && !workspace.isSpanned {
                            Button { swapToNextMonitor(workspace, token) } label: {
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(HighlightButtonStyle())
                            .help("Move or swap workspace \(workspace.name) to next display")
                            .accessibilityLabel("Move or swap workspace \(workspace.name) to next display")
                        }
                    }
                }
            }
            if !empty.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Empty").font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(empty, id: \.name) { workspace in
                            Button { focus(workspace, token) } label: { WorkspaceBadge(name: workspace.name, size: 26) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Workspace \(workspace.name), empty")
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
        } else {
            Label("\(aeroSpaceAppName) is paused. Your windows stay where they are.", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func multiScreenHeader(_ token: RunSessionGuard) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "display.2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(viewModel.isFocusedWorkspaceSpanned ? Color.accentColor : Color.secondary)
            Text("Workspace \(viewModel.focusedWorkspaceName) on all screens")
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Toggle("Use workspace \(viewModel.focusedWorkspaceName) on all screens", isOn: Binding(
                get: { viewModel.isFocusedWorkspaceSpanned },
                set: { enabled in setSpanned(enabled, token) },
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func focus(_ workspace: WorkspaceViewModel, _ token: RunSessionGuard) {
        close()
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) { _ = Workspace.get(byName: workspace.name).focusWorkspace() }
        }
    }

    private func setSpanned(_ enabled: Bool, _ token: RunSessionGuard) {
        let workspaceName = viewModel.focusedWorkspaceName
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) {
                let workspace = Workspace.get(byName: workspaceName)
                _ = monitorTopology.setSpanned(workspace, enabled: enabled)
            }
        }
    }

    private func swapToNextMonitor(_ workspace: WorkspaceViewModel, _ token: RunSessionGuard) {
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) {
                let ws = Workspace.get(byName: workspace.name)
                if case .success(let targetMonitor) = MonitorTarget.relative(.next).resolve(ws.workspaceMonitorInfo, wrapAround: true) {
                    _ = moveOrSwapWorkspace(ws, to: targetMonitor)
                }
            }
        }
    }
}

private struct WorkspaceRow: View {
    let workspace: WorkspaceViewModel
    private let maxIcons = 4

    var body: some View {
        HStack(spacing: 8) {
            WorkspaceBadge(name: workspace.name, size: 26)
            ForEach(workspace.apps.prefix(maxIcons)) { AppIconView(app: $0, size: 20) }
            Text(title).lineLimit(1).truncationMode(.tail).foregroundStyle(workspace.apps.isEmpty ? .secondary : .primary)
            Spacer(minLength: 0)
            if workspace.floatingCount > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "macwindow.on.rectangle")
                    if workspace.floatingCount > 1 {
                        Text("\(workspace.floatingCount)").monospacedDigit()
                    }
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .help("\(workspace.floatingCount) floating \(workspace.floatingCount == 1 ? "window" : "windows")")
            }
            if workspace.isSpanned && workspace.monitorName != nil {
                HStack(spacing: 3) {
                    Image(systemName: "display.2")
                    Text("All")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tint)
                .help("Active across all connected displays")
            } else if let monitor = workspace.monitorName {
                Text(monitor).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Workspace \(workspace.name), \(title)")
        .accessibilityAddTraits(workspace.isFocused ? .isSelected : [])
    }

    private var title: String { workspace.apps.isEmpty ? "Empty" : workspace.apps.map(\.name).joined(separator: ", ") }
}

// MARK: Settings

@MainActor
private struct SettingsPage: View {
    @EnvironmentObject var viewModel: TrayMenuModel
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Menu bar") {
                Picker("Menu bar", selection: $viewModel.menuBarSettings.displayStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            toggle("Notice when switching workspaces", "show-workspace-notice", \.showWorkspaceNotice)
            toggle("Indicator for hidden floating windows", "show-floating-windows-indicator", \.showFloatingWindowsIndicator)
            row("Notice position") {
                NoticePositionPicker(selection: viewModel.popupSettings.noticePosition) { save("notice-position", .string($0.rawValue)) }
            }
            toggle("Open windows elsewhere when a workspace is full", "avoid-crowded-workspaces", \.avoidCrowdedWorkspaces)
            toggle("Open at login", "start-at-login", \.startAtLogin)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 6)
        // Saved changes only take effect when RSpace runs
        .disabled(!viewModel.isEnabled)
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            control()
        }
    }

    private func toggle(_ title: String, _ key: String, _ path: KeyPath<PopupSettings, Bool>) -> some View {
        row(title) {
            Toggle(title, isOn: Binding(get: { viewModel.popupSettings[keyPath: path] }, set: { save(key, .bool($0)) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func save(_ key: String, _ value: ConfigOptionValue) {
        switch editableConfigUrl().flatMap({ saveConfigOption(key, to: value, file: $0) }) {
            case .success:
                error = nil
                reloadConfigFromPopup(warningsAsErrors: false)
            case .failure(let message): error = message
        }
    }

    private func editableConfigUrl() -> ResOrStr<URL> {
        switch findCustomConfigUrl() {
            case .file(let url): return .success(url)
            case .ambiguousConfigError: return .failure("There are several config files. Keep only one to change settings here")
            case .noCustomConfigExists:
                let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: configDotfileName)
                do {
                    try FileManager.default.copyItem(at: defaultConfigUrl, to: url)
                    return .success(url)
                } catch {
                    return .failure("Can't create the config: \(error.localizedDescription)")
                }
        }
    }
}

/// A small screen with a spot for each position
private struct NoticePositionPicker: View {
    let selection: NoticePosition
    let onSelect: (NoticePosition) -> Void

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach([-1, 0, 1] as [CGFloat], id: \.self) { vertical in
                GridRow {
                    ForEach(NoticePosition.allCases.filter { $0.vertical == vertical }, id: \.self) { position in
                        Button { onSelect(position) } label: {
                            Capsule()
                                .fill(position == selection ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.2)))
                                .frame(width: 18, height: 7)
                                .frame(width: 34, height: 21)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(position.title)
                        .accessibilityLabel(position.title)
                        .accessibilityAddTraits(position == selection ? .isSelected : [])
                    }
                }
            }
        }
        .padding(3)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.15), lineWidth: 1) }
    }
}

// MARK: Controls

private struct HighlightButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View { Content(configuration: configuration, isOn: isOn) }

    private struct Content: View {
        let configuration: Configuration
        let isOn: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .background(.primary.opacity(opacity), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovered = $0 }
        }

        private var opacity: Double {
            switch true {
                case !isEnabled: 0
                case configuration.isPressed: 0.2
                case isOn: 0.14
                case isHovered: 0.08
                default: 0
            }
        }
    }
}

private struct FooterButton: View {
    let title: String
    let image: String
    let key: KeyEquivalent
    let action: () -> Void

    init(_ title: String, _ image: String, _ key: KeyEquivalent, action: @escaping () -> Void) {
        self.title = title
        self.image = image
        self.key = key
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(systemName: image).frame(width: 18, height: 18) }
            .buttonStyle(HighlightButtonStyle())
            .keyboardShortcut(key, modifiers: .command)
            .help("\(title) (⌘\(String(key.character)))")
            .accessibilityLabel(title)
    }
}
