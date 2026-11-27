/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AVFoundation/AVPlayer.h>
#import <AVFoundation/AVSampleBufferDisplayLayer.h>

typedef NSInteger AVPlayerViewControlsStyle;
enum {
    AVPlayerViewControlsStyleNone = 0,
    AVPlayerViewControlsStyleInline = 1,
    AVPlayerViewControlsStyleFloating = 2,
    AVPlayerViewControlsStyleMinimal = 3,
    AVPlayerViewControlsStyleDefault = AVPlayerViewControlsStyleInline
};

@interface AVPlayerView : NSView
@property(nonatomic, retain) AVPlayer *player;
@property(nonatomic) AVPlayerViewControlsStyle controlsStyle;
@property(nonatomic, copy) AVLayerVideoGravity videoGravity;
@property(nonatomic, readonly) NSRect videoBounds;
@property(nonatomic, readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property(nonatomic, readonly) NSView *contentOverlayView;
@end
