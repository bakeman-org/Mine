/* SPDX-License-Identifier: MIT */
#import <AVKit/AVPlayerView.h>
#import <AppKit/NSButton.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSSlider.h>
#import <AVFoundation/AVAssetTrack.h>
#import <AVFoundation/AVCaptureDevice.h>
#import <Foundation/Foundation.h>
#include <math.h>

static char currentItemContext;

@interface AVPlayerView () <AVPlayerItemOutputPullDelegate>
@end

@implementation AVPlayerView {
    AVPlayer *_player;
    AVPlayerItem *_item;
    AVPlayerItemVideoOutput *_output;
    CMVideoFormatDescriptionRef _format;
    AVPlayerViewControlsStyle _controlsStyle;
    NSView *_overlay;
    NSButton *_transport;
    NSSlider *_position;
}

- (CALayer *)makeBackingLayer { return [[[AVSampleBufferDisplayLayer alloc] init] autorelease]; }
- (AVSampleBufferDisplayLayer *)displayLayer { return (AVSampleBufferDisplayLayer *)self.layer; }

- (void)mineSetUp {
    if (_output) return;
    _output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:nil];
    self.wantsLayer = YES;
    _controlsStyle = AVPlayerViewControlsStyleDefault;
    _transport = [[NSButton buttonWithTitle:@"▶" target:self action:@selector(togglePlayback:)] retain];
    _transport.toolTip = @"Play or pause";
    _transport.frame = NSMakeRect(4, 2, 44, 24);
    _transport.autoresizingMask = NSViewMaxXMargin | NSViewMaxYMargin;
    _position = [[NSSlider alloc] initWithFrame:NSMakeRect(52, 4, fmax(0, self.bounds.size.width - 60), 20)];
    _position.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    _position.target = self;
    _position.action = @selector(seek:);
    _position.continuous = YES;
    [self addSubview:_transport];
    [self addSubview:_position];
    [self mineUpdateControls];
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) [self mineSetUp];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        [self mineSetUp];
        if ([coder containsValueForKey:@"AVControlsStyle"]) self.controlsStyle = [coder decodeIntegerForKey:@"AVControlsStyle"];
        if ([coder containsValueForKey:@"AVVideoGravity"]) self.videoGravity = [coder decodeObjectForKey:@"AVVideoGravity"];
    }
    return self;
}
- (AVPlayer *)player { return _player; }
- (void)setPlayer:(AVPlayer *)player {
    if (_player == player) return;
    [_player removeObserver:self forKeyPath:@"currentItem" context:&currentItemContext];
    [player retain]; [_player release]; _player = player;
    [_player addObserver:self forKeyPath:@"currentItem" options:0 context:&currentItemContext];
    [self mineBindItem];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &currentItemContext) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }
    if ([NSThread isMainThread]) [self mineBindItem];
    else [self performSelectorOnMainThread:@selector(mineBindItem) withObject:nil waitUntilDone:NO];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self mineBindItem];
}
- (void)mineBindItem {
    AVPlayerItem *item = self.window ? _player.currentItem : nil;
    if (_item != item) {
        [_output setDelegate:nil queue:NULL];
        [_item removeOutput:_output];
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:_item];
        [item retain]; [_item release]; _item = item;
        if (_format) { CFRelease(_format); _format = NULL; }
        [[self displayLayer] flushAndRemoveImage];
        if (_item) {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playbackEnded:)
                 name:AVPlayerItemDidPlayToEndTimeNotification object:_item];
            [_output setDelegate:self queue:NULL];
            [_item addOutput:_output];
            [_output requestNotificationOfMediaDataChangeWithAdvanceInterval:0];
        }
    }
    [self mineUpdateControls];
}
- (void)playbackEnded:(NSNotification *)notification {
    [self performSelectorOnMainThread:@selector(mineUpdateControls) withObject:nil waitUntilDone:NO];
}
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)sender {
    if (sender != _output || !_item) return;
    CMTime now = _item.currentTime, pts;
    if ([_output hasNewPixelBufferForItemTime:now]) {
        CVPixelBufferRef image = [_output copyPixelBufferForItemTime:now itemTimeForDisplay:&pts];
        if (image) {
            if (!_format || !CMVideoFormatDescriptionMatchesImageBuffer(_format, image)) {
                if (_format) CFRelease(_format);
                _format = NULL;
                CMVideoFormatDescriptionCreateForImageBuffer(NULL, image, &_format);
            }
            CMSampleTimingInfo timing = { kCMTimeInvalid, pts, kCMTimeInvalid };
            CMSampleBufferRef sample = NULL;
            if (_format && !CMSampleBufferCreateReadyWithImageBuffer(NULL, image, _format, &timing, &sample)) {
                CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, YES);
                if (attachments && CFArrayGetCount(attachments))
                    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0),
                                         kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
                [[self displayLayer] enqueueSampleBuffer:sample];
                CFRelease(sample);
            }
            CVPixelBufferRelease(image);
        }
    }
    [self mineUpdateControls];
    [_output requestNotificationOfMediaDataChangeWithAdvanceInterval:0];
}
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)sender {
    if (sender != _output || !_item) return;
    [[self displayLayer] flushAndRemoveImage];
    [_output requestNotificationOfMediaDataChangeWithAdvanceInterval:0];
}
- (AVLayerVideoGravity)videoGravity { return [self displayLayer].videoGravity; }
- (void)setVideoGravity:(AVLayerVideoGravity)gravity { [self displayLayer].videoGravity = gravity; }
- (NSRect)videoBounds {
    if (!self.readyForDisplay) return NSZeroRect;
    [[self displayLayer] layoutIfNeeded];
    return ((CALayer *)[self displayLayer].sublayers.firstObject).frame;
}
- (BOOL)isReadyForDisplay { return [self displayLayer].readyForDisplay; }
- (NSView *)contentOverlayView {
    if (!_overlay) {
        _overlay = [[NSView alloc] initWithFrame:self.bounds];
        _overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_overlay positioned:NSWindowBelow relativeTo:_transport];
    }
    return _overlay;
}
- (AVPlayerViewControlsStyle)controlsStyle { return _controlsStyle; }
- (void)setControlsStyle:(AVPlayerViewControlsStyle)style {
    _controlsStyle = style;
    [self mineUpdateControls];
}
- (void)mineUpdateControls {
    _transport.hidden = _controlsStyle == AVPlayerViewControlsStyleNone;
    _position.hidden = _transport.hidden || _controlsStyle == AVPlayerViewControlsStyleMinimal;
    if (_transport.hidden) return;
    _transport.enabled = _item.status == AVPlayerItemStatusReadyToPlay;
    NSString *title = _player.rate ? @"⏸" : @"▶";
    if (![_transport.title isEqual:title]) _transport.title = title;
    double duration = _item ? CMTimeGetSeconds(_item.duration) : 0;
    _position.enabled = isfinite(duration) && duration > 0;
    if (_position.enabled) {
        _position.maxValue = duration;
        _position.doubleValue = CMTimeGetSeconds(_item.currentTime);
    }
}
- (void)togglePlayback:(id)sender {
    if (_player.rate) [_player pause];
    else if (_item) {
        if (CMTimeCompare(_item.currentTime, _item.duration) >= 0) [_player seekToTime:kCMTimeZero];
        [_player play];
    }
    [self mineUpdateControls];
}
- (void)seek:(NSSlider *)slider { [_player seekToTime:CMTimeMakeWithSeconds(slider.doubleValue, 60000)]; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    NSString *key = event.charactersIgnoringModifiers;
    if ([key isEqual:@" "]) [self togglePlayback:self];
    else if ([key isEqual:@"k"]) { [_player pause]; [self mineUpdateControls]; }
    else if ([key isEqual:@"l"] || [key isEqual:@"j"]) {
        float direction = [key isEqual:@"l"] ? 1 : -1;
        _player.rate = direction * (_player.rate * direction > 0 ? fmin(32, fabs(_player.rate) * 2) : 1);
    } else if (event.keyCode == 123 || event.keyCode == 124) {
        AVAssetTrack *track = [_item.asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        if (track.nominalFrameRate > 0) {
            [_player pause];
            CMTime step = CMTimeMakeWithSeconds((event.keyCode == 123 ? -1 : 1) / track.nominalFrameRate, 60000);
            [_player seekToTime:CMTimeAdd(_item.currentTime, step)];
        }
    } else [super keyDown:event];
}
- (void)dealloc {
    [_player removeObserver:self forKeyPath:@"currentItem" context:&currentItemContext];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_output setDelegate:nil queue:NULL];
    [_item removeOutput:_output];
    [_output release]; [_item release]; [_player release];
    [_position release]; [_transport release]; [_overlay release];
    if (_format) CFRelease(_format);
    [super dealloc];
}
@end
