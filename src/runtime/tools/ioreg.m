/* SPDX-License-Identifier: MIT -- independently authored registry viewer. */
#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <limits.h>

@interface MineRegistryNode : NSObject {
@public
    io_registry_entry_t entry;
    uint64_t identifier;
    NSString *name,*className;
    NSMutableArray *children;
    MineRegistryNode *parent;
}
@end
@implementation MineRegistryNode
- (instancetype)init {if((self=[super init]))children=[[NSMutableArray alloc]init];return self;}
- (void)dealloc {if(entry)IOObjectRelease(entry);[name release];[className release];[children release];[super dealloc];}
@end

typedef struct {
    const char *className,*name,*key,*plane;
    NSUInteger depth,width;
    BOOL list,roots,archive,hex;
} Options;

static NSString *quoted(NSString *string) {
    NSMutableString *out=[NSMutableString stringWithString:@"\""];
    for(NSUInteger i=0;i<string.length;++i) {
        unichar c=[string characterAtIndex:i];
        if(c=='"'||c=='\\')[out appendFormat:@"\\%C",c];
        else if(c=='\n')[out appendString:@"\\n"];
        else if(c=='\r')[out appendString:@"\\r"];
        else if(c=='\t')[out appendString:@"\\t"];
        else if(c<32)[out appendFormat:@"\\x%02x",(unsigned)c];
        else [out appendFormat:@"%C",c];
    }
    [out appendString:@"\""];return out;
}

static NSString *description(id value,BOOL hex) {
    if([value isKindOfClass:NSString.class])return quoted(value);
    if([value isKindOfClass:NSData.class]) {
        NSData *data=value;const unsigned char *p=data.bytes;NSUInteger size=data.length;
        if(!hex && size && p[size-1]==0 && !memchr(p,0,size-1)) {
            NSString *text=[[[NSString alloc]initWithBytes:p length:size-1 encoding:NSUTF8StringEncoding]autorelease];
            if(text)return [NSString stringWithFormat:@"<%@>",quoted(text)];
        }
        NSMutableString *out=[NSMutableString stringWithString:@"<"];
        for(NSUInteger i=0;i<size;++i)[out appendFormat:@"%02x",p[i]];
        [out appendString:@">"];return out;
    }
    if([value isKindOfClass:NSNumber.class]) {
        if(CFGetTypeID((CFTypeRef)value)==CFBooleanGetTypeID())return [value boolValue]?@"Yes":@"No";
        return hex?[NSString stringWithFormat:@"0x%llx",[value unsignedLongLongValue]]:[value stringValue];
    }
    if([value isKindOfClass:NSArray.class]) {
        NSMutableArray *items=[NSMutableArray array];
        for(id item in value)[items addObject:description(item,hex)];
        return [NSString stringWithFormat:@"(%@)",[items componentsJoinedByString:@","]];
    }
    if([value isKindOfClass:NSDictionary.class]) {
        NSMutableArray *items=[NSMutableArray array];
        for(NSString *key in [[value allKeys]sortedArrayUsingSelector:@selector(compare:)])
            [items addObject:[NSString stringWithFormat:@"%@=%@",quoted(key),description(value[key],hex)]];
        return [NSString stringWithFormat:@"{%@}",[items componentsJoinedByString:@","]];
    }
    return @"<unsupported property type>";
}

/* Each input handle is owned. Coalesce its identity without inventing a root
 * or ancestor absent from the provider's actual exposed registry plane. */
static MineRegistryNode *node(io_registry_entry_t entry,NSMutableDictionary *nodes,const char *plane) {
    uint64_t identifier=0;io_name_t name={0},className={0};
    if(IORegistryEntryGetRegistryEntryID(entry,&identifier) || IORegistryEntryGetNameInPlane(entry,plane,name) || IOObjectGetClass(entry,className)) {
        IOObjectRelease(entry);return nil;
    }
    MineRegistryNode *existing=nodes[@(identifier)];
    if(existing){IOObjectRelease(entry);return existing;}
    MineRegistryNode *result=[[[MineRegistryNode alloc]init]autorelease];
    result->entry=entry;result->identifier=identifier;
    result->name=[[NSString alloc]initWithUTF8String:name];result->className=[[NSString alloc]initWithUTF8String:className];
    if(!result->name || !result->className)return nil;
    nodes[@(identifier)]=result;
    io_registry_entry_t parent=IO_OBJECT_NULL;
    if(!IORegistryEntryGetParentEntry(entry,plane,&parent)) {
        result->parent=node(parent,nodes,plane);
        if(result->parent)[result->parent->children addObject:result];
    }
    return result;
}

static BOOL matches(MineRegistryNode *node,Options options) {
    if(options.className && !IOObjectConformsTo(node->entry,options.className))return NO;
    if(options.name && strcmp(node->name.UTF8String,options.name))return NO;
    if(options.key) {
        NSString *key=[NSString stringWithUTF8String:options.key];
        CFTypeRef property=IORegistryEntryCreateCFProperty(node->entry,(CFStringRef)key,NULL,0);
        if(!property)return NO;
        CFRelease(property);
    }
    return options.className || options.name || options.key;
}

