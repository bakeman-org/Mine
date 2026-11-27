// SPDX-License-Identifier: MIT
{"_mine_host_asr_available", [](Cpu &, State &s) {
    s.x[0] = mine_host_asr_available();
}},
{"_mine_host_asr_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_ASR_FAILED, [&] {
        s.x[0] = mine_host_asr_open(int(s.x[0]), outputPointer<uint64_t>(cpu, s.x[1]));
    });
}},
{"_mine_host_asr_step", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_ASR_FAILED, [&] {
        s.x[0] = mine_host_asr_step(s.x[0], outputPointer<uint64_t>(cpu, s.x[1]));
    });
}},
{"_mine_host_asr_copy_result", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_ASR_FAILED, [&] {
        void *bytes = s.x[2] ? cpu.writable(s.x[1], size_t(s.x[2])) : nullptr;
        s.x[0] = mine_host_asr_copy_result(s.x[0], bytes, s.x[2]);
    });
}},
{"_mine_host_asr_close", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] { mine_host_asr_close(s.x[0]); });
}},
