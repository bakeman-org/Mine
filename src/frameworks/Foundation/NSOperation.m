/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSOperation.h>
#import <Foundation/NSInvocation.h>
#import <Foundation/NSValue.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSThread.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <string.h>
extern int mine_pthread_set_qos_class_np(pthread_t,qos_class_t,int);

/* One dependency can release work on several queues. The mutex protects the
 * dependency graph, queue membership and runnable counts in one transaction.
 * User operations and completion handlers always execute outside it. */
static pthread_mutex_t stateLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t stateChanged = PTHREAD_COND_INITIALIZER;
static NSMutableArray *liveQueues;
static NSOperationQueue *mainQueue;
static pthread_key_t executingQueue;
static pthread_key_t executingScope;
static uint64_t qosWalk;
NSString *const NSInvocationOperationCancelledException = @"NSInvocationOperationCancelledException";
NSString *const NSInvocationOperationVoidResultException = @"NSInvocationOperationVoidResultException";
static pthread_once_t setupOnce = PTHREAD_ONCE_INIT;
typedef enum { Pending, Running, Finished } OperationState;
typedef struct OperationThreadScope {
    NSOperation *operation;
    pthread_t thread;
    qos_class_t saved;
    int relative;
    BOOL mainThread;
    struct OperationThreadScope *parent,*child,*next;
} OperationThreadScope;
@interface NSOperation () {
  @package
    OperationState _state;
    BOOL _cancelled, _claimed;
    NSMutableArray *_dependencies;
    void (^_completion)(void);
    NSOperationQueue *_owner;
    NSQualityOfService _quality;
    BOOL _explicitQuality;
    qos_class_t _inferredQuality,_effectiveQuality,_qualityFloor;
    uint64_t _qualityWalk;
    OperationThreadScope *_threadScopes;
}
@end
@interface NSOperationQueue () {
  @package
    NSMutableArray *_jobs;
    NSInteger _parallelism;
    NSUInteger _active;
    BOOL _suspended;
    NSString *_name;
    NSQualityOfService _quality;
    BOOL _explicitQuality;
    qos_class_t _qualityFloor;
}
@end
static void setup(void) {
    pthread_key_create(&executingQueue, NULL);
    pthread_key_create(&executingScope,NULL);
    liveQueues = [NSMutableArray new];
    mainQueue = [NSOperationQueue new];
    mainQueue->_parallelism = 1;
    mainQueue->_quality=NSQualityOfServiceUserInteractive;
    mainQueue->_explicitQuality=YES;
    mainQueue->_qualityFloor=QOS_CLASS_USER_INTERACTIVE;
}
static qos_class_t nativeQuality(NSQualityOfService value) {
    return value==NSQualityOfServiceDefault ? QOS_CLASS_DEFAULT : (qos_class_t)value;
}
static void checkQuality(NSQualityOfService value) {
    if (value!=NSQualityOfServiceDefault && value!=NSQualityOfServiceBackground &&
        value!=NSQualityOfServiceUtility && value!=NSQualityOfServiceUserInitiated &&
        value!=NSQualityOfServiceUserInteractive)
        mineRaise(NSInvalidArgumentException,@"Invalid quality of service");
}
static qos_class_t greaterQuality(qos_class_t a,qos_class_t b) { return a>b?a:b; }
static qos_class_t contextQuality(void) {
    OperationThreadScope *scope=pthread_getspecific(executingScope);
    if (scope) {
        pthread_mutex_lock(&stateLock);
        qos_class_t value=scope->operation->_effectiveQuality;
        pthread_mutex_unlock(&stateLock);
        return value;
    }
    if (pthread_main_np()) return QOS_CLASS_USER_INITIATED;
    qos_class_t value=qos_class_self();
    return value==QOS_CLASS_UNSPECIFIED ? QOS_CLASS_BACKGROUND : value;
}
static qos_class_t desiredQualityLocked(NSOperation *operation) {
    qos_class_t value=operation->_explicitQuality ? nativeQuality(operation->_quality) :
        operation->_owner && operation->_owner->_explicitQuality ? operation->_owner->_qualityFloor : operation->_inferredQuality;
    value=greaterQuality(value,operation->_qualityFloor);
    if (operation->_owner) value=greaterQuality(value,operation->_owner->_qualityFloor);
    return value;
}
static void applyScopeLocked(OperationThreadScope *scope) {
    while (scope->child) scope=scope->child;
    qos_class_t value=scope->mainThread ? QOS_CLASS_USER_INTERACTIVE : QOS_CLASS_BACKGROUND;
    for (OperationThreadScope *entry=scope;entry;entry=entry->parent)
        value=greaterQuality(value,entry->operation->_effectiveQuality);
    mine_pthread_set_qos_class_np(scope->thread,value,0);
}
static void refreshQualityLocked(NSOperation *operation) {
    operation->_effectiveQuality=desiredQualityLocked(operation);
    for (OperationThreadScope *scope=operation->_threadScopes;scope;scope=scope->next) applyScopeLocked(scope);
}
static void promoteQualityLocked(NSOperation *operation,qos_class_t value,uint64_t walk) {
    if (operation->_state==Finished || operation->_qualityWalk==walk) return;
    operation->_qualityWalk=walk;
    if (value>operation->_qualityFloor) {
        operation->_qualityFloor=value;
        refreshQualityLocked(operation);
    }
    for (NSOperation *dependency in operation->_dependencies)
        promoteQualityLocked(dependency,value,walk);
}
static void promoteQueueLocked(NSOperationQueue *queue,qos_class_t value) {
    if (!queue->_explicitQuality || value<=queue->_qualityFloor) return;
    queue->_qualityFloor=value;
    uint64_t walk=++qosWalk;
    for (NSOperation *operation in queue->_jobs) promoteQualityLocked(operation,value,walk);
}
static void beginThreadScope(NSOperation *operation,OperationThreadScope *scope) {
    memset(scope,0,sizeof(*scope));scope->operation=operation;scope->thread=pthread_self();
    scope->mainThread=pthread_main_np()!=0;
    pthread_get_qos_class_np(scope->thread,&scope->saved,&scope->relative);
    scope->parent=pthread_getspecific(executingScope);
    pthread_mutex_lock(&stateLock);
    scope->next=operation->_threadScopes;operation->_threadScopes=scope;
    if (scope->parent) scope->parent->child=scope;
    refreshQualityLocked(operation);
    pthread_setspecific(executingScope,scope);
    pthread_mutex_unlock(&stateLock);
}
static void endThreadScope(OperationThreadScope *scope) {
    pthread_mutex_lock(&stateLock);
    OperationThreadScope **entry=&scope->operation->_threadScopes;
    while (*entry && *entry!=scope) entry=&(*entry)->next;
    if (*entry) *entry=scope->next;
    pthread_setspecific(executingScope,scope->parent);
    if (scope->parent) {
        scope->parent->child=NULL;applyScopeLocked(scope->parent);
    } else mine_pthread_set_qos_class_np(scope->thread,scope->saved,scope->relative);
    pthread_mutex_unlock(&stateLock);
}
static NSUInteger identity(NSArray *list, id object) {
    for (NSUInteger i = 0; i < list.count; i++)
        if ([list objectAtIndex:i] == object)
            return i;
    return NSNotFound;
}
static BOOL readyLocked(NSOperation *op) {
    if (op->_state != Pending)
        return NO;
    if (op->_cancelled)
        return YES;
    for (NSOperation *dep in op->_dependencies)
        if (dep->_state != Finished)
            return NO;
    return YES;
}
static void scheduleLocked(void);
static void runQueued(NSOperationQueue *queue, NSOperation *op) {
    @autoreleasepool {
        NSOperationQueue *previous = pthread_getspecific(executingQueue);
        pthread_setspecific(executingQueue, queue);
        @try {
            [op start];
        } @finally {
            pthread_setspecific(executingQueue, previous);
            pthread_mutex_lock(&stateLock);
            NSUInteger index = identity(queue->_jobs, op);
            if (index != NSNotFound)
                [queue->_jobs removeObjectAtIndex:index];
            op->_owner = nil;
            queue->_active--;
            if (queue->_jobs.count == 0) {
                NSUInteger at = identity(liveQueues, queue);
                if (at != NSNotFound)
                    [liveQueues removeObjectAtIndex:at];
            }
            scheduleLocked();
            pthread_cond_broadcast(&stateChanged);
            pthread_mutex_unlock(&stateLock);
        }
    }
}
static void scheduleLocked(void) {
    for (NSOperationQueue *queue in liveQueues) {
        if (queue->_suspended)
            continue;
        NSUInteger limit =
            queue->_parallelism == -1 ? NSUIntegerMax : (NSUInteger)queue->_parallelism;
        for (NSOperation *op in queue->_jobs) {
            if (queue->_active >= limit)
                break;
            if (op->_claimed || !readyLocked(op))
                continue;
            op->_claimed = YES;
            ++queue->_active;
            void (^work)(void) = ^{
              runQueued(queue, op);
            };
            if (queue == mainQueue)
                [[NSRunLoop mainRunLoop] performInModes:@[ NSRunLoopCommonModes ] block:work];
            else
                dispatch_async(dispatch_get_global_queue(op->_effectiveQuality,0),work);
        }
    }
}
@implementation NSOperation
- (instancetype)init {
    if ((self=[super init])) {
        pthread_once(&setupOnce,setup);
        _quality=NSQualityOfServiceDefault;
        _inferredQuality=_effectiveQuality=contextQuality();
    }
    return self;
}
- (NSQualityOfService)qualityOfService {
    pthread_mutex_lock(&stateLock);NSQualityOfService value=_quality;pthread_mutex_unlock(&stateLock);
    return value;
}
- (void)setQualityOfService:(NSQualityOfService)value {
    checkQuality(value);
    pthread_mutex_lock(&stateLock);
    _quality=value;_explicitQuality=YES;refreshQualityLocked(self);
    uint64_t walk=++qosWalk;
    for (NSOperation *dependency in _dependencies) promoteQualityLocked(dependency,_effectiveQuality,walk);
    if (_owner && _state!=Finished) {
        promoteQueueLocked(_owner,_effectiveQuality);
        for (NSOperation *earlier in _owner->_jobs) {
            if (earlier==self) break;
            promoteQualityLocked(earlier,_effectiveQuality,walk);
        }
    }
    scheduleLocked();
    pthread_mutex_unlock(&stateLock);
}
- (BOOL)isAsynchronous {
    return NO;
}
- (BOOL)isConcurrent {
    return self.isAsynchronous;
}
- (void)main {
}
- (void)start {
    pthread_mutex_lock(&stateLock);
    if (!readyLocked(self) ||
        (_owner && (!_claimed || pthread_getspecific(executingQueue) != _owner))) {
        pthread_mutex_unlock(&stateLock);
        mineRaise(NSInvalidArgumentException, @"Operation cannot start in its current state");
    }
    BOOL execute = !_cancelled;
    _state = Running;
    pthread_mutex_unlock(&stateLock);
    OperationThreadScope scope;
    beginThreadScope(self,&scope);
    @try {
        if (execute)
            [self main];
    } @finally {
        endThreadScope(&scope);
        pthread_mutex_lock(&stateLock);
        _state = Finished;
        void (^completion)(void) = _completion;
        _completion = NULL;
        scheduleLocked();
        pthread_cond_broadcast(&stateChanged);
        pthread_mutex_unlock(&stateLock);
        @try {
            if (completion)
                completion();
        } @finally {
            if (completion)
                Block_release(completion);
        }
    }
}
- (void)waitUntilFinished {
    qos_class_t quality=contextQuality();
    pthread_mutex_lock(&stateLock);
    uint64_t walk=++qosWalk;
    promoteQualityLocked(self,quality,walk);
    if (_owner) for (NSOperation *earlier in _owner->_jobs) {
        if (earlier==self) break;
        promoteQualityLocked(earlier,quality,walk);
    }
    while (_state != Finished)
        pthread_cond_wait(&stateChanged, &stateLock);
    pthread_mutex_unlock(&stateLock);
}
- (BOOL)isExecuting {
    pthread_mutex_lock(&stateLock);
    BOOL b = _state == Running;
    pthread_mutex_unlock(&stateLock);
    return b;
}
- (BOOL)isFinished {
    pthread_mutex_lock(&stateLock);
    BOOL b = _state == Finished;
    pthread_mutex_unlock(&stateLock);
    return b;
}
- (BOOL)isCancelled {
    pthread_mutex_lock(&stateLock);
    BOOL b = _cancelled;
    pthread_mutex_unlock(&stateLock);
    return b;
}
- (BOOL)isReady {
    pthread_mutex_lock(&stateLock);
    BOOL b = readyLocked(self);
    pthread_mutex_unlock(&stateLock);
    return b;
}
- (void)cancel {
    pthread_mutex_lock(&stateLock);
    if (_state != Finished)
        _cancelled = YES;
    scheduleLocked();
    pthread_cond_broadcast(&stateChanged);
    pthread_mutex_unlock(&stateLock);
}
- (void)setCompletionBlock:(void (^)(void))block {
    void (^copy)(void) = block ? Block_copy(block) : NULL;
    pthread_mutex_lock(&stateLock);
    void (^old)(void) = _completion;
    _completion = copy;
    pthread_mutex_unlock(&stateLock);
    if (old)
        Block_release(old);
}
- (void (^)(void))completionBlock {
    pthread_mutex_lock(&stateLock);
    id block = _completion ? Block_copy(_completion) : nil;
    pthread_mutex_unlock(&stateLock);
    return [block autorelease];
}
- (NSArray *)dependencies {
    pthread_mutex_lock(&stateLock);
    NSArray *list = [_dependencies copy];
    pthread_mutex_unlock(&stateLock);
    return list ? [list autorelease] : @[];
}
- (void)addDependency:(NSOperation *)dep {
    if (!dep || dep == self)
        mineRaise(NSInvalidArgumentException, @"Invalid dependency");
    pthread_mutex_lock(&stateLock);
    @try {
        if (_state != Pending || _claimed)
            mineRaise(NSInvalidArgumentException, @"Operation already started");
        if (!_dependencies)
            _dependencies = [NSMutableArray new];
        if (identity(_dependencies, dep) == NSNotFound)
            [_dependencies addObject:dep];
        promoteQualityLocked(dep,_effectiveQuality,++qosWalk);
    } @finally {
        pthread_mutex_unlock(&stateLock);
    }
}
- (void)removeDependency:(NSOperation *)dep {
    [dep retain];
    pthread_mutex_lock(&stateLock);
    @try {
        NSUInteger at = identity(_dependencies, dep);
        if (at != NSNotFound)
            [_dependencies removeObjectAtIndex:at];
        scheduleLocked();
    } @finally {
        pthread_mutex_unlock(&stateLock);
        [dep release];
    }
}
- (void)dealloc {
    [_dependencies release];
    if (_completion)
        Block_release(_completion);
    [super dealloc];
}
@end

