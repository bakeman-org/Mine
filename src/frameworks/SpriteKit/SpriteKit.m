/* SPDX-License-Identifier: MIT -- SpriteKit scene graph, action execution & CoreGraphics rendering. */
#import <SpriteKit/SpriteKit.h>
#include <math.h>

@interface SKTexture () {
@public CGSize _size; NSImage *_image; NSString *_name;
}
@end
@implementation SKTexture
@synthesize size = _size;
+ (instancetype)textureWithImageNamed:(NSString *)name {
    SKTexture *t = [[[self alloc] init] autorelease];
    t->_name = [name copy];
    NSImage *img = name ? [NSImage imageNamed:name] : nil;
    t->_image = [img retain];
    t->_size = img ? img.size : CGSizeMake(1, 1);
    return t;
}
+ (instancetype)textureWithCGImage:(CGImageRef)image {
    SKTexture *t = [[[self alloc] init] autorelease];
    if (image) {
        t->_size = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
        t->_image = [[NSImage alloc] initWithCGImage:image size:t->_size];
    }
    return t;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_image release]; [_name release]; [super dealloc]; }
@end

typedef NS_ENUM(NSInteger, MineSKActionKind) {
    MineSKActionWait = 0, MineSKActionMoveBy, MineSKActionMoveTo,
    MineSKActionFadeTo, MineSKActionRemove, MineSKActionSequence, MineSKActionGroup,
};

@interface SKAction () {
@public
    MineSKActionKind _kind;
    NSTimeInterval _duration;
    CGFloat _x, _y, _alpha;
    NSArray<SKAction *> *_children;
}
- (void)mineApplyToNode:(SKNode *)node;
@end

@implementation SKAction
@synthesize duration = _duration;
+ (SKAction *)actionWithKind:(MineSKActionKind)kind duration:(NSTimeInterval)d {
    SKAction *a = [[[self alloc] init] autorelease];
    a->_kind = kind; a->_duration = d;
    return a;
}
+ (SKAction *)moveByX:(CGFloat)dx y:(CGFloat)dy duration:(NSTimeInterval)d {
    SKAction *a = [self actionWithKind:MineSKActionMoveBy duration:d];
    a->_x = dx; a->_y = dy; return a;
}
+ (SKAction *)moveTo:(CGPoint)loc duration:(NSTimeInterval)d {
    SKAction *a = [self actionWithKind:MineSKActionMoveTo duration:d];
    a->_x = loc.x; a->_y = loc.y; return a;
}
+ (SKAction *)fadeAlphaTo:(CGFloat)alpha duration:(NSTimeInterval)d {
    SKAction *a = [self actionWithKind:MineSKActionFadeTo duration:d];
    a->_alpha = alpha; return a;
}
+ (SKAction *)waitForDuration:(NSTimeInterval)d { return [self actionWithKind:MineSKActionWait duration:d]; }
+ (SKAction *)sequence:(NSArray<SKAction *> *)actions {
    NSTimeInterval total = 0; for (SKAction *a in actions) total += a.duration;
    SKAction *s = [self actionWithKind:MineSKActionSequence duration:total];
    s->_children = [actions copy];
    return s;
}
+ (SKAction *)group:(NSArray<SKAction *> *)actions {
    NSTimeInterval mx = 0; for (SKAction *a in actions) if (a.duration > mx) mx = a.duration;
    SKAction *g = [self actionWithKind:MineSKActionGroup duration:mx];
    g->_children = [actions copy];
    return g;
}
+ (SKAction *)repeatActionForever:(SKAction *)action { return [self actionWithKind:MineSKActionWait duration:action.duration]; }
+ (SKAction *)removeFromParent { return [self actionWithKind:MineSKActionRemove duration:0]; }
- (void)mineApplyToNode:(SKNode *)node {
    switch (_kind) {
    case MineSKActionMoveBy:
        node.position = CGPointMake(node.position.x + _x, node.position.y + _y);
        break;
    case MineSKActionMoveTo:
        node.position = CGPointMake(_x, _y);
        break;
    case MineSKActionFadeTo:
        node.alpha = _alpha;
        break;
    case MineSKActionRemove:
        [node removeFromParent];
        break;
    case MineSKActionSequence:
    case MineSKActionGroup:
        for (SKAction *child in _children) [child mineApplyToNode:node];
        break;
    default: break;
    }
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_children release]; [super dealloc]; }
@end

@implementation SKNode {
    NSString *_name; CGPoint _position; CGFloat _zPosition, _zRotation, _xScale, _yScale, _alpha;
    BOOL _hidden; SKNode *_parent; NSMutableArray<SKNode *> *_children;
}
@synthesize name = _name, position = _position, zPosition = _zPosition, zRotation = _zRotation,
            xScale = _xScale, yScale = _yScale, alpha = _alpha, hidden = _hidden, parent = _parent;
