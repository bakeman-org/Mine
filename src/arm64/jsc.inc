// SPDX-License-Identifier: MIT
{"_mine_host_jsc_JSStringCreateWithCharacters", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create =
            jscFunction<void *(*)(const uint16_t *, size_t)>("JSStringCreateWithCharacters");
        const auto count = s.x[1];
        if (count > PTRDIFF_MAX / sizeof(uint16_t)) { s.x[0] = 0; return; }
        const auto *characters = count
            ? static_cast<const uint16_t *>(cpu.readable(s.x[0], count * sizeof(uint16_t))) : nullptr;
        s.x[0] = jscStringCreate(cpu, [&] { return create(characters, count); });
    });
}},
{"_mine_host_jsc_JSStringCreateWithUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create = jscFunction<void *(*)(const char *)>("JSStringCreateWithUTF8CString");
        const auto *bytes = optionalString(cpu, s.x[0]);
        s.x[0] = bytes ? jscStringCreate(cpu, [&] { return create(bytes); }) : 0;
    });
}},
{"_mine_host_jsc_JSStringRetain", [](Cpu &cpu, State &s) {
    if (auto *string = jscString(cpu, s.x[0])) ++string->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSStringRelease", [](Cpu &cpu, State &s) {
    if (auto *string = jscString(cpu, s.x[0]); string && !--string->references)
        cpu.closeAsset(s.x[0], closeJscString);
}},
{"_mine_host_jsc_JSStringGetCharactersPtr", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto characters = jscFunction<const uint16_t *(*)(void *)>("JSStringGetCharactersPtr");
        static const auto length = jscFunction<size_t (*)(void *)>("JSStringGetLength");
        auto *asset = cpu.findAsset(s.x[0], closeJscString);
        s.x[0] = 0;
        if (!asset) return;
        if (!asset->configuration) {
            const auto &string = *static_cast<JscString *>(asset->owner.get());
            const auto count = length(string.native);
            const auto *native = characters(string.native);
            if (!native || count > PTRDIFF_MAX / sizeof(uint16_t)) return;
            const auto size = count * sizeof(uint16_t);
            asset->configuration = cpu.allocate(size ? size : sizeof(uint16_t), !size);
            if (asset->configuration && size)
                cpu.write(asset->configuration, native, size);
        }
        s.x[0] = asset->configuration;
    });
}},
{"_mine_host_jsc_JSStringGetLength", [](Cpu &cpu, State &s) {
    static const auto length = jscFunction<size_t (*)(void *)>("JSStringGetLength");
    const auto *string = jscString(cpu, s.x[0]);
    s.x[0] = string ? length(string->native) : 0;
}},
{"_mine_host_jsc_JSStringGetMaximumUTF8CStringSize", [](Cpu &cpu, State &s) {
    static const auto size = jscFunction<size_t (*)(void *)>("JSStringGetMaximumUTF8CStringSize");
    const auto *string = jscString(cpu, s.x[0]);
    s.x[0] = string ? size(string->native) : 0;
}},
{"_mine_host_jsc_JSStringGetUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto copy = jscFunction<size_t (*)(void *, char *, size_t)>("JSStringGetUTF8CString");
        const auto *string = jscString(cpu, s.x[0]);
        const auto size = s.x[2];
        s.x[0] = string && size
            ? copy(string->native, static_cast<char *>(cpu.writable(s.x[1], size)), size) : 0;
    });
}},
{"_mine_host_jsc_JSStringIsEqual", [](Cpu &cpu, State &s) {
    static const auto equal = jscFunction<bool (*)(void *, void *)>("JSStringIsEqual");
    const auto *left = jscString(cpu, s.x[0]);
    const auto *right = jscString(cpu, s.x[1]);
    s.x[0] = left && right && equal(left->native, right->native);
}},
{"_mine_host_jsc_JSStringIsEqualToUTF8CString", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto equal = jscFunction<bool (*)(void *, const char *)>("JSStringIsEqualToUTF8CString");
        const auto *string = jscString(cpu, s.x[0]);
        const auto *bytes = optionalString(cpu, s.x[1]);
        s.x[0] = string && bytes && equal(string->native, bytes);
    });
}},
{"_mine_host_jsc_JSGlobalContextCreate", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create = jscFunction<void *(*)(void *)>("JSGlobalContextCreate");
        // A custom class contains callbacks and requires its own guest bridge.
        if (s.x[0]) { s.x[0] = 0; return; }
        std::unique_ptr<JscContext, decltype(&closeJscContext)> context(new JscContext, closeJscContext);
        context->native = create(nullptr);
        if (context->native)
            s.x[0] = cpu.storeAsset(context.release(), closeJscContext);
    });
}},
{"_mine_host_jsc_JSGlobalContextRetain", [](Cpu &cpu, State &s) {
    if (auto *context = jscContext(cpu, s.x[0])) ++context->references;
    else s.x[0] = 0;
}},
{"_mine_host_jsc_JSGlobalContextRelease", [](Cpu &cpu, State &s) {
    if (auto *context = jscContext(cpu, s.x[0]); context && !--context->references)
        cpu.closeAsset(s.x[0], closeJscContext);
}},
{"_mine_host_jsc_JSContextGetGlobalObject", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto global = jscFunction<void *(*)(void *)>("JSContextGetGlobalObject");
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(global(context->native), cpu.process_.nextHostHandle) : 0;
    });
}},
{"_mine_host_jsc_JSEvaluateScript", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto evaluate = jscFunction<const void *(*)(void *, void *, const void *, void *,
            int, const void **)>("JSEvaluateScript");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *script = jscString(cpu, s.x[1]);
        const auto *source = jscString(cpu, s.x[3]);
        const auto *receiver = context ? context->lookup(s.x[2]) : nullptr;
        if (!context || !script || (s.x[2] && !receiver) || (s.x[3] && !source)) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[5];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        const auto *value = evaluate(context->native, script->native, receiver,
                                     source ? source->native : nullptr, int(s.x[4]), &exception);
        jscException(cpu, *context, output, exception);
        s.x[0] = context->remember(value, cpu.process_.nextHostHandle);
    });
}},
{"_mine_host_jsc_JSCheckScriptSyntax", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto check = jscFunction<bool (*)(void *, void *, void *, int, const void **)>(
            "JSCheckScriptSyntax");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *script = jscString(cpu, s.x[1]);
        const auto *source = jscString(cpu, s.x[2]);
        if (!context || !script || (s.x[2] && !source)) { s.x[0] = 0; return; }
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = check(context->native, script->native, source ? source->native : nullptr,
                       int(s.x[3]), &exception);
        jscException(cpu, *context, output, exception);
    });
}},
{"_mine_host_jsc_JSValueGetType", [](Cpu &cpu, State &s) {
    static const auto type = jscFunction<unsigned (*)(void *, const void *)>("JSValueGetType");
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    s.x[0] = value ? type(context->native, value) : 0;
}},
{"_mine_host_jsc_JSValueToBoolean", [](Cpu &cpu, State &s) {
    static const auto boolean = jscFunction<bool (*)(void *, const void *)>("JSValueToBoolean");
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *value = context ? context->lookup(s.x[1]) : nullptr;
    s.x[0] = value && boolean(context->native, value);
}},
{"_mine_host_jsc_JSValueToNumber", [](Cpu &cpu, State &s) {
    s.v[0] = {std::bit_cast<uint64_t>(std::numeric_limits<double>::quiet_NaN()), 0};
    marshal(cpu, s, 0, [&] {
        static const auto number = jscFunction<double (*)(void *, const void *, const void **)>(
            "JSValueToNumber");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) return;
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        const double result = number(context->native, value, &exception);
        jscException(cpu, *context, output, exception);
        s.v[0] = {std::bit_cast<uint64_t>(result), 0};
    });
}},
{"_mine_host_jsc_JSValueToStringCopy", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto string = jscFunction<void *(*)(void *, const void *, const void **)>(
            "JSValueToStringCopy");
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = jscStringCreate(cpu, [&] { return string(context->native, value, &exception); });
        jscException(cpu, *context, output, exception);
    });
}},

