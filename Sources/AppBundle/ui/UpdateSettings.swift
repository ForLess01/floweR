import Common
import SwiftUI

/// Rows for the Settings window
struct UpdateSettings: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        if updater.installed == nil {
            Text("This is a local build. Updates are only for released versions.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 10) {
                status
                Spacer()
                actions
            }
            if let problem = updater.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let release = updater.available {
                Text("\(flowerAppName) \(release.version.description) is available")
                Text(progress ?? "You have \(flowerAppVersion). \(flowerAppName) restarts to update.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let lastChecked = updater.lastChecked {
                Text("\(flowerAppName) is up to date")
                Text("Last checked \(lastChecked.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(flowerAppName) \(flowerAppVersion)")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if updater.activity != nil {
            ProgressView().controlSize(.small)
        } else if let release = updater.available {
            Link("Release Notes", destination: release.pageUrl)
                .font(.caption)
            Button("Update & Restart") {
                Task.startUnstructured { @MainActor in await updater.install() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button("Check Now") {
                Task.startUnstructured { @MainActor in await updater.check() }
            }
            .controlSize(.small)
        }
    }

    private var progress: String? {
        switch updater.activity {
            case .installing(.downloading): "Downloading…"
            case .installing(.verifying): "Verifying…"
            case .installing(.restarting): "Restarting…"
            case .checking, nil: nil
        }
    }
}
