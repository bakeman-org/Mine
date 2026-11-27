/* SPDX-License-Identifier: MIT -- compose using the desktop handler and present a native menu. */
#import <AppKit/AppKit.h>
#import <AppKit/NSSharingService.h>
static NSString *encodeField(NSString *value) {
    return [value stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"]];
}
@implementation NSSharingService
+ (instancetype)sharingServiceNamed:(NSString *)name {
    return [name isEqual:NSSharingServiceNameComposeEmail]?[[[self alloc] init] autorelease]:nil;
}
+ (NSArray *)sharingServicesForItems:(NSArray *)items {
    NSSharingService *mail=[self sharingServiceNamed:NSSharingServiceNameComposeEmail];
    return [mail canPerformWithItems:items]?@[mail]:@[];
}
- (NSString *)title { return NSLocalizedString(@"Mail",nil); }
- (NSString *)menuItemTitle { return [self title]; }
- (NSImage *)image { return [NSImage imageNamed:@"NSShareTemplate"]; }
- (BOOL)canPerformWithItems:(NSArray *)items {
    if(![items isKindOfClass:NSArray.class] || !items.count)return NO;
    for(id value in items)if(![value isKindOfClass:NSString.class] &&
        (![value isKindOfClass:NSURL.class] || [(NSURL *)value isFileURL]))return NO;
    return YES;
}
- (void)performWithItems:(NSArray *)items {
    id<NSSharingServiceDelegate> target=self.delegate;
    BOOL valid=[self canPerformWithItems:items];
    NSMutableArray *addresses=[NSMutableArray array],*content=[NSMutableArray array];
    for(id value in self.recipients){
        if(![value isKindOfClass:NSString.class]){valid=NO;break;}
        [addresses addObject:encodeField(value)];
    }
    if(valid) {
        for(id value in items)[content addObject:[value isKindOfClass:NSString.class]?value:[(NSURL *)value absoluteString]];
        if([target respondsToSelector:@selector(sharingService:willShareItems:)])[target sharingService:self willShareItems:items];
        NSString *uri=[NSString stringWithFormat:@"mailto:%@?subject=%@&body=%@",[addresses componentsJoinedByString:@","],
                        encodeField(self.subject ?: @""),encodeField([content componentsJoinedByString:@"\n"])];
        valid=[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:uri]];
    }
    if(valid) {
        if([target respondsToSelector:@selector(sharingService:didShareItems:)])[target sharingService:self didShareItems:items];
    } else if([target respondsToSelector:@selector(sharingService:didFailToShareItems:error:)]) {
        [target sharingService:self didFailToShareItems:items error:[NSError errorWithDomain:NSCocoaErrorDomain
            code:3328 userInfo:@{NSLocalizedDescriptionKey:@"The desktop email composer could not open these items."}]];
    }
}
- (void)dealloc { [_recipients release];[_subject release];[super dealloc]; }
@end
@implementation NSSharingServicePicker {
    NSArray *_items;
}
- (instancetype)initWithItems:(NSArray *)items {
    if(![items isKindOfClass:NSArray.class]){[self release];return nil;}
    if((self=[super init]))_items=[items copy];return self;
}
- (void)mineChoose:(NSMenuItem *)sender {
    NSSharingService *service=sender.representedObject;
    id<NSSharingServicePickerDelegate> delegate=self.delegate;
    if([delegate respondsToSelector:@selector(sharingServicePicker:delegateForSharingService:)])
        service.delegate=[delegate sharingServicePicker:self delegateForSharingService:service];
    if([delegate respondsToSelector:@selector(sharingServicePicker:didChooseSharingService:)])
        [delegate sharingServicePicker:self didChooseSharingService:service];
    [service performWithItems:_items];
}
- (void)showRelativeToRect:(NSRect)rect ofView:(NSView *)view preferredEdge:(NSRectEdge)edge {
    NSArray *services=[NSSharingService sharingServicesForItems:_items];
    id<NSSharingServicePickerDelegate> delegate=self.delegate;
    if([delegate respondsToSelector:@selector(sharingServicePicker:sharingServicesForItems:proposedSharingServices:)])
        services=[delegate sharingServicePicker:self sharingServicesForItems:_items proposedSharingServices:services];
    NSMenu *menu=[[[NSMenu alloc] initWithTitle:@""] autorelease];
    for(NSSharingService *service in services) {
        if(![service canPerformWithItems:_items])continue;
        NSMenuItem *item=[menu addItemWithTitle:service.menuItemTitle action:@selector(mineChoose:) keyEquivalent:@""];
        item.target=self;item.representedObject=service;item.image=service.image;
    }
    NSPoint p=rect.origin;
    if(edge==NSMaxXEdge)p.x=NSMaxX(rect);
    if(edge==NSMaxYEdge)p.y=NSMaxY(rect);
    if(![menu popUpMenuPositioningItem:nil atLocation:p inView:view] && [delegate respondsToSelector:@selector(sharingServicePicker:didChooseSharingService:)])
        [delegate sharingServicePicker:self didChooseSharingService:nil];
}
- (void)dealloc { [_items release];[super dealloc]; }
@end
