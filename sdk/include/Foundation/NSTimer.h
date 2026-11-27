/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDate.h>
@interface NSTimer : NSObject
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds
                            target:(id)target
                          selector:(SEL)selector
                          userInfo:(id)info
                           repeats:(BOOL)repeats;
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds
                                     target:(id)target
                                   selector:(SEL)selector
                                   userInfo:(id)info
                                    repeats:(BOOL)repeats;
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)seconds
                          target:(id)target
                        selector:(SEL)selector
                        userInfo:(id)info
                         repeats:(BOOL)repeats;
#if __has_feature(blocks)
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)seconds
                           repeats:(BOOL)repeats
                             block:(void (^)(NSTimer *))block;
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)seconds
                                    repeats:(BOOL)repeats
                                      block:(void (^)(NSTimer *))block;
- (instancetype)initWithFireDate:(NSDate *)date
                        interval:(NSTimeInterval)seconds
                         repeats:(BOOL)repeats
                           block:(void (^)(NSTimer *))block;
#endif
- (void)fire;
- (void)invalidate;
@property(readonly, getter=isValid) BOOL valid;
@property(copy) NSDate *fireDate;
@property NSTimeInterval tolerance;
@property(readonly) NSTimeInterval timeInterval;
@property(readonly, retain) id userInfo;
@end
