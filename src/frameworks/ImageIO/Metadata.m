/* SPDX-License-Identifier: MIT -- namespaced image metadata and RDF/XMP packets. */
#import <Foundation/Foundation.h>
#import "MetadataInternal.h"

const CFStringRef kCGImageMetadataNamespaceExif=(CFStringRef)@"http://ns.adobe.com/exif/1.0/";
const CFStringRef kCGImageMetadataPrefixExif=(CFStringRef)@"exif";
const CFStringRef kCGImageMetadataNamespaceTIFF=(CFStringRef)@"http://ns.adobe.com/tiff/1.0/";
const CFStringRef kCGImageMetadataPrefixTIFF=(CFStringRef)@"tiff";
const CFStringRef kCGImageMetadataNamespaceXMPBasic=(CFStringRef)@"http://ns.adobe.com/xap/1.0/";
const CFStringRef kCGImageMetadataPrefixXMPBasic=(CFStringRef)@"xmp";
const CFStringRef kCGImageMetadataNamespaceDublinCore=(CFStringRef)@"http://purl.org/dc/elements/1.1/";
const CFStringRef kCGImageMetadataPrefixDublinCore=(CFStringRef)@"dc";
static NSString *const rdfNamespace=@"http://www.w3.org/1999/02/22-rdf-syntax-ns#";
static NSString *const xmlNamespace=@"http://www.w3.org/XML/1998/namespace";
static const NSUInteger maxPacketBytes=4*1024*1024;

@interface MineImageTag : NSObject {
@public
    NSString *uri, *prefix, *name, *language;
    CGImageMetadataType type;
    id value;
    BOOL resource;
}
@end
@implementation MineImageTag
- (void)dealloc {
    [uri release]; [prefix release]; [name release]; [language release]; [value release];
    [super dealloc];
}
@end

@interface MineImageMetadata : NSObject {
@public
    NSMutableDictionary *tags, *namespaces;
    BOOL mutable;
}
@end

static NSDictionary *standardNamespaces(void) {
    return @{@"exif":(id)kCGImageMetadataNamespaceExif, @"tiff":(id)kCGImageMetadataNamespaceTIFF,
             @"xmp":(id)kCGImageMetadataNamespaceXMPBasic, @"dc":(id)kCGImageMetadataNamespaceDublinCore,
             @"exifEX":@"http://cipa.jp/exif/1.0/", @"aux":@"http://ns.adobe.com/exif/1.0/aux/",
             @"photoshop":@"http://ns.adobe.com/photoshop/1.0/", @"xmpRights":@"http://ns.adobe.com/xap/1.0/rights/",
             @"Iptc4xmpCore":@"http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/",
             @"Iptc4xmpExt":@"http://iptc.org/std/Iptc4xmpExt/2008-02-29/"};
}
@implementation MineImageMetadata
- (instancetype)init {
    if ((self=[super init])) { tags=[NSMutableDictionary new]; namespaces=[standardNamespaces() mutableCopy]; }
    return self;
}
- (void)dealloc { [tags release]; [namespaces release]; [super dealloc]; }
@end

