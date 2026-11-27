/* SPDX-License-Identifier: MIT -- Darwin 8-byte sched_param, opaque pthread. */
#include <errno.h>
#include <pthread.h>
#include <string.h>
extern int mine_host_arm64_thread_get_schedule(pthread_t,struct mine_thread_schedule *);
extern int mine_host_arm64_thread_set_schedule(pthread_t,const struct mine_thread_schedule *);
_Static_assert(sizeof(struct sched_param)==8&&sizeof(struct mine_thread_schedule)==12,"Darwin scheduling values");
int pthread_getschedparam(pthread_t thread,int *policy,struct sched_param *parameter){
    struct mine_thread_schedule value;
    int result=mine_host_arm64_thread_get_schedule(thread,&value);
    if(!result){if(policy)*policy=value.policy;if(parameter){parameter->sched_priority=value.priority;memcpy(parameter->__opaque,&value.quantum,sizeof(value.quantum));}}
    return result;
}
int pthread_setschedparam(pthread_t thread,int policy,const struct sched_param *parameter){
    if(!parameter)return EINVAL;
    struct mine_thread_schedule value={.policy=policy,.priority=parameter->sched_priority};
    memcpy(&value.quantum,parameter->__opaque,sizeof(value.quantum));
    return mine_host_arm64_thread_set_schedule(thread,&value);
}
