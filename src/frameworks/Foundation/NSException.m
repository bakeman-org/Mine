/* SPDX-License-Identifier: MIT */
#import <Foundation/NSDictionary.h>
#import <Foundation/NSException.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSNumber.h>
#import <objc/objc-exception.h>
#include <execinfo.h>
#include <stdint.h>
#include <string.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
NSExceptionName const NSInvalidArgumentException = @"NSInvalidArgumentException";
NSExceptionName const NSRangeException = @"NSRangeException";
NSExceptionName const NSInternalInconsistencyException = @"NSInternalInconsistencyException";
NSExceptionName const NSGenericException = @"NSGenericException";
NSExceptionName const NSParseErrorException = @"NSParseErrorException";
NSExceptionName const NSMallocException = @"NSMallocException";
@interface NSException (MineCallStack)
- (void)mineCaptureCallStack;
@end
static objc_exception_preprocessor previousExceptionPreprocessor;
static id prepareException(id exception) {
    if (previousExceptionPreprocessor) exception = previousExceptionPreprocessor(exception);
    if ([exception isKindOfClass:NSException.class]) [(NSException *)exception mineCaptureCallStack];
    return exception;
}
@implementation NSException {
    void **_callStack;
    NSUInteger _callStackCount;
    BOOL _capturedCallStack;
    NSArray *_stackSymbols, *_stackAddresses;
}
+ (void)load {
    previousExceptionPreprocessor = objc_setExceptionPreprocessor(prepareException);
}
@synthesize name = _name, reason = _reason, userInfo = _userInfo;
+ (instancetype)exceptionWithName:(NSExceptionName)name
                           reason:(NSString *)reason
                         userInfo:(NSDictionary *)info {
    return [[[self alloc] initWithName:name reason:reason userInfo:info] autorelease];
}
+ (void)raise:(NSExceptionName)name format:(NSString *)format, ... {
    va_list arguments;va_start(arguments,format);
    @try {[self raise:name format:format arguments:arguments];}
    @finally {va_end(arguments);}
    __builtin_unreachable();
}
+ (void)raise:(NSExceptionName)name format:(NSString *)format arguments:(va_list)arguments {
    NSString *reason=[[[NSString alloc]initWithFormat:format arguments:arguments]autorelease];
    [[self exceptionWithName:name reason:reason userInfo:nil]raise];
}
- (instancetype)initWithName:(NSExceptionName)name
                      reason:(NSString *)reason
                    userInfo:(NSDictionary *)info {
    if ((self = [super init])) {
        _name = [name copy];
        _reason = [reason copy];
        _userInfo = [info copy];
        if(getenv("MINE_TRACE_EXCEPTIONS")) {
            fprintf(stderr,"mine: exception %s: %s\n",_name.UTF8String,_reason.UTF8String);
            if (getenv("MINE_TRACE_EXCEPTION_STACKS")) {
                void *frames[32];
                int n = backtrace(frames, 32);
                char **syms = backtrace_symbols(frames, n);
                if (syms) {
                    for (int i = 0; i < n; ++i)
                        fprintf(stderr, "  #%d %s\n", i, syms[i]);
                    free(syms);
                }
            }
        }
    }
    return self;
}
- (NSString *)description {
    return _reason ?: _name;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)raise {
    @throw self;
}
- (void)mineCaptureCallStack {
    @synchronized(self) {
        // Preserve the original throw site across catch/rethrow. Capturing raw
        // PCs here also avoids symbol lookup and object allocation while the
        // unwinder is preparing an exception.
        if (_capturedCallStack) return;
        _capturedCallStack = YES;
        void *frames[128];
        int count = backtrace(frames,128);
        const int skip = 2; // this method and the exception preprocessor
        if (count <= skip) return;
        _callStack = malloc((count-skip)*sizeof(void *));
        if (_callStack) {
            _callStackCount = count-skip;
            memcpy(_callStack,frames+skip,_callStackCount*sizeof(void *));
        }
    }
}
- (NSArray *)callStackReturnAddresses {
    @synchronized(self) {
        if (!_capturedCallStack) return nil;
        if (!_stackAddresses) {
            NSMutableArray *addresses = [NSMutableArray arrayWithCapacity:_callStackCount];
            for (NSUInteger i=0;i<_callStackCount;++i)
                [addresses addObject:[NSNumber numberWithUnsignedLongLong:(uintptr_t)_callStack[i]]];
            _stackAddresses = [addresses copy];
        }
        return [[_stackAddresses retain] autorelease];
    }
}
- (NSArray *)callStackSymbols {
    @synchronized(self) {
        if (!_capturedCallStack) return nil;
        if (!_stackSymbols) {
            NSMutableArray *symbols = [NSMutableArray arrayWithCapacity:_callStackCount];
            char **names = backtrace_symbols(_callStack,(int)_callStackCount);
            @try {
                for (NSUInteger i=0;names && i<_callStackCount;++i)
                    [symbols addObject:[NSString stringWithUTF8String:names[i]]];
                _stackSymbols = [symbols copy];
            } @finally { free(names); }
        }
        return [[_stackSymbols retain] autorelease];
    }
}
- (void)dealloc {
    free(_callStack);
    [_stackSymbols release];
    [_stackAddresses release];
    [_name release];
    [_reason release];
    [_userInfo release];
    [super dealloc];
}
@end

NSString *const NSAssertionHandlerKey=@"NSAssertionHandler";
@implementation NSAssertionHandler
+ (NSAssertionHandler *)currentHandler {
    NSMutableDictionary *dict=NSThread.currentThread.threadDictionary;
    NSAssertionHandler *handler=dict[NSAssertionHandlerKey];
    if(!handler){handler=[[[self alloc] init] autorelease];dict[NSAssertionHandlerKey]=handler;}
    return handler;
}
- (void)handleFailureInMethod:(SEL)selector object:(id)object file:(NSString *)file
                  lineNumber:(NSInteger)line description:(NSString *)format, ... {
    va_list args;va_start(args,format);
    NSString *message=[[[NSString alloc] initWithFormat:format arguments:args] autorelease];va_end(args);
    NSString *reason=[NSString stringWithFormat:@"%@ (%@:%ld): %@",NSStringFromSelector(selector),file,line,message];
    @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:reason userInfo:nil];
}
- (void)handleFailureInFunction:(NSString *)function file:(NSString *)file
                    lineNumber:(NSInteger)line description:(NSString *)format, ... {
    va_list args;va_start(args,format);
    NSString *message=[[[NSString alloc] initWithFormat:format arguments:args] autorelease];va_end(args);
    NSString *reason=[NSString stringWithFormat:@"%@ (%@:%ld): %@",function,file,line,message];
    @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:reason userInfo:nil];
}
@end