// Public scalar values need only an opaque handle. Double parameters use
// AArch64's SIMD argument registers even when preceded by a context pointer.
#define JSC_ENTRY(name) {"_mine_host_jsc_" #name, [](Cpu &cpu, State &s) {
#define JSC_END }},
#define JSC_NATIVE(name, result, ...) \
    static const auto call = jscFunction<result (*)(__VA_ARGS__)>(#name)

JSC_ENTRY(JSContextGetGlobalContext)
    // Every admitted context is the global context; callback-only context
    // handles will require their own mapping when guest callbacks are added.
    if (!jscContext(cpu, s.x[0])) s.x[0] = 0;
JSC_END
JSC_ENTRY(JSGlobalContextCopyName)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSGlobalContextCopyName, void *, void *);
        const auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? jscStringCreate(cpu, [&] { return call(context->native); }) : 0;
    });
JSC_END
JSC_ENTRY(JSGlobalContextSetName)
    JSC_NATIVE(JSGlobalContextSetName, void, void *, void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *string = jscString(cpu, s.x[1]);
    if (context && (!s.x[1] || string)) call(context->native, string ? string->native : nullptr);
JSC_END

#define JSC_MAKE_VALUE(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *); \
            auto *context = jscContext(cpu, s.x[0]); \
            s.x[0] = context ? context->remember(call(context->native), \
                                                  cpu.process_.nextHostHandle) : 0; \
        }); \
    JSC_END
