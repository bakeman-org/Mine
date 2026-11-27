/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import <AppKit/NSUserDefaultsController.h>
@interface MineEditorReference : NSObject
@property(nonatomic,weak) id<NSEditor> editor;
@end
@implementation MineEditorReference
@end
@implementation NSController {
    NSMutableArray *_editors;
}
- (BOOL)isEditing {
    for(MineEditorReference *entry in _editors)if(entry.editor)return YES;
    return NO;
}
- (void)objectDidBeginEditing:(id<NSEditor>)editor {
    if(!editor)return;
    for(MineEditorReference *entry in _editors)if(entry.editor==editor)return;
    [self willChangeValueForKey:@"editing"];
    if(!_editors)_editors=[NSMutableArray new];
    MineEditorReference *entry=[[[MineEditorReference alloc] init] autorelease];entry.editor=editor;
    [_editors addObject:entry];[self didChangeValueForKey:@"editing"];
}
- (void)objectDidEndEditing:(id<NSEditor>)editor {
    [self willChangeValueForKey:@"editing"];
    for(NSUInteger i=_editors.count;i;--i)
        if(![_editors[i-1] editor] || [_editors[i-1] editor]==editor)[_editors removeObjectAtIndex:i-1];
    [self didChangeValueForKey:@"editing"];
}
- (BOOL)commitEditing {
    for(MineEditorReference *entry in [[_editors copy] autorelease]){
        id<NSEditor> editor=entry.editor;
        if(editor && ![editor commitEditing])return NO;
    }
    return YES;
}
- (void)discardEditing {
    for(MineEditorReference *entry in [[_editors copy] autorelease])[entry.editor discardEditing];
}
- (void)dealloc { [_editors release];[super dealloc]; }
@end

@interface NSUserDefaults (MineControllerPreferences)
- (id)mineValueAfterRemovingKey:(NSString *)key;
- (id)mineFrozenPreferenceValue:(id)value;
@end
@interface NSUserDefaultsController (MineValues)
- (void)mineWriteValue:(id)value key:(NSString *)key;
@end
@interface MineDefaultsValues : NSObject {
  @public
    NSMutableDictionary *snapshot;
}
@property(nonatomic,weak) NSUserDefaultsController *controller;
@end
@implementation MineDefaultsValues
- (instancetype)init { if((self=[super init]))snapshot=[NSMutableDictionary new];return self; }
- (id)valueForKey:(NSString *)key { return snapshot[key]; }
- (void)setValue:(id)value forKey:(NSString *)key { [self.controller mineWriteValue:value key:key]; }
- (void)dealloc { [snapshot release];[super dealloc]; }
@end

