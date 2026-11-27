// SPDX-License-Identifier: MIT
{"_mine_host_gss_import_name", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        static const auto call = reinterpret_cast<decltype(&mine_host_gss_import_name)>(
            gss_symbol("_mine_host_gss_import_name"));
        if (!s.x[3]) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(s.x[3], sizeof(uint64_t));
        const auto *name = gssInput<mine_gss_buffer>(cpu, s.x[1]);
        const auto *type = gssInput<mine_gss_oid>(cpu, s.x[2]);
        return gssCreate(cpu, s.x[3], std::integral_constant<GssHandleKind, GssHandleKind::Name>{},
                         [&](void **native) { return call(minor, name, type, native); });
    });
}},
{"_mine_host_gss_release_name", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        return releaseGss(cpu, s.x[1], minor, GSS_S_BAD_NAME,
                          std::integral_constant<GssHandleKind, GssHandleKind::Name>{});
    });
}},
{"_mine_host_gss_acquire_cred", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        static const auto call = reinterpret_cast<decltype(&mine_host_gss_acquire_cred)>(
            gss_symbol("_mine_host_gss_acquire_cred"));
        if (!s.x[5]) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(s.x[5], sizeof(uint64_t));
        const auto *name = gssHandle(cpu, s.x[1],
            std::integral_constant<GssHandleKind, GssHandleKind::Name>{});
        if (s.x[1] && !name) return GSS_S_BAD_NAME;
        const auto *mechanisms = gssInput<mine_gss_oid_set>(cpu, s.x[3]);
        auto *actual = outputPointer<uint64_t>(cpu, s.x[6]);
        auto *lifetime = outputPointer<uint32_t>(cpu, s.x[7]);
        return gssCreate(cpu, s.x[5], std::integral_constant<GssHandleKind, GssHandleKind::Credential>{},
                         [&](void **native) {
            return call(minor, name ? name->native : nullptr, uint32_t(s.x[2]), mechanisms,
                        int(s.x[4]), native, actual, lifetime);
        });
    });
}},
{"_mine_host_gss_release_cred", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        return releaseGss(cpu, s.x[1], minor, GSS_S_NO_CRED,
                          std::integral_constant<GssHandleKind, GssHandleKind::Credential>{});
    });
}},
{"_mine_host_gss_init_sec_context", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        static const auto call = reinterpret_cast<decltype(&mine_host_gss_init_sec_context)>(
            gss_symbol("_mine_host_gss_init_sec_context"));
        const auto inputAddress = stackArgument<uint64_t>(cpu, s, 0);
        const auto mechanismAddress = stackArgument<uint64_t>(cpu, s, 8);
        const auto outputAddress = stackArgument<uint64_t>(cpu, s, 16);
        const auto flagsAddress = stackArgument<uint64_t>(cpu, s, 24);
        const auto lifetimeAddress = stackArgument<uint64_t>(cpu, s, 32);
        if (!s.x[2] || !outputAddress) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(s.x[2], sizeof(uint64_t));
        cpu.writable(outputAddress, sizeof(mine_gss_buffer));
        auto *actual = outputPointer<uint64_t>(cpu, mechanismAddress);
        auto *flags = outputPointer<uint32_t>(cpu, flagsAddress);
        auto *lifetime = outputPointer<uint32_t>(cpu, lifetimeAddress);
        constexpr std::integral_constant<GssHandleKind, GssHandleKind::Context> contextKind{};
        const auto *credential = gssHandle(cpu, s.x[1],
            std::integral_constant<GssHandleKind, GssHandleKind::Credential>{});
        if (s.x[1] && !credential) return GSS_S_NO_CRED;
        const auto *name = gssHandle(cpu, s.x[3],
            std::integral_constant<GssHandleKind, GssHandleKind::Name>{});
        if (!name) return GSS_S_BAD_NAME;
        const uint64_t token = gssRead<uint64_t>(cpu, s.x[2]);
        auto *context = gssHandle(cpu, token, contextKind);
        if (token && !context) return GSS_S_NO_CONTEXT;
        const auto *type = gssInput<mine_gss_oid>(cpu, s.x[4]);
        const auto *bindings = gssInput<mine_gss_bindings>(cpu, s.x[7]);
        const auto *input = gssInput<mine_gss_buffer>(cpu, inputAddress);
        GssOutput output;
        const mine_gss_oid *nativeMechanism = nullptr;
        auto perform = [&](void **native) {
            return call(minor, credential ? credential->native : nullptr, native, name->native,
                        type, uint32_t(s.x[5]), uint32_t(s.x[6]), bindings, input,
                        actual ? &nativeMechanism : nullptr, &output.value, flags, lifetime);
        };
        uint32_t status;
        if (context) {
            status = perform(&context->native);
            if (!context->native) {
                const uint64_t cleared = 0;
                cpu.write(s.x[2], &cleared, sizeof(cleared));
                cpu.closeAsset(token, closeGssHandle<GssHandleKind::Context>);
            }
        } else {
            status = gssCreate(cpu, s.x[2], contextKind, perform);
        }
        output.copyTo(cpu, outputAddress);
        if (actual) {
            uint64_t address = 0;
            if (nativeMechanism) {
                auto oid = *nativeMechanism;
                oid.elements = reinterpret_cast<void *>(cpu.internImageString(
                    {static_cast<const char *>(oid.elements), oid.length}));
                address = cpu.internImageString({reinterpret_cast<const char *>(&oid), sizeof(oid)});
            }
            cpu.write(mechanismAddress, &address, sizeof(address));
        }
        return status;
    });
}},
{"_mine_host_gss_delete_sec_context", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        auto *destination = outputPointer<mine_gss_buffer>(cpu, s.x[2]);
        GssOutput output;
        const uint32_t status = releaseGss(cpu, s.x[1], minor, GSS_S_NO_CONTEXT,
            std::integral_constant<GssHandleKind, GssHandleKind::Context>{},
            destination ? &output.value : nullptr);
        output.copyTo(cpu, s.x[2]);
        return status;
    });
}},
{"_mine_host_gss_display_status", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        static const auto call = reinterpret_cast<decltype(&mine_host_gss_display_status)>(
            gss_symbol("_mine_host_gss_display_status"));
        auto *iteration = outputPointer<uint32_t>(cpu, s.x[4]);
        if (!iteration || !s.x[5]) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(s.x[5], sizeof(mine_gss_buffer));
        const auto *type = gssInput<mine_gss_oid>(cpu, s.x[3]);
        GssOutput output;
        const uint32_t status = call(minor, uint32_t(s.x[1]), int(s.x[2]), type, iteration, &output.value);
        output.copyTo(cpu, s.x[5]);
        return status;
    });
}},
{"_mine_host_gss_release_buffer", [](Cpu &cpu, State &s) {
    gssInvoke(cpu, s, [&](uint32_t *minor) {
        if (!s.x[1]) return GSS_S_CALL_INACCESSIBLE_WRITE;
        cpu.writable(s.x[1], sizeof(mine_gss_buffer));
        const auto buffer = gssRead<mine_gss_buffer>(cpu, s.x[1]);
        const auto address = reinterpret_cast<uintptr_t>(buffer.value);
        if (address && !cpu.process_.allocations.contains(address)) {
            *minor = EINVAL;
            return GSS_S_CALL_INACCESSIBLE_READ;
        }
        const mine_gss_buffer empty{};
        cpu.write(s.x[1], &empty, sizeof(empty));
        cpu.release(address);
        return GSS_S_COMPLETE;
    });
}},
