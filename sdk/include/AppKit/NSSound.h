/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
#import <Foundation/NSURL.h>
#import <AppKit/NSPasteboard.h>
@class NSSound, NSNumber;
FOUNDATION_EXPORT void NSBeep(void);
@protocol NSSoundDelegate <NSObject>
@optional
- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)success;
@end
typedef NSString *NSSoundName;
typedef NSString *NSSoundPlaybackDeviceIdentifier;
@interface NSSound : NSObject <NSCopying,NSSecureCoding,NSPasteboardReading,NSPasteboardWriting>
+ (NSSound *)soundNamed:(NSSoundName)name;
/* Mine extension: whether soundNamed: can resolve this name, either as a file
 * resource or through the built-in named alert tones. */
+ (BOOL)canPlayName:(NSSoundName)name;
+ (NSArray *)soundUnfilteredTypes;
+ (NSArray *)soundUnfilteredPasteboardTypes;
+ (BOOL)canInitWithPasteboard:(NSPasteboard *)pasteboard;
- (instancetype)initWithPasteboard:(NSPasteboard *)pasteboard;
- (void)writeToPasteboard:(NSPasteboard *)pasteboard;
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard;
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type;
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard;
- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
- (id)pasteboardPropertyListForType:(NSPasteboardType)type;
+ (NSArray *)soundUnfilteredFileTypes;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithContentsOfFile:(NSString *)path byReference:(BOOL)byReference;
- (instancetype)initWithContentsOfURL:(NSURL *)url byReference:(BOOL)byReference;
- (instancetype)initWithContentsOfFile:(NSString *)path;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
@property(readonly,copy) NSURL *url;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile;
+ (NSArray<NSSoundPlaybackDeviceIdentifier> *)devices;
- (BOOL)play;
- (BOOL)pause;
- (BOOL)resume;
- (BOOL)stop;
@property(readonly,getter=isPlaying) BOOL playing;
@property NSTimeInterval currentTime;
@property(readonly) NSTimeInterval duration;
@property BOOL loops;
@property float volume;
@property(copy) NSSoundPlaybackDeviceIdentifier playbackDeviceIdentifier;
/* Output-channel entries select a source channel, or -1 for silence. */
@property(copy) NSArray<NSNumber *> *channelMapping;
@property(weak) id<NSSoundDelegate> delegate;
@property(readonly,copy) NSSoundName name;
- (BOOL)setName:(NSSoundName)name;
@end
@interface NSBundle (NSSound)
- (NSString *)pathForSoundResource:(NSSoundName)name;
@end
