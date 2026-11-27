/* SPDX-License-Identifier: MIT */
#include "TaskPrivate.h"

// Reuse the executor witness the concurrency runtime records when a dispatch
// worker takes a job. Queue identity and isolation then agree on both sides.
extern "C" __attribute__((visibility("default"))) SWIFT_CC(swift)
swift::SerialExecutorRef mine_swift_dispatch_serial_executor(swift::HeapObject *queue) {
    return swift::SerialExecutorRef::forOrdinary(queue, swift::_swift_task_getDispatchQueueSerialExecutorWitnessTable());
}
