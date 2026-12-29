import AppKit
import Common

private struct MonitorInfoImpl {
    let monitorAppKitNsScreenScreensId: Int
    let persistentId: String
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool
}

extension MonitorInfoImpl: MonitorInfo {
    var height: CGFloat { rect.height }
    var width: CGFloat { rect.width }
}

/// Use it instead of NSScreen because it can be mocked in tests
protocol MonitorInfo: FlowerAny {
    /// The index in NSScreen.screens array. 1-based index
    var monitorAppKitNsScreenScreensId: Int { get }
    /// Stable hardware/display identifier that survives origin changes, disconnects, and restarts
    var persistentId: String { get }
    var name: String { get }
    var rect: Rect { get }
    var visibleRect: Rect { get }
    var width: CGFloat { get }
    var height: CGFloat { get }
    var isMain: Bool { get }
}

extension MonitorInfo {
    var persistentId: String { "name:\(name)" }
}

final class LazyMonitorInfo: MonitorInfo {
    private let screen: NSScreen
    let monitorAppKitNsScreenScreensId: Int
    let persistentId: String
    let name: String
    let width: CGFloat
    let height: CGFloat
    let isMain: Bool
    private var _rect: Rect?
    private var _visibleRect: Rect?

    init(monitorAppKitNsScreenScreensId: Int, persistentId: String? = nil, isMain: Bool, _ screen: NSScreen) {
        self.monitorAppKitNsScreenScreensId = monitorAppKitNsScreenScreensId
        self.persistentId = persistentId ?? screen.rawPersistentMonitorId
        self.name = screen.localizedName
        self.width = screen.frame.width // Don't call rect because it would cause recursion during mainMonitor init
        self.height = screen.frame.height // Don't call rect because it would cause recursion during mainMonitor init
        self.screen = screen
        self.isMain = isMain
    }

    var rect: Rect {
        _rect ?? screen.rect.also { _rect = $0 }
    }

    var visibleRect: Rect {
        _visibleRect ?? screen.visibleRect.also { _visibleRect = $0 }
    }
}

// Note to myself: Don't use NSScreen.main, it's garbage
// 1. The name is misleading, it's supposed to be called "focusedScreen"
// 2. It's inaccurate because NSScreen.main doesn't work correctly from NSWorkspace.didActivateApplicationNotification &
//    kAXFocusedWindowChangedNotification callbacks.
extension NSScreen {
    fileprivate func toMonitorInfo(monitorAppKitNsScreenScreensId: Int, persistentId: String) -> MonitorInfo {
        MonitorInfoImpl(
            monitorAppKitNsScreenScreensId: monitorAppKitNsScreenScreensId,
            persistentId: persistentId,
            name: localizedName,
            rect: rect,
            visibleRect: visibleRect,
            isMain: isMainScreen,
        )
    }

    fileprivate var rawPersistentMonitorId: String {
        if let screenNumber = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let displayId = CGDirectDisplayID(screenNumber.uint32Value)
            if let uuid = unsafe CGDisplayCreateUUIDFromDisplayID(displayId)?.takeRetainedValue(),
               let uuidString = CFUUIDCreateString(nil, uuid) as String?,
               !uuidString.isEmpty
            {
                return "uuid:\(uuidString)"
            }
            let vendor = CGDisplayVendorNumber(displayId)
            let model = CGDisplayModelNumber(displayId)
            let serial = CGDisplaySerialNumber(displayId)
            if vendor != 0 || model != 0 || serial != 0 {
                return "edid:\(vendor)-\(model)-\(serial)"
            }
        }
        return "name:\(localizedName)"
    }

    fileprivate var isMainScreen: Bool {
        frame.minX == 0 && frame.minY == 0
    }

    /// The property is a replacement for Apple's crazy ``frame``
    ///
    /// - For ``MacWindow.topLeftCorner``, (0, 0) is main screen top left corner, and positive y-axis goes down.
    /// - For ``frame``, (0, 0) is main screen bottom left corner, and positive y-axis goes up (which is crazy).
    ///
    /// The property "normalizes" ``frame``
    fileprivate var rect: Rect { frame.withYAxisFlipped }

    /// Same as ``rect`` but for ``visibleFrame``
    fileprivate var visibleRect: Rect { visibleFrame.withYAxisFlipped }
}

/// Disambiguates rare duplicate raw display IDs deterministically by screen position
private func resolvedPersistentIds(for screens: [NSScreen]) -> [String] {
    let rawIds = screens.map(\.rawPersistentMonitorId)
    let counts = Dictionary(grouping: rawIds, by: { $0 }).mapValues(\.count)
    guard counts.values.contains(where: { $0 > 1 }) else { return rawIds }
    let sortedIndices = screens.indices.sorted { lhs, rhs in
        let l = screens[lhs].frame
        let r = screens[rhs].frame
        if l.minX != r.minX { return l.minX < r.minX }
        return l.minY < r.minY
    }
    var seen: [String: Int] = [:]
    var result = rawIds
    for idx in sortedIndices {
        let raw = rawIds[idx]
        guard (counts[raw] ?? 0) > 1 else { continue }
        let occurrence = (seen[raw] ?? 0) + 1
        seen[raw] = occurrence
        if occurrence > 1 {
            result[idx] = "\(raw)#\(occurrence)"
        }
    }
    return result
}

private let testMonitorInfoRect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
private let testMonitorInfo = MonitorInfoImpl(
    monitorAppKitNsScreenScreensId: 1,
    persistentId: "test-main",
    name: "Test Monitor",
    rect: testMonitorInfoRect,
    visibleRect: testMonitorInfoRect,
    isMain: true,
)

nonisolated(unsafe) private var _testMonitorInfos: [MonitorInfo]? = nil
@MainActor var testMonitorInfos: [MonitorInfo]? {
    get { unsafe _testMonitorInfos }
    set { unsafe _testMonitorInfos = newValue }
}

var mainMonitorInfo: MonitorInfo {
    if isUnitTest {
        if let overrides = unsafe _testMonitorInfos, !overrides.isEmpty {
            return overrides.first(where: \.isMain) ?? overrides[0]
        }
        return testMonitorInfo
    }
    let screens = NSScreen.screens
    // Fallback: If main screen can't be found (e.g., during display reconfiguration),
    // return screens.first or testMonitor to avoid crash
    let screen = screens.withIndex.singleOrNil(where: \.value.isMainScreen) ?? screens.first.map { (0, $0) }
    guard let screen else { return testMonitorInfo }
    let ids = resolvedPersistentIds(for: screens)
    return LazyMonitorInfo(
        monitorAppKitNsScreenScreensId: screen.index + 1,
        persistentId: ids.getOrNil(atIndex: screen.index),
        isMain: true,
        screen.value,
    )
}

var globalUnsortedMonitorInfos: [MonitorInfo] {
    if isUnitTest {
        if let overrides = unsafe _testMonitorInfos, !overrides.isEmpty {
            return overrides
        }
        return [testMonitorInfo]
    }
    let screens = NSScreen.screens
    let ids = resolvedPersistentIds(for: screens)
    return screens.enumerated().map {
        $0.element.toMonitorInfo(monitorAppKitNsScreenScreensId: $0.offset + 1, persistentId: ids[$0.offset])
    }
}

var globalSortedMonitorInfos: [MonitorInfo] {
    globalUnsortedMonitorInfos.sortedBy([\.rect.minX, \.rect.minY])
}
