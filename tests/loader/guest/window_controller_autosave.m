/* SPDX-License-Identifier: MIT -- authored public controller/window behavior fixture. */
#import <AppKit/AppKit.h>
#import <Foundation/NSAutoreleasePool.h>
#include <stdio.h>
#include <unistd.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"controller-autosave:%d check%u %s\n",__LINE__,checks,#x);return 1;}}while(0)
@interface AutosaveWindow:NSWindow
@property NSUInteger applications;
@end
@implementation AutosaveWindow
- (BOOL)setFrameAutosaveName:(NSString*)name {self.applications++;return [super setFrameAutosaveName:name];}
@end
static AutosaveWindow*window(void){return [[AutosaveWindow alloc]initWithContentRect:NSMakeRect(31,47,140,90) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];}
@interface LazyAutosave:NSWindowController
@property NSUInteger loads,wills,dids;
@property BOOL appliedBeforeDid;
@end
@implementation LazyAutosave
- (void)windowWillLoad {self.wills++;}
- (void)loadWindow {self.loads++;AutosaveWindow*w=window();self.window=w;[w release];}
- (void)windowDidLoad {self.dids++;self.appliedBeforeDid=[self.window.frameAutosaveName isEqual:self.windowFrameAutosaveName];}
@end
int main(void){@autoreleasepool {
 NSString*name=[NSString stringWithFormat:@"MineControllerAutosave-%d",getpid()];NSString*other=[name stringByAppendingString:@"-other"];[NSWindow removeFrameUsingName:name];[NSWindow removeFrameUsingName:other];
 AutosaveWindow*writer=window();NSRect saved=NSMakeRect(101,91,360,250);[writer setFrame:saved display:NO];[writer saveFrameUsingName:name];[writer release];
 LazyAutosave*c=[[LazyAutosave alloc]initWithWindowNibName:@"OnlyAuthoredLazyLoader"];CHECK(!c.isWindowLoaded);CHECK([c.windowFrameAutosaveName isEqual:@""]);CHECK(c.loads==0&&c.wills==0&&c.dids==0);
 NSMutableString*mutable=[NSMutableString stringWithString:name];c.windowFrameAutosaveName=mutable;[mutable appendString:@"-mutated"];CHECK([c.windowFrameAutosaveName isEqual:name]);CHECK(!c.isWindowLoaded&&c.loads==0);
 AutosaveWindow*first=[c.window retain];CHECK(c.isWindowLoaded&&c.loads==1&&c.wills==1&&c.dids==1);CHECK(c.appliedBeforeDid);CHECK(first.windowController==c);CHECK([first.frameAutosaveName isEqual:name]);CHECK(NSEqualRects(first.frame,saved));CHECK(first.applications==1);
 NSRect moved=NSMakeRect(122,83,380,260);[first setFrame:moved display:NO];AutosaveWindow*second=window();c.window=second;CHECK([first.frameAutosaveName isEqual:@""]);CHECK(first.windowController==nil);CHECK(second.windowController==c);CHECK([second.frameAutosaveName isEqual:name]);CHECK(NSEqualRects(second.frame,moved));CHECK(c.loads==1);
 c.windowFrameAutosaveName=other;CHECK([second.frameAutosaveName isEqual:other]);CHECK([c.windowFrameAutosaveName isEqual:other]);c.windowFrameAutosaveName=@"";CHECK([second.frameAutosaveName isEqual:@""]);CHECK([c.windowFrameAutosaveName isEqual:@""]);c.windowFrameAutosaveName=nil;CHECK([c.windowFrameAutosaveName isEqual:@""]);
 c.windowFrameAutosaveName=name;c.window=nil;CHECK(!c.isWindowLoaded);CHECK([second.frameAutosaveName isEqual:@""]);CHECK(second.windowController==nil);c.window=first;CHECK([first.frameAutosaveName isEqual:name]);CHECK(NSEqualRects(first.frame,moved));
 // A name changed directly on the old window is not controller-owned metadata.
 CHECK([first setFrameAutosaveName:other]);c.window=second;CHECK([first.frameAutosaveName isEqual:other]);CHECK([second.frameAutosaveName isEqual:name]);
 NSAutoreleasePool*ownerPool=[NSAutoreleasePool new];NSWindowController*recipient=[[NSWindowController alloc]initWithWindow:nil];recipient.windowFrameAutosaveName=@"";recipient.window=second;CHECK(!c.isWindowLoaded);CHECK(second.windowController==recipient);CHECK([second.frameAutosaveName isEqual:@""]);CHECK([c.windowFrameAutosaveName isEqual:name]);
 [recipient release];[ownerPool drain];CHECK(second.windowController==nil);CHECK([second.frameAutosaveName isEqual:@""]);[c release];[first release];[second release];
 // The default controller metadata does not erase an existing nib window name.
 NSAutoreleasePool*lifetimePool=[NSAutoreleasePool new];AutosaveWindow*preconfigured=window();CHECK([preconfigured setFrameAutosaveName:name]);NSWindowController*explicit=[[NSWindowController alloc]initWithWindow:preconfigured];CHECK([explicit.windowFrameAutosaveName isEqual:@""]);CHECK([preconfigured.frameAutosaveName isEqual:name]);NSString*lifetimeName=[other stringByAppendingString:@"-lifetime"];explicit.windowFrameAutosaveName=lifetimeName;[explicit release];[lifetimePool drain];CHECK(preconfigured.windowController==nil);CHECK([preconfigured.frameAutosaveName isEqual:lifetimeName]);[NSWindow removeFrameUsingName:lifetimeName];[preconfigured release];
 LazyAutosave*empty=[[LazyAutosave alloc]initWithWindowNibName:@"MustRemainUnloaded"];BOOL raised=NO;@try{empty.windowFrameAutosaveName=(id)NSNull.null;}@catch(NSException*e){raised=[e.name isEqual:NSInvalidArgumentException];}CHECK(raised);CHECK(!empty.isWindowLoaded&&empty.loads==0);CHECK([empty.windowFrameAutosaveName isEqual:@""]);[empty release];
 [NSWindow removeFrameUsingName:name];[NSWindow removeFrameUsingName:other];
}printf("controller-autosave:%u checks lazy copy replacement handoff persistence clear lifetime\n",checks);return 0;}
