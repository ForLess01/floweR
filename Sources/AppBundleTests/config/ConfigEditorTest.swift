@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ConfigEditorTest {
    @Test func changesOnlyTheValueAndKeepsTheComment() {
        let toml = "# Mine\nconfig-version = 2\nshow-workspace-notice   =  true # keep me\n\n[gaps]\n    inner.vertical = 5\n"
        assertEquals(
            setConfigOption("show-workspace-notice", to: .bool(false), in: toml).getOrNil(),
            toml.replacingOccurrences(of: "true # keep me", with: "false # keep me"),
        )
    }

    @Test func addsAMissingOptionBeforeTheTables() {
        assertEquals(
            setConfigOption("notice-position", to: .string("bottom-right"), in: "# Mine\nconfig-version = 2\n\n[gaps]\n    inner.vertical = 5\n").getOrNil(),
            "# Mine\nconfig-version = 2\nnotice-position = 'bottom-right'\n\n[gaps]\n    inner.vertical = 5\n",
        )
        assertEquals(setConfigOption("start-at-login", to: .bool(true), in: "[gaps]\n    inner.vertical = 5\n").getOrNil(), "start-at-login = true\n[gaps]\n    inner.vertical = 5\n")
        assertEquals(setConfigOption("start-at-login", to: .bool(true), in: "").getOrNil(), "start-at-login = true\n")
    }

    @Test func keepsWindowsLineEndings() {
        assertEquals(setConfigOption("start-at-login", to: .bool(true), in: "start-at-login = false\r\naccordion-padding = 3\r\n").getOrNil(), "start-at-login = true\r\naccordion-padding = 3\r\n")
        assertEquals(setConfigOption("start-at-login", to: .bool(true), in: "config-version = 2\r\n").getOrNil(), "config-version = 2\r\nstart-at-login = true\r\n")
    }

    @Test func ignoresCommentsAndSameNamesInsideTables() {
        let toml = "# start-at-login = false\nconfig-version = 2\n[exec.env-vars]\nstart-at-login = 'x'\n"
        assertEquals(
            setConfigOption("start-at-login", to: .bool(true), in: toml).getOrNil(),
            "# start-at-login = false\nconfig-version = 2\nstart-at-login = true\n[exec.env-vars]\nstart-at-login = 'x'\n",
        )
    }

    @Test func refusesWhenItCantChangeOnlyThatOption() {
        // The same text inside a multi-line string isn't the option
        #expect(setConfigOption("start-at-login", to: .bool(true), in: "after-startup-command = '''\nstart-at-login = false\n'''\n").getOrNil() == nil)
        // Quoted key: adding a second one would be a duplicate
        #expect(setConfigOption("start-at-login", to: .bool(true), in: "\"start-at-login\" = false\n").getOrNil() == nil)
        // The file is already broken
        #expect(setConfigOption("start-at-login", to: .bool(true), in: "start-at-login = \n").getOrNil() == nil)
    }

    @Test func everySettingWorksOnTheDefaultConfig() throws {
        let toml = try String(contentsOf: defaultConfigUrl, encoding: .utf8)
        let changes: [(String, ConfigOptionValue)] = [
            ("start-at-login", .bool(true)), ("avoid-crowded-workspaces", .bool(false)),
            ("show-workspace-notice", .bool(false)), ("show-floating-windows-indicator", .bool(false)),
            ("floating-windows-indicator-orientation", .string("vertical")), ("notice-position", .string("bottom-left")),
        ]
        let result = try changes.reduce(toml) { try setConfigOption($1.0, to: $1.1, in: $0).get() }
        let parsed = parseConfig(result)
        assertEquals(parsed.errors.count, 0)
        assertEquals(
            PopupSettings(parsed.config),
            PopupSettings(
                startAtLogin: true,
                avoidCrowdedWorkspaces: false,
                showWorkspaceNotice: false,
                showFloatingWindowsIndicator: false,
                floatingWindowsIndicatorOrientation: .vertical,
                noticePosition: .bottomLeft,
            ),
        )
        assertEquals(result.split(separator: "\n").count, toml.split(separator: "\n").count)
    }

    @Test func savesThroughASymlinkAndKeepsTheLink() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "flower-config-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (target, link) = (dir.appending(path: "dotfiles.toml"), dir.appending(path: "link.toml"))
        try "start-at-login = false\n".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        assertEquals(saveConfigOption("start-at-login", to: .bool(true), file: link).getOrNil() != nil, true)
        assertEquals(try String(contentsOf: target, encoding: .utf8), "start-at-login = true\n")
        assertEquals(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }

    @Test func editsIntegerAndDottedTopLevelOptions() throws {
        let toml = try String(contentsOf: defaultConfigUrl, encoding: .utf8)
        let changes: [(String, ConfigOptionValue)] = [
            ("accordion-padding", .int(45)),
            ("gaps.inner.horizontal", .int(10)),
            ("gaps.outer.top", .int(12)),
            ("key-mapping.preset", .string("colemak")),
            ("focus-follows-mouse.enabled", .bool(true)),
        ]
        let result = try changes.reduce(toml) { try setConfigOption($1.0, to: $1.1, in: $0).get() }
        let parsed = parseConfig(result)
        assertEquals(parsed.errors.count, 0)
        assertEquals(parsed.config.accordionPadding, 45)
        assertEquals(parsed.config.gaps.inner.horizontal, .constant(10))
        assertEquals(parsed.config.gaps.outer.top, .constant(12))
        assertEquals(parsed.config.keyMapping.preset, .colemak)
        assertEquals(parsed.config.focusFollowsMouse.enabled, true)
    }

    @Test func editsAndInsertsInsideMatchingTomlTable() throws {
        let toml = "config-version = 2\n\n[gaps]\n    inner.vertical = 5 # keep\n\n[mode.main.binding]\n"
        let updated = try setConfigOption("gaps.inner.vertical", to: .int(12), in: toml).get()
        assertEquals(updated, "config-version = 2\n\n[gaps]\n    inner.vertical = 12 # keep\n\n[mode.main.binding]\n")

        let inserted = try setConfigOption("gaps.outer.top", to: .int(8), in: updated).get()
        assertEquals(inserted, "config-version = 2\n\n[gaps]\n    inner.vertical = 12 # keep\n    outer.top = 8\n\n[mode.main.binding]\n")
        let parsed = parseConfig(inserted)
        assertEquals(parsed.errors.count, 0)
        assertEquals(parsed.config.gaps.inner.vertical, .constant(12))
        assertEquals(parsed.config.gaps.outer.top, .constant(8))
    }
}

extension Result {
    fileprivate func getOrNil() -> Success? { try? get() }
}
