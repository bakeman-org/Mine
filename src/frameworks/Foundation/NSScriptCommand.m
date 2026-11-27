/* SPDX-License-Identifier: MIT -- original command stack and general reference evaluation. */
#import <Foundation/Foundation.h>
#import <Foundation/NSScriptCommand.h>
static NSMutableArray *commands(void) {
    NSMutableDictionary *dict=NSThread.currentThread.threadDictionary;NSString *key=@"org.mine.Foundation.scriptCommands";
    NSMutableArray *stack=dict[key];if(!stack){stack=[NSMutableArray array];dict[key]=stack;}return stack;
}
static id evaluate(id value,NSScriptCommand *command,NSInteger errorCode) {
    if([value isKindOfClass:NSScriptObjectSpecifier.class]) {
        id result=[value objectsByEvaluatingSpecifier];
        if([value evaluationErrorNumber]){command.scriptErrorNumber=errorCode;command.scriptErrorString=@"The script object reference could not be evaluated";}
        return result;
    }
    if([value isKindOfClass:NSArray.class]) {NSMutableArray *result=[NSMutableArray array];for(id item in value)[result addObject:evaluate(item,command,errorCode)?:NSNull.null];return [[result copy]autorelease];}
    if([value isKindOfClass:NSDictionary.class]) {NSMutableDictionary *result=[NSMutableDictionary dictionary];for(id key in value)result[key]=evaluate(value[key],command,errorCode)?:NSNull.null;return [[result copy]autorelease];}
    return value;
}
@implementation NSScriptCommand
+ (NSScriptCommand *)currentCommand {return commands().lastObject;}
- (instancetype)initWithCommandDescription:(NSScriptCommandDescription *)description {if((self=[super init]))_commandDescription=[description retain];return self;}
- (NSDictionary *)evaluatedArguments {id value=evaluate(self.arguments,self,3);return self.scriptErrorNumber?nil:value;}
- (id)evaluatedReceivers {id value=evaluate(self.receiversSpecifier?:self.directParameter,self,1);return self.scriptErrorNumber?nil:value;}
- (NSAppleEventDescriptor *)appleEvent {return NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;}
- (id)executeCommand {
    NSMutableArray *stack=commands();[stack addObject:self];
    @try {return [self performDefaultImplementation];}
    @finally {[stack removeLastObject];}
}
- (id)performDefaultImplementation {self.scriptErrorNumber=-1708;self.scriptErrorString=@"The script command has no implementation";return nil;}
- (void)dealloc {[_commandDescription release];[_arguments release];[_directParameter release];[_receiversSpecifier release];[_scriptErrorString release];[super dealloc];}
@end
@implementation NSGetCommand
- (id)performDefaultImplementation {
    if(!self.receiversSpecifier&&!self.directParameter){self.scriptErrorNumber=5;self.scriptErrorString=@"Get requires an object or value";return nil;}
    id value=self.evaluatedReceivers;return self.scriptErrorNumber?nil:value;
}
@end
