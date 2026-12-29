import Common
import Foundation

private final class FileSystemWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, events: DispatchSource.FileSystemEvent, onChange: @escaping @MainActor () -> Void) {
        let fd = unsafe open(url.path, O_EVTONLY)
        if fd < 0 { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: events,
            queue: .main,
        )
        source.setEventHandler { MainActor.checkIsolated { onChange() } }
        source.setCancelHandler { close(fd) }
        source.activate()
    }

    deinit {
        source.cancel()
    }
}

@MainActor private final class ConfigFileWatcher {
    private let url: URL
    private var watchedTarget: URL?
    private var fileWatcher: FileSystemWatcher?
    // periphery:ignore - Keeps the watchers alive
    private var directoryWatchers: [FileSystemWatcher] = []
    private var reloadTask: Task<Void, any Error>?

    init(url: URL) {
        self.url = url
        watchFile()
    }

    private func watchFile() {
        let target = url.resolvingSymlinksInPath()
        if watchedTarget != target {
            watchedTarget = target
            // The parent directories report recreation or a changed symlink even when no file is open.
            directoryWatchers = Set([url.deletingLastPathComponent(), target.deletingLastPathComponent()]).compactMap { directory in
                FileSystemWatcher(url: directory, events: .write) { [weak self] in self?.directoryDidChange() }
            }
        }
        fileWatcher = FileSystemWatcher(url: url, events: [.write, .delete, .rename, .revoke]) { [weak self] in
            guard let self else { return }
            // Most editors replace the file on save. Reopen it independently of whether the new TOML parses.
            watchFile()
            scheduleReload()
        }
    }

    private func directoryDidChange() {
        if fileWatcher == nil || watchedTarget != url.resolvingSymlinksInPath() {
            watchFile()
            if fileWatcher != nil { scheduleReload() }
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task.startUnstructured { [weak self] in
            try await Task.sleep(for: .milliseconds(200))
            guard let self, currentWatcher === self else { return }
            if let token: RunSessionGuard = .isServerEnabled {
                try await runLightSession(.configAutoReload, token) {
                    try checkCancellation(.cancellable)
                    guard currentWatcher === self, FileManager.default.fileExists(atPath: url.path) else { return }
                    _ = await reloadConfig_nonCancellable(forceConfigUrl: url, allowPartialConfig: false)
                }
            }
        }
    }
}

@MainActor private var currentWatcher: ConfigFileWatcher? = nil

@MainActor func syncConfigFileWatcher() {
    currentWatcher = config.autoReloadConfig ? ConfigFileWatcher(url: configUrl) : nil
}
