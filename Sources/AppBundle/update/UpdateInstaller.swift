import AppKit
import Common
import CryptoKit
import Foundation
import Security

/// Replaces the installed app and the `flower` CLI with a published release.
/// Everything is downloaded and verified first. A helper then waits until the app quits, swaps the files and opens the new version.
struct UpdateInstaller: Sendable {
    enum Step: Equatable, Sendable { case downloading, verifying, restarting }

    static let cliIdentifier = "\(stableFlowerAppId).cli"
    /// SHA-1 of the self-signed certificate that signs releases (flower-codesign-certificate)
    private static let certificate = "certificate leaf = H\"dde2289af0c808cd8e890968d4ceb1ca6df1c381\""

    var app: URL = Bundle.main.bundleURL
    var cliCandidates: [URL] = [
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/flower"),
        URL(filePath: "/opt/homebrew/bin/flower"),
        URL(filePath: "/usr/local/bin/flower"),
    ]
    /// Keeps the version before the last update in a zip.
    /// macOS could open an unpacked copy instead of the installed app, whatever its name, because they have the same bundle id.
    var previousVersionDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/floweR/Backups/before-update")
    var appRequirement = "identifier \"\(stableFlowerAppId)\" and \(certificate)"
    var cliRequirement = "identifier \"\(cliIdentifier)\" and \(certificate)"
    var openCommand = "/usr/bin/open"
    var download: @Sendable (URL) async throws -> URL = downloadFile

    /// Returns when the helper waits for `pid` to quit
    @concurrent
    func install(_ release: AppRelease, replacing installed: ReleaseVersion, pid: Int32, onStep: @MainActor @Sendable (Step) -> Void) async throws {
        let fs = FileManager.default
        let folder = app.deletingLastPathComponent()
        guard app.pathExtension == "app", fs.isWritableFile(atPath: folder.path) else {
            throw UpdateError("\(flowerAppName) can't write to \(folder.path). Download the new version from the release page")
        }
        let work = fs.temporaryDirectory.appending(path: "flower-update-\(UUID().uuidString)")
        try fs.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fs.removeItem(at: work) }

        await onStep(.downloading)
        let zip = work.appending(path: "release.zip")
        try fs.moveItem(at: try await download(release.zipUrl), to: zip)
        try Task.checkCancellation()

        await onStep(.verifying)
        guard try sha256(of: zip) == release.sha256 else { throw UpdateError("The download is damaged. Try again") }
        try run("/usr/bin/ditto", "-x", "-k", zip.path, work.path)
        let newApp = work.appending(path: "\(release.folderName)/floweR.app")
        let newCli = work.appending(path: "\(release.folderName)/bin/flower")
        guard isSigned(newApp, appRequirement), isSigned(newCli, cliRequirement) else {
            throw UpdateError("The download isn't signed by \(flowerAppName). Nothing was changed")
        }
        // The signature covers Info.plist, so an old release can't pretend to be new
        let info = NSDictionary(contentsOf: newApp.appending(path: "Contents/Info.plist"))
        let version = (info?["CFBundleShortVersionString"] as? String).flatMap(ReleaseVersion.init)
        guard let version, version == release.version, version > installed else {
            throw UpdateError("The download isn't version \(release.version). Nothing was changed")
        }
        try Task.checkCancellation()

        // Copy next to the installed files, so that the swap is a rename
        let suffix = ".flower-update-\(UUID().uuidString.prefix(8))"
        let stage = folder.appending(path: suffix)
        var staged = [stage]
        do {
            try fs.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let stagedApp = stage.appending(path: "new.app")
            try run("/usr/bin/ditto", newApp.path, stagedApp.path)
            guard isSigned(stagedApp, appRequirement) else { throw UpdateError("Couldn't copy the new version") }
            var cliPairs: [String] = []
            for cli in installedClis() {
                let stagedCli = cli.deletingLastPathComponent().appending(path: suffix)
                staged.append(stagedCli)
                try fs.copyItem(at: newCli, to: stagedCli)
                cliPairs += [stagedCli.path, cli.path]
            }
            await onStep(.restarting)
            try startHelper([String(pid), app.path, stage.path, previousVersionDir.path, openCommand] + cliPairs)
        } catch {
            for url in staged { try? fs.removeItem(at: url) }
            throw error
        }
    }

    /// Version 1.0.7 kept the previous version as an app that macOS could open
    @concurrent
    func packPreviousVersion() async {
        let app = previousVersionDir.appending(path: "floweR.app")
        guard FileManager.default.fileExists(atPath: app.path),
              (try? run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, previousVersionDir.appending(path: "floweR.zip").path)) != nil
        else { return }
        try? FileManager.default.removeItem(at: app)
    }

    /// The real files behind the candidates. Other tools are called `flower` too, so skip what isn't ours.
    func installedClis() -> [URL] {
        cliCandidates.map { $0.resolvingSymlinksInPath() }.toOrderedSet().filter { cli in
            FileManager.default.isWritableFile(atPath: cli.deletingLastPathComponent().path) &&
                (cli.path.contains("/Caskroom/flower/") || isSigned(cli, "identifier \"\(Self.cliIdentifier)\""))
        }
    }

    private func startHelper(_ args: [String]) throws {
        // Paths are arguments and never a part of the script
        let script = """
            pid=$1 app=$2 stage=$3 previous=$4 open=$5
            shift 5
            i=0
            while kill -0 "$pid" 2>/dev/null; do
                i=$((i + 1))
                if [ "$i" -ge 300 ]; then
                    rm -rf "$stage"
                    while [ $# -ge 2 ]; do rm -f "$1"; shift 2; done
                    exit 1
                fi
                sleep 0.1
            done
            if mv "$app" "$stage/old.app"; then
                if mv "$stage/new.app" "$app"; then
                    while [ $# -ge 2 ]; do mv -f "$1" "$2" || rm -f "$1"; shift 2; done
                    rm -rf "$previous"
                    mkdir -p "$previous" && mv "$stage/old.app" "$stage/floweR.app" &&
                        /usr/bin/ditto -c -k --keepParent "$stage/floweR.app" "$previous/floweR.zip"
                else
                    mv "$stage/old.app" "$app"
                fi
            fi
            rm -rf "$stage"
            while [ $# -ge 2 ]; do rm -f "$1"; shift 2; done
            "$open" "$app"
            """
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script, "flower-update"] + args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// Checks the whole bundle, for all architectures, like `codesign --verify --deep --strict -R`
func isSigned(_ url: URL, _ requirementText: String) -> Bool {
    var code: SecStaticCode?
    var requirement: SecRequirement?
    guard unsafe SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
          unsafe SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess, let requirement
    else { return false }
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
}

private func downloadFile(_ url: URL) async throws -> URL {
    let (file, response) = try await updateSession.download(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("Couldn't download the new version") }
    return file
}

/// No cookies, credentials or cache
let updateSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 600
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    return URLSession(configuration: configuration)
}()

private func sha256(of file: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { byte in
        let hex = String(byte, radix: 16)
        return hex.count == 1 ? "0" + hex : hex
    }.joined()
}

private func run(_ executable: String, _ args: String...) throws {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = args
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw UpdateError("Couldn't unpack the new version") }
}
