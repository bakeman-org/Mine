/* SPDX-License-Identifier: MIT */
#include <JavaScriptCore/JavaScript.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "JavaScriptCore check failed at line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static JSValueRef evaluate(JSContextRef context, const char *text, JSValueRef *exception) {
    JSStringRef script = JSStringCreateWithUTF8CString(text);
    JSValueRef value = JSEvaluateScript(context, script, NULL, NULL, 1, exception);
    JSStringRelease(script);
    return value;
}

int main(void) {
    JSGlobalContextRef context = JSGlobalContextCreate(NULL);
    CHECK(context);
    CHECK(JSContextGetGlobalContext(context) == context);
    JSGlobalContextRef retained = JSGlobalContextRetain(context);
    CHECK(retained == context);
    JSGlobalContextRelease(retained);

    const UniChar contextName[] = {'M', 'i', 'n', 'e', ' ', 0x5b9e, 0x73b0};
    CFStringRef cfName = CFStringCreateWithCharacters(NULL, contextName,
                                                       sizeof(contextName) / sizeof(contextName[0]));
    CHECK(cfName);
    JSStringRef name = JSStringCreateWithCFString(cfName);
    CFRelease(cfName);
    CHECK(name && JSStringGetLength(name) == 7);
    const JSChar *units = JSStringGetCharactersPtr(name);
    CHECK(units && units[5] == 0x5b9e && units[6] == 0x73b0);
    JSGlobalContextSetName(context, name);
    JSStringRef copiedName = JSGlobalContextCopyName(context);
    CHECK(JSStringIsEqual(name, copiedName));
    JSStringRelease(copiedName);
    JSStringRelease(name);

    JSValueRef number = JSValueMakeNumber(context, -4.25);
    JSValueRef boolean = JSValueMakeBoolean(context, true);
    CHECK(JSValueGetType(context, number) == kJSTypeNumber);
    CHECK(JSValueToNumber(context, number, NULL) == -4.25);
    CHECK(JSValueIsBoolean(context, boolean) && JSValueToBoolean(context, boolean));
    CHECK(JSValueIsUndefined(context, JSValueMakeUndefined(context)));
    CHECK(JSValueIsNull(context, JSValueMakeNull(context)));

    JSValueRef exception = NULL;
    JSValueRef args[] = {number, boolean};
    JSObjectRef array = JSObjectMakeArray(context, 2, args, &exception);
    CHECK(array && !exception && JSValueIsArray(context, array));
    CHECK(JSValueIsStrictEqual(context, JSObjectGetPropertyAtIndex(context, array, 0, &exception),
                               number) && !exception);
    JSObjectSetPropertyAtIndex(context, array, 1, number, &exception);
    CHECK(JSValueIsStrictEqual(context, JSObjectGetPropertyAtIndex(context, array, 1, &exception),
                               number) && !exception);

    JSStringRef json = JSValueCreateJSONString(context, array, 0, &exception);
    CHECK(json && !exception && JSStringIsEqualToUTF8CString(json, "[-4.25,-4.25]"));
    JSValueRef parsed = JSValueMakeFromJSONString(context, json);
    CHECK(parsed && JSValueIsArray(context, parsed));
    JSStringRelease(json);
    json = JSStringCreateWithUTF8CString("{{ invalid");
    CHECK(!JSValueMakeFromJSONString(context, json));
    JSStringRelease(json);

    JSObjectRef object = JSObjectMake(context, NULL, NULL);
    JSObjectRef prototype = JSObjectMake(context, NULL, NULL);
    JSObjectSetPrototype(context, object, prototype);
    CHECK(JSObjectGetPrototype(context, object) == prototype);
    JSStringRef key = JSStringCreateWithUTF8CString("visible");
    JSObjectSetProperty(context, prototype, key, number, kJSPropertyAttributeDontDelete, &exception);
    CHECK(!exception && JSObjectHasProperty(context, object, key));
    CHECK(!JSObjectDeleteProperty(context, prototype, key, &exception) && !exception);
    CHECK(JSValueToNumber(context, JSObjectGetProperty(context, object, key, &exception), NULL) ==
          -4.25 && !exception);

    JSValueRef symbol = JSValueMakeSymbol(context, key);
    CHECK(JSValueIsSymbol(context, symbol));
    JSObjectSetPropertyForKey(context, object, symbol, array, kJSPropertyAttributeNone, &exception);
    CHECK(!exception && JSObjectHasPropertyForKey(context, object, symbol, &exception));
    CHECK(JSObjectGetPropertyForKey(context, object, symbol, &exception) == array && !exception);
    CHECK(JSObjectDeletePropertyForKey(context, object, symbol, &exception) && !exception);
    CHECK(!JSObjectHasPropertyForKey(context, object, symbol, &exception) && !exception);
    JSStringRelease(key);

    JSValueRef callable = evaluate(context,
        "(function (...values) { return this.visible + values.reduce((a,b) => a+b, 0); })",
        &exception);
    JSObjectRef function = JSValueToObject(context, callable, &exception);
    CHECK(function && !exception && JSObjectIsFunction(context, function));
    JSValueRef numbers[12];
    for (size_t i = 0; i < sizeof(numbers) / sizeof(numbers[0]); ++i)
        numbers[i] = JSValueMakeNumber(context, (double)i);
    JSValueRef total = JSObjectCallAsFunction(context, function, object,
                                              sizeof(numbers) / sizeof(numbers[0]), numbers, &exception);
    CHECK(total && !exception && JSValueToNumber(context, total, NULL) == 61.75);

    JSObjectRef constructor = JSValueToObject(context,
        evaluate(context, "(class { constructor(v) { this.v = v; } })", &exception), &exception);
    CHECK(constructor && !exception && JSObjectIsConstructor(context, constructor));
    JSObjectRef instance = JSObjectCallAsConstructor(context, constructor, 1, &number, &exception);
    CHECK(instance && !exception);
    CHECK(JSValueIsInstanceOfConstructor(context, instance, constructor, &exception) && !exception);

    function = JSValueToObject(context,
        evaluate(context, "(() => { throw new Error('guest-marker'); })", &exception), &exception);
    CHECK(function && !exception && !JSObjectCallAsFunction(context, function, NULL, 0, NULL, &exception));
    CHECK(exception);
    JSStringRef message = JSValueToStringCopy(context, exception, NULL);
    CHECK(message && JSStringIsEqualToUTF8CString(message, "Error: guest-marker"));
    JSStringRelease(message);

    exception = NULL;
    JSObjectRef getter = JSValueToObject(context,
        evaluate(context, "({ get value() { throw 'property-error'; } })", &exception), &exception);
    CHECK(getter && !exception);
    key = JSStringCreateWithUTF8CString("value");
    CHECK(!JSObjectGetProperty(context, getter, key, &exception) && exception);
    message = JSValueToStringCopy(context, exception, NULL);
    CHECK(message && JSStringIsEqualToUTF8CString(message, "property-error"));
    JSStringRelease(message);
    JSStringRelease(key);

    JSGlobalContextRelease(context);
    puts("JavaScriptCore values, JSON, object properties, calls and exceptions passed");
    return 0;
}
