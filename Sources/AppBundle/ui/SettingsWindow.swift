import AppKit
import Common
import SwiftUI

public let settingsWindowId = "\(flowerAppName).settings"

/// Manages the native macOS Settings window reliably from the menu bar app.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    private init() {}

    func show() {
        guard !isUnitTest else { return }
        let window: NSWindow
        if let existing = self.window {
            window = existing
        } else {
            let created = makeWindow()
            centerOnActiveScreen(created)
            self.window = created
            window = created
        }
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func makeWindow(displayAppName: String = flowerAppName, displayVersion: String = flowerAppVersion) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false,
        )
        window.identifier = NSUserInterfaceItemIdentifier(settingsWindowId)
        window.title = "\(displayAppName) Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 680, height: 480)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentView = NSHostingView(
            rootView: SettingsWindowView(
                displayAppName: displayAppName,
                displayVersion: displayVersion,
            ).environmentObject(TrayMenuModel.shared),
        )
        return window
    }

    private func centerOnActiveScreen(_ window: NSWindow) {
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = window.frame.size
        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.midY - size.height / 2,
        )
        window.setFrameOrigin(origin)
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case layout = "Layout"
    case gaps = "Gaps"
    case notices = "Notices"
    case apps = "Apps & Shortcuts"
    case permissions = "Permissions"

    var id: String { rawValue }

    var icon: String {
        switch self {
            case .general: "gearshape"
            case .layout: "macwindow.on.rectangle"
            case .gaps: "arrow.up.left.and.arrow.down.right"
            case .notices: "bell.badge"
            case .apps: "app.badge"
            case .permissions: "lock.shield"
        }
    }
}

@MainActor
private struct SettingsWindowView: View {
    let displayAppName: String
    let displayVersion: String
    @EnvironmentObject var viewModel: TrayMenuModel
    @ObservedObject private var updater = AppUpdater.shared
    @State private var section: SettingsSection = .general
    @State private var saveError: String?
    @State private var newAppEntry: String = ""

