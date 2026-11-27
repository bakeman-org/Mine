/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CMTaggedBufferGroup.h>
#import <Foundation/Foundation.h>

@interface MineCMTaggedBufferGroup : NSObject {
@public
    NSArray *tags,*buffers;
}
@end
@implementation MineCMTaggedBufferGroup
- (void)dealloc { [tags release];[buffers release];[super dealloc]; }
@end

static MineCMTaggedBufferGroup *groupObject(CMTaggedBufferGroupRef group) {
    return [(id)group isKindOfClass:MineCMTaggedBufferGroup.class] ? (MineCMTaggedBufferGroup *)group : nil;
}
CFTypeID CMTaggedBufferGroupGetTypeID(void) { return (CFTypeID)MineCMTaggedBufferGroup.class; }
OSStatus CMTaggedBufferGroupCreate(CFAllocatorRef allocator,CFArrayRef tagCollections,CFArrayRef buffers,CMTaggedBufferGroupRef *out) {
    if (!out)return kCMTaggedBufferGroupError_ParamErr;
    *out=NULL;
    if ((allocator && allocator!=kCFAllocatorSystemDefault && allocator!=kCFAllocatorMalloc && allocator!=kCFAllocatorMallocZone) ||
        ![(id)tagCollections isKindOfClass:NSArray.class] || ![(id)buffers isKindOfClass:NSArray.class])
        return kCMTaggedBufferGroupError_ParamErr;
    NSArray *tags=(id)tagCollections,*items=(id)buffers;
    if (tags.count!=items.count)return kCMTaggedBufferGroupError_ParamErr;
    NSMutableArray *snapshots=[NSMutableArray arrayWithCapacity:tags.count];
    for (NSUInteger index=0;index<tags.count;++index) {
        CFTypeID type=CFGetTypeID([items objectAtIndex:index]);
        if (type!=CVPixelBufferGetTypeID() && type!=CMSampleBufferGetTypeID())return kCMTaggedBufferGroupError_ParamErr;
        CMTagCollectionRef snapshot=NULL;
        if (CMTagCollectionCreateCopy(NULL,(CMTagCollectionRef)[tags objectAtIndex:index],&snapshot))return kCMTaggedBufferGroupError_ParamErr;
        [snapshots addObject:(id)snapshot];
        CFRelease(snapshot);
    }
    MineCMTaggedBufferGroup *group=[MineCMTaggedBufferGroup new];
    if (!group)return kCMTaggedBufferGroupError_AllocationFailed;
    group->tags=[snapshots copy];
    group->buffers=[items copy];
    *out=(CMTaggedBufferGroupRef)group;
    return 0;
}
CMItemCount CMTaggedBufferGroupGetCount(CMTaggedBufferGroupRef value) {
    MineCMTaggedBufferGroup *group=groupObject(value);
    return group ? (CMItemCount)group->buffers.count : 0;
}
CMTagCollectionRef CMTaggedBufferGroupGetTagCollectionAtIndex(CMTaggedBufferGroupRef value,CFIndex index) {
    MineCMTaggedBufferGroup *group=groupObject(value);
    return group && index>=0 && (NSUInteger)index<group->tags.count ? (CMTagCollectionRef)[group->tags objectAtIndex:index] : NULL;
}
static CFTypeRef bufferAtIndex(CMTaggedBufferGroupRef value,CFIndex index,CFTypeID type) {
    MineCMTaggedBufferGroup *group=groupObject(value);
    if (!group || index<0 || (NSUInteger)index>=group->buffers.count)return NULL;
    id buffer=[group->buffers objectAtIndex:index];
    return CFGetTypeID(buffer)==type ? buffer : NULL;
}
CVPixelBufferRef CMTaggedBufferGroupGetCVPixelBufferAtIndex(CMTaggedBufferGroupRef value,CFIndex index) {
    return (CVPixelBufferRef)bufferAtIndex(value,index,CVPixelBufferGetTypeID());
}
CMSampleBufferRef CMTaggedBufferGroupGetCMSampleBufferAtIndex(CMTaggedBufferGroupRef value,CFIndex index) {
    return (CMSampleBufferRef)bufferAtIndex(value,index,CMSampleBufferGetTypeID());
}
CVPixelBufferRef CMTaggedBufferGroupGetCVPixelBufferForTag(CMTaggedBufferGroupRef value,CMTag tag,CFIndex *outIndex) {
    MineCMTaggedBufferGroup *group=groupObject(value);
    if (!group || !CMTagIsValid(tag))return NULL;
    CFIndex found=-1;
    for (NSUInteger index=0;index<group->tags.count;++index) {
        if (!CMTagCollectionContainsTag((CMTagCollectionRef)[group->tags objectAtIndex:index],tag))continue;
        if (found>=0)return NULL;
        found=(CFIndex)index;
    }
    CVPixelBufferRef result=CMTaggedBufferGroupGetCVPixelBufferAtIndex(value,found);
    if (result && outIndex)*outIndex=found;
    return result;
}

