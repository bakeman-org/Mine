/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CMTag.h>
#import <objc/NSObject.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

const CMTag kCMTagInvalid = {0,0,0};
const CMTag kCMTagStereoLeftEye = {kCMTagCategory_StereoView, kCMTagDataType_Flags, kCMStereoView_LeftEye};
const CMTag kCMTagStereoRightEye = {kCMTagCategory_StereoView, kCMTagDataType_Flags, kCMStereoView_RightEye};
const CMTag kCMTagStereoLeftAndRightEye = {kCMTagCategory_StereoView, kCMTagDataType_Flags, kCMStereoView_LeftEye|kCMStereoView_RightEye};
const CMTag kCMTagStereoNone = {kCMTagCategory_StereoView, kCMTagDataType_Flags, 0};
const CMTag kCMTagMediaTypeVideo = {kCMTagCategory_MediaType, kCMTagDataType_OSType, 'vide'};
const CMTag kCMTagMediaTypeAudio = {kCMTagCategory_MediaType, kCMTagDataType_OSType, 'soun'};
const CMTag kCMTagMediaTypeMetadata = {kCMTagCategory_MediaType, kCMTagDataType_OSType, 'meta'};
const CMTag kCMTagMediaSubTypeMebx = {kCMTagCategory_MediaSubType, kCMTagDataType_OSType, 'mebx'};

CMTag CMTagMakeWithSInt64Value(CMTagCategory category, int64_t value) {
    return (CMTag){category, kCMTagDataType_SInt64, (uint64_t)value};
}
CMTag CMTagMakeWithFloat64Value(CMTagCategory category, double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return (CMTag){category, kCMTagDataType_Float64, bits};
}
CMTag CMTagMakeWithOSTypeValue(CMTagCategory category, uint32_t value) {
    return (CMTag){category, kCMTagDataType_OSType, value};
}
CMTag CMTagMakeWithFlagsValue(CMTagCategory category, uint64_t value) {
    return (CMTag){category, kCMTagDataType_Flags, value};
}
int64_t CMTagGetSInt64Value(CMTag tag) { return (int64_t)tag.value; }
uint32_t CMTagGetOSTypeValue(CMTag tag) { return (uint32_t)tag.value; }
uint64_t CMTagGetFlagsValue(CMTag tag) { return tag.value; }
double CMTagGetFloat64Value(CMTag tag) {
    double value;
    memcpy(&value, &tag.value, sizeof(value));
    return value;
}
Boolean CMTagHasSInt64Value(CMTag tag) { return tag.dataType == kCMTagDataType_SInt64; }
Boolean CMTagHasFloat64Value(CMTag tag) { return tag.dataType == kCMTagDataType_Float64; }
Boolean CMTagHasOSTypeValue(CMTag tag) { return tag.dataType == kCMTagDataType_OSType; }
Boolean CMTagHasFlagsValue(CMTag tag) { return tag.dataType == kCMTagDataType_Flags; }
Boolean CMTagEqualToTag(CMTag a, CMTag b) {
    return a.category == b.category && a.dataType == b.dataType && a.value == b.value;
}
CFComparisonResult CMTagCompare(CMTag a, CMTag b) {
    if (a.category != b.category) return a.category < b.category ? -1 : 1;
    if (a.dataType != b.dataType) return a.dataType < b.dataType ? -1 : 1;
    return (a.value > b.value) - (a.value < b.value);
}
CFHashCode CMTagHash(CMTag t) {
    return ((uint64_t)t.category << 32 | t.dataType) ^ (t.value * UINT64_C(11400714819323198485));
}

@interface MineCMTagCollection : NSObject {
@public
    CMTag *items;
    CFIndex count, allocated, limit;
    BOOL editable;
    CFAllocatorRef allocator;
}
@end
@implementation MineCMTagCollection
- (void)dealloc {
    if (items) CFAllocatorDeallocate(allocator, items);
    if (allocator) CFRelease(allocator);
    [super dealloc];
}
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:MineCMTagCollection.class]) return NO;
    MineCMTagCollection *right = other;
    return count == right->count && (!count || !memcmp(items, right->items, (size_t)count * sizeof(*items)));
}
- (NSUInteger)hash {
    NSUInteger result = 0;
    for (CFIndex i = 0; i < count; i++) result = result * 31 + CMTagHash(items[i]);
    return result;
}
@end

