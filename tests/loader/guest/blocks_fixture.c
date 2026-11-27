/* SPDX-License-Identifier: MIT */
#include <Block.h>
typedef int (^IntBlock)(void);
IntBlock block_fixture_make(int value) {
    return Block_copy(^{
      return value;
    });
}
IntBlock block_fixture_copy(IntBlock block) {
    return Block_copy(block);
}
void block_fixture_release(IntBlock block) {
    Block_release(block);
}
int block_fixture_call(IntBlock block) {
    return block();
}
void *block_fixture_stack_class(void) {
    return _NSConcreteStackBlock;
}