static MineImageMetadata *metadataObject(CGImageMetadataRef ref) {
    return [(id)ref isKindOfClass:MineImageMetadata.class]?(id)ref:nil;
}
static MineImageTag *tagObject(id value) {
    return [value isKindOfClass:MineImageTag.class]?value:nil;
}
static BOOL xmlName(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length) return NO;
    for (NSUInteger i=0; i<name.length; ++i) {
        uint32_t c=[name characterAtIndex:i];
        BOOL first=i==0;
        if (c>=0xd800 && c<=0xdbff && i+1<name.length) {
            unichar low=[name characterAtIndex:i+1];
            if (low>=0xdc00 && low<=0xdfff) { c=0x10000+((c-0xd800)<<10)+(low-0xdc00); ++i; }
        }
        if (c=='_' || (c>='A' && c<='Z') || (c>='a' && c<='z') ||
            (c>=0xc0 && c<=0xd6) || (c>=0xd8 && c<=0xf6) || (c>=0xf8 && c<=0x2ff) ||
            (c>=0x370 && c<=0x37d) || (c>=0x37f && c<=0x1fff) || (c>=0x200c && c<=0x200d) ||
            (c>=0x2070 && c<=0x218f) || (c>=0x2c00 && c<=0x2fef) || (c>=0x3001 && c<=0xd7ff) ||
            (c>=0xf900 && c<=0xfdcf) || (c>=0xfdf0 && c<=0xfffd) || (c>=0x10000 && c<=0xeffff)) continue;
        if (first || !(c=='-' || c=='.' || (c>='0' && c<='9') || c==0xb7 ||
            (c>=0x300 && c<=0x36f) || (c>=0x203f && c<=0x2040))) return NO;
    }
    return YES;
}
static BOOL validPrefix(NSString *prefix) {
    return xmlName(prefix) && ![prefix isEqual:@"xmlns"] && ![prefix isEqual:@"rdf"] && ![prefix isEqual:@"xml"];
}
static NSString *prefixForURI(NSString *uri) {
    NSDictionary *standards=standardNamespaces();
    for (NSString *prefix in standards) if ([standards[prefix] isEqual:uri]) return prefix;
    return nil;
}
static NSString *qualifiedName(NSString *prefix, NSString *name) {
    return [NSString stringWithFormat:@"%@:%@",prefix,name];
}
static BOOL splitName(NSString *name, NSString **prefix, NSString **local) {
    if (![name isKindOfClass:NSString.class] || !name.length) return NO;
    NSRange colon=[name rangeOfString:@":"];
    *prefix=colon.location==NSNotFound?nil:[name substringToIndex:colon.location];
    *local=colon.location==NSNotFound?name:[name substringFromIndex:colon.location+1];
    return xmlName(*local) && (!*prefix || xmlName(*prefix));
}
static MineImageTag *newTag(NSString *uri, NSString *prefix, NSString *name,
                            CGImageMetadataType type, id value) {
    if (!value || ![uri isKindOfClass:NSString.class] || !uri.length || !xmlName(name)) return nil;
    prefix=prefix?:prefixForURI(uri);
    if (!validPrefix(prefix)) return nil;
    if (type==kCGImageMetadataTypeDefault) {
        if ([value isKindOfClass:NSArray.class]) type=kCGImageMetadataTypeArrayOrdered;
        else if ([value isKindOfClass:NSDictionary.class]) type=kCGImageMetadataTypeStructure;
        else type=kCGImageMetadataTypeString;
    }
    switch (type) {
    case kCGImageMetadataTypeString:
        if ([value isKindOfClass:NSNumber.class]) {
            if (CFGetTypeID((CFTypeRef)value)==CFBooleanGetTypeID()) value=[value boolValue]?@"True":@"False";
            else value=[value stringValue];
        }
        if (![value isKindOfClass:NSString.class]) return nil;
        break;
    case kCGImageMetadataTypeArrayOrdered:
    case kCGImageMetadataTypeArrayUnordered:
    case kCGImageMetadataTypeAlternateArray:
    case kCGImageMetadataTypeAlternateText:
        if (![value isKindOfClass:NSArray.class]) return nil;
        for (id item in value) if (!tagObject(item) && ![item isKindOfClass:NSString.class]) return nil;
        break;
    case kCGImageMetadataTypeStructure:
        if (![value isKindOfClass:NSDictionary.class]) return nil;
        for (NSString *key in value) {
            NSString *fieldPrefix, *field;
            id item=[value objectForKey:key];
            if (!splitName(key,&fieldPrefix,&field) || (!tagObject(item) && ![item isKindOfClass:NSString.class])) return nil;
        }
        break;
    default: return nil;
    }
    MineImageTag *tag=[MineImageTag new];
    tag->uri=[uri copy]; tag->prefix=[prefix copy]; tag->name=[name copy]; tag->type=type; tag->value=[value copy];
    return tag;
}
static MineImageTag *copyTag(MineImageTag *tag) {
    if (!tag) return nil;
    MineImageTag *copy=newTag(tag->uri,tag->prefix,tag->name,tag->type,tag->value);
    copy->language=[tag->language copy];
    copy->resource=tag->resource;
    return copy;
}
CFTypeID CGImageMetadataGetTypeID(void) { return (CFTypeID)MineImageMetadata.class; }
CFTypeID CGImageMetadataTagGetTypeID(void) { return (CFTypeID)MineImageTag.class; }
CGMutableImageMetadataRef CGImageMetadataCreateMutable(void) {
    MineImageMetadata *metadata=[MineImageMetadata new];
    metadata->mutable=YES;
    return (CGMutableImageMetadataRef)metadata;
}
CGMutableImageMetadataRef CGImageMetadataCreateMutableCopy(CGImageMetadataRef ref) {
    MineImageMetadata *source=metadataObject(ref);
    if (!source) return NULL;
    MineImageMetadata *result=(id)CGImageMetadataCreateMutable();
    @synchronized(source) {
        [result->tags addEntriesFromDictionary:source->tags];
        [result->namespaces addEntriesFromDictionary:source->namespaces];
    }
    return (CGMutableImageMetadataRef)result;
}
CGImageMetadataTagRef CGImageMetadataTagCreate(CFStringRef uri,CFStringRef prefix,CFStringRef name,
                                               CGImageMetadataType type,CFTypeRef value) {
    return (CGImageMetadataTagRef)newTag((id)uri,(id)prefix,(id)name,type,(id)value);
}
CGImageMetadataType CGImageMetadataTagGetType(CGImageMetadataTagRef ref) {
    MineImageTag *tag=tagObject((id)ref);
    return tag?tag->type:kCGImageMetadataTypeInvalid;
}
CFStringRef CGImageMetadataTagCopyNamespace(CGImageMetadataTagRef ref) {
    MineImageTag *tag=tagObject((id)ref); return tag?(CFStringRef)[tag->uri copy]:NULL;
}
CFStringRef CGImageMetadataTagCopyPrefix(CGImageMetadataTagRef ref) {
    MineImageTag *tag=tagObject((id)ref); return tag?(CFStringRef)[tag->prefix copy]:NULL;
}
CFStringRef CGImageMetadataTagCopyName(CGImageMetadataTagRef ref) {
    MineImageTag *tag=tagObject((id)ref); return tag?(CFStringRef)[tag->name copy]:NULL;
}
CFTypeRef CGImageMetadataTagCopyValue(CGImageMetadataTagRef ref) {
    MineImageTag *tag=tagObject((id)ref); return tag?(CFTypeRef)[tag->value copy]:NULL;
}

