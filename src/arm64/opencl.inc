// SPDX-License-Identifier: MIT -- ARM64 OpenCL host ICD bridge.
{"_mine_host_opencl_clGetPlatformIDs", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1001, [&] {
        using Fn = int32_t (*)(uint32_t, uint64_t *, uint32_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetPlatformIDs"));
        if (!call) { s.x[0] = uint64_t(int64_t(-1001)); return; }
        const uint32_t numEntries = uint32_t(s.x[0]);
        auto *platforms = s.x[1] ? static_cast<uint64_t *>(cpu.writable(s.x[1], size_t(numEntries) * sizeof(uint64_t))) : nullptr;
        auto *numPlatforms = outputPointer<uint32_t>(cpu, s.x[2]);
        s.x[0] = uint64_t(int64_t(call(numEntries, platforms, numPlatforms)));
    });
}},
{"_mine_host_opencl_clGetPlatformInfo", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -30, [&] {
        using Fn = int32_t (*)(uint64_t, uint32_t, size_t, void *, size_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetPlatformInfo"));
        if (!call) { s.x[0] = uint64_t(int64_t(-32)); return; }
        const size_t valueSize = size_t(s.x[2]);
        void *value = (s.x[3] && valueSize) ? cpu.writable(s.x[3], valueSize) : nullptr;
        auto *retSize = outputPointer<size_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), valueSize, value, retSize)));
    });
}},
{"_mine_host_opencl_clGetDeviceIDs", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        using Fn = int32_t (*)(uint64_t, uint64_t, uint32_t, uint64_t *, uint32_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetDeviceIDs"));
        if (!call) { s.x[0] = uint64_t(int64_t(-1)); return; }
        const uint32_t numEntries = uint32_t(s.x[2]);
        auto *devices = s.x[3] ? static_cast<uint64_t *>(cpu.writable(s.x[3], size_t(numEntries) * sizeof(uint64_t))) : nullptr;
        auto *numDevices = outputPointer<uint32_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], s.x[1], numEntries, devices, numDevices)));
    });
}},
{"_mine_host_opencl_clGetDeviceInfo", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -30, [&] {
        using Fn = int32_t (*)(uint64_t, uint32_t, size_t, void *, size_t *);
        static const auto call = reinterpret_cast<Fn>(opencl_symbol("_mine_host_opencl_clGetDeviceInfo"));
        if (!call) { s.x[0] = uint64_t(int64_t(-33)); return; }
        const size_t valueSize = size_t(s.x[2]);
        void *value = (s.x[3] && valueSize) ? cpu.writable(s.x[3], valueSize) : nullptr;
        auto *retSize = outputPointer<size_t>(cpu, s.x[4]);
        s.x[0] = uint64_t(int64_t(call(s.x[0], uint32_t(s.x[1]), valueSize, value, retSize)));
    });
}},
