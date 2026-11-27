/* SPDX-License-Identifier: MIT -- genuine protocol/type/allowed-class descriptors and opaque endpoint coding. */
#import "NSXPCInternal.h"
#include <string.h>
#include <stdlib.h>
extern const char *_protocol_getMethodTypeEncoding(Protocol *,SEL,BOOL,BOOL);
NSError *mineXPCError(NSInteger code,NSString *reason){return[NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason?:@"XPC connection error"}];}
void mineXPCRaise(NSString *reason){@throw[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
NSString *mineXPCBaseType(NSString *t){const char*p=t.UTF8String;while(*p&&strchr("rnNoORV",*p))p++;return[NSString stringWithUTF8String:p];}
BOOL mineXPCScalarType(NSString *t){const char*p=mineXPCBaseType(t).UTF8String;return p[0]&&p[1]==0&&strchr("cCsSiIlLqQfdB",*p);}
NSArray *mineXPCTypes(NSString *encoding,NSMutableDictionary *blocks){
 const char*p=encoding.UTF8String;if(!p)return nil;NSMutableArray *types=[NSMutableArray array];
 @try{while(*p){const char*start=p;while(*p&&strchr("rnNoORV",*p))p++;const char*base=p;
  if(*p=='@'){p++;if(*p=='?'){p++;if(*p=='<'){const char*body=++p;int depth=1;BOOL quoted=NO;while(*p&&depth){if(*p=='"')quoted=!quoted;if(!quoted){if(*p=='<')depth++;else if(*p=='>')depth--;}if(depth)p++;}if(depth)return nil;if(blocks)blocks[@(types.count)]=[[[NSString alloc]initWithBytes:body length:p-body encoding:NSUTF8StringEncoding]autorelease];p++;}[types addObject:@"@?"];}
   else{if(*p=='"'){p++;while(*p&&*p!='"')p++;if(!*p)return nil;p++;}[types addObject:[[[NSString alloc]initWithBytes:start length:p-start encoding:NSUTF8StringEncoding]autorelease]];}}
  else{NSUInteger size,align;const char*end=NSGetSizeAndAlignment(base,&size,&align);if(!end||end<=base)return nil;p=end;[types addObject:[[[NSString alloc]initWithBytes:start length:p-start encoding:NSUTF8StringEncoding]autorelease]];}
  if(*p=='+'||*p=='-')p++;while(*p>='0'&&*p<='9')p++;
 }}@catch(id exception){return nil;}return types;
}
@implementation MXMethod
- (void)dealloc{[signature release];[replySignature release];[types release];[replyTypes release];[super dealloc];}
@end
static struct objc_method_description description(Protocol *p,SEL selector){
 for(int required=1;required>=0;required--){struct objc_method_description d=protocol_getMethodDescription(p,selector,required,YES);if(d.name&&d.types)return d;}
 unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);struct objc_method_description result={0};for(unsigned i=0;i<count&&!result.name;i++)result=description(parents[i],selector);free(parents);return result;
}
static void collectSelectors(Protocol*p,NSMutableArray*out){
 for(int required=1;required>=0;required--){unsigned count=0;struct objc_method_description*list=protocol_copyMethodDescriptionList(p,required,YES,&count);for(unsigned i=0;i<count;i++)if(list[i].name)[out addObject:NSStringFromSelector(list[i].name)];free(list);}
 unsigned count=0;Protocol *__unsafe_unretained *parents=protocol_copyProtocolList(p,&count);for(unsigned i=0;i<count;i++)collectSelectors(parents[i],out);free(parents);
}
static NSString *keyFor(SEL selector,NSUInteger index,BOOL reply){return[NSString stringWithFormat:@"%@:%llu:%d",NSStringFromSelector(selector),(unsigned long long)index,reply?1:0];}
NSSet *mineXPCNaturalClasses(void){return[NSSet setWithObjects:NSString.class,NSNumber.class,NSData.class,NSArray.class,NSDictionary.class,NSSet.class,NSDate.class,NSURL.class,NSUUID.class,NSError.class,NSNull.class,NSXPCListenerEndpoint.class,nil];}
static BOOL natural(id o){for(Class c in mineXPCNaturalClasses())if([o isKindOfClass:c])return YES;return NO;}
BOOL mineXPCObjectAllowed(id value,NSSet *classes,NSString *declared){
 if(!value)return YES;
 BOOL permitted=natural(value);for(Class cls in classes)if([value isKindOfClass:cls])permitted=YES;
 const char*p=mineXPCBaseType(declared?:@"@").UTF8String;if(p[0]=='@'&&p[1]=='"'){const char*end=strchr(p+2,'"');if(end){NSString*n=[[[NSString alloc]initWithBytes:p+2 length:end-(p+2) encoding:NSUTF8StringEncoding]autorelease];Class c=NSClassFromString(n);if(c){if(![value isKindOfClass:c])return NO;permitted=YES;}}}
 if(!permitted)return NO;
 if([value isKindOfClass:NSArray.class]||[value isKindOfClass:NSSet.class]){for(id o in value)if(!mineXPCObjectAllowed(o,classes,@"@"))return NO;}
 else if([value isKindOfClass:NSDictionary.class]){for(id k in value)if(!mineXPCObjectAllowed(k,classes,@"@")||!mineXPCObjectAllowed(value[k],classes,@"@"))return NO;}
 return YES;
}
@implementation NSXPCInterface {
 Protocol *_protocol;NSMutableDictionary *_methods,*_classes,*_interfaces;
}
- (instancetype)init{if((self=[super init])){_methods=[NSMutableDictionary new];_classes=[NSMutableDictionary new];_interfaces=[NSMutableDictionary new];}return self;}
+ (instancetype)interfaceWithProtocol:(Protocol*)p{if(!p)mineXPCRaise(@"XPC interface requires a protocol");NSXPCInterface*i=[[[self alloc]init]autorelease];i.protocol=p;return i;}
- (Protocol*)protocol{@synchronized(self){return _protocol;}}
- (void)setProtocol:(Protocol*)p{@synchronized(self){_protocol=p;[_methods removeAllObjects];[_classes removeAllObjects];[_interfaces removeAllObjects];if(p){NSMutableArray*names=[NSMutableArray array];collectSelectors(p,names);for(NSString*n in names)[self mineMethod:NSSelectorFromString(n)];}}}
- (MXMethod*)mineMethod:(SEL)selector{
 @synchronized(self){if(!selector||!_protocol)return nil;NSString*name=NSStringFromSelector(selector);MXMethod*m=_methods[name];if(m)return[[m retain]autorelease];struct objc_method_description d=description(_protocol,selector);if(!d.types)return nil;
  const char*e=_protocol_getMethodTypeEncoding(_protocol,selector,YES,YES);if(!e)e=_protocol_getMethodTypeEncoding(_protocol,selector,NO,YES);if(!e)e=d.types;NSMutableDictionary*blocks=[NSMutableDictionary dictionary];NSArray*types=mineXPCTypes([NSString stringWithUTF8String:e],blocks);if(!types||types.count<3)return nil;
  m=[[[MXMethod alloc]init]autorelease];m->signature=[[NSMethodSignature signatureWithObjCTypes:d.types]retain];m->types=[[types subarrayWithRange:NSMakeRange(3,types.count-3)]copy];m->replyIndex=-1;
  for(NSUInteger i=0;i<m->types.count;i++)if([mineXPCBaseType(m->types[i])isEqual:@"@?"]){if(m->replyIndex>=0){m->replyIndex=-2;break;}m->replyIndex=i;NSString*reply=blocks[@(i+3)];if(reply){NSArray*t=mineXPCTypes(reply,nil);if(t.count>=2){NSString*basic=[t componentsJoinedByString:@""];m->replySignature=[[NSMethodSignature signatureWithObjCTypes:basic.UTF8String]retain];m->replyTypes=[[t subarrayWithRange:NSMakeRange(2,t.count-2)]copy];}}}
  _methods[name]=m;return[[m retain]autorelease];
 }
}
- (void)setClasses:(NSSet*)classes forSelector:(SEL)s argumentIndex:(NSUInteger)i ofReply:(BOOL)reply{
 if(classes&&![classes isKindOfClass:NSSet.class])mineXPCRaise(@"XPC allowed classes must be a set");MXMethod*m=[self mineMethod:s];if(!m||(!reply&&i>=m->types.count)||(reply&&(m->replyIndex<0||(m->replyTypes&&i>=m->replyTypes.count))))mineXPCRaise(@"XPC argument is not in the interface");
 @synchronized(self){NSString*k=keyFor(s,i,reply);if(classes)_classes[k]=[[classes copy]autorelease];else[_classes removeObjectForKey:k];}
}
- (NSSet*)classesForSelector:(SEL)s argumentIndex:(NSUInteger)i ofReply:(BOOL)reply{@synchronized(self){return[[_classes[keyFor(s,i,reply)]retain]autorelease];}}
- (void)setInterface:(NSXPCInterface*)interface forSelector:(SEL)s argumentIndex:(NSUInteger)i ofReply:(BOOL)reply{if(interface&&![interface isKindOfClass:NSXPCInterface.class])mineXPCRaise(@"Expected an XPC interface");MXMethod*m=[self mineMethod:s];if(!m||(!reply&&i>=m->types.count)||(reply&&m->replyIndex<0))mineXPCRaise(@"XPC argument is not in the interface");@synchronized(self){NSString*k=keyFor(s,i,reply);if(interface)_interfaces[k]=interface;else[_interfaces removeObjectForKey:k];}}
- (NSXPCInterface*)interfaceForSelector:(SEL)s argumentIndex:(NSUInteger)i ofReply:(BOOL)reply{@synchronized(self){return[[_interfaces[keyFor(s,i,reply)]retain]autorelease];}}
- (void)mineCollectClasses:(NSMutableSet*)classes visited:(NSMutableSet*)visited{
 NSNumber*identity=@((uintptr_t)self);if([visited containsObject:identity])return;[visited addObject:identity];NSArray*children=nil;
 @synchronized(self){for(NSSet*c in _classes.allValues)[classes unionSet:c];for(MXMethod*m in _methods.allValues)for(NSString*t in[m->types arrayByAddingObjectsFromArray:m->replyTypes?:@[]]){const char*p=mineXPCBaseType(t).UTF8String;if(p[0]=='@'&&p[1]=='"'){const char*end=strchr(p+2,'"');if(end){NSString*n=[[[NSString alloc]initWithBytes:p+2 length:end-p-2 encoding:NSUTF8StringEncoding]autorelease];Class c=NSClassFromString(n);if(c)[classes addObject:c];}}}children=[_interfaces.allValues copy];}
 for(NSXPCInterface*i in children)[i mineCollectClasses:classes visited:visited];[children release];
}
- (NSSet*)mineAllAllowedClasses{NSMutableSet*classes=[NSMutableSet setWithSet:mineXPCNaturalClasses()];[self mineCollectClasses:classes visited:[NSMutableSet set]];return[[classes copy]autorelease];}
- (void)dealloc{[_methods release];[_classes release];[_interfaces release];[super dealloc];}
@end
@implementation NSXPCListenerEndpoint {NSData*_address;}
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)mineInitWithAddress:(const struct mine_xpc_endpoint*)address{if(!(self=[super init]))return nil;if(!address||address->length<2||address->length>104||address->address[0]){[self release];return nil;}_address=[[NSData alloc]initWithBytes:address length:sizeof(*address)];return self;}
- (BOOL)mineGetAddress:(struct mine_xpc_endpoint*)out{if(!out||_address.length!=sizeof(*out))return NO;memcpy(out,_address.bytes,sizeof(*out));return YES;}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeInt:1 forKey:@"MineXPCVersion"];[c encodeObject:_address forKey:@"MineXPCEndpoint"];}
- (instancetype)initWithCoder:(NSCoder*)c{if([c decodeIntForKey:@"MineXPCVersion"]!=1){[self release];return nil;}NSData*d=[c decodeObjectOfClass:NSData.class forKey:@"MineXPCEndpoint"];if(d.length!=sizeof(struct mine_xpc_endpoint)){[self release];return nil;}return[self mineInitWithAddress:d.bytes];}
- (void)dealloc{[_address release];[super dealloc];}
@end
