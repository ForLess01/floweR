import AppKit
import Common
import Foundation

@MainActor
struct UpdateClient {
    var fetchLatest: () async throws -> AppRelease
    var install: (AppRelease, _ replacing: ReleaseVersion, _ onStep: @escaping @MainActor @Sendable (UpdateInstaller.Step) -> Void) async throws -> Void
    var quit: () -> Void
    var notify: (AppRelease) -> Void

    static var live: UpdateClient {
        UpdateClient(
            fetchLatest: {
                let (data, response) = try await updateSession.data(from: AppRelease.latestUrl)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub didn't answer. Try again later") }
                return try AppRelease(githubJson: data)
            },
            install: { release, installed, onStep in
                try await UpdateInstaller().install(release, replacing: installed, pid: myPid, onStep: onStep)
            },
            quit: {
                terminationHandler?.beforeTermination()
                terminateApp()
            },
            notify: { release in
                let title = "\(flowerAppName) \(release.version) is available"
                NoticePanel.shared.show(Notice(content: .message(title: title, detail: "Update in Settings", app: nil, workspace: nil)))
            },
        )
    }
}

/// Looks for new releases and installs them when the user asks
@MainActor
final class AppUpdater: ObservableObject {
    enum Activity: Equatable {
        case checking
        case installing(UpdateInstaller.Step)
    }

    static let shared = AppUpdater()
    private static let automaticKey = "updates.checkAutomatically"
    private static let notifiedKey = "updates.notifiedVersion"
    private static let installingKey = "updates.installingVersion"

    /// Nil in local and debug builds
    let installed: ReleaseVersion?
    @Published private(set) var available: AppRelease?
    @Published private(set) var activity: Activity?
    @Published private(set) var problem: String?
    @Published private(set) var lastChecked: Date?
    @Published var checksAutomatically: Bool {
        didSet {
            defaults.set(checksAutomatically, forKey: Self.automaticKey)
            if checksAutomatically != oldValue { start() }
        }
    }

    private let defaults: UserDefaults
    private let client: UpdateClient
    private var loop: Task<(), Never>?
    private var runningCheck: Task<(), Never>?
    /// The version that the previous run tried to install
    private let unfinished: ReleaseVersion?

    init(installedVersion: String = flowerAppVersion, defaults: UserDefaults = .standard, client: UpdateClient = .live) {
        installed = ReleaseVersion(installedVersion)
        self.defaults = defaults
        self.client = client
        checksAutomatically = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        unfinished = defaults.string(forKey: Self.installingKey).flatMap(ReleaseVersion.init)
        defaults.removeObject(forKey: Self.installingKey)
    }

    /// Checks now and then once a day. Tries again sooner without a connection.
    func start() {
        loop?.cancel()
        loop = nil
        guard checksAutomatically, installed != nil else { return }
        loop = Task.startUnstructured { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.check()
                guard let self else { return }
                try? await Task.sleep(for: .seconds(problem == nil ? 24 * 60 * 60 : 60 * 60))
            }
        }
    }

    func check() async {
        if let runningCheck { return await runningCheck.value }
        // Not a child of the caller, so turning off automatic checks doesn't interrupt it
        let task = Task.startUnstructured { @MainActor in await self.performCheck() }
        runningCheck = task
        await task.value
        runningCheck = nil
    }

    private func performCheck() async {
        guard let installed, activity == nil else { return }
        activity = .checking
        defer { activity = nil }
        do {
            let latest = try await client.fetchLatest()
            available = latest.version > installed ? latest : nil
            problem = nil
            if let available, let unfinished, available.version == unfinished {
                problem = "The update to \(unfinished) didn't finish. Try again or download it from the release page"
            }
            lastChecked = .now
        } catch {
            problem = "Couldn't check for updates. \(error.localizedDescription)"
            return
        }
        if let available, defaults.string(forKey: Self.notifiedKey) != available.version.description {
            defaults.set(available.version.description, forKey: Self.notifiedKey)
            client.notify(available)
        }
    }

    func install() async {
        guard let installed, let available, activity == nil else { return }
        activity = .installing(.downloading)
        problem = nil
        do {
            try await client.install(available, installed) { [weak self] in self?.activity = .installing($0) }
            defaults.set(available.version.description, forKey: Self.installingKey)
            client.quit()
        } catch {
            problem = error.localizedDescription
        }
        activity = nil
    }
}
