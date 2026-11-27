/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
static char columnBindingKey, columnModelChange;
@interface MineColumnArrayBinding : NSObject {
@public
    __weak NSTableColumn *column;
    id model;
    NSString *path;
    NSDictionary *options;
    NSValueTransformer *transformer;
    NSArray *values;
    BOOL observing;
}
- (void)disconnect;
@end
@implementation MineColumnArrayBinding
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if(context!=&columnModelChange){[super observeValueForKeyPath:key ofObject:object change:change context:context];return;}
    id next=[model valueForKeyPath:path];
    if(transformer)next=[transformer transformedValue:next];
    if(next && ![next isKindOfClass:NSArray.class])
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"A table column value binding requires an array" userInfo:nil] raise];
    NSArray *copy=[next copy];[values release];values=copy;
    [column.tableView reloadData];
}
- (void)disconnect {
    if(observing){observing=NO;[model removeObserver:self forKeyPath:path context:&columnModelChange];}
}
- (void)dealloc { [self disconnect];[model release];[path release];[options release];[transformer release];[values release];[super dealloc]; }
@end

@implementation NSTableColumn (MineArrayValueBinding)
- (void)bind:(NSString *)name toObject:(id)source withKeyPath:(NSString *)path options:(NSDictionary *)opts {
    if(![name isEqual:NSValueBinding]){[super bind:name toObject:source withKeyPath:path options:opts];return;}
    if(!source || !path.length)[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Missing table column binding source or path" userInfo:nil] raise];
    [self unbind:name];
    MineColumnArrayBinding *binding=[MineColumnArrayBinding new];
    binding->column=self;binding->model=[source retain];binding->path=[path copy];binding->options=[(opts ?: @{}) copy];
    binding->transformer=[(opts[NSValueTransformerBindingOption] ?: [NSValueTransformer valueTransformerForName:opts[NSValueTransformerNameBindingOption]]) retain];
    @try {
        [source addObserver:binding forKeyPath:path options:NSKeyValueObservingOptionInitial context:&columnModelChange];
        binding->observing=YES;
        objc_setAssociatedObject(self,&columnBindingKey,binding,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.tableView reloadData];
    }@finally{[binding release];}
}
- (void)unbind:(NSString *)name {
    if(![name isEqual:NSValueBinding]){[super unbind:name];return;}
    MineColumnArrayBinding *binding=objc_getAssociatedObject(self,&columnBindingKey);
    [binding disconnect];objc_setAssociatedObject(self,&columnBindingKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.tableView reloadData];
}
- (NSDictionary *)infoForBinding:(NSString *)name {
    if(![name isEqual:NSValueBinding])return [super infoForBinding:name];
    MineColumnArrayBinding *binding=objc_getAssociatedObject(self,&columnBindingKey);
    return binding ? @{NSObservedObjectKey:binding->model,NSObservedKeyPathKey:binding->path,NSOptionsKey:binding->options} : nil;
}
- (NSArray *)mineBoundValues { MineColumnArrayBinding *binding=objc_getAssociatedObject(self,&columnBindingKey);return binding ? binding->values : nil; }
- (BOOL)mineHasValueBinding { return objc_getAssociatedObject(self,&columnBindingKey)!=nil; }
- (id)mineBoundObjectAtRow:(NSInteger)row {
    NSArray *values=[self mineBoundValues];id value=(row>=0 && (NSUInteger)row<values.count) ? values[row] : nil;
    return value==NSNull.null ? nil : value;
}
@end
