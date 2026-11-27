/* SPDX-License-Identifier: MIT -- real binary/XML archives, object identity and typed decoding. */
#import <Foundation/Foundation.h>
#import <Foundation/NSKeyedArchiver.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
static unsigned checks,encoded;
#define C(x) do{checks++;if(!(x)){fprintf(stderr,"keyed-writer:%d:%s\n",__LINE__,#x);return 1;}}while(0)
@interface ArchiveSoundBox : NSObject <NSSecureCoding> {
@public NSData *data;NSString *name;id first,second,conditional;float volume;BOOL loops;
}
@end
@implementation ArchiveSoundBox
+ (BOOL)supportsSecureCoding {return YES;}
- (void)encodeWithCoder:(NSCoder *)coder {
    encoded++;[coder encodeObject:data forKey:@"data"];[coder encodeObject:name forKey:@"name"];
    [coder encodeObject:first forKey:@"first"];[coder encodeObject:second forKey:@"second"];
    [coder encodeConditionalObject:conditional forKey:@"conditional"];
    [coder encodeFloat:volume forKey:@"volume"];[coder encodeBool:loops forKey:@"loops"];
    [coder encodeInt64:INT64_C(-9223372036854770000) forKey:@"integer"];
    [coder encodePoint:NSMakePoint(2.5,-3) forKey:@"point"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super init])) {
        data=[[coder decodeObjectOfClass:NSData.class forKey:@"data"] retain];
        name=[[coder decodeObjectOfClass:NSString.class forKey:@"name"] retain];
        first=[[coder decodeObjectOfClass:NSString.class forKey:@"first"] retain];
        second=[[coder decodeObjectOfClass:NSString.class forKey:@"second"] retain];
        conditional=[[coder decodeObjectOfClass:NSString.class forKey:@"conditional"] retain];
        volume=[coder decodeFloatForKey:@"volume"];loops=[coder decodeBoolForKey:@"loops"];
        if([coder decodeInt64ForKey:@"integer"]!=INT64_C(-9223372036854770000)||
           !NSEqualPoints([coder decodePointForKey:@"point"],NSMakePoint(2.5,-3)))abort();
    }return self;
}
- (void)dealloc {[data release];[name release];[first release];[second release];[conditional release];[super dealloc];}
@end
extern "C" int main(int argc,char **argv){@autoreleasepool{
    C(argc==1||argc==2);char temporary[]="/tmp/mine-keyed-writer-XXXXXX";const char *directory=argc==2?argv[1]:mkdtemp(temporary);C(directory!=NULL);NSString *folder=[NSString stringWithUTF8String:directory];
    ArchiveSoundBox *source=[ArchiveSoundBox new];
    const unsigned char payload[]={0,1,2,0xff,0x80,0,9};source->data=[[NSData alloc] initWithBytes:payload length:sizeof(payload)];
    source->name=[@"声音 # archive" copy];source->first=[@"shared value" mutableCopy];
    source->second=[source->first retain];source->conditional=[source->first retain];source->volume=.375;source->loops=YES;
    NSError *error=nil;
    NSData *bytes=[NSKeyedArchiver archivedDataWithRootObject:source requiringSecureCoding:YES error:&error];
    C(bytes&&error==nil&&bytes.length>8&&!memcmp(bytes.bytes,"bplist00",8));
    C([bytes writeToFile:[folder stringByAppendingPathComponent:@"box.bplist"] atomically:YES]);
    ArchiveSoundBox *copy=[NSKeyedUnarchiver unarchivedObjectOfClass:ArchiveSoundBox.class fromData:bytes error:&error];
    C(copy&&error==nil);C([copy->data isEqualToData:source->data]);C([copy->name isEqualToString:source->name]);
    C(copy->first==copy->second&&copy->first==copy->conditional);C(copy->volume==.375&&copy->loops);
    C([copy->first isKindOfClass:NSMutableString.class]);
    NSMutableData *destination=[NSMutableData dataWithLength:9];NSKeyedArchiver *writer=[[NSKeyedArchiver alloc] initForWritingWithMutableData:destination];
    writer.outputFormat=NSPropertyListXMLFormat_v1_0;
    [writer encodeObject:source forKey:NSKeyedArchiveRootObjectKey];[writer finishEncoding];
    C(destination.length>5&&!memcmp(destination.bytes,"<?xml",5));
    C([destination writeToFile:[folder stringByAppendingPathComponent:@"box.xml"] atomically:YES]);
    ArchiveSoundBox *xml=[NSKeyedUnarchiver unarchiveObjectWithData:destination];
    C(xml&&[xml->name isEqualToString:source->name]&&xml->first==xml->second&&xml->volume==.375);
    unsigned before=encoded;BOOL caught=NO;
    @try {[writer encodeObject:source forKey:@"after"];}@catch(NSException *e){caught=[e.name isEqual:NSInvalidArchiveOperationException];}
    C(caught&&encoded==before);[writer release];
    writer=[[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
    [writer encodeConditionalObject:source forKey:@"unreachable"];[writer encodeObject:@"reachable" forKey:@"root"];
    [writer finishEncoding];NSKeyedUnarchiver *reader=[[NSKeyedUnarchiver alloc] initForReadingWithData:writer.encodedData];
    C([reader decodeObjectForKey:@"unreachable"]==nil);C([[reader decodeObjectForKey:@"root"] isEqual:@"reachable"]);[reader release];[writer release];
    NSObject *unsupported=[NSObject new];bytes=[NSKeyedArchiver archivedDataWithRootObject:unsupported requiringSecureCoding:YES error:&error];
    C(!bytes&&error&&error.code==4866);[unsupported release];
    NSMutableString *mutableValue=[NSMutableString stringWithString:@"snapshot"];
    writer=[[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
    [writer encodeObject:mutableValue forKey:@"root"];[mutableValue setString:@"later"];
    C([[[NSKeyedUnarchiver unarchiveObjectWithData:writer.encodedData] description] isEqual:@"snapshot"]);[writer release];
    NSURL *url=[NSURL URLWithString:@"clip%20name.aiff" relativeToURL:[NSURL fileURLWithPath:@"/tmp/archive-base/"]];
    NSArray *values=@[url,[NSDate dateWithTimeIntervalSinceReferenceDate:123.25],@YES,@(INT64_C(-123456789012345)),
        [NSMutableData dataWithLength:4],[NSSet setWithArray:@[@"a",@"b"]],
        [NSUUID UUID],[NSError errorWithDomain:@"Fixture" code:-7 userInfo:@{NSLocalizedDescriptionKey:@"fixture error"}]];
    bytes=[NSKeyedArchiver archivedDataWithRootObject:values];NSArray *decoded=[NSKeyedUnarchiver unarchiveObjectWithData:bytes];
    C(decoded.count==values.count);C([[decoded[0] absoluteString] isEqual:[url absoluteString]]);
    C([decoded[1] timeIntervalSinceReferenceDate]==123.25&&[decoded[2] boolValue]);
    C([decoded[3] longLongValue]==INT64_C(-123456789012345));C([decoded[4] isKindOfClass:NSMutableData.class]&&[decoded[4] length]==4);
    C([decoded[5] isEqual:values[5]]);C([[decoded[6] UUIDString] isEqual:[values[6] UUIDString]]);
    C([decoded[7] code]==-7&&[[decoded[7] localizedDescription] isEqual:@"fixture error"]);
    [source release];if(argc==1){unlink([[folder stringByAppendingPathComponent:@"box.bplist"] UTF8String]);unlink([[folder stringByAppendingPathComponent:@"box.xml"] UTF8String]);rmdir(directory);}printf("keyed-writer:%u real graph/typed/binary/XML/ownership/error checks passed\n",checks);return 0;
}}