+ (instancetype)node { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self = [super init])) {
        _xScale = 1.0; _yScale = 1.0; _alpha = 1.0; _children = [NSMutableArray new];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    SKNode *c = [[[self class] allocWithZone:zone] init];
    c.name = _name; c.position = _position; c.zPosition = _zPosition; c.zRotation = _zRotation;
    c.xScale = _xScale; c.yScale = _yScale; c.alpha = _alpha; c.hidden = _hidden;
    return c;
}
- (NSArray<SKNode *> *)children { return [[_children copy] autorelease]; }
- (void)addChild:(SKNode *)node {
    if (!node || node->_parent) return;
    node->_parent = self;
    [_children addObject:node];
}
- (void)removeFromParent {
    SKNode *p = _parent;
    if (!p) return;
    _parent = nil;
    [p->_children removeObject:self];
}
- (void)removeAllChildren {
    for (SKNode *c in _children) c->_parent = nil;
    [_children removeAllObjects];
}
- (SKNode *)childNodeWithName:(NSString *)name {
    for (SKNode *c in _children) if ([c.name isEqualToString:name]) return c;
    return nil;
}
- (void)runAction:(SKAction *)action { [self runAction:action completion:nil]; }
- (void)runAction:(SKAction *)action completion:(void (^)(void))block {
    [action mineApplyToNode:self];
    if (block) block();
}
- (void)removeAllActions {}
- (void)mineDrawWithOrigin:(NSPoint)origin alpha:(CGFloat)parentAlpha {
    CGFloat effectiveAlpha = parentAlpha * _alpha;
    if (_hidden || effectiveAlpha <= 0.0) return;
    NSPoint worldOrigin = NSMakePoint(origin.x + _position.x, origin.y + _position.y);
    [self mineDrawSelfAtOrigin:worldOrigin alpha:effectiveAlpha];
    NSArray<SKNode *> *sorted = [_children sortedArrayUsingComparator:^NSComparisonResult(SKNode *a, SKNode *b) {
        if (a.zPosition < b.zPosition) return NSOrderedAscending;
        if (a.zPosition > b.zPosition) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    for (SKNode *child in sorted) [child mineDrawWithOrigin:worldOrigin alpha:effectiveAlpha];
}
- (void)mineDrawSelfAtOrigin:(NSPoint)origin alpha:(CGFloat)alpha { (void)origin; (void)alpha; }
- (void)dealloc { [self removeAllChildren]; [_children release]; [_name release]; [super dealloc]; }
@end

@implementation SKSpriteNode { SKTexture *_texture; NSColor *_color; CGSize _size; CGPoint _anchorPoint; }
@synthesize texture = _texture, color = _color, size = _size, anchorPoint = _anchorPoint;
- (instancetype)init {
    if ((self = [super init])) _anchorPoint = CGPointMake(0.5, 0.5);
    return self;
}
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture {
    SKSpriteNode *n = [[[self alloc] init] autorelease];
    n.texture = texture; n.size = texture ? texture.size : CGSizeZero;
    return n;
}
+ (instancetype)spriteNodeWithColor:(NSColor *)color size:(CGSize)size {
    SKSpriteNode *n = [[[self alloc] init] autorelease];
    n.color = color; n.size = size;
    return n;
}
- (void)mineDrawSelfAtOrigin:(NSPoint)origin alpha:(CGFloat)alpha {
    CGFloat w = _size.width * self.xScale, h = _size.height * self.yScale;
    NSRect rect = NSMakeRect(origin.x - w * _anchorPoint.x, origin.y - h * _anchorPoint.y, w, h);
    if (_texture && _texture->_image) {
        [_texture->_image drawInRect:rect fromRect:NSZeroRect operation:2 fraction:alpha];
    } else if (_color) {
        [[_color colorWithAlphaComponent:[_color alphaComponent] * alpha] setFill];
        NSRectFill(rect);
    }
}
- (void)dealloc { [_texture release]; [_color release]; [super dealloc]; }
@end

@implementation SKLabelNode { NSString *_text, *_fontName; CGFloat _fontSize; NSColor *_fontColor; }
@synthesize text = _text, fontName = _fontName, fontSize = _fontSize, fontColor = _fontColor;
- (instancetype)init {
    if ((self = [super init])) { _fontSize = 32.0; _fontName = [@"Helvetica" copy]; }
    return self;
}
+ (instancetype)labelNodeWithText:(NSString *)text {
    SKLabelNode *n = [[[self alloc] init] autorelease]; n.text = text; return n;
}
- (void)mineDrawSelfAtOrigin:(NSPoint)origin alpha:(CGFloat)alpha {
    if (!_text.length) return;
    NSFont *font = [NSFont fontWithName:_fontName ?: @"Helvetica" size:_fontSize > 0 ? _fontSize : 16.0] ?: [NSFont systemFontOfSize:16.0];
    NSColor *col = _fontColor ?: [NSColor whiteColor];
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [col colorWithAlphaComponent:[col alphaComponent] * alpha],
    };
    [_text drawAtPoint:origin withAttributes:attrs];
}
- (void)dealloc { [_text release]; [_fontName release]; [_fontColor release]; [super dealloc]; }
@end

@implementation SKScene { CGSize _size; NSColor *_backgroundColor; }
@synthesize size = _size, backgroundColor = _backgroundColor;
+ (instancetype)sceneWithSize:(CGSize)size { return [[[self alloc] initWithSize:size] autorelease]; }
- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super init])) _size = size;
    return self;
}
- (void)update:(NSTimeInterval)currentTime { (void)currentTime; }
- (void)mineDrawSelfAtOrigin:(NSPoint)origin alpha:(CGFloat)alpha {
    if (_backgroundColor) {
        [[_backgroundColor colorWithAlphaComponent:[_backgroundColor alphaComponent] * alpha] setFill];
        NSRectFill(NSMakeRect(origin.x, origin.y, _size.width, _size.height));
    }
}
- (void)dealloc { [_backgroundColor release]; [super dealloc]; }
@end

@implementation SKView { SKScene *_scene; BOOL _paused, _showsFPS, _showsNodeCount; }
@synthesize scene = _scene, paused = _paused, showsFPS = _showsFPS, showsNodeCount = _showsNodeCount;
- (void)presentScene:(SKScene *)scene {
    [_scene release]; _scene = [scene retain];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (!_scene) return;
    if (!_paused) [_scene update:[[NSDate date] timeIntervalSinceReferenceDate]];
    [_scene mineDrawWithOrigin:NSZeroPoint alpha:1.0];
}
- (void)dealloc { [_scene release]; [super dealloc]; }
@end
