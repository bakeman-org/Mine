//
//  EdgeInsets.swift
//  OpenSwiftUICore
//
//  Audited for 6.0.87
//  Status: Complete

public import Foundation

// MARK: - EdgeInsets

/// The inset distances for the sides of a rectangle.
@frozen
public struct EdgeInsets: Equatable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    @inlinable
    public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    @inlinable
    public init() {
        self.init(top: 0, leading: 0, bottom: 0, trailing: 0)
    }

    public init(_all value: CGFloat) {
        self.init(top: value, leading: value, bottom: value, trailing: value)
    }

    package static var zero: EdgeInsets { EdgeInsets() }
}

