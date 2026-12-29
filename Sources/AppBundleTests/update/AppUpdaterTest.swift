@testable import AppBundle
import Foundation
import Testing

struct ReleaseVersionTest {
    @Test func onlyReleaseVersionsAreValid() {
        assertEquals(ReleaseVersion("v1.0.7")?.description, "1.0.7")
        assertEquals(ReleaseVersion("1.0.7")?.description, "1.0.7")
        for invalid in ["", "1.0", "1.0.7.1", "1..7", "1.0.7-beta", "0.0.0-SNAPSHOT", "0.0.17-local", "-1.0.7"] {
            assertEquals(ReleaseVersion(invalid), nil)
        }
    }

    @Test func comparesNumbersAndNotText() throws {
        let nine = try #require(ReleaseVersion("1.9.0"))
        let ten = try #require(ReleaseVersion("1.10.0"))
        #expect(nine < ten)
    }
}

struct AppReleaseTest {
    private func json(tag: String, asset: String, digest: String) -> Data {
        Data(#"{"tag_name": "\#(tag)", "html_url": "https://example.com", "assets": [{"name": "flower.rb", "digest": "sha256:00"}, {"name": "\#(asset)", "digest": \#(digest), "browser_download_url": "https://example.com/a.zip"}]}"#.utf8)
    }

    @Test func linksNeverComeFromTheResponse() throws {
        let release = try AppRelease(githubJson: json(tag: "v1.2.3", asset: "floweR-v1.2.3.zip", digest: #""sha256:AB12""#))
        assertEquals(release.sha256, "ab12")
        assertEquals(release.zipUrl.absoluteString, "https://github.com/ForLess01/floweR/releases/download/v1.2.3/floweR-v1.2.3.zip")
        assertEquals(release.pageUrl.absoluteString, "https://github.com/ForLess01/floweR/releases/tag/v1.2.3")
    }

    @Test func aReleaseWithoutAVerifiableZipIsAnError() {
        #expect(throws: UpdateError.self) { try AppRelease(githubJson: json(tag: "v1.2.3", asset: "floweR-v1.2.3.zip", digest: "null")) }
        #expect(throws: UpdateError.self) { try AppRelease(githubJson: json(tag: "v1.2.3", asset: "other.zip", digest: #""sha256:ab""#)) }
        #expect(throws: UpdateError.self) { try AppRelease(githubJson: json(tag: "nightly", asset: "floweR-vnightly.zip", digest: #""sha256:ab""#)) }
    }
}

@MainActor
final class AppUpdaterTest {
    private let suite = "flower-updater-test-\(UUID().uuidString)"
    private var latest: Result<String, UpdateError> = .success("1.1.0")
    private var installError: UpdateError?
    private var log: [String] = []
    private var fetchDelay: Duration = .zero

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    private func makeUpdater(installed: String = "1.0.0") throws -> AppUpdater {
        AppUpdater(installedVersion: installed, defaults: try #require(UserDefaults(suiteName: suite)), client: UpdateClient(
            fetchLatest: { [unowned self] in
                log.append("fetch")
                try await Task.sleep(for: fetchDelay)
                return AppRelease(version: try #require(ReleaseVersion(try latest.get())), sha256: "")
            },
            install: { [unowned self] release, installed, onStep in
                onStep(.verifying)
                log.append("install \(release.version) over \(installed)")
                if let installError { throw installError }
            },
            quit: { [unowned self] in log.append("quit") },
            notify: { [unowned self] in log.append("notify \($0.version)") },
        ))
    }

    @Test func tellsAboutEachNewVersionOnce() async throws {
        let updater = try makeUpdater()
        await updater.check()
        assertEquals(updater.available?.version.description, "1.1.0")
        await updater.check()
        await (try makeUpdater()).check()
        assertEquals(log, ["fetch", "notify 1.1.0", "fetch", "fetch"])
    }

    @Test func theSameOrAnOlderVersionIsNotAnUpdate() async throws {
        for version in ["1.1.0", "1.2.0"] {
            let updater = try makeUpdater(installed: version)
            await updater.check()
            assertEquals(updater.available, nil)
            #expect(updater.lastChecked != nil)
        }
        assertEquals(log, ["fetch", "fetch"])
    }

    @Test func localBuildsNeverUpdate() async throws {
        let updater = try makeUpdater(installed: "0.0.17-local")
        await updater.check()
        await updater.install()
        assertEquals(log, [])
    }

    @Test func aFailedCheckKeepsTheKnownUpdate() async throws {
        let updater = try makeUpdater()
        await updater.check()
        latest = .failure(UpdateError("offline"))
        await updater.check()
        assertEquals(updater.problem, "Couldn't check for updates. offline")
        assertEquals(updater.available?.version.description, "1.1.0")
    }

    @Test func quitsOnlyWhenTheUpdateIsReady() async throws {
        let updater = try makeUpdater()
        await updater.check()
        installError = UpdateError("bad signature")
        await updater.install()
        assertEquals(updater.problem, "bad signature")
        assertEquals(updater.activity, nil)
        assertEquals(log.contains("quit"), false)

        installError = nil
        await updater.install()
        assertEquals(updater.problem, nil)
        assertEquals(log.suffix(2), ["install 1.1.0 over 1.0.0", "quit"])
    }

    @Test func togglingAutomaticChecksDoesntBreakTheRunningCheck() async throws {
        fetchDelay = .milliseconds(200)
        let updater = try makeUpdater()
        updater.start()
        try await Task.sleep(for: .milliseconds(50))
        assertEquals(updater.activity, .checking)
        updater.checksAutomatically = false
        updater.checksAutomatically = true
        try await Task.sleep(for: .milliseconds(400))
        assertEquals(updater.problem, nil)
        assertEquals(updater.available?.version.description, "1.1.0")
        assertEquals(log, ["fetch", "notify 1.1.0"])
        updater.checksAutomatically = false
    }

    @Test func tellsWhenTheAppReopensWithoutTheUpdate() async throws {
        let updater = try makeUpdater()
        await updater.check()
        await updater.install()

        let reopened = try makeUpdater()
        await reopened.check()
        assertEquals(reopened.problem, "The update to 1.1.0 didn't finish. Try again or download it from the release page")
        let updated = try makeUpdater(installed: "1.1.0")
        await updated.check()
        assertEquals(updated.problem, nil)
    }

    @Test func remembersThatAutomaticChecksAreOff() throws {
        let updater = try makeUpdater()
        assertEquals(updater.checksAutomatically, true)
        updater.checksAutomatically = false
        assertEquals(try makeUpdater().checksAutomatically, false)
    }
}
