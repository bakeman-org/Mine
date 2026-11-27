/* SPDX-License-Identifier: MIT -- GameplayKit public interface. */
#pragma once
#import <Foundation/Foundation.h>

@protocol GKRandom <NSObject>
- (NSInteger)nextInt;
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)upperBound;
- (float)nextUniform;
- (BOOL)nextBool;
@end

@interface GKRandomSource : NSObject <GKRandom, NSCopying, NSSecureCoding>
+ (GKRandomSource *)sharedRandom;
- (NSArray *)arrayByShufflingObjectsInArray:(NSArray *)array;
@end

@interface GKLinearCongruentialRandomSource : GKRandomSource
@property(nonatomic) uint64_t seed;
- (instancetype)initWithSeed:(uint64_t)seed;
@end

@interface GKMersenneTwisterRandomSource : GKRandomSource
@property(nonatomic) uint64_t seed;
- (instancetype)initWithSeed:(uint64_t)seed;
@end

@interface GKRandomDistribution : NSObject
@property(nonatomic, readonly) NSInteger lowestValue;
@property(nonatomic, readonly) NSInteger highestValue;
@property(nonatomic, readonly) NSUInteger numberOfPossibleOutcomes;
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)lowestInclusive highestValue:(NSInteger)highestInclusive;
+ (instancetype)distributionWithLowestValue:(NSInteger)lowestInclusive highestValue:(NSInteger)highestInclusive;
+ (instancetype)d6;
+ (instancetype)d20;
- (NSInteger)nextInt;
- (float)nextUniform;
- (BOOL)nextBool;
@end

@interface GKComponent : NSObject <NSCopying>
@property(nonatomic, assign, readonly) id entity;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds;
@end

@interface GKEntity : NSObject <NSCopying>
@property(nonatomic, readonly) NSArray<GKComponent *> *components;
+ (instancetype)entity;
- (void)addComponent:(GKComponent *)component;
- (void)removeComponentForClass:(Class)componentClass;
- (GKComponent *)componentForClass:(Class)componentClass;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds;
@end

@class GKStateMachine;
@interface GKState : NSObject
@property(nonatomic, assign, readonly) GKStateMachine *stateMachine;
+ (instancetype)state;
- (BOOL)isValidNextState:(Class)stateClass;
- (void)didEnterWithPreviousState:(GKState *)previousState;
- (void)willExitWithNextState:(GKState *)nextState;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds;
@end

@interface GKStateMachine : NSObject
@property(nonatomic, readonly) GKState *currentState;
+ (instancetype)stateMachineWithStates:(NSArray<GKState *> *)states;
- (instancetype)initWithStates:(NSArray<GKState *> *)states;
- (GKState *)stateForClass:(Class)stateClass;
- (BOOL)canEnterState:(Class)stateClass;
- (BOOL)enterState:(Class)stateClass;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds;
@end
