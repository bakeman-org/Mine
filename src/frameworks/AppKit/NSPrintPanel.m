/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import <AppKit/NSPrintPanel.h>
#import <AppKit/NSSavePanel.h>
@implementation NSPrintPanel {
    NSMutableArray *_accessories;
}
+ (NSPrintPanel *)printPanel { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if((self=[super init])){_accessories=[NSMutableArray new];_options=NSPrintPanelShowsCopies|NSPrintPanelShowsPageRange|NSPrintPanelShowsPreview;}
    return self;
}
- (NSArray *)accessoryControllers { return [[_accessories copy] autorelease]; }
- (void)addAccessoryController:(NSViewController *)controller { if(controller && ![_accessories containsObject:controller])[_accessories addObject:controller]; }
- (void)removeAccessoryController:(NSViewController *)controller { [_accessories removeObjectIdenticalTo:controller]; }
- (NSModalResponse)runModal { return [self runModalWithPrintInfo:NSPrintInfo.sharedPrintInfo]; }
- (NSModalResponse)runModalWithPrintInfo:(NSPrintInfo *)info {
    if(![info isKindOfClass:NSPrintInfo.class])return NSModalResponseCancel;
    [info retain];[_printInfo release];_printInfo=info;
    NSSavePanel *panel=[NSSavePanel savePanel];
    panel.allowedFileTypes=@[@"pdf"];panel.prompt=self.defaultButtonTitle ?: NSLocalizedString(@"Save PDF",nil);
    NSString *title=NSPrintOperation.currentOperation.jobTitle;
    panel.nameFieldStringValue=[(title.length?title:NSLocalizedString(@"Document",nil)) stringByAppendingPathExtension:@"pdf"];
    if(_accessories.count)panel.accessoryView=[_accessories.lastObject view];
    NSModalResponse response=[panel runModal];
    if(response==NSModalResponseOK && panel.URL) {
        info.jobDisposition=NSPrintSaveJob;info.dictionary[NSPrintJobSavingURL]=panel.URL;
    }
    return response;
}
- (void)beginSheetWithPrintInfo:(NSPrintInfo *)info modalForWindow:(NSWindow *)window delegate:(id)delegate
                 didEndSelector:(SEL)selector contextInfo:(void *)context {
    if(![info isKindOfClass:NSPrintInfo.class])return;
    [info retain];[_printInfo release];_printInfo=info;
    NSSavePanel *panel=[NSSavePanel savePanel];panel.allowedFileTypes=@[@"pdf"];
    panel.prompt=self.defaultButtonTitle ?: NSLocalizedString(@"Save PDF",nil);
    if(_accessories.count)panel.accessoryView=[_accessories.lastObject view];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
        if(response==NSModalResponseOK && panel.URL){info.jobDisposition=NSPrintSaveJob;info.dictionary[NSPrintJobSavingURL]=panel.URL;}
        if(selector && [delegate respondsToSelector:selector])
            ((void (*)(id,SEL,id,NSInteger,void *))[delegate methodForSelector:selector])(delegate,selector,self,response,context);
    }];
}
- (void)dealloc {
    [_accessories release];[_printInfo release];[_defaultButtonTitle release];[_helpAnchor release];[_jobStyleHint release];[super dealloc];
}
@end
