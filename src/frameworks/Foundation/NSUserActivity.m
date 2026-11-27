/* SPDX-License-Identifier: MIT -- in-process continuation activity and state restoration. */
#import <Foundation/Foundation.h>
NSString *const NSUserActivityTypeBrowsingWeb=@"NSUserActivityTypeBrowsingWeb";
static __weak NSUserActivity *current;
@implementation NSUserActivity {
    BOOL _invalid;
}
- (instancetype)initWithActivityType:(NSString *)type {
    if(![type isKindOfClass:NSString.class] || !type.length){[self release];return nil;}
    if((self=[super init])){
        _activityType=[type copy];_eligibleForHandoff=YES;_needsSave=YES;
    }
    return self;
}
+ (NSUserActivity *)currentUserActivity {
    @synchronized(NSUserActivity.class){return [[current retain] autorelease];}
}
- (void)addUserInfoEntriesFromDictionary:(NSDictionary *)entries {
    if(!entries)return;
    @synchronized(self){
        NSMutableDictionary *merged=[NSMutableDictionary dictionaryWithDictionary:self.userInfo ?: @{}];
        [merged addEntriesFromDictionary:entries];self.userInfo=merged;self.needsSave=YES;
    }
}
- (void)becomeCurrent {
    @synchronized(NSUserActivity.class){if(_invalid)return;current=self;}
    id<NSUserActivityDelegate> delegate=self.delegate;
    if(self.needsSave && [delegate respondsToSelector:@selector(userActivityWillSave:)]) {
        self.needsSave=NO;[delegate userActivityWillSave:self];
    }
}
- (void)resignCurrent { @synchronized(NSUserActivity.class){if(current==self)current=nil;} }
- (void)invalidate { @synchronized(NSUserActivity.class){_invalid=YES;if(current==self)current=nil;} }
- (void)dealloc {
    [_activityType release];[_title release];[_persistentIdentifier release];[_userInfo release];
    [_webpageURL release];[_referrerURL release];[_expirationDate release];[_requiredUserInfoKeys release];[_keywords release];
    [super dealloc];
}
@end
