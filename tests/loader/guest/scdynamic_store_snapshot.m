/* SPDX-License-Identifier: MIT -- authored public snapshot ownership and error tests. */
#import <Foundation/Foundation.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <stdio.h>
_Static_assert(sizeof(SCDynamicStoreContext)==40,"SCDynamicStoreContext x86_64 ABI");
static int retains,releases,token,wrongPointer;
static const void *hold(const void*p){retains++;if(p!=&token)wrongPointer++;return p;}
static void drop(const void*p){releases++;if(p!=&token)wrongPointer++;}
static void *threadError(void*p){(void)p;return (void*)(long)(SCDynamicStoreCopyValue((SCDynamicStoreRef)@1,(CFStringRef)@"State:/Network/Global/IPv4")==NULL&&SCError()==kSCStatusInvalidArgument);}
int main(int argc,char**argv){@autoreleasepool{
 if(argc!=3)return 2;SCDynamicStoreContext ctx={0,&token,hold,drop,NULL};NSMutableString*name=[NSMutableString stringWithString:@"OwnedStore"];
 SCDynamicStoreRef store=SCDynamicStoreCreate(NULL,(CFStringRef)name,NULL,&ctx);if(!store||retains!=1)return 3;[name setString:@"ChangedName"];
 ctx.version=1;if(SCDynamicStoreCreate(NULL,(CFStringRef)name,NULL,&ctx)||SCError()!=kSCStatusInvalidArgument||retains!=1)return 4;
 CFDictionaryRef automatic=(CFDictionaryRef)SCDynamicStoreCopyValue(NULL,(CFStringRef)@"State:/Network/Global/IPv4");
 CFDictionaryRef values=(CFDictionaryRef)SCDynamicStoreCopyValue(store,(CFStringRef)@"State:/Network/Global/IPv4");BOOL noRoute=!strcmp(argv[1],"-"),ok=YES;
 if(noRoute)ok=values==NULL&&SCError()==kSCStatusNoKey;
 else {ok=values!=NULL&&SCError()==0;if(values){id iface=(id)CFDictionaryGetValue(values,(CFStringRef)@"PrimaryInterface"),router=(id)CFDictionaryGetValue(values,(CFStringRef)@"Router");ok=ok&&[iface isEqualToString:[NSString stringWithUTF8String:argv[1]]]&&(!strcmp(argv[2],"-")?router==nil:[router isEqualToString:[NSString stringWithUTF8String:argv[2]]]);}}
 if(SCDynamicStoreCopyValue(store,(CFStringRef)@"AuthoredUnsupportedKey")||SCError()!=kSCStatusNoKey)return 5;
 pthread_t t;void*result;if(pthread_create(&t,NULL,threadError,NULL)||pthread_join(t,&result)||result!=(void*)1||SCError()!=kSCStatusNoKey)return 6;
 if(automatic){if(!values||!CFEqual(automatic,values))return 8;CFRelease(automatic);}else if(!noRoute)return 9;
 CFRelease(store);if(releases!=1||wrongPointer)return 7;
 if(values){ok=ok&&CFDictionaryGetValue(values,(CFStringRef)@"PrimaryInterface")!=NULL;CFRelease(values);}
 printf("{\"case\":\"dynamic_store_snapshot\",\"no_route\":%d,\"retains\":%d,\"releases\":%d,\"thread_errors_independent\":1,\"dictionary_independent\":1,\"pass\":%d}\n",noRoute,retains,releases,ok);return ok?0:1;
}}