static NSArray *pathComponents(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length || path.length>4096) return nil;
    NSMutableArray *parts=[NSMutableArray array];
    for (NSString *field in [path componentsSeparatedByString:@"."]) {
        NSRange bracket=[field rangeOfString:@"["];
        NSString *key=bracket.location==NSNotFound?field:[field substringToIndex:bracket.location];
        if (key.length) [parts addObject:key];
        else if (bracket.location==NSNotFound) return nil;
        if (bracket.location==NSNotFound) continue;
        if (![field hasSuffix:@"]"] || bracket.location+2>=field.length) return nil;
        NSString *index=[field substringWithRange:NSMakeRange(bracket.location+1,field.length-bracket.location-2)];
        if ([index rangeOfString:@"["].location!=NSNotFound || [index rangeOfString:@"]"].location!=NSNotFound) return nil;
        [parts addObject:[@"[" stringByAppendingString:index]];
    }
    return parts.count<=64?parts:nil;
}
static NSUInteger arrayIndex(NSString *part,NSArray *items) {
    NSString *index=[part substringFromIndex:1];
    NSUInteger value=0;
    for (NSUInteger i=0; i<index.length; ++i) {
        unichar c=[index characterAtIndex:i];
        if (c<'0' || c>'9') {
            for (NSUInteger j=0;j<items.count;++j) {
                MineImageTag *tag=tagObject(items[j]);
                if (tag && [tag->language isEqual:index]) return j;
            }
            return NSNotFound;
        }
        if (value>((NSUInteger)-1-(c-'0'))/10) return NSNotFound;
        value=value*10+(c-'0');
    }
    return value;
}
static NSString *pathKey(NSString *part,MineImageTag *parent) {
    NSString *prefix,*name;
    if (!splitName(part,&prefix,&name)) return nil;
    prefix=prefix?:(parent?parent->prefix:nil);
    return prefix?qualifiedName(prefix,name):nil;
}
static MineImageTag *childTag(MineImageTag *parent,NSString *part,NSDictionary *namespaces) {
    if (!parent) return nil;
    if ([part hasPrefix:@"["] && [parent->value isKindOfClass:NSArray.class]) {
        NSArray *array=parent->value;
        NSUInteger index=arrayIndex(part,array);
        if (index>=array.count) return nil;
        MineImageTag *tag=tagObject(array[index]);
        return tag?:[newTag(parent->uri,parent->prefix,parent->name,kCGImageMetadataTypeDefault,array[index]) autorelease];
    }
    if (parent->type!=kCGImageMetadataTypeStructure) return nil;
    NSString *key=pathKey(part,parent);
    if (!key) return nil;
    id item=[parent->value objectForKey:key];
    NSString *prefix,*name;
    splitName(key,&prefix,&name);
    if (!item && [prefix isEqual:parent->prefix]) item=[parent->value objectForKey:name];
    MineImageTag *tag=tagObject(item);
    return tag?:[newTag(namespaces[prefix],prefix,name,kCGImageMetadataTypeDefault,item) autorelease];
}
static MineImageTag *findTag(MineImageMetadata *metadata,MineImageTag *parent,NSArray *parts) {
    NSUInteger index=0;
    if (!parent && parts.count) {
        NSString *key=pathKey(parts[index++],nil);
        if (!key) return nil;
        parent=metadata->tags[key];
    }
    while (parent && index<parts.count) parent=childTag(parent,parts[index++],metadata->namespaces);
    return parent;
}
CGImageMetadataTagRef CGImageMetadataCopyTagWithPath(CGImageMetadataRef ref,CGImageMetadataTagRef parentRef,CFStringRef path) {
    MineImageMetadata *metadata=metadataObject(ref);
    MineImageTag *parent=tagObject((id)parentRef);
    NSArray *parts=pathComponents((id)path);
    if (!metadata || (parentRef && !parent) || !parts.count) return NULL;
    @synchronized(metadata) { return (CGImageMetadataTagRef)copyTag(findTag(metadata,parent,parts)); }
}
CFStringRef CGImageMetadataCopyStringValueWithPath(CGImageMetadataRef metadata,CGImageMetadataTagRef parent,CFStringRef path) {
    MineImageTag *tag=(id)CGImageMetadataCopyTagWithPath(metadata,parent,path);
    CFStringRef string=tag && tag->type==kCGImageMetadataTypeString?(CFStringRef)[tag->value copy]:NULL;
    [tag release]; return string;
}
CFArrayRef CGImageMetadataCopyTags(CGImageMetadataRef ref) {
    MineImageMetadata *metadata=metadataObject(ref);
    if (!metadata) return NULL;
    @synchronized(metadata) {
        NSMutableArray *result=[NSMutableArray arrayWithCapacity:metadata->tags.count];
        for (NSString *key in metadata->tags) [result addObject:[copyTag(metadata->tags[key]) autorelease]];
        return (CFArrayRef)[result copy];
    }
}

