/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSGlyphInfo.h>
#include <mine/font_data_abi.h>
#ifdef __cplusplus
extern "C" {
#endif

BOOL mineGlyphInfoAt(NSDictionary *attributes, NSFont **font, NSString *string,
                     NSRange run, struct mine_glyph *glyph, NSUInteger *length);
#ifdef __cplusplus
}
#endif
