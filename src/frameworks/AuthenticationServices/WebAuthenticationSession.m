/* SPDX-License-Identifier: MIT */
#import <AuthenticationServices/ASWebAuthenticationSession.h>
#import <AuthenticationServices/ASWebAuthenticationSessionWebBrowserSessionManager.h>
#import <AppKit/NSWindow.h>
#include <Block.h>
#include <dispatch/dispatch.h>

NSErrorDomain const ASWebAuthenticationSessionErrorDomain = @"com.apple.AuthenticationServices.WebAuthenticationSession";

static NSError *sessionError(ASWebAuthenticationSessionErrorCode code) {
    return [NSError errorWithDomain:ASWebAuthenticationSessionErrorDomain code:code userInfo:nil];
}
static NSError *requestError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code
                            userInfo:@{NSLocalizedDescriptionKey: description}];
}
static BOOL isSchemeLetter(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}
static BOOL hasValidCallbackScheme(NSString *scheme) {
    if (!scheme.length || !isSchemeLetter([scheme characterAtIndex:0]))
        return NO;
    NSString *lowercaseScheme = scheme.lowercaseString;
    if ([lowercaseScheme isEqualToString:@"http"] || [lowercaseScheme isEqualToString:@"https"])
        return NO;
    for (NSUInteger i = 1; i < scheme.length; ++i) {
        unichar c = [scheme characterAtIndex:i];
        if (!isSchemeLetter(c) && !(c >= '0' && c <= '9') && c != '+' && c != '-' && c != '.')
            return NO;
    }
    return YES;
}
static BOOL hasWebAddress(NSURL *URL) {
    NSString *scheme = URL.scheme.lowercaseString;
    return URL.host.length && ([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]);
}

@implementation ASWebAuthenticationSessionWebBrowserSessionManager {
    id<ASWebAuthenticationSessionWebBrowserSessionHandling> _sessionHandler;
}
+ (ASWebAuthenticationSessionWebBrowserSessionManager *)sharedManager {
    static ASWebAuthenticationSessionWebBrowserSessionManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[ASWebAuthenticationSessionWebBrowserSessionManager alloc] init]; });
    return manager;
}
- (BOOL)wasLaunchedByAuthenticationServices { return NO; }
- (id<ASWebAuthenticationSessionWebBrowserSessionHandling>)sessionHandler {
    @synchronized(self) {
        return [[_sessionHandler retain] autorelease];
    }
}
- (void)setSessionHandler:(id<ASWebAuthenticationSessionWebBrowserSessionHandling>)handler {
    id previous;
    @synchronized(self) {
        previous = _sessionHandler;
        _sessionHandler = [handler retain];
    }
    [previous release];
}
- (void)dealloc {
    [_sessionHandler release];
    [super dealloc];
}
@end

@interface ASWebAuthenticationSessionRequest ()
- (instancetype)mineInitWithURL:(NSURL *)URL scheme:(NSString *)scheme ephemeral:(BOOL)ephemeral
    handler:(id<ASWebAuthenticationSessionWebBrowserSessionHandling>)handler
    completion:(ASWebAuthenticationSessionCompletionHandler)completion;
- (void)mineBegin;
- (void)mineCancelFromRequester;
@end

@implementation ASWebAuthenticationSessionRequest {
    id<ASWebAuthenticationSessionWebBrowserSessionHandling> _handler;
    ASWebAuthenticationSessionCompletionHandler _completion;
    BOOL _began;
}
- (instancetype)mineInitWithURL:(NSURL *)URL scheme:(NSString *)scheme ephemeral:(BOOL)ephemeral
    handler:(id<ASWebAuthenticationSessionWebBrowserSessionHandling>)handler
    completion:(ASWebAuthenticationSessionCompletionHandler)completion {
    if ((self = [super init])) {
        _URL = [URL copy];
        _callbackURLScheme = [scheme copy];
        _shouldUseEphemeralSession = ephemeral;
        _UUID = [[NSUUID UUID] retain];
        _handler = [handler retain];
        _completion = Block_copy(completion);
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [self retain];
}
- (void)mineBegin {
    @synchronized(self) {
        if (!_completion || _began)
            return;
        _began = YES;
    }
    [_handler beginHandlingWebAuthenticationSessionRequest:self];
}
- (BOOL)mineCompleteWithURL:(NSURL *)URL error:(NSError *)error {
    ASWebAuthenticationSessionCompletionHandler completion;
    @synchronized(self) {
        if (!_completion)
            return NO;
        completion = _completion;
        _completion = NULL;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        id<ASWebAuthenticationSessionRequestDelegate> delegate = self.delegate;
        @try {
            if (error) {
                if ([delegate respondsToSelector:@selector(authenticationSessionRequest:didCancelWithError:)])
                    [delegate authenticationSessionRequest:self didCancelWithError:error];
            } else if ([delegate respondsToSelector:@selector(authenticationSessionRequest:didCompleteWithCallbackURL:)]) {
                [delegate authenticationSessionRequest:self didCompleteWithCallbackURL:URL];
            }
        } @finally {
            completion(URL, error);
        }
    });
    Block_release(completion);
    return YES;
}
- (void)completeWithCallbackURL:(NSURL *)callbackURL {
    // Only a callback for this request's scheme can settle it. Callback URLs
    // are passed through verbatim, including any provider-supplied outcome.
    if ([callbackURL.scheme.lowercaseString isEqualToString:_callbackURLScheme.lowercaseString])
        [self mineCompleteWithURL:callbackURL error:nil];
}
- (void)cancelWithError:(NSError *)error {
    [self mineCompleteWithURL:nil error:error ?: sessionError(ASWebAuthenticationSessionErrorCodeCanceledLogin)];
}
- (void)mineCancelFromRequester {
    if ([self mineCompleteWithURL:nil error:sessionError(ASWebAuthenticationSessionErrorCodeCanceledLogin)] && _began)
        [_handler cancelWebAuthenticationSessionRequest:self];
}
- (void)dealloc {
    [_URL release];
    [_callbackURLScheme release];
    [_UUID release];
    [_handler release];
    if (_completion)
        Block_release(_completion);
    [super dealloc];
}
@end

