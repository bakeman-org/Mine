/* SPDX-License-Identifier: MIT */
#pragma once
#include <JavaScriptCore/JSBase.h>

enum {
    kJSPropertyAttributeNone = 0,
    kJSPropertyAttributeReadOnly = 1 << 1,
    kJSPropertyAttributeDontEnum = 1 << 2,
    kJSPropertyAttributeDontDelete = 1 << 3,
};
typedef unsigned JSPropertyAttributes;

#ifdef __cplusplus
extern "C" {
#endif
JSObjectRef JSObjectMake(JSContextRef context, JSClassRef objectClass, void *data);
JSObjectRef JSObjectMakeArray(JSContextRef context, size_t count, const JSValueRef arguments[],
                              JSValueRef *exception);
JSObjectRef JSObjectMakeDate(JSContextRef context, size_t count, const JSValueRef arguments[],
                             JSValueRef *exception);
JSObjectRef JSObjectMakeError(JSContextRef context, size_t count, const JSValueRef arguments[],
                              JSValueRef *exception);
JSObjectRef JSObjectMakeRegExp(JSContextRef context, size_t count, const JSValueRef arguments[],
                               JSValueRef *exception);

JSValueRef JSObjectGetPrototype(JSContextRef context, JSObjectRef object);
void JSObjectSetPrototype(JSContextRef context, JSObjectRef object, JSValueRef prototype);
bool JSObjectHasProperty(JSContextRef context, JSObjectRef object, JSStringRef property);
JSValueRef JSObjectGetProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                               JSValueRef *exception);
void JSObjectSetProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                         JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception);
bool JSObjectDeleteProperty(JSContextRef context, JSObjectRef object, JSStringRef property,
                            JSValueRef *exception);
bool JSObjectHasPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                              JSValueRef *exception);
JSValueRef JSObjectGetPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                                     JSValueRef *exception);
void JSObjectSetPropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                              JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception);
bool JSObjectDeletePropertyForKey(JSContextRef context, JSObjectRef object, JSValueRef key,
                                 JSValueRef *exception);
JSValueRef JSObjectGetPropertyAtIndex(JSContextRef context, JSObjectRef object, unsigned index,
                                      JSValueRef *exception);
void JSObjectSetPropertyAtIndex(JSContextRef context, JSObjectRef object, unsigned index,
                               JSValueRef value, JSValueRef *exception);

bool JSObjectIsFunction(JSContextRef context, JSObjectRef object);
bool JSObjectIsConstructor(JSContextRef context, JSObjectRef object);
JSValueRef JSObjectCallAsFunction(JSContextRef context, JSObjectRef object, JSObjectRef thisObject,
                                  size_t count, const JSValueRef arguments[], JSValueRef *exception);
JSObjectRef JSObjectCallAsConstructor(JSContextRef context, JSObjectRef object, size_t count,
                                      const JSValueRef arguments[], JSValueRef *exception);
#ifdef __cplusplus
}
#endif