/* Rebuild the changed branch so metadata and previously returned tags retain
 * their own snapshots. A relative write commits to the supplied parent tag. */
static MineImageTag *setChild(MineImageTag *parent,NSArray *parts,NSUInteger at,
                             MineImageTag *replacement,BOOL remove,NSDictionary *namespaces) {
    NSString *part=parts[at];
    if ([part hasPrefix:@"["] && [parent->value isKindOfClass:NSArray.class]) {
        NSArray *array=parent->value;
        NSUInteger index=arrayIndex(part,array);
        if (index>array.count || ((remove || at+1<parts.count) && index==array.count)) return nil;
        NSMutableArray *updated=[NSMutableArray arrayWithArray:array];
        if (at+1<parts.count) {
            MineImageTag *child=childTag(parent,part,namespaces);
            if (!child || !(replacement=setChild(child,parts,at+1,replacement,remove,namespaces))) return nil;
        }
        if (remove && at+1==parts.count) [updated removeObjectAtIndex:index];
        else if (index==updated.count) [updated addObject:replacement];
        else updated[index]=replacement;
        return [newTag(parent->uri,parent->prefix,parent->name,parent->type,updated) autorelease];
    }
    if (parent->type!=kCGImageMetadataTypeStructure) return nil;
    NSString *key=pathKey(part,parent), *prefix,*name;
    if (!splitName(key,&prefix,&name) || !namespaces[prefix]) return nil;
    NSMutableDictionary *fields=[NSMutableDictionary dictionaryWithDictionary:parent->value];
    if (at+1<parts.count) {
        MineImageTag *child=childTag(parent,part,namespaces);
        if (!child && !remove) {
            BOOL array=[parts[at+1] hasPrefix:@"["];
            child=[newTag(namespaces[prefix],prefix,name,kCGImageMetadataTypeDefault,array?(id)@[]:@{}) autorelease];
        }
        if (!child || !(replacement=setChild(child,parts,at+1,replacement,remove,namespaces))) return nil;
    }
    if ([prefix isEqual:parent->prefix]) [fields removeObjectForKey:name];
    if (remove && at+1==parts.count) [fields removeObjectForKey:key];
    else fields[key]=replacement;
    return [newTag(parent->uri,parent->prefix,parent->name,parent->type,fields) autorelease];
}
static BOOL updateTag(MineImageMetadata *metadata,MineImageTag *parent,NSArray *parts,MineImageTag *tag,BOOL remove) {
    if (!metadata || !metadata->mutable || !parts.count || (!remove&&!tag)) return NO;
    @synchronized(metadata) {
        NSMutableDictionary *namespaces=[NSMutableDictionary dictionaryWithDictionary:metadata->namespaces];
        if (tag) {
            NSString *uri=namespaces[tag->prefix];
            if (uri && ![uri isEqual:tag->uri]) return NO;
            namespaces[tag->prefix]=tag->uri;
        }
        if (remove && !findTag(metadata,parent,parts)) return NO;
        if (parent) {
            MineImageTag *updated=setChild(parent,parts,0,tag,remove,namespaces);
            if (!updated) return NO;
            [parent->value release]; parent->value=[updated->value retain];
        } else {
            NSString *prefix,*name;
            if (!splitName(parts[0],&prefix,&name) || !prefix || !namespaces[prefix]) return NO;
            NSString *key=qualifiedName(prefix,name);
            if (parts.count>1) {
                MineImageTag *root=metadata->tags[key];
                if (!root && !remove) {
                    BOOL array=[parts[1] hasPrefix:@"["];
                    root=[newTag(namespaces[prefix],prefix,name,kCGImageMetadataTypeDefault,array?(id)@[]:@{}) autorelease];
                }
                if (!root || !(tag=setChild(root,parts,1,tag,remove,namespaces))) return NO;
            }
            if (remove && parts.count==1) [metadata->tags removeObjectForKey:key];
            else {
                MineImageTag *stored=newTag(namespaces[prefix],prefix,name,tag->type,tag->value);
                stored->language=[tag->language copy];
                stored->resource=tag->resource;
                metadata->tags[key]=stored; [stored release];
            }
        }
        [metadata->namespaces addEntriesFromDictionary:namespaces];
        return YES;
    }
}
Boolean CGImageMetadataSetTagWithPath(CGMutableImageMetadataRef ref,CGImageMetadataTagRef parentRef,CFStringRef path,CGImageMetadataTagRef tag) {
    MineImageTag *parent=tagObject((id)parentRef);
    return (!parentRef || parent) && updateTag(metadataObject(ref),parent,pathComponents((id)path),tagObject((id)tag),NO);
}
Boolean CGImageMetadataRemoveTagWithPath(CGMutableImageMetadataRef ref,CGImageMetadataTagRef parentRef,CFStringRef path) {
    MineImageTag *parent=tagObject((id)parentRef);
    return (!parentRef || parent) && updateTag(metadataObject(ref),parent,pathComponents((id)path),nil,YES);
}
Boolean CGImageMetadataSetValueWithPath(CGMutableImageMetadataRef ref,CGImageMetadataTagRef parentRef,CFStringRef path,CFTypeRef value) {
    MineImageMetadata *metadata=metadataObject(ref);
    MineImageTag *parent=tagObject((id)parentRef);
    NSArray *parts=pathComponents((id)path);
    if (!metadata || !parts.count || (parentRef && !parent)) return NO;
    @synchronized(metadata) {
        MineImageTag *existing=findTag(metadata,parent,parts);
        NSString *prefix=nil,*name=nil;
        if (existing) { prefix=existing->prefix; name=existing->name; }
        else {
            for (NSString *part in [parts reverseObjectEnumerator]) {
                if ([part hasPrefix:@"["]) continue;
                if (!splitName(part,&prefix,&name)) return NO;
                break;
            }
            if (!prefix) {
                NSString *rootPrefix,*rootName;
                if (!splitName(parts[0],&rootPrefix,&rootName) && !parent) return NO;
                prefix=parent?parent->prefix:rootPrefix;
                if (!name) name=parent?parent->name:rootName;
            }
        }
        if (!prefix) return NO;
        MineImageTag *tag=[newTag(metadata->namespaces[prefix],prefix,name,
            existing?existing->type:kCGImageMetadataTypeDefault,(id)value) autorelease];
        if (tag && existing) {
            tag->language=[existing->language copy];
            tag->resource=existing->resource;
        }
        return updateTag(metadata,parent,parts,tag,NO);
    }
}

