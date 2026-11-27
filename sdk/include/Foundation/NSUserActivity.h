/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSURL.h>
@class NSUserActivity;
FOUNDATION_EXPORT NSString *const NSUserActivityTypeBrowsingWeb;
@protocol NSUserActivityDelegate <NSObject>
@optional
- (void)userActivityWillSave:(NSUserActivity *)activity;
- (void)userActivityWasContinued:(NSUserActivity *)activity;
@end
@interface NSUserActivity : NSObject
- (instancetype)initWithActivityType:(NSString *)activityType;
@property(class, readonly) NSUserActivity *currentUserActivity;
@property(readonly, copy) NSString *activityType;
@property(copy) NSString *title, *persistentIdentifier;
@property(copy) NSDictionary *userInfo;
@property(copy) NSURL *webpageURL, *referrerURL;
@property(copy) NSDate *expirationDate;
@property(copy) NSSet *requiredUserInfoKeys, *keywords;
@property(getter=isEligibleForHandoff) BOOL eligibleForHandoff;
@property(getter=isEligibleForSearch) BOOL eligibleForSearch;
@property(getter=isEligibleForPublicIndexing) BOOL eligibleForPublicIndexing;
@property(getter=isEligibleForPrediction) BOOL eligibleForPrediction;
@property BOOL needsSave;
@property(weak) id<NSUserActivityDelegate> delegate;
- (void)addUserInfoEntriesFromDictionary:(NSDictionary *)entries;
- (void)becomeCurrent;
- (void)resignCurrent;
- (void)invalidate;
@end
