import AppKit
import Common

/// An app shown in notices and in the menu bar
struct AppBadge: Hashable, Identifiable {
    let bundleId: String?
    let bundlePath: String?
    let name: String

    var id: String { bundleId ?? bundlePath ?? name }

    init(_ app: any AbstractApp) {
        bundleId = app.rawAppBundleId
        bundlePath = app.bundlePath
        name = app.name ?? app.rawAppBundleId ?? "Unknown app"
    }

    init(bundleId: String, name: String) {
        self.bundleId = bundleId
        self.bundlePath = nil
        self.name = name
    }

    static func == (lhs: AppBadge, rhs: AppBadge) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension Workspace {
    /// Apps with windows on this workspace, one per app, in layout order
    @MainActor var appBadges: [AppBadge] {
        var seen: Set<AppBadge> = []
        return allLeafWindowsRecursive.map { AppBadge($0.app) }.filter { seen.insert($0).inserted }
    }

    /// Apps across this workspace and all its multi-screen slices, one per app
    @MainActor var logicalAppBadges: [AppBadge] {
        var seen: Set<AppBadge> = []
        return logicalFamily
            .flatMap(\.allLeafWindowsRecursive)
            .map { AppBadge($0.app) }
            .filter { seen.insert($0).inserted }
    }
}

/// App icons, looked up once per app because asking macOS for them reads the disk
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(_ app: AppBadge) -> NSImage {
        if let cached = cache[app.id] { return cached }
        let path = app.bundlePath ?? app.bundleId.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        let icon = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .application)
        let small = rasterize(icon)
        cache[app.id] = small
        return small
    }

    /// App icons come in up to 32 sizes and wide color. A single small sRGB bitmap takes less memory,
    /// and keeps the menu bar image in the format that the menu bar draws with transparency.
    private static func rasterize(_ icon: NSImage) -> NSImage {
        let pixels = 96
        guard let bitmap = unsafe NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0,
        )?.retagging(with: .sRGB) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        let result = NSImage(size: NSSize(width: pixels / 2, height: pixels / 2))
        result.addRepresentation(bitmap)
        return result
    }

    /// Several icons side by side, for menu items, which take a single image
    static func strip(_ apps: [AppBadge], iconSize: CGFloat = 16, spacing: CGFloat = 3) -> NSImage {
        let icons = apps.map(icon)
        let width = CGFloat(icons.count) * (iconSize + spacing) - spacing
        return NSImage(size: NSSize(width: max(width, 1), height: iconSize), flipped: false) { _ in
            for (i, icon) in icons.enumerated() {
                icon.draw(in: NSRect(x: CGFloat(i) * (iconSize + spacing), y: 0, width: iconSize, height: iconSize))
            }
            return true
        }
    }
}