static NSString *const mineGroupFormats=@"MineTaggedBufferGroupFormats";
static NSArray *describeBuffers(MineCMTaggedBufferGroup *group) {
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:group->buffers.count];
    for (NSUInteger index=0;index<group->buffers.count;++index) {
        id buffer=[group->buffers objectAtIndex:index];
        CMTagCollectionRef collection=(CMTagCollectionRef)[group->tags objectAtIndex:index];
        CMItemCount count=CMTagCollectionGetCount(collection), written=0;
        NSMutableData *tags=[NSMutableData dataWithLength:(size_t)count*sizeof(CMTag)];
        if (count && CMTagCollectionGetTags(collection,tags.mutableBytes,count,&written))return nil;
        if (CFGetTypeID(buffer)==CVPixelBufferGetTypeID()) {
            CVPixelBufferRef pixel=(CVPixelBufferRef)buffer;
            [result addObject:@[tags,@(CVPixelBufferGetPixelFormatType(pixel)),@(CVPixelBufferGetWidth(pixel)),@(CVPixelBufferGetHeight(pixel))]];
        } else {
            CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription((CMSampleBufferRef)buffer);
            [result addObject:@[tags,@(CMFormatDescriptionGetMediaType(format)),@(CMFormatDescriptionGetMediaSubType(format))]];
        }
    }
    return result;
}
OSStatus CMTaggedBufferGroupFormatDescriptionCreateForTaggedBufferGroupWithExtensions(CFAllocatorRef allocator,
        CMTaggedBufferGroupRef value,CFDictionaryRef extensions,CMTaggedBufferGroupFormatDescriptionRef *out) {
    if (!out)return kCMFormatDescriptionError_InvalidParameter;
    *out=NULL;
    MineCMTaggedBufferGroup *group=groupObject(value);
    if (!group || (extensions && ![(id)extensions isKindOfClass:NSDictionary.class]))return kCMFormatDescriptionError_InvalidParameter;
    NSArray *formats=describeBuffers(group);
    if (!formats)return kCMFormatDescriptionError_AllocationFailed;
    NSMutableDictionary *ext=extensions ? [NSMutableDictionary dictionaryWithDictionary:(NSDictionary *)extensions] : [NSMutableDictionary dictionary];
    [ext setObject:formats forKey:mineGroupFormats];
    return CMFormatDescriptionCreate(allocator,kCMMediaType_TaggedBufferGroup,kCMTaggedBufferGroupFormatType_TaggedBufferGroup,(CFDictionaryRef)ext,out);
}
OSStatus CMTaggedBufferGroupFormatDescriptionCreateForTaggedBufferGroup(CFAllocatorRef allocator,
        CMTaggedBufferGroupRef group,CMTaggedBufferGroupFormatDescriptionRef *out) {
    return CMTaggedBufferGroupFormatDescriptionCreateForTaggedBufferGroupWithExtensions(allocator,group,NULL,out);
}
Boolean CMTaggedBufferGroupFormatDescriptionMatchesTaggedBufferGroup(CMTaggedBufferGroupFormatDescriptionRef description,
        CMTaggedBufferGroupRef value) {
    MineCMTaggedBufferGroup *group=groupObject(value);
    if (!group || CMFormatDescriptionGetMediaType(description)!=kCMMediaType_TaggedBufferGroup)return NO;
    NSArray *formats=(id)CMFormatDescriptionGetExtension(description,(CFStringRef)mineGroupFormats);
    return [formats isEqual:describeBuffers(group)];
}
