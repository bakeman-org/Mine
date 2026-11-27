/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
@interface NSNibConnector : NSObject <NSCoding>
@property(retain) id source, destination;
@property(copy) NSString *label;
- (void)establishConnection;
- (void)replaceObject:(id)oldObject withObject:(id)newObject;
@end
