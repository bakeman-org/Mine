/* SPDX-License-Identifier: MIT
 * Own public-API implementation: request -> local policy -> real catalog ->
 * consent -> official product review URL. Not purchases, receipts or native stars. */
#import <StoreKit/StoreKit.h>
#import "MineReviewRequest.h"
#include <math.h>
#include <stdlib.h>
static NSString *const suiteName=@"org.mine.StoreReview";
static NSTimeInterval const year=365.0*24*60*60;
static NSString *text(id value) { return [value isKindOfClass:NSString.class]?value:nil; }
static void enqueue(id target,SEL selector,id argument) {
    [NSRunLoop.mainRunLoop performSelector:selector target:target argument:argument
                                    order:0 modes:@[NSRunLoopCommonModes]];
}
@implementation MineReviewRequest {
    NSBundle *_bundle;
    NSUserDefaults *_defaults;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NSString *_identifier,*_version,*_displayName;
    BOOL _pending;
}
- (instancetype)initWithBundle:(NSBundle *)bundle defaults:(NSUserDefaults *)defaults {
    if((self=[super init])){_bundle=[bundle retain];_defaults=[defaults retain];}return self;
}
- (void)request { enqueue(self,@selector(mineRequest:),nil); }
- (NSTimeInterval)currentTime { return NSDate.date.timeIntervalSince1970; }
- (NSString *)uiUnavailableReason {
    if(!getenv("WAYLAND_DISPLAY") && !getenv("DISPLAY"))return @"no_display";
    if(!NSApp)return @"no_application";
    if(!NSApp.running)return @"application_not_running";
    if(!NSApp.active)return @"application_not_active";
    return nil;
}
- (NSURL *)lookupURLForBundle:(NSString *)identifier {
    NSURLComponents *parts=[NSURLComponents componentsWithString:@"https://itunes.apple.com/lookup"];
    parts.queryItems=@[[NSURLQueryItem queryItemWithName:@"bundleId" value:identifier],
                       [NSURLQueryItem queryItemWithName:@"entity" value:@"macSoftware"]];
    return parts.URL;
}
- (NSModalResponse)confirmReviewOfName:(NSString *)name {
    NSAlert *alert=[NSAlert alert];alert.alertStyle=NSAlertStyleInformational;
    alert.messageText=[NSString stringWithFormat:@"Review %@ on the App Store?",name];
    alert.informativeText=@"Your browser will open Apple's review page. You can choose whether to write a review.";
    [alert addButtonWithTitle:@"Open App Store"];
    [alert addButtonWithTitle:@"Not Now"];
    return [alert runModal];
}
- (BOOL)openReviewURL:(NSURL *)URL { return [NSWorkspace.sharedWorkspace openURL:URL]; }
- (NSString *)mineKey { return [@"MineStoreReview.Policy.v1." stringByAppendingString:_identifier ?: @"unknown"]; }
- (NSDictionary *)mineState { return [_defaults dictionaryForKey:[self mineKey]] ?: @{}; }
- (BOOL)mineRecord:(NSString *)reason details:(NSDictionary *)details {
    NSMutableDictionary *state=[NSMutableDictionary dictionaryWithDictionary:[self mineState]];
    state[@"lastReason"]=reason;state[@"lastRequestTime"]=@([self currentTime]);
    if(_version)state[@"lastVersion"]=_version;
    if(details)state[@"lastDetails"]=details;else[state removeObjectForKey:@"lastDetails"];
    [_defaults setObject:state forKey:[self mineKey]];
    BOOL saved=[_defaults synchronize];
    NSLog(@"[Mine StoreKit] requestReview %@: %@%@",_identifier ?: @"<unknown>",reason,saved?@"":@" (state write failed)");
    return saved;
}
- (NSString *)minePolicyReason {
    id raw=[self mineState][@"versions"];
    if(raw && ![raw isKindOfClass:NSDictionary.class])return @"invalid_policy_state";
    NSDictionary *versions=raw ?: @{};
    if(versions[_version])return @"version_already_prompted";
    NSTimeInterval cutoff=[self currentTime]-year;NSUInteger count=0;
    for(id stamp in versions.allValues){
        if(![stamp isKindOfClass:NSNumber.class] || !isfinite([stamp doubleValue]))return @"invalid_policy_state";
        if([stamp doubleValue]>=cutoff)++count;
    }
    return count>=3?@"annual_prompt_limit":nil;
}
- (void)mineRequest:(id)unused {
    (void)unused;
    if(_pending){[self mineRecord:@"request_already_pending" details:nil];return;}
    NSString *identifier=text(_bundle.bundleIdentifier),
             *version=text([_bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"])
                    ?:text([_bundle objectForInfoDictionaryKey:@"CFBundleVersion"]),
             *name=text([_bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"])
                    ?:text([_bundle objectForInfoDictionaryKey:@"CFBundleName"]);
    [_identifier release];_identifier=[identifier copy];[_version release];_version=[version copy];
    [_displayName release];_displayName=[(name ?: identifier ?: @"this app")copy];
    if(!_identifier.length){[self mineRecord:@"missing_bundle_identifier" details:nil];return;}
    if(!_version.length){[self mineRecord:@"missing_bundle_version" details:nil];return;}
    NSString *reason=[self uiUnavailableReason] ?: [self minePolicyReason];
    if(reason){[self mineRecord:reason details:nil];return;}
    NSURL *URL=[self lookupURLForBundle:_identifier];
    if(!URL){[self mineRecord:@"catalog_url_invalid" details:nil];return;}
    if(![self mineRecord:@"catalog_lookup_started" details:nil])return;
    _pending=YES;
    if(!_session){
        NSURLSessionConfiguration *config=[NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest=10;config.timeoutIntervalForResource=15;config.HTTPShouldSetCookies=NO;
        _session=[[NSURLSession sessionWithConfiguration:config]retain];
    }
    _task=[[_session dataTaskWithURL:URL completionHandler:^(NSData *data,NSURLResponse *response,NSError *error){
        NSDictionary *result=@{@"data":data ?: NSNull.null,@"response":response ?: NSNull.null,@"error":error ?: NSNull.null};
        enqueue(self,@selector(mineReceived:),result);
    }]retain];
    if(!_task){_pending=NO;[self mineRecord:@"catalog_task_unavailable" details:nil];return;}
    [_task resume];
}
- (NSURL *)mineReviewURL:(NSDictionary *)result {
    if(![text(result[@"bundleId"])isEqual:_identifier] || ![text(result[@"kind"])isEqual:@"mac-software"])
        return nil;
    id track=result[@"trackId"];
    if(![track isKindOfClass:NSNumber.class] || [track longLongValue]<=0)return nil;
    NSString *address=text(result[@"trackViewUrl"]);if(!address.length)return nil;
    NSURLComponents *parts=[NSURLComponents componentsWithString:address];
    NSString *host=parts.host.lowercaseString;
    if(![parts.scheme.lowercaseString isEqual:@"https"] ||
       !([host isEqual:@"apps.apple.com"] || [host isEqual:@"itunes.apple.com"]) ||
       parts.user.length || parts.password.length || (parts.port && parts.port.integerValue!=443))return nil;
    NSString *identifier=[NSString stringWithFormat:@"id%lld",[track longLongValue]];
    if(![parts.path.lastPathComponent isEqual:identifier])return nil;
    NSMutableArray *items=[NSMutableArray array];
    for(NSURLQueryItem *item in parts.queryItems)if(![item.name isEqual:@"action"])[items addObject:item];
    [items addObject:[NSURLQueryItem queryItemWithName:@"action" value:@"write-review"]];
    parts.queryItems=items;parts.fragment=nil;
    return parts.URL;
}
- (void)mineReceived:(NSDictionary *)reply {
    [_task release];_task=nil;
    @try {
        id error=reply[@"error"];
        if(error!=NSNull.null){[self mineRecord:@"catalog_network_error" details:@{@"code":@([error code])}];return;}
        id response=reply[@"response"];
        if(![response isKindOfClass:NSHTTPURLResponse.class]){[self mineRecord:@"catalog_response_invalid" details:nil];return;}
        NSInteger status=[response statusCode];
        if(status<200 || status>=300){[self mineRecord:@"catalog_http_error" details:@{@"status":@(status)}];return;}
        id data=reply[@"data"];
        if(![data isKindOfClass:NSData.class]){[self mineRecord:@"catalog_response_empty" details:nil];return;}
        NSError *failure=nil;
        id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:&failure];
        id results=[json isKindOfClass:NSDictionary.class]?[json objectForKey:@"results"]:nil;
        if(![results isKindOfClass:NSArray.class]){[self mineRecord:@"catalog_json_invalid" details:nil];return;}
        NSURL *review=nil;
        for(id result in results)if([result isKindOfClass:NSDictionary.class] && (review=[self mineReviewURL:result]))break;
        if(!review){[self mineRecord:@"catalog_no_matching_product" details:nil];return;}
        NSString *reason=[self uiUnavailableReason] ?: [self minePolicyReason];
        if(reason){[self mineRecord:reason details:nil];return;}
        // Persist before entering a nested modal loop, where another request
        // can be delivered. A real presentation attempt consumes this version.
        NSMutableDictionary *state=[NSMutableDictionary dictionaryWithDictionary:[self mineState]],
                            *versions=[NSMutableDictionary dictionaryWithDictionary:state[@"versions"] ?: @{}];
        versions[_version]=@([self currentTime]);state[@"versions"]=versions;
        [_defaults setObject:state forKey:[self mineKey]];
        if(![self mineRecord:@"presenting_confirmation" details:nil])return;
        NSModalResponse answer=[self confirmReviewOfName:_displayName];
        if(answer!=NSAlertFirstButtonReturn){[self mineRecord:@"user_declined" details:nil];return;}
        BOOL opened=[self openReviewURL:review];
        [self mineRecord:opened?@"official_review_opened":@"workspace_open_failed" details:@{@"productURL":review.absoluteString}];
    } @catch(NSException *exception) {
        [self mineRecord:@"presentation_or_processing_failed" details:@{@"exception":exception.name ?: @"NSException"}];
    } @finally {_pending=NO;}
}
- (void)dealloc {
    [_task cancel];[_task release];[_session invalidateAndCancel];[_session release];
    [_identifier release];[_version release];[_displayName release];[_bundle release];[_defaults release];
    [super dealloc];
}
@end
@implementation SKStoreReviewController
+ (void)requestReview {
    static MineReviewRequest *request;
    @synchronized(self){
        if(!request){NSUserDefaults *defaults=[[[NSUserDefaults alloc]initWithSuiteName:suiteName]autorelease];
            request=[[MineReviewRequest alloc]initWithBundle:NSBundle.mainBundle defaults:defaults];}
    }
    [request request];
}
@end
