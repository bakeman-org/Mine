/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>

typedef struct __MDItem *MDItemRef;
typedef struct __MDQuery *MDQueryRef;
enum { kMDQuerySynchronous = 1u << 0, kMDQueryWantsUpdates = 1u << 2 };

#ifdef __cplusplus
extern "C" {
#endif
#define MINE_MD_ATTRIBUTE(name, type, display) extern CFStringRef const kMDItem##name;
#include <CoreServices/MetadataAttributes.def>
#undef MINE_MD_ATTRIBUTE

extern CFStringRef const kMDAttributeType, kMDAttributeMultiValued;
extern CFStringRef const kMDAttributeAllValues, kMDAttributeDisplayValues, kMDAttributeReadOnlyValues;
extern CFStringRef const kMDExporterAvaliable;
extern CFStringRef const kMDQueryScopeComputer, kMDQueryScopeHome, kMDQueryScopeNetwork;
extern CFStringRef const kMDQueryScopeAllIndexed, kMDQueryScopeComputerIndexed, kMDQueryScopeNetworkIndexed;
extern CFStringRef const kMDQueryDidFinishNotification;
extern CFStringRef const kMDQueryDidUpdateNotification;
extern CFStringRef const kMDQueryUpdateAddedItems, kMDQueryUpdateChangedItems, kMDQueryUpdateRemovedItems;

CFTypeID MDItemGetTypeID(void);
MDItemRef MDItemCreate(CFAllocatorRef allocator, CFStringRef path);
MDItemRef MDItemCreateWithURL(CFAllocatorRef allocator, CFURLRef url);
CFTypeRef MDItemCopyAttribute(MDItemRef item, CFStringRef name);
CFArrayRef MDItemCopyAttributeNames(MDItemRef item);
CFDictionaryRef MDItemCopyAttributes(MDItemRef item, CFArrayRef names);
CFDictionaryRef MDItemCopyAttributeList(MDItemRef item, CFStringRef firstName, ...);

CFArrayRef MDSchemaCopyAllAttributes(void);
CFDictionaryRef MDSchemaCopyAttributesForContentType(CFStringRef type);
CFStringRef MDSchemaCopyDisplayNameForAttribute(CFStringRef name);
CFStringRef MDSchemaCopyDisplayDescriptionForAttribute(CFStringRef name);
CFDictionaryRef MDSchemaCopyMetaAttributesForAttribute(CFStringRef name);

CFTypeID MDQueryGetTypeID(void);
MDQueryRef MDQueryCreate(CFAllocatorRef allocator, CFStringRef query, CFArrayRef valueListAttributes,
                         CFArrayRef sortingAttributes);
void MDQuerySetSearchScope(MDQueryRef query, CFArrayRef directories, uint32_t options);
Boolean MDQueryExecute(MDQueryRef query, CFOptionFlags options);
void MDQueryStop(MDQueryRef query);
void MDQueryDisableUpdates(MDQueryRef query);
void MDQueryEnableUpdates(MDQueryRef query);
Boolean MDQueryIsGatheringComplete(MDQueryRef query);
CFIndex MDQueryGetResultCount(MDQueryRef query);
const void *MDQueryGetResultAtIndex(MDQueryRef query, CFIndex index);
CFArrayRef MDQueryCopyValuesOfAttribute(MDQueryRef query, CFStringRef name);
#ifdef __cplusplus
}
#endif
