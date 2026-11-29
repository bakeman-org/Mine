/* SPDX-License-Identifier: MIT -- public OpenDirectory ObjC ABI subset. */
#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>
typedef uint32_t ODNodeType;
typedef uint32_t ODMatchType;
typedef NSString *ODAttributeType;
typedef NSString *ODRecordType;
enum { kODNodeTypeLocalNodes = 0x2200, kODNodeTypeAuthentication = 0x2201,
       kODMatchEqualTo = 0x2001 };
FOUNDATION_EXPORT NSString *const kODAttributeTypeAllAttributes;
FOUNDATION_EXPORT NSString *const kODAttributeTypeAltSecurityIdentities;
FOUNDATION_EXPORT NSString *const kODAttributeTypeMetaRecordName;
FOUNDATION_EXPORT NSString *const kODAttributeTypeRecordName;
FOUNDATION_EXPORT NSString *const kODAttributeTypeStandardOnly;
FOUNDATION_EXPORT NSString *const kODAttributeTypeUserShell;
FOUNDATION_EXPORT NSString *const kODRecordTypeUsers;
@class ODNode, ODQuery, ODRecord;
@interface ODSession : NSObject
+ (id)defaultSession;
+ (id)sessionWithOptions:(NSDictionary *)options error:(NSError **)error;
- (id)initWithOptions:(NSDictionary *)options error:(NSError **)error;
- (NSArray *)nodeNamesAndReturnError:(NSError **)error;
@end
@interface ODNode : NSObject {
@private ODSession *_session; NSString *_name;
}
+ (id)nodeWithSession:(ODSession *)session type:(ODNodeType)type error:(NSError **)error;
+ (id)nodeWithSession:(ODSession *)session name:(NSString *)name error:(NSError **)error;
- (id)initWithSession:(ODSession *)session type:(ODNodeType)type error:(NSError **)error;
- (id)initWithSession:(ODSession *)session name:(NSString *)name error:(NSError **)error;
@property(readonly, copy) NSString *nodeName;
- (BOOL)setCredentialsWithRecordType:(ODRecordType)type recordName:(NSString *)name
                            password:(NSString *)password error:(NSError **)error;
@end
@interface ODQuery : NSObject {
@private ODNode *_node; NSArray *_names; NSInteger _maximumResults;
}
+ (ODQuery *)queryWithNode:(ODNode *)node forRecordTypes:(id)recordTypes
                attribute:(ODAttributeType)attribute matchType:(ODMatchType)matchType
              queryValues:(id)values returnAttributes:(id)attributes
           maximumResults:(NSInteger)maximumResults error:(NSError **)error;
- (id)initWithNode:(ODNode *)node forRecordTypes:(id)recordTypes
         attribute:(ODAttributeType)attribute matchType:(ODMatchType)matchType
       queryValues:(id)values returnAttributes:(id)attributes
    maximumResults:(NSInteger)maximumResults error:(NSError **)error;
- (NSArray *)resultsAllowingPartial:(BOOL)allowPartial error:(NSError **)error;
@end
@interface ODRecord : NSObject {
@private ODNode *_node; NSString *_name;
}
@property(readonly, copy) NSString *recordName;
@property(readonly, copy) NSString *recordType;
- (NSArray *)valuesForAttribute:(ODAttributeType)attribute error:(NSError **)error;
- (BOOL)setValue:(id)value forAttribute:(ODAttributeType)attribute error:(NSError **)error;
@end
