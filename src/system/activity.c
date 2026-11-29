/* SPDX-License-Identifier: MIT -- minimal os_activity objects. Activities are
 * opaque labels used for logging; Mine has no activity-based scheduler. */
#include <os/activity.h>
#include <stdlib.h>
#include <string.h>

struct os_activity_s {
    char *name;
    os_activity_t parent;
    os_activity_flag_t flags;
    os_activity_id_t id;
};
struct os_activity_s _os_activity_none, _os_activity_current;
static os_activity_id_t next_activity_id = 1;

os_activity_t _os_activity_create(void *dso, const char *description,
                                  os_activity_t parent, os_activity_flag_t flags) {
    (void)dso;
    struct os_activity_s *activity = calloc(1, sizeof(*activity));
    if (!activity) return NULL;
    if (description) {
        size_t length = strlen(description);
        activity->name = malloc(length + 1);
        if (!activity->name) { free(activity); return NULL; }
        memcpy(activity->name, description, length + 1);
    }
    activity->parent = parent;
    activity->flags = flags;
    activity->id = next_activity_id++;
    return activity;
}
os_activity_id_t os_activity_get_identifier(os_activity_t activity, os_activity_id_t *parent_id) {
    if (parent_id) *parent_id = activity && activity->parent ? activity->parent->id : 0;
    return activity ? activity->id : 0;
}
void os_activity_scope_enter(os_activity_t activity, os_activity_scope_state_t state) {
    if (state) { state->opaque[0] = (uint64_t)(uintptr_t)activity; state->opaque[1] = 0; }
}
void os_activity_scope_leave(os_activity_scope_state_t state) {
    if (state) { state->opaque[0] = 0; state->opaque[1] = 0; }
}
void os_activity_apply_f(os_activity_t activity, void *context, void (*function)(void *)) {
    (void)activity;
    if (function) function(context);
}
void _os_activity_label_useraction(void *dso, const char *name) {
    (void)dso; (void)name;
}
