/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@interface TKTokenWatcher : NSObject
@property(readonly,copy) NSArray<NSString *> *tokenIDs;
- (instancetype)initWithInsertionHandler:(void (^)(NSString *))handler;
- (void)setInsertionHandler:(void (^)(NSString *))handler;
- (void)addRemovalHandler:(void (^)(NSString *))handler forTokenID:(NSString *)identifier;
@end