const CFStringRef kCFErrorDomainCGImageMetadata=(CFStringRef)@"kCFErrorDomainCGImageMetadata";
Boolean CGImageMetadataRegisterNamespaceForPrefix(CGMutableImageMetadataRef ref,CFStringRef namespace,
                                                  CFStringRef namespacePrefix,CFErrorRef *error) {
    MineImageMetadata *metadata=metadataObject(ref);
    NSString *uri=(id)namespace, *prefix=(id)namespacePrefix;
    if (error) *error=NULL;
    if (!metadata || !metadata->mutable || ![uri isKindOfClass:NSString.class] || !uri.length || !validPrefix(prefix)) {
        if (error) *error=CFErrorCreate(NULL,kCFErrorDomainCGImageMetadata,kCGImageMetadataErrorBadArgument,NULL);
        return NO;
    }
    @synchronized(metadata) {
        NSString *existing=metadata->namespaces[prefix];
        BOOL conflict=existing && ![existing isEqual:uri];
        for (NSString *registered in metadata->namespaces)
            if (![registered isEqual:prefix] && [metadata->namespaces[registered] isEqual:uri]) conflict=YES;
        if (conflict) {
            if (error) *error=CFErrorCreate(NULL,kCFErrorDomainCGImageMetadata,kCGImageMetadataErrorPrefixConflict,NULL);
            return NO;
        }
        metadata->namespaces[prefix]=[[uri copy] autorelease];
        return YES;
    }
}

