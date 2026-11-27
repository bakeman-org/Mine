/* SPDX-License-Identifier: MIT */
#include <pthread/qos.h>

extern int mine_host_thread_get_qos(pthread_t, qos_class_t *, int *);
extern int mine_host_thread_set_self_qos(qos_class_t, int);
extern int mine_host_thread_set_qos(pthread_t, qos_class_t, int);
extern pthread_override_t mine_host_thread_start_qos_override(pthread_t, qos_class_t, int);
extern int mine_host_thread_end_qos_override(pthread_override_t);

int pthread_get_qos_class_np(pthread_t thread, qos_class_t *qos, int *relative) {
    return mine_host_thread_get_qos(thread, qos, relative);
}
int pthread_set_qos_class_self_np(qos_class_t qos, int relative) {
    return mine_host_thread_set_self_qos(qos, relative);
}
/* Private Foundation worker scheduling; public pthread APIs keep their ABI. */
int mine_pthread_set_qos_class_np(pthread_t thread, qos_class_t qos, int relative) {
    return mine_host_thread_set_qos(thread, qos, relative);
}
qos_class_t qos_class_self(void) {
    qos_class_t qos = QOS_CLASS_UNSPECIFIED;
    mine_host_thread_get_qos(pthread_self(), &qos, NULL);
    return qos;
}
pthread_override_t pthread_override_qos_class_start_np(pthread_t thread, qos_class_t qos, int relative) {
    return mine_host_thread_start_qos_override(thread, qos, relative);
}
int pthread_override_qos_class_end_np(pthread_override_t override) {
    return mine_host_thread_end_qos_override(override);
}