static const char *unqualifiedType(const char *type) {
    while (*type && strchr("rnNoORV", *type)) ++type;
    return type;
}
@implementation NSInvocationOperation {
    NSInvocation *_invocation;
    id _result;
    NSException *_exception;
}
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument {
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    NSUInteger count = signature.numberOfArguments;
    if (!signature || count < 2 || count > 3 ||
        (count == 3 && *unqualifiedType([signature getArgumentTypeAtIndex:2]) != '@')) {
        [self release];
        return nil;
    }
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = target;
    invocation.selector = selector;
    if (count == 3) [invocation setArgument:&argument atIndex:2];
    return [self initWithInvocation:invocation];
}
- (instancetype)initWithInvocation:(NSInvocation *)invocation {
    if (![invocation isKindOfClass:NSInvocation.class]) { [self release]; return nil; }
    if ((self = [super init])) {
        [invocation retainArguments];
        _invocation = [invocation retain];
    }
    return self;
}
- (void)main {
    @try {
        [_invocation invoke];
        const char *type = unqualifiedType(_invocation.methodSignature.methodReturnType);
        if (*type == '@' || *type == '#') {
            id object = nil;
            [_invocation getReturnValue:&object];
            _result = [object retain];
        } else if (*type != 'v') {
            NSUInteger length = _invocation.methodSignature.methodReturnLength;
            void *bytes = mineAlloc(length, 1);
            @try {
                [_invocation getReturnValue:bytes];
                _result = [[NSValue valueWithBytes:bytes objCType:type] retain];
            } @finally {
                free(bytes);
            }
        }
    } @catch (NSException *exception) {
        _exception = [exception retain];
    }
}
- (id)result {
    if (!self.finished) return nil;
    if (self.cancelled)
        mineRaise(NSInvocationOperationCancelledException, @"The invocation operation was canceled");
    if (_exception) @throw _exception;
    if (*unqualifiedType(_invocation.methodSignature.methodReturnType) == 'v')
        mineRaise(NSInvocationOperationVoidResultException, @"The invocation does not return a result");
    return _result;
}
- (void)dealloc {
    [_invocation release];
    [_result release];
    [_exception release];
    [super dealloc];
}
@end
@implementation NSBlockOperation {
    NSMutableArray *_blocks;
}
+ (instancetype)blockOperationWithBlock:(void (^)(void))block {
    NSBlockOperation *op = [[[self alloc] init] autorelease];
    [op addExecutionBlock:block];
    return op;
}
- (void)addExecutionBlock:(void (^)(void))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Missing operation block");
    void (^copy)(void) = Block_copy(block);
    pthread_mutex_lock(&stateLock);
    @try {
        if (_state != Pending || _claimed)
            mineRaise(NSInvalidArgumentException, @"Cannot add work after start");
        if (!_blocks)
            _blocks = [NSMutableArray new];
        [_blocks addObject:copy];
    } @finally {
        pthread_mutex_unlock(&stateLock);
        Block_release(copy);
    }
}
- (NSArray *)executionBlocks {
    pthread_mutex_lock(&stateLock);
    NSArray *list = [_blocks copy];
    pthread_mutex_unlock(&stateLock);
    return list ? [list autorelease] : @[];
}
- (void)main {
    NSArray *blocks = self.executionBlocks;
    if (blocks.count == 1) {
        ((void (^)(void))[blocks objectAtIndex:0])();
        return;
    }
    NSOperationQueue *queue = [NSOperationQueue currentQueue];
    pthread_mutex_lock(&stateLock);qos_class_t quality=_effectiveQuality;pthread_mutex_unlock(&stateLock);
    __block id failure = nil;
    dispatch_apply(blocks.count, dispatch_get_global_queue(quality,0),
                   ^(size_t i) {
                     @autoreleasepool {
                         void *previous = pthread_getspecific(executingQueue);
                         pthread_setspecific(executingQueue, queue);
                         OperationThreadScope scope;
                         beginThreadScope(self,&scope);
                         @try {
                             ((void (^)(void))[blocks objectAtIndex:i])();
                         } @catch (id error) {
                             @synchronized(blocks) {
                                 if (!failure)
                                     failure = [error retain];
                             }
                         } @finally {
                             endThreadScope(&scope);
                             pthread_setspecific(executingQueue, previous);
                         }
                     }
                   });
    if (failure)
        @throw [failure autorelease];
}
- (void)dealloc {
    [_blocks release];
    [super dealloc];
}
@end

