/* SPDX-License-Identifier: MIT -- public peer identity and session ABI. */
#pragma once
#import <Foundation/Foundation.h>

typedef enum : NSInteger {
    MCEncryptionOptional = 0,
    MCEncryptionRequired = 1,
    MCEncryptionNone = 2
} MCEncryptionPreference;
typedef enum : NSInteger {
    MCSessionSendDataReliable = 0,
    MCSessionSendDataUnreliable = 1
} MCSessionSendDataMode;
typedef enum : NSInteger {
    MCSessionStateNotConnected = 0,
    MCSessionStateConnecting = 1,
    MCSessionStateConnected = 2
} MCSessionState;
typedef enum : NSInteger {
    MCErrorUnknown = 0,
    MCErrorNotConnected = 1,
    MCErrorInvalidParameter = 2,
    MCErrorUnsupported = 3,
    MCErrorTimedOut = 4,
    MCErrorCancelled = 5,
    MCErrorUnavailable = 6
} MCErrorCode;

FOUNDATION_EXPORT NSErrorDomain const MCErrorDomain;

@interface MCPeerID : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init __attribute__((unavailable("use initWithDisplayName:")));
- (instancetype)initWithDisplayName:(NSString *)displayName;
@property (readonly, copy) NSString *displayName;
@end

@class MCSession, NSProgress;
@protocol MCSessionDelegate <NSObject>
@optional
- (void)session:(MCSession *)session peer:(MCPeerID *)peerID didChangeState:(MCSessionState)state;
- (void)session:(MCSession *)session didReceiveData:(NSData *)data fromPeer:(MCPeerID *)peerID;
@end

@interface MCSession : NSObject
- (instancetype)init __attribute__((unavailable("use initWithPeer:")));
- (instancetype)initWithPeer:(MCPeerID *)peer;
- (instancetype)initWithPeer:(MCPeerID *)peer
            securityIdentity:(NSArray *)securityIdentity
         encryptionPreference:(MCEncryptionPreference)encryptionPreference;
@property (nonatomic, weak) id<MCSessionDelegate> delegate;
@property (readonly, retain) MCPeerID *myPeerID;
@property (readonly, copy) NSArray *securityIdentity;
@property (readonly) MCEncryptionPreference encryptionPreference;
@property (readonly, copy) NSArray<MCPeerID *> *connectedPeers;
- (BOOL)sendData:(NSData *)data toPeers:(NSArray<MCPeerID *> *)peers
       withMode:(MCSessionSendDataMode)mode error:(NSError **)error;
- (NSProgress *)sendResourceAtURL:(NSURL *)url withName:(NSString *)name toPeer:(MCPeerID *)peer
           withCompletionHandler:(void (^)(NSError *))completion;
- (void)disconnect;
@end

@class MCNearbyServiceAdvertiser, MCNearbyServiceBrowser;

@protocol MCNearbyServiceAdvertiserDelegate <NSObject>
- (void)advertiser:(MCNearbyServiceAdvertiser *)advertiser
    didReceiveInvitationFromPeer:(MCPeerID *)peer withContext:(NSData *)context
    invitationHandler:(void (^)(BOOL accept, MCSession *session))invitationHandler;
@optional
- (void)advertiser:(MCNearbyServiceAdvertiser *)advertiser didNotStartAdvertisingPeer:(NSError *)error;
@end

@interface MCNearbyServiceAdvertiser : NSObject
- (instancetype)init __attribute__((unavailable("use initWithPeer:discoveryInfo:serviceType:")));
- (instancetype)initWithPeer:(MCPeerID *)peer discoveryInfo:(NSDictionary<NSString *, NSString *> *)info
                serviceType:(NSString *)serviceType;
@property(nonatomic, weak) id<MCNearbyServiceAdvertiserDelegate> delegate;
@property(nonatomic, readonly, retain) MCPeerID *myPeerID;
@property(nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *discoveryInfo;
@property(nonatomic, readonly, copy) NSString *serviceType;
- (void)startAdvertisingPeer;
- (void)stopAdvertisingPeer;
@end

@protocol MCNearbyServiceBrowserDelegate <NSObject>
- (void)browser:(MCNearbyServiceBrowser *)browser foundPeer:(MCPeerID *)peer
                         withDiscoveryInfo:(NSDictionary<NSString *, NSString *> *)info;
- (void)browser:(MCNearbyServiceBrowser *)browser lostPeer:(MCPeerID *)peer;
@optional
- (void)browser:(MCNearbyServiceBrowser *)browser didNotStartBrowsingForPeers:(NSError *)error;
@end

@interface MCNearbyServiceBrowser : NSObject
- (instancetype)init __attribute__((unavailable("use initWithPeer:serviceType:")));
- (instancetype)initWithPeer:(MCPeerID *)peer serviceType:(NSString *)serviceType;
@property(nonatomic, weak) id<MCNearbyServiceBrowserDelegate> delegate;
@property(nonatomic, readonly, retain) MCPeerID *myPeerID;
@property(nonatomic, readonly, copy) NSString *serviceType;
- (void)startBrowsingForPeers;
- (void)stopBrowsingForPeers;
- (void)invitePeer:(MCPeerID *)peer toSession:(MCSession *)session withContext:(NSData *)context
           timeout:(NSTimeInterval)timeout;
@end