@implementation NSUserDefaultsController {
    NSUserDefaults *_defaults;
    NSDictionary *_initial;
    NSMutableDictionary *_pending;
    MineDefaultsValues *_values;
    BOOL _immediate,_refreshing,_refreshAgain;
}
+ (NSUserDefaultsController *)sharedUserDefaultsController {
    static NSUserDefaultsController *shared;
    @synchronized(self){if(!shared)shared=[[self alloc] initWithDefaults:nil initialValues:nil];return shared;}
}
- (instancetype)init { return [self initWithDefaults:nil initialValues:nil]; }
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults initialValues:(NSDictionary *)values {
    if((self=[super init])){
        _defaults=[(defaults ?: NSUserDefaults.standardUserDefaults) retain];
        _initial=values ? [[_defaults mineFrozenPreferenceValue:values] retain] : nil;
        _pending=[NSMutableDictionary new];_values=[MineDefaultsValues new];_values.controller=self;_immediate=YES;
        [self mineRefresh];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(mineDefaultsChanged:)
            name:NSUserDefaultsDidChangeNotification object:_defaults];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if([coder decodeBoolForKey:@"NSSharedInstance"]){[self release];return [NSUserDefaultsController.sharedUserDefaultsController retain];}
    if((self=[self initWithDefaults:nil initialValues:[coder decodeObjectForKey:@"NSInitialValues"]]))
        if([coder containsValueForKey:@"NSAppliesImmediately"])self.appliesImmediately=[coder decodeBoolForKey:@"NSAppliesImmediately"];
    return self;
}
- (NSUserDefaults *)defaults { return _defaults; }
- (id)values { return _values; }
- (NSDictionary *)initialValues { return _initial; }
- (void)setInitialValues:(NSDictionary *)values {
    NSDictionary *copy=values ? [[_defaults mineFrozenPreferenceValue:values] retain] : nil;
    [_initial release];_initial=copy;[self mineRefresh];
}
- (BOOL)appliesImmediately { return _immediate; }
- (void)setAppliesImmediately:(BOOL)value {
    if(_immediate==value)return;
    _immediate=value;
    if(value)[self save:nil];
}
- (BOOL)hasUnappliedChanges { return _pending.count!=0; }
- (NSDictionary *)mineEffectiveValues {
    NSMutableDictionary *next=[NSMutableDictionary dictionaryWithDictionary:_initial ?: @{}];
    [next addEntriesFromDictionary:_defaults.dictionaryRepresentation];
    for(NSString *key in _pending){
        id value=_pending[key];
        if(value==NSNull.null)value=[_defaults mineValueAfterRemovingKey:key] ?: _initial[key];
        if(value)next[key]=value;else [next removeObjectForKey:key];
    }
    return next;
}
- (void)mineRefresh {
    if(_refreshing){_refreshAgain=YES;return;}
    _refreshing=YES;
    @try {
        do {
            _refreshAgain=NO;
            NSDictionary *next=[[self mineEffectiveValues] copy];
            NSMutableSet *keys=[NSMutableSet setWithArray:_values->snapshot.allKeys];[keys addObjectsFromArray:next.allKeys];
            @try {
                for(NSString *key in keys){
                    id old=_values->snapshot[key],value=next[key];
                    if(old==value || [old isEqual:value])continue;
                    [_values willChangeValueForKey:key];
                    if(value)_values->snapshot[key]=value;else [_values->snapshot removeObjectForKey:key];
                    [_values didChangeValueForKey:key];
                }
            } @finally { [next release]; }
        } while(_refreshAgain);
    } @finally { _refreshing=NO; }
}
- (void)mineDefaultsChanged:(NSNotification *)note { [self mineRefresh]; }
- (void)mineWriteValue:(id)value key:(NSString *)key {
    if(![key isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"Expected a preference key");
    if(_immediate){[_defaults setObject:value forKey:key];return;}
    value=value ? [_defaults mineFrozenPreferenceValue:value] : NSNull.null;
    [self willChangeValueForKey:@"hasUnappliedChanges"];
    id saved=[_defaults objectForKey:key] ?: _initial[key];
    if(value!=NSNull.null && [value isEqual:saved])[_pending removeObjectForKey:key];else _pending[key]=value;
    [self didChangeValueForKey:@"hasUnappliedChanges"];[self mineRefresh];
}
- (void)save:(id)sender {
    if(![self commitEditing])return;
    NSDictionary *pending=[[_pending copy] autorelease];
    [self willChangeValueForKey:@"hasUnappliedChanges"];
    for(NSString *key in pending)[_defaults setObject:pending[key]==NSNull.null ? nil : pending[key] forKey:key];
    for(NSString *key in pending)if([_pending[key] isEqual:pending[key]])[_pending removeObjectForKey:key];
    [self didChangeValueForKey:@"hasUnappliedChanges"];
    [_defaults synchronize];[self mineRefresh];
}
- (void)revert:(id)sender {
    [self discardEditing];
    [self willChangeValueForKey:@"hasUnappliedChanges"];[_pending removeAllObjects];
    [self didChangeValueForKey:@"hasUnappliedChanges"];[self mineRefresh];
}
- (void)revertToInitialValues:(id)sender {
    [self revert:sender];
    for(NSString *key in _initial)[self mineWriteValue:_initial[key] key:key];
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];_values.controller=nil;
    [_values release];[_pending release];[_defaults release];[_initial release];[super dealloc];
}
@end
