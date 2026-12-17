@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FloatWithoutFullscreenButtonTest {
    @Test func windowWithoutFullscreenButtonIsDialogByDefault() throws {
        let dump = try loadAxDump("about_this_mac.json5")
        assertEquals(dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel).valueOrNilIfTimeout, true)
        assertEquals(dump.windowType(floatWithoutFullscreenButton: true), .dialog)
    }

    @Test func windowWithoutFullscreenButtonTilesWhenOptionIsOff() throws {
        let dump = try loadAxDump("about_this_mac.json5")
        assertEquals(
            dump.json.isDialogHeuristic(dump.appBundleId, dump.windowLevel, floatWithoutFullscreenButton: false).valueOrNilIfTimeout,
            false,
        )
        assertEquals(dump.windowType(floatWithoutFullscreenButton: false), .window)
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
