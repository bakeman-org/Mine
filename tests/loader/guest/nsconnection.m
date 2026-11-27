/* SPDX-License-Identifier: MIT -- actual two-process legacy distributed objects, reentry and transport deadlines. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <unistd.h>
#include <signal.h>
static int checks,failures,done;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"check %d failed: %s\n",checks,#x);}}while(0)
@interface DORoot : NSObject {NSInteger _value;}
- (NSInteger)add:(NSInteger)a to:(NSInteger)b;
- (NSRange)shift:(NSRange)range;
- (NSString *)echo:(NSString *)s;
- (id)counter;
- (NSInteger)increment;
- (BOOL)sameRoot:(id)object;
- (NSInteger)callback:(id)object;
- (void)raiseRemote;
- (NSInteger)reenter:(id)object;
- (void)sleepSlow;
- (NSData *)echoData:(NSData *)data;
- (int)guestPID;
- (BOOL)conversation;
- (void)quit;
@end
@implementation DORoot
- (NSInteger)add:(NSInteger)a to:(NSInteger)b{return a+b;}
- (NSRange)shift:(NSRange)r {return NSMakeRange(r.location+17,r.length+23);}
- (NSString *)echo:(NSString *)s{return [@"roundtrip:" stringByAppendingString:s];}
- (id)counter {return self;}
- (NSInteger)increment{return ++_value;}
- (BOOL)sameRoot:(id)object{return object==self;}
- (NSInteger)callback:(id)object{return [object add:20 to:22];}
- (NSInteger)reenter:(id)object{return [object callback:self];}
- (void)sleepSlow {usleep(200000);}
- (NSData *)echoData:(NSData *)data{return data;}
- (int)guestPID{return getpid();}
- (void)raiseRemote {[[NSException exceptionWithName:@"DOTestException" reason:@"remote reason" userInfo:nil]raise];}
- (BOOL)conversation {return NSConnection.currentConversation!=nil;}
- (void)quit {done=1;}
@end
int main(int argc,char **argv) {@autoreleasepool{@try{
 if(argc<3)return 2;NSString *name=[NSString stringWithUTF8String:argv[2]];
 if(!strcmp(argv[1],"server")) {
  NSConnection *connection=NSConnection.defaultConnection;DORoot *root=[DORoot new];connection.rootObject=root;[root release];
  if(![connection registerName:name])return 3;
  printf("ready\n");fflush(stdout);
  for(int i=0;i<4000&&!done;i++)usleep(10000);
  usleep(100000);[connection invalidate];return done?0:4;
 }
 CHECK(![NSConnection connectionWithRegisteredName:[name stringByAppendingString:@"-absent"] host:nil]);
 NSConnection *connection=[NSConnection connectionWithRegisteredName:name host:nil];CHECK(connection&&connection.valid);connection.replyTimeout=3;
 id proxy=connection.rootProxy;CHECK([proxy isKindOfClass:NSDistantObject.class]);CHECK([proxy connectionForProxy]==connection);
 CHECK([proxy add:29 to:13]==42);CHECK([[proxy echo:@"中文\U0001f9d1\u200d\U0001f52c"]isEqual:@"roundtrip:中文\U0001f9d1\u200d\U0001f52c"]);
 NSRange range=[proxy shift:NSMakeRange(3,7)];CHECK(range.location==20&&range.length==30);
 CHECK([proxy sameRoot:proxy]);CHECK([proxy conversation]);
 id counter=[proxy counter];CHECK([counter increment]==1);CHECK([counter increment]==2);CHECK([proxy sameRoot:counter]);
 DORoot *callback=[DORoot new];CHECK([proxy callback:callback]==42);[callback release];
 BOOL raised=NO;@try{[proxy raiseRemote];}@catch(NSException*e){raised=[e.name isEqual:@"DOTestException"]&&[e.reason isEqual:@"remote reason"];}CHECK(raised);
 CHECK(counter==proxy);CHECK([connection.remoteObjects count]==1);
 CHECK([proxy reenter:[[[DORoot alloc]init]autorelease]]==42);
 connection.replyTimeout=.02;BOOL timed=NO;@try{[proxy sleepSlow];}@catch(NSException *e){timed=[e.name isEqual:NSPortTimeoutException];}CHECK(timed);CHECK(connection.valid);connection.replyTimeout=3;CHECK([proxy add:40 to:2]==42);
 NSConnection *duplicate=[[[NSConnection alloc]init]autorelease];CHECK(![duplicate registerName:name]);CHECK([duplicate registerName:[name stringByAppendingString:@"-second"]]);CHECK(![duplicate registerName:name]);CHECK([NSConnection connectionWithRegisteredName:[name stringByAppendingString:@"-second"] host:nil]!=nil);CHECK([duplicate registerName:nil]);CHECK(![NSConnection connectionWithRegisteredName:[name stringByAppendingString:@"-second"] host:nil]);[duplicate invalidate];
 CHECK([connection.remoteObjects count]==1);CHECK([[connection statistics][@"messagesSent"]unsignedLongLongValue]>10);
 int peer=[proxy guestPID];CHECK(peer>1&&peer!=getpid());CHECK([proxy methodSignatureForSelector:@selector(echoData:)]!=nil);
 void *memory=calloc(1024*1024,1);NSData *large=[NSData dataWithBytesNoCopy:memory length:1024*1024 freeWhenDone:YES];
 CHECK(!kill(peer,SIGSTOP));BOOL sendTimed=NO;
 @try{connection.requestTimeout=.05;connection.replyTimeout=.3;[proxy echoData:large];}
 @catch(NSException *e){sendTimed=[e.name isEqual:NSPortTimeoutException]&&[e.reason rangeOfString:@"request"].location!=NSNotFound;}
 @finally{CHECK(!kill(peer,SIGCONT));}
 CHECK(sendTimed);[connection invalidate];CHECK(!connection.valid);
 NSConnection *again=[NSConnection connectionWithRegisteredName:name host:nil];again.replyTimeout=3;[[again rootProxy]quit];[again invalidate];
 printf("distributed objects: checks=%d failures=%d\n",checks,failures);return failures?1:0;
}@catch(NSException*e){fprintf(stderr,"fatal after %d checks: %s %s\n",checks,e.name.UTF8String,e.reason.UTF8String);return 99;}
}}
