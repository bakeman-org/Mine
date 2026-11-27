// SPDX-License-Identifier: MIT
#include <atomic>
#include <barrier>
#include <chrono>
#include <condition_variable>
#include <future>
#include <iostream>
#include <mutex>
#include <os/lock_private.h>
#include <shared_mutex>
#include <stdexcept>
#include <thread>
#include <vector>

struct RuntimeLocks {
    os_unfair_lock lock;
    os_unfair_recursive_lock recursive;
    constexpr RuntimeLocks()
        : lock(OS_UNFAIR_LOCK_INIT), recursive(OS_UNFAIR_RECURSIVE_LOCK_INIT) {}
};
static_assert(RuntimeLocks{}.lock._os_unfair_lock_opaque == 0);
static_assert(RuntimeLocks{}.recursive.ourl_count == 0);

extern "C" int main() {
    if (!std::thread::hardware_concurrency())
        return 10;
    using namespace std::chrono_literals;
    std::mutex mutex;
    std::condition_variable condition;
    std::once_flag once;
    std::barrier start(5);
    std::atomic<int> done{0};
    int count = 0, initializations = 0;
    std::vector<std::thread> workers;
    for (int n = 0; n < 4; ++n)
        workers.emplace_back([&] {
            std::call_once(once, [&] { ++initializations; });
            start.arrive_and_wait();
            for (int i = 0; i < 100; ++i) {
                std::lock_guard lock(mutex);
                ++count;
            }
            done.fetch_add(1);
            done.notify_one();
        });
    start.arrive_and_wait();
    for (int observed = done.load(); observed != 4; observed = done.load())
        done.wait(observed);
    for (auto &worker : workers)
        worker.join();
    if (count != 400 || initializations != 1)
        return 1;
    {
        std::unique_lock lock(mutex);
        if (condition.wait_for(lock, 1ms, [] { return false; }))
            return 2;
    }
    std::shared_mutex shared;
    {
        std::unique_lock lock(shared);
        count = 42;
    }
    {
        std::shared_lock lock(shared);
        if (count != 42)
            return 3;
    }
    auto answer = std::async(std::launch::async, [] { return 42; });
    if (answer.get() != 42)
        return 4;
    auto failure =
        std::async(std::launch::async, []() -> int { throw std::runtime_error("async"); });
    try {
        (void)failure.get();
        return 5;
    } catch (const std::runtime_error &error) {
        if (std::string(error.what()) != "async")
            return 6;
    }
    std::promise<int> promise;
    auto future = promise.get_future();
    std::thread producer([&] { promise.set_value_at_thread_exit(17); });
    if (future.get() != 17)
        return 7;
    producer.join();
    std::atomic<bool> stopped{false};
    std::jthread cancellable([&](std::stop_token token) {
        while (!token.stop_requested())
            std::this_thread::yield();
        stopped = true;
    });
    cancellable.request_stop();
    cancellable.join();
    if (!stopped)
        return 8;
    auto before = std::chrono::steady_clock::now();
    std::this_thread::sleep_for(1ms);
    if (std::chrono::steady_clock::now() <= before)
        return 9;
    std::cout << "libcxx:threads barrier atomic-wait futures exceptions stop-token timeout\n";
    return 0;
}
