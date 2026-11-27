/* SPDX-License-Identifier: MIT -- general KVC retrieval and command stack behavior. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <pthread.h>
@interface Document:NSObject
@property(nonatomic,copy) NSString *name,*uniqueID,*optional;
@property(nonatomic,copy) NSArray *words;
@property BOOL commandObserved;
@end
@implementation Document
- (NSString *)name {if(NSScriptCommand.currentCommand)_commandObserved=YES;return _name;}
- (void)dealloc {[_name release];[_uniqueID release];[_optional release];[_words release];[super dealloc];}
@end
@interface Root:NSObject
@property(nonatomic,copy) NSArray *documents;
@property(retain) Document *optimized;
@property NSUInteger optimizedCalls,collectionReads;
@end
@implementation Root
- (NSArray *)documents {++_collectionReads;return _documents;}
- (id)valueInDocumentsWithName:(NSString *)name {++_optimizedCalls;return [_optimized.name isEqual:name]?_optimized:nil;}
- (void)dealloc {[_documents release];[_optimized release];[super dealloc];}
@end
@interface Selected:NSScriptObjectSpecifier {NSInteger _indices[2];}
@end
@implementation Selected
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {(void)container;_indices[0]=1;_indices[1]=0;*count=2;return _indices;}
@end
@interface Nested:NSScriptCommand
@end
@implementation Nested
- (id)performDefaultImplementation {CHECK(NSScriptCommand.currentCommand==self);NSGetCommand *inner=[NSGetCommand new];inner.directParameter=@"inner";CHECK([[inner executeCommand]isEqual:@"inner"]);CHECK(NSScriptCommand.currentCommand==self);[inner release];return @"outer";}
@end
@interface Throwing:NSScriptCommand
@end
@implementation Throwing
- (id)performDefaultImplementation {CHECK(NSScriptCommand.currentCommand==self);[[NSException exceptionWithName:@"ScriptException" reason:@"check stack cleanup" userInfo:nil]raise];return nil;}
@end
static void *thread(void *unused) {(void)unused;@autoreleasepool {CHECK(!NSScriptCommand.currentCommand);Nested *command=[Nested new];CHECK([[command executeCommand]isEqual:@"outer"]);CHECK(!NSScriptCommand.currentCommand);[command release];}return NULL;}
int main(void) {@autoreleasepool {@try {
    Document *first=[Document new],*second=[Document new],*fast=[Document new];first.name=@"First";second.name=@"Second";fast.name=@"Fast";first.uniqueID=@"one";second.uniqueID=@"two";first.words=@[@"hello",@"world"];second.words=@[@"green",@"blue"];second.optional=@"yes";
    Root *root=[Root new];root.documents=@[first,second];root.optimized=fast;
    NSScriptExecutionContext *context=NSScriptExecutionContext.sharedScriptExecutionContext;CHECK(context==NSScriptExecutionContext.sharedScriptExecutionContext);context.topLevelObject=root;
    NSIndexSpecifier *index=[[[NSIndexSpecifier alloc]initWithContainerClassDescription:nil containerSpecifier:nil key:@"documents" index:1]autorelease];
    NSPropertySpecifier *name=[[[NSPropertySpecifier alloc]initWithContainerSpecifier:index key:@"name"]autorelease];
    CHECK([[name objectsByEvaluatingSpecifier]isEqual:@"Second"]&&name.evaluationErrorNumber==0);
    NSGetCommand *get=[NSGetCommand new];get.receiversSpecifier=name;CHECK([[get executeCommand]isEqual:@"Second"]&&get.scriptErrorNumber==0&&second.commandObserved);CHECK(!NSScriptCommand.currentCommand);
    NSIndexSpecifier *word=[[[NSIndexSpecifier alloc]initWithContainerClassDescription:nil containerSpecifier:index key:@"words" index:0]autorelease];get.receiversSpecifier=word;CHECK([[get executeCommand]isEqual:@"green"]);
    NSNameSpecifier *named=[[[NSNameSpecifier alloc]initWithContainerClassDescription:nil containerSpecifier:nil key:@"documents" name:@"Fast"]autorelease];NSUInteger reads=root.collectionReads;CHECK([named objectsByEvaluatingSpecifier]==fast&&root.optimizedCalls==1&&root.collectionReads==reads);named.name=@"First";CHECK([named objectsByEvaluatingSpecifier]==first);
    NSUniqueIDSpecifier *identifier=[[[NSUniqueIDSpecifier alloc]initWithContainerClassDescription:nil containerSpecifier:nil key:@"documents" uniqueID:@"two"]autorelease];CHECK([identifier objectsByEvaluatingSpecifier]==second);
    NSPropertySpecifier *optional=[[[NSPropertySpecifier alloc]initWithContainerSpecifier:nil key:@"optional"]autorelease];NSArray *slots=[optional objectsByEvaluatingWithContainers:@[first,second]];CHECK(slots.count==2&&slots[0]==NSNull.null&&[slots[1]isEqual:@"yes"]);
    Selected *selected=[[[Selected alloc]initWithContainerSpecifier:nil key:@"documents"]autorelease];CHECK(([[selected objectsByEvaluatingSpecifier]isEqual:@[second,first]]));
    NSPropertySpecifier *all=[[[NSPropertySpecifier alloc]initWithContainerSpecifier:nil key:@"documents"]autorelease];CHECK(([[all objectsByEvaluatingSpecifier]isEqual:@[first,second]]));
    context.objectBeingTested=first;optional.key=@"name";optional.containerIsObjectBeingTested=YES;CHECK([[optional objectsByEvaluatingSpecifier]isEqual:@"First"]);optional.containerIsObjectBeingTested=NO;optional.containerIsRangeContainerObject=YES;context.rangeContainerObject=second;CHECK([[optional objectsByEvaluatingSpecifier]isEqual:@"Second"]);optional.containerIsRangeContainerObject=NO;
    get.receiversSpecifier=nil;get.directParameter=@[name,identifier,@"literal"];CHECK(([[get executeCommand]isEqual:@[@"Second",second,@"literal"]]));
    get.arguments=@{@"nested":@[name,@{@"id":identifier}]};NSDictionary *args=get.evaluatedArguments;CHECK([args[@"nested"][0]isEqual:@"Second"]&&args[@"nested"][1][@"id"]==second);
    index.index=99;CHECK(![name objectsByEvaluatingSpecifier]&&name.evaluationErrorNumber==NSContainerSpecifierError&&name.evaluationErrorSpecifier==index);CHECK(index.evaluationErrorNumber==NSInvalidIndexSpecifierError);
    get.directParameter=name;CHECK(![get executeCommand]&&get.scriptErrorNumber==1);get.scriptErrorNumber=0;index.index=1;
    NSPropertySpecifier *unknown=[[[NSPropertySpecifier alloc]initWithContainerSpecifier:nil key:@"noSuchKey"]autorelease];CHECK(![unknown objectsByEvaluatingSpecifier]&&unknown.evaluationErrorNumber==NSUnknownKeySpecifierError);
    named.name=@"Missing";CHECK(![named objectsByEvaluatingSpecifier]&&named.evaluationErrorNumber==NSInvalidIndexSpecifierError);
    BOOL cycle=NO;@try{index.containerSpecifier=name;}@catch(NSException *exception){cycle=[exception.name isEqual:NSInvalidArgumentException];}CHECK(cycle);
    Nested *outer=[Nested new];CHECK([[outer executeCommand]isEqual:@"outer"]&&!NSScriptCommand.currentCommand);[outer release];
    Throwing *bad=[Throwing new];BOOL raised=NO;@try{[bad executeCommand];}@catch(NSException *exception){raised=[exception.name isEqual:@"ScriptException"];}CHECK(raised&&!NSScriptCommand.currentCommand);[bad release];
    pthread_t worker;CHECK(!pthread_create(&worker,NULL,thread,NULL));CHECK(!pthread_join(worker,NULL));
    context.topLevelObject=nil;CHECK(![all objectsByEvaluatingSpecifier]&&all.evaluationErrorNumber==NSNoTopLevelContainersSpecifierError);
    context.objectBeingTested=nil;context.rangeContainerObject=nil;[get release];[root release];[first release];[second release];[fast release];
    puts("scripting-get: KVC property/index/name/id, container slots, custom indices, errors and command stack ok");
} @catch(NSException *exception){fprintf(stderr,"exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2;}return 0;}}
