/* SPDX-License-Identifier: MIT -- observable tree, geometry and drawing semantics. */
#include "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
#include <string.h>
@interface NSTreeNode (IndexedRelationshipProbe)
- (NSUInteger)countOfSubNodes;
- (NSTreeNode *)objectInSubNodesAtIndex:(NSUInteger)index;
- (NSArray *)subNodesAtIndexes:(NSIndexSet *)indexes;
- (void)getSubNodes:(NSTreeNode * __unsafe_unretained [])nodes range:(NSRange)range;
@end
@interface InheritedTreeNode : NSTreeNode
@end
@implementation InheritedTreeNode
- (NSUInteger)countOfSubNodes { return [super countOfSubNodes]; }
- (NSTreeNode *)objectInSubNodesAtIndex:(NSUInteger)index { return [super objectInSubNodesAtIndex:index]; }
- (NSArray *)subNodesAtIndexes:(NSIndexSet *)indexes { return [super subNodesAtIndexes:indexes]; }
- (void)getSubNodes:(NSTreeNode * __unsafe_unretained [])nodes range:(NSRange)range { [super getSubNodes:nodes range:range]; }
@end
static void checkTreeRelationship(void) {
    NSTreeNode *parent=[InheritedTreeNode treeNodeWithRepresentedObject:@"root"];
    NSTreeNode *one=[NSTreeNode treeNodeWithRepresentedObject:@1];
    NSTreeNode *two=[NSTreeNode treeNodeWithRepresentedObject:@2];
    NSTreeNode *three=[NSTreeNode treeNodeWithRepresentedObject:@3];
    NSMutableArray *children=[parent mutableArrayValueForKey:@"subNodes"];
    [children addObject:one];[children addObject:two];
    CHECK([parent countOfSubNodes]==2 && [parent objectInSubNodesAtIndex:1]==two);
    CHECK(one.parentNode==parent && two.parentNode==parent && !parent.isLeaf);
    CHECK(([[parent valueForKey:@"subNodes"] isEqual:@[one,two]]));
    NSTreeNode *buffer[2]={nil,nil};[parent getSubNodes:buffer range:NSMakeRange(0,2)];
    CHECK(buffer[0]==one && buffer[1]==two);
    CHECK([[parent subNodesAtIndexes:[NSIndexSet indexSetWithIndex:1]] isEqual:@[two]]);
    [children replaceObjectAtIndex:0 withObject:three];
    CHECK(!one.parentNode && three.parentNode==parent && children[0]==three);
    [children removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,2)]];
    CHECK(!two.parentNode && !three.parentNode && parent.isLeaf);
    [children insertObjects:@[one,two] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,2)]];
    CHECK(([parent.childNodes isEqual:@[one,two]] && one.parentNode==parent && two.parentNode==parent));
    NSTreeNode *other=[NSTreeNode treeNodeWithRepresentedObject:@"other"];
    [[other mutableArrayValueForKey:@"subNodes"] addObject:one];
    CHECK(one.parentNode==other && [parent.childNodes isEqual:@[two]]);
    BOOL rejected=NO;@try{[[other mutableArrayValueForKey:@"subNodes"] addObject:other];}
    @catch(NSException *exception){rejected=[exception.name isEqual:NSInvalidArgumentException];}CHECK(rejected);
    CHECK([other.childNodes isEqual:@[one]] && !other.parentNode);
    [parent.mutableChildNodes setArray:@[one,three]];
    CHECK(([parent.childNodes isEqual:@[one,three]] && !two.parentNode));
    CHECK(other.isLeaf && one.parentNode==parent && three.parentNode==parent);
    [parent.mutableChildNodes removeAllObjects];
    CHECK(parent.isLeaf && !one.parentNode && !three.parentNode);
}
@interface NSGraphicsContext (MineProbePixels)
+ (instancetype)mineContextWithBorrowedPixels:(uint32_t *)pixels width:(NSUInteger)width
                                      height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface GeometryObserver : NSObject
