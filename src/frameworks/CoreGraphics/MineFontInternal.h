/* SPDX-License-Identifier: MIT -- project-private CG/CoreText bridge proposal.
 * This header is not an Apple public SDK surface. */
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <mine/font_data_abi.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Borrowed native font-registry handle. The caller must retain the CGFontRef
 * while using it. No FT_Face or callback is exposed to the guest. */
uint64_t mine_cgfont_native_face(CGFontRef font);

/* Consumes one owned native handle (including on failure). The returned CGFont
 * is owned (+1) and closes that handle at final release. CTFont instances retain
 * their originating CGFont, including its provider; CopyGraphicsFont may return
 * that retained originating object, so provider lifetime needs no hidden alias. */
CGFontRef mine_cgfont_create_native_face(uint64_t owned_handle);

/* Copies the immutable outline elements and optionally transforms coordinates.
 * Output is owned (+1). Count0 makes a valid empty path; malformed elements or
 * allocation failure return NULL. These are already point-space glyph outlines,
 * never an FT buffer or an AppKit NSBezierPath object. */
CGPathRef mine_cgpath_create_elements(const struct mine_font_path_element *elements,
                                    uint32_t count,const CGAffineTransform *transform);

#ifdef __cplusplus
}
#endif
