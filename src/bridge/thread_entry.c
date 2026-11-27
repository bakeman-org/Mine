/* SPDX-License-Identifier: MIT */
#include "thread_entry.h"
#include <setjmp.h>
#include <unistd.h>

struct boundary {
    jmp_buf context;
    void *volatile result;
};
static _Thread_local struct boundary *current_boundary;

int mine_invoke_thread(void *(*function)(void *), void *argument, void **result) {
    struct boundary frame;
    current_boundary = &frame;
    int exited = setjmp(frame.context);
    if (!exited)
        frame.result = function(argument);
    *result = frame.result;
    current_boundary = 0;
    return exited;
}

__attribute__((noreturn)) extern void mine_jump_unixthread(uintptr_t pc, uintptr_t *stack);

void mine_invoke_unixthread(uintptr_t pc, size_t word_count, void (*setup)(uintptr_t *, void *),
                            void *context, void (*on_exit)(void *)) {
    struct boundary frame;
    uintptr_t *stack = __builtin_alloca_with_align(word_count * sizeof(uintptr_t), 128);
    setup(stack, context);
    current_boundary = &frame;
    if (!setjmp(frame.context))
        mine_jump_unixthread(pc, stack);
    current_boundary = NULL;
    on_exit(frame.result);
}

void mine_leave_thread(void *result) {
    if (!current_boundary) {
        static const char message[] =
            "{\"error\":\"thread_exit_context\",\"category\":\"unsupported\","
            "\"message\":\"pthread_exit before guest entry is not supported\"}\n";
        (void)write(2, message, sizeof(message) - 1);
        _exit(125);
    }
    current_boundary->result = result;
    longjmp(current_boundary->context, 1);
}
