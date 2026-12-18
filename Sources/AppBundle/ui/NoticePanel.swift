import AppKit
import Common
import SwiftUI

/// A short message near the bottom of the main screen that closes itself, like the volume HUD.
/// It never takes focus, so it doesn't interrupt typing.
public final class NoticePanel: NSPanelHud {
    @MainActor public static let shared = NoticePanel()
    private var timer: Timer?
    private let visibleSeconds: TimeInterval = 4

    override private init() {
        super.init()
    }

    @MainActor
    func show(_ text: String) {
        timer?.invalidate()
        contentView?.subviews.removeAll()
        let hostingView = NSHostingView(rootView: NoticeView(text: text))
        let size = hostingView.fittingSize
        hostingView.frame = NSRect(origin: .zero, size: size)
        contentView?.addSubview(hostingView)
        let screen = mainMonitorInfo
        setFrame(
            NSRect(x: (screen.width - size.width) / 2, y: 80, width: size.width, height: size.height),
            display: true,
        )
        orderFrontRegardless()
        timer = .scheduledTimer(withTimeInterval: visibleSeconds, repeats: false) { [weak self] _ in
            Task.startUnstructured { @MainActor in
                self?.close()
            }
        }
    }
}

private struct NoticeView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 520)
            .fixedSize(horizontal: false, vertical: true)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