JSC_MAKE_VALUE(JSValueMakeUndefined)
JSC_MAKE_VALUE(JSValueMakeNull)
#undef JSC_MAKE_VALUE
JSC_ENTRY(JSValueMakeBoolean)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueMakeBoolean, const void *, void *, bool);
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(call(context->native, bool(s.x[1] & 1)),
                                              cpu.process_.nextHostHandle) : 0;
    });
JSC_END
JSC_ENTRY(JSValueMakeNumber)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueMakeNumber, const void *, void *, double);
        auto *context = jscContext(cpu, s.x[0]);
        s.x[0] = context ? context->remember(call(context->native, std::bit_cast<double>(s.v[0][0])),
                                              cpu.process_.nextHostHandle) : 0;
    });
JSC_END

#define JSC_MAKE_STRING_VALUE(name, optionalName) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *, void *); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *string = jscString(cpu, s.x[1]); \
            s.x[0] = context && (string || (optionalName && !s.x[1])) ? \
                context->remember(call(context->native, string ? string->native : nullptr), \
                                  cpu.process_.nextHostHandle) : 0; \
        }); \
    JSC_END
JSC_MAKE_STRING_VALUE(JSValueMakeString, false)
JSC_MAKE_STRING_VALUE(JSValueMakeSymbol, true)
JSC_MAKE_STRING_VALUE(JSValueMakeFromJSONString, false)
#undef JSC_MAKE_STRING_VALUE

#define JSC_VALUE_PREDICATE(name) \
    JSC_ENTRY(name) \
        JSC_NATIVE(name, bool, void *, const void *); \
        const auto *context = jscContext(cpu, s.x[0]); \
        const auto *value = context ? context->lookup(s.x[1]) : nullptr; \
        s.x[0] = value && call(context->native, value); \
    JSC_END
JSC_VALUE_PREDICATE(JSValueIsUndefined)
JSC_VALUE_PREDICATE(JSValueIsNull)
JSC_VALUE_PREDICATE(JSValueIsBoolean)
JSC_VALUE_PREDICATE(JSValueIsNumber)
JSC_VALUE_PREDICATE(JSValueIsString)
JSC_VALUE_PREDICATE(JSValueIsObject)
JSC_VALUE_PREDICATE(JSValueIsSymbol)
JSC_VALUE_PREDICATE(JSValueIsArray)
JSC_VALUE_PREDICATE(JSValueIsDate)
JSC_VALUE_PREDICATE(JSObjectIsFunction)
JSC_VALUE_PREDICATE(JSObjectIsConstructor)
#undef JSC_VALUE_PREDICATE

