@testable import AppBundle
import CryptoKit
import Foundation
import Testing

/// Runs the real installer on small ad-hoc signed apps in a temporary folder
final class UpdateInstallerTest {
    private static let appId = "dev.rendo.flower.test"
    private let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "flower-installer-test-\(UUID().uuidString)")
    private var app: URL { dir.appending(path: "Applications/floweR.app") }
    private var cli: URL { dir.appending(path: "Caskroom/flower/1.0.0/bin/flower") }
    private var otherCli: URL { dir.appending(path: "local/flower") }
    private var previous: URL { dir.appending(path: "previous") }
    private var opened: URL { dir.appending(path: "opened") }

    init() throws {
        try makeApp(app, version: "1.0.0")
        try write("old cli", to: cli)
        try write("another tool", to: otherCli)
        // The CLI is a link in the Homebrew bin folder
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "flower"), withDestinationURL: cli)
        try write("#!/bin/sh\necho \"$1\" > \"\(opened.path)\"\n", to: dir.appending(path: "open"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appending(path: "open").path)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func run(_ executable: String, _ args: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = args
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        assertEquals(process.terminationStatus, 0)
    }

    private func makeApp(_ url: URL, version: String) throws {
        let macOs = url.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: macOs.appending(path: "floweR"))
        let info = ["CFBundleIdentifier": Self.appId, "CFBundleExecutable": "floweR", "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "-f", "-s", "-", url.path)
    }

    private func makeRelease(_ version: String, appVersion: String? = nil) throws -> (AppRelease, zip: URL) {
        let version = try #require(ReleaseVersion(version))
        let folder = dir.appending(path: "build/\(AppRelease(version: version, sha256: "").folderName)")
        try makeApp(folder.appending(path: "floweR.app"), version: appVersion ?? version.description)
        let newCli = folder.appending(path: "bin/flower")
        try FileManager.default.createDirectory(at: newCli.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: newCli)
        try run("/usr/bin/codesign", "-f", "-s", "-", "--identifier", "\(Self.appId).cli", newCli.path)
        let zip = dir.appending(path: "release.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", folder.path, zip.path)
        let sha256 = SHA256.hash(data: try Data(contentsOf: zip)).description.split(separator: " ").last.map(String.init)
        return (AppRelease(version: version, sha256: try #require(sha256)), zip)
    }

    private func installer(zip: URL, appRequirement: String = "identifier \"\(appId)\"") -> UpdateInstaller {
        UpdateInstaller(
            app: app,
            cliCandidates: [dir.appending(path: "flower"), otherCli],
            previousVersionDir: previous,
            appRequirement: appRequirement,
            cliRequirement: "identifier \"\(Self.appId).cli\"",
            openCommand: dir.appending(path: "open").path,
            download: { _ in
                let copy = zip.deletingLastPathComponent().appending(path: "download.zip")
                try FileManager.default.copyItem(at: zip, to: copy)
                return copy
            },
        )
    }

    private func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    private func expectNothingChanged() throws {
        assertEquals(version(of: app), "1.0.0")
        assertEquals(try String(contentsOf: cli, encoding: .utf8), "old cli")
        try expectNoLeftovers()
    }

    private func expectNoLeftovers() throws {
        assertEquals(try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path), ["floweR.app"])
        assertEquals(try FileManager.default.contentsOfDirectory(atPath: cli.deletingLastPathComponent().path), ["flower"])
    }

    @Test func waitsForTheAppToQuitAndThenReplacesTheAppAndTheCli() async throws {
        let running = Process()
        running.executableURL = URL(filePath: "/bin/sleep")
        running.arguments = ["60"]
        try running.run()
        let (release, zip) = try makeRelease("1.1.0")
        let steps = Steps()
        try await installer(zip: zip).install(release, replacing: try #require(ReleaseVersion("1.0.0")), pid: running.processIdentifier) { steps.all.append($0) }
        assertEquals(await steps.all, [.downloading, .verifying, .restarting])
        try await Task.sleep(for: .milliseconds(300))
        assertEquals(version(of: app), "1.0.0")

        running.terminate()
        for _ in 0 ..< 100 where !FileManager.default.fileExists(atPath: opened.path) { try await Task.sleep(for: .milliseconds(100)) }
        assertEquals(try String(contentsOf: opened, encoding: .utf8), app.path + "\n")
        assertEquals(version(of: app), "1.1.0")
        #expect(isSigned(app, "identifier \"\(Self.appId)\""))
        #expect(isSigned(cli, "identifier \"\(Self.appId).cli\""))
        try expectPreviousVersion("1.0.0")
        assertEquals(try String(contentsOf: otherCli, encoding: .utf8), "another tool")
        try expectNoLeftovers()
    }

    private func expectPreviousVersion(_ expected: String) throws {
        assertEquals(try FileManager.default.contentsOfDirectory(atPath: previous.path), ["floweR.zip"])
        let unpacked = dir.appending(path: "unpacked")
        try run("/usr/bin/ditto", "-x", "-k", previous.appending(path: "floweR.zip").path, unpacked.path)
        assertEquals(version(of: unpacked.appending(path: "floweR.app")), expected)
        #expect(isSigned(unpacked.appending(path: "floweR.app"), "identifier \"\(Self.appId)\""))
    }

    @Test func packsThePreviousVersionThatOldUpdatersLeft() async throws {
        try makeApp(previous.appending(path: "floweR.app"), version: "0.9.0")
        let installer = installer(zip: dir)
        await installer.packPreviousVersion()
        await installer.packPreviousVersion()
        try expectPreviousVersion("0.9.0")
    }

    @Test func aLockedCliDoesntStopTheUpdateOrLeaveFiles() async throws {
        try run("/usr/bin/chflags", "uchg", cli.path)
        defer { try? run("/usr/bin/chflags", "nouchg", cli.path) }
        let (release, zip) = try makeRelease("1.1.0")
        let finished = Process()
        finished.executableURL = URL(filePath: "/usr/bin/true")
        try finished.run()
        finished.waitUntilExit()
        try await installer(zip: zip).install(release, replacing: try #require(ReleaseVersion("1.0.0")), pid: finished.processIdentifier) { _ in }
        for _ in 0 ..< 100 where !FileManager.default.fileExists(atPath: opened.path) { try await Task.sleep(for: .milliseconds(100)) }
        assertEquals(version(of: app), "1.1.0")
        assertEquals(try String(contentsOf: cli, encoding: .utf8), "old cli")
        try expectNoLeftovers()
    }

    @Test func aDamagedDownloadChangesNothing() async throws {
        let (release, zip) = try makeRelease("1.1.0")
        let damaged = AppRelease(version: release.version, sha256: String(release.sha256.reversed()))
        await expectFailure("The download is damaged. Try again", installer(zip: zip), damaged)
        try expectNothingChanged()
    }

    @Test func anotherSignatureChangesNothing() async throws {
        let (release, zip) = try makeRelease("1.1.0")
        // The requirement of real releases. The app in this test has no certificate.
        let real = installer(zip: zip, appRequirement: UpdateInstaller().appRequirement)
        await expectFailure("The download isn't signed by floweR-Debug. Nothing was changed", real, release)
        try expectNothingChanged()
    }

    @Test func anOldVersionInANewReleaseChangesNothing() async throws {
        let (release, zip) = try makeRelease("1.1.0", appVersion: "0.9.0")
        await expectFailure("The download isn't version 1.1.0. Nothing was changed", installer(zip: zip), release)
        try expectNothingChanged()
    }

    private func expectFailure(_ message: String, _ installer: UpdateInstaller, _ release: AppRelease) async {
        await #expect(throws: UpdateError(message)) {
            try await installer.install(release, replacing: try #require(ReleaseVersion("1.0.0")), pid: 1) { _ in }
        }
    }
}

@MainActor private final class Steps {
    nonisolated init() {}
    var all: [UpdateInstaller.Step] = []
}