static MineCMTagCollection *collection(CMTagCollectionRef value) {
    return [(id)value isKindOfClass:MineCMTagCollection.class] ? (MineCMTagCollection *)value : nil;
}
static int order(const void *a, const void *b) { return (int)CMTagCompare(*(const CMTag *)a, *(const CMTag *)b); }
static CFIndex lowerBound(MineCMTagCollection *set, CMTag tag) {
    CFIndex lo = 0, hi = set->count;
    while (lo < hi) {
        CFIndex mid = lo + (hi - lo) / 2;
        if (CMTagCompare(set->items[mid], tag) < 0) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}
static CFIndex categoryStart(MineCMTagCollection *set, CMTagCategory category) {
    return lowerBound(set, (CMTag){category, 0, 0});
}
static CFIndex categoryEnd(MineCMTagCollection *set, CMTagCategory category) {
    return category == UINT32_MAX ? set->count : categoryStart(set, category + 1);
}
static OSStatus reserve(MineCMTagCollection *set, CFIndex n) {
    if (n <= set->allocated) return 0;
    if (n > (CFIndex)(LONG_MAX / sizeof(CMTag))) return kCMTagCollectionError_AllocationFailed;
    CFIndex bytes = n * (CFIndex)sizeof(CMTag);
    void *memory = set->items ? CFAllocatorReallocate(set->allocator, set->items, bytes, 0) :
                               CFAllocatorAllocate(set->allocator, bytes, 0);
    if (!memory) return kCMTagCollectionError_AllocationFailed;
    set->items = memory;
    set->allocated = n;
    return 0;
}
static OSStatus create(CFAllocatorRef allocator, const CMTag *items, CMItemCount n, CFIndex limit,
                       BOOL editable, MineCMTagCollection **out) {
    if (!out) return kCMTagCollectionError_ParamErr;
    *out = nil;
    if (n < 0 || limit < 0 || (!items && n)) return kCMTagCollectionError_ParamErr;
    MineCMTagCollection *set = [MineCMTagCollection new];
    if (!set) return kCMTagCollectionError_AllocationFailed;
    set->allocator = allocator ? (CFAllocatorRef)CFRetain(allocator) : NULL;
    set->limit = limit; set->editable = editable;
    OSStatus status = reserve(set, n);
    if (status) { [set release]; return status; }
    if (n) {
        memcpy(set->items, items, (size_t)n * sizeof(CMTag));
        qsort(set->items, (size_t)n, sizeof(CMTag), order);
        for (CFIndex i = 0; i < n; i++) {
            CMTag tag = set->items[i];
            if (!CMTagIsValid(tag)) { [set release]; return kCMTagCollectionError_InvalidTag; }
            if (!set->count || !CMTagEqualToTag(tag, set->items[set->count-1])) set->items[set->count++] = tag;
        }
    }
    *out = set; return 0;
}
CFTypeID CMTagCollectionGetTypeID(void) { return (CFTypeID)MineCMTagCollection.class; }
OSStatus CMTagCollectionCreate(CFAllocatorRef a, const CMTag *tags, CMItemCount n, CMTagCollectionRef *out) {
    return create(a, tags, n, 0, NO, (MineCMTagCollection **)out);
}
OSStatus CMTagCollectionCreateMutable(CFAllocatorRef a, CFIndex capacity, CMMutableTagCollectionRef *out) {
    return create(a, NULL, 0, capacity, YES, (MineCMTagCollection **)out);
}
static OSStatus copyCollection(CFAllocatorRef a, CMTagCollectionRef source, BOOL editable, MineCMTagCollection **out) {
    if (!out) return kCMTagCollectionError_ParamErr;
    *out = nil;
    MineCMTagCollection *set = collection(source);
    if (!set) return kCMTagCollectionError_ParamErr;
    return create(a, set->items, set->count, 0, editable, out);
}
OSStatus CMTagCollectionCreateCopy(CFAllocatorRef a, CMTagCollectionRef source, CMTagCollectionRef *out) {
    return copyCollection(a, source, NO, (MineCMTagCollection **)out);
}
OSStatus CMTagCollectionCreateMutableCopy(CFAllocatorRef a, CMTagCollectionRef source, CMMutableTagCollectionRef *out) {
    return copyCollection(a, source, YES, (MineCMTagCollection **)out);
}
CMItemCount CMTagCollectionGetCount(CMTagCollectionRef value) {
    MineCMTagCollection *set = collection(value); return set ? set->count : 0;
}
CMItemCount CMTagCollectionGetCountOfCategory(CMTagCollectionRef value, CMTagCategory category) {
    MineCMTagCollection *set = collection(value);
    return set ? categoryEnd(set, category) - categoryStart(set, category) : 0;
}
Boolean CMTagCollectionContainsTag(CMTagCollectionRef value, CMTag tag) {
    MineCMTagCollection *set = collection(value);
    if (!set) return false;
    CFIndex i = lowerBound(set, tag);
    return i < set->count && CMTagEqualToTag(set->items[i], tag);
}
Boolean CMTagCollectionContainsCategory(CMTagCollectionRef set, CMTagCategory category) {
    return CMTagCollectionGetCountOfCategory(set, category) != 0;
}
Boolean CMTagCollectionContainsSpecifiedTags(CMTagCollectionRef set, const CMTag *tags, CMItemCount n) {
    if (!collection(set) || n < 0 || (n && !tags)) return false;
    for (CFIndex i = 0; i < n; i++) if (!CMTagCollectionContainsTag(set, tags[i])) return false;
    return true;
}
Boolean CMTagCollectionContainsTagsOfCollection(CMTagCollectionRef value, CMTagCollectionRef other) {
    MineCMTagCollection *source = collection(other);
    return source && CMTagCollectionContainsSpecifiedTags(value, source->items, source->count);
}
static OSStatus copyTags(MineCMTagCollection *set, CFIndex start, CFIndex count, CMTag *out, CFIndex capacity, CFIndex *written) {
    if (written) *written = 0;
    if (!set || !out || capacity < 0 || capacity > (CFIndex)(LONG_MAX / sizeof(CMTag))) return kCMTagCollectionError_ParamErr;
    CFIndex n = count < capacity ? count : capacity;
    if (n) memcpy(out, set->items + start, (size_t)n * sizeof(CMTag));
    if (n < capacity) memset(out + n, 0, (size_t)(capacity-n) * sizeof(CMTag));
    if (written) *written = n;
    return n < count ? kCMTagCollectionError_ExhaustedBufferSize : 0;
}
OSStatus CMTagCollectionGetTags(CMTagCollectionRef value, CMTag *tags, CMItemCount capacity, CMItemCount *written) {
    MineCMTagCollection *set = collection(value);
    return copyTags(set, 0, set ? set->count : 0, tags, capacity, written);
}
OSStatus CMTagCollectionGetTagsWithCategory(CMTagCollectionRef value, CMTagCategory category, CMTag *tags, CMItemCount capacity, CMItemCount *written) {
    MineCMTagCollection *set = collection(value);
    CFIndex start = set ? categoryStart(set, category) : 0, end = set ? categoryEnd(set, category) : 0;
    return copyTags(set, start, end-start, tags, capacity, written);
}
OSStatus CMTagCollectionAddTag(CMMutableTagCollectionRef value, CMTag tag) {
    MineCMTagCollection *set = collection(value);
    if (!set || !set->editable) return kCMTagCollectionError_ParamErr;
    if (!CMTagIsValid(tag)) return kCMTagCollectionError_InvalidTag;
    CFIndex i = lowerBound(set, tag);
    if (i < set->count && CMTagEqualToTag(set->items[i], tag)) return 0;
    if (set->limit && set->count >= set->limit) return kCMTagCollectionError_ExhaustedBufferSize;
    if (set->count == set->allocated) {
        CFIndex n = set->count > 4 ? set->count * 2 : 8;
        if (set->limit && n > set->limit) n = set->limit;
        OSStatus error = reserve(set, n); if (error) return error;
    }
    memmove(set->items+i+1, set->items+i, (size_t)(set->count-i) * sizeof(CMTag));
    set->items[i] = tag; set->count++; return 0;
}
OSStatus CMTagCollectionRemoveTag(CMMutableTagCollectionRef value, CMTag tag) {
    MineCMTagCollection *set = collection(value);
    if (!set || !set->editable) return kCMTagCollectionError_ParamErr;
    CFIndex i = lowerBound(set, tag);
    if (i == set->count || !CMTagEqualToTag(set->items[i], tag)) return kCMTagCollectionError_TagNotFound;
    memmove(set->items+i, set->items+i+1, (size_t)(--set->count-i) * sizeof(CMTag)); return 0;
}
OSStatus CMTagCollectionRemoveAllTags(CMMutableTagCollectionRef value) {
    MineCMTagCollection *set = collection(value);
    if (!set || !set->editable) return kCMTagCollectionError_ParamErr;
    set->count = 0; return 0;
}
OSStatus CMTagCollectionRemoveAllTagsOfCategory(CMMutableTagCollectionRef value, CMTagCategory category) {
    MineCMTagCollection *set = collection(value);
    if (!set || !set->editable) return kCMTagCollectionError_ParamErr;
    CFIndex start = categoryStart(set, category), end = categoryEnd(set, category);
    if (end > start) {
        memmove(set->items+start, set->items+end, (size_t)(set->count-end) * sizeof(CMTag));
        set->count -= end-start;
    }
    return 0;
}