JSC_ENTRY(JSValueIsStrictEqual)
    JSC_NATIVE(JSValueIsStrictEqual, bool, void *, const void *, const void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *left = context ? context->lookup(s.x[1]) : nullptr;
    const auto *right = context ? context->lookup(s.x[2]) : nullptr;
    s.x[0] = left && right && call(context->native, left, right);
JSC_END
#define JSC_VALUE_COMPARISON(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, bool, void *, const void *, const void *, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *left = context ? context->lookup(s.x[1]) : nullptr; \
            const auto *right = context ? context->lookup(s.x[2]) : nullptr; \
            if (!left || !right) { s.x[0] = 0; return; } \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            s.x[0] = call(context->native, left, right, &exception); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_VALUE_COMPARISON(JSValueIsEqual)
JSC_VALUE_COMPARISON(JSValueIsInstanceOfConstructor)
#undef JSC_VALUE_COMPARISON

JSC_ENTRY(JSValueCreateJSONString)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueCreateJSONString, void *, void *, const void *, unsigned, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[3];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = jscStringCreate(cpu, [&] {
            return call(context->native, value, unsigned(s.x[2]), &exception);
        });
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSValueToObject)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSValueToObject, const void *, void *, const void *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *value = context ? context->lookup(s.x[1]) : nullptr;
        if (!value) { s.x[0] = 0; return; }
        const auto output = s.x[2];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = context->remember(call(context->native, value, &exception),
                                   cpu.process_.nextHostHandle);
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSObjectMake)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectMake, const void *, void *, void *, void *);
        auto *context = jscContext(cpu, s.x[0]);
        // A plain JS object has no private-data slot. Custom classes must
        // marshal their native callbacks before being accepted here.
        s.x[0] = context && !s.x[1] ?
            context->remember(call(context->native, nullptr, nullptr),
                              cpu.process_.nextHostHandle) : 0;
    });
JSC_END
#define JSC_MAKE_OBJECT(name) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, const void *, void *, size_t, const void *const *, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            JscArguments values; \
            if (!context || !values.read(cpu, *context, s.x[1], s.x[2])) { \
                s.x[0] = 0; return; \
            } \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            s.x[0] = context->remember(call(context->native, values.size(), values.data(), \
                                            &exception), cpu.process_.nextHostHandle); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_MAKE_OBJECT(JSObjectMakeArray)
JSC_MAKE_OBJECT(JSObjectMakeDate)
JSC_MAKE_OBJECT(JSObjectMakeError)
JSC_MAKE_OBJECT(JSObjectMakeRegExp)
#undef JSC_MAKE_OBJECT

JSC_ENTRY(JSObjectGetPrototype)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectGetPrototype, const void *, void *, const void *);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        s.x[0] = object ? context->remember(call(context->native, object),
                                             cpu.process_.nextHostHandle) : 0;
    });
