/* SPDX-License-Identifier: MIT -- Unicode hard breaks shared by text drawing/editing. */
#pragma once
#import <Foundation/NSString.h>
static inline BOOL mineTextHardBreak(unichar c) {
    return c=='\n' || c==0x2028 || c==0x2029;
}
static inline NSRange mineTextHardBreakInRange(NSString *text,NSRange range) {
    NSUInteger end=NSMaxRange(range);
    for(NSUInteger i=range.location;i<end;i++)
        if(mineTextHardBreak([text characterAtIndex:i]))return NSMakeRange(i,1);
    return NSMakeRange(NSNotFound,0);
}
