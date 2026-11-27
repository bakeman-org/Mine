/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSBundle.h>
#import <Foundation/NSCoder.h>
typedef NSString *NSNibName;
FOUNDATION_EXPORT NSString *const NSNibOwner, *const NSNibTopLevelObjects;
@interface NSNib : NSObject
- (instancetype)initWithCoder:(NSCoder *)coder;
- (instancetype)initWithNibNamed:(NSNibName)name bundle:(NSBundle *)bundle;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithNibData:(NSData *)data bundle:(NSBundle *)bundle;
- (BOOL)instantiateWithOwner:(id)owner topLevelObjects:(NSArray **)objects;
- (BOOL)instantiateNibWithOwner:(id)owner topLevelObjects:(NSArray **)objects;
- (BOOL)instantiateNibWithExternalNameTable:(NSDictionary *)externalNameTable;
@end
@interface NSBundle (NSNibLoading)
+ (BOOL)loadNibNamed:(NSNibName)name owner:(id)owner;
+ (BOOL)loadNibFile:(NSString *)path
    externalNameTable:(NSDictionary *)names
             withZone:(NSZone *)zone;
- (BOOL)loadNibNamed:(NSNibName)name owner:(id)owner topLevelObjects:(NSArray **)objects;
@end
@interface NSObject (NSNibAwaking)
- (void)awakeFromNib;
@end