@implementation ASWebAuthenticationSession {
    NSURL *_URL;
    NSString *_callbackURLScheme;
    ASWebAuthenticationSessionCompletionHandler _completion;
    ASWebAuthenticationSessionRequest *_request;
    BOOL _used;
}
- (instancetype)initWithURL:(NSURL *)URL callbackURLScheme:(NSString *)callbackURLScheme
    completionHandler:(ASWebAuthenticationSessionCompletionHandler)completionHandler {
    if ((self = [super init])) {
        _URL = [URL copy];
        _callbackURLScheme = [callbackURLScheme copy];
        if (completionHandler)
            _completion = Block_copy(completionHandler);
    }
    return self;
}
static BOOL canHandleWebSession(id<ASWebAuthenticationSessionWebBrowserSessionHandling> handler) {
    return [handler respondsToSelector:@selector(beginHandlingWebAuthenticationSessionRequest:)] &&
           [handler respondsToSelector:@selector(cancelWebAuthenticationSessionRequest:)];
}
- (BOOL)canStart {
    BOOL hasHandler = canHandleWebSession(ASWebAuthenticationSessionWebBrowserSessionManager.sharedManager.sessionHandler);
    @synchronized(self) {
        return !_used && _completion && hasWebAddress(_URL) && hasValidCallbackScheme(_callbackURLScheme) &&
               self.presentationContextProvider && hasHandler;
    }
}
- (void)mineFinishWithURL:(NSURL *)URL error:(NSError *)error {
    ASWebAuthenticationSessionCompletionHandler completion;
    ASWebAuthenticationSessionRequest *request;
    @synchronized(self) {
        completion = _completion;
        _completion = NULL;
        request = _request;
        _request = nil;
    }
    [request release];
    if (completion) {
        @try {
            completion(URL, error);
        } @finally {
            Block_release(completion);
        }
    }
}
- (BOOL)start {
    id<ASWebAuthenticationPresentationContextProviding> context = self.presentationContextProvider;
    id<ASWebAuthenticationSessionWebBrowserSessionHandling> handler =
        ASWebAuthenticationSessionWebBrowserSessionManager.sharedManager.sessionHandler;
    BOOL hasHandler = canHandleWebSession(handler);
    NSError *failure = nil;
    ASWebAuthenticationSessionRequest *request = nil;
    @synchronized(self) {
        if (_used || !_completion)
            return NO;
        _used = YES;
        if (!hasWebAddress(_URL) || !hasValidCallbackScheme(_callbackURLScheme)) {
            failure = requestError(NSURLErrorBadURL, @"The session requires a web URL and a custom callback URL scheme.");
        } else if (!context) {
            failure = sessionError(ASWebAuthenticationSessionErrorCodePresentationContextNotProvided);
        } else if (!hasHandler) {
            failure = requestError(NSURLErrorUnsupportedURL, @"No browser authentication handler is registered.");
        } else {
            request = _request = [[ASWebAuthenticationSessionRequest alloc] mineInitWithURL:_URL
                scheme:_callbackURLScheme ephemeral:self.prefersEphemeralWebBrowserSession handler:handler
                completion:^(NSURL *callbackURL, NSError *error) {
                    [self mineFinishWithURL:callbackURL error:error];
                }];
            [request retain];
        }
    }
    if (failure) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self mineFinishWithURL:nil error:failure]; });
        return NO;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *anchor = [context respondsToSelector:@selector(presentationAnchorForWebAuthenticationSession:)]
            ? [context presentationAnchorForWebAuthenticationSession:self] : nil;
        if ([anchor isKindOfClass:NSWindow.class])
            [request mineBegin];
        else
            [request cancelWithError:sessionError(ASWebAuthenticationSessionErrorCodePresentationContextInvalid)];
    });
    [request release];
    return YES;
}
- (void)cancel {
    ASWebAuthenticationSessionRequest *request;
    @synchronized(self) {
        _used = YES;
        request = [_request retain];
    }
    if (request) {
        dispatch_async(dispatch_get_main_queue(), ^{ [request mineCancelFromRequester]; });
        [request release];
    }
}
- (void)dealloc {
    [_URL release];
    [_callbackURLScheme release];
    [_request release];
    if (_completion)
        Block_release(_completion);
    [super dealloc];
}
@end