JSC_END
JSC_ENTRY(JSObjectSetPrototype)
    JSC_NATIVE(JSObjectSetPrototype, void, void *, const void *, const void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *object = context ? context->lookup(s.x[1]) : nullptr;
    const auto *value = context ? context->lookup(s.x[2]) : nullptr;
    if (object && value) call(context->native, object, value);
JSC_END
JSC_ENTRY(JSObjectHasProperty)
    JSC_NATIVE(JSObjectHasProperty, bool, void *, const void *, void *);
    const auto *context = jscContext(cpu, s.x[0]);
    const auto *object = context ? context->lookup(s.x[1]) : nullptr;
    const auto *string = jscString(cpu, s.x[2]);
    s.x[0] = object && string && call(context->native, object, string->native);
JSC_END
#define JSC_NAMED_KEY \
    const auto *string = jscString(cpu, s.x[2]); \
    if (!string) { s.x[0] = 0; return; } \
    auto key = string->native;
#define JSC_VALUE_KEY \
    const auto *key = context->lookup(s.x[2]); \
    if (!key) { s.x[0] = 0; return; }
#define JSC_INDEX_KEY const auto key = unsigned(s.x[2]);
#define JSC_GET_PROPERTY(name, type, keySetup, result) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, result, void *, const void *, type, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *object = context ? context->lookup(s.x[1]) : nullptr; \
            if (!object) { s.x[0] = 0; return; } \
            keySetup \
            const auto output = s.x[3]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            const auto value = call(context->native, object, key, &exception); \
            s.x[0] = jscPropertyResult(*context, value, cpu.process_.nextHostHandle); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_GET_PROPERTY(JSObjectGetProperty, void *, JSC_NAMED_KEY, const void *)
JSC_GET_PROPERTY(JSObjectGetPropertyForKey, const void *, JSC_VALUE_KEY, const void *)
JSC_GET_PROPERTY(JSObjectGetPropertyAtIndex, unsigned, JSC_INDEX_KEY, const void *)
JSC_GET_PROPERTY(JSObjectDeleteProperty, void *, JSC_NAMED_KEY, bool)
JSC_GET_PROPERTY(JSObjectDeletePropertyForKey, const void *, JSC_VALUE_KEY, bool)
JSC_GET_PROPERTY(JSObjectHasPropertyForKey, const void *, JSC_VALUE_KEY, bool)
#undef JSC_GET_PROPERTY
#define JSC_SET_PROPERTY(name, type, keySetup) \
    JSC_ENTRY(name) \
        marshal(cpu, s, 0, [&] { \
            JSC_NATIVE(name, void, void *, const void *, type, const void *, unsigned, const void **); \
            auto *context = jscContext(cpu, s.x[0]); \
            const auto *object = context ? context->lookup(s.x[1]) : nullptr; \
            const auto *value = context ? context->lookup(s.x[3]) : nullptr; \
            if (!object || !value) return; \
            keySetup \
            const auto output = s.x[5]; \
            if (output) cpu.writable(output, sizeof(uint64_t)); \
            const void *exception = nullptr; \
            call(context->native, object, key, value, unsigned(s.x[4]), &exception); \
            jscException(cpu, *context, output, exception); \
        }); \
    JSC_END
JSC_SET_PROPERTY(JSObjectSetProperty, void *, JSC_NAMED_KEY)
JSC_SET_PROPERTY(JSObjectSetPropertyForKey, const void *, JSC_VALUE_KEY)
#undef JSC_SET_PROPERTY
JSC_ENTRY(JSObjectSetPropertyAtIndex)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectSetPropertyAtIndex, void, void *, const void *, unsigned, const void *,
                   const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        const auto *value = context ? context->lookup(s.x[3]) : nullptr;
        if (!object || !value) return;
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        call(context->native, object, unsigned(s.x[2]), value, &exception);
        jscException(cpu, *context, output, exception);
    });
JSC_END
#undef JSC_NAMED_KEY
#undef JSC_VALUE_KEY
#undef JSC_INDEX_KEY

JSC_ENTRY(JSObjectCallAsFunction)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectCallAsFunction, const void *, void *, const void *, const void *,
                   size_t, const void *const *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        const auto *receiver = context ? context->lookup(s.x[2]) : nullptr;
        JscArguments values;
        if (!object || (s.x[2] && !receiver) ||
            !values.read(cpu, *context, s.x[3], s.x[4])) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[5];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = context->remember(call(context->native, object, receiver,
                                       values.size(), values.data(), &exception),
                                   cpu.process_.nextHostHandle);
        jscException(cpu, *context, output, exception);
    });
JSC_END
JSC_ENTRY(JSObjectCallAsConstructor)
    marshal(cpu, s, 0, [&] {
        JSC_NATIVE(JSObjectCallAsConstructor, const void *, void *, const void *, size_t,
                   const void *const *, const void **);
        auto *context = jscContext(cpu, s.x[0]);
        const auto *object = context ? context->lookup(s.x[1]) : nullptr;
        JscArguments values;
        if (!object || !values.read(cpu, *context, s.x[2], s.x[3])) {
            s.x[0] = 0;
            return;
        }
        const auto output = s.x[4];
        if (output) cpu.writable(output, sizeof(uint64_t));
        const void *exception = nullptr;
        s.x[0] = context->remember(call(context->native, object, values.size(), values.data(),
                                       &exception), cpu.process_.nextHostHandle);
        jscException(cpu, *context, output, exception);
    });
JSC_END
#undef JSC_NATIVE
#undef JSC_END
#undef JSC_ENTRY
