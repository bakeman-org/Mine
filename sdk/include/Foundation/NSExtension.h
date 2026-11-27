/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@class NSArray, NSBundle, NSDictionary, NSError, NSString, NSUUID, NSExtensionContext;
FOUNDATION_EXPORT int NSExtensionMain(int argc, char *argv[]);
FOUNDATION_EXPORT NSString *const NSExtensionPointName;
@interface NSExtension : NSObject
+ (void)extensionsWithMatchingAttributes:(NSDictionary *)attributes
                              completion:(void (^)(NSArray *extensions, NSError *error))completion;
@property(readonly, copy) NSString *identifier, *version;
@property(readonly, copy) NSDictionary *attributes, *infoDictionary;
- (id)objectForInfoDictionaryKey:(NSString *)key;
- (NSBundle *)_extensionBundle;
- (id)_plugIn;
- (NSUUID *)beginExtensionRequestWithOptions:(NSUInteger)options inputItems:(NSArray *)items error:(NSError **)error;
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *, NSError *))completion;
- (void)cancelExtensionRequestWithIdentifier:(NSUUID *)identifier;
- (NSExtensionContext *)_extensionContextForUUID:(NSUUID *)identifier;
@property(copy) void (^requestCompletionBlock)(NSUUID *identifier, NSArray *returnedItems);
@property(copy) void (^requestCancellationBlock)(NSUUID *identifier, NSError *error);
@property(copy) void (^requestInterruptionBlock)(NSUUID *identifier);
@end