static BOOL isElement(NSXMLNode *node,NSString *uri,NSString *localName) {
    return node.kind==NSXMLElementKind && [node.URI isEqual:uri] && [node.localName isEqual:localName];
}
static NSString *attribute(NSXMLElement *node,NSString *uri,NSString *localName) {
    for (NSXMLNode *attr in node.attributes)
        if ([attr.URI isEqual:uri] && [attr.localName isEqual:localName]) return attr.stringValue;
    return nil;
}
static NSString *parsedPrefix(MineImageMetadata *metadata,NSString *uri,NSString *prefix) {
    if (!uri.length || [uri isEqual:rdfNamespace] || [uri isEqual:xmlNamespace]) return nil;
    for (NSString *existing in metadata->namespaces)
        if ([metadata->namespaces[existing] isEqual:uri]) return existing;
    if (!validPrefix(prefix)) prefix=@"ns";
    NSString *base=prefix;
    for (NSUInteger suffix=1; metadata->namespaces[prefix]; ++suffix)
        prefix=[NSString stringWithFormat:@"%@%lu",base,(unsigned long)suffix];
    metadata->namespaces[prefix]=uri;
    return prefix;
}
static MineImageTag *parseElement(MineImageMetadata *,NSXMLElement *,NSString *,NSString *,NSString *,NSUInteger);

