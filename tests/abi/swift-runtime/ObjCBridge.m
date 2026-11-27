/* SPDX-License-Identifier: MIT -- actual ObjC message and ARC entry points on Swift objects. */
#include <objc/runtime.h>
#include <objc/message.h>
#include <objc/objc.h>
#include <string.h>
extern id objc_retain(id);
extern void objc_release(id);
int mine_probe_objc_roundtrip(void *raw) {
    id object=(id)raw;
    Class cls=object_getClass(object);
    const char *name=class_getName(cls);
    if (!name || !strstr(name,"Box")) return 0;
    id retained=objc_retain(object);
    id same=((id(*)(id,SEL))objc_msgSend)(retained,sel_registerName("self"));
    if(same!=object) { objc_release(retained); return 0; }
    objc_release(retained);
    return 1;
}
