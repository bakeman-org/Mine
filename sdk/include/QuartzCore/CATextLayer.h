/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
FOUNDATION_EXPORT NSString *const kCAAlignmentNatural,*const kCAAlignmentLeft,*const kCAAlignmentRight,*const kCAAlignmentCenter,*const kCAAlignmentJustified;
FOUNDATION_EXPORT NSString *const kCATruncationNone,*const kCATruncationStart,*const kCATruncationEnd,*const kCATruncationMiddle;
@interface CATextLayer : CALayer
@property(nonatomic,copy) id string;
@property(nonatomic) CFTypeRef font;
@property(nonatomic) CGFloat fontSize;
@property(nonatomic) CGColorRef foregroundColor;
@property(nonatomic,getter=isWrapped) BOOL wrapped;
@property(nonatomic,copy) NSString *alignmentMode,*truncationMode;
@property(nonatomic) BOOL allowsFontSubpixelQuantization;
@end
