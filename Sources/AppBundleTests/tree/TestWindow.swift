@testable import AppBundle
import AppKit
import Common

final class TestWindow: Window, CustomStringConvertible {
    private var _rect: Rect?
    var isMacosFullscreenForTest = false
    var acceptsCloseRequest = true
    var titleForTest: String?
    var isMinimizedForTest = false
    var acceptsMinimizeRequest = true

    @MainActor
    private init(_ id: OpaqueWindowId, _ parent: NonLeafTreeNodeObject, _ adaptiveWeight: CGFloat, _ rect: Rect?, _ app: any AbstractApp) {
        _rect = rect
        super.init(id: id, app, lastFloatingSize: nil, parent: parent, adaptiveWeight: adaptiveWeight, index: INDEX_BIND_LAST)
    }

    @discardableResult
    @MainActor
    static func new(id: OpaqueWindowId, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat = 1, rect: Rect? = nil, app: (any AbstractApp)? = nil) -> TestWindow {
        let wi = TestWindow(id, parent, adaptiveWeight, rect, app ?? TestApp.shared)
        TestApp.shared._windows.append(wi)
        return wi
    }

    nonisolated var description: String { "TestWindow(\(windowId))" }

    @MainActor
    override func nativeFocus() {
        appForTests = TestApp.shared
        TestApp.shared.focusedWindow = self
    }

    override func requestClose() async -> Bool {
        guard acceptsCloseRequest else { return false }
        unbindFromParent()
        return true
    }

    override func getTitle(_ cm: CancellationMode) async throws -> String { titleForTest ?? description }

    override func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { isMinimizedForTest }

    override func requestNativeMinimized(_ value: Bool) async -> Bool {
        guard acceptsMinimizeRequest else { return false }
        isMinimizedForTest = value
        return true
    }

    /// Sizes returned by the next getAxRect calls, to simulate apps that apply a frame late
    var axSizeReadsForTest: [CGSize] = []

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { // todo change to not Optional
        guard let rect = _rect, !axSizeReadsForTest.isEmpty else { return _rect }
        let size = axSizeReadsForTest.removeFirst()
        return Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY, width: size.width, height: size.height)
    }

    /// Simulates apps that refuse to shrink below a minimum size
    var minSizeForTest: CGSize = .zero
    /// Simulates apps that refuse to grow above a maximum size (fixed or max-capped windows)
    var maxSizeForTest: CGSize? = nil

    override func setAxFrame(_ topLeft: Point?, _ size: CGSize?) {
        let current = _rect ?? Rect(topLeftX: 0, topLeftY: 0, width: 0, height: 0)
        let point = topLeft ?? current.topLeftCorner
        var width = max(size?.width ?? current.width, minSizeForTest.width)
        var height = max(size?.height ?? current.height, minSizeForTest.height)
        if let maxSize = maxSizeForTest {
            width = min(width, maxSize.width)
            height = min(height, maxSize.height)
        }
        _rect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        _rect.map { CGSize(width: $0.width, height: $0.height) }
    }

    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { isMacosFullscreenForTest }
}

extension OpaqueWindowId: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: UInt64) { self.init(value) }
}
