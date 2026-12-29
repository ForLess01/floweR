@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ConfigReloadTest {
    init() { setUpWorkspacesForTests() }

    @Test func testAutomaticReloadKeepsLastValidConfig() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "flower-\(UUID()).toml")
        defer { try? FileManager.default.removeItem(at: file) }
        let previousURL = configUrl
        let previousMode = activeMode
        defer { activeMode = previousMode }
        activeMode = mainModeId
        let toml = """
            config-version = 2
            [mode.other.binding]
            """
        try toml.write(to: file, atomically: true, encoding: .utf8)

        let result = await reloadConfig_nonCancellable(
            args: ReloadConfigCmdArgs(rawArgs: []).with(\.noGui, true),
            forceConfigUrl: file,
            allowPartialConfig: false,
        )

        #expect(!result.isOk)
        #expect(configUrl == previousURL)
        #expect(config.modes[mainModeId] != nil)
        #expect(config.modes["other"] == nil)
    }
}
