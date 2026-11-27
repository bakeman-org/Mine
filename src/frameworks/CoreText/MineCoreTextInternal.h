/* SPDX-License-Identifier: MIT -- project-private font/layout sharing only. */
#pragma once
#include <CoreText/CoreText.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Borrowed native handle, valid while font is retained; zero for another type. */
uint64_t mine_ctfont_native(CTFontRef font);
CTFontRef mine_ctfont_create_from_native(uint64_t font, CGFloat points);
CGAffineTransform mine_ctfont_matrix(CTFontRef font);
/* Owned font representing the base face's real fallback slot at the same
 * immutable point size/matrix. Returns NULL for an invalid slot or failed copy. */
CTFontRef mine_ctfont_copy_slot(CTFontRef font,uint32_t slot);
#ifdef __OBJC__
@class NSAttributedString;
__attribute__((visibility("hidden"))) NSAttributedString *mine_cttypesetter_attributed_string(CTTypesetterRef);
#endif
#ifdef __cplusplus
}
#endif