static void parseFields(MineImageMetadata *metadata,NSXMLElement *element,NSMutableDictionary *fields,NSUInteger depth) {
    for (NSXMLNode *attr in element.attributes) {
        NSString *uri=attr.URI, *prefix=parsedPrefix(metadata,uri,attr.prefix), *name=attr.localName;
        if (!prefix) continue;
        MineImageTag *tag=[newTag(uri,prefix,name,kCGImageMetadataTypeString,attr.stringValue) autorelease];
        if (tag) fields[qualifiedName(prefix,name)]=tag;
    }
    for (NSXMLNode *child in element.children) {
        if (child.kind!=NSXMLElementKind) continue;
        NSString *uri=child.URI, *prefix=parsedPrefix(metadata,uri,child.prefix), *name=child.localName;
        if (!prefix) continue;
        MineImageTag *tag=parseElement(metadata,(id)child,uri,prefix,name,depth);
        if (tag) fields[qualifiedName(prefix,name)]=tag;
    }
}

static MineImageTag *parseElement(MineImageMetadata *metadata,NSXMLElement *element,NSString *uri,
                                  NSString *prefix,NSString *name,NSUInteger depth) {
    if (depth>32) return nil;
    CGImageMetadataType type=kCGImageMetadataTypeString;
    NSXMLNode *first=nil;
    for (NSXMLNode *child in element.children) if (child.kind==NSXMLElementKind) { first=child; break; }
    if (isElement(first,rdfNamespace,@"Bag")) type=kCGImageMetadataTypeArrayUnordered;
    else if (isElement(first,rdfNamespace,@"Seq")) type=kCGImageMetadataTypeArrayOrdered;
    else if (isElement(first,rdfNamespace,@"Alt")) type=kCGImageMetadataTypeAlternateArray;

    id value;
    NSString *resource=nil;
    if (type!=kCGImageMetadataTypeString) {
        NSMutableArray *items=[NSMutableArray array];
        BOOL localized=YES;
        for (NSXMLNode *child in first.children) {
            if (!isElement(child,rdfNamespace,@"li")) continue;
            MineImageTag *item=parseElement(metadata,(id)child,uri,prefix,name,depth+1);
            if (!item) return nil;
            localized=localized && item->type==kCGImageMetadataTypeString && item->language.length;
            [items addObject:item];
        }
        if (type==kCGImageMetadataTypeAlternateArray && localized && items.count) type=kCGImageMetadataTypeAlternateText;
        value=items;
    } else if (first || [attribute(element,rdfNamespace,@"parseType") isEqual:@"Resource"]) {
        type=kCGImageMetadataTypeStructure;
        NSMutableDictionary *fields=[NSMutableDictionary dictionary];
        parseFields(metadata,isElement(first,rdfNamespace,@"Description")?(id)first:element,fields,depth+1);
        value=fields;
    } else {
        resource=attribute(element,rdfNamespace,@"resource");
        value=resource?:element.stringValue?:@"";
    }
    MineImageTag *tag=[newTag(uri,prefix,name,type,value) autorelease];
    if (tag) {
        tag->language=[attribute(element,xmlNamespace,@"lang") copy];
        tag->resource=resource!=nil;
    }
    return tag;
}

static NSXMLElement *rdfRoot(NSXMLElement *root) {
    if (isElement(root,rdfNamespace,@"RDF")) return root;
    for (NSXMLNode *child in root.children) if (isElement(child,rdfNamespace,@"RDF")) return (id)child;
    return nil;
}
CGImageMetadataRef CGImageMetadataCreateFromXMPData(CFDataRef bytes) {
    NSData *data=(id)bytes;
    if (![data isKindOfClass:NSData.class] || !data.length || data.length>maxPacketBytes) return NULL;
    NSXMLDocument *doc=[[NSXMLDocument alloc] initWithData:data
        options:NSXMLNodeLoadExternalEntitiesNever|NSXMLNodePreserveWhitespace error:NULL];
    NSXMLElement *rdf=rdfRoot(doc.rootElement);
    if (!rdf) { [doc release]; return NULL; }
    MineImageMetadata *metadata=[MineImageMetadata new];
    for (NSXMLNode *child in rdf.children)
        if (isElement(child,rdfNamespace,@"Description")) parseFields(metadata,(id)child,metadata->tags,0);
    [doc release];
    return (CGImageMetadataRef)metadata;
}