@implementation NSOperationQueue
+ (NSOperationQueue *)mainQueue {
    pthread_once(&setupOnce, setup);
    return mainQueue;
}
+ (NSOperationQueue *)currentQueue {
    pthread_once(&setupOnce, setup);
    NSOperationQueue *queue = pthread_getspecific(executingQueue);
    return queue ?: ([NSThread isMainThread] ? mainQueue : nil);
}
- (instancetype)init {
    if ((self = [super init])) {
        _jobs = [NSMutableArray new];
        _parallelism = -1;
        _quality=NSQualityOfServiceDefault;
    }
    return self;
}
- (NSQualityOfService)qualityOfService {
    pthread_mutex_lock(&stateLock);NSQualityOfService value=_quality;pthread_mutex_unlock(&stateLock);
    return value;
}
- (void)setQualityOfService:(NSQualityOfService)value {
    checkQuality(value);
    pthread_once(&setupOnce,setup);
    pthread_mutex_lock(&stateLock);
    if (self!=mainQueue) {
        _quality=value;_explicitQuality=YES;
        _qualityFloor=nativeQuality(value);
        uint64_t walk=++qosWalk;
        // Lowering a queue only changes the default of future operations.
        for (NSOperation *operation in _jobs) promoteQualityLocked(operation,_qualityFloor,walk);
        scheduleLocked();
    }
    pthread_mutex_unlock(&stateLock);
}
- (NSInteger)maxConcurrentOperationCount {
    pthread_mutex_lock(&stateLock);
    NSInteger n = _parallelism;
    pthread_mutex_unlock(&stateLock);
    return n;
}
- (void)setMaxConcurrentOperationCount:(NSInteger)n {
    if (n < -1 || !n)
        mineRaise(NSInvalidArgumentException, @"Invalid concurrency limit");
    pthread_mutex_lock(&stateLock);
    _parallelism = self == mainQueue ? 1 : n;
    scheduleLocked();
    pthread_mutex_unlock(&stateLock);
}
- (BOOL)isSuspended {
    pthread_mutex_lock(&stateLock);
    BOOL v = _suspended;
    pthread_mutex_unlock(&stateLock);
    return v;
}
- (void)setSuspended:(BOOL)b {
    pthread_mutex_lock(&stateLock);
    _suspended = b;
    scheduleLocked();
    pthread_mutex_unlock(&stateLock);
}
- (NSString *)name {
    pthread_mutex_lock(&stateLock);
    id name = [_name retain];
    pthread_mutex_unlock(&stateLock);
    return [name autorelease];
}
- (void)setName:(NSString *)name {
    id copy = [name copy];
    pthread_mutex_lock(&stateLock);
    id old = _name;
    _name = copy;
    pthread_mutex_unlock(&stateLock);
    [old release];
}
- (NSArray *)operations {
    pthread_mutex_lock(&stateLock);
    id list = [_jobs copy];
    pthread_mutex_unlock(&stateLock);
    return [list autorelease];
}
- (NSUInteger)operationCount {
    pthread_mutex_lock(&stateLock);
    NSUInteger n = _jobs.count;
    pthread_mutex_unlock(&stateLock);
    return n;
}
- (void)addOperation:(NSOperation *)op {
    if (![op isKindOfClass:[NSOperation class]])
        mineRaise(NSInvalidArgumentException, @"Expected an operation");
    pthread_once(&setupOnce, setup);
    pthread_mutex_lock(&stateLock);
    @try {
        if (op->_owner || op->_state != Pending)
            mineRaise(NSInvalidArgumentException, @"Operation has already been submitted");
        if (!_jobs.count)
            [liveQueues addObject:self];
        [_jobs addObject:op];
        op->_owner = self;
        if (_qualityFloor) promoteQualityLocked(op,_qualityFloor,++qosWalk);
        promoteQueueLocked(self,op->_effectiveQuality);
        for (NSOperation *dependency in op->_dependencies)
            promoteQualityLocked(dependency,op->_effectiveQuality,++qosWalk);
        scheduleLocked();
    } @finally {
        pthread_mutex_unlock(&stateLock);
    }
}
- (void)addOperationWithBlock:(void (^)(void))work {
    [self addOperation:[NSBlockOperation blockOperationWithBlock:work]];
}
- (void)addOperations:(NSArray *)operations waitUntilFinished:(BOOL)wait {
    NSArray *snapshot = [[operations copy] autorelease];
    for (NSOperation *op in snapshot)
        [self addOperation:op];
    if (wait)
        for (NSOperation *op in snapshot)
            [op waitUntilFinished];
}
- (void)cancelAllOperations {
    for (NSOperation *op in self.operations)
        [op cancel];
}
- (void)waitUntilAllOperationsAreFinished {
    qos_class_t quality=contextQuality();
    pthread_mutex_lock(&stateLock);
    uint64_t walk=++qosWalk;
    for (NSOperation *operation in _jobs) promoteQualityLocked(operation,quality,walk);
    while (_jobs.count)
        pthread_cond_wait(&stateChanged, &stateLock);
    pthread_mutex_unlock(&stateLock);
}
- (void)dealloc {
    [_jobs release];
    [_name release];
    [super dealloc];
}
@end
