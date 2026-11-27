/* SPDX-License-Identifier: MIT -- real local peer identity and disconnected session state. */
#import "PeerDiscoveryInternal.h"
#include <dispatch/dispatch.h>

static BOOL validDisplayName(NSString *name) {
    if (![name isKindOfClass:NSString.class])
        return NO;
    NSUInteger bytes = [name dataUsingEncoding:NSUTF8StringEncoding].length;
    return bytes > 0 && bytes <= 63;
}

static NSString *const archiveVersion = @"MinePeerArchiveVersion";
static NSString *const archiveDisplayName = @"MinePeerDisplayName";
static NSString *const archiveUUID = @"MinePeerUUID";

@implementation MCPeerID {
    NSString *_displayName;
    NSUUID *_identifier;
}

@synthesize displayName = _displayName;

+ (BOOL)supportsSecureCoding {
    return YES;
}
- (instancetype)init {
    return [self initWithDisplayName:nil];
}
- (instancetype)initWithDisplayName:(NSString *)displayName {
    if (!validDisplayName(displayName)) {
        [self release];
        @throw [NSException exceptionWithName:NSInvalidArgumentException
                                       reason:@"A peer display name must contain 1 to 63 UTF-8 bytes."
                                     userInfo:nil];
    }
    return [self mineInitWithDisplayName:displayName identifier:[[[NSUUID alloc] init] autorelease]];
}
- (instancetype)mineInitWithDisplayName:(NSString *)displayName identifier:(NSUUID *)identifier {
    if (!validDisplayName(displayName) || !identifier) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _displayName = [displayName copy];
        _identifier = [identifier retain];
    }
    return self;
}
- (NSUUID *)mineIdentifier {
    return _identifier;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding || [coder decodeIntegerForKey:archiveVersion] != 1) {
        [self release];
        return nil;
    }
    NSString *name = [coder decodeObjectOfClass:NSString.class forKey:archiveDisplayName];
    NSString *serialized = [coder decodeObjectOfClass:NSString.class forKey:archiveUUID];
    NSUUID *identifier = validDisplayName(name) ? [[NSUUID alloc] initWithUUIDString:serialized] : nil;
    if (!identifier) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _displayName = [name copy];
        _identifier = identifier;
    } else {
        [identifier release];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding)
        @throw [NSException exceptionWithName:NSInvalidArchiveOperationException
                                       reason:@"A peer identity requires keyed coding."
                                     userInfo:nil];
    [coder encodeInteger:1 forKey:archiveVersion];
    [coder encodeObject:_displayName forKey:archiveDisplayName];
    [coder encodeObject:_identifier.UUIDString forKey:archiveUUID];
}
- (BOOL)isEqual:(id)other {
    if (other == self)
        return YES;
    return [other isKindOfClass:MCPeerID.class] &&
           [_identifier isEqual:((MCPeerID *)other)->_identifier];
}
- (NSUInteger)hash {
    return _identifier.hash;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [self retain];
}
- (void)dealloc {
    [_displayName release];
    [_identifier release];
    [super dealloc];
}
@end

NSErrorDomain const MCErrorDomain = @"MCErrorDomain";

static NSError *sessionError(MCErrorCode code, NSString *description) {
    return [NSError errorWithDomain:MCErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

@implementation MCSession {
    MCPeerID *_myPeerID;
    NSArray *_securityIdentity;
    MCEncryptionPreference _encryptionPreference;
    __weak id<MCSessionDelegate> _delegate;
}

@synthesize myPeerID = _myPeerID, securityIdentity = _securityIdentity;
@synthesize encryptionPreference = _encryptionPreference, delegate = _delegate;

- (instancetype)init {
    return [self initWithPeer:nil];
}
- (instancetype)initWithPeer:(MCPeerID *)peer {
    return [self initWithPeer:peer securityIdentity:nil encryptionPreference:MCEncryptionRequired];
}
- (instancetype)initWithPeer:(MCPeerID *)peer
            securityIdentity:(NSArray *)securityIdentity
         encryptionPreference:(MCEncryptionPreference)encryptionPreference {
    if (![peer isKindOfClass:MCPeerID.class] ||
        (securityIdentity && ![securityIdentity isKindOfClass:NSArray.class]) ||
        encryptionPreference < MCEncryptionOptional || encryptionPreference > MCEncryptionNone) {
        [self release];
        @throw [NSException exceptionWithName:NSInvalidArgumentException
                                       reason:@"Invalid peer or session configuration."
                                     userInfo:nil];
    }
    if ((self = [super init])) {
        _myPeerID = [peer retain];
        _securityIdentity = [securityIdentity copy];
        _encryptionPreference = encryptionPreference;
    }
    return self;
}
- (NSArray<MCPeerID *> *)connectedPeers {
    return @[];
}
- (BOOL)sendData:(NSData *)data toPeers:(NSArray<MCPeerID *> *)peers
       withMode:(MCSessionSendDataMode)mode error:(NSError **)error {
    BOOL valid = [data isKindOfClass:NSData.class] && [peers isKindOfClass:NSArray.class] &&
                 peers.count && (mode == MCSessionSendDataReliable || mode == MCSessionSendDataUnreliable);
    if (valid)
        for (id peer in peers)
            if (![peer isKindOfClass:MCPeerID.class]) {
                valid = NO;
                break;
            }
    if (error)
        *error = valid ? sessionError(MCErrorNotConnected, @"The recipient is not connected.")
                       : sessionError(MCErrorInvalidParameter, @"Invalid data, peer list or delivery mode.");
    return NO;
}
- (NSProgress *)sendResourceAtURL:(NSURL *)url withName:(NSString *)name toPeer:(MCPeerID *)peer
           withCompletionHandler:(void (^)(NSError *))completion {
    if (completion) {
        NSError *error;
        if (![url isKindOfClass:NSURL.class] || ![name isKindOfClass:NSString.class] ||
            !name.length || ![peer isKindOfClass:MCPeerID.class]) {
            error = sessionError(MCErrorInvalidParameter, @"Invalid resource URL, name or peer.");
        } else if (!url.isFileURL && ![@[@"http", @"https"] containsObject:url.scheme.lowercaseString]) {
            error = sessionError(MCErrorUnsupported, @"Only file and web resource URLs are supported.");
        } else {
            error = sessionError(MCErrorNotConnected, @"The recipient is not connected.");
        }
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool { completion(error); }
        });
    }
    return nil;
}
- (void)disconnect {
    // This profile has no connected or connecting transport to tear down.
}
- (void)dealloc {
    [_myPeerID release];
    [_securityIdentity release];
    [super dealloc];
}
@end