static NSDictionary *properties(MineRegistryNode *node,Options options) {
    if(!options.list && !matches(node,options))return @{};
    CFMutableDictionaryRef result=NULL;
    if(IORegistryEntryCreateCFProperties(node->entry,&result,NULL,0))return nil;
    return [(id)result autorelease];
}
static NSArray *sorted(NSArray *nodes) {
    return [nodes sortedArrayUsingComparator:^NSComparisonResult(MineRegistryNode *a,MineRegistryNode *b){
        NSComparisonResult order=[a->name compare:b->name];
        return order!=NSOrderedSame?order:(a->identifier>b->identifier?NSOrderedDescending:a->identifier<b->identifier?NSOrderedAscending:NSOrderedSame);
    }];
}
static void emit(NSString *line,NSUInteger width) {
    if(width && line.length>width)line=[line substringToIndex:width];
    puts(line.UTF8String);
}
static BOOL show(MineRegistryNode *node,NSUInteger level,Options options) {
    NSMutableString *indent=[NSMutableString string];
    for(NSUInteger i=1;i<level;++i)[indent appendString:@"  "];
    emit([NSString stringWithFormat:@"%@+-o %@  <class %@, id 0x%llx>",indent,node->name,node->className,(unsigned long long)node->identifier],options.width);
    NSDictionary *attrs=properties(node,options);
    if(!attrs)return NO;
    if(attrs.count) {
        emit([indent stringByAppendingString:@"  {"],options.width);
        for(NSString *key in [attrs.allKeys sortedArrayUsingSelector:@selector(compare:)])
            emit([NSString stringWithFormat:@"%@    %@ = %@",indent,quoted(key),description(attrs[key],options.hex)],options.width);
        emit([indent stringByAppendingString:@"  }"],options.width);
    }
    if(!options.depth || level<options.depth)
        for(MineRegistryNode *child in sorted(node->children))if(!show(child,level+1,options))return NO;
    return YES;
}
static NSDictionary *archive(MineRegistryNode *node,NSUInteger level,Options options) {
    NSDictionary *attrs=properties(node,options);if(!attrs)return nil;
    NSMutableDictionary *out=[NSMutableDictionary dictionaryWithDictionary:attrs];
    out[@"IORegistryEntryName"]=node->name;out[@"IOObjectClass"]=node->className;out[@"IORegistryEntryID"]=@(node->identifier);
    NSMutableArray *children=[NSMutableArray array];
    if(!options.depth || level<options.depth) {
        for(MineRegistryNode *child in sorted(node->children)) {
            NSDictionary *entry=archive(child,level+1,options);if(!entry)return nil;[children addObject:entry];
        }
    }
    if(children.count)out[@"IORegistryEntryChildren"]=children;
    return out;
}
static BOOL integer(const char *text,NSUInteger *out) {
    if(!text || !*text || *text=='-')return NO;
    char *end=NULL;unsigned long long value=strtoull(text,&end,10);
    if(*end || value>UINT_MAX)return NO;
    *out=(NSUInteger)value;return YES;
}
static int usage(void) {
    fputs("usage: ioreg [-alrx] [-c class] [-d depth] [-k key] [-n name] [-p plane] [-w width]\n",stderr);return 2;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        Options options={.plane="IOService",.width=80};int flag;
        while((flag=getopt(argc,argv,"ac:d:k:ln:p:rw:x"))!=-1) {
            switch(flag) {
            case 'a':options.archive=YES;break;case 'c':options.className=optarg;break;
            case 'd':if(!integer(optarg,&options.depth))return usage();break;
            case 'k':options.key=optarg;break;case 'l':options.list=YES;break;
            case 'n':options.name=optarg;break;case 'p':options.plane=optarg;break;
            case 'r':options.roots=YES;break;case 'w':if(!integer(optarg,&options.width))return usage();break;
            case 'x':options.hex=YES;break;default:return usage();
            }
        }
        if(optind!=argc)return usage();
        io_iterator_t iterator=IO_OBJECT_NULL;
        kern_return_t status=IORegistryCreateIterator(kIOMainPortDefault,options.plane,kIORegistryIterateRecursively,&iterator);
        if(status){fprintf(stderr,"ioreg: cannot traverse plane %s (0x%x)\n",options.plane,(unsigned)status);return 1;}
        NSMutableDictionary *nodes=[NSMutableDictionary dictionary];io_registry_entry_t entry;
        while((entry=IOIteratorNext(iterator)))node(entry,nodes,options.plane);
        IOObjectRelease(iterator);
        NSMutableArray *roots=[NSMutableArray array];
        BOOL select=options.roots && (options.className || options.name || options.key);
        for(MineRegistryNode *item in nodes.allValues)
            if(select?matches(item,options):!item->parent)[roots addObject:item];
        NSMutableArray *output=[NSMutableArray array];
        for(MineRegistryNode *item in sorted(roots)) {
            if(options.archive) {
                NSDictionary *result=archive(item,1,options);if(!result){fputs("ioreg: cannot read properties\n",stderr);return 1;}
                [output addObject:result];
            } else if(!show(item,1,options)){fputs("ioreg: cannot read properties\n",stderr);return 1;}
        }
        if(options.archive) {
            NSError *error=nil;NSData *data=[NSPropertyListSerialization dataWithPropertyList:output format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
            if(!data){fprintf(stderr,"ioreg: cannot encode archive: %s\n",error.localizedDescription.UTF8String);return 1;}
            if(fwrite(data.bytes,1,data.length,stdout)!=data.length)return 1;
        }
        return ferror(stdout)?1:0;
    }
}
