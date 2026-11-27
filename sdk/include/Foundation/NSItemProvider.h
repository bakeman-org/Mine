/* SPDX-License-Identifier: MIT -- NSItemProvider declarations. */
#pragma once
#import <objc/NSObject.h>
#import <Foundation/NSString.h>
#import <Foundation/NSObjCRuntime.h>

@class NSArray, NSDictionary, NSProgress, NSURL, NSError;

typedef NSInteger NSItemProviderRepresentationVisibility;
enum {
    NSItemProviderRepresentationVisibilityAll = 0,
    NSItemProviderRepresentationVisibilityTeam = 1,
    NSItemProviderRepresentationVisibilityGroup = 2,
    NSItemProviderRepresentationVisibilityOwnProcess = 3,
};

typedef NSInteger NSItemProviderFileOptions;
enum {
    NSItemProviderFileOptionOpenInPlace = 1,
};

typedef void (^NSItemProviderCompletionHandler)(id item, NSError *error);
typedef NSProgress * (^NSItemProviderLoadHandler)(NSItemProviderCompletionHandler completionHandler,
                                                 Class expectedValueClass,
                                                 NSDictionary *options);

@protocol NSItemProviderReading <NSObject>
@end
@protocol NSItemProviderWriting <NSObject>
@end

@interface NSItemProviderRepresentation : NSObject <NSCopying>
@property (readonly) NSString *typeIdentifier;
@property (readonly) NSItemProviderRepresentationVisibility visibility;
@end

@interface NSItemProvider : NSObject

- (instancetype)init;
- (instancetype)initWithItem:(id<NSItemProviderReading>)item typeIdentifier:(NSString *)typeIdentifier;
- (instancetype)initWithContentsOfURL:(NSURL *)fileURL;

- (void)registerItemForTypeIdentifier:(NSString *)typeIdentifier loadHandler:(NSItemProviderLoadHandler)loadHandler;
- (void)registerDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderLoadHandler)loadHandler;
- (void)registerFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                        fileOptions:(NSItemProviderFileOptions)fileOptions
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderLoadHandler)loadHandler;

- (NSArray<NSString *> *)registeredTypeIdentifiers;
- (NSArray<NSString *> *)registeredTypeIdentifiersWithFileOptions:(NSItemProviderFileOptions)fileOptions;
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier;
- (BOOL)canLoadObjectOfClass:(Class)aClass;

- (NSProgress *)loadItemForTypeIdentifier:(NSString *)typeIdentifier
                                  options:(NSDictionary *)options
                        completionHandler:(NSItemProviderCompletionHandler)completionHandler;
- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(NSItemProviderCompletionHandler)completionHandler;
- (NSProgress * _Nonnull)mineFileRepresentation:(NSString *)type openInPlace:(BOOL)inPlace
                             filenameExtension:(NSString *)extension
                                    completion:(void (^)(NSURL *,BOOL,NSError *))handler
    __attribute__((swift_name("mineFileRepresentation(_:openInPlace:filenameExtension:completion:)")));
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(NSItemProviderCompletionHandler)completionHandler;
- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                             completionHandler:(NSItemProviderCompletionHandler)completionHandler;
- (NSProgress *)loadObjectOfClass:(Class)aClass completionHandler:(NSItemProviderCompletionHandler)completionHandler;
@end
