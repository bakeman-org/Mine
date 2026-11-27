/* SPDX-License-Identifier: MIT -- MediaToolbox format-reader component services. */
#import <Foundation/Foundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import "../CoreMedia/MediaPlugins.h"
#import "ReaderInternal.h"

extern CMBaseClassID MineCMBaseObjectClassID(CMBaseObjectRef);
static const unsigned char formatID, trackID, cursorID;
CMBaseClassID MTPluginFormatReaderGetClassID(void) { return &formatID; }
CMBaseClassID MTPluginTrackReaderGetClassID(void) { return &trackID; }
CMBaseClassID MTPluginSampleCursorGetClassID(void) { return &cursorID; }
CMBaseObjectRef MTPluginFormatReaderGetCMBaseObject(MTPluginFormatReaderRef object) {
    CMBaseObjectRef base=(CMBaseObjectRef)object; return MineCMBaseObjectClassID(base)==&formatID ? base : NULL;
}
CMBaseObjectRef MTPluginTrackReaderGetCMBaseObject(MTPluginTrackReaderRef object) {
    CMBaseObjectRef base=(CMBaseObjectRef)object; return MineCMBaseObjectClassID(base)==&trackID ? base : NULL;
}
CMBaseObjectRef MTPluginSampleCursorGetCMBaseObject(MTPluginSampleCursorRef object) {
    CMBaseObjectRef base=(CMBaseObjectRef)object; return MineCMBaseObjectClassID(base)==&cursorID ? base : NULL;
}
#define PROPERTY(name,key) CFStringRef const name=CFSTR(key)
PROPERTY(kMTPluginFormatReaderProperty_Duration,"Duration");
PROPERTY(kMTPluginFormatReaderProperty_Metadata,"Metadata");
PROPERTY(kMTPluginFormatReaderProperty_MetadataFormat,"MetadataFormat");
PROPERTY(kMTPluginFormatReaderProperty_MetadataKeySpace,"MetadataKeySpace");
PROPERTY(kMTPluginTrackReaderProperty_FrameReorderingRequired,"FrameReorderingRequired");
PROPERTY(kMTPluginTrackReaderProperty_Metadata,"Metadata");
PROPERTY(kMTPluginTrackReaderProperty_Dimensions,"Dimensions");
PROPERTY(kMTPluginTrackReaderProperty_Enabled,"Enabled");
PROPERTY(kMTPluginTrackReaderProperty_EstimatedDataRate,"EstimatedDataRate");
PROPERTY(kMTPluginTrackReaderProperty_FormatDescriptionArray,"FormatDescriptionArray");
PROPERTY(kMTPluginTrackReaderProperty_NaturalTimescale,"NaturalTimescale");
PROPERTY(kMTPluginTrackReaderProperty_NominalFrameRate,"NominalFrameRate");
PROPERTY(kMTPluginTrackReaderProperty_PreferredTransform,"PreferredTransform");
PROPERTY(kMTPluginTrackReaderProperty_TotalSampleDataLength,"TotalSampleDataLength");
PROPERTY(kMTPluginTrackReaderProperty_UneditedDuration,"UneditedDuration");

@interface MineMTMetadataItem : NSObject
@property(copy) id key, value;
@property(copy) NSString *dataType;
@end
@implementation MineMTMetadataItem
- (void)dealloc { [_key release]; [_value release]; [_dataType release]; [super dealloc]; }
@end
OSStatus MTPluginMetadataItemCreate(CFAllocatorRef allocator, MTPluginMetadataItemRef *out) {
    if (!out) return -50;
    *out=NULL;
    if (allocator && allocator!=kCFAllocatorSystemDefault) return -4;
    *out=(MTPluginMetadataItemRef)[MineMTMetadataItem new];
    return *out ? 0 : kMTPluginFormatReaderError_AllocationFailure;
}
void MTPluginMetadataItemSetKey(MTPluginMetadataItemRef item,CFTypeRef key) {
    if ([(id)item isKindOfClass:MineMTMetadataItem.class]) [(MineMTMetadataItem *)item setKey:(id)key];
}
void MTPluginMetadataItemSetValue(MTPluginMetadataItemRef item,CFTypeRef val) {
    if ([(id)item isKindOfClass:MineMTMetadataItem.class]) [(MineMTMetadataItem *)item setValue:(id)val];
}
void MTPluginMetadataItemSetDataType(MTPluginMetadataItemRef item,CFStringRef type) {
    if ([(id)item isKindOfClass:MineMTMetadataItem.class] && (!type || [(id)type isKindOfClass:NSString.class]))
        [(MineMTMetadataItem *)item setDataType:(NSString *)type];
}

MTPluginFormatReaderRef MineMTCopyRegisteredReader(NSURL *url,int fd) {
    NSString *extension=url.pathExtension;
    if (!url.isFileURL || !extension.length) return NULL;
    MTPluginByteSourceRef source=NULL;
    MTPluginFormatReaderRef reader=NULL;
    for (MineCMMediaPlugin *plugin in MineCMRegisteredMediaPlugins(MineCMFormatReaderClass)) {
        id names=plugin.declaration[@"CMMatchingInfo"][@"MTFileNameExtensionArray"];
        if (![names isKindOfClass:NSArray.class]) continue;
        BOOL matches=NO;
        for (id name in names) if ([name isKindOfClass:NSString.class] && [extension caseInsensitiveCompare:name]==NSOrderedSame) { matches=YES; break; }
        if (!matches) continue;
        if (!source) source=MineMTCreateFileByteSource(url,fd);
        if (!source) break;
        MTPluginFormatReaderFactory factory=(MTPluginFormatReaderFactory)plugin.factory;
        if (!factory) continue;
        OSStatus status=factory(source,NULL,NULL,&reader);
        if (!status && MTPluginFormatReaderGetCMBaseObject(reader)) break;
        if (reader) CFRelease(reader);
        reader=NULL;
    }
    if (source) CFRelease(source);
    return reader;
}
CFTypeRef MineMTCopyComponentProperty(CMBaseObjectRef object,CFStringRef key) {
    const CMBaseVTable *table=CMBaseObjectGetVTable(object);
    CFTypeRef value=NULL;
    if (!table || !table->baseClass || !table->baseClass->copyProperty) return NULL;
    if (!table->baseClass->copyProperty(object,key,NULL,&value)) return value;
    if (value) CFRelease(value);
    return NULL;
}
CFArrayRef MineMTCopyReaderTracks(MTPluginFormatReaderRef reader) {
    const CMBaseVTable *table=CMBaseObjectGetVTable(MTPluginFormatReaderGetCMBaseObject(reader));
    const MTPluginFormatReaderClass *methods=table ? table->derivedClass : NULL;
    CFArrayRef tracks=NULL;
    if (!methods || !methods->copyTrackArray) return NULL;
    if (!methods->copyTrackArray(reader,&tracks) && [(id)tracks isKindOfClass:NSArray.class]) return tracks;
    if (tracks) CFRelease(tracks);
    return NULL;
}
