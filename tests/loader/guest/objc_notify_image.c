/* SPDX-License-Identifier: MIT */
#include "objc_notify_fixture.h"
#ifdef MINE_OBJC_TEST_DEPENDENCY
extern int objc_dep_value(void);
#endif
__attribute__((constructor)) static void initialize(void) {
#ifdef MINE_OBJC_TEST_PLAIN
    objc_test_tag.phase = 3;
#else
    objc_observer_constructed(MINE_OBJC_TEST_ID, &objc_test_tag);
#endif
}
int MINE_OBJC_TEST_FUNCTION(void) {
#ifdef MINE_OBJC_TEST_DEPENDENCY
    if (objc_dep_value() != 3)
        return -1;
#endif
    return objc_test_tag.phase;
}
