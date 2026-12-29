import Foundation
import AppKit

public protocol FlowerAny {}

extension FlowerAny {
    @discardableResult
    @inlinable
    public func apply(_ block: (Self) -> Void) -> Self {
        block(self)
        return self
    }

    @discardableResult
    @inlinable
    public func also(_ block: (Self) -> Void) -> Self {
        block(self)
        return self
    }

    @inlinable public func takeIf(_ predicate: (Self) -> Bool) -> Self? { predicate(self) ? self : nil }
    @inlinable public func then<R>(_ body: (Self) -> R) -> R { body(self) }

    var noopKeyPath: () {
        get { () }
        set {} // swiftlint:disable:this unused_setter_value
    }
}

extension Int: FlowerAny {}
extension String: FlowerAny {}
extension Character: FlowerAny {}
extension Regex: FlowerAny {}
extension Array: FlowerAny {}
extension URL: FlowerAny {}
extension CGFloat: FlowerAny {}
extension AXUIElement: FlowerAny {}
extension CGPoint: FlowerAny {}
