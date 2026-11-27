/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSController.h>
@interface NSUserDefaultsController : NSController
+ (NSUserDefaultsController *)sharedUserDefaultsController;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults initialValues:(NSDictionary *)values;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(readonly,retain) NSUserDefaults *defaults;
@property(readonly,retain) id values;
@property(nonatomic,copy) NSDictionary *initialValues;
@property(nonatomic) BOOL appliesImmediately;
@property(readonly) BOOL hasUnappliedChanges;
- (void)save:(id)sender;
- (void)revert:(id)sender;
- (void)revertToInitialValues:(id)sender;
@end
