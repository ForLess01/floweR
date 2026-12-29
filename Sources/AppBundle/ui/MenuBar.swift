import Common
import Foundation
import SwiftUI

@MainActor
public func menuBar(viewModel: TrayMenuModel) -> some Scene { // todo should it be converted to "SwiftUI struct"?
    MenuBarExtra {
        MenuBarPopup().environmentObject(viewModel)
    } label: {
        switch (viewModel.axPermissionStatus, viewModel.isEnabled) {
            case (.granted, true):
                MenuBarLabel().environmentObject(viewModel)
            case (.granted, false):
                Image(systemName: "pause.circle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            case (_, _):
                Image(systemName: "exclamationmark.triangle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
        }
    }
    .menuBarExtraStyle(.window)
}

@MainActor
func workflowMenu(_ token: RunSessionGuard) -> some View {
    let sceneNames = (try? workflow.sceneNames()) ?? []
    return Menu("Layout") {
        Button("Undo Layout Change") {
            runWorkflowFromMenu(UndoLayoutCommand(args: UndoLayoutCmdArgs(rawArgs: [])), token)
        }.disabled(!workflow.canUndo)
        Button("Bring Floating Window to Front") {
            runWorkflowFromMenu(FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])), token)
        }.disabled(!globalFocus.workspace.existingFloatingWindows.contains { $0.lifeStatus.isInhabited })
        if let focusedApp = globalFocus.windowOrNil?.app,
           let appIdentifier = focusedApp.rawAppBundleId ?? focusedApp.name
        {
            let appName = focusedApp.name ?? appIdentifier
            let isEnabled = config.matchesSummonOnActivate(focusedApp)
            Button(isEnabled ? "Stop Bringing \(appName) Here on Dock Click" : "Bring \(appName) Here on Dock Click") {
                toggleSummonOnActivate(app: focusedApp, identifier: appIdentifier, token: token)
            }
        }
        Menu("Work Scenes") {
            Button("Save Current Layout") {
                let names = Set(sceneNames)
                let number = (1...).first { !names.contains("Scene \($0)") } ?? 1
                runWorkflowFromMenu(SceneCommand(args: SceneCmdArgs(rawArgs: [])
                        .with(\.action, .initialized(.save))
                        .with(\.name, "Scene \(number)")), token)
            }
            if sceneNames.isEmpty {
                Text("No saved scenes")
            } else {
                Divider()
            }
            ForEach(sceneNames, id: \.self) { name in
                Button(name) {
                    runWorkflowFromMenu(SceneCommand(args: SceneCmdArgs(rawArgs: [])
                            .with(\.action, .initialized(.apply))
                            .with(\.name, name)), token)
                }
            }
        }
        Menu("Quick Drawer") {
            Button("Use Focused Floating Window") {
                runWorkflowFromMenu(DrawerCommand(args: DrawerCmdArgs(rawArgs: []).with(\.action, .initialized(.set))), token)
            }.disabled(globalFocus.windowOrNil?.isFloating != true || globalFocus.windowOrNil?.isFullscreen == true)
            Button("Show or Hide Drawer Window") {
                runWorkflowFromMenu(DrawerCommand(args: DrawerCmdArgs(rawArgs: []).with(\.action, .initialized(.toggle))), token)
            }.disabled(!workflow.hasDrawer)
            Button("Clear Drawer") {
                runWorkflowFromMenu(DrawerCommand(args: DrawerCmdArgs(rawArgs: []).with(\.action, .initialized(.clear))), token)
            }.disabled(!workflow.hasDrawer)
        }
        Menu("Learned Placement") {
            let placements = placementLearner.learnedPlacements
            if placements.isEmpty {
                Text("Nothing learned yet")
            }
            ForEach(placements.reversed(), id: \.app) { placement in
                Button {
                    runWorkflowFromMenu(PlacementCommand(args: PlacementCmdArgs(rawArgs: [])
                            .with(\.action, .initialized(.forget))
                            .with(\.app, placement.app)), token)
                } label: {
                    Label {
                        Text("Forget \(placement.appName) on Workspace \(placement.workspace)")
                    } icon: {
                        Image(nsImage: AppIcons.strip([placement.badge]))
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }
}

@MainActor
private func toggleSummonOnActivate(app: any AbstractApp, identifier: String, token: RunSessionGuard) {
    var apps = config.summonOnActivateApps
    if config.matchesSummonOnActivate(app) {
        apps.removeAll { entry in
            (app.rawAppBundleId?.caseInsensitiveCompare(entry) == .orderedSame) ||
                (app.name?.caseInsensitiveCompare(entry) == .orderedSame)
        }
    } else {
        apps.append(identifier)
    }
    switch editableConfigUrl().flatMap({ saveConfigOption("summon-on-activate-apps", to: .stringArray(apps), file: $0) }) {
        case .success:
            Task.startUnstructured {
                try await runLightSession(.menuBarButton, token) {
                    _ = await reloadConfig_nonCancellable(args: ReloadConfigCmdArgs(rawArgs: []))
                }
            }
        case .failure(let message):
            MessageModel.shared.message = Message(
                type: .workflow,
                description: "Summon on Activate",
                body: message,
                containsWarnings: false,
            )
    }
}

@MainActor
private func runWorkflowFromMenu(_ command: any Command, _ token: RunSessionGuard) {
    Task.startUnstructured {
        try await runLightSession(.menuBarButton, token) {
            let result = await command.run(.defaultEnv, .emptyStdin)
            if !result.stderr.isEmpty {
                MessageModel.shared.message = Message(
                    type: .workflow,
                    description: "Window Workflow",
                    body: result.stderr.joined(separator: "\n"),
                    containsWarnings: false,
                )
            }
        }
    }
}

@MainActor @ViewBuilder
func openConfigButton(showShortcutGroup: Bool = false) -> some View {
    let editor = getTextEditorToOpenConfig()
    let button = Button("Open config in '\(editor.lastPathComponent)'") {
        openConfig()
    }.keyboardShortcut(",", modifiers: .command)
    switch showShortcutGroup {
        case true: shortcutGroup(label: Text("⌘ ,"), content: button)
        case false: button
    }
}

@MainActor @ViewBuilder
func reloadConfigButton(showShortcutGroup: Bool = false, warningsAsErrors: Bool) -> some View {
    if let token: RunSessionGuard = .isServerEnabled {
        let button = Button("Reload config") {
            Task.startUnstructured {
                try await runLightSession(.menuBarButton, token) {
                    let args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: []).with(\.warningsAsErrors, warningsAsErrors)
                    _ = await reloadConfig_nonCancellable(args: args)
                }
            }
        }.keyboardShortcut("R", modifiers: .command)
        switch showShortcutGroup {
            case true: shortcutGroup(label: Text("⌘ R"), content: button)
            case false: button
        }
    }
}

@MainActor
func openConfig() {
    let editor = getTextEditorToOpenConfig()
    let fallbackConfig: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: configDotfileName)
    switch findCustomConfigUrl() {
        case .file(let url):
            url.open(with: editor)
        case .noCustomConfigExists:
            _ = try? FileManager.default.copyItem(atPath: defaultConfigUrl.path, toPath: fallbackConfig.path)
            fallbackConfig.open(with: editor)
        case .ambiguousConfigError:
            fallbackConfig.open(with: editor)
    }
}

func shortcutGroup(label: some View, content: some View) -> some View {
    GroupBox {
        VStack(alignment: .trailing, spacing: 6) {
            label
                .foregroundStyle(Color.secondary)
            content
        }
    }
}

func getTextEditorToOpenConfig() -> URL {
    NSWorkspace.shared.urlForApplication(toOpen: findCustomConfigUrl().urlOrNil ?? defaultConfigUrl)?
        .takeIf { $0.lastPathComponent != "Xcode.app" } // Blacklist Xcode. It is too heavy to open plain text files
        ?? URL(filePath: "/System/Applications/TextEdit.app")
}
