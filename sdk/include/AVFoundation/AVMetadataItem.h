/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAsset.h>
typedef NSString *AVMetadataKeySpace;
typedef NSString *AVMetadataKey;
typedef NSString *AVMetadataFormat;
typedef NSString *AVMetadataIdentifier;
@interface AVMetadataItem : NSObject <NSCopying,NSMutableCopying,AVAsynchronousKeyValueLoading>
@property(nonatomic,readonly,copy) id<NSCopying,NSObject> key;
@property(nonatomic,readonly,copy) AVMetadataKeySpace keySpace;
@property(nonatomic,readonly,copy) AVMetadataIdentifier identifier;
@property(nonatomic,readonly,copy) AVMetadataKey commonKey;
@property(nonatomic,readonly,copy) id<NSCopying,NSObject> value;
@property(nonatomic,readonly,copy) NSString *dataType;
@property(nonatomic,readonly,copy) NSDictionary *extraAttributes;
@property(nonatomic,readonly,copy) NSLocale *locale;
@property(nonatomic,readonly,copy) NSString *extendedLanguageTag;
@property(nonatomic,readonly,copy) NSDate *startDate;
@property(nonatomic,readonly) CMTime time;
@property(nonatomic,readonly) CMTime duration;
@property(nonatomic,readonly,copy) NSString *stringValue;
@property(nonatomic,readonly,copy) NSNumber *numberValue;
@property(nonatomic,readonly,copy) NSData *dataValue;
@property(nonatomic,readonly,copy) NSDate *dateValue;
+ (AVMetadataIdentifier)identifierForKey:(id)key keySpace:(AVMetadataKeySpace)keySpace;
+ (id)keyForIdentifier:(AVMetadataIdentifier)identifier;
+ (AVMetadataKeySpace)keySpaceForIdentifier:(AVMetadataIdentifier)identifier;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)items withKey:(id)key keySpace:(AVMetadataKeySpace)keySpace;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)items filteredByIdentifier:(AVMetadataIdentifier)identifier;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)items withLocale:(NSLocale *)locale;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)items filteredAndSortedAccordingToPreferredLanguages:(NSArray<NSString *> *)languages;
@end
@interface AVMutableMetadataItem : AVMetadataItem
+ (instancetype)metadataItem;
@property(nonatomic,readwrite,copy) id<NSCopying,NSObject> key;
@property(nonatomic,readwrite,copy) AVMetadataKeySpace keySpace;
@property(nonatomic,readwrite,copy) AVMetadataIdentifier identifier;
@property(nonatomic,readwrite,copy) id<NSCopying,NSObject> value;
@property(nonatomic,readwrite,copy) NSString *dataType;
@property(nonatomic,readwrite,copy) NSDictionary *extraAttributes;
@property(nonatomic,readwrite,copy) NSLocale *locale;
@property(nonatomic,readwrite,copy) NSString *extendedLanguageTag;
@property(nonatomic,readwrite,copy) NSDate *startDate;
@property(nonatomic,readwrite) CMTime time;
@property(nonatomic,readwrite) CMTime duration;
@end
FOUNDATION_EXPORT AVMetadataKeySpace const AVMetadataKeySpaceiTunes;
FOUNDATION_EXPORT AVMetadataKeySpace const AVMetadataKeySpaceQuickTimeUserData;
FOUNDATION_EXPORT AVMetadataKeySpace const AVMetadataKeySpaceID3;
FOUNDATION_EXPORT AVMetadataKeySpace const AVMetadataKeySpaceISOUserData;
FOUNDATION_EXPORT AVMetadataFormat const AVMetadataFormatiTunesMetadata;
FOUNDATION_EXPORT AVMetadataFormat const AVMetadataFormatQuickTimeMetadata;
FOUNDATION_EXPORT AVMetadataFormat const AVMetadataFormatQuickTimeUserData;
FOUNDATION_EXPORT AVMetadataFormat const AVMetadataFormatID3Metadata,AVMetadataFormatISOUserData,AVMetadataFormatUnknown;
FOUNDATION_EXPORT AVMetadataIdentifier const AVMetadataIdentifierQuickTimeMetadataCreationDate,
    AVMetadataIdentifierQuickTimeMetadataMake,AVMetadataIdentifierQuickTimeMetadataModel,
    AVMetadataIdentifierQuickTimeUserDataTaggedCharacteristic,AVMetadataIdentifieriTunesMetadataCoverArt;
FOUNDATION_EXPORT AVMetadataKey const AVMetadata3GPUserDataKeyLocation,AVMetadataQuickTimeMetadataKeyAuthor,
    AVMetadataQuickTimeMetadataKeyLocationISO6709,AVMetadataQuickTimeMetadataKeyMake,AVMetadataQuickTimeMetadataKeyModel,
    AVMetadataQuickTimeMetadataKeyContentIdentifier,
    AVMetadataQuickTimeUserDataKeyCreationDate,AVMetadataQuickTimeUserDataKeyTaggedCharacteristic;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyTitle;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyCreator;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeySubject;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyPublisher;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyContributor;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyCreationDate;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyLastModifiedDate;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeySource;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyLanguage;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyRelation;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyLocation;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyMake;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyModel;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyFormat;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyIdentifier;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyAlbumName;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyAuthor;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyArtist;
FOUNDATION_EXPORT AVMetadataKey const AVMetadataCommonKeyAlbumArtist;
