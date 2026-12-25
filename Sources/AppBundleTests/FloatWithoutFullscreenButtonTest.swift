@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FloatWithoutFullscreenButtonTest {
    @Test func windowWithoutFullscreenButtonIsDialogByDefault() throws {
        let dump = try loadAxDump("intellij_rebase_dialog.json5")
        assertEquals(dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel).valueOrNilIfTimeout, true)
        assertEquals(dump.windowType(floatWithoutFullscreenButton: true), .dialog)
    }

    @Test func resizableWindowWithoutFullscreenButtonTilesWhenOptionIsOff() throws {
        let dump = try loadAxDump("intellij_rebase_dialog.json5")
        assertEquals(
            dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel, floatWithoutFullscreenButton: false).valueOrNilIfTimeout,
            false,
        )
        assertEquals(dump.windowType(floatWithoutFullscreenButton: false), .window)
    }

    @Test func fixedSizeWindowStillFloatsWhenOptionIsOff() throws {
        // AXSize is not writable (non-resizable fixed-size windows)
        for name in ["about_this_mac.json5", "raycast_settings.json5"] {
            let dump = try loadAxDump(name)
            assertEquals(
                dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel, floatWithoutFullscreenButton: false).valueOrNilIfTimeout,
                true,
                additionalMsg: "\(name) should still float because AXSize is not writable",
            )
            assertEquals(dump.windowType(floatWithoutFullscreenButton: false), .dialog)
        }
    }

    @Test func modalDialogStillFloatsWhenOptionIsOff() throws {
        let dump = try loadAxDump("xcode_installing_system_components.json5")
        assertEquals(
            dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel, floatWithoutFullscreenButton: false).valueOrNilIfTimeout,
            true,
        )
    }

    @Test func realDialogStaysFloatingWhenOptionIsOff() throws {
        // macOS native file picker reports kAXDialogSubrole
        let dump = try loadAxDump("intellij_native_open_window.json5")
        assertEquals(
            dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel, floatWithoutFullscreenButton: false).valueOrNilIfTimeout,
            true,
        )
    }

    @Test func parseOption() {
        assertEquals(config.floatWindowsWithoutFullscreenButton, true)
        let result = parseConfig("float-windows-without-fullscreen-button = false")
        assertEquals(result.errors, [])
        assertEquals(result.config.floatWindowsWithoutFullscreenButton, false)
    }
}

private struct AxDump {
    let json: [String: Json]
    let app: [String: Json]
    let appBundleId: KnownBundleId?
    let windowLevel: MacOsWindowLevel?
    let activationPolicy: NSApplication.ActivationPolicy

    func windowType(floatWithoutFullscreenButton: Bool) -> AxUiElementWindowType? {
        json.getWindowType(
            axApp: app,
            appBundleId,
            activationPolicy,
            windowLevel,
            floatWithoutFullscreenButton: floatWithoutFullscreenButton,
        ).valueOrNilIfTimeout
    }
}

private func loadAxDump(_ name: String) throws -> AxDump {
    let file = projectRoot.appending(path: "axDumps/\(name)")
    let rawJson = try JSONSerialization.jsonObject(with: Data(contentsOf: file), options: [.json5Allowed]) as! [String: Any]
    let json = Json.newOrDieRecursive(rawJson).asDictOrDie
    return AxDump(
        json: json,
        app: json["Aero.AXApp"]!.asDictOrDie,
        appBundleId: (rawJson["Aero.App.appBundleId"] as? String).flatMap { KnownBundleId(rawValue: $0) },
        windowLevel: json["Aero.windowLevel"].map { MacOsWindowLevel.fromJson($0) ?? dieT() },
        activationPolicy: .from(string: rawJson["Aero.App.nsApp.activationPolicy"] as! String),
    )
}
