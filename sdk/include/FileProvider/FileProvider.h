/* SPDX-License-Identifier: MIT -- FileProvider public API surface. */
#pragma once
#import <Foundation/Foundation.h>

typedef NSString *NSFileProviderDomainIdentifier;
typedef NSString *NSFileProviderItemIdentifier;
typedef NSData *NSFileProviderSyncAnchor;
typedef NSData *NSFileProviderPage;

FOUNDATION_EXPORT NSErrorDomain const NSFileProviderErrorDomain;
FOUNDATION_EXPORT NSFileProviderItemIdentifier const NSFileProviderRootContainerItemIdentifier;
FOUNDATION_EXPORT NSFileProviderItemIdentifier const NSFileProviderWorkingSetContainerItemIdentifier;
FOUNDATION_EXPORT NSFileProviderItemIdentifier const NSFileProviderTrashContainerItemIdentifier;
FOUNDATION_EXPORT NSNotificationName const NSFileProviderDomainDidChange;

typedef NS_ENUM(NSInteger, NSFileProviderErrorCode) {
    NSFileProviderErrorNotAuthenticated = -1000,
    NSFileProviderErrorFilenameCollision = -1001,
    NSFileProviderErrorSyncAnchorExpired = -1002,
    NSFileProviderErrorPageExpired = -1002,
    NSFileProviderErrorInsufficientQuota = -1003,
    NSFileProviderErrorServerUnreachable = -1004,
    NSFileProviderErrorNoSuchItem = -1005,
    NSFileProviderErrorVersionOutOfDate = -1006,
    NSFileProviderErrorDirectoryNotEmpty = -1007,
    NSFileProviderErrorProviderNotFound = -2001,
    NSFileProviderErrorProviderTranslocated = -2002,
    NSFileProviderErrorOlderExtensionVersionRunning = -2003,
    NSFileProviderErrorNewerExtensionVersionFound = -2004,
    NSFileProviderErrorCannotSynchronize = -2005,
    NSFileProviderErrorNonEvictableChildren = -2006,
    NSFileProviderErrorUnsyncedEdits = -2007,
    NSFileProviderErrorNonEvictable = -2008,
};

typedef NS_OPTIONS(NSUInteger, NSFileProviderItemCapabilities) {
    NSFileProviderItemCapabilitiesAllowsReading = 1 << 0,
    NSFileProviderItemCapabilitiesAllowsWriting = 1 << 1,
    NSFileProviderItemCapabilitiesAllowsReparenting = 1 << 2,
    NSFileProviderItemCapabilitiesAllowsRenaming = 1 << 3,
    NSFileProviderItemCapabilitiesAllowsTrashing = 1 << 4,
    NSFileProviderItemCapabilitiesAllowsDeleting = 1 << 5,
    NSFileProviderItemCapabilitiesAllowsEvicting = 1 << 6,
    NSFileProviderItemCapabilitiesAllowsAll =
        NSFileProviderItemCapabilitiesAllowsReading |
        NSFileProviderItemCapabilitiesAllowsWriting |
        NSFileProviderItemCapabilitiesAllowsReparenting |
        NSFileProviderItemCapabilitiesAllowsRenaming |
        NSFileProviderItemCapabilitiesAllowsTrashing |
        NSFileProviderItemCapabilitiesAllowsDeleting,
};

@interface NSFileProviderItemVersion : NSObject <NSSecureCoding>
@property (class, readonly, nonatomic) NSData *beforeFirstSyncComponent;
@property (readonly, nonatomic) NSData *contentVersion;
@property (readonly, nonatomic) NSData *metadataVersion;
- (instancetype)initWithContentVersion:(NSData *)contentVersion metadataVersion:(NSData *)metadataVersion;
@end

@protocol NSFileProviderItem <NSObject>
@property (readonly, copy, nonatomic) NSFileProviderItemIdentifier itemIdentifier;
@property (readonly, copy, nonatomic) NSFileProviderItemIdentifier parentItemIdentifier;
@property (readonly, copy, nonatomic) NSString *filename;
@optional
@property (readonly, copy, nonatomic, nullable) NSNumber *documentSize;
@property (readonly, copy, nonatomic, nullable) NSDate *creationDate;
@property (readonly, copy, nonatomic, nullable) NSDate *contentModificationDate;
@property (readonly, strong, nonatomic, nullable) NSFileProviderItemVersion *itemVersion;
@property (readonly, nonatomic) NSFileProviderItemCapabilities capabilities;
@end

@interface NSFileProviderDomain : NSObject <NSSecureCoding>
@property (readonly, copy) NSFileProviderDomainIdentifier identifier;
@property (readonly, copy) NSString *displayName;
@property (readonly, copy) NSString *pathRelativeToDocumentStorage;
@property (getter=isDisconnected) BOOL disconnected;
@property (getter=isUserEnabled) BOOL userEnabled;
@property (getter=isHidden) BOOL hidden;
@property (copy, nullable) NSData *backingStoreIdentity;
- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier displayName:(NSString *)displayName;
- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier
                       displayName:(NSString *)displayName
     pathRelativeToDocumentStorage:(NSString *)pathRelativeToDocumentStorage;
@end

@interface NSFileProviderManager : NSObject
@property (class, readonly, strong) NSFileProviderManager *defaultManager;
@property (readonly, nonatomic) NSString *providerIdentifier;
@property (readonly, nonatomic) NSURL *documentStorageURL;
@property (readonly, strong, nullable) NSFileProviderDomain *domain;
+ (nullable instancetype)managerForDomain:(NSFileProviderDomain *)domain;
+ (void)addDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError * _Nullable error))completionHandler;
+ (void)removeDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError * _Nullable error))completionHandler;
+ (void)removeAllDomainsWithCompletionHandler:(void (^)(NSError * _Nullable error))completionHandler;
+ (void)getDomainsWithCompletionHandler:(void (^)(NSArray<NSFileProviderDomain *> *domains, NSError * _Nullable error))completionHandler;
+ (void)getIdentifierForUserVisibleFileAtURL:(NSURL *)url
                           completionHandler:(void (^)(NSFileProviderItemIdentifier _Nullable itemIdentifier,
                                                       NSFileProviderDomainIdentifier _Nullable domainIdentifier,
                                                       NSError * _Nullable error))completionHandler;
- (void)signalEnumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)containerItemIdentifier
                                 completionHandler:(void (^)(NSError * _Nullable error))completion;
- (void)getUserVisibleURLForItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
                         completionHandler:(void (^)(NSURL * _Nullable userVisibleFile, NSError * _Nullable error))completionHandler;
- (nullable NSURL *)temporaryDirectoryURLWithError:(NSError **)error;
- (void)evictItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
              completionHandler:(void (^)(NSError * _Nullable error))completionHandler;
- (NSArray<id<NSFileProviderItem>> *)enumeratedItemsInContainer:(NSFileProviderItemIdentifier)containerItemIdentifier
                                                          error:(NSError **)error;
@end

@interface NSFileProviderExtension : NSObject
@property (readonly, nonatomic, strong, nullable) NSFileProviderDomain *domain;
- (nullable NSURL *)URLForItemWithPersistentIdentifier:(NSFileProviderItemIdentifier)identifier;
- (nullable NSFileProviderItemIdentifier)persistentIdentifierForItemAtURL:(NSURL *)url;
- (nullable id<NSFileProviderItem>)itemForIdentifier:(NSFileProviderItemIdentifier)identifier error:(NSError **)error;
@end
