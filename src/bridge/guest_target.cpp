// SPDX-License-Identifier: MIT -- process-wide execution compatibility target.
#include "guest_target.hpp"
#include "loader.hpp"
#include "../../sdk/include/mine/guest_identity.h"
#include <algorithm>
#include <atomic>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <optional>
#include <string_view>

namespace mine {
namespace {
constexpr uint32_t floor_version = 10u << 16 | 13u << 8;
constexpr uint32_t default_version = 15u << 16 | 6u << 8;
mine_guest_identity profile{};
std::string target_label;
std::atomic<bool> sealed{false};
static_assert(sizeof(mine_guest_identity) == 264);

std::optional<uint32_t> version_number(std::string_view text) {
    unsigned fields[3]{};
    for (unsigned index = 0; index < 3; ++index) {
        size_t dot = text.find('.');
        std::string_view field = text.substr(0, dot);
        if (field.empty()) return {};
        auto [end, error] = std::from_chars(field.data(), field.data() + field.size(), fields[index]);
        if (error != std::errc{} || end != field.data() + field.size() || fields[index] > (index ? 255u : 65535u))
            return {};
        if (dot == text.npos) return fields[0] << 16 | fields[1] << 8 | fields[2];
        text.remove_prefix(dot + 1);
    }
    return {};
}
void select_version(uint32_t version, uint32_t cpu) {
    if (sealed.load(std::memory_order_acquire)) throw Error("guest_target","execution target already selected","input");
    unsigned major = version >> 16, minor = version >> 8 & 255, patch = version & 255;
    bool classic = major == 10 && minor >= 13 && minor <= 15;
    bool modern = major >= 11 && major <= 15;
    bool year_numbered = major >= 26;
    if (!classic && !modern && !year_numbered)
        throw Error("guest_target","unrecognized macOS release family","input");
    profile.struct_size = sizeof(profile);
    profile.mac_major = major; profile.mac_minor = minor; profile.mac_patch = patch;
    // The nominal Darwin compatibility identity follows the release family.
    // Point releases do not identify a specific Apple kernel build.
    profile.darwin_major = classic ? minor+4 : modern ? major+9 : major-1;
    profile.darwin_minor = classic ? patch : minor;
    profile.darwin_patch = classic ? 0 : patch;
    profile.os_revision = MINE_GUEST_OSREVISION;
    // Runtime CF/OS identity follows the selected process target, not a fixed
    // Mine 10.13 profile. Values are compatibility numbers, not a claim of
    // matching a specific Apple CF build.
    if (major == 10 && minor <= 13) profile.cf_version = MINE_GUEST_CF_VERSION;
    else if (major == 10 && minor == 14) profile.cf_version = patch ? 1560.10 : 1555.10;
    else if (major == 10) profile.cf_version = 1671.15;
    else if (major == 11) profile.cf_version = 1854.00;
    else if (major == 12) profile.cf_version = 1860.00;
    else if (major == 13) profile.cf_version = 1953.00;
    else if (major == 14) profile.cf_version = 2420.00;
    else if (major == 15) profile.cf_version = 3100.00;
    else profile.cf_version = 4000.00;
    std::snprintf(profile.sysname,sizeof(profile.sysname),"Darwin");
    std::snprintf(profile.machine,sizeof(profile.machine),"%s",cpu == cpu_arm64 ? "arm64" : "x86_64");
    std::snprintf(profile.release,sizeof(profile.release),"%u.%u.%u",
                  profile.darwin_major,profile.darwin_minor,profile.darwin_patch);
    std::snprintf(profile.build,sizeof(profile.build),"Mine-%u.%u.%u",major,minor,patch);
    std::snprintf(profile.version,sizeof(profile.version),"Mine compatibility ABI %u.%u.%u; Darwin %s; %s",
                  major,minor,patch,profile.release,profile.machine);
    target_label = std::to_string(major)+"."+std::to_string(minor);
    if (patch) target_label += "."+std::to_string(patch);
    sealed.store(true,std::memory_order_release);
}
} // namespace
int copy_guest_identity(mine_guest_identity *out, uint32_t bytes) {
    if (!out || bytes != sizeof(*out)) return 22;
    if (!sealed.load(std::memory_order_acquire)) return 35;
    std::memcpy(out,&profile,sizeof(profile));
    return 0;
}
void select_guest_target(const std::string &value, uint32_t cpu) {
    auto number=version_number(value);
    uint32_t floor = cpu == cpu_arm64 ? 11u << 16 : floor_version;
    if (!number || *number < floor) throw Error("guest_target","invalid macOS deployment target: "+value,"input");
    select_version(*number,cpu);
}
void select_guest_target_for_image(uint32_t minimum_os, const std::string &bundle_minimum, uint32_t cpu) {
    if (!bundle_minimum.empty()) {
        auto number=version_number(bundle_minimum);
        if (number) minimum_os=std::max(minimum_os,*number);
    }
    uint32_t floor = cpu == cpu_arm64 ? 11u << 16 : floor_version;
    /* A real Mac reports the running system, never the application's own
     * deployment target; an image built for 10.13 still sees today's macOS on
     * real hardware. The image minimum only lifts the report above Mine's
     * default when the app demands something newer than that default. */
    select_version(std::max(minimum_os ? std::max(minimum_os,floor) : floor, default_version),cpu);
}
const char *selected_guest_target() { return target_label.c_str(); }
uintptr_t guest_target_symbol(const std::string &name) {
    return name == "_mine_host_guest_identity_copy" ? reinterpret_cast<uintptr_t>(copy_guest_identity) : 0;
}
} // namespace mine
