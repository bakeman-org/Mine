/* SPDX-License-Identifier: MIT */
#import <ApplicationServices/Pasteboard.h>
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#import <objc/runtime.h>

typedef PasteboardPromiseKeeperProcPtr PasteboardPromiseKeeper;
enum { noErr = 0, paramErr = -50, memFullErr = -108, transErr = -49,
       featureUnsupportedErr = -58 };

/* Carbon references and Cocoa share one pasteboard. Item identifiers belong
 * to the producer, while each reference owns its own promise callback. */
@class MineCarbonPasteboard, MineCarbonPasteboardState;
@interface MineCarbonFlavor : NSObject {
@public
    NSData *data;
    PasteboardFlavorFlags flags;
    __weak MineCarbonPasteboard *owner;
    uintptr_t origin;
    BOOL resolving;
}
@end
@implementation MineCarbonFlavor
- (void)dealloc {[data release];[super dealloc];}
@end
@interface MineCarbonItem : NSObject {
@public
    uintptr_t identifier;
    NSMutableArray *order;
    NSMutableDictionary *flavors;
}
@end
@implementation MineCarbonItem
- (instancetype)init {
    if((self=[super init])){order=[NSMutableArray new];flavors=[NSMutableDictionary new];}
    return self;
}
- (void)dealloc {[order release];[flavors release];[super dealloc];}
@end
@interface MineCarbonPasteboardState : NSObject {
@public
    __weak NSPasteboard *board;
    NSMutableArray *items;
    NSInteger revision;
    uint64_t generation;
    BOOL owned,scheduled,publishing;
    BOOL resolving;
}
- (void)refresh;
- (void)publish;
- (void)schedulePublication;
- (void)resolveAndPublish;
@end
@interface MineCarbonPasteboard : NSObject {
@public
    NSPasteboard *board;
    MineCarbonPasteboardState *state;
    PasteboardPromiseKeeper keeper;
    void *context;
    uint64_t seen;
}
@end
@interface MineCarbonReference : NSObject {@public __weak MineCarbonPasteboard *value;uintptr_t address;}
@end
@implementation MineCarbonReference
@end
static NSMutableArray *carbonReferences;
OSStatus PasteboardResolvePromises(PasteboardRef);
static void tracePasteboard(const char *op, MineCarbonPasteboard *ref, PasteboardItemID item,
                           NSString *type, NSUInteger bytes, OSStatus status) {
    if(getenv("MINE_TRACE_PASTEBOARD"))
        fprintf(stderr,"mine: Carbon pasteboard %s name=%s item=%p flavor=%s bytes=%lu status=%d\n",
                op,ref->board.name.UTF8String,item,type.UTF8String?type.UTF8String:"-",
                (unsigned long)bytes,status);
}
@implementation MineCarbonPasteboard
- (void)dealloc {
    /* Resolve while the caller's context is still alive. Promise records only
     * weakly reference us and cannot keep a destroyed producer alive. */
    PasteboardResolvePromises((PasteboardRef)self);
    for(MineCarbonItem *item in state->items)
        for(MineCarbonFlavor *flavor in item->flavors.allValues)
            if(flavor->origin==(uintptr_t)self)flavor->origin=0;
    @synchronized(MineCarbonPasteboard.class) {
        for(MineCarbonReference *record in [[carbonReferences copy]autorelease])
            if(record->address==(uintptr_t)self)[carbonReferences removeObjectIdenticalTo:record];
    }
    [state release];[board release];[super dealloc];
}
@end
static MineCarbonPasteboard *carbonPasteboard(PasteboardRef ref) {
    return [(id)ref isKindOfClass:MineCarbonPasteboard.class] ? (id)ref : nil;
}
static MineCarbonItem *carbonItem(MineCarbonPasteboardState *state, uintptr_t identifier) {
    for(MineCarbonItem *item in state->items)if(item->identifier==identifier)return item;
    return nil;
}
static OSStatus resolveFlavor(MineCarbonPasteboardState *state, MineCarbonItem *item,
                              NSString *type, MineCarbonFlavor *flavor,
                              MineCarbonPasteboard *explicitOwner) {
    if(flavor->data)return noErr;
    MineCarbonPasteboard *ref=explicitOwner&&flavor->origin==(uintptr_t)explicitOwner?
        explicitOwner:flavor->owner;
    if(!ref||!ref->keeper)return noPasteboardPromiseKeeperErr;
    if(flavor->resolving)return badPasteboardFlavorErr;
    flavor->resolving=YES;
    OSStatus status;
    @try {
        status=ref->keeper((PasteboardRef)ref,(void*)item->identifier,(CFStringRef)type,ref->context);
    } @finally {flavor->resolving=NO;}
    if(!status&&!flavor->data)status=badPasteboardFlavorErr;
    tracePasteboard("resolve",ref,(void*)item->identifier,type,flavor->data.length,status);
    return status;
}
@implementation MineCarbonPasteboardState
- (instancetype)init {
    if((self=[super init])){items=[NSMutableArray new];revision=-1;generation=1;}
    return self;
}
- (void)dealloc {[items release];[super dealloc];}
- (void)refresh {
    if(publishing)return;
    NSInteger current=board.changeCount;
    if(revision==current)return;
    [items removeAllObjects];owned=NO;revision=current;generation++;
    uintptr_t identifier=1;
    for(NSPasteboardItem *record in board.pasteboardItems) {
        MineCarbonItem *item=[MineCarbonItem new];item->identifier=identifier++;
        for(NSString *type in record.types) {
            NSData *bytes=[record dataForType:type];if(!bytes)continue;
            MineCarbonFlavor *flavor=[MineCarbonFlavor new];flavor->data=[bytes copy];
            [item->order addObject:type];item->flavors[type]=flavor;[flavor release];
        }
        if(item->order.count)[items addObject:item];[item release];
    }
}
- (void)publish {
    [self refresh];if(!owned||publishing)return;
    NSMutableArray *records=[NSMutableArray array];
    for(MineCarbonItem *item in items) {
        NSPasteboardItem *record=[NSPasteboardItem new];
        for(NSString *type in item->order) {
            MineCarbonFlavor *flavor=item->flavors[type];
            if(!flavor->data||(flavor->flags&1))continue;
            [record setData:flavor->data forType:type];
            /* Cocoa's standard string type and the Wayland UTF-8 offer use
             * the same actual text even when Carbon provided UTF-16. */
            if(![record.types containsObject:NSPasteboardTypeString] &&
               [type isEqual:@"public.utf16-plain-text"]) {
                const unsigned char *units=flavor->data.bytes;
                BOOL bom=flavor->data.length>=2&&((units[0]==0xff&&units[1]==0xfe)||(units[0]==0xfe&&units[1]==0xff));
                NSStringEncoding encoding=bom?NSUTF16StringEncoding:NSUTF16LittleEndianStringEncoding;
                NSString *text=[[[NSString alloc]initWithData:flavor->data encoding:encoding]autorelease];
                if(text)[record setString:text forType:NSPasteboardTypeString];
            }
        }
        if(record.types.count)[records addObject:record];[record release];
    }
    publishing=YES;
    @try {
        if([board clearContents]>=0) {
            if(records.count)[board writeObjects:records];
            revision=board.changeCount;
        } else owned=NO;
    } @finally {publishing=NO;}
}
- (void)schedulePublication {
    if(scheduled)return;
    scheduled=YES;
    /* The native Wayland clipboard transmits immutable bytes on its own
     * thread. Resolve on the producer's run loop before publishing, never
     * execute guest promise code from that native transmission thread. */
    [self performSelector:@selector(resolveAndPublish) withObject:nil afterDelay:0];
}
- (void)resolveAndPublish {
    scheduled=NO;[self refresh];if(!owned)return;
    NSArray *snapshot=[[items copy]autorelease];
    resolving=YES;
    @try {
        for(MineCarbonItem *item in snapshot)
            for(NSString *type in [[item->order copy]autorelease]) {
                MineCarbonFlavor *flavor=item->flavors[type];
                if(flavor&&!flavor->data)resolveFlavor(self,item,type,flavor,nil);
            }
    } @finally {resolving=NO;}
    [self publish];
}
@end
static char pasteboardStateKey;
OSStatus PasteboardCreate(CFStringRef name, PasteboardRef *out) {
    if(!out)return paramErr;*out=NULL;
    if(name&&![(id)name isKindOfClass:NSString.class])return paramErr;
    NSPasteboard *board;
    if(!name)board=[NSPasteboard pasteboardWithUniqueName];
    else if([(id)name isEqual:@"com.apple.pasteboard.clipboard"])board=NSPasteboard.generalPasteboard;
    else if([(id)name isEqual:@"com.apple.pasteboard.find"])board=[NSPasteboard pasteboardWithName:@"Apple CFPasteboard find"];
    else board=[NSPasteboard pasteboardWithName:(id)name];
    if(!board)return memFullErr;
    MineCarbonPasteboardState *state;
    @synchronized(board) {
        state=objc_getAssociatedObject(board,&pasteboardStateKey);
        if(!state) {
            state=[[[MineCarbonPasteboardState alloc]init]autorelease];state->board=board;
            objc_setAssociatedObject(board,&pasteboardStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [state refresh];
    }
    MineCarbonPasteboard *ref=[MineCarbonPasteboard new];
    ref->board=[board retain];ref->state=[state retain];ref->seen=state->generation;
    @synchronized(MineCarbonPasteboard.class) {
        if(!carbonReferences)carbonReferences=[NSMutableArray new];
        MineCarbonReference *record=[MineCarbonReference new];record->value=ref;record->address=(uintptr_t)ref;
        [carbonReferences addObject:record];[record release];
    }
    *out=(PasteboardRef)ref;return noErr;
}
OSStatus PasteboardCopyName(PasteboardRef ref, CFStringRef *name) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);
    if(!value||!name)return paramErr;
    *name=(CFStringRef)[value->board.name copy];return noErr;
}
OSStatus PasteboardClear(PasteboardRef ref) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value)return paramErr;
    MineCarbonPasteboardState *state=value->state;
    @synchronized(state) {
        NSInteger revision=[value->board clearContents];if(revision<0)return transErr;
        [state->items removeAllObjects];state->revision=revision;state->owned=YES;
        state->generation++;value->seen=state->generation;
    }
    tracePasteboard("clear",value,NULL,nil,0,noErr);return noErr;
}
PasteboardSyncFlags PasteboardSynchronize(PasteboardRef ref) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value)return 0;
    MineCarbonPasteboardState *state=value->state;
    @synchronized(state) {
        [state refresh];
        PasteboardSyncFlags flags=(value->seen!=state->generation?kPasteboardModified:0)|
                     (state->owned?kPasteboardClientIsOwner:0);
        value->seen=state->generation;return flags;
    }
}
OSStatus PasteboardGetItemCount(PasteboardRef ref, ItemCount *count) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value||!count)return paramErr;
    @synchronized(value->state){[value->state refresh];*count=(ItemCount)value->state->items.count;}
    tracePasteboard("count",value,NULL,nil,*count,noErr);return noErr;
}
OSStatus PasteboardGetItemIdentifier(PasteboardRef ref, CFIndex index, PasteboardItemID *identifier) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value||!identifier)return paramErr;
    *identifier=NULL;
    @synchronized(value->state) {
        [value->state refresh];NSArray *items=value->state->items;
        if(index<1||(NSUInteger)index>items.count)return badPasteboardIndexErr;
        *identifier=(void*)((MineCarbonItem*)items[(NSUInteger)index-1])->identifier;
    }
    return noErr;
}
OSStatus PasteboardCopyItemFlavors(PasteboardRef ref, PasteboardItemID identifier, CFArrayRef *flavors) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value||!flavors)return paramErr;*flavors=NULL;
    @synchronized(value->state) {
        [value->state refresh];MineCarbonItem *item=carbonItem(value->state,(uintptr_t)identifier);
        if(!item)return badPasteboardItemErr;
        *flavors=(CFArrayRef)[item->order copy];return noErr;
    }
}
OSStatus PasteboardGetItemFlavorFlags(PasteboardRef ref, PasteboardItemID identifier,
                                     CFStringRef type, PasteboardFlavorFlags *flags) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);
    if(!value||!type||!flags)return paramErr;*flags=0;
    @synchronized(value->state) {
        [value->state refresh];MineCarbonItem *item=carbonItem(value->state,(uintptr_t)identifier);
        if(!item)return badPasteboardItemErr;
        MineCarbonFlavor *flavor=item->flavors[(id)type];if(!flavor)return badPasteboardFlavorErr;
        *flags=flavor->flags|(!flavor->data?512:0);return noErr;
    }
}
OSStatus PasteboardCopyItemFlavorData(PasteboardRef ref, PasteboardItemID identifier,
                                     CFStringRef type, CFDataRef *data) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);
    if(!value||!type||!data)return paramErr;*data=NULL;
    @synchronized(value->state) {
        [value->state refresh];MineCarbonItem *item=carbonItem(value->state,(uintptr_t)identifier);
        if(!item)return badPasteboardItemErr;
        MineCarbonFlavor *flavor=item->flavors[(id)type];if(!flavor)return badPasteboardFlavorErr;
        OSStatus result=resolveFlavor(value->state,item,(id)type,flavor,nil);if(result)return result;
        *data=(CFDataRef)[flavor->data retain];
        tracePasteboard("read",value,identifier,(id)type,flavor->data.length,noErr);return noErr;
    }
}
OSStatus PasteboardPutItemFlavor(PasteboardRef ref, PasteboardItemID identifier, CFStringRef type,
                                CFDataRef bytes, PasteboardFlavorFlags flags) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);
    if(!value||![(id)type isKindOfClass:NSString.class]||![(id)type length]||
       (bytes&&![(id)bytes isKindOfClass:NSData.class]))return paramErr;
    if(flags&~7u)return featureUnsupportedErr;
    MineCarbonPasteboardState *state=value->state;
    @synchronized(state) {
        [state refresh];if(!state->owned)return notPasteboardOwnerErr;
        if(!bytes&&!value->keeper)return noPasteboardPromiseKeeperErr;
        MineCarbonItem *item=carbonItem(state,(uintptr_t)identifier);
        if(!item){item=[[[MineCarbonItem alloc]init]autorelease];item->identifier=(uintptr_t)identifier;[state->items addObject:item];}
        MineCarbonFlavor *flavor=item->flavors[(id)type];
        if(flavor&&(flavor->data||flavor->origin!=(uintptr_t)value))return duplicatePasteboardFlavorErr;
        if(!flavor){flavor=[[[MineCarbonFlavor alloc]init]autorelease];[item->order addObject:(id)type];item->flavors[(id)type]=flavor;flavor->owner=value;flavor->origin=(uintptr_t)value;}
        flavor->data=[(id)bytes copy];flavor->flags=flags;
        state->generation++;value->seen=state->generation;
        if(!state->resolving)[state schedulePublication];
    }
    tracePasteboard(bytes?"put":"promise",value,identifier,(id)type,[(id)bytes length],noErr);return noErr;
}
OSStatus PasteboardSetPromiseKeeper(PasteboardRef ref, PasteboardPromiseKeeper keeper, void *context) {
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value)return paramErr;
    value->keeper=keeper;value->context=context;return noErr;
}
OSStatus PasteboardResolvePromises(PasteboardRef ref) {
    if(!ref) {
        NSArray *references;
        @synchronized(MineCarbonPasteboard.class){references=[[carbonReferences copy]autorelease];}
        OSStatus result=noErr;
        for(MineCarbonReference *record in references) {
            MineCarbonPasteboard *value=record->value;
            if(value){OSStatus status=PasteboardResolvePromises((PasteboardRef)value);if(status&&!result)result=status;}
        }
        return result;
    }
    MineCarbonPasteboard *value=carbonPasteboard(ref);if(!value)return paramErr;
    MineCarbonPasteboardState *state=value->state;OSStatus result=noErr;
    @synchronized(state) {
        [state refresh];if(!state->owned)return noErr;
        for(MineCarbonItem *item in [[state->items copy]autorelease])
            for(NSString *type in [[item->order copy]autorelease]) {
                MineCarbonFlavor *flavor=item->flavors[type];
                if(flavor&&!flavor->data&&flavor->origin==(uintptr_t)value) {
                    OSStatus status=resolveFlavor(state,item,type,flavor,value);if(status&&!result)result=status;
                }
            }
        [state publish];
    }
    return result;
}

