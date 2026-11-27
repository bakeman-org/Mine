/* SPDX-License-Identifier: MIT */
#include <cstdio>
#include <cstdlib>
#include <dispatch/dispatch.h>
#include <memory>
#include <pthread.h>
#include <stdexcept>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            std::fprintf(stderr, "dispatch-cxx:%d\n", __LINE__);                                   \
            std::abort();                                                                          \
        }                                                                                          \
    } while (0)
static thread_local int local_value;
struct Owner {
    dispatch_semaphore_t destroyed;
    ~Owner() {
        dispatch_semaphore_signal(destroyed);
    }
};
extern "C" int main() {
    auto queue = dispatch_queue_create("mine.cxx-capture", DISPATCH_QUEUE_SERIAL);
    auto done = dispatch_semaphore_create(0), destroyed = dispatch_semaphore_create(0);
    std::weak_ptr<Owner> weak;
    dispatch_suspend(queue);
    {
        auto owned = std::make_shared<Owner>();
        owned->destroyed = destroyed;
        weak = owned;
        local_value = 73;
        dispatch_async(queue, ^{
          CHECK(owned && local_value == 0 && !pthread_main_np());
          local_value = 17;
          try {
              throw std::runtime_error("inside callback");
          } catch (const std::runtime_error &) {
              dispatch_semaphore_signal(done);
          }
        });
    }
    CHECK(!weak.expired());
    dispatch_resume(queue);
    auto deadline = dispatch_time(0, 4 * NSEC_PER_SEC);
    CHECK(!dispatch_semaphore_wait(done, deadline));
    CHECK(!dispatch_semaphore_wait(destroyed, deadline));
    CHECK(weak.expired() && local_value == 73);
    dispatch_release(queue);
    dispatch_release(done);
    dispatch_release(destroyed);
    std::puts("dispatch:cpp-capture last-release worker-tlv local-exception");
    return 0;
}
