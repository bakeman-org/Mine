/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
#include <unistd.h>
static NSAppleEventDescriptor *event(AEEventID i) {
    return [NSAppleEventDescriptor
        appleEventWithEventClass:'Mine'
                         eventID:i
                targetDescriptor:NSAppleEventDescriptor.currentProcessDescriptor
                        returnID:kAutoGenerateReturnID
                   transactionID:72];
}
@interface Receiver : NSObject
@property int calls, answers;
@property NSAppleEventManagerSuspensionID token;
@end
@implementation Receiver
- (void)handle:(NSAppleEventDescriptor *)request reply:(NSAppleEventDescriptor *)reply {
    NSAppleEventManager *m = NSAppleEventManager.sharedAppleEventManager;
    CHECK(m.currentAppleEvent == request && m.currentReplyAppleEvent == reply);
    _calls++;
    if (request.eventID == 'work') {
        NSAppleEventDescriptor *n = [event('nest') sendEventWithOptions:0 timeout:1 error:NULL];
        CHECK([n paramDescriptorForKeyword:keyDirectObject].int32Value == 9 &&
              m.currentAppleEvent == request);
        NSAppleEventManagerSuspensionID token = [m suspendCurrentAppleEvent];
        _token = token;
        CHECK(token && [m appleEventForSuspensionID:token] == request && !m.currentAppleEvent);
        [NSRunLoop.currentRunLoop performBlock:^{
          [m setCurrentAppleEventAndReplyEventWithSuspensionID:token];
          CHECK(m.currentReplyAppleEvent == [m replyAppleEventForSuspensionID:token]);
          [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:@"done"]
                         forKeyword:keyDirectObject];
          [m resumeWithSuspensionID:token];
          [m resumeWithSuspensionID:token];
          CHECK(!m.currentAppleEvent);
        }];
        return;
    }
    if (request.eventID == 'stop') {
        _token = [m suspendCurrentAppleEvent];
        return;
    }
    if (request.eventID == kAEAnswer) {
        CHECK([request paramDescriptorForKeyword:keyDirectObject].int32Value == 9);
        _answers++;
        return;
    }
    [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithInt32:9]
                   forKeyword:keyDirectObject];
}
@end
int main(void) {
    @try {
        @autoreleasepool {
            NSAppleEventDescriptor *s = [NSAppleEventDescriptor descriptorWithString:@"A🍎"];
            unsigned char utf16[] = {0x41, 0, 0x3c, 0xd8, 0x4e, 0xdf};
            CHECK(s.descriptorType == typeUnicodeText && s.data.length == sizeof(utf16) &&
                  !memcmp(s.data.bytes, utf16, sizeof(utf16)) && [s.stringValue isEqual:@"A🍎"]);
            int32_t n = -123456;
            NSMutableData *bytes = [NSMutableData dataWithBytes:&n length:4];
            NSAppleEventDescriptor *raw =
                [NSAppleEventDescriptor descriptorWithDescriptorType:typeSInt32 data:bytes];
            memset(bytes.mutableBytes, 0, 4);
            CHECK(raw.int32Value == n);
            NSAppleEventDescriptor *num = [NSAppleEventDescriptor descriptorWithString:@"-12.75"];
            CHECK([num coerceToDescriptorType:typeIEEE64BitFloatingPoint].doubleValue == -12.75);
            CHECK(![[NSAppleEventDescriptor descriptorWithString:@"12garbage"]
                coerceToDescriptorType:typeSInt32]);
            CHECK([[[NSAppleEventDescriptor descriptorWithTypeCode:'TEXT']
                       coerceToDescriptorType:typeUTF8Text].stringValue isEqual:@"TEXT"]);
            CHECK([[NSAppleEventDescriptor descriptorWithString:@"enum"]
                      coerceToDescriptorType:typeEnumerated]
                      .enumCodeValue == 'enum');
            NSAppleEventDescriptor *list = NSAppleEventDescriptor.listDescriptor,
                                   *record = NSAppleEventDescriptor.recordDescriptor;
            [list insertDescriptor:s atIndex:0];
            [list insertDescriptor:num atIndex:2];
            [list insertDescriptor:raw atIndex:1];
            [list insertDescriptor:s atIndex:9];
            CHECK(list.numberOfItems == 2 && [list descriptorAtIndex:1].int32Value == n &&
                  ![list descriptorAtIndex:0]);
            [record setDescriptor:list forKeyword:'list'];
            [list removeDescriptorAtIndex:2];
            NSAppleEventDescriptor *child = [record descriptorForKeyword:'list'];
            CHECK(child.numberOfItems == 2);
            [child removeDescriptorAtIndex:1];
            CHECK([record descriptorAtIndex:1].numberOfItems == 2 &&
                  [record keywordForDescriptorAtIndex:1] == 'list' && record.isRecordDescriptor);
            NSAppleEventDescriptor *copy = [record copy];
            [copy removeDescriptorWithKeyword:'list'];
            CHECK(!copy.numberOfItems && record.numberOfItems == 1);
            NSAppleEventManager *m = NSAppleEventManager.sharedAppleEventManager;
            CHECK(!m.currentAppleEvent && ![m suspendCurrentAppleEvent]);
            Receiver *r = [Receiver new];
            [m setEventHandler:r
                   andSelector:@selector(handle:reply:)
                 forEventClass:'Mine'
                    andEventID:typeWildCard];
            [m setEventHandler:r
                   andSelector:@selector(handle:reply:)
                 forEventClass:kCoreEventClass
                    andEventID:kAEAnswer];
            NSAppleEventDescriptor *main = event('work');
            [main setParamDescriptor:s forKeyword:keyDirectObject];
            [main setAttributeDescriptor:num forKeyword:'meta'];
            CHECK(main.eventClass == 'Mine' && main.eventID == 'work' && main.returnID > 0 &&
                  main.transactionID == 72);
            CHECK([[main attributeDescriptorForKeyword:'meta'].stringValue isEqual:@"-12.75"] &&
                  [[main paramDescriptorForKeyword:keyDirectObject].stringValue isEqual:@"A🍎"]);
            NSError *error = nil;
            NSAppleEventDescriptor *reply = [main sendEventWithOptions:NSAppleEventSendWaitForReply
                                                               timeout:.5
                                                                 error:&error];
            CHECK(!error && reply.eventID == kAEAnswer && reply.returnID == main.returnID &&
                  [[reply paramDescriptorForKeyword:keyDirectObject].stringValue isEqual:@"done"]);
            CHECK(!m.currentAppleEvent && ![m replyAppleEventForSuspensionID:r.token] &&
                  r.calls == 2);
            [event('nest') sendEventWithOptions:NSAppleEventSendQueueReply timeout:1 error:&error];
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:.5];
            while (!r.answers && until.timeIntervalSinceNow > 0)
                [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
            CHECK(r.answers == 1);
            CHECK(![event('stop') sendEventWithOptions:0 timeout:.02 error:&error] &&
                  error.code == -1712 && ![m appleEventForSuspensionID:r.token]);
            [m removeEventHandlerForEventClass:'Mine' andEventID:typeWildCard];
            error = nil;
            CHECK(![main sendEventWithOptions:0 timeout:1 error:&error] && error.code == -1708);
            [main setAttributeDescriptor:[NSAppleEventDescriptor
                                             descriptorWithProcessIdentifier:getpid() + 1]
                              forKeyword:keyAddressAttr];
            error = nil;
            CHECK(![main sendEventWithOptions:0 timeout:1 error:&error] && error.code == -600);
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts(
        "foundation-appleevent:typed descriptors nested lists records dispatch suspension replies");
    return 0;
}
