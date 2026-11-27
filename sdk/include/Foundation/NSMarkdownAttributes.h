/* SPDX-License-Identifier: MIT -- public inline Markdown presentation flags. */
#pragma once
#import <Foundation/NSAttributedString.h>
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("InlinePresentationIntent"))) NSInlinePresentationIntent : NSUInteger {
    NSInlinePresentationIntentEmphasized=1<<0,
    NSInlinePresentationIntentStronglyEmphasized=1<<1,
    NSInlinePresentationIntentCode=1<<2,
    NSInlinePresentationIntentStrikethrough=1<<5,
    NSInlinePresentationIntentSoftBreak=1<<6,
    NSInlinePresentationIntentLineBreak=1<<7,
    NSInlinePresentationIntentInlineHTML=1<<8,
    NSInlinePresentationIntentBlockHTML=1<<9
} NSInlinePresentationIntent;
