/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
__attribute__((swift_name("UTTypeReference")))
@interface UTType:NSObject <NSCopying> { NSString *_identifier; }
+ (instancetype _Nullable)typeWithIdentifier:(NSString * _Nonnull)identifier
    __attribute__((swift_name("init(_:)")));
+ (instancetype _Nullable)mineTypeWithExportedIdentifier:(NSString * _Nonnull)identifier
    conformingToType:(UTType * _Nullable)parent
    __attribute__((swift_name("mineExported(_:conformingTo:)")));
+ (instancetype)typeWithFilenameExtension:(NSString *)extension;
+ (instancetype _Nullable)typeWithFilenameExtension:(NSString * _Nonnull)extension
    conformingToType:(UTType * _Nullable)parent
    __attribute__((swift_name("init(filenameExtension:conformingTo:)")));
+ (instancetype)typeWithMIMEType:(NSString *)mime;
+ (instancetype _Nullable)typeWithMIMEType:(NSString * _Nonnull)mime
    conformingToType:(UTType * _Nullable)parent
    __attribute__((swift_name("init(mimeType:conformingTo:)")));
+ (instancetype)typeWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)parent;
+ (NSArray *)typesWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)parent;
@property(readonly,copy) NSString * _Nonnull identifier;
@property(readonly,copy) NSString * _Nullable preferredFilenameExtension, * _Nullable preferredMIMEType, * _Nullable localizedDescription;
@property(readonly,copy) NSDictionary *tags;
@property(readonly,copy) NSSet *supertypes;
@property(readonly,getter=isDeclared) BOOL declared;
@property(readonly,getter=isDynamic) BOOL dynamic;
@property(readonly,getter=isPublicType) BOOL publicType;
- (BOOL)conformsToType:(UTType * _Nonnull)type __attribute__((swift_name("conforms(to:)")));
- (BOOL)isSubtypeOfType:(UTType *)type;
- (BOOL)isSupertypeOfType:(UTType *)type;
@end
#ifndef MINE_UTTYPE_DEFINE_GLOBALS
extern UTType *const UTTypeItem;
extern UTType *const UTTypeContent;
extern UTType *const UTTypeUTF8PlainText;
extern UTType *const UTTypeInternetLocation;
extern UTType *const UTTypeInternetShortcut;
extern UTType *const UTTypeData;
extern UTType *const UTTypePackage;
extern UTType *const UTTypeImage;
extern UTType *const UTTypeJPEG;
extern UTType *const UTTypePNG;
extern UTType *const UTTypeTIFF;
extern UTType *const UTTypeGIF;
extern UTType *const UTTypeBMP;
extern UTType *const UTTypeICO;
extern UTType *const UTTypeICNS;
extern UTType *const UTTypeSVG;
extern UTType *const UTTypeHEIC;
extern UTType *const UTTypeLivePhoto;
extern UTType *const UTTypeMovie;
extern UTType *const UTTypeVideo;
extern UTType *const UTTypeAudio;
extern UTType *const UTTypeQuickTimeMovie;
extern UTType *const UTTypeMPEG;
extern UTType *const UTTypeMPEG2Video;
extern UTType *const UTTypeMPEG4Movie;
extern UTType *const UTTypeAVI;
extern UTType *const UTTypeMP3;
extern UTType *const UTTypeMPEG4Audio;
extern UTType *const UTTypeAIFF;
extern UTType *const UTTypeWAV;
extern UTType *const UTTypePDF;
extern UTType *const UTType3DContent;
extern UTType *const UTTypeBundle,*const UTTypeExecutable,*const UTTypeDirectory,*const UTTypeApplication,*const UTTypeApplicationBundle;
extern UTType *const UTTypeFileURL,*const UTTypeVCard;
extern NSString *const UTTagClassFilenameExtension,*const UTTagClassMIMEType,*const UTTagClassOSType;
#endif
