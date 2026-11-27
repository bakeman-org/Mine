/* SPDX-License-Identifier: MIT */
#pragma once
#import <MultipeerConnectivity/MultipeerConnectivity.h>

@interface MCPeerID (MineDiscoveryIdentity)
- (instancetype)mineInitWithDisplayName:(NSString *)name identifier:(NSUUID *)identifier;
@property(nonatomic, readonly) NSUUID *mineIdentifier;
@end