@property NSUInteger frames,bounds;
@end
@implementation GeometryObserver
- (void)frameChanged:(NSNotification *)note { CHECK([note.object isKindOfClass:NSView.class]); ++_frames; }
- (void)boundsChanged:(NSNotification *)note { CHECK([note.object isKindOfClass:NSView.class]); ++_bounds; }
@end
@interface LegacyHiddenCell : NSCell
@end
@implementation LegacyHiddenCell
- (BOOL)accessibilityIsIgnored { return YES; }
@end
@interface ModernVisibleSegmentCell : NSSegmentedCell
@end
@implementation ModernVisibleSegmentCell
- (BOOL)isAccessibilityElement { return YES; }
@end
@interface LegacyAXContainer : NSObject
@property(retain) id child;
@end
@implementation LegacyAXContainer
- (BOOL)accessibilityIsIgnored { return YES; }
- (id)accessibilityAttributeValue:(NSString *)attribute { return [attribute isEqual:@"AXChildren"] ? @[_child] : nil; }
- (void)dealloc { [_child release];[super dealloc]; }
@end
static void checkAccessibilityParticipation(void) {
    NSView *container=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,50,50)]autorelease];
    NSImageView *imageView=[[[NSImageView alloc]initWithFrame:NSMakeRect(0,0,10,10)]autorelease];
    [container addSubview:imageView];NSImageCell *cell=(id)imageView.cell;
    CHECK([cell isKindOfClass:NSImageCell.class]);
    CHECK(cell.isAccessibilityElement && !cell.accessibilityIsIgnored);
    CHECK(cell.accessibilityParent==imageView && [cell accessibilityAttributeValue:@"AXParent"]==imageView);
    CHECK(container.isAccessibilityElement && !imageView.isAccessibilityElement);
    cell.accessibilityElement=NO;
    CHECK(!cell.isAccessibilityElement && cell.accessibilityIsIgnored);
    CHECK(!NSAccessibilityUnignoredDescendant(cell));
    CHECK(NSAccessibilityUnignoredAncestor(cell)==container);
    CHECK(![NSAccessibilityUnignoredChildren(@[cell]) count]);
    CHECK(![cell accessibilitySetOverrideValue:@"hidden" forAttribute:@"AXDescription"]);
    cell.accessibilityElement=YES;
    CHECK(cell.isAccessibilityElement && !cell.accessibilityIsIgnored);
    CHECK(NSAccessibilityUnignoredDescendant(cell)==cell);
    CHECK([NSAccessibilityUnignoredChildren(@[cell])isEqual:@[cell]]);
    CHECK([cell accessibilitySetOverrideValue:@"shown" forAttribute:@"AXDescription"]);
    NSCell *unrelated=[[[NSCell alloc]init]autorelease];
    CHECK(unrelated.isAccessibilityElement);
    NSButton *button=[[[NSButton alloc]initWithFrame:NSMakeRect(0,0,20,20)]autorelease];
    button.title=@"Continue";
    CHECK([button.accessibilityTitle isEqual:@"Continue"] && [button.cell.accessibilityTitle isEqual:@"Continue"]);
    button.title=@"Next";CHECK([button.accessibilityTitle isEqual:@"Next"]);
    NSMutableString *caption=[NSMutableString stringWithString:@"Accessible caption"];
    button.accessibilityTitle=caption;[caption appendString:@" mutated"];
    CHECK([button.accessibilityTitle isEqual:@"Accessible caption"] && [button.title isEqual:@"Next"]);
    CHECK([[button accessibilityAttributeValue:@"AXTitle"]isEqual:@"Accessible caption"]);
    button.cell.accessibilityTitle=@"Cell caption";button.accessibilityTitle=nil;
    CHECK([button.accessibilityTitle isEqual:@"Cell caption"]);
    button.cell.accessibilityTitle=nil;CHECK([button.accessibilityTitle isEqual:@"Next"]);
    CHECK(!container.accessibilityTitle);container.accessibilityTitle=@"Group caption";
    CHECK([[container accessibilityAttributeValue:@"AXTitle"]isEqual:@"Group caption"]);
    container.accessibilityTitle=nil;CHECK(!container.accessibilityTitle);
    NSSegmentedCell *segment=[[[NSSegmentedCell alloc]init]autorelease];
    CHECK(!segment.isAccessibilityElement && segment.accessibilityIsIgnored);
    segment.accessibilityElement=YES;CHECK(segment.isAccessibilityElement && !segment.accessibilityIsIgnored);
    LegacyHiddenCell *legacy=[[[LegacyHiddenCell alloc]init]autorelease];
    CHECK(!legacy.isAccessibilityElement);legacy.accessibilityElement=YES;
    CHECK(legacy.isAccessibilityElement && NSAccessibilityUnignoredDescendant(legacy)==legacy);
    ModernVisibleSegmentCell *modern=[[[ModernVisibleSegmentCell alloc]init]autorelease];
    CHECK(modern.accessibilityIsIgnored && NSAccessibilityUnignoredDescendant(modern)==modern);
    CHECK([modern accessibilitySetOverrideValue:@"modern" forAttribute:@"AXDescription"]);
    LegacyAXContainer *legacyContainer=[[[LegacyAXContainer alloc]init]autorelease];legacyContainer.child=unrelated;
    CHECK(NSAccessibilityUnignoredDescendant(legacyContainer)==unrelated);
    NSAccessibilityElement *virtualParent=[[[NSAccessibilityElement alloc]init]autorelease];
    virtualParent.accessibilityElement=NO;virtualParent.accessibilityChildren=@[container];
    virtualParent.accessibilityLabel=@"Virtual label";
    CHECK([virtualParent.accessibilityTitle isEqual:@"Virtual label"]);
    virtualParent.accessibilityTitle=@"Virtual title";
    CHECK([[virtualParent accessibilityAttributeValue:@"AXTitle"]isEqual:@"Virtual title"]);
    CHECK([virtualParent.accessibilityLabel isEqual:@"Virtual label"]);
    virtualParent.accessibilityTitle=nil;CHECK([virtualParent.accessibilityTitle isEqual:@"Virtual label"]);
    CHECK(NSAccessibilityUnignoredDescendant(virtualParent)==container);
    container.accessibilityElement=NO;
    CHECK(!container.isAccessibilityElement && container.accessibilityIsIgnored);
    CHECK(!NSAccessibilityUnignoredDescendant(virtualParent));
    imageView.accessibilityElement=YES;
    CHECK(imageView.isAccessibilityElement && !imageView.accessibilityIsIgnored);
    CHECK(NSAccessibilityUnignoredDescendant(virtualParent)==imageView);
    NSWindow *window=[[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,100,100)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]autorelease];
    CHECK(window.isAccessibilityElement && !window.accessibilityIsIgnored);
    window.title=@"Window caption";CHECK([window.accessibilityTitle isEqual:@"Window caption"]);
    window.accessibilityTitle=@"Accessible window";CHECK([window.title isEqual:@"Window caption"]);
    CHECK([[window accessibilityAttributeValue:@"AXTitle"]isEqual:@"Accessible window"]);
    window.accessibilityTitle=nil;CHECK([window.accessibilityTitle isEqual:@"Window caption"]);
    window.accessibilityElement=NO;CHECK(!window.isAccessibilityElement && window.accessibilityIsIgnored);
    window.accessibilityElement=YES;CHECK(window.isAccessibilityElement && !window.accessibilityIsIgnored);
    __weak id weakCell=nil;
    @autoreleasepool { NSImageCell *temporary=[NSImageCell new];weakCell=temporary;
        temporary.accessibilityElement=NO;[temporary release]; }
    CHECK(!weakCell);
}
int main(void) { @autoreleasepool { @try {
    checkTreeRelationship();
    NSControl *control=[[[NSControl alloc]initWithFrame:NSMakeRect(0,0,20,20)]autorelease];
    control.needsDisplay=NO;CHECK(!control.needsDisplay);
    [control setNeedsDisplay];CHECK(control.needsDisplay);
    NSTableHeaderCell *heading=[[[NSTableHeaderCell alloc]initTextCell:@"Original"]autorelease];
    CHECK([heading.title isEqual:@"Original"]);
    NSMutableString *caption=[NSMutableString stringWithString:@"Column title"];heading.title=caption;[caption appendString:@" mutated"];
    CHECK([heading.title isEqual:@"Column title"] && [heading.stringValue isEqual:@"Column title"]);
    heading.stringValue=@"Changed text";CHECK([heading.title isEqual:@"Changed text"]);
    checkAccessibilityParticipation();
    NSAccessibilityElement *root=[NSAccessibilityElement new],*one=[NSAccessibilityElement new],*two=[NSAccessibilityElement new];
    CHECK(NSAccessibilityUnignoredDescendant(root)==root);
    root.accessibilityElement=NO;root.accessibilityChildren=@[one];
    CHECK(NSAccessibilityUnignoredDescendant(root)==one);
    root.accessibilityChildren=@[one,two];CHECK(NSAccessibilityUnignoredDescendant(root)==nil);
    one.accessibilityElement=NO;one.accessibilityChildren=@[root];
    root.accessibilityChildren=@[one];CHECK(NSAccessibilityUnignoredDescendant(root)==nil);
    one.accessibilityChildren=@[two];CHECK(NSAccessibilityUnignoredDescendant(root)==two);
    two.accessibilityHelp=@"actual help";
    CHECK([[two accessibilityAttributeValue:NSAccessibilityHelpAttribute]isEqual:@"actual help"]);
    root.accessibilityChildren=@[];one.accessibilityChildren=@[];
    [root release];[one release];[two release];
    NSView *view=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,20,30)]autorelease];
    CHECK(view.postsFrameChangedNotifications && view.postsBoundsChangedNotifications);
    GeometryObserver *observer=[GeometryObserver new];NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center addObserver:observer selector:@selector(frameChanged:) name:NSViewFrameDidChangeNotification object:view];
    [center addObserver:observer selector:@selector(boundsChanged:) name:NSViewBoundsDidChangeNotification object:view];
    view.frame=view.frame;CHECK(observer.frames==0 && observer.bounds==0);
    [view setFrameOrigin:NSMakePoint(3,4)];CHECK(observer.frames==1 && observer.bounds==0);
    [view setBoundsOrigin:NSMakePoint(5,6)];CHECK(observer.frames==1 && observer.bounds==1);
    view.postsFrameChangedNotifications=NO;[view setFrameOrigin:NSZeroPoint];[view setFrameOrigin:NSMakePoint(3,4)];
    CHECK(observer.frames==1);view.postsFrameChangedNotifications=YES;CHECK(observer.frames==2);
    view.postsFrameChangedNotifications=YES;CHECK(observer.frames==2);
    view.postsBoundsChangedNotifications=NO;[view setBoundsOrigin:NSZeroPoint];[view setBoundsOrigin:NSMakePoint(5,6)];
    CHECK(observer.bounds==1);view.postsBoundsChangedNotifications=YES;CHECK(observer.bounds==2);
    [center removeObserver:observer];[observer release];
    uint32_t pixels[4]={0xff0000ff,0xff0000ff,0xff0000ff,0xff0000ff};
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithBorrowedPixels:pixels width:2 height:2 backingScale:1];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    [[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:.5]setFill];
    NSRectFillUsingOperation(NSMakeRect(0,0,2,2),NSCompositeSourceOver);
    for(unsigned i=0;i<4;++i)CHECK((pixels[i]>>24)==255 && ((pixels[i]>>16)&255)>=127 &&
        ((pixels[i]>>16)&255)<=128 && (pixels[i]&255)>=127 && (pixels[i]&255)<=128 && !(pixels[i]&0xff00));
    NSRectFillUsingOperation(NSMakeRect(0,0,2,2),NSCompositeClear);
    for(unsigned i=0;i<4;++i)CHECK(pixels[i]==0);
    [[NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1]setFill];
    NSRectFillUsingOperation(NSMakeRect(0,0,2,2),NSCompositeCopy);
    for(unsigned i=0;i<4;++i)CHECK(pixels[i]==0xff00ff00);
    [NSGraphicsContext restoreGraphicsState];
    NSString *text=@"Unicode 字幕 🎬\n";NSData *input=[text dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *attributes=nil;NSError *error=nil;
    NSAttributedString *document=[[[NSAttributedString alloc]initWithData:input
        options:@{NSDocumentTypeDocumentOption:NSPlainTextDocumentType} documentAttributes:&attributes error:&error]autorelease];
    CHECK(document && !error && [document.string isEqual:text] && [attributes[NSDocumentTypeDocumentAttribute]isEqual:NSPlainTextDocumentType]);
    CHECK([[document dataFromRange:NSMakeRange(0,document.length) documentAttributes:attributes error:&error]isEqual:input]);
    NSData *wide=[text dataUsingEncoding:NSUnicodeStringEncoding];
    NSAttributedString *decoded=[[[NSAttributedString alloc]initWithData:wide options:nil documentAttributes:&attributes error:&error]autorelease];
    CHECK(decoded && !error && [decoded.string isEqual:text]);
    puts("appkit-editor-primitives: accessibility descendant ambiguity/cycles/help, actual geometry notifications, copy/over/clear pixels, Unicode plain text");
    return 0;
} @catch(NSException *exception) { fprintf(stderr,"%s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2; } } }
