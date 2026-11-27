/* SPDX-License-Identifier: MIT */
#import "WKURLSchemeTaskInternal.h"
#import <Foundation/NSException.h>
#import <Foundation/NSError.h>
#import <Foundation/NSThread.h>
#include <Block.h>
#include <dispatch/dispatch.h>

static void taskException(NSString *reason) __attribute__((noreturn));
static void taskException(NSString *reason) {
    @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:reason userInfo:nil];
}

static void onMainThread(void (^action)(void)) {
    if ([NSThread isMainThread]) {
        action();
        return;
    }
    __block id exception = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        @try {
            action();
        } @catch (id caught) {
            exception = [caught retain];
        }
    });
    if (exception)
        @throw [exception autorelease];
}

@implementation MineWKURLSchemeTask {
    MineWKSchemeReply _completion;
    NSURLResponse *_response;
    NSMutableData *_body;
}
- (instancetype)initWithRequest:(NSURLRequest *)request handler:(id<WKURLSchemeHandler>)handler
                      completion:(MineWKSchemeReply)completion {
    if ((self = [super init])) {
        _request = [request copy];
        _handler = [handler retain];
        _completion = Block_copy(completion);
    }
    return self;
}
- (void)mineStop {
    if (_completion) {
        Block_release(_completion);
        _completion = NULL;
    }
    [_response release];
    _response = nil;
    [_body release];
    _body = nil;
}
- (void)complete:(uint32_t)operation body:(NSData *)body {
    MineWKSchemeReply completion = Block_copy(_completion);
    [self mineStop];
    @try {
        completion(operation, body);
    } @finally {
        Block_release(completion);
    }
}
- (void)requireActive {
    if (!_completion)
        taskException(@"Custom URL scheme task has already completed or stopped");
}
- (void)failWithMessage:(NSString *)message {
    NSData *body = [message dataUsingEncoding:NSUTF8StringEncoding];
    if (!body.length || body.length > MINE_WEB_MAX_BYTES)
        body = [@"Custom URL scheme request failed" dataUsingEncoding:NSUTF8StringEncoding];
    [self complete:MINE_WEB_SCHEME_FAIL body:body];
}
- (void)didReceiveResponse:(NSURLResponse *)response {
    onMainThread(^{
        [self requireActive];
        if (_body)
            taskException(@"Custom URL scheme task has already received data");
        if (!response)
            taskException(@"Custom URL scheme task needs a response");
        NSURLResponse *copy = [response copy];
        [_response release];
        _response = copy;
    });
}
- (void)didReceiveData:(NSData *)data {
    onMainThread(^{
        [self requireActive];
        if (!_response || !data)
            taskException(@"Custom URL scheme task needs a response before data");
        if (data.length > MINE_WEB_MAX_BYTES - _body.length) {
            [self failWithMessage:@"Custom URL scheme response exceeds the session size limit"];
            return;
        }
        if (!_body)
            _body = [[NSMutableData alloc] init];
        [_body appendData:data];
    });
}
- (void)didFinish {
    onMainThread(^{
        [self requireActive];
        if (!_response)
            taskException(@"Custom URL scheme task needs a response before finishing");
        long long expected = _response.expectedContentLength;
        if (expected >= 0 && (uint64_t)expected != _body.length) {
            [self failWithMessage:@"Custom URL scheme response length does not match its data"];
            return;
        }
        NSString *type = _response.MIMEType ?: @"application/octet-stream";
        if (_response.textEncodingName.length)
            type = [NSString stringWithFormat:@"%@; charset=%@", type, _response.textEncodingName];
        NSData *contentType = [type dataUsingEncoding:NSUTF8StringEncoding];
        NSInteger status = [_response isKindOfClass:[NSHTTPURLResponse class]] ?
            [(NSHTTPURLResponse *)_response statusCode] : 200;
        if (!contentType.length || contentType.length > MINE_WEB_SESSION_MAX_NAME ||
            [type rangeOfString:@"\r"].location != NSNotFound || [type rangeOfString:@"\n"].location != NSNotFound ||
            status < 200 || status > 599) {
            [self failWithMessage:@"Invalid custom URL scheme response metadata"];
            return;
        }
        struct mine_web_scheme_response prefix = {(uint32_t)contentType.length, (uint32_t)status};
        NSMutableData *payload = [NSMutableData dataWithCapacity:sizeof(prefix) + contentType.length + _body.length];
        [payload appendBytes:&prefix length:sizeof(prefix)];
        [payload appendData:contentType];
        if (_body)
            [payload appendData:_body];
        [self complete:MINE_WEB_SCHEME_FINISH body:payload];
    });
}
- (void)didFailWithError:(NSError *)error {
    onMainThread(^{
        [self requireActive];
        [self failWithMessage:error.localizedFailureReason ?: error.localizedDescription];
    });
}
- (void)dealloc {
    [self mineStop];
    [_request release];
    [_handler release];
    [super dealloc];
}
@end
