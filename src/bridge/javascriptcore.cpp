// SPDX-License-Identifier: MIT
#include <algorithm>
#include <array>
#include <cstdint>
#include <dlfcn.h>
#include <string>
#include <string_view>

namespace mine {
namespace {
constexpr const char *exportNames[] = {
#define MINE_JSC_EXPORT(name) #name,
#include "../../sdk/include/mine/jsc_exports.inc"
#undef MINE_JSC_EXPORT
};

struct Provider {
    void *library = nullptr;
    std::array<void *, std::size(exportNames)> functions{};
};

Provider openProvider() {
    // Select one engine for every context and value in the process. Mixing
    // symbols from the two installed ABI versions could mix their heaps.
    for (const char *soname : {"libjavascriptcoregtk-6.0.so.1", "libjavascriptcoregtk-4.1.so.0"}) {
        void *library = dlopen(soname, RTLD_LOCAL | RTLD_NOW);
        if (!library) continue;
        if (!dlsym(library, "JSGlobalContextCreate") || !dlsym(library, "JSEvaluateScript")) {
            dlclose(library);
            continue;
        }
        Provider result;
        result.library = library;
        for (size_t i = 0; i < result.functions.size(); ++i)
            result.functions[i] = dlsym(library, exportNames[i]);
        return result;
    }
    return {};
}
} // namespace

uintptr_t javascriptcore_symbol(const std::string &symbol) {
    constexpr std::string_view prefix = "_mine_host_jsc_";
    std::string_view name = symbol;
    if (!name.starts_with(prefix)) return 0;
    name.remove_prefix(prefix.size());
    auto it = std::lower_bound(std::begin(exportNames), std::end(exportNames), name,
                               [](const char *entry, std::string_view key) {
                                   return std::string_view(entry) < key;
                               });
    if (it == std::end(exportNames) || name != *it) return 0;
    // The engine can own live contexts until exit, so its handle stays loaded.
    static const Provider provider = openProvider();
    return reinterpret_cast<uintptr_t>(provider.functions[it - std::begin(exportNames)]);
}
} // namespace mine