    private var settings: AppSettingsSnapshot { viewModel.appSettings }
    private var controlsDisabled: Bool { !viewModel.isEnabled || viewModel.axPermissionStatus != .granted }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                detailHeader
                Divider()
                ScrollView {
                    Form {
                        if let saveError {
                            Section {
                                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                            }
                        }
                        if viewModel.axPermissionStatus != .granted && section != .permissions {
                            Section {
                                HStack(spacing: 10) {
                                    Image(systemName: "lock.shield.fill")
                                        .foregroundStyle(.orange)
                                    Text("Grant Accessibility permission to apply live window settings.")
                                        .font(.caption)
                                    Spacer()
                                    Button("Setup Guide") {
                                        AccessibilityGuideController.shared.show()
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                        sectionContent
                    }
                    .formStyle(.grouped)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 480)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 5) {
                FlowerFullLogoView()
                    .frame(height: 76)
                Text("v\(displayVersion)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 38)
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 3) {
                ForEach(SettingsSection.allCases) { item in
                    SidebarSectionRow(
                        title: item.rawValue,
                        icon: item.icon,
                        isSelected: section == item,
                    ) {
                        section = item
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)
        }
        .frame(width: 204)
        .frame(maxHeight: .infinity)
        .background(.primary.opacity(0.03))
    }

    private var detailHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: section.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(section.rawValue)
                .font(.headline)
            Spacer()
            Button {
                reloadConfigFromPopup(warningsAsErrors: false)
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(controlsDisabled)
            .help("Reload configuration from file (⌘R)")

            Button {
                openConfig()
            } label: {
                Label("Edit Config File", systemImage: "doc.text")
            }
            .controlSize(.small)
            .help("Open \(configDotfileName) in your text editor")
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
            case .general: generalSection
            case .layout: layoutSection
            case .gaps: gapsSection
            case .notices: noticesSection
            case .apps: appsSection
            case .permissions: permissionsSection
        }
    }

    // MARK: General

    @ViewBuilder
    private var generalSection: some View {
        Section("Startup & Config") {
            Toggle("Open \(displayAppName) at login", isOn: boolBinding("start-at-login", \.startAtLogin))
            Toggle("Auto-reload config when saved", isOn: boolBinding("auto-reload-config", \.autoReloadConfig))
        }
        .disabled(controlsDisabled)

        Section("Updates") { UpdateSettings(updater: updater) }

        Section("Menu Bar & Input") {
            Picker("Menu bar display", selection: $viewModel.menuBarSettings.displayStyle) {
                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Focus follows mouse", isOn: boolBinding("focus-follows-mouse.enabled", \.focusFollowsMouse))
            Toggle("Automatically unhide macOS hidden apps", isOn: boolBinding("automatically-unhide-macos-hidden-apps", \.automaticallyUnhideMacosHiddenApps))
            Picker("Keyboard layout preset", selection: presetBinding) {
                Text("QWERTY").tag(KeyMapping.Preset.qwerty)
                Text("Dvorak").tag(KeyMapping.Preset.dvorak)
                Text("Colemak").tag(KeyMapping.Preset.colemak)
            }
            .disabled(controlsDisabled)
        }

        Section("Configuration File") {
            LabeledContent("Active file") {
                Text(displayConfigPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack {
                Text("All changes here update your TOML file directly while preserving comments and custom rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open in Editor") { openConfig() }
                    .controlSize(.small)
            }
        }
    }

    // MARK: Layout

    @ViewBuilder
    private var layoutSection: some View {
        Section("Default Workspace Layout") {
            Picker("Container layout", selection: layoutBinding) {
                Text("Tiles").tag(Layout.tiles)
                Text("Accordion").tag(Layout.accordion)
            }
            Picker("Container orientation", selection: orientationBinding) {
                Text("Auto").tag(DefaultContainerOrientation.auto)
                Text("Horizontal").tag(DefaultContainerOrientation.horizontal)
                Text("Vertical").tag(DefaultContainerOrientation.vertical)
            }
            Stepper(value: intBinding("accordion-padding", \.accordionPadding, range: 0 ... 200), in: 0 ... 200, step: 5) {
                LabeledContent("Accordion padding") {
                    Text("\(settings.accordionPadding) px")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(controlsDisabled)

        Section("Window Behavior") {
            Toggle("Avoid crowded workspaces", isOn: boolBinding("avoid-crowded-workspaces", \.avoidCrowdedWorkspaces))
            Toggle("Auto-float utility windows without fullscreen button", isOn: boolBinding("float-windows-without-fullscreen-button", \.floatWindowsWithoutFullscreenButton))
        }
        .disabled(controlsDisabled)

        Section("Container Normalization") {
            Toggle("Flatten nested containers", isOn: boolBinding("enable-normalization-flatten-containers", \.enableNormalizationFlattenContainers))
            Toggle("Use opposite orientation for nested containers", isOn: boolBinding("enable-normalization-opposite-orientation-for-nested-containers", \.enableNormalizationOppositeOrientation))
        }
        .disabled(controlsDisabled)
    }

    // MARK: Gaps

    @ViewBuilder
    private var gapsSection: some View {
        Section("Inner Gaps (Between Windows)") {
            gapRow("Horizontal", key: "gaps.inner.horizontal", value: settings.gapInnerHorizontal)
            gapRow("Vertical", key: "gaps.inner.vertical", value: settings.gapInnerVertical)
        }
        .disabled(controlsDisabled)

        Section("Outer Gaps (Screen Edges)") {
            gapRow("Top", key: "gaps.outer.top", value: settings.gapOuterTop)
            gapRow("Bottom", key: "gaps.outer.bottom", value: settings.gapOuterBottom)
            gapRow("Left", key: "gaps.outer.left", value: settings.gapOuterLeft)
            gapRow("Right", key: "gaps.outer.right", value: settings.gapOuterRight)
        }
        .disabled(controlsDisabled)
    }

    @ViewBuilder
    private func gapRow(_ title: String, key: String, value: GapValueSnapshot) -> some View {
        switch value {
            case .constant(let current):
                Stepper(
                    value: Binding(
                        get: { current },
                        set: { save(key, .int(max(0, min(120, $0)))) },
                    ),
                    in: 0 ... 120,
                    step: 2,
                ) {
                    LabeledContent(title) {
                        Text("\(current) px")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            case .perMonitor(let defaultValue):
                LabeledContent(title) {
                    HStack(spacing: 8) {
                        Text("Per-monitor rule (default \(defaultValue) px)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Edit TOML") { openConfig() }
                            .controlSize(.mini)
                    }
                }
        }
    }

    // MARK: Notices

    @ViewBuilder
    private var noticesSection: some View {
        Section("Workspace Switch Notice") {
            Toggle("Show notice when switching workspaces", isOn: boolBinding("show-workspace-notice", \.showWorkspaceNotice))
            LabeledContent("Notice position") {
                NoticePositionPicker(selection: settings.noticePosition) {
                    save("notice-position", .string($0.rawValue))
                }
            }
            .disabled(!settings.showWorkspaceNotice)
        }
        .disabled(controlsDisabled)

        Section("Hidden Floating Windows Indicator") {
            Toggle("Show indicator for hidden floating windows", isOn: boolBinding("show-floating-windows-indicator", \.showFloatingWindowsIndicator))
            Picker("Indicator layout", selection: indicatorOrientationBinding) {
                ForEach(FloatingIndicatorOrientation.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!settings.showFloatingWindowsIndicator)
        }
        .disabled(controlsDisabled)
    }

    // MARK: Apps & Shortcuts

    @ViewBuilder
    private var appsSection: some View {
        Section {
            if settings.summonOnActivateApps.isEmpty {
                Text("No apps configured yet. Added apps will move to your current workspace whenever you click them in the Dock or switch via ⌘Tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(settings.summonOnActivateApps, id: \.self) { entry in
                    HStack(spacing: 10) {
                        appEntryIcon(entry)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appDisplayName(entry))
                                .font(.body)
                            if appDisplayName(entry) != entry {
                                Text(entry)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            removeSummonApp(entry)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(entry)")
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("App name or bundle ID (e.g. com.apple.finder)", text: $newAppEntry)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addSummonApp(newAppEntry) }
                Button("Add") { addSummonApp(newAppEntry) }
                    .disabled(newAppEntry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Menu("Running Apps") {
                    let running = runningAppCandidates
                    if running.isEmpty {
                        Text("No additional running apps")
                    } else {
                        ForEach(running, id: \.identifier) { app in
                            Button(app.title) { addSummonApp(app.identifier) }
                        }
                    }
                }
                .fixedSize()
            }
        } header: {
            Text("Summon on Dock / ⌘Tab Activation")
        }
        .disabled(controlsDisabled)

        Section("Scratchpad Peek Shortcuts") {
            if settings.scratchpadShortcuts.isEmpty {
                Text("No scratchpad shortcuts configured. Bind `scratchpad <app>` in your config file to peek apps ephemerally.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(settings.scratchpadShortcuts) { shortcut in
                    HStack {
                        Text(shortcut.keyNotation)
                            .font(.caption.monospaced().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text(shortcut.appQuery)
                        Spacer()
                        if shortcut.mode != mainModeId {
                            Text(shortcut.mode)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Text("Keyboard shortcuts and custom window rules live in your TOML config.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Edit Shortcuts in TOML") { openConfig() }
                    .controlSize(.small)
            }
        }
    }

    // MARK: Permissions

    @ViewBuilder
    private var permissionsSection: some View {
        Section("Accessibility Permission") {
            HStack(spacing: 12) {
                Image(systemName: viewModel.axPermissionStatus == .granted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(viewModel.axPermissionStatus == .granted ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.axPermissionStatus == .granted ? "Accessibility Enabled" : "Accessibility Required")
                        .font(.headline)
                    Text(viewModel.axPermissionStatus == .granted
                        ? "\(displayAppName) has permission to arrange and focus windows."
                        : "\(displayAppName) needs Accessibility permission in System Settings to manage windows.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 4)

            if viewModel.axPermissionStatus != .granted {
                HStack(spacing: 8) {
                    Button("Open Accessibility Settings") {
                        _ = requestAccessibilityPermissionAndOpenSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Show Guided Setup") {
                        AccessibilityGuideController.shared.show()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    // MARK: Bindings & Persistence

    private var displayConfigPath: String {
        let raw = viewModel.configPath.isEmpty ? configUrl.path : viewModel.configPath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return raw.hasPrefix(home) ? "~" + raw.dropFirst(home.count) : raw
    }

    private func boolBinding(_ key: String, _ path: KeyPath<AppSettingsSnapshot, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: path] },
            set: { save(key, .bool($0)) },
        )
    }

    private func intBinding(_ key: String, _ path: KeyPath<AppSettingsSnapshot, Int>, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { settings[keyPath: path] },
            set: { save(key, .int(min(max($0, range.lowerBound), range.upperBound))) },
        )
    }

    private var presetBinding: Binding<KeyMapping.Preset> {
        Binding(
            get: { settings.keyMappingPreset },
            set: { save("key-mapping.preset", .string($0.rawValue)) },
        )
    }

    private var layoutBinding: Binding<Layout> {
        Binding(
            get: { settings.defaultRootContainerLayout },
            set: { save("default-root-container-layout", .string($0.rawValue)) },
        )
    }

    private var orientationBinding: Binding<DefaultContainerOrientation> {
        Binding(
            get: { settings.defaultRootContainerOrientation },
            set: { save("default-root-container-orientation", .string($0.rawValue)) },
        )
    }

    private var indicatorOrientationBinding: Binding<FloatingIndicatorOrientation> {
        Binding(
            get: { settings.floatingWindowsIndicatorOrientation },
            set: { save("floating-windows-indicator-orientation", .string($0.rawValue)) },
        )
    }

    private func addSummonApp(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var apps = settings.summonOnActivateApps
        if !apps.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            apps.append(trimmed)
            save("summon-on-activate-apps", .stringArray(apps))
        }
        newAppEntry = ""
    }

    private func removeSummonApp(_ entry: String) {
        let updated = settings.summonOnActivateApps.filter { $0 != entry }
        save("summon-on-activate-apps", .stringArray(updated))
    }

    private func save(_ key: String, _ value: ConfigOptionValue) {
        switch editableConfigUrl().flatMap({ saveConfigOption(key, to: value, file: $0) }) {
            case .success:
                saveError = nil
                reloadConfigFromPopup(warningsAsErrors: false)
            case .failure(let message):
                saveError = message
        }
    }

    private var runningAppCandidates: [(identifier: String, title: String)] {
        let existing = Set(settings.summonOnActivateApps.map { $0.lowercased() })
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (identifier: String, title: String)? in
                guard let id = app.bundleIdentifier ?? app.localizedName,
                      let title = app.localizedName ?? app.bundleIdentifier
                else { return nil }
                if id == flowerAppId || existing.contains(id.lowercased()) || existing.contains(title.lowercased()) {
                    return nil
                }
                return (id, title)
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    @ViewBuilder
    private func appEntryIcon(_ entry: String) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry)
        let image = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? AppIcons.icon(AppBadge(bundleId: entry, name: entry))
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: 20, height: 20)
    }

    private func appDisplayName(_ entry: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry) {
            return FileManager.default.displayName(atPath: url.path)
        }
        return entry
    }
}

private struct SidebarSectionRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? .white : .secondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var background: Color {
        if isSelected {
            Color.accentColor
        } else if isHovered {
            Color.primary.opacity(0.07)
        } else {
            Color.clear
        }
    }
}

private struct FlowerFullLogoView: View {
    var body: some View {
        if Bundle.main.image(forResource: NSImage.Name("FlowerLogo")) != nil {
            Image("FlowerLogo")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .accessibilityLabel(flowerAppName)
        } else if let image = NSImage(named: NSImage.Name("FlowerLogo")) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .accessibilityLabel(flowerAppName)
        } else {
            VStack(spacing: 4) {
                if let icon = NSApp?.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 44, height: 44)
                }
                Text(flowerAppName)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }
        }
    }
}
