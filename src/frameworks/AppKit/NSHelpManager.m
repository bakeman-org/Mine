/* SPDX-License-Identifier: MIT -- bundle-local HTML books and owned context help.
 * Help content comes from the application's bundle. The host's URL opener
 * displays resolved anchors; no Apple Help index/server is fabricated.
 */
#import <AppKit/AppKit.h>
#import <AppKit/NSHelpManager.h>
#import <AppKit/NSPanel.h>
#import <objc/runtime.h>
#include <dispatch/dispatch.h>
static char contextHelpKey;
static BOOL contextHelpMode;
@implementation NSHelpManager {
    NSMutableDictionary *_books;
    NSPanel *_contextPanel;
}
+ (instancetype)sharedHelpManager {
    static NSHelpManager *manager;static dispatch_once_t once;
    dispatch_once(&once,^{manager=[self new];});return manager;
}
- (instancetype)init {if((self=[super init]))_books=[NSMutableDictionary new];return self;}
+ (BOOL)isContextHelpModeActive {@synchronized(self){return contextHelpMode;}}
+ (void)setContextHelpModeActive:(BOOL)active {@synchronized(self){contextHelpMode=!!active;}}
- (void)setContextHelp:(NSAttributedString *)help forObject:(id)object {
    if(!object)return;
    if(help&&![help isKindOfClass:NSAttributedString.class])@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Context help must be attributed text" userInfo:nil];
    objc_setAssociatedObject(object,&contextHelpKey,help,OBJC_ASSOCIATION_COPY_NONATOMIC);
}
- (NSAttributedString *)contextHelpForObject:(id)object{return object?objc_getAssociatedObject(object,&contextHelpKey):nil;}
- (void)removeContextHelpForObject:(id)object{[self setContextHelp:nil forObject:object];}
- (BOOL)showContextHelpForObject:(id)object locationHint:(NSPoint)point {
    NSAttributedString *help=[self contextHelpForObject:object];if(!help.length||!NSThread.isMainThread)return NO;
    if(!_contextPanel){_contextPanel=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,420,180)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
        _contextPanel.releasedWhenClosed=NO;_contextPanel.title=@"Help";}
    NSScrollView *scroll=[[[NSScrollView alloc]initWithFrame:NSMakeRect(0,0,420,180)]autorelease];
    scroll.hasVerticalScroller=YES;scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    NSTextView *text=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,400,180)]autorelease];text.editable=NO;
    [text.textStorage setAttributedString:help];scroll.documentView=text;_contextPanel.contentView=scroll;
    [_contextPanel setFrameOrigin:point];[_contextPanel makeKeyAndOrderFront:self];return YES;
}
- (BOOL)registerBooksInBundle:(NSBundle *)bundle {
    if(!bundle)return NO;NSDictionary *info=bundle.infoDictionary;
    NSString *folder=info[@"CFBundleHelpBookFolder"],*name=info[@"CFBundleHelpBookName"];
    if(![folder isKindOfClass:NSString.class]||!folder.length||![name isKindOfClass:NSString.class]||!name.length)return NO;
    NSString *path=[bundle pathForResource:folder ofType:nil];BOOL directory=NO;
    if(!path||![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory]||!directory)return NO;
    NSBundle *book=[NSBundle bundleWithPath:path];NSDictionary *bookInfo=book.infoDictionary;
    NSString *resources=book.resourcePath ?: path,*entry=bookInfo[@"HPDBookAccessPath"];
    if(![entry isKindOfClass:NSString.class]||!entry.length)entry=@"index.html";
    @synchronized(self){_books[name]=@{@"root":resources,@"entry":entry};}
    return YES;
}
- (NSArray *)selectedBooks:(NSString *)book {
    [self registerBooksInBundle:NSBundle.mainBundle];
    @synchronized(self){return book?(_books[book]?@[_books[book]]:@[]):[[_books.allValues copy]autorelease];}
}
- (NSURL *)URLForAnchor:(NSString *)anchor book:(NSString *)name {
    for(NSDictionary *book in [self selectedBooks:name]) {
        NSString *root=book[@"root"],*entry=[root stringByAppendingPathComponent:book[@"entry"]];
        NSMutableArray *paths=[NSMutableArray arrayWithObject:entry];
        if(anchor.length)for(NSString *relative in [NSFileManager.defaultManager subpathsAtPath:root])
            if([@[@"html",@"htm"]containsObject:relative.pathExtension.lowercaseString]){
                NSString *path=[root stringByAppendingPathComponent:relative];if(![path isEqual:entry])[paths addObject:path];}
        for(NSString *path in paths) {
            if(![NSFileManager.defaultManager fileExistsAtPath:path])continue;
            if(anchor.length){NSString *html=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];BOOL found=NO;
                for(NSString *attribute in @[@"id",@"name"])for(NSString *quote in @[@"\"",@"'"])
                    if([html rangeOfString:[NSString stringWithFormat:@"%@=%@%@%@",attribute,quote,anchor,quote]].location!=NSNotFound)found=YES;
                if(!html||!found)continue;}
            NSURLComponents *url=[NSURLComponents componentsWithURL:[NSURL fileURLWithPath:path]resolvingAgainstBaseURL:NO];
            url.fragment=anchor;return url.URL;
        }
    }return nil;
}
- (void)openHelpAnchor:(NSString *)anchor inBook:(NSString *)book {
    NSURL *url=[self URLForAnchor:anchor book:book];
    if(!url||![NSWorkspace.sharedWorkspace openURL:url])
        @throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"The requested local help anchor cannot be opened" userInfo:nil];
}
- (void)findString:(NSString *)query inBook:(NSString *)name {
    if(!query.length)return;
    // A bounded search through supplied text documents gives a real result even
    // when a bundle has no Apple-specific binary help index.
    for(NSDictionary *book in [self selectedBooks:name]) {
        NSString *root=book[@"root"];
        for(NSString *relative in [NSFileManager.defaultManager subpathsAtPath:root]) {
            if(![@[@"html",@"htm",@"txt"]containsObject:relative.pathExtension.lowercaseString])continue;
            NSString *path=[root stringByAppendingPathComponent:relative];NSData *bytes=[NSData dataWithContentsOfFile:path];
            NSString *text=nil;
            if([relative.pathExtension.lowercaseString isEqual:@"txt"])text=[[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding]autorelease];
            else text=[[[[NSAttributedString alloc]initWithHTML:bytes documentAttributes:NULL]autorelease]string];
            if(text&&[text rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound) {
                if(![NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]])@throw[NSException exceptionWithName:NSInternalInconsistencyException reason:@"The help result cannot be opened" userInfo:nil];
                return;
            }
        }
    }
}
- (void)dealloc{[_books release];[_contextPanel orderOut:nil];[_contextPanel release];[super dealloc];}
@end
