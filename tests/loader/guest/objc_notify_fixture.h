/* SPDX-License-Identifier: MIT
 * Test-only image metadata. No Objective-C runtime is implemented here. */
#include <stdint.h>
struct ObjcTestTag {
    unsigned id, phase;
};
#ifndef MINE_OBJC_TEST_PLAIN
__attribute__((section("__DATA,__objc_imageinfo"),
               used)) static const uint32_t objc_test_image_info[2] = {0, 0};
#endif
__attribute__((section("__DATA,__mine_tag"), used)) static struct ObjcTestTag objc_test_tag = {
    MINE_OBJC_TEST_ID, 0};
void objc_observer_constructed(unsigned, struct ObjcTestTag *);
int objc_observer_check(unsigned);
