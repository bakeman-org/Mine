/* SPDX-License-Identifier: MIT -- public literal-string keyed archive oracle. */
#import <Foundation/Foundation.h>
#include <stdio.h>
int main(int argc,char**argv){@autoreleasepool{
 NSError*error=nil;
 NSArray*source=@[@"$null",@"ordinary",@"$null"];
 NSData*data=[NSKeyedArchiver archivedDataWithRootObject:source requiringSecureCoding:YES error:&error];
 id decoded=data?[NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:@[NSArray.class,NSString.class]]fromData:data error:&error]:nil;
 if (![source isEqual:decoded]) { fprintf(stderr,"archive-null: round trip failed\n"); return 1; }
 puts("archive-null:literal nil-marker strings preserve typed values");return 0;
}}
