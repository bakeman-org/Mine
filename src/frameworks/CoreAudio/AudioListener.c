/* SPDX-License-Identifier: MIT
 * Poll live HAL values on a guest pthread. The host Pulse client never calls
 * guest function pointers, and removal waits for an active callback to finish.
 */
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CFString.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <Block.h>
typedef struct Listener {
    struct Listener *next;
    AudioObjectID object;
    AudioObjectPropertyAddress address;
    AudioObjectPropertyListenerProc callback;
    AudioObjectPropertyListenerBlock block,blockKey;
    dispatch_queue_t queue;
    void *user, *snapshot;
    UInt32 snapshot_size;
    unsigned refs;
    int removed, in_callback;
} Listener;
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed=PTHREAD_COND_INITIALIZER;
static Listener *listeners;
static pthread_t worker;
static int started;
static void release_listener(Listener *entry) {
    if(!--entry->refs){
        if(entry->block)Block_release(entry->block);
        if(entry->queue)dispatch_release(entry->queue);
        free(entry->snapshot);free(entry);
    }
}
static void *snapshot(Listener *entry,UInt32 *length) {
    UInt32 size=0;OSStatus status=AudioObjectGetPropertyDataSize(entry->object,&entry->address,0,NULL,&size);
    void *value=NULL;
    if(!status) {
        value=malloc(size?size:1);
        if(!value)return NULL;
        status=AudioObjectGetPropertyData(entry->object,&entry->address,0,NULL,&size,value);
    }
    if(!status && (entry->address.mSelector==kAudioObjectPropertyName || entry->address.mSelector==kAudioDevicePropertyDeviceUID)) {
        CFStringRef string;memcpy(&string,value,sizeof(string));free(value);
        CFIndex bytes=CFStringGetMaximumSizeForEncoding(CFStringGetLength(string),kCFStringEncodingUTF8)+1;
        value=malloc(bytes);
        if(!value){CFRelease(string);return NULL;}
        if(!CFStringGetCString(string,value,bytes,kCFStringEncodingUTF8))status=kAudioHardwareIllegalOperationError;
        else size=(UInt32)strlen(value)+1;
        CFRelease(string);
    }
    if(status)size=0;
    unsigned char *result=malloc(sizeof(status)+size);
    if(result){memcpy(result,&status,sizeof(status));if(size)memcpy(result+sizeof(status),value,size);*length=sizeof(status)+size;}
    free(value);return result;
}
static void invoke_listener(Listener *entry) {
    if (entry->block)entry->block(1,&entry->address);
    else entry->callback(entry->object,1,&entry->address,entry->user);
}
static void deliver_queued(void *context) {
    Listener *entry=context;
    pthread_mutex_lock(&lock);
    int active=!entry->removed;
    pthread_mutex_unlock(&lock);
    if (active)invoke_listener(entry);
    pthread_mutex_lock(&lock);
    release_listener(entry);
    pthread_mutex_unlock(&lock);
}
static void *poll_properties(void *unused) {
    (void)unused;
    for(;;) {
        pthread_mutex_lock(&lock);
        while(!listeners)pthread_cond_wait(&changed,&lock);
        size_t count=0;for(Listener *p=listeners;p;p=p->next)count++;
        Listener **batch=calloc(count,sizeof(*batch));
        if(!batch){pthread_mutex_unlock(&lock);usleep(500000);continue;}
        size_t i=0;for(Listener *p=listeners;p;p=p->next){p->refs++;batch[i++]=p;}
        pthread_mutex_unlock(&lock);
        for(i=0;i<count;i++) {
            Listener *p=batch[i];UInt32 size=0;void *value=snapshot(p,&size);
            pthread_mutex_lock(&lock);
            int notify=value && !p->removed && (size!=p->snapshot_size || memcmp(value,p->snapshot,size));
            if(value && !p->removed){free(p->snapshot);p->snapshot=value;p->snapshot_size=size;value=NULL;}
            p->in_callback=notify && !p->queue;
            if (notify && p->queue)++p->refs;
            pthread_mutex_unlock(&lock);
            free(value);
            if (notify && p->queue)dispatch_async_f(p->queue,p,deliver_queued);
            else if (notify)invoke_listener(p);
            pthread_mutex_lock(&lock);p->in_callback=0;pthread_cond_broadcast(&changed);release_listener(p);pthread_mutex_unlock(&lock);
        }
        free(batch);usleep(500000);
    }
    return NULL;
}
static int matches_listener(Listener *entry,AudioObjectID object,const AudioObjectPropertyAddress *address,
                            AudioObjectPropertyListenerProc callback,void *user,dispatch_queue_t queue,
                            AudioObjectPropertyListenerBlock block) {
    return entry->object==object && !memcmp(&entry->address,address,sizeof(*address)) &&
        entry->callback==callback && entry->user==user && entry->queue==queue &&
        (entry->blockKey==block || entry->block==block);
}
static OSStatus add_listener(AudioObjectID object,const AudioObjectPropertyAddress *address,
                             AudioObjectPropertyListenerProc callback,void *user,dispatch_queue_t queue,
                             AudioObjectPropertyListenerBlock block) {
    if(!address || (!callback && !block))return kAudioHardwareIllegalOperationError;
    if(!AudioObjectHasProperty(object,address))return kAudioHardwareUnknownPropertyError;
    Listener *entry=calloc(1,sizeof(*entry));if(!entry)return kAudioHardwareIllegalOperationError;
    entry->object=object;entry->address=*address;entry->callback=callback;entry->user=user;entry->refs=1;
    if (block) {
        entry->blockKey=block;entry->block=Block_copy(block);
        if (!entry->block) { free(entry);return kAudioHardwareIllegalOperationError; }
        entry->queue=queue;
        if (queue)dispatch_retain(queue);
    }
    entry->snapshot=snapshot(entry,&entry->snapshot_size);
    if(!entry->snapshot){release_listener(entry);return kAudioHardwareIllegalOperationError;}
    pthread_mutex_lock(&lock);
    for(Listener *p=listeners;p;p=p->next)
        if(matches_listener(p,object,address,callback,user,queue,block)) {
            pthread_mutex_unlock(&lock);release_listener(entry);return 0;
        }
    if(!started) {
        if(pthread_create(&worker,NULL,poll_properties,NULL)) {
            pthread_mutex_unlock(&lock);release_listener(entry);return kAudioHardwareIllegalOperationError;
        }
        pthread_detach(worker);started=1;
    }
    entry->next=listeners;listeners=entry;pthread_cond_signal(&changed);pthread_mutex_unlock(&lock);return 0;
}
static OSStatus remove_listener(AudioObjectID object,const AudioObjectPropertyAddress *address,
                                AudioObjectPropertyListenerProc callback,void *user,dispatch_queue_t queue,
                                AudioObjectPropertyListenerBlock block) {
    if(!address || (!callback && !block))return kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&lock);
    Listener **link=&listeners;
    while(*link) {
        Listener *p=*link;
        if(matches_listener(p,object,address,callback,user,queue,block)) {
            *link=p->next;p->removed=1;
            /* Keep the list reference until this caller finishes waiting. */
            while(p->in_callback && !pthread_equal(pthread_self(),worker))pthread_cond_wait(&changed,&lock);
            release_listener(p);pthread_mutex_unlock(&lock);return 0;
        }
        link=&p->next;
    }
    pthread_mutex_unlock(&lock);return kAudioHardwareIllegalOperationError;
}
OSStatus AudioObjectAddPropertyListener(AudioObjectID object,const AudioObjectPropertyAddress *address,
                                        AudioObjectPropertyListenerProc callback,void *user) {
    return add_listener(object,address,callback,user,NULL,NULL);
}
OSStatus AudioObjectRemovePropertyListener(AudioObjectID object,const AudioObjectPropertyAddress *address,
                                           AudioObjectPropertyListenerProc callback,void *user) {
    return remove_listener(object,address,callback,user,NULL,NULL);
}
OSStatus AudioObjectAddPropertyListenerBlock(AudioObjectID object,const AudioObjectPropertyAddress *address,
                                             dispatch_queue_t queue,AudioObjectPropertyListenerBlock block) {
    return add_listener(object,address,NULL,NULL,queue,block);
}
OSStatus AudioObjectRemovePropertyListenerBlock(AudioObjectID object,const AudioObjectPropertyAddress *address,
                                                dispatch_queue_t queue,AudioObjectPropertyListenerBlock block) {
    return remove_listener(object,address,NULL,NULL,queue,block);
}
