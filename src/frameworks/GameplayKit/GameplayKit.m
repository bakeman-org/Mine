/* SPDX-License-Identifier: MIT -- GameplayKit RNG, ECS, and StateMachine implementation. */
#import <GameplayKit/GameplayKit.h>
#include <stdlib.h>

@implementation GKRandomSource { uint64_t _state; }
+ (BOOL)supportsSecureCoding { return YES; }
+ (GKRandomSource *)sharedRandom {
    static GKRandomSource *shared = nil;
    if (!shared) shared = [[GKRandomSource alloc] init];
    return shared;
}
- (instancetype)init {
    if ((self = [super init])) {
        _state = ((uint64_t)arc4random() << 32) | arc4random();
        if (!_state) _state = 0x9e3779b97f4a7c15ULL;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) _state = (uint64_t)[coder decodeInt64ForKey:@"state"] ?: 0x9e3779b97f4a7c15ULL;
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInt64:(int64_t)_state forKey:@"state"]; }
- (id)copyWithZone:(NSZone *)zone {
    GKRandomSource *c = [[[self class] allocWithZone:zone] init];
    c->_state = _state;
    return c;
}
- (uint64_t)mineNextU64 {
    uint64_t x = _state;
    x ^= x >> 12; x ^= x << 25; x ^= x >> 27;
    _state = x;
    return x * 0x2545F4914F6CDD1DULL;
}
- (NSInteger)nextInt { return (NSInteger)[self mineNextU64]; }
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)upperBound {
    return upperBound ? (NSUInteger)([self mineNextU64] % upperBound) : 0;
}
- (float)nextUniform { return (float)(([self mineNextU64] >> 40) / (double)(1ULL << 24)); }
- (BOOL)nextBool { return ([self mineNextU64] & 1) != 0; }
- (NSArray *)arrayByShufflingObjectsInArray:(NSArray *)array {
    NSMutableArray *m = [NSMutableArray arrayWithArray:array ?: @[]];
    for (NSUInteger i = m.count; i > 1; --i) {
        NSUInteger j = [self nextIntWithUpperBound:i];
        [m exchangeObjectAtIndex:i - 1 withObjectAtIndex:j];
    }
    return [[m copy] autorelease];
}
@end

@implementation GKLinearCongruentialRandomSource { uint64_t _seed; }
@synthesize seed = _seed;
- (instancetype)initWithSeed:(uint64_t)seed {
    if ((self = [super init])) _seed = seed;
    return self;
}
- (uint64_t)mineNextU64 {
    _seed = _seed * 6364136223846793005ULL + 1442695040888963407ULL;
    return _seed;
}
@end

@implementation GKMersenneTwisterRandomSource { uint64_t _seed; }
@synthesize seed = _seed;
- (instancetype)initWithSeed:(uint64_t)seed {
    if ((self = [super init])) _seed = seed ?: 5489ULL;
    return self;
}
- (uint64_t)mineNextU64 {
    _seed += 0x9e3779b97f4a7c15ULL;
    uint64_t z = _seed;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}
@end

@implementation GKRandomDistribution { id<GKRandom> _source; NSInteger _lowest, _highest; }
@synthesize lowestValue = _lowest, highestValue = _highest;
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)lo highestValue:(NSInteger)hi {
    if ((self = [super init])) {
        _source = [(source ?: [GKRandomSource sharedRandom]) retain];
        _lowest = lo; _highest = hi >= lo ? hi : lo;
    }
    return self;
}
+ (instancetype)distributionWithLowestValue:(NSInteger)lo highestValue:(NSInteger)hi {
    return [[[self alloc] initWithRandomSource:[GKRandomSource sharedRandom] lowestValue:lo highestValue:hi] autorelease];
}
+ (instancetype)d6 { return [self distributionWithLowestValue:1 highestValue:6]; }
+ (instancetype)d20 { return [self distributionWithLowestValue:1 highestValue:20]; }
- (NSUInteger)numberOfPossibleOutcomes { return (NSUInteger)(_highest - _lowest) + 1; }
- (NSInteger)nextInt { return _lowest + (NSInteger)[_source nextIntWithUpperBound:self.numberOfPossibleOutcomes]; }
- (float)nextUniform { return [_source nextUniform]; }
- (BOOL)nextBool { return [_source nextBool]; }
- (void)dealloc { [_source release]; [super dealloc]; }
@end

@interface GKComponent () { @public id _entity; }
@end
@implementation GKComponent
@synthesize entity = _entity;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds { (void)seconds; }
- (id)copyWithZone:(NSZone *)zone { return [[[self class] allocWithZone:zone] init]; }
@end

@implementation GKEntity { NSMutableDictionary *_components; }
+ (instancetype)entity { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self = [super init])) _components = [NSMutableDictionary new];
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[[self class] allocWithZone:zone] init]; }
- (NSArray<GKComponent *> *)components { return [_components allValues]; }
- (void)addComponent:(GKComponent *)component {
    if (!component) return;
    component->_entity = self;
    _components[NSStringFromClass([component class])] = component;
}
- (void)removeComponentForClass:(Class)componentClass {
    NSString *k = NSStringFromClass(componentClass);
    GKComponent *c = _components[k];
    if (c) { c->_entity = nil; [_components removeObjectForKey:k]; }
}
- (GKComponent *)componentForClass:(Class)componentClass { return _components[NSStringFromClass(componentClass)]; }
- (void)updateWithDeltaTime:(NSTimeInterval)seconds {
    for (GKComponent *c in [_components allValues]) [c updateWithDeltaTime:seconds];
}
- (void)dealloc { [_components release]; [super dealloc]; }
@end

@interface GKState () { @public GKStateMachine *_stateMachine; }
@end
@implementation GKState
@synthesize stateMachine = _stateMachine;
+ (instancetype)state { return [[[self alloc] init] autorelease]; }
- (BOOL)isValidNextState:(Class)stateClass { (void)stateClass; return YES; }
- (void)didEnterWithPreviousState:(GKState *)previousState { (void)previousState; }
- (void)willExitWithNextState:(GKState *)nextState { (void)nextState; }
- (void)updateWithDeltaTime:(NSTimeInterval)seconds { (void)seconds; }
@end

@implementation GKStateMachine { NSMutableDictionary *_states; GKState *_currentState; }
@synthesize currentState = _currentState;
+ (instancetype)stateMachineWithStates:(NSArray<GKState *> *)states {
    return [[[self alloc] initWithStates:states] autorelease];
}
- (instancetype)initWithStates:(NSArray<GKState *> *)states {
    if ((self = [super init])) {
        _states = [NSMutableDictionary new];
        for (GKState *s in states) {
            s->_stateMachine = self;
            _states[NSStringFromClass([s class])] = s;
        }
    }
    return self;
}
- (GKState *)stateForClass:(Class)stateClass { return _states[NSStringFromClass(stateClass)]; }
- (BOOL)canEnterState:(Class)stateClass {
    GKState *target = [self stateForClass:stateClass];
    if (!target) return NO;
    return !_currentState || [_currentState isValidNextState:stateClass];
}
- (BOOL)enterState:(Class)stateClass {
    if (![self canEnterState:stateClass]) return NO;
    GKState *next = [self stateForClass:stateClass];
    GKState *prev = _currentState;
    [prev willExitWithNextState:next];
    _currentState = next;
    [next didEnterWithPreviousState:prev];
    return YES;
}
- (void)updateWithDeltaTime:(NSTimeInterval)seconds { [_currentState updateWithDeltaTime:seconds]; }
- (void)dealloc { [_states release]; [super dealloc]; }
@end
