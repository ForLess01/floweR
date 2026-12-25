import AppKit
import Common
import CoreGraphics

struct OnScreenWindowInfo: Sendable {
    let windowId: UInt32
    let layer: Int
    let bounds: Rect
}

/// Snapshot of currently visible on-screen windows in exact WindowServer front-to-back order.
@concurrent func snapshotOnScreenWindows() async -> [OnScreenWindowInfo] {
    let options = CGWindowListOption([.excludeDesktopElements, .optionOnScreenOnly])
    guard let cfArray = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [CFDictionary] else { return [] }
    var result: [OnScreenWindowInfo] = []
    result.reserveCapacity(cfArray.count)
    for elem in cfArray {
        let dict = elem as NSDictionary
        guard let rawId = dict[kCGWindowNumber] as? NSNumber,
              let rawLayer = dict[kCGWindowLayer] as? NSNumber,
              let rawBounds = dict[kCGWindowBounds] as? NSDictionary,
              let cgRect = CGRect(dictionaryRepresentation: rawBounds)
        else { continue }
        if let alpha = dict[kCGWindowAlpha] as? NSNumber, alpha.doubleValue <= 0.01 { continue }
        guard cgRect.width > 1 && cgRect.height > 1 else { continue }
        result.append(OnScreenWindowInfo(
            windowId: rawId.uint32Value,
            layer: rawLayer.intValue,
            bounds: Rect(topLeftX: cgRect.origin.x, topLeftY: cgRect.origin.y, width: cgRect.width, height: cgRect.height),
        ))
    }
    return result
}

/// Returns the subset of `floatingIds` that are meaningfully covered (at least `minCoveredRatio` of their area)
/// by managed windows in `occluderIds` positioned in front of them in `onScreenFrontToBack`.
func occludedFloatingWindowIds(
    floatingIds: [UInt32],
    occluderIds: Set<UInt32>,
    onScreenFrontToBack: [OnScreenWindowInfo],
    minCoveredRatio: CGFloat = 0.20,
) -> Set<UInt32> {
    guard !floatingIds.isEmpty && !occluderIds.isEmpty else { return [] }
    let floatingSet = Set(floatingIds)
    var seenOccluders: [OnScreenWindowInfo] = []
    var occluded: Set<UInt32> = []
    for info in onScreenFrontToBack {
        if floatingSet.contains(info.windowId) {
            let frontRects = seenOccluders
                .filter { $0.windowId != info.windowId && $0.layer >= info.layer }
                .map(\.bounds)
            if coveredFraction(of: info.bounds, by: frontRects) >= minCoveredRatio {
                occluded.insert(info.windowId)
            }
        }
        if occluderIds.contains(info.windowId) {
            seenOccluders.append(info)
        }
    }
    return occluded
}

/// Exact fraction of `target`'s area covered by the union of `occluders` (in 0...1).
func coveredFraction(of target: Rect, by occluders: [Rect]) -> CGFloat {
    let targetArea = target.width * target.height
    guard targetArea > 0 else { return 0 }
    var clipped: [Rect] = []
    clipped.reserveCapacity(occluders.count)
    for rect in occluders {
        let minX = max(target.minX, rect.minX)
        let maxX = min(target.maxX, rect.maxX)
        let minY = max(target.minY, rect.minY)
        let maxY = min(target.maxY, rect.maxY)
        if maxX > minX && maxY > minY {
            clipped.append(Rect(topLeftX: minX, topLeftY: minY, width: maxX - minX, height: maxY - minY))
        }
    }
    guard !clipped.isEmpty else { return 0 }
    if clipped.count == 1 {
        return (clipped[0].width * clipped[0].height) / targetArea
    }
    let xs = Array(Set(clipped.flatMap { [$0.minX, $0.maxX] })).sorted()
    let ys = Array(Set(clipped.flatMap { [$0.minY, $0.maxY] })).sorted()
    guard xs.count >= 2 && ys.count >= 2 else { return 0 }
    var coveredArea: CGFloat = 0
    for xi in 0 ..< (xs.count - 1) {
        let x0 = xs[xi]
        let x1 = xs[xi + 1]
        let midX = (x0 + x1) / 2
        let dx = x1 - x0
        for yi in 0 ..< (ys.count - 1) {
            let y0 = ys[yi]
            let y1 = ys[yi + 1]
            let midY = (y0 + y1) / 2
            if clipped.contains(where: { midX >= $0.minX && midX <= $0.maxX && midY >= $0.minY && midY <= $0.maxY }) {
                coveredArea += dx * (y1 - y0)
            }
        }
    }
    return min(coveredArea / targetArea, 1)
}
