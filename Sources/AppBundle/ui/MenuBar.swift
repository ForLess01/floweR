import Common
import Foundation
import SwiftUI

@MainActor
public func menuBar(viewModel: TrayMenuModel) -> some Scene { // todo should it be converted to "SwiftUI struct"?
    MenuBarExtra {
        let shortIdentification = "\(aeroSpaceAppName) v\(aeroSpaceAppVersion) \(gitShortHash)"
        let identification      = "\(aeroSpaceAppName) v\(aeroSpaceAppVersion) \(gitHash)"
        Text(shortIdentification)
        Button("Copy to clipboard") { identification.copyToClipboard() }
            .keyboardShortcut("C", modifiers: .command)
        Divider()

        if viewModel.axPermissionStatus == .granted {
            if let token: RunSessionGuard = .isServerEnabled, viewModel.lastReloadConfigContainedWarnings {
                Button {
                    Task.startUnstructured {
                        try await runLightSession(.menuBarButton, token) {
                            let args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: []).with(\.warningsAsErrors, true)
                            _ = await reloadConfig_nonCancellable(args: args)
                        }
                    }
                } label: {
                    Label("Config contains warnings...", systemImage: "exclamationmark.triangle.fill")
                }
                Divider()
            }
            if let token: RunSessionGuard = .isServerEnabled {
                Text("Workspaces:")
                ForEach(viewModel.workspaces, id: \.name) { workspace in
                    Button {
                        Task.startUnstructured {
                            try await runLightSession(.menuBarButton, token) { _ = Workspace.get(byName: workspace.name).focusWorkspace() }
                        }
                    } label: {
                        Toggle(isOn: .constant(workspace.isFocused)) {
                            Label {
                                Text(workspace.name + workspace.suffix).font(.system(.body, design: .monospaced))
                            } icon: {
                                if !workspace.apps.isEmpty { Image(nsImage: AppIcons.strip(Array(workspace.apps.prefix(5)))) }
                            }
                            .labelStyle(.titleAndIcon)
                        }
                    }
                }
                Divider()
                if !serverArgs.isReadOnly {
                    workflowMenu(token)
                    Divider()
                }
            }
            Button(viewModel.isEnabled ? "Disable" : "Enable") {
                Task.startUnstructured {
                    try await runLightSession(.menuBarButton, .forceRun) {
                        _ = await EnableCommand(args: EnableCmdArgs(rawArgs: [], targetState: .toggle))
                            .run(.defaultEnv, .emptyStdin)
                    }
                }
            }.keyboardShortcut("E", modifiers: .command)
            getExperimentalUISettingsMenu(viewModel: viewModel)
            openConfigButton()
            reloadConfigButton(warningsAsErrors: false)
        } else {
            Button("\(aeroSpaceAppName) requires accessibility permission to move windows") {
                viewModel.axPermissionStatus = .waitingWithPrompt
            }
        }
        Button("Quit \(aeroSpaceAppName)") {
            Task.startUnstructured {
                terminationHandler?.beforeTermination()
                terminateApp()
            }
        }.keyboardShortcut("Q", modifiers: .command)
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
}

@MainActor
private func workflowMenu(_ token: RunSessionGuard) -> some View {
    let sceneNames = (try? workflow.sceneNames()) ?? []
    return Menu("Window Workflow") {
        Button("Undo Layout Change") {
            runWorkflowFromMenu(UndoLayoutCommand(args: UndoLayoutCmdArgs(rawArgs: [])), token)
        }.disabled(!workflow.canUndo)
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
