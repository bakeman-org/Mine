// SPDX-License-Identifier: MIT
#include <algorithm>
#include <cstdint>
#include <dlfcn.h>
#include <iterator>
#include <string>
#include <string_view>

namespace mine {
uintptr_t ldap_symbol(const std::string &symbol) {
    constexpr std::string_view prefix = "_mine_host_ldap_";
    std::string_view name = symbol;
    if (!name.starts_with(prefix)) return 0;
    name.remove_prefix(prefix.size());
    static constexpr const char *exports[] = {
#define MINE_LDAP_EXPORT(entry) #entry,
#include "../../sdk/include/mine/ldap_exports.inc"
#undef MINE_LDAP_EXPORT
    };
    auto entry = std::lower_bound(std::begin(exports), std::end(exports), name,
                                  [](const char *candidate, std::string_view key) {
                                      return std::string_view(candidate) < key;
                                  });
    if (entry == std::end(exports) || name != *entry) return 0;
    // Keep one OpenLDAP allocation domain. Its DT_NEEDED liblber supplies
    // the BER routines and stays loaded for the lifetime of any LDAP object.
    static void *engine = []() -> void * {
        for (const char *soname : {"libldap.so.2", "libldap-2.6.so.0", "libldap-2.5.so.0"}) {
            if (void *library = dlopen(soname, RTLD_NOW | RTLD_LOCAL)) {
                if (dlsym(library, "ldap_initialize") && dlsym(library, "ber_alloc_t"))
                    return library;
                dlclose(library);
            }
        }
        return nullptr;
    }();
    return engine ? reinterpret_cast<uintptr_t>(dlsym(engine, *entry)) : 0;
}
} // namespace mine
