/* SPDX-License-Identifier: MIT -- real POSIX mutex/condition semantics. */
#import <Foundation/Foundation.h>
#import <Foundation/NSLock.h>
#import "FoundationPrivate.h"
#include <pthread.h>
#include <errno.h>
#include <limits.h>
#include <math.h>
static void checked(int error,NSString *reason){if(error)mineRaise(NSInternalInconsistencyException,reason);}
@implementation NSCondition {
 pthread_mutex_t _mutex,_nameMutex;pthread_cond_t _condition;BOOL _mutexReady,_conditionReady,_nameReady;NSString *_conditionName;
}
- (instancetype)init{if((self=[super init])){int error=pthread_mutex_init(&_mutex,NULL);if(!error){_mutexReady=YES;error=pthread_cond_init(&_condition,NULL);}if(!error){_conditionReady=YES;error=pthread_mutex_init(&_nameMutex,NULL);}if(error){[self release];return nil;}_nameReady=YES;}return self;}
- (void)lock{checked(pthread_mutex_lock(&_mutex),@"Condition lock failed");}
- (void)unlock{checked(pthread_mutex_unlock(&_mutex),@"Condition unlock failed");}
- (void)wait{checked(pthread_cond_wait(&_condition,&_mutex),@"Condition wait failed");}
- (BOOL)waitUntilDate:(NSDate *)date{double seconds=date.timeIntervalSince1970;if(!isfinite(seconds)||seconds<0)return NO;struct timespec limit;if(seconds>=(double)LONG_MAX){limit.tv_sec=LONG_MAX;limit.tv_nsec=999999999;}else{limit.tv_sec=(long)seconds;limit.tv_nsec=(long)((seconds-limit.tv_sec)*1e9);}int error=pthread_cond_timedwait(&_condition,&_mutex,&limit);if(error==ETIMEDOUT)return NO;checked(error,@"Condition timed wait failed");return YES;}
- (void)signal{checked(pthread_cond_signal(&_condition),@"Condition signal failed");}
- (void)broadcast{checked(pthread_cond_broadcast(&_condition),@"Condition broadcast failed");}
- (NSString *)name{checked(pthread_mutex_lock(&_nameMutex),@"Condition name lock failed");NSString *copy=[_conditionName retain];checked(pthread_mutex_unlock(&_nameMutex),@"Condition name unlock failed");return [copy autorelease];}
- (void)setName:(NSString *)name{NSString *copy=[name copy];checked(pthread_mutex_lock(&_nameMutex),@"Condition name lock failed");NSString *old=_conditionName;_conditionName=copy;checked(pthread_mutex_unlock(&_nameMutex),@"Condition name unlock failed");[old release];}
- (void)dealloc{if(_conditionReady)checked(pthread_cond_destroy(&_condition),@"Destroying an active condition wait");if(_mutexReady)checked(pthread_mutex_destroy(&_mutex),@"Destroying an active condition lock");if(_nameReady)checked(pthread_mutex_destroy(&_nameMutex),@"Destroying an active condition name lock");[_conditionName release];[super dealloc];}
@end
