/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>

extern NSString *const MineCMFormatReaderClass;
extern NSString *const MineCMVideoDecoderClass;
extern NSString *const MineCMVideoEncoderClass;

/* Each declaration retains its executable's bundle and its matching metadata.
 * Loading a bundle is deferred until a client needs its factory. */
@interface MineCMMediaPlugin : NSObject
@property(readonly) NSDictionary *declaration;
@property(readonly) NSBundle *bundle;
- (void *)factory;
@end

void MineCMRegisterMediaPluginDirectory(NSString *classID, NSURL *directory);
void MineCMRegisterProfessionalMediaPlugins(NSString *classID, NSString *applicationSubdirectory);
NSArray<MineCMMediaPlugin *> *MineCMFindProfessionalMediaPlugins(NSString *classID, NSString *applicationSubdirectory);
NSArray<MineCMMediaPlugin *> *MineCMRegisteredMediaPlugins(NSString *classID);
