/* SPDX-License-Identifier: MIT -- SpriteKit public interface. */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

@interface SKTexture : NSObject <NSCopying>
@property(nonatomic, readonly) CGSize size;
+ (instancetype)textureWithImageNamed:(NSString *)name;
+ (instancetype)textureWithCGImage:(CGImageRef)image;
@end

@interface SKAction : NSObject <NSCopying>
@property(nonatomic) NSTimeInterval duration;
+ (SKAction *)moveByX:(CGFloat)deltaX y:(CGFloat)deltaY duration:(NSTimeInterval)duration;
+ (SKAction *)moveTo:(CGPoint)location duration:(NSTimeInterval)duration;
+ (SKAction *)fadeAlphaTo:(CGFloat)alpha duration:(NSTimeInterval)duration;
+ (SKAction *)waitForDuration:(NSTimeInterval)duration;
+ (SKAction *)sequence:(NSArray<SKAction *> *)actions;
+ (SKAction *)group:(NSArray<SKAction *> *)actions;
+ (SKAction *)repeatActionForever:(SKAction *)action;
+ (SKAction *)removeFromParent;
@end

@interface SKNode : NSResponder <NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic) CGPoint position;
@property(nonatomic) CGFloat zPosition;
@property(nonatomic) CGFloat zRotation;
@property(nonatomic) CGFloat xScale;
@property(nonatomic) CGFloat yScale;
@property(nonatomic) CGFloat alpha;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic, assign, readonly) SKNode *parent;
@property(nonatomic, readonly) NSArray<SKNode *> *children;
+ (instancetype)node;
- (void)addChild:(SKNode *)node;
- (void)removeFromParent;
- (void)removeAllChildren;
- (SKNode *)childNodeWithName:(NSString *)name;
- (void)runAction:(SKAction *)action;
- (void)runAction:(SKAction *)action completion:(void (^)(void))block;
- (void)removeAllActions;
@end

@interface SKSpriteNode : SKNode
@property(nonatomic, retain) SKTexture *texture;
@property(nonatomic, retain) NSColor *color;
@property(nonatomic) CGSize size;
@property(nonatomic) CGPoint anchorPoint;
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture;
+ (instancetype)spriteNodeWithColor:(NSColor *)color size:(CGSize)size;
@end

@interface SKLabelNode : SKNode
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *fontName;
@property(nonatomic) CGFloat fontSize;
@property(nonatomic, retain) NSColor *fontColor;
+ (instancetype)labelNodeWithText:(NSString *)text;
@end

@interface SKScene : SKNode
@property(nonatomic) CGSize size;
@property(nonatomic, retain) NSColor *backgroundColor;
+ (instancetype)sceneWithSize:(CGSize)size;
- (instancetype)initWithSize:(CGSize)size;
- (void)update:(NSTimeInterval)currentTime;
@end

@interface SKView : NSView
@property(nonatomic, readonly) SKScene *scene;
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic) BOOL showsFPS;
@property(nonatomic) BOOL showsNodeCount;
- (void)presentScene:(SKScene *)scene;
@end
