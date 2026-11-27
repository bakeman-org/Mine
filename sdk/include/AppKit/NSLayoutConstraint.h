/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <Foundation/NSLayoutConstraint.h>
FOUNDATION_EXPORT const CGFloat NSViewNoIntrinsicMetric;
@interface NSLayoutConstraint (NSAnimatableLayoutConstraint)
- (instancetype)animator;
@end
@interface NSView (NSConstraintBasedLayout)
@property BOOL translatesAutoresizingMaskIntoConstraints;
@property BOOL needsLayout, needsUpdateConstraints;
@property(readonly, copy) NSArray<NSLayoutConstraint *> *constraints;
@property(readonly) NSLayoutXAxisAnchor *leftAnchor, *rightAnchor, *leadingAnchor, *trailingAnchor,
    *centerXAnchor;
@property(readonly) NSLayoutYAxisAnchor *topAnchor, *bottomAnchor, *centerYAnchor,
    *firstBaselineAnchor, *lastBaselineAnchor;
@property(readonly) NSLayoutDimension *widthAnchor, *heightAnchor;
@property(readonly) NSSize intrinsicContentSize, fittingSize;
- (void)invalidateIntrinsicContentSize;
- (NSLayoutPriority)contentHuggingPriorityForOrientation:(NSLayoutConstraintOrientation)axis;
- (NSLayoutPriority)contentCompressionResistancePriorityForOrientation:
    (NSLayoutConstraintOrientation)axis;
- (void)setContentHuggingPriority:(NSLayoutPriority)p
                   forOrientation:(NSLayoutConstraintOrientation)axis;
- (void)setContentCompressionResistancePriority:(NSLayoutPriority)p
                                 forOrientation:(NSLayoutConstraintOrientation)axis;
- (void)addConstraint:(NSLayoutConstraint *)constraint;
- (void)addConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
- (void)removeConstraint:(NSLayoutConstraint *)constraint;
- (void)removeConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
- (void)updateConstraints;
- (void)updateConstraintsForSubtreeIfNeeded;
- (void)layout;
- (void)layoutSubtreeIfNeeded;
@end
