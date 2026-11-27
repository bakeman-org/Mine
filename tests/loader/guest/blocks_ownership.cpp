/* SPDX-License-Identifier: MIT
 * C++ capture lifetime and the runtime's RR2 callback ABI. The callback-owned
 * test object is plain C++ data, not a fake NSObject or Objective-C runtime. */
#include <Block.h>
#include <Block_private.h>
#include <atomic>
#include <pthread.h>
#include <stdexcept>
#include <stdio.h>
#include <stdlib.h>
typedef int (^IntBlock)(void);
extern "C" IntBlock block_fixture_make(int), block_fixture_copy(IntBlock);
extern "C" void block_fixture_release(IntBlock);
extern "C" int block_fixture_call(IntBlock);
extern "C" void *block_fixture_stack_class(void);
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-ownership:%d\n", __LINE__);                                     \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
struct Object {
    std::atomic<int> references{1};
    int value = 57;
} object;
typedef void *ObjectRef __attribute__((NSObject));
static std::atomic<int> retains, releases, destructs;
static std::atomic<pthread_t> final_thread;
static void retain_object(const void *pointer) {
    REQUIRE(pointer == &object);
    ++retains;
    ++object.references;
}
static void release_object(const void *pointer) {
    REQUIRE(pointer == &object && object.references.fetch_sub(1) > 1);
    ++releases;
}
static void destruct_block(const void *pointer) {
    REQUIRE(_Block_isDeallocating(pointer) && !_Block_tryRetain(pointer));
    ++destructs;
    final_thread = pthread_self();
}
struct Counts {
    std::atomic<int> live{0}, copies{0};
} counts;
struct Token {
    int value;
    Token(int n) : value(n) {
        ++counts.live;
    }
    Token(const Token &other) : value(other.value) {
        ++counts.live;
        ++counts.copies;
    }
    ~Token() {
        --counts.live;
    }
};
static IntBlock cpp_capture(void) {
    Token token(63);
    return Block_copy(^{
      return token.value;
    });
}
static IntBlock byref_cpp_capture(void) {
    __block Token token(71);
    return Block_copy(^{
      return ++token.value;
    });
}
static std::atomic<int> ready;
static std::atomic<bool> start;
static void *worker(void *argument) {
    IntBlock block = (IntBlock)argument;
    ++ready;
    while (!start.load())
        sched_yield();
    for (int i = 0; i < 800; ++i) {
        IntBlock copy = Block_copy(block);
        REQUIRE(copy == block && copy() == 57);
        REQUIRE(_Block_tryRetain((void *)copy));
        Block_release(copy);
        Block_release(copy);
    }
    Block_release(block);
    return nullptr;
}
extern "C" int main(void) {
    Block_callbacks_RR callbacks{sizeof(callbacks), retain_object, release_object, destruct_block};
    _Block_use_RR2(&callbacks);
    REQUIRE(block_fixture_stack_class() == _NSConcreteStackBlock);
    IntBlock imported = block_fixture_make(34);
    REQUIRE(imported && imported() == 34 && block_fixture_copy(imported) == imported);
    block_fixture_release(imported);
    REQUIRE(block_fixture_call(imported) == 34);
    Block_release(imported);
    IntBlock cpp = cpp_capture();
    REQUIRE(cpp && cpp() == 63 && counts.live == 1 && counts.copies >= 2);
    REQUIRE(block_fixture_copy(cpp) == cpp && counts.live == 1);
    Block_release(cpp);
    block_fixture_release(cpp);
    REQUIRE(counts.live == 0);
    IntBlock byref = byref_cpp_capture();
    REQUIRE(byref && counts.live == 1 && byref() == 72 && byref() == 73);
    Block_release(byref);
    REQUIRE(counts.live == 0);
    int expected = 87;
    IntBlock throwing = Block_copy(^{
      throw std::runtime_error("block exception");
      return expected;
    });
    try {
        block_fixture_call(throwing);
        REQUIRE(false);
    } catch (const std::runtime_error &) {
        REQUIRE(true);
    }
    Block_release(throwing);
    ObjectRef captured = &object;
    IntBlock owned = Block_copy(^{
      return ((Object *)captured)->value;
    });
    REQUIRE(owned && object.references == 2 && retains == 1 && releases == 0);
    int before = destructs;
    constexpr int threads = 6;
    pthread_t workers[threads];
    for (int i = 0; i < threads; ++i)
        REQUIRE(!pthread_create(&workers[i], nullptr, worker, (void *)Block_copy(owned)));
    while (ready != threads)
        sched_yield();
    Block_release(owned); /* Last owner will be a worker, after the start gate. */
    REQUIRE(object.references == 2);
    start = true;
    for (auto thread : workers)
        REQUIRE(!pthread_join(thread, nullptr));
    REQUIRE(retains == 1 && releases == 1 && object.references == 1);
    REQUIRE(destructs == before + 1 && final_thread != pthread_self());
    puts("blocks:cross-dylib cpp-captures exceptions rr2-ownership concurrent-last-release");
    return 0;
}