static NSString *escaped(NSString *string) {
    string=[string stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    string=[string stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    string=[string stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    string=[string stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
    return [string stringByReplacingOccurrencesOfString:@"\r" withString:@"&#13;"];
}
static BOOL emitTag(NSMutableString *xml,MineImageTag *tag,NSString *name,NSDictionary *namespaces,NSUInteger depth) {
    if (!tag || depth>32 || xml.length>maxPacketBytes) return NO;
    [xml appendFormat:@"<%@",name];
    if (tag->language.length) [xml appendFormat:@" xml:lang=\"%@\"",escaped(tag->language)];
    if (tag->type==kCGImageMetadataTypeString) {
        if ([(NSString *)tag->value length]>maxPacketBytes) return NO;
        if (tag->resource) [xml appendFormat:@" rdf:resource=\"%@\"/>",escaped(tag->value)];
        else [xml appendFormat:@">%@</%@>",escaped(tag->value),name];
        return YES;
    }
    if (tag->type==kCGImageMetadataTypeStructure) {
        [xml appendString:@" rdf:parseType=\"Resource\">"];
        NSDictionary *fields=tag->value;
        for (NSString *key in [fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *prefix,*local;
            if (!splitName(key,&prefix,&local)) return NO;
            prefix=prefix?:tag->prefix;
            if (!namespaces[prefix]) return NO;
            id value=fields[key];
            MineImageTag *field=tagObject(value)?:[newTag(namespaces[prefix],prefix,local,kCGImageMetadataTypeString,value) autorelease];
            if (!emitTag(xml,field,qualifiedName(prefix,local),namespaces,depth+1)) return NO;
        }
    } else {
        NSString *arrayName=tag->type==kCGImageMetadataTypeArrayOrdered?@"rdf:Seq":
            tag->type==kCGImageMetadataTypeArrayUnordered?@"rdf:Bag":@"rdf:Alt";
        [xml appendFormat:@"><%@>",arrayName];
        for (id value in (NSArray *)tag->value) {
            MineImageTag *item=tagObject(value)?:[newTag(tag->uri,tag->prefix,tag->name,kCGImageMetadataTypeString,value) autorelease];
            if (!emitTag(xml,item,@"rdf:li",namespaces,depth+1)) return NO;
        }
        [xml appendFormat:@"</%@>",arrayName];
    }
    [xml appendFormat:@"</%@>",name];
    return YES;
}
CFDataRef CGImageMetadataCreateXMPData(CGImageMetadataRef ref,CFDictionaryRef options) {
    MineImageMetadata *metadata=metadataObject(ref);
    if (!metadata || (options && ![(id)options isKindOfClass:NSDictionary.class])) return NULL;
    @synchronized(metadata) {
        if (!metadata->tags.count) return NULL;
        NSMutableString *xml=[NSMutableString stringWithFormat:
            @"<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"%@\"><rdf:Description rdf:about=\"\"",rdfNamespace];
        for (NSString *prefix in [metadata->namespaces.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [xml appendFormat:@" xmlns:%@=\"%@\"",prefix,escaped(metadata->namespaces[prefix])];
        [xml appendString:@">"];
        for (NSString *name in [metadata->tags.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if (!emitTag(xml,metadata->tags[name],name,metadata->namespaces,0)) return NULL;
        [xml appendString:@"</rdf:Description></rdf:RDF></x:xmpmeta>"];
        NSData *data=[xml dataUsingEncoding:NSUTF8StringEncoding];
        return data.length<=maxPacketBytes?(CFDataRef)[data retain]:NULL;
    }
}

CGImageMetadataRef mineImageMetadataMakeImmutable(CGMutableImageMetadataRef ref) {
    MineImageMetadata *metadata=metadataObject(ref);
    if (metadata) metadata->mutable=NO;
    return (CGImageMetadataRef)metadata;
}
