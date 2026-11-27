/* SPDX-License-Identifier: MIT -- own AIR metadata / SSA to SPIR-V lowering. */
#include "../include/mine_air.h"
#include "../include/mine_air_render.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <deque>
#include <functional>
#include <glslang/SPIRV/spirv.hpp11>
#include <llvm/ADT/MapVector.h>
#include <llvm/ADT/PostOrderIterator.h>
#include <llvm/ADT/SmallPtrSet.h>
#include <llvm/ADT/STLExtras.h>
#include <llvm/Analysis/AssumptionCache.h>
#include <llvm/Analysis/ConstantFolding.h>
#include <llvm/Analysis/InstructionSimplify.h>
#include <llvm/Analysis/OptimizationRemarkEmitter.h>
#include <llvm/Analysis/PostDominators.h>
#include <llvm/Analysis/LoopInfo.h>
#include <llvm/Analysis/ScalarEvolution.h>
#include <llvm/Analysis/TargetLibraryInfo.h>
#include <llvm/Analysis/TargetTransformInfo.h>
#include <llvm/Analysis/ValueTracking.h>
#include <llvm/Bitcode/BitcodeReader.h>
#include <llvm/Bitcode/BitcodeWriter.h>
#include <llvm/Support/Error.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/DiagnosticInfo.h>
#include <llvm/IR/DiagnosticPrinter.h>
#include <llvm/Linker/Linker.h>
#include <llvm/Passes/PassBuilder.h>
#include <llvm/Transforms/Scalar/StructurizeCFG.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Dominators.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/Operator.h>
#include <llvm/IR/Verifier.h>
#include <llvm/IRReader/IRReader.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/Support/SourceMgr.h>
#include <llvm/Support/raw_ostream.h>
#include <llvm/Support/xxhash.h>
#include <llvm/Transforms/Utils/BasicBlockUtils.h>
#include <llvm/Transforms/Utils/Cloning.h>
#include <llvm/Transforms/Utils/Local.h>
#include <llvm/Transforms/Utils/LoopSimplify.h>
#include <llvm/Transforms/Utils/LoopUtils.h>
#include <llvm/Transforms/Utils/UnrollLoop.h>
#include <list>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <span>
#include <spirv-tools/libspirv.h>
#include <stdexcept>
#include <string>
#include <sys/resource.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <tuple>
#include <unordered_map>
#include <vector>
using namespace llvm;
using Clock = std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
}
static uint64_t peak() {
    rusage u{};
    getrusage(RUSAGE_SELF, &u);
    return u.ru_maxrss;
}
struct Failure : std::runtime_error {
    int code;
    Failure(int c, const std::string &s) : std::runtime_error(s), code(c) {}
};
static void reject(const std::string &s) {
    throw Failure(MINE_AIR_UNSUPPORTED, s);
}
static void diag(char *out, size_t cap, const std::string &s) {
    if (cap && out) {
        size_t n = std::min(cap - 1, s.size());
        memcpy(out, s.data(), n);
        out[n] = 0;
    }
}
struct Arg {
    unsigned index = 0, binding = 0, access = 0, kind = 0, stride = 4;
    bool gid = false, image = false, constant = false, sampled = false, atomic = false;
    std::optional<spv::BuiltIn> invocation;
    Type *record = nullptr;
    Type *sharedElement = nullptr;
};
// GLSL.std.450 trigonometric operations preserve the AIR scalar/vector shape.
std::pair<unsigned,unsigned> airTrigInstruction(StringRef name,StringRef suffix) {
    if (suffix.empty() || !name.consume_front("air.") || !name.consume_back(suffix) || !name.consume_back("."))
        return {};
    name.consume_front("fast_");
    if (name=="sin") return {13,1};
    if (name=="cos") return {14,1};
    if (name=="atan2") return {25,2};
    return {};
}
struct Kernel {
    Function *fn = nullptr;
    std::string name;
    std::vector<Arg> args;
    bool fp32AllowFlush=false;
};
struct DynamicGroupSlot { uint32_t index, stride, word; };
struct Payload {
    std::vector<DynamicGroupSlot> dynamicGroup;
    std::vector<mine_metal_indirect_binding> indirectBindings;
    std::vector<uint32_t> words;
    std::vector<mine_air_binding> bindings;
    std::vector<mine_air_resource> resources;
    std::vector<mine_air_sampler> samplers;
    std::string entry;
    uint32_t local[3];
    size_t localSizeWord = 0, localConstantWord = 0;
    uint32_t flags=0,requirements=0,sharedBytes=0;
};
struct LocalSizeHash {
    size_t operator()(const std::array<uint32_t, 3> &local) const noexcept {
        uint64_t h = local[0];
        h ^= uint64_t(local[1]) * 0x9e3779b97f4a7c15ull + (h << 6) + (h >> 2);
        h ^= uint64_t(local[2]) * 0x100000001b3ull + (h << 6) + (h >> 2);
        return size_t(h ^ (h >> 32));
    }
};
struct WorkgroupCache {
    std::shared_ptr<const Payload> base;
    std::unordered_map<std::array<uint32_t, 3>, std::shared_ptr<const Payload>, LocalSizeHash> variants;
};
constexpr uint32_t kernelOptionFlags=MINE_AIR_DISPATCH_GUARD|MINE_AIR_BIND_TEXTURE_FORMATS|MINE_AIR_DISPATCH_REGIONS;
constexpr size_t maxWorkgroupVariants = 128;
struct Fingerprint {
    uint64_t a = 0, b = 0, size = 0;
    bool operator<(const Fingerprint &o) const {
        return std::tie(a, b, size) < std::tie(o.a, o.b, o.size);
    }
    bool operator==(const Fingerprint &o) const {
        return a == o.a && b == o.b && size == o.size;
    }
};
static Fingerprint hash_bytes(const void *p, size_t n) {
    auto *s = static_cast<const unsigned char *>(p);
    uint64_t a = 14695981039346656037ull, b = 0x9ae16a3b2f90404full;
    size_t i = 0;
    for (; i + 16 <= n; i += 16) {
        uint64_t w0 = 0, w1 = 0;
        memcpy(&w0, s + i, 8);
        memcpy(&w1, s + i + 8, 8);
        a = (a ^ w0) * 1099511628211ull;
        b = (b ^ w1) * 0x100000001b3ull;
    }
    for (; i < n; i++) {
        a = (a ^ s[i]) * 1099511628211ull;
        b = (b ^ s[i]) * 0x100000001b3ull;
    }
    a ^= n;
    b ^= n * 0x9e3779b97f4a7c15ull;
    return {a, b, n};
}
struct TemplateKey {
    Fingerprint fp;
    std::string name;
    uint32_t flags = 0;
    bool operator<(const TemplateKey &o) const {
        return std::tie(fp, name, flags) < std::tie(o.fp, o.name, o.flags);
    }
    bool operator==(const TemplateKey &o) const {
        return fp == o.fp && flags == o.flags && name == o.name;
    }
};
struct TemplateKeyHash {
    size_t operator()(const TemplateKey &k) const {
        size_t h = size_t(k.fp.a ^ (k.fp.b * 0x9e3779b97f4a7c15ull) ^ k.fp.size ^ k.flags);
        h ^= std::hash<std::string>{}(k.name);
        return h;
    }
};
struct CachedPayload {
    std::shared_ptr<const Payload> data;
    uint64_t lastUse = 0;
};
template <class Map>
static void evictOldest(Map &slots, size_t limit) {
    while (slots.size() >= limit) {
        auto oldest = std::min_element(slots.begin(), slots.end(),
                                       [](const auto &a, const auto &b) { return a.second.lastUse < b.second.lastUse; });
        slots.erase(oldest);
    }
}
constexpr size_t maxGlobalTemplates = 1024;
static std::mutex globalTemplatesMutex;
static std::unordered_map<TemplateKey, CachedPayload, TemplateKeyHash> globalTemplates;
static uint64_t globalTemplateClock = 0;
static std::shared_ptr<const Payload> lookupGlobal(const TemplateKey &key) {
    std::lock_guard lock(globalTemplatesMutex);
    auto it = globalTemplates.find(key);
    if (it == globalTemplates.end())
        return nullptr;
    it->second.lastUse = ++globalTemplateClock;
    return it->second.data;
}
static void admitGlobal(TemplateKey key, std::shared_ptr<const Payload> data) {
    std::lock_guard lock(globalTemplatesMutex);
    auto it = globalTemplates.find(key);
    if (it != globalTemplates.end()) {
        // Keep the admitted payload. Replacing it would not invalidate
        // retained modules (they hold their own shared_ptr), but it would
        // duplicate identical SPIR-V and is unnecessary.
        it->second.lastUse = ++globalTemplateClock;
        return;
    }
    evictOldest(globalTemplates, maxGlobalTemplates);
    globalTemplates.emplace(std::move(key), CachedPayload{std::move(data), ++globalTemplateClock});
}
struct IdentityKey {
    std::array<uint8_t, 32> id{};
    std::string name;
    uint32_t flags = 0;
    bool operator==(const IdentityKey &o) const {
        return id == o.id && flags == o.flags && name == o.name;
    }
};
struct IdentityKeyHash {
    size_t operator()(const IdentityKey &k) const {
        uint64_t a = 0, b = 0;
        memcpy(&a, k.id.data(), 8);
        memcpy(&b, k.id.data() + 8, 8);
        size_t h = size_t(a ^ b ^ (uint64_t(k.flags) * 0x9e3779b97f4a7c15ull));
        h ^= std::hash<std::string>{}(k.name);
        return h;
    }
};
static std::mutex identityMutex;
static std::unordered_map<IdentityKey, CachedPayload, IdentityKeyHash> identityTemplates;
static uint64_t identityClock = 0;
static std::shared_ptr<const Payload> loadDisk(const IdentityKey &key);
static std::shared_ptr<const Payload> lookupIdentity(const IdentityKey &key) {
    {
        std::lock_guard lock(identityMutex);
        auto it = identityTemplates.find(key);
        if (it != identityTemplates.end()) {
            it->second.lastUse = ++identityClock;
            return it->second.data;
        }
    }
    // Cross-process hit: validated SPIR-V is reused without LLVM or spvValidate.
    auto disk = loadDisk(key);
    if (!disk) return nullptr;
    std::lock_guard lock(identityMutex);
    auto it = identityTemplates.find(key);
    if (it != identityTemplates.end()) {
        it->second.lastUse = ++identityClock;
        return it->second.data;
    }
    evictOldest(identityTemplates, maxGlobalTemplates);
    identityTemplates.emplace(key, CachedPayload{disk, ++identityClock});
    return disk;
}
static bool diskCacheEnabled() {
    const char *option = std::getenv("MINE_AIR_DISK_CACHE");
    return !(option && !std::strcmp(option, "0"));
}
static std::string diskCacheDir() {
    if (const char *xdg = std::getenv("XDG_CACHE_HOME"); xdg && *xdg)
        return std::string(xdg) + "/mine/air-spirv";
    if (const char *home = std::getenv("HOME"); home && *home)
        return std::string(home) + "/.cache/mine/air-spirv";
    return {};
}
static void putU32(std::string &out, uint32_t v) { out.append(reinterpret_cast<const char *>(&v), 4); }
static void putU64(std::string &out, uint64_t v) { out.append(reinterpret_cast<const char *>(&v), 8); }
static bool takeU32(const char *&p, const char *end, uint32_t &v) {
    if (end - p < 4) return false;
    std::memcpy(&v, p, 4); p += 4; return true;
}
static bool takeU64(const char *&p, const char *end, uint64_t &v) {
    if (end - p < 8) return false;
    std::memcpy(&v, p, 8); p += 8; return true;
}
static uint64_t fnvBody(const char *p, size_t n) {
    uint64_t h = 14695981039346656037ull;
    for (size_t i = 0; i < n; ++i) h = (h ^ uint8_t(p[i])) * 1099511628211ull;
    return h;
}
static std::string diskCachePath(const IdentityKey &key) {
    auto dir = diskCacheDir();
    if (dir.empty()) return {};
    static const char *hex = "0123456789abcdef";
    std::string name;
    name.reserve(dir.size() + 80);
    name += dir;
    name += '/';
    for (auto b : key.id) { name += hex[b >> 4]; name += hex[b & 15]; }
    name += (key.flags&MINE_AIR_DISPATCH_GUARD) ? "-g" : "-p";
    if (key.flags&MINE_AIR_BIND_TEXTURE_FORMATS) name += 't';
    if (key.flags&MINE_AIR_DISPATCH_REGIONS) name += 'r';
    name += '-';
    name += std::to_string(std::hash<std::string>{}(key.name));
    name += ".airspv";
    return name;
}
static std::string serializePayload(const IdentityKey &key, const Payload &data) {
    if (data.words.size() > 8u << 20 || data.bindings.size() > 4096 || data.resources.size() > 4096 ||
        data.samplers.size() > 4096 || data.indirectBindings.size() > 159 || data.entry.size() > 1024 || data.entry != key.name)
        return {};
    std::string body;
    body.reserve(64 + data.words.size() * 4);
    putU32(body, uint32_t(data.entry.size()));
    body.append(data.entry);
    putU32(body, data.flags);
    putU32(body, data.requirements);
    putU32(body, data.local[0]); putU32(body, data.local[1]); putU32(body, data.local[2]);
    putU64(body, data.localSizeWord);
    putU64(body, data.localConstantWord);
    putU32(body, uint32_t(data.words.size()));
    body.append(reinterpret_cast<const char *>(data.words.data()), data.words.size() * 4);
    putU32(body, uint32_t(data.bindings.size()));
    if (!data.bindings.empty())
        body.append(reinterpret_cast<const char *>(data.bindings.data()), data.bindings.size() * sizeof(mine_air_binding));
    putU32(body, uint32_t(data.resources.size()));
    if (!data.resources.empty())
        body.append(reinterpret_cast<const char *>(data.resources.data()), data.resources.size() * sizeof(mine_air_resource));
    putU32(body, uint32_t(data.samplers.size()));
    if (!data.samplers.empty())
        body.append(reinterpret_cast<const char *>(data.samplers.data()), data.samplers.size() * sizeof(mine_air_sampler));
    putU32(body,uint32_t(data.dynamicGroup.size()));
    for (const auto &slot:data.dynamicGroup) {
        putU32(body,slot.index);putU32(body,slot.stride);putU32(body,slot.word);
    }
    putU32(body,data.sharedBytes);
    putU32(body,uint32_t(data.indirectBindings.size()));
    if (!data.indirectBindings.empty())
        body.append(reinterpret_cast<const char *>(data.indirectBindings.data()),
                    data.indirectBindings.size()*sizeof(mine_metal_indirect_binding));
    std::string file = "MINEAIR1";
    putU32(file, 4);
    file.append(reinterpret_cast<const char *>(key.id.data()), 32);
    file += char(key.flags>>1); // Former guard byte, extended with the texture mode.
    file.append(body);
    putU64(file, fnvBody(file.data(), file.size()));
    return file;
}
static std::shared_ptr<Payload> parseDiskPayload(const IdentityKey &key, const std::string &file) {
    if (file.size() < 8 + 4 + 32 + 1 + 8 || std::memcmp(file.data(), "MINEAIR1", 8) != 0)
        return {};
    const char *p = file.data() + 8, *end = file.data() + file.size() - 8;
    uint32_t version = 0;
    if (!takeU32(p, end, version) || version != 4 || end - p < 33)
        return {};
    if (std::memcmp(p, key.id.data(), 32) != 0 || p[32] != char(key.flags>>1))
        return {};
    uint64_t stored = 0;
    std::memcpy(&stored, end, 8);
    if (stored != fnvBody(file.data(), file.size() - 8))
        return {};
    p += 33;
    uint32_t nameLen = 0;
    if (!takeU32(p, end, nameLen) || nameLen > 1024 || size_t(end - p) < nameLen)
        return {};
    std::string entry(p, p + nameLen);
    p += nameLen;
    if (entry != key.name)
        return {};
    auto data = std::make_shared<Payload>();
    data->entry = std::move(entry);
    uint32_t words = 0, bindings = 0, resources = 0, samplers = 0;
    uint64_t localWord = 0, constantWord = 0;
    if (!takeU32(p, end, data->flags) || !takeU32(p, end, data->requirements) ||
        !takeU32(p, end, data->local[0]) || !takeU32(p, end, data->local[1]) || !takeU32(p, end, data->local[2]) ||
        !takeU64(p, end, localWord) || !takeU64(p, end, constantWord) || !takeU32(p, end, words) || words > (8u << 20) || size_t(end - p) < words * 4ull)
        return {};
    if (data->flags != key.flags)
        return {};
    data->localSizeWord = size_t(localWord);
    data->localConstantWord = size_t(constantWord);
    if (words < 3 || localWord > words - 3 || (constantWord && (words < 9 || constantWord > words - 9)))
        return {};
    data->words.resize(words);
    std::memcpy(data->words.data(), p, words * 4ull);
    p += words * 4ull;
    if (!takeU32(p, end, bindings) || bindings > 4096 || size_t(end - p) < bindings * sizeof(mine_air_binding))
        return {};
    data->bindings.resize(bindings);
    if (bindings) { std::memcpy(data->bindings.data(), p, bindings * sizeof(mine_air_binding)); p += bindings * sizeof(mine_air_binding); }
    if (!takeU32(p, end, resources) || resources > 4096 || size_t(end - p) < resources * sizeof(mine_air_resource))
        return {};
    data->resources.resize(resources);
    if (resources) { std::memcpy(data->resources.data(), p, resources * sizeof(mine_air_resource)); p += resources * sizeof(mine_air_resource); }
    if (!takeU32(p, end, samplers) || samplers > 4096 || size_t(end - p) < samplers * sizeof(mine_air_sampler))
        return {};
    data->samplers.resize(samplers);
    if (samplers) {
        std::memcpy(data->samplers.data(), p, samplers * sizeof(mine_air_sampler));
        p+=samplers*sizeof(mine_air_sampler);
    }
    uint32_t dynamicCount=0,usedSlots=0;
    if (!takeU32(p,end,dynamicCount) || dynamicCount>31) return {};
    for (unsigned i=0;i<dynamicCount;++i) {
        DynamicGroupSlot slot{};
        if (!takeU32(p,end,slot.index) || slot.index>=31 || (usedSlots&(1u<<slot.index)) ||
            !takeU32(p,end,slot.stride) || (slot.stride!=4 && slot.stride!=8 && slot.stride!=16) ||
            !takeU32(p,end,slot.word) || slot.word<3 || slot.word>=words ||
            data->words[slot.word-3]!=((4u<<16)|uint32_t(spv::Op::OpConstant)) || data->words[slot.word]!=1)
            return {};
        usedSlots|=1u<<slot.index;
        data->dynamicGroup.push_back(slot);
    }
    uint32_t indirectCount=0;
    if (!takeU32(p,end,data->sharedBytes) || !takeU32(p,end,indirectCount) || indirectCount>159 ||
        size_t(end-p)!=indirectCount*sizeof(mine_metal_indirect_binding)) return {};
    data->indirectBindings.resize(indirectCount);
    if (indirectCount) std::memcpy(data->indirectBindings.data(),p,size_t(end-p));
    return data;
}
static void mkdirParents(const std::string &dir) {
    if (dir.empty()) return;
    std::string cur;
    for (size_t i = 0; i < dir.size(); ++i) {
        cur += dir[i];
        if (dir[i] == '/' && cur.size() > 1)
            ::mkdir(cur.c_str(), 0700);
    }
    ::mkdir(dir.c_str(), 0700);
}
static std::shared_ptr<const Payload> loadDisk(const IdentityKey &key) {
    if (!diskCacheEnabled()) return {};
    auto path = diskCachePath(key);
    if (path.empty()) return {};
    int fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return {};
    struct stat st{};
    if (::fstat(fd, &st) != 0 || st.st_size < 48 || st.st_size > (16 << 20)) { ::close(fd); return {}; }
    std::string file(size_t(st.st_size), '\0');
    size_t got = 0;
    while (got < file.size()) {
        ssize_t n = ::read(fd, file.data() + got, file.size() - got);
        if (n <= 0) { ::close(fd); return {}; }
        got += size_t(n);
    }
    ::close(fd);
    auto parsed = parseDiskPayload(key, file);
    if (!parsed) ::unlink(path.c_str());
    return parsed;
}
static void storeDisk(const IdentityKey &key, const Payload &data) {
    if (!diskCacheEnabled()) return;
    auto path = diskCachePath(key);
    auto file = serializePayload(key, data);
    if (path.empty() || file.empty()) return;
    auto slash = path.rfind('/');
    if (slash != std::string::npos) mkdirParents(path.substr(0, slash));
    auto tmp = path + ".tmp.XXXXXX";
    int fd = ::mkostemp(tmp.data(),O_CLOEXEC);
    if (fd < 0) return;
    size_t put = 0;
    while (put < file.size()) {
        ssize_t n = ::write(fd, file.data() + put, file.size() - put);
        if (n <= 0) { ::close(fd); ::unlink(tmp.c_str()); return; }
        put += size_t(n);
    }
    if (::fsync(fd) != 0) { ::close(fd); ::unlink(tmp.c_str()); return; }
    ::close(fd);
    if (::rename(tmp.c_str(), path.c_str()) != 0) ::unlink(tmp.c_str());
}
static void admitIdentity(IdentityKey key, std::shared_ptr<const Payload> data) {
    bool inserted = false;
    {
        std::lock_guard lock(identityMutex);
        auto it = identityTemplates.find(key);
        if (it != identityTemplates.end()) {
            it->second.lastUse = ++identityClock;
            return;
        }
        evictOldest(identityTemplates, maxGlobalTemplates);
        identityTemplates.emplace(key, CachedPayload{data, ++identityClock});
        inserted = true;
    }
    if (inserted && data) storeDisk(key, *data);
}
static spv_result_t validateSpirv(const uint32_t *words, size_t count, std::string *text) {
    // The validator walks this module synchronously. Give each invocation its
    // own context so independent pipeline compilations can validate in parallel.
    std::unique_ptr<spv_context_t, decltype(&spvContextDestroy)> context(
        spvContextCreate(SPV_ENV_VULKAN_1_1), spvContextDestroy);
    if (!context) {
        if (text)
            *text = "SPIR-V validator context unavailable";
        return SPV_ERROR_INTERNAL;
    }
    spv_diagnostic error = nullptr;
    spv_const_binary_t binary{words, count};
    auto result = spvValidate(context.get(), &binary, &error);
    if (text)
        *text = error && error->error ? error->error : "SPIR-V validation failed";
    spvDiagnosticDestroy(error);
    return result;
}
static std::shared_ptr<Payload> specializeLocal(const Payload &base, const std::array<uint32_t, 3> &local) {
    // Patch the execution mode and, when observed by AIR, its matching vector
    // of three dedicated OpConstant literals. No ordinary shader constant aliases them.
    auto data = std::make_shared<Payload>(base);
    std::copy(local.begin(), local.end(), data->words.begin() + data->localSizeWord);
    if (data->localConstantWord)
        for (unsigned axis=0;axis<3;++axis)
            data->words[data->localConstantWord+4*axis]=local[axis];
    std::copy(local.begin(), local.end(), data->local);
    return data;
}
static mine_air_options compileOptions(const mine_air_options *options) {
    mine_air_options o{sizeof(o), 0, {8, 1, 1}};
    if (options) {
        if (options->struct_size != sizeof(o) || options->flags & ~(MINE_AIR_DISABLE_CACHE | kernelOptionFlags))
            throw Failure(MINE_AIR_INVALID, "invalid compile options version/flags");
        o = *options;
        if ((o.flags&MINE_AIR_DISPATCH_REGIONS) && !(o.flags&MINE_AIR_DISPATCH_GUARD))
            throw Failure(MINE_AIR_INVALID,"regional dispatch requires a bounds-aware AIR module");
    }
    uint64_t total = 1;
    for (auto n : o.local_size) {
        if (!n || n > 1024)
            throw Failure(MINE_AIR_INVALID, "invalid local size");
        total *= n;
    }
    if (total > 1024)
        throw Failure(MINE_AIR_INVALID, "local workgroup size exceeds1024");
    return o;
}
static std::shared_ptr<const Payload> payloadForLocal(std::shared_ptr<const Payload> base,
                                                     const std::array<uint32_t, 3> &local) {
    if (base->local[0] != local[0] || base->local[1] != local[1] || base->local[2] != local[2])
        return specializeLocal(*base, local);
    return base;
}
struct mine_air_library {
    std::unique_ptr<LLVMContext> context;
    std::unique_ptr<MemoryBuffer> input;
    std::unique_ptr<Module> ir;
    std::vector<Kernel> kernels;
    std::map<std::string,std::vector<mine_metal_indirect_binding>> indirectBindings;
    mine_air_metrics metrics{};
    std::mutex mutex;
    std::map<std::pair<size_t, uint32_t>, WorkgroupCache> cache;
    Fingerprint fingerprint;
};
struct mine_air_module {
    std::shared_ptr<const Payload> data;
    bool dispatchSized=false;
    mine_air_metrics metrics{};
};
static uint32_t number(Metadata *m, const char *what) {
    auto *c = dyn_cast_or_null<ConstantAsMetadata>(m);
    auto *i = c ? dyn_cast<ConstantInt>(c->getValue()) : nullptr;
    if (!i || i->getValue().getActiveBits() > 32)
        throw Failure(MINE_AIR_INVALID, std::string("invalid AIR integer: ") + what);
    return uint32_t(i->getZExtValue());
}
static std::string mdstr(Metadata *m) {
    auto *s = dyn_cast_or_null<MDString>(m);
    return s ? s->getString().str() : std::string();
}
#include "air_fp32_policy.inc"
static bool declaredSampler(const Function &function,const GlobalVariable &global) {
    if (global.getAddressSpace()!=2 || !global.isConstant() || !global.hasInitializer())
        return false;
    auto *metadata=function.getParent()->getNamedMetadata("air.sampler_states");
    if (!metadata) return false;
    for (const auto *entry : metadata->operands()) {
        if (entry->getNumOperands()!=2 || mdstr(entry->getOperand(0))!="air.sampler_state") continue;
        auto *reference=dyn_cast<ValueAsMetadata>(entry->getOperand(1));
        if (reference && reference->getValue()==&global) return true;
    }
    return false;
}
static std::optional<uint64_t> samplerState(const Function &function,const Value *sampler) {
    const ConstantInt *word=nullptr;
    if (auto *global=dyn_cast<GlobalVariable>(sampler)) {
        if (!declaredSampler(function,*global)) return {};
        const Constant *initial=global->getInitializer();
        word=dyn_cast<ConstantInt>(initial);
        if (auto *array=dyn_cast<ArrayType>(initial->getType());
            array && array->getNumElements()==2 && array->getElementType()->isIntegerTy(64)) {
            word=dyn_cast_or_null<ConstantInt>(initial->getAggregateElement(0u));
            auto *extension=dyn_cast_or_null<ConstantInt>(initial->getAggregateElement(1u));
            if (!extension || !extension->isZero()) return {};
        }
    } else if (auto *immediate=dyn_cast<ConstantExpr>(sampler);
               immediate && immediate->getOpcode()==Instruction::IntToPtr &&
               immediate->getType()->getPointerAddressSpace()==2) {
        word=dyn_cast<ConstantInt>(immediate->getOperand(0));
        // Older AIR uses a tagged AS2 immediate for a constexpr sampler.
        if (!word || word->getBitWidth()!=64 || !word->getValue().isNegative()) return {};
    }
    if (!word || word->getBitWidth()!=64) return {};
    return word->getZExtValue();
}
static std::optional<mine_air_sampler> decodeSampler(uint64_t word,uint32_t set,uint32_t binding) {
    auto field=[word](unsigned offset,uint64_t mask){return uint32_t((word>>offset)&mask);};
    mine_air_sampler info{set,binding,field(9,3),field(11,3),field(0,7),field(3,7),field(6,7),
                         field(15,1),field(24,0xffff),field(40,0xffff)};
    if (field(56,0x7f) || field(13,3) || field(16,15)!=8 || field(20,15) ||
        info.lod_min_half_bits || info.lod_max_half_bits>0x7bff || info.mag_filter>1 ||
        info.min_filter!=info.mag_filter || info.address_s>3 || info.address_t>3 || info.address_r>3 ||
        (info.pixel_coordinates && (info.address_s>1 || info.address_t>1))) return {};
    return info;
}
static unsigned scalar(Type *t) {
    if (t->isIntegerTy(8)) return MINE_AIR_U8;
    if (t->isIntegerTy(32))
        return MINE_AIR_U32;
    if (t->isFloatTy())
        return MINE_AIR_F32;
    if (t->isHalfTy())return MINE_AIR_F16;
    reject("unsupported scalar type (requires i8/i32/f16/f32)");
    return 0;
}
static bool recordLeaf(Type *type) {
    if (auto *vector = dyn_cast<FixedVectorType>(type)) {
        if (vector->getNumElements()!=2 && vector->getNumElements()!=4)
            return false;
        type = vector->getElementType();
    }
    return type->isIntegerTy(32) || type->isFloatTy();
}
static bool recordPadding(Type *type) {
    auto *array = dyn_cast<ArrayType>(type);
    return array && array->getElementType()->isIntegerTy(8);
}
static bool recordLayout(Type *type) {
    if (recordLeaf(type))
        return true;
    if (auto *array=dyn_cast<ArrayType>(type))
        return array->getNumElements() && array->getNumElements()<=UINT32_MAX && recordLayout(array->getElementType());
    auto *record = dyn_cast<StructType>(type);
    return record && !record->isOpaque() && !record->isPacked() &&
           llvm::any_of(record->elements(), [](Type *field) { return !recordPadding(field); }) &&
           llvm::all_of(record->elements(), [](Type *field) {
               return recordPadding(field) || recordLayout(field);
           });
}
static bool wordRecord(Type *type) {
    if (auto *record = dyn_cast<StructType>(type))
        return llvm::all_of(record->elements(), wordRecord);
    return type->isIntegerTy(32);
}
static Type *recordElement(Type *field, const ConstantInt *index) {
    if (!index || index->isNegative() || index->getValue().getActiveBits()>32)
        reject("AIR record index must be a nonnegative constant");
    const auto element=index->getZExtValue();
    if (auto *structure=dyn_cast<StructType>(field); structure && element<structure->getNumElements())
        return structure->getElementType(element);
    if (auto *array=dyn_cast<ArrayType>(field); array && element<array->getNumElements())
        return array->getElementType();
    reject("AIR record member index is out of range");
    return nullptr;
}
static const Value *extendedBufferIndex(const Value *value) {
    auto *extension = dyn_cast<CastInst>(value);
    return extension && (isa<ZExtInst>(extension)||isa<SExtInst>(extension)) && extension->getType()->isIntegerTy(64) &&
           extension->getSrcTy()->isIntegerTy(32) ? extension->getOperand(0) : nullptr;
}
static bool scalarWord(Type *type) {
    return type->isIntegerTy(32) || type->isFloatTy();
}
static ArrayType *sharedArray(const GlobalVariable &global) {
    auto *array=dyn_cast<ArrayType>(global.getValueType());
    if (global.getAddressSpace()!=3 || !global.hasLocalLinkage() || global.isConstant() ||
        !global.hasInitializer() || !isa<UndefValue>(global.getInitializer()) ||
        isa<PoisonValue>(global.getInitializer()) || !array || !array->getNumElements() ||
        !scalarWord(array->getElementType()) || global.getAlign().valueOrOne().value()>4)
        return nullptr;
    return array;
}
static void checkRecordGep(const GetElementPtrInst &gep, bool root, bool constant) {
    if (!gep.isInBounds() || !gep.getNumIndices())
        reject("AIR record GEP requires in-bounds indices");
    Value *index = gep.getOperand(1);
    if (auto *immediate = dyn_cast<ConstantInt>(index)) {
        if ((immediate->getBitWidth() != 32 && immediate->getBitWidth() != 64) ||
            immediate->isNegative() || immediate->getValue().getActiveBits() > 32 ||
            ((!root || constant) && !immediate->isZero()))
            reject("unsupported static AIR record index");
    } else if (!root || constant ||
               (!index->getType()->isIntegerTy(32) && !extendedBufferIndex(index))) {
        reject("dynamic AIR record index requires a root device buffer and i32");
    }
    Type *field = gep.getSourceElementType();
    for (unsigned n = 2; n < gep.getNumOperands(); ++n) {
        field = recordElement(field,dyn_cast<ConstantInt>(gep.getOperand(n)));
        if (recordPadding(field))
            reject("access to AIR record byte padding unsupported");
    }
}
enum class DeviceAtomic { None, Load, Store, Add, Sub, Exch, And, Or, Xor, MinU, MaxU, MinS, MaxS };
static DeviceAtomic airAtomic(const CallInst &call) {
    const auto *fn = call.getCalledFunction();
    if (!fn)
        return DeviceAtomic::None;
    auto name = fn->getName();
    if (name == "air.atomic.global.load.i32")
        return DeviceAtomic::Load;
    if (name == "air.atomic.global.store.i32")
        return DeviceAtomic::Store;
    if (name == "air.atomic.global.xchg.i32")
        return DeviceAtomic::Exch;
    if (name == "air.atomic.global.add.u.i32" || name == "air.atomic.global.add.s.i32")
        return DeviceAtomic::Add;
    if (name == "air.atomic.global.sub.u.i32" || name == "air.atomic.global.sub.s.i32")
        return DeviceAtomic::Sub;
    if (name == "air.atomic.global.and.i32")
        return DeviceAtomic::And;
    if (name == "air.atomic.global.or.i32")
        return DeviceAtomic::Or;
    if (name == "air.atomic.global.xor.i32")
        return DeviceAtomic::Xor;
    if (name == "air.atomic.global.min.u.i32")
        return DeviceAtomic::MinU;
    if (name == "air.atomic.global.max.u.i32")
        return DeviceAtomic::MaxU;
    if (name == "air.atomic.global.min.s.i32")
        return DeviceAtomic::MinS;
    if (name == "air.atomic.global.max.s.i32")
        return DeviceAtomic::MaxS;
    return DeviceAtomic::None;
}
static bool atomicHasValue(DeviceAtomic operation) {
    return operation != DeviceAtomic::None && operation != DeviceAtomic::Load;
}
static unsigned checkAirAtomic(const CallInst &call, DeviceAtomic operation) {
    unsigned orderIndex = atomicHasValue(operation) ? 2 : 1;
    bool store = operation == DeviceAtomic::Store;
    if (!call.getCalledFunction()->isDeclaration() || call.getFunctionType()->isVarArg() ||
        call.arg_size() != orderIndex + 3 ||
        (store ? !call.getType()->isVoidTy() : !call.getType()->isIntegerTy(32)) ||
        !call.getArgOperand(0)->getType()->isPointerTy() ||
        call.getArgOperand(0)->getType()->getPointerAddressSpace() != 1 ||
        (atomicHasValue(operation) && !call.getArgOperand(1)->getType()->isIntegerTy(32)))
        reject("invalid AIR device atomic signature");
    const auto *order = dyn_cast<ConstantInt>(call.getArgOperand(orderIndex));
    const auto *scope = dyn_cast<ConstantInt>(call.getArgOperand(orderIndex + 1));
    const auto *flag = dyn_cast<ConstantInt>(call.getArgOperand(orderIndex + 2));
    if (!order || !order->getType()->isIntegerTy(32) || !order->isZero() ||
        !scope || !scope->getType()->isIntegerTy(32) || !scope->equalsInt(2) ||
        !flag || !flag->getType()->isIntegerTy(1) || !flag->isOne())
        reject("unsupported AIR device atomic ordering/scope/flags");
    if (operation == DeviceAtomic::Load)
        return MINE_AIR_READ;
    if (store)
        return MINE_AIR_WRITE;
    return MINE_AIR_READ | MINE_AIR_WRITE;
}
static spv::Op deviceAtomicOpcode(DeviceAtomic operation) {
    switch (operation) {
    case DeviceAtomic::Load: return spv::Op::OpAtomicLoad;
    case DeviceAtomic::Store: return spv::Op::OpAtomicStore;
    case DeviceAtomic::Add: return spv::Op::OpAtomicIAdd;
    case DeviceAtomic::Sub: return spv::Op::OpAtomicISub;
    case DeviceAtomic::Exch: return spv::Op::OpAtomicExchange;
    case DeviceAtomic::And: return spv::Op::OpAtomicAnd;
    case DeviceAtomic::Or: return spv::Op::OpAtomicOr;
    case DeviceAtomic::Xor: return spv::Op::OpAtomicXor;
    case DeviceAtomic::MinU: return spv::Op::OpAtomicUMin;
    case DeviceAtomic::MaxU: return spv::Op::OpAtomicUMax;
    case DeviceAtomic::MinS: return spv::Op::OpAtomicSMin;
    case DeviceAtomic::MaxS: return spv::Op::OpAtomicSMax;
    case DeviceAtomic::None: reject("unsupported AIR device atomic");
    }
    return spv::Op::OpNop;
}
static bool matchesRecordSize(Type *record,const DataLayout &layout,uint64_t bytes,
                              uint32_t declaredSize,uint32_t bufferSize) {
    if (bufferSize && bufferSize<bytes) return false;
    if (!declaredSize || declaredSize==bytes) return true;
    // A fixed Metal array describes its pointee element and its full extent
    // separately. LLVM's GEP addresses the complete array, including padding.
    auto *array=dyn_cast<ArrayType>(record);
    return array && bufferSize==bytes &&
           layout.getTypeAllocSize(array->getElementType()).getFixedValue()==declaredSize;
}
// Simplification can turn a load of the first column/field into a load
// from the root pointer. Other typed GEPs still establish the record layout.
static void restoreFirstFieldAddresses(Argument &arg) {
    Type *record=nullptr;
    SmallVector<LoadInst *,4> directLoads;
    for (auto *user:arg.users()) {
        if (auto *load=dyn_cast<LoadInst>(user); load && load->getPointerOperand()==&arg)
            directLoads.push_back(load);
        auto *gep=dyn_cast<GetElementPtrInst>(user);
        if (!gep || gep->getPointerOperand()!=&arg) continue;
        Type *source=gep->getSourceElementType();
        if (!isa<StructType>(source) && !isa<ArrayType>(source)) continue;
        if (record && record!=source) return;
        record=source;
    }
    if (!record) return;
    auto *zero=ConstantInt::get(Type::getInt32Ty(arg.getContext()),0);
    for (auto *load:directLoads) {
        SmallVector<Value *,4> path{zero};
        Type *field=record;
        while (field!=load->getType()) {
            if (auto *structure=dyn_cast<StructType>(field); structure && !structure->isOpaque() && structure->getNumElements())
                field=structure->getElementType(0);
            else if (auto *array=dyn_cast<ArrayType>(field); array && array->getNumElements())
                field=array->getElementType();
            else break;
            path.push_back(zero);
        }
        if (field==load->getType() && path.size()>1) {
            auto *address=GetElementPtrInst::CreateInBounds(record,&arg,path,"first.field",load->getIterator());
            load->setOperand(0,address);
        }
    }
}
static void infer(Argument &arg, Arg &info, uint32_t declaredSize,uint32_t bufferSize,uint32_t declaredAlignment) {
    if (info.constant) restoreFirstFieldAddresses(arg);
    std::vector<Value *> todo{&arg};
    std::set<Value *> seen;
    Type *element = nullptr;
    bool usedRecord = false;
    const auto &layout = arg.getParent()->getParent()->getDataLayout();
    auto useScalar = [&](Type *t) {
        scalar(t);
        if (element && element != t)
            reject("mixed scalar buffer element types");
        element = t;
    };
    auto useValue = [&](Value *pointer, Type *type) {
        // Older typed-pointer bitcode retains no-op pointer bitcasts on a
        // bitwise copy of a float word. Keep the descriptor's element type.
        if (auto *cast=dyn_cast<BitCastInst>(pointer); cast && scalarWord(type)) {
            if (auto *address=dyn_cast<GetElementPtrInst>(cast->getOperand(0));
                address && scalarWord(address->getResultElementType())) {
                useScalar(address->getResultElementType());
                return;
            }
        }
        auto *gep = dyn_cast<GetElementPtrInst>(pointer);
        if (gep && (isa<StructType>(gep->getSourceElementType()) || isa<ArrayType>(gep->getSourceElementType()))) {
            if (!recordLeaf(type) || gep->getResultElementType() != type)
                reject("AIR buffer record load/store/atomic type disagrees with its field");
            usedRecord = true;
        } else if (pointer==&arg && info.constant && isa<FixedVectorType>(type)) {
            const uint64_t bytes=layout.getTypeAllocSize(type).getFixedValue();
            const auto alignment=layout.getABITypeAlign(type).value();
            if (!recordLeaf(type) || (info.record && info.record!=type) ||
                (declaredSize && declaredSize!=bytes) || (bufferSize && bufferSize<bytes) ||
                (declaredAlignment && declaredAlignment<alignment))
                reject("AIR constant vector load disagrees with its declared buffer layout");
            info.record=type;
            info.stride=uint32_t(bytes);
            usedRecord=true;
        } else {
            useScalar(type);
        }
    };
    while (!todo.empty()) {
        Value *v = todo.back();
        todo.pop_back();
        if (!seen.insert(v).second)
            continue;
        for (User *u : v->users()) {
            if (auto *g = dyn_cast<GetElementPtrInst>(u)) {
                if (g->getPointerOperand() != v)
                    reject("pointer used as GEP index");
                auto *source = g->getSourceElementType();
                if (isa<StructType>(source)||isa<ArrayType>(source)) {
                    Type *record=source;
                    bool root = v == &arg;
                    if (root) {
                        if ((info.record && info.record != record) || !layout.isLittleEndian() ||
                            layout.getIndexSizeInBits(g->getPointerAddressSpace()) != 64 ||
                            !recordLayout(record))
                            reject("unsupported root AIR buffer record layout");
                        uint64_t bytes = layout.getTypeAllocSize(record).getFixedValue();
                        if (bytes < 4 || bytes > UINT32_MAX || bytes % 4 ||
                            !matchesRecordSize(record,layout,bytes,declaredSize,bufferSize))
                            reject("AIR buffer record size differs from its LLVM layout");
                        info.record = record;
                        info.stride = uint32_t(bytes);
                    } else {
                        auto *parent = dyn_cast<GetElementPtrInst>(v);
                        if (!parent || parent->getResultElementType() != record)
                            reject("chained AIR record GEP does not address its parent's type");
                    }
                    checkRecordGep(*g, root, info.constant);
                } else {
                    useScalar(source);
                }
                todo.push_back(g);
            } else if (auto *cast=dyn_cast<BitCastInst>(u); cast && cast->getType()==v->getType()) {
                todo.push_back(cast);
            } else if (auto *l = dyn_cast<LoadInst>(u)) {
                if (l->getPointerOperand() != v)
                    reject("unsupported buffer use");
                if (info.constant && (l->isAtomic() || l->isVolatile()))
                    reject("AS2 constant buffer requires ordinary nonvolatile loads");
                useValue(v,l->getType());
            } else if (auto *s = dyn_cast<StoreInst>(u)) {
                if (info.constant)
                    reject("AS2 constant buffer cannot be written or stored as a pointer");
                if (s->getPointerOperand() != v)
                    reject("buffer pointer stored as data");
                useValue(v,s->getValueOperand()->getType());
            } else if (auto *call = dyn_cast<CallInst>(u); call && airAtomic(*call) != DeviceAtomic::None) {
                unsigned access = checkAirAtomic(*call,airAtomic(*call));
                if (call->getArgOperand(0) != v || info.constant || (info.access & access) != access)
                    reject("AIR atomic access violates device buffer metadata");
                info.atomic = true;
                Type *used = call->getType()->isVoidTy() ? call->getArgOperand(1)->getType() : call->getType();
                useValue(v,used);
            } else {
                reject(std::string("unsupported buffer pointer use: ") + u->getName().str());
            }
        }
    }
    if (info.record) {
        if (element || !usedRecord)
            reject("AIR record requires typed field access without scalar reinterpretation");
        info.kind = wordRecord(info.record) ? MINE_AIR_U32 : MINE_AIR_RECORD;
    } else {
        if (!element)
            reject("unused/untyped buffer argument cannot be inferred");
        info.kind = scalar(element);
        if (info.kind == MINE_AIR_U8) {
            if (declaredSize && declaredSize != 1) reject("AIR byte buffer disagrees with its declared element size");
            info.stride = 1;
        }
    }
}
static std::vector<Kernel> metadata(Module &m) {
    const auto &triple = m.getTargetTriple();
    if (!StringRef(triple.str()).starts_with("air64-apple-")) {
        auto *versions = m.getNamedMetadata("air.version");
        auto *version = versions && versions->getNumOperands() == 1 ? versions->getOperand(0) : nullptr;
        const auto &layout = m.getDataLayout();
        if (!StringRef(triple.str()).starts_with("air64_v27-apple-macosx") ||
            triple.getOS() != Triple::MacOSX || !version || version->getNumOperands() != 3 ||
            number(version->getOperand(0).get(), "AIR major") != 2 ||
            number(version->getOperand(1).get(), "AIR minor") != 7 ||
            number(version->getOperand(2).get(), "AIR patch") != 0 ||
            !layout.isLittleEndian() || layout.getPointerSizeInBits(1) != 64 ||
            layout.getPointerSizeInBits(2) != 64)
            throw Failure(MINE_AIR_INVALID, "expected AIR64 Apple target or AIR64 v27 macOS layout");
    }
    auto *list = m.getNamedMetadata("air.kernel");
    if (!list || !list->getNumOperands())
        throw Failure(MINE_AIR_INVALID, "missing nonempty air.kernel metadata");
    std::vector<Kernel> out;
    std::set<std::string> names;
    for (MDNode *n : list->operands()) {
        if (n->getNumOperands() != 3)
            throw Failure(MINE_AIR_INVALID,
                          "air.kernel record requires function, return, arguments");
        auto *value = dyn_cast_or_null<ValueAsMetadata>(n->getOperand(0).get());
        auto *f = value ? dyn_cast<Function>(value->getValue()) : nullptr;
        auto *returns = dyn_cast_or_null<MDNode>(n->getOperand(1).get());
        auto *args = dyn_cast_or_null<MDNode>(n->getOperand(2).get());
        if (!f || f->isDeclaration() || !f->getReturnType()->isVoidTy() || !returns || !args)
            throw Failure(MINE_AIR_INVALID, "invalid AIR kernel function/argument record");
        if (f->isVarArg() || returns->getNumOperands())
            reject("varargs and nonempty kernel return metadata unsupported");
        Kernel k;
        k.fn = f;
        k.name = f->getName().str();
        k.fp32AllowFlush=fp32MayFlush(*f);
        if (!names.insert(k.name).second)
            throw Failure(MINE_AIR_INVALID, "duplicate AIR kernel");
        std::set<unsigned> indices, bindings, imageBindings, sharedBindings;
        std::set<spv::BuiltIn> invocationInputs;
        for (const auto &operand : args->operands()) {
            auto *a = dyn_cast_or_null<MDNode>(operand.get());
            if (!a || a->getNumOperands() < 2)
                throw Failure(MINE_AIR_INVALID, "malformed AIR argument metadata");
            Arg arg;
            arg.index = number(a->getOperand(0).get(), "argument index");
            if (arg.index >= f->arg_size() || !indices.insert(arg.index).second)
                throw Failure(MINE_AIR_INVALID, "invalid/duplicate AIR argument index");
            auto role = mdstr(a->getOperand(1).get());
            auto operandCount = a->getNumOperands();
            bool unused = operandCount > 2 &&
                          mdstr(a->getOperand(operandCount - 1).get()) == "air.arg_unused";
            if (unused) {
                if (!f->getArg(arg.index)->use_empty())
                    throw Failure(MINE_AIR_INVALID, "AIR unused argument is referenced by the kernel");
                --operandCount;
            }
            arg.gid = role == "air.thread_position_in_grid";
            if (role=="air.threadgroup_position_in_grid") arg.invocation=spv::BuiltIn::WorkgroupId;
            if (role=="air.thread_position_in_threadgroup") arg.invocation=spv::BuiltIn::LocalInvocationId;
            if (role=="air.threads_per_grid") arg.invocation=spv::BuiltIn::GlobalSize;
            if (role=="air.threadgroups_per_grid") arg.invocation=spv::BuiltIn::NumWorkgroups;
            if (role=="air.dispatch_threads_per_threadgroup") arg.invocation=spv::BuiltIn::EnqueuedWorkgroupSize;
            if (role=="air.threads_per_threadgroup") arg.invocation=spv::BuiltIn::WorkgroupSize;
            if (role=="air.thread_index_in_threadgroup") arg.invocation=spv::BuiltIn::LocalInvocationIndex;
            if (arg.gid || arg.invocation) {
                auto *type = f->getArg(arg.index)->getType();
                if (arg.invocation==spv::BuiltIn::LocalInvocationIndex) {
                    if (!type->isIntegerTy(32)) reject("thread_index_in_threadgroup requires uint");
                } else {
                    auto *v = dyn_cast<FixedVectorType>(type);
                    if (!(type->isIntegerTy(32) || (v && v->getNumElements()>=2 && v->getNumElements()<=3 &&
                          v->getElementType()->isIntegerTy(32))))
                        reject("AIR invocation position requires uint, uint2 or uint3");
                }
                if (arg.invocation && !invocationInputs.insert(*arg.invocation).second)
                    throw Failure(MINE_AIR_INVALID,"duplicate AIR invocation built-in");
                for (unsigned i = 2; i < operandCount; ++i) {
                    auto key = mdstr(a->getOperand(i).get());
                    if (key != "air.arg_name" && key != "air.arg_type_name")
                        reject((arg.gid ? "unsupported grid-position metadata: " :
                                          "unsupported AIR thread index metadata: ") + key);
                    if (++i >= operandCount || !isa<MDString>(a->getOperand(i).get()))
                        throw Failure(MINE_AIR_INVALID, "invalid AIR thread metadata value");
                }
                if (unused && !arg.gid)
                    continue;
            } else if (role == "air.buffer" || role == "air.texture") {
                arg.image = role == "air.texture";
                auto *ptr = dyn_cast<PointerType>(f->getArg(arg.index)->getType());
                bool dynamic=!arg.image && ptr && ptr->getAddressSpace()==3;
                if (!dynamic && (!ptr ||
                    (ptr->getAddressSpace()!=1 && (arg.image || ptr->getAddressSpace()!=2))))
                    reject("texture requires AS1; buffer requires device AS1, readonly constant AS2 or threadgroup AS3");
                arg.constant = !arg.image && ptr->getAddressSpace() == 2;
                bool located = false;
                uint32_t declaredSize = 0, bufferSize = 0, alignment=0;
                std::string typeName;
                for (unsigned i = 2; i < operandCount; i++) {
                    auto key = mdstr(a->getOperand(i).get());
                    if (key == "air.location_index") {
                        if (located || i + 2 >= operandCount)
                            throw Failure(MINE_AIR_INVALID, "invalid buffer location_index");
                        arg.binding = number(a->getOperand(++i).get(), "binding");
                        if (number(a->getOperand(++i).get(), "location count") != 1)
                            reject("buffer binding arrays unsupported");
                        located = true;
                    } else if (key == "air.read")
                        arg.access |= MINE_AIR_READ;
                    else if (key == "air.write")
                        arg.access |= MINE_AIR_WRITE;
                    else if (key == "air.read_write")
                        arg.access |= MINE_AIR_READ | MINE_AIR_WRITE;
                    else if (key == "air.sample") {
                        if(!arg.image||arg.sampled)reject("invalid sampled texture access metadata");
                        arg.sampled=true;arg.access|=MINE_AIR_READ;
                    }
                    else if (key == "air.arg_name" || key == "air.arg_type_name" ||
                             key == "air.arg_type_size" || key == "air.arg_type_align_size" ||
                             key == "air.buffer_size" || key == "air.address_space" ||
                             key == "air.struct_type_info") {
                        if (++i >= operandCount)
                            throw Failure(MINE_AIR_INVALID, "missing AIR metadata value");
                        if (key == "air.arg_type_name")
                            typeName = mdstr(a->getOperand(i).get());
                        else if (key == "air.arg_type_size")
                            declaredSize = number(a->getOperand(i).get(), "buffer argument type size");
                        else if (key=="air.arg_type_align_size")
                            alignment=number(a->getOperand(i).get(),"argument element alignment");
                        else if (key == "air.buffer_size")
                            bufferSize = number(a->getOperand(i).get(), "buffer byte size");
                        else if (key == "air.address_space" &&
                                 number(a->getOperand(i).get(), "argument address space") != ptr->getAddressSpace())
                            throw Failure(MINE_AIR_INVALID, "AIR argument address space disagrees with LLVM type");
                        else if (key == "air.struct_type_info" &&
                                 (arg.image || !isa<MDNode>(a->getOperand(i).get())))
                            throw Failure(MINE_AIR_INVALID, "invalid AIR buffer structure metadata");
                    } else if (!key.empty())
                        reject("unsupported AIR buffer metadata: " + key);
                    else
                        throw Failure(MINE_AIR_INVALID, "non-string AIR buffer metadata key");
                }
                auto &resourceBindings = dynamic ? sharedBindings : (arg.image ? imageBindings : bindings);
                if (!located || !arg.access || !resourceBindings.insert(arg.binding).second)
                    throw Failure(MINE_AIR_INVALID, "missing/duplicate buffer binding or access");
                if (dynamic) {
                    if (arg.binding>=31) reject("threadgroup memory argument index exceeds 30");
                    if (f->getArg(arg.index)->use_empty()) continue;
                    auto name=StringRef(typeName);
                    Type *scalar=nullptr;
                    if (name.consume_front("float")) scalar=Type::getFloatTy(m.getContext());
                    else if (name.consume_front("uint") || name.consume_front("int")) scalar=Type::getInt32Ty(m.getContext());
                    unsigned lanes=1;
                    if (!scalar || (!name.empty() && (name.getAsInteger(10,lanes) || lanes<2 || lanes>4)))
                        reject("unsupported dynamic threadgroup memory element type");
                    arg.sharedElement=lanes==1?scalar:FixedVectorType::get(scalar,lanes);
                    arg.stride=m.getDataLayout().getTypeAllocSize(arg.sharedElement);
                    if (declaredSize!=arg.stride || alignment!=m.getDataLayout().getABITypeAlign(arg.sharedElement).value() || bufferSize)
                        reject("threadgroup memory element metadata disagrees with LLVM layout");
                    k.args.push_back(arg);
                    continue;
                }
                if (arg.image) {
                    if (unused)
                        reject("unused AIR texture metadata unsupported");
                    typeName.erase(std::remove_if(typeName.begin(), typeName.end(),
                                                  [](char c) { return c == ' ' || c == '\t'; }),
                                   typeName.end());
                    bool half=typeName=="texture2d<half,read>"||typeName=="texture2d<half,write>"||typeName=="texture2d<half,sample>";
                    if (!((arg.access == MINE_AIR_READ && (arg.sampled?(typeName=="texture2d<float,sample>"||typeName=="texture2d<half,sample>"):(typeName == "texture2d<float,read>"||typeName=="texture2d<half,read>"))) ||
                          (arg.access == MINE_AIR_WRITE && (typeName == "texture2d<float,write>"||typeName=="texture2d<half,write>"))))
                        reject("unsupported air.texture shape/type (requires nonarray, non-MS "
                               "texture2d<float/half, read/write/sample>): " +
                               typeName);
                    arg.kind = half?MINE_AIR_F16:MINE_AIR_F32;
                } else {
                    if (arg.constant && arg.access != MINE_AIR_READ)
                        reject("AS2 constant buffer requires air.read metadata");
                    // Older AIR retains source slots without air.arg_unused after
                    // optimization. A parameter with no SSA uses has no Vulkan
                    // descriptor; keep its Metal binding number reserved above.
                    auto *argument = f->getArg(arg.index);
                    if (argument->use_empty())
                        continue;
                    infer(*argument, arg, declaredSize,bufferSize,alignment);
                    if(arg.kind==MINE_AIR_F16)reject("half storage buffers require unimplemented storage16bit layout/features");
                }
            } else
                reject("unsupported AIR argument role: " + role);
            k.args.push_back(arg);
        }
        if (indices.size() != f->arg_size())
            throw Failure(MINE_AIR_INVALID, "AIR metadata does not describe every argument");
        if (std::count_if(k.args.begin(), k.args.end(), [](auto &a) { return a.gid; }) > 1)
            reject("duplicate AIR grid-position argument");
        out.push_back(std::move(k));
    }
    return out;
}
// A local function clone keeps the parsed library immutable. Only the single
// cache-miss kernel and its external declarations are copied. CFG repair and
// bounded legalization never mutate the original library.
struct NormalizedKernel {
    std::unique_ptr<Module> module;
    Kernel kernel;
};
// One entering header, one backedge and one exiting test map directly to
// OpLoopMerge. Inner loops have their own independent continue/merge targets.
static bool structuredLoop(const Loop &loop) {
    auto *header=loop.getHeader(), *latch=loop.getLoopLatch(), *exit=loop.getExitingBlock();
    return latch && loop.getUniqueExitBlock() && (exit==header || exit==latch);
}
static bool sharesOuterContinue(const Loop &loop) {
    auto *outer=loop.getParentLoop();
    return outer && outer->getLoopLatch()==loop.getUniqueExitBlock();
}
static bool needsLoopExitSplit(Function &function) {
    DominatorTree dt(function);
    LoopInfo loops(dt);
    return llvm::any_of(loops.getLoopsInPreorder(),[](Loop *loop){return sharesOuterContinue(*loop);});
}
static bool branchStructurable(Function &f) {
    DominatorTree dt(f);
    LoopInfo loops(dt);
    std::set<std::pair<BasicBlock *,BasicBlock *>> backedges;
    for(auto *loop:loops.getLoopsInPreorder()) {
        if(!structuredLoop(*loop))return false;
        backedges.emplace(loop->getLoopLatch(),loop->getHeader());
    }
    std::map<BasicBlock *, unsigned> state;
    bool supported = true;
    std::function<void(BasicBlock *)> walk = [&](BasicBlock *b) {
        if (state[b] == 1) {
            supported = false;
            return;
        }
        if (state[b] == 2)
            return;
        state[b] = 1;
        if (!isa<BranchInst>(b->getTerminator()) && !isa<ReturnInst>(b->getTerminator())) {
            supported = false;
            return;
        }
        for (auto *successor : successors(b)) {
            if (!backedges.contains({b,successor}))walk(successor);
        }
        state[b] = 2;
    };
    walk(&f.getEntryBlock());
    return supported && state.size() == f.size();
}
struct MergeGroups {
    std::map<BasicBlock *, unsigned> counts;
    std::map<BasicBlock *, BasicBlock *> merge;
    unsigned duplicates = 0;
};
static MergeGroups mergeGroups(Function &f, PostDominatorTree &pdt) {
    MergeGroups out;
    DominatorTree dt(f);
    LoopInfo loops(dt);
    for (auto &b : f) {
        BasicBlock *m=nullptr;
        auto *loop=loops.getLoopFor(&b);
        if(loop && loop->getHeader()==&b)
            m=loop->getUniqueExitBlock();
        else if (auto *br = dyn_cast<BranchInst>(b.getTerminator()); br && br->isConditional() &&
                 !(loop && loop->getExitingBlock()==&b && loop->getLoopLatch()==&b)) {
            auto *node = pdt.getNode(&b);
            m = node && node->getIDom() ? node->getIDom()->getBlock() : nullptr;
        }
        if (m) {
            out.merge[&b]=m;
            out.counts[m]++;
        }
    }
    for (auto [m, n] : out.counts)
        if (n > 1)
            out.duplicates += n - 1;
    return out;
}
static void legalizeShortLoops(Function &function) {
    const TargetLibraryInfoImpl libraryInfo(function.getParent()->getTargetTriple());
    TargetLibraryInfo tli(libraryInfo);
    TargetTransformInfo tti(function.getParent()->getDataLayout());
    while (!branchStructurable(function)) {
        DominatorTree dom(function);
        LoopInfo loops(dom);
        Loop *candidate = nullptr;
        for (auto *loop : loops.getLoopsInPreorder()) {
            if (loop->getSubLoops().empty() && loop->getNumBlocks() > 1) {
                candidate = loop;
                break;
            }
        }
        if (!candidate)
            reject("loops/backedges require a single-block or provably short natural loop");

        AssumptionCache assumptions(function);
        ScalarEvolution evolution(function,tli,assumptions,dom,loops);
        simplifyLoop(candidate,&dom,&loops,&evolution,&assumptions,nullptr,false);
        if (!candidate->getLoopPreheader() || !candidate->getLoopLatch() ||
            candidate->getLoopLatch() != candidate->getExitingBlock() ||
            !candidate->getUniqueExitBlock())
            reject("short AIR loop requires one latch and one exit");
        unsigned trip = evolution.getSmallConstantTripCount(candidate);
        if (!trip || trip > 4)
            reject("multi-block AIR loop requires a proven trip count of at most four");
        uint64_t body = 0;
        for (auto *block : candidate->blocks())
            body += block->size();
        if (function.getInstructionCount() + (trip-1)*body > 2048)
            reject("fully unrolled AIR kernel exceeds the CFG legalization budget");

        formLCSSARecursively(*candidate,dom,&loops,&evolution);
        OptimizationRemarkEmitter remarks(&function);
        UnrollLoopOptions options{};
        options.Count=trip;
        if (UnrollLoop(candidate,options,&loops,&evolution,&dom,&assumptions,&tti,&remarks,
                       true) != LoopUnrollResult::FullyUnrolled)
            reject("LLVM could not fully unroll the proven short AIR loop");
        removeUnreachableBlocks(function);
    }
}
// On a StructurizeCFG flow block, the branch predicate and a carried value
// may both be PHIs. If this predecessor always chooses the other edge, a
// value used solely by successor PHIs on the skipped edge cannot be read.
static bool isUnusedFlowIncoming(const PHINode &value, unsigned incoming) {
    auto *flow = value.getParent();
    auto *branch = dyn_cast<BranchInst>(flow->getTerminator());
    if (!branch || !branch->isConditional())
        return false;
    auto *predicate = dyn_cast<PHINode>(branch->getCondition());
    if (!predicate || predicate->getParent() != flow)
        return false;
    auto *flag = dyn_cast<ConstantInt>(
        predicate->getIncomingValueForBlock(value.getIncomingBlock(incoming)));
    if (!flag)
        return false;
    auto *taken = branch->getSuccessor(flag->isZero() ? 1 : 0);
    auto *skipped = branch->getSuccessor(flag->isZero() ? 0 : 1);
    if (taken == skipped)
        return false;
    return llvm::all_of(value.uses(), [&](const Use &use) {
        auto *consumer = dyn_cast<PHINode>(use.getUser());
        return consumer && consumer->getParent() == skipped &&
               consumer->getIncomingBlock(use) == flow;
    });
}

// Both compute and graphics structurize a private clone of the AIR function.
static void structurizeSelections(Function &fn) {
    SmallPtrSet<const PHINode *,16> originalPhis;
    for (const auto &block : fn)
        for (const auto &phi : block.phis())
            originalPhis.insert(&phi);
    FunctionAnalysisManager analyses;
    PassBuilder().registerFunctionAnalyses(analyses);
    StructurizeCFGPass().run(fn, analyses);
    for (auto &block : fn) {
        for (auto &phi : block.phis()) {
            for (unsigned i = 0; i < phi.getNumIncomingValues(); ++i) {
                if (isa<PoisonValue>(phi.getIncomingValue(i)) &&
                    (!originalPhis.contains(&phi) || isUnusedFlowIncoming(phi, i)))
                    phi.setIncomingValue(i, UndefValue::get(phi.getType()));
            }
        }
    }
}
static std::unique_ptr<NormalizedKernel> normalizeKernelCfg(const Kernel &source) {
    if (source.fn->size() == 1 && isa<ReturnInst>(source.fn->getEntryBlock().getTerminator()))
        return nullptr;
    bool needsLoopLegalization = !branchStructurable(*source.fn);
    if (needsLoopLegalization) {
        DominatorTree dom(*source.fn);
        if (LoopInfo(dom).empty())
            return nullptr; // Existing lowering diagnoses non-loop shapes.
    }
    PostDominatorTree originalPDT(*source.fn);
    if (!needsLoopLegalization && !mergeGroups(*source.fn, originalPDT).duplicates &&
        !needsLoopExitSplit(*source.fn))
        return nullptr;
    auto out = std::make_unique<NormalizedKernel>();
    out->kernel = source;
    Module *original = source.fn->getParent();
    out->module = std::make_unique<Module>("mine.local.cfg", original->getContext());
    out->module->setDataLayout(original->getDataLayout());
    out->module->setTargetTriple(original->getTargetTriple());
    auto *fn =
        Function::Create(source.fn->getFunctionType(), GlobalValue::ExternalLinkage,
                         source.fn->getAddressSpace(), source.fn->getName(), out->module.get());
    fn->copyAttributesFrom(source.fn);
    fn->setComdat(nullptr);
    out->kernel.fn = fn;
    ValueToValueMapTy mapping;
    mapping[source.fn] = fn;
    auto dest = fn->arg_begin();
    for (auto &arg : source.fn->args()) {
        dest->setName(arg.getName());
        mapping[&arg] = &*dest++;
    }
    std::set<const Value *> seen;
    std::function<void(const Value *)> globals = [&](const Value *v) {
        if (!seen.insert(v).second)
            return;
        if (auto *f = dyn_cast<Function>(v)) {
            if (mapping.count(f))
                return;
            if (!f->isDeclaration())
                reject("CFG cloning of defined helper functions is not implemented");
            auto *decl = Function::Create(f->getFunctionType(), GlobalValue::ExternalLinkage,
                                          f->getAddressSpace(), f->getName(), out->module.get());
            decl->setCallingConv(f->getCallingConv());
            decl->setAttributes(f->getAttributes());
            mapping[f] = decl;
            return;
        }
        if (mapping.count(v))
            return;
        if (auto *global=dyn_cast<GlobalVariable>(v); global && sharedArray(*global)) {
            auto *cloned=new GlobalVariable(*out->module,global->getValueType(),false,
                global->getLinkage(),UndefValue::get(global->getValueType()),global->getName(),nullptr,
                GlobalVariable::NotThreadLocal,3);
            cloned->setAlignment(global->getAlign());
            mapping[global]=cloned;
            return;
        }
        if (isa<GlobalValue>(v))
            reject("CFG cloning requires argument resources; global variables/aliases unsupported");
        if (auto *c = dyn_cast<Constant>(v))
            for (auto &operand : c->operands())
                globals(operand.get());
    };
    for (auto &block : *source.fn) for (auto &i : block) {
        if (auto *call=dyn_cast<CallInst>(&i);call && call->arg_size()>=7 && call->arg_size()<=9 &&
            call->getCalledFunction() && (call->getCalledFunction()->getName()=="air.sample_texture_2d.v4f32" ||
             call->getCalledFunction()->getName()=="air.sample_texture_2d.v4f16")) {
            if (auto *global=dyn_cast<GlobalVariable>(call->getArgOperand(1));
                global && declaredSampler(*source.fn,*global) && !mapping.count(global)) {
                auto *initial=global->getInitializer();
                auto *array=dyn_cast<ArrayType>(initial->getType());
                if (!(isa<ConstantInt>(initial) && initial->getType()->isIntegerTy(64)) &&
                    !(array && array->getNumElements()==2 && array->getElementType()->isIntegerTy(64) &&
                      isa_and_nonnull<ConstantInt>(initial->getAggregateElement(0u)) &&
                      isa_and_nonnull<ConstantInt>(initial->getAggregateElement(1u))))
                    reject("CFG clone requires an integer constexpr sampler initializer");
                auto *cloned=new GlobalVariable(*out->module,global->getValueType(),true,
                    GlobalValue::InternalLinkage,initial,global->getName(),nullptr,
                    GlobalVariable::NotThreadLocal,2);
                mapping[global]=cloned;
                auto &context=out->module->getContext();
                out->module->getOrInsertNamedMetadata("air.sampler_states")->addOperand(
                    MDNode::get(context,{MDString::get(context,"air.sampler_state"),ValueAsMetadata::get(cloned)}));
            }
        }
        for (auto &operand : i.operands()) globals(operand.get());
    }
    SmallVector<ReturnInst *, 8> returns;
    CloneFunctionInto(fn, source.fn, mapping, CloneFunctionChangeType::DifferentModule, returns);
    std::string verify;
    raw_string_ostream verifier(verify);
    if (verifyModule(*out->module, &verifier))
        reject("local CFG clone failed LLVM verification: " + verifier.str());
    if (needsLoopLegalization)
        legalizeShortLoops(*fn);
    // A nested loop must merge inside its enclosing loop construct. The
    // enclosing continue target starts a distinct SPIR-V construct, so give
    // an inner exit that lands directly there its own merge block.
    while(needsLoopExitSplit(*fn)) {
        DominatorTree dt(*fn);
        LoopInfo loops(dt);
        for(auto *loop:loops.getLoopsInPreorder())if(sharesOuterContinue(*loop)) {
            auto *exit=loop->getUniqueExitBlock();
            SmallVector<BasicBlock *,4> innerPredecessors;
            for(auto *p:predecessors(exit))if(loop->contains(p))innerPredecessors.push_back(p);
            SplitBlockPredecessors(exit,innerPredecessors,".mine.exit",static_cast<DomTreeUpdater *>(nullptr));
            break;
        }
    }
    bool usedStructurizer = false;
    while (true) {
        DominatorTree dt(*fn);
        PostDominatorTree pdt(*fn);
        auto groups = mergeGroups(*fn, pdt);
        if (!groups.duplicates)
            break;
        BasicBlock *header = nullptr, *merge = nullptr;
        unsigned depth = 0;
        // Function order is the deterministic tie-break, never pointer order.
        for (auto &b : *fn) {
            auto it = groups.merge.find(&b);
            if (it == groups.merge.end() || groups.counts[it->second] < 2)
                continue;
            bool nested = false;
            for (auto &other : *fn)
                if (&other != &b && groups.merge.count(&other) &&
                    groups.merge.at(&other) == it->second && dt.dominates(&other, &b)) {
                    nested = true;
                    break;
                }
            unsigned level = dt.getNode(&b)->getLevel();
            if (nested && (!header || level > depth)) {
                header = &b;
                merge = it->second;
                depth = level;
            }
        }
        if (!header)
            reject(
                "shared merge is not a nested dominance region (CFG structuring not implemented)");
        std::set<BasicBlock *> all, selected;
        for (auto *pred : predecessors(merge)) {
            all.insert(pred);
            if (dt.dominates(header, pred))
                selected.insert(pred);
        }
        if (selected.empty() || selected.size() == all.size())
            reject("shared merge needs a proper inner predecessor region");
        SmallVector<BasicBlock *, 8> preds;
        for (auto &b : *fn)
            if (selected.count(&b))
                preds.push_back(&b);
        auto *inner = SplitBlockPredecessors(merge, preds, ".mine.inner",
                                             static_cast<DomTreeUpdater *>(nullptr));
        // SplitBlockPredecessors rewrites all selected edges and PHI incoming
        // values, introducing inner PHIs when necessary. Recompute analyses:
        // preserving a stale postdominator tree would silently choose bad merges.
        PostDominatorTree after(*fn);
        auto updated = mergeGroups(*fn, after);
        if (!updated.merge.contains(header) || updated.merge.at(header) != inner) {
            // A path traverses a sibling selection before reaching this join.
            // Splitting a predecessor alone cannot make that path structured.
            if (usedStructurizer)
                reject("inner region is not dominance-closed after CFG structurization");
            usedStructurizer = true;
            structurizeSelections(*fn);
            if (!branchStructurable(*fn)) legalizeShortLoops(*fn);
            continue;
        }
        if (updated.duplicates >= groups.duplicates)
            reject("CFG split did not reduce shared selection merges");
    }
    verify.clear();
    if (verifyModule(*out->module, &verifier))
        reject("structured kernel failed LLVM verification: " + verifier.str());
    return out;
}
// Sections follow SPIR-V logical layout. This emitter writes words directly;
// neither GLSL, textual SPIR-V, nor filesystem intermediates are generated.
struct Words {
    uint32_t next = 1;
    std::vector<uint32_t> cap, extensions, imports, memory, entry, debug, annotations, types, globals, functions;
    uint32_t id() {
        return next++;
    }
    static void op(std::vector<uint32_t> &s, spv::Op code, std::span<const uint32_t> a) {
        s.push_back(uint32_t((a.size() + 1) << 16) | uint32_t(code));
        s.insert(s.end(), a.begin(), a.end());
    }
    static void op(std::vector<uint32_t> &s, spv::Op code, std::initializer_list<uint32_t> a) {
        op(s, code, std::span<const uint32_t>(a.begin(), a.size()));
    }
    static std::vector<uint32_t> string(const std::string &s) {
        std::vector<uint32_t> v((s.size() + 4) / 4);
        memcpy(v.data(), s.c_str(), s.size() + 1);
        return v;
    }
    size_t entryOffset() const {
        return 5 + cap.size() + extensions.size() + imports.size() + memory.size();
    }
    std::vector<uint32_t> finish() {
        std::vector<uint32_t> out{0x07230203, 0x00010300, 0, next, 0};
        const auto sections = {&cap, &extensions, &imports, &memory, &entry,
                               &debug, &annotations, &types, &globals, &functions};
        size_t wordCount = out.size();
        for (auto *section : sections)
            wordCount += section->size();
        out.reserve(wordCount);
        for (auto *section : sections)
            out.insert(out.end(), section->begin(), section->end());
        return out;
    }
};
static bool observedLane(const Value*v,unsigned lane,std::set<std::pair<const Value*,unsigned>>&seen){
    if(!seen.emplace(v,lane).second)return false;
    for(auto*user:v->users()){
        if(auto*shuffle=dyn_cast<ShuffleVectorInst>(user)){
            unsigned width=cast<FixedVectorType>(v->getType())->getNumElements();
            for(unsigned out=0;out<shuffle->getShuffleMask().size();out++){
                int selected=shuffle->getMaskValue(out);
                bool uses=(shuffle->getOperand(0)==v&&selected==int(lane))||(shuffle->getOperand(1)==v&&selected==int(width+lane));
                if(uses&&observedLane(shuffle,out,seen))return true;
            }
        }else if(auto*insert=dyn_cast<InsertElementInst>(user)){
            auto*index=dyn_cast<ConstantInt>(insert->getOperand(2));
            if(insert->getOperand(0)!=v||!index)return true;
            if(index->getZExtValue()!=lane&&observedLane(insert,lane,seen))return true;
        }else if(auto*extract=dyn_cast<ExtractElementInst>(user)){
            auto*index=dyn_cast<ConstantInt>(extract->getIndexOperand());
            if(!index||index->getZExtValue()==lane){if(!extract->use_empty())return true;}
        }else if(auto*instruction=dyn_cast<Instruction>(user)){
            // Only these instructions are lane-preserving. Unknown calls,
            // stores, reductions, casts and observable uses remain strict.
            bool elementwise=isa<BinaryOperator>(instruction)||isa<UnaryOperator>(instruction)||isa<FCmpInst>(instruction)||isa<ICmpInst>(instruction)||isa<SelectInst>(instruction)||isa<PHINode>(instruction);
            auto*result=dyn_cast<FixedVectorType>(instruction->getType());
            if(elementwise&&result&&lane<result->getNumElements()){
                if(observedLane(instruction,lane,seen))return true;
            }else return true;
        }else return true;
    }
    return false;
}
struct Lower {
    const Kernel &k;
    const bool formatIndependentImages;
    Words w;
    uint32_t tVoid, tBool, tU32, tS32, tF32, tV3, tFn, fn, gidVar, gidValue;
    std::unordered_map<const Value *, uint32_t> values;
    std::unordered_map<const BasicBlock *, uint32_t> labels, merges;
    std::map<const BasicBlock *, std::pair<uint32_t,uint32_t>> loopMerges;
    std::map<std::pair<uint32_t, uint32_t>, uint32_t> constants;
    struct Buffer {
        Arg arg;
        uint32_t var, elementPointer;
    };
    std::map<unsigned, Buffer> buffers;
    struct Image {
        Arg arg;
        uint32_t var, value;
    };
    std::map<unsigned, Image> images;
    std::map<spv::BuiltIn,uint32_t> invocationVariables;
    uint32_t nominalGroupSize=0;
    uint32_t tF16=0, tStorageU8=0, glsl=0;
    bool fp32Flush=false;
    bool imageQuery=false;
    bool formatlessImageWrite=false;
    std::map<std::pair<uint32_t,spv::ImageFormat>,std::pair<uint32_t,uint32_t>> imageTypes;
    struct Sampler {mine_air_sampler info;uint32_t var;};
    std::map<uint64_t,Sampler>samplers;
    uint32_t samplerType=0,samplerPointer=0;
    std::map<uint32_t,uint32_t>sampledTypes;
    bool usesSampledImage(const Arg &a) const {
        return a.sampled || (formatIndependentImages && a.access==MINE_AIR_READ);
    }
    auto imageKey(const Arg &a) const {
        const uint32_t sampled=usesSampledImage(a) ? 1u : 2u;
        auto format=spv::ImageFormat::Unknown;
        if (sampled==2 && !formatIndependentImages)
            format=a.kind==MINE_AIR_F16 ? spv::ImageFormat::Rgba16f : spv::ImageFormat::Rgba32f;
        return std::pair(sampled,format);
    }
    std::map<std::pair<uint32_t, unsigned>, uint32_t> vectorTypes;
    std::unordered_map<const Value *, uint32_t> vectorConstants;
    std::unordered_map<const Value *, unsigned> pointerOwner;
    std::unordered_map<const Value *,uint32_t> scalarOffsets;
    std::unordered_map<const Value *,Type *> sharedPointers;
    std::map<uint32_t,uint32_t> workgroupPointerTypes;
    std::map<ArrayType *,uint32_t> workgroupArrayTypes;
    struct DynamicAddress { unsigned index; uint32_t offset; };
    struct SharedArgument { const Arg *arg; uint32_t variable; };
    std::map<unsigned,SharedArgument> sharedArguments;
    std::unordered_map<const Value *,DynamicAddress> dynamicAddresses;
    std::vector<DynamicGroupSlot> dynamicGroup;
    uint32_t sharedBytes=0;
    bool usesBarrier=false;
    struct RecordType {
        uint32_t type;
        std::vector<uint32_t> members;
    };
    std::map<StructType *, RecordType> recordTypes;
    std::map<ArrayType *, uint32_t> arrayTypes;
    std::map<uint32_t, uint32_t> storagePointers;
    std::map<std::pair<uint32_t, uint32_t>, uint32_t> blockTypes;
    std::vector<BasicBlock *> order;
    size_t localSizeWord = 0, localConstantWord = 0;
    explicit Lower(const Kernel &kernel,bool bindTextureFormats)
        : k(kernel),formatIndependentImages(bindTextureFormats) {
        tVoid = w.id();
        tBool = w.id();
        tU32 = w.id();
        tS32 = w.id();
        tF32 = w.id();
        tV3 = w.id();
        tFn = w.id();
        fn = w.id();
        gidVar = w.id();
        gidValue = w.id();
    }
    #include "air_half_division.inc"
    #include "air_integer_half.inc"
    #include "air_sample_half.inc"
    #include "air_fp32_flush.inc"
    uint32_t halfType(){
        if(tF16)return tF16;
        tF16=w.id();Words::op(w.types,spv::Op::OpTypeFloat,{tF16,16});
        for(auto capability:{spv::Capability::Float16,spv::Capability::DenormPreserve,spv::Capability::SignedZeroInfNanPreserve,spv::Capability::RoundingModeRTE})Words::op(w.cap,spv::Op::OpCapability,{uint32_t(capability)});
        Words::op(w.extensions,spv::Op::OpExtension,Words::string("SPV_KHR_float_controls"));
        for(uint32_t width:{16u,32u})for(auto mode:{spv::ExecutionMode::DenormPreserve,spv::ExecutionMode::SignedZeroInfNanPreserve,spv::ExecutionMode::RoundingModeRTE}){
            if(width==32&&mode==spv::ExecutionMode::DenormPreserve&&fp32Flush)continue;
            Words::op(w.entry,spv::Op::OpExecutionMode,{fn,uint32_t(mode),width});
        }
        return tF16;
    }
    bool requiresFloat32Denorm() {
        // Default to requiring f32 preservation for every operation that can
        // inspect/compute an f32 value. Only bit-preserving transport and the
        // already admitted half<->float conversions are exempt. Half values
        // widen to normal f32 (the smallest is 2^-24); every f32 subnormal
        // narrows to signed half zero with RTE, whether preserved or flushed.
        // SignedZeroInfNanPreserve32 and RTE32 remain mandatory in both cases.
        auto f32=[](Type*t){return t->getScalarType()->isFloatTy();};
        for (BasicBlock *block : order) for (Instruction &i : *block) {
            bool touches=f32(i.getType());
            for (Value *operand : i.operands()) touches|=f32(operand->getType());
            if(!touches)continue;
            switch(i.getOpcode()){
            case Instruction::Load: case Instruction::Store:
            case Instruction::PHI: case Instruction::Select:
            case Instruction::ExtractElement: case Instruction::InsertElement:
            case Instruction::ShuffleVector: case Instruction::BitCast:
                continue; // SPIR-V bit-preserving instructions.
            case Instruction::FPTrunc: case Instruction::FPExt: {
                auto*from=i.getOperand(0)->getType()->getScalarType();
                auto*to=i.getType()->getScalarType();
                if((from->isHalfTy()&&to->isFloatTy())||(from->isFloatTy()&&to->isHalfTy()))continue;
                return true;
            }
            default: break;
            }
            if(auto*call=dyn_cast<CallInst>(&i))if(call->getCalledFunction()&&
                call->getCalledFunction()->getName()=="air.sample_texture_2d.v4f16"){
                // Texture filtering is fixed-function sampling, not f32 shader
                // arithmetic. Its temporary f32 result immediately narrows to
                // half; f32 subnormals all map to signed half zero. Arithmetic
                // used to construct coordinates is analyzed separately above.
                continue;
            }
            if(auto*call=dyn_cast<CallInst>(&i))if(call->arg_size()==1){
                auto*from=call->getArgOperand(0)->getType();auto*to=call->getType();
                auto*function=call->getCalledFunction();
                if(function&&lanes(from)==lanes(to)&&
                   ((from->getScalarType()->isHalfTy()&&to->getScalarType()->isFloatTy())||
                    (from->getScalarType()->isFloatTy()&&to->getScalarType()->isHalfTy()))&&
                   function->getName()=="air.convert.f."+floatSuffix(to)+".f."+floatSuffix(from))continue;
            }
            return true; // Arithmetic, comparison, image-f32 or unknown uses.
        }
        return false;
    }
    uint32_t bufferType(const Arg &arg) {
        if (arg.record) return storageType(arg.record);
        if (arg.kind != MINE_AIR_U8) return arg.kind == MINE_AIR_F32 ? tF32 : tU32;
        if (!tStorageU8) {
            tStorageU8 = w.id();
            Words::op(w.cap, spv::Op::OpCapability, {uint32_t(spv::Capability::StorageBuffer8BitAccess)});
            Words::op(w.extensions, spv::Op::OpExtension, Words::string("SPV_KHR_8bit_storage"));
            Words::op(w.types, spv::Op::OpTypeInt, {tStorageU8, 8, 0});
        }
        return tStorageU8;
    }
    uint32_t type(Type *t) {
        // Keep byte SSA zero-extended. Only storage loads/stores use an 8-bit
        // type, so byte conversion kernels do not require shaderInt8.
        if (t->isIntegerTy(8)) return tU32;
        if (t->isVoidTy())
            return tVoid;
        if (t->isIntegerTy(1))
            return tBool;
        if (t->isIntegerTy(32))
            return tU32;
        if (t->isFloatTy())
            return tF32;
        if(t->isHalfTy())return halfType();
        if (auto *v = dyn_cast<FixedVectorType>(t)) {
            auto *e = v->getElementType();
            unsigned n = v->getNumElements();
            if (n < 2 || n > 4 || (!e->isIntegerTy(1) && !e->isIntegerTy(32) && !e->isFloatTy() && !e->isHalfTy()))
                reject("unsupported vector SSA type");
            uint32_t element = type(e);
            if (element == tU32 && n == 3)
                return tV3;
            auto key = std::make_pair(element, n);
            auto it = vectorTypes.find(key);
            if (it != vectorTypes.end())
                return it->second;
            uint32_t id = w.id();
            Words::op(w.types, spv::Op::OpTypeVector, {id, element, n});
            vectorTypes[key] = id;
            return id;
        }
        reject("unsupported SSA type (requires bool/i32/f32)");
        return 0;
    }
    const RecordType &recordType(StructType *llvmType) {
        auto it = recordTypes.find(llvmType);
        if (it != recordTypes.end())
            return it->second;
        RecordType record{w.id(), {}};
        std::vector<uint32_t> fields{record.type};
        const auto &layout = k.fn->getParent()->getDataLayout();
        const auto *structure = layout.getStructLayout(llvmType);
        for (unsigned index = 0; index < llvmType->getNumElements(); ++index) {
            Type *field = llvmType->getElementType(index);
            if (recordPadding(field)) {
                record.members.push_back(UINT32_MAX);
                continue;
            }
            uint32_t member = uint32_t(fields.size() - 1);
            auto offset = structure->getElementOffset(index).getFixedValue();
            if (offset > UINT32_MAX)
                reject("AIR record field offset exceeds SPIR-V layout");
            record.members.push_back(member);
            fields.push_back(storageType(field));
            Words::op(w.annotations, spv::Op::OpMemberDecorate,
                      {record.type, member, uint32_t(spv::Decoration::Offset), uint32_t(offset)});
        }
        Words::op(w.types, spv::Op::OpTypeStruct, fields);
        return recordTypes.emplace(llvmType, std::move(record)).first->second;
    }
    uint32_t storageType(Type *llvmType) {
        if (auto *record = dyn_cast<StructType>(llvmType))
            return recordType(record).type;
        if (auto *array=dyn_cast<ArrayType>(llvmType)) {
            auto [entry,inserted]=arrayTypes.try_emplace(array);
            if(inserted) {
                const auto &layout=k.fn->getParent()->getDataLayout();
                auto *element=array->getElementType();
                const uint64_t stride=layout.getTypeAllocSize(element).getFixedValue();
                if(!stride||stride>UINT32_MAX)reject("AIR array stride exceeds SPIR-V layout");
                auto arrayType=w.id(), elementType=storageType(element);
                Words::op(w.types,spv::Op::OpTypeArray,{arrayType,elementType,constant(tU32,array->getNumElements())});
                Words::op(w.annotations,spv::Op::OpDecorate,{arrayType,uint32_t(spv::Decoration::ArrayStride),uint32_t(stride)});
                entry->second=arrayType;
            }
            return entry->second;
        }
        return type(llvmType);
    }
    uint32_t storagePointer(uint32_t element) {
        auto [it, inserted] = storagePointers.try_emplace(element);
        if (inserted) {
            it->second = w.id();
            Words::op(w.types, spv::Op::OpTypePointer,
                      {it->second, uint32_t(spv::StorageClass::StorageBuffer), element});
        }
        return it->second;
    }
    uint32_t workgroupPointer(uint32_t element) {
        auto [it,inserted]=workgroupPointerTypes.try_emplace(element);
        if(inserted) {
            it->second=w.id();
            Words::op(w.types,spv::Op::OpTypePointer,
                      {it->second,uint32_t(spv::StorageClass::Workgroup),element});
        }
        return it->second;
    }
    uint32_t wordIndex(GetElementPtrInst &gep, unsigned operand = 1) {
        const Value *index=gep.getOperand(operand);
        if(auto *literal=dyn_cast<ConstantInt>(index); literal && literal->getValue().isSignedIntN(32))
            return constant(tU32,uint32_t(literal->getSExtValue()));
        if (gep.isInBounds())
            if(auto *narrow=extendedBufferIndex(index))index=narrow;
        if(!index->getType()->isIntegerTy(32))
            error(gep,"word-array index requires i32 or its in-bounds extension");
        return value(index);
    }
    void sharedAccess(GetElementPtrInst &gep, GlobalVariable &global,uint32_t result) {
        auto *array=sharedArray(global);
        auto *outer = gep.getNumIndices() ? dyn_cast<ConstantInt>(gep.getOperand(1)) : nullptr;
        bool arrayGep = array && gep.getSourceElementType()==array && gep.getNumIndices()==2 && outer && outer->isZero();
        bool scalarGep = array && gep.getSourceElementType()==array->getElementType() && gep.getNumIndices()==1;
        if(!arrayGep && !scalarGep)
            error(gep,"workgroup address requires a scalar word array and element index");
        auto [it,inserted]=values.try_emplace(&global);
        if(inserted) {
            if(array->getNumElements()>(UINT32_MAX-sharedBytes)/4)
                error(gep,"static threadgroup memory exceeds the reflected byte range");
            sharedBytes+=uint32_t(array->getNumElements()*4);
            auto [arrayType,newType]=workgroupArrayTypes.try_emplace(array);
            if(newType) {
                arrayType->second=w.id();
                Words::op(w.types,spv::Op::OpTypeArray,{arrayType->second,type(array->getElementType()),
                                                      constant(tU32,array->getNumElements())});
            }
            it->second=w.id();
            Words::op(w.globals,spv::Op::OpVariable,
                      {workgroupPointer(arrayType->second),it->second,uint32_t(spv::StorageClass::Workgroup)});
        }
        auto *element=array->getElementType();
        Words::op(w.functions,spv::Op::OpAccessChain,
                  {workgroupPointer(type(element)),result,it->second,wordIndex(gep,arrayGep ? 2 : 1)});
        sharedPointers[&gep]=element;
    }
    void dynamicAddress(const Value &pointer,unsigned index,uint32_t offset,uint32_t result) {
        const auto &memory=sharedArguments.at(index);
        Words::op(w.functions,spv::Op::OpAccessChain,
                  {workgroupPointer(type(memory.arg->sharedElement)),result,memory.variable,offset});
        dynamicAddresses[&pointer]={index,offset};
        sharedPointers[&pointer]=memory.arg->sharedElement;
    }
    uint32_t memoryElement(Instruction &i,Value *pointer,Type *data,uint32_t access) {
        uint32_t element=0;
        if (auto dynamic=dynamicAddresses.find(pointer);dynamic!=dynamicAddresses.end()) {
            auto *arg=sharedArguments.at(dynamic->second.index).arg;
            if (data!=arg->sharedElement || !(arg->access&access))
                error(i,"dynamic threadgroup access disagrees with its declared element type or access");
            return type(data);
        }
        if(auto shared=sharedPointers.find(pointer);shared!=sharedPointers.end())
            element=type(shared->second);
        else if(auto owner=pointerOwner.find(pointer);owner!=pointerOwner.end()) {
            const auto &arg=buffers.at(owner->second).arg;
            if(!(arg.access&access))error(i,"memory access violates reflected buffer access");
            if(arg.record) {
                if(!recordLeaf(data))error(i,"memory access requires a reflected record field");
                return type(data);
            }
            if (arg.kind == MINE_AIR_U8) {
                if (!data->isIntegerTy(8)) error(i,"byte buffer requires byte memory access");
                return bufferType(arg);
            }
            element=bufferType(arg);
        } else error(i,"load/store requires a reflected memory object");
        if(!scalarWord(data) || (type(data)!=element && !isa<BitCastInst>(pointer)))
            error(i,"memory access disagrees with the reflected element type");
        return element;
    }
    uint32_t constant(uint32_t t, uint32_t bits) {
        auto key = std::make_pair(t, bits);
        auto it = constants.find(key);
        if (it != constants.end())
            return it->second;
        uint32_t id = w.id();
        constants[key] = id;
        if (t == tBool)
            Words::op(w.types, bits ? spv::Op::OpConstantTrue : spv::Op::OpConstantFalse, {t, id});
        else
            Words::op(w.types, spv::Op::OpConstant, {t, id, bits});
        return id;
    }
    uint32_t rawValue(const Value *v) {
        if (isa<PoisonValue>(v)) {
            std::string text;
            raw_string_ostream out(text);
            v->getType()->print(out);
            reject("unsupported poison constant of type " + out.str());
        }
        if (isa<UndefValue>(v)) {
            if (auto it = vectorConstants.find(v); it != vectorConstants.end())
                return it->second;
            uint32_t id = w.id();
            Words::op(w.types, spv::Op::OpUndef, {type(v->getType()), id});
            vectorConstants[v] = id;
            return id;
        }
        if (auto *c = dyn_cast<Constant>(v); c && c->getType()->isVectorTy()) {
            if (auto it = vectorConstants.find(v); it != vectorConstants.end())
                return it->second;
            auto *t = dyn_cast<FixedVectorType>(c->getType());
            if (!t)
                reject("scalable vector constant unsupported");
            uint32_t id = w.id();
            std::vector<uint32_t> a{type(t), id};
            for (unsigned n = 0; n < t->getNumElements(); n++) {
                auto *element = c->getAggregateElement(n);
                if (!element)
                    reject("undefined vector constant element");
                if (isa<PoisonValue>(element)) {
                    std::set<std::pair<const Value *,unsigned>> seen;
                    if (observedLane(c,n,seen)) reject("observable poison in vector constant");
                    element=Constant::getNullValue(t->getElementType());
                }
                a.push_back(rawValue(element));
            }
            Words::op(w.types, spv::Op::OpConstantComposite, a);
            vectorConstants[v] = id;
            return id;
        }
        if (auto *c = dyn_cast<ConstantInt>(v)) {
            if (c->getBitWidth() != 1 && c->getBitWidth() != 8 && c->getBitWidth() != 32)
                reject("unsupported integer constant width");
            return constant(type(c->getType()), uint32_t(c->getZExtValue()));
        }
        if (auto *c = dyn_cast<ConstantFP>(v)) {
            if (!c->getType()->isFloatTy()&&!c->getType()->isHalfTy())reject("unsupported floating constant width");
            return constant(type(c->getType()), uint32_t(c->getValueAPF().bitcastToAPInt().getZExtValue()));
        }
        auto it = values.find(v);
        if (it == values.end())
            reject("unmapped SSA value: " + v->getName().str());
        return it->second;
    }
    uint32_t castSigned(uint32_t v) {
        uint32_t id = w.id();
        Words::op(w.functions, spv::Op::OpBitcast, {tS32, id, v});
        return id;
    }
    unsigned lanes(Type *t) {
        if (auto *v = dyn_cast<FixedVectorType>(t))
            return v->getNumElements();
        if (t->isVectorTy())
            reject("scalable vector conversion unsupported");
        return 1;
    }
    uint32_t signedType(Type *t) {
        unsigned n = lanes(t);
        if (n == 1)
            return tS32;
        auto key = std::make_pair(tS32, n);
        if (auto it = vectorTypes.find(key); it != vectorTypes.end())
            return it->second;
        uint32_t id = w.id();
        Words::op(w.types, spv::Op::OpTypeVector, {id, tS32, n});
        vectorTypes[key] = id;
        return id;
    }
    void convert(Instruction &i, Value *operand, unsigned opcode) {
        Type *from = operand->getType(), *to = i.getType();
        bool toFloat = opcode == Instruction::UIToFP || opcode == Instruction::SIToFP;
        if (lanes(from) != lanes(to) ||
            !(toFloat ? from->getScalarType()->isIntegerTy(32) && (to->getScalarType()->isFloatTy()||to->getScalarType()->isHalfTy())
                      : (from->getScalarType()->isFloatTy()||from->getScalarType()->isHalfTy()) && to->getScalarType()->isIntegerTy(32)))
            error(i, "conversion requires equal-width scalar/vector i32 and f32");
        if(toFloat&&to->getScalarType()->isHalfTy()){
            strictIntegerToHalf(i,operand,opcode==Instruction::SIToFP);return;
        }
        if(!toFloat&&from->getScalarType()->isHalfTy()){
            strictHalfToInteger(i,operand);return;
        }
        uint32_t input = value(operand), id = values.at(&i);
        if (opcode == Instruction::SIToFP) {
            uint32_t signedInput = w.id();
            Words::op(w.functions, spv::Op::OpBitcast, {signedType(from), signedInput, input});
            Words::op(w.functions, spv::Op::OpConvertSToF, {type(to), id, signedInput});
        } else if (opcode == Instruction::FPToSI) {
            uint32_t signedResult = w.id();
            Words::op(w.functions, spv::Op::OpConvertFToS, {signedType(to), signedResult, input});
            Words::op(w.functions, spv::Op::OpBitcast, {type(to), id, signedResult});
        } else {
            Words::op(w.functions, toFloat ? spv::Op::OpConvertUToF : spv::Op::OpConvertFToU,
                      {type(to), id, input});
        }
    }
    void signExtendByte(uint32_t result, uint32_t word) {
        Words::op(w.functions, spv::Op::OpBitFieldSExtract,
                  {tU32, result, word, constant(tU32, 0), constant(tU32, 8)});
    }
    void convertInteger(Instruction &i) {
        Type *from = i.getOperand(0)->getType(), *to = i.getType();
        if (lanes(from) != lanes(to))
            error(i, "integer conversion requires equal lane counts");
        Type *fromScalar = from->getScalarType(), *toScalar = to->getScalarType();
        bool fromBool = fromScalar->isIntegerTy(1), toBool = toScalar->isIntegerTy(1);
        bool fromByte = from->isIntegerTy(8), toByte = to->isIntegerTy(8);
        if (fromByte && to->isIntegerTy(32)) {
            uint32_t input=value(i.getOperand(0)), id=values.at(&i);
            if (isa<SExtInst>(i))
                signExtendByte(id, input);
            else Words::op(w.functions,spv::Op::OpCopyObject,{tU32,id,input});
            return;
        }
        if (from->isIntegerTy(32) && toByte) {
            Words::op(w.functions,spv::Op::OpBitwiseAnd,{tU32,values.at(&i),value(i.getOperand(0)),constant(tU32,255)});
            return;
        }
        bool fromI32 = fromScalar->isIntegerTy(32) || fromByte, toI32 = toScalar->isIntegerTy(32) || toByte;
        if (!((fromBool && toI32) || (fromI32 && toBool)))
            error(i, "integer conversion requires i1/i32 scalar or vector");
        uint32_t input = value(i.getOperand(0)), id = values.at(&i);
        if (fromBool && toI32) {
            uint32_t ones = rawValue(isa<SExtInst>(i) ? Constant::getAllOnesValue(to)
                                                      : ConstantInt::get(to, 1));
            uint32_t zeros = rawValue(Constant::getNullValue(to));
            Words::op(w.functions, spv::Op::OpSelect, {type(to), id, input, ones, zeros});
            return;
        }
        // LLVM trunc i32->i1 is the low bit, not a nonzero test.
        uint32_t masked = w.id();
        Words::op(w.functions, spv::Op::OpBitwiseAnd,
                  {type(from), masked, input, rawValue(ConstantInt::get(from, 1))});
        Words::op(w.functions, spv::Op::OpINotEqual,
                  {type(to), id, masked, rawValue(Constant::getNullValue(from))});
    }
    std::string integerSuffix(Type *type) {
        if(!type->getScalarType()->isIntegerTy(32))return {};
        unsigned width=lanes(type);
        return width==1?std::string("i32"):width>=2&&width<=4?"v"+std::to_string(width)+"i32":std::string{};
    }
    std::string floatSuffix(Type *t) {
        bool half=t->getScalarType()->isHalfTy();if(!half&&!t->getScalarType()->isFloatTy())return "";
        unsigned n=lanes(t);std::string scalar=half?"f16":"f32";return n==1?scalar:n>=2&&n<=4?"v"+std::to_string(n)+scalar:"";
    }
    uint32_t glslImport() {
        if (!glsl) {
            glsl = w.id();
            std::vector<uint32_t> args{glsl};
            auto name = Words::string("GLSL.std.450");
            args.insert(args.end(), name.begin(), name.end());
            Words::op(w.imports, spv::Op::OpExtInstImport, args);
        }
        return glsl;
    }
    void error(const Instruction &i, const std::string &reason) {
        std::string text;
        raw_string_ostream s(text);
        i.print(s);
        reject("kernel " + k.name + ": " + reason + ": " + s.str());
    }
    Sampler &samplerFor(const CallInst &call, const Value *sampler) {
        auto state=samplerState(*k.fn,sampler);
        if (!state) error(call,"sampling requires an encoded constant AS2 sampler");
        uint64_t key=*state&~(1ull<<63);
        if (auto it=samplers.find(key); it!=samplers.end())
            return it->second;
        auto info=decodeSampler(*state,2,samplers.size());
        if (!info) error(call,"unsupported constexpr sampler filter, address, comparison, or LOD mode");
        if (samplers.size() >= 128)
            error(call, "too many constexpr samplers");
        if (!samplerType) {
            samplerType = w.id();
            samplerPointer = w.id();
            Words::op(w.types, spv::Op::OpTypeSampler, {samplerType});
            Words::op(w.types, spv::Op::OpTypePointer,
                      {samplerPointer, uint32_t(spv::StorageClass::UniformConstant), samplerType});
        }
        uint32_t var = w.id();
        Words::op(w.globals, spv::Op::OpVariable,
                  {samplerPointer, var, uint32_t(spv::StorageClass::UniformConstant)});
        Words::op(w.annotations, spv::Op::OpDecorate,
                  {var, uint32_t(spv::Decoration::DescriptorSet), info->descriptor_set});
        Words::op(w.annotations, spv::Op::OpDecorate,
                  {var, uint32_t(spv::Decoration::Binding), info->binding});
        return samplers.emplace(key,Sampler{*info,var}).first->second;
    }
    void sampleTexture(CallInst &call, uint32_t result) {
        if (call.arg_size()<7 || call.arg_size()>9)
            error(call,"unsupported 2D sample signature");
        Type *color=call.getType();
        if (auto *record=dyn_cast<StructType>(color)) {
            if (record->getNumElements()!=2 || !record->getElementType(1)->isIntegerTy(8))
                error(call,"invalid AIR texture sample result layout");
            for (auto *user:call.users()) {
                auto *extract=dyn_cast<ExtractValueInst>(user);
                if (!extract || extract->getNumIndices()!=1 || *extract->idx_begin()!=0)
                    error(call,"AIR sparse sample status is unsupported");
            }
            color=record->getElementType(0);
        }
        if(call.getCalledFunction()->getName()!="air.sample_texture_2d."+floatSuffix(color))
            error(call,"sample intrinsic name does not match its f32/half result type");
        auto *argument = dyn_cast<Argument>(call.getArgOperand(0));
        auto *coord = dyn_cast<FixedVectorType>(call.getArgOperand(2)->getType());
        auto *texel = dyn_cast<FixedVectorType>(color);
        auto *offsetFlag = dyn_cast<ConstantInt>(call.getArgOperand(3));
        auto *offset = dyn_cast<Constant>(call.getArgOperand(4));
        auto *offsetType = dyn_cast<FixedVectorType>(call.getArgOperand(4)->getType());
        auto *lodFlag = dyn_cast<ConstantInt>(call.getArgOperand(5));
        auto *lod = dyn_cast<ConstantFP>(call.getArgOperand(6));
        auto *minLod=call.arg_size()==9?dyn_cast<ConstantFP>(call.getArgOperand(7)):nullptr;
        auto *access=call.arg_size()>=8?dyn_cast<ConstantInt>(call.getArgOperand(call.arg_size()-1)):nullptr;
        if (!argument || !images.contains(argument->getArgNo()) || !images.at(argument->getArgNo()).arg.sampled ||
            !coord || coord->getNumElements() != 2 || !coord->getElementType()->isFloatTy() ||
            !texel || texel->getNumElements() != 4 ||
            (images.at(argument->getArgNo()).arg.kind==MINE_AIR_F16?!texel->getElementType()->isHalfTy():!texel->getElementType()->isFloatTy()) ||
            !offsetFlag || offsetFlag->getBitWidth() != 1 || !offset || !offsetType ||
            offsetType->getNumElements() != 2 || !offsetType->getElementType()->isIntegerTy(32) || !offset->isNullValue() ||
            !lodFlag || lodFlag->getBitWidth() != 1 || !lod || !lod->getType()->isFloatTy() || !lod->isZero() ||
            (call.arg_size()==9 && (!minLod || !minLod->getType()->isFloatTy() || !minLod->isZero())) ||
            (call.arg_size()>=8 && (!access || access->getBitWidth() != 32 || !access->isZero())))
            error(call, "sample requires matching sampled float/half2D, constexpr sampler, zero offset and zero bias/level");
        const auto &image = images.at(argument->getArgNo());
        const auto &sampler = samplerFor(call,call.getArgOperand(1));
        uint32_t imageType = imageTypes.at(imageKey(image.arg)).first;
        auto &combinedType = sampledTypes[imageType];
        if (!combinedType) {
            combinedType = w.id();
            Words::op(w.types, spv::Op::OpTypeSampledImage, {combinedType, imageType});
        }
        uint32_t loadedSampler = w.id(), combined = w.id();
        Words::op(w.functions, spv::Op::OpLoad, {samplerType, loadedSampler, sampler.var});
        Words::op(w.functions, spv::Op::OpSampledImage, {combinedType, combined, image.value, loadedSampler});
        // The admitted image has one mip, equal min/mag filters, no bias and
        // no offset. Default or explicit zero LOD therefore samples mip zero.
        // Vulkan filtered floating textures sample as f32. AIR half sample
        // results narrow immediately here, before any consumer operation.
        // This preserves the real binary16 rounding point, including UNORM
        // video planes; the source allocation itself is never converted.
        bool half=image.arg.kind==MINE_AIR_F16;
        Type *sampleType=half?FixedVectorType::get(Type::getFloatTy(k.fn->getContext()),4):color;
        uint32_t sampled=half?w.id():result;
        Words::op(w.functions, spv::Op::OpImageSampleExplicitLod,
                  {type(sampleType), sampled, combined, value(call.getArgOperand(2)),
                   uint32_t(spv::ImageOperandsMask::Lod), constant(tF32, 0)});
        if(half)strictSampleToHalf(color,sampled,result);
    }
    void queryImageSize(CallInst &call,uint32_t result,unsigned axis) {
        if (call.arg_size()!=2 || !call.getType()->isIntegerTy(32))
            error(call,"invalid 2D image size query signature");
        auto *argument=dyn_cast<Argument>(call.getArgOperand(0));
        auto *level=dyn_cast<ConstantInt>(call.getArgOperand(1));
        if (!argument || !images.contains(argument->getArgNo()) || !level ||
            !level->getType()->isIntegerTy(32) || !level->isZero())
            error(call,"2D image size query requires a reflected texture at level zero");
        if (!imageQuery) {
            Words::op(w.cap,spv::Op::OpCapability,{uint32_t(spv::Capability::ImageQuery)});
            imageQuery=true;
        }
        const auto &image=images.at(argument->getArgNo());
        uint32_t extent=w.id(), extentType=type(FixedVectorType::get(level->getType(),2));
        if (usesSampledImage(image.arg))
            Words::op(w.functions,spv::Op::OpImageQuerySizeLod,{extentType,extent,image.value,value(level)});
        else
            Words::op(w.functions,spv::Op::OpImageQuerySize,{extentType,extent,image.value});
        Words::op(w.functions,spv::Op::OpCompositeExtract,{tU32,result,extent,axis});
    }
    void analyze() {
        DominatorTree dt(*k.fn);
        LoopInfo loops(dt);
        std::set<std::pair<BasicBlock *,BasicBlock *>> backedges;
        for(auto *loop:loops.getLoopsInPreorder()){
            if(!structuredLoop(*loop))
                reject("kernel "+k.name+": loops/backedges require one latch and one exiting test");
            backedges.emplace(loop->getLoopLatch(),loop->getHeader());
        }
        std::unordered_map<BasicBlock *, unsigned> colors;
        std::function<void(BasicBlock *)> walk = [&](BasicBlock *b) {
            if (colors[b] == 1)
                reject("kernel " + k.name + ": irreducible loops/backedges");
            if (colors[b] == 2)
                return;
            colors[b] = 1;
            auto *t = b->getTerminator();
            if (!isa<BranchInst>(t) && !isa<ReturnInst>(t))
                error(*t, "unsupported terminator");
            for (auto *successor : successors(b))
                if(!backedges.contains({b,successor}))walk(successor);
            colors[b] = 2;
            order.push_back(b);
        };
        walk(&k.fn->getEntryBlock());
        std::reverse(order.begin(), order.end());
        if (order.size() != k.fn->size())
            reject("unreachable kernel blocks unsupported");
        PostDominatorTree pdt(*k.fn);
        for (BasicBlock *b:order)labels[b]=w.id();
        for (auto *loop:loops.getLoopsInPreorder())
            loopMerges[loop->getHeader()]={labels.at(loop->getUniqueExitBlock()),labels.at(loop->getLoopLatch())};
        for (BasicBlock *b : order) {
            auto *loop=loops.getLoopFor(b);
            if (loop && (b==loop->getHeader() || b==loop->getExitingBlock()))continue;
            if (auto *br = dyn_cast<BranchInst>(b->getTerminator()); br && br->isConditional()) {
                auto *n = pdt.getNode(b);
                auto *merge = n && n->getIDom() ? n->getIDom()->getBlock() : nullptr;
                if (!merge)
                    reject("selection requires one real postdominating merge block");
                merges[b] = labels.at(merge);
            }
        }
        for (BasicBlock *b : order)
            for (Instruction &i : *b) {
                if (!i.getType()->isVoidTy())
                    values[&i] = w.id();
                // LLVM fast-math flags permit rewrites; they do not require
                // reassociation, reciprocal/approximate substitution or fusion.
                // Admitted operations retain IR order and NoContraction, with
                // no SPIR-V RelaxedPrecision/FastMathMode. Unknown intrinsics
                // still fail in instruction(), regardless of their flags.
            }
    }
    void setup(const uint32_t local[3],bool guarded,bool regions) {
        Words::op(w.cap, spv::Op::OpCapability, {uint32_t(spv::Capability::Shader)});
        Words::op(w.memory, spv::Op::OpMemoryModel,
                  {uint32_t(spv::AddressingModel::Logical), uint32_t(spv::MemoryModel::GLSL450)});
        auto name = Words::string(k.name);
        std::vector<uint32_t> ep{uint32_t(spv::ExecutionModel::GLCompute), fn};
        ep.insert(ep.end(), name.begin(), name.end());
        ep.push_back(gidVar);
        for (const auto &arg:k.args) {
            if (!arg.invocation) continue;
            const auto role=*arg.invocation;
            if (role==spv::BuiltIn::GlobalSize) {
                if (!guarded) {
                    if (!nominalGroupSize) nominalGroupSize=w.id();
                    invocationVariables.try_emplace(spv::BuiltIn::NumWorkgroups,0);
                }
            } else if (role==spv::BuiltIn::EnqueuedWorkgroupSize) {
                if (!regions && !nominalGroupSize) nominalGroupSize=w.id();
            } else if (role==spv::BuiltIn::WorkgroupSize ||
                       (!regions && guarded && role==spv::BuiltIn::LocalInvocationIndex)) {
                if (!nominalGroupSize) nominalGroupSize=w.id();
                if (!regions && guarded) invocationVariables.try_emplace(spv::BuiltIn::LocalInvocationId,0);
            } else if (!(regions && role==spv::BuiltIn::NumWorkgroups))
                invocationVariables.try_emplace(role,0);
        }
        for (auto &[role,var]:invocationVariables) {
            var=w.id();
            ep.push_back(var);
        }
        Words::op(w.entry, spv::Op::OpEntryPoint, ep);
        localSizeWord = w.entry.size() + 3; // opcode, entry ID, execution mode
        Words::op(w.entry, spv::Op::OpExecutionMode,
                  {fn, uint32_t(spv::ExecutionMode::LocalSize), local[0], local[1], local[2]});
        Words::op(w.types, spv::Op::OpTypeVoid, {tVoid});
        Words::op(w.types, spv::Op::OpTypeBool, {tBool});
        Words::op(w.types, spv::Op::OpTypeInt, {tU32, 32, 0});
        Words::op(w.types, spv::Op::OpTypeInt, {tS32, 32, 1});
        Words::op(w.types, spv::Op::OpTypeFloat, {tF32, 32});
        Words::op(w.types, spv::Op::OpTypeVector, {tV3, tU32, 3});
        Words::op(w.types, spv::Op::OpTypeFunction, {tFn, tVoid});
        uint32_t inputPtr = w.id();
        Words::op(w.types, spv::Op::OpTypePointer,
                  {inputPtr, uint32_t(spv::StorageClass::Input), tV3});
        Words::op(w.globals, spv::Op::OpVariable,
                  {inputPtr, gidVar, uint32_t(spv::StorageClass::Input)});
        Words::op(w.annotations, spv::Op::OpDecorate,
                  {gidVar, uint32_t(spv::Decoration::BuiltIn),
                   uint32_t(spv::BuiltIn::GlobalInvocationId)});
        if (nominalGroupSize) {
            // Keep these three literals distinct even when axes have the same
            // value. specializeLocal can then resize each axis independently.
            localConstantWord=w.types.size()+3;
            uint32_t axis[3];
            for (unsigned i=0;i<3;++i) {
                axis[i]=w.id();
                Words::op(w.types,spv::Op::OpConstant,{tU32,axis[i],local[i]});
            }
            Words::op(w.types,spv::Op::OpConstantComposite,{tV3,nominalGroupSize,axis[0],axis[1],axis[2]});
        }
        for (auto [role,var]:invocationVariables) {
            uint32_t pointer=inputPtr;
            if (role==spv::BuiltIn::LocalInvocationIndex) {
                pointer=w.id();
                Words::op(w.types,spv::Op::OpTypePointer,{pointer,uint32_t(spv::StorageClass::Input),tU32});
            }
            Words::op(w.globals,spv::Op::OpVariable,{pointer,var,uint32_t(spv::StorageClass::Input)});
            Words::op(w.annotations,spv::Op::OpDecorate,{var,uint32_t(spv::Decoration::BuiltIn),uint32_t(role)});
        }
        for (const Arg &a : k.args) {
            if (a.sharedElement) {
                uint32_t length=w.id(),array=w.id(),variable=w.id();
                dynamicGroup.push_back({a.binding,a.stride,uint32_t(w.types.size()+3)});
                Words::op(w.types,spv::Op::OpConstant,{tU32,length,1});
                Words::op(w.types,spv::Op::OpTypeArray,{array,type(a.sharedElement),length});
                Words::op(w.globals,spv::Op::OpVariable,{workgroupPointer(array),variable,uint32_t(spv::StorageClass::Workgroup)});
                sharedArguments[a.index]={&a,variable};
                values[k.fn->getArg(a.index)]=w.id();
                continue;
            }
            if (a.gid) {
                auto *arg=k.fn->getArg(a.index);
                values[arg]=type(arg->getType())==tV3?gidValue:w.id();
                continue;
            }
            if (a.invocation) {
                auto *arg=k.fn->getArg(a.index);
                values[arg]=w.id();
                continue;
            }
            if (a.image) {
                if(a.kind==MINE_AIR_F16)halfType();
                const auto key=imageKey(a);
                const auto [sampled,format]=key;
                auto &[imageType,imagePointer]=imageTypes[key];
                if (!imageType) {
                    if (sampled==2 && format==spv::ImageFormat::Unknown && !formatlessImageWrite) {
                        Words::op(w.cap,spv::Op::OpCapability,{uint32_t(spv::Capability::StorageImageWriteWithoutFormat)});
                        formatlessImageWrite=true;
                    }
                    imageType = w.id();
                    imagePointer = w.id();
                    Words::op(w.types, spv::Op::OpTypeImage,
                              {imageType, tF32, uint32_t(spv::Dim::Dim2D), 0, 0, 0, sampled,uint32_t(format)});
                    Words::op(
                        w.types, spv::Op::OpTypePointer,
                        {imagePointer, uint32_t(spv::StorageClass::UniformConstant), imageType});
                }
                uint32_t var = w.id(), loaded = w.id();
                images[a.index] = {a, var, loaded};
                values[k.fn->getArg(a.index)] = loaded;
                Words::op(w.globals, spv::Op::OpVariable,
                          {imagePointer, var, uint32_t(spv::StorageClass::UniformConstant)});
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {var, uint32_t(spv::Decoration::DescriptorSet), 1});
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {var, uint32_t(spv::Decoration::Binding), a.binding});
                if (sampled==2 && !(a.access&MINE_AIR_WRITE))
                    Words::op(w.annotations, spv::Op::OpDecorate,
                              {var, uint32_t(spv::Decoration::NonWritable)});
                if (sampled==2 && !(a.access&MINE_AIR_READ))
                    Words::op(w.annotations, spv::Op::OpDecorate,
                              {var, uint32_t(spv::Decoration::NonReadable)});
                continue;
            }
            uint32_t elem = bufferType(a);
            bool direct=!a.record||isa<FixedVectorType>(a.record);
            auto blockKey = std::make_pair(elem, a.stride);
            if (!blockTypes.count(blockKey)) {
                uint32_t array = w.id(), block = w.id();
                Words::op(w.types, spv::Op::OpTypeRuntimeArray, {array, elem});
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {array, uint32_t(spv::Decoration::ArrayStride), a.stride});
                Words::op(w.types, spv::Op::OpTypeStruct, {block, array});
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {block, uint32_t(spv::Decoration::Block)});
                Words::op(w.annotations, spv::Op::OpMemberDecorate,
                          {block, 0, uint32_t(spv::Decoration::Offset), 0});
                blockTypes[blockKey] = storagePointer(block);
                if (!a.record)
                    storagePointer(elem);
            }
            uint32_t var = w.id(), ptr = direct ? w.id() : 0;
            buffers[a.index] = {a, var, ptr};
            values[k.fn->getArg(a.index)] = direct ? ptr : var;
            pointerOwner[k.fn->getArg(a.index)] = a.index;
            Words::op(w.globals, spv::Op::OpVariable,
                      {blockTypes.at(blockKey), var, uint32_t(spv::StorageClass::StorageBuffer)});
            Words::op(w.annotations, spv::Op::OpDecorate,
                      {var, uint32_t(spv::Decoration::DescriptorSet), 0});
            Words::op(w.annotations, spv::Op::OpDecorate,
                      {var, uint32_t(spv::Decoration::Binding), a.binding});
            if (!(a.access & MINE_AIR_WRITE))
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {var, uint32_t(spv::Decoration::NonWritable)});
            if (!(a.access & MINE_AIR_READ))
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {var, uint32_t(spv::Decoration::NonReadable)});
            if (a.atomic)
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {var, uint32_t(spv::Decoration::Volatile)});
        }
    }
    void recordAccess(GetElementPtrInst &gep, const Buffer &buffer, uint32_t id, bool root) {
        checkRecordGep(gep, root, buffer.arg.constant);
        Type *field = gep.getSourceElementType();
        uint32_t base = root ? buffer.var : value(gep.getPointerOperand());
        if (!root && gep.getNumIndices() == 1) {
            values[&gep] = base;
            return;
        }
        SmallVector<uint32_t, 8> operands{storagePointer(storageType(gep.getResultElementType())),id,base};
        if (root) {
            Value *index = gep.getOperand(1);
            uint32_t item;
            if (auto *literal = dyn_cast<ConstantInt>(index))
                item = constant(tU32, uint32_t(literal->getZExtValue()));
            else if (const Value *narrow = extendedBufferIndex(index))
                item = isa<SExtInst>(index)?castSigned(value(narrow)):value(narrow);
            else
                item = castSigned(value(index));
            operands.push_back(constant(tU32, 0));
            operands.push_back(item);
        }
        for (unsigned n = 2; n < gep.getNumOperands(); ++n) {
            auto *index=cast<ConstantInt>(gep.getOperand(n));
            unsigned member=unsigned(index->getZExtValue());
            if(auto *structure=dyn_cast<StructType>(field))member=recordType(structure).members[member];
            operands.push_back(constant(tU32,member));
            field=recordElement(field,index);
        }
        Words::op(w.functions, spv::Op::OpAccessChain,
                  std::span<const uint32_t>(operands.data(),operands.size()));
    }
    bool addressOnlyExtension(Instruction &instruction) {
        return extendedBufferIndex(&instruction) && llvm::all_of(instruction.users(), [&](User *user) {
            auto *gep = dyn_cast<GetElementPtrInst>(user);
            if (!gep || !gep->getNumIndices())
                return false;
            Type *element = gep->getSourceElementType();
            if (gep->isInBounds() && gep->getPointerAddressSpace()==3 && isa<ArrayType>(element) &&
                gep->getNumIndices()==2 && gep->getOperand(2)==&instruction)
                return true;
            if (gep->getOperand(1)!=&instruction)
                return false;
            return (isa<Argument>(gep->getPointerOperand()) && (isa<StructType>(element) || isa<ArrayType>(element))) ||
                   (gep->isInBounds() && gep->getNumIndices() == 1 &&
                    (element->isIntegerTy(8) || scalarWord(element) || gep->getPointerAddressSpace()==3));
        });
    }
    void instruction(Instruction &i) {
        uint32_t id = i.getType()->isVoidTy() ? 0 : values.at(&i);
        if (auto *extract=dyn_cast<ExtractValueInst>(&i)) {
            auto *call=dyn_cast<CallInst>(extract->getAggregateOperand());
            auto *callee=call?call->getCalledFunction():nullptr;
            if (callee && (callee->getName()=="air.sample_texture_2d.v4f32" ||
                           callee->getName()=="air.sample_texture_2d.v4f16") &&
                extract->getNumIndices()==1 && *extract->idx_begin()==0) {
                Words::op(w.functions,spv::Op::OpCopyObject,{type(i.getType()),id,value(call)});
                return;
            }
        }
        if (i.getType()->isIntegerTy(8) && !isa<LoadInst, TruncInst, ZExtInst, SExtInst, PHINode, SelectInst>(i))
            error(i,"unsupported byte SSA operation");
        if (addressOnlyExtension(i))
            return;
        if (auto *call = dyn_cast<CallInst>(&i)) {
            auto *f = call->getCalledFunction();
            std::string name = f ? f->getName().str() : "";
            if(name=="air.wg.barrier") {
                auto *memory=call->arg_size()==2?dyn_cast<ConstantInt>(call->getArgOperand(0)):nullptr;
                auto *scope=call->arg_size()==2?dyn_cast<ConstantInt>(call->getArgOperand(1)):nullptr;
                if(!call->getType()->isVoidTy() || !memory || !scope ||
                   !memory->getType()->isIntegerTy(32) || !scope->getType()->isIntegerTy(32) ||
                   memory->getZExtValue()!=2 || scope->getZExtValue()!=1)
                    error(i,"unsupported threadgroup barrier flags or scope");
                uint32_t group=constant(tU32,uint32_t(spv::Scope::Workgroup));
                uint32_t semantics=uint32_t(spv::MemorySemanticsMask::AcquireRelease) |
                                   uint32_t(spv::MemorySemanticsMask::WorkgroupMemory);
                Words::op(w.functions,spv::Op::OpControlBarrier,{group,group,constant(tU32,semantics)});
                return;
            }
            if (name.starts_with("llvm.lifetime.") || name == "llvm.assume" ||
                name.starts_with("llvm.experimental.noalias.scope.decl") || name == "llvm.donothing")
                return;
            if (auto operation = airAtomic(*call); operation != DeviceAtomic::None) {
                checkAirAtomic(*call, operation);
                auto *pointer = call->getArgOperand(0);
                auto owner = pointerOwner.find(pointer);
                if (owner == pointerOwner.end() || !buffers.at(owner->second).arg.atomic)
                    error(i, "AIR atomic pointer is not a reflected device buffer");
                auto scope = constant(tU32, uint32_t(spv::Scope::Device));
                auto relaxed = constant(tU32, uint32_t(spv::MemorySemanticsMask::MaskNone));
                uint32_t address = value(pointer);
                if (operation == DeviceAtomic::Store) {
                    Words::op(w.functions, spv::Op::OpAtomicStore,
                              {address, scope, relaxed, value(call->getArgOperand(1))});
                    return;
                }
                const auto atomicOp=deviceAtomicOpcode(operation);
                if (operation == DeviceAtomic::Load)
                    Words::op(w.functions, atomicOp, {tU32, id, address, scope, relaxed});
                else
                    Words::op(w.functions, atomicOp,
                              {tU32, id, address, scope, relaxed, value(call->getArgOperand(1))});
                return;
            }
            if (name == "air.sample_texture_2d.v4f32" || name == "air.sample_texture_2d.v4f16") {
                sampleTexture(*call, id);
                return;
            }
            if (name=="air.get_width_texture_2d" || name=="air.get_height_texture_2d") {
                queryImageSize(*call,id,name=="air.get_height_texture_2d");
                return;
            }
            if(call->arg_size()==1){
                auto *from=call->getArgOperand(0)->getType(),*to=call->getType();
                std::string fromFloat=floatSuffix(from),toFloat=floatSuffix(to),
                    fromInteger=integerSuffix(from),toInteger=integerSuffix(to);
                if(lanes(from)==lanes(to)){
                    // AIR's scalar/vector typed conversion names encode both
                    // signedness and the complete operand/result shapes. Use
                    // the same lowering as LLVM SIToFP/UIToFP/FPToSI/FPToUI;
                    // no f32 intermediate is inserted for an actual half result.
                    if(!fromInteger.empty()&&!toFloat.empty()){
                        if(name=="air.convert.f."+toFloat+".s."+fromInteger){convert(i,call->getArgOperand(0),Instruction::SIToFP);return;}
                        if(name=="air.convert.f."+toFloat+".u."+fromInteger){convert(i,call->getArgOperand(0),Instruction::UIToFP);return;}
                    }
                    if(!fromFloat.empty()&&!toInteger.empty()){
                        if(name=="air.convert.s."+toInteger+".f."+fromFloat){convert(i,call->getArgOperand(0),Instruction::FPToSI);return;}
                        if(name=="air.convert.u."+toInteger+".f."+fromFloat){convert(i,call->getArgOperand(0),Instruction::FPToUI);return;}
                    }
                    bool fromHalf=from->getScalarType()->isHalfTy(),toHalf=to->getScalarType()->isHalfTy();
                    if(((fromHalf&&to->getScalarType()->isFloatTy())||(toHalf&&from->getScalarType()->isFloatTy()))&&
                       name=="air.convert.f."+toFloat+".f."+fromFloat){
                        Words::op(w.functions,spv::Op::OpFConvert,{type(to),id,value(call->getArgOperand(0))});return;
                    }
                }
            }
            if(name.rfind("air.convert.",0)==0)
                error(i,"conversion requires matched scalar/vector i32/f16/f32 AIR signature");
            auto integer=integerSuffix(call->getType());
            bool signedClamp=!integer.empty()&&name=="air.clamp.s."+integer,
                 unsignedClamp=!integer.empty()&&name=="air.clamp.u."+integer;
            if(signedClamp||unsignedClamp){
                if(call->arg_size()!=3)error(i,"AIR integer clamp argument count mismatch");
                for(Value *operand:call->args())if(operand->getType()!=call->getType())
                    error(i,"AIR integer clamp operand/result type mismatch");
                uint32_t result=signedClamp?w.id():id;
                std::vector<uint32_t> operands{signedClamp?signedType(call->getType()):type(call->getType()),result,glslImport(),signedClamp?45u:44u};
                for(Value *operand:call->args()){
                    uint32_t input=value(operand);
                    if(signedClamp){uint32_t cast=w.id();Words::op(w.functions,spv::Op::OpBitcast,{signedType(call->getType()),cast,input});input=cast;}
                    operands.push_back(input);
                }
                Words::op(w.functions,spv::Op::OpExtInst,operands);
                if(signedClamp)Words::op(w.functions,spv::Op::OpBitcast,{type(call->getType()),id,result});
                return;
            }
            if (f && f->getName().starts_with("air.dot.")) {
                auto *vector = call->arg_size() == 2
                    ? dyn_cast<FixedVectorType>(call->getArgOperand(0)->getType()) : nullptr;
                if (!f->isDeclaration() || f->isVarArg() || !vector ||
                    vector->getNumElements() < 2 || vector->getNumElements() > 4 ||
                    !(vector->getElementType()->isHalfTy() || vector->getElementType()->isFloatTy()) ||
                    vector != call->getArgOperand(1)->getType() ||
                    vector->getElementType() != call->getType() ||
                    name != "air.dot." + floatSuffix(vector))
                    error(i, "AIR dot requires matching floating-point vectors and a scalar result");
                Words::op(w.functions, spv::Op::OpDot, {type(call->getType()), id,
                          value(call->getArgOperand(0)), value(call->getArgOperand(1))});
                return;
            }
            std::string suffix = floatSuffix(call->getType());
            auto emitGlsl = [&](unsigned opcode, unsigned count) {
                if (call->arg_size() != count)
                    error(i, "AIR math intrinsic argument count mismatch");
                std::vector<uint32_t> operands{type(call->getType()), id, glslImport(), opcode};
                for (Value *arg : call->args())
                    operands.push_back(value(arg));
                Words::op(w.functions, spv::Op::OpExtInst, operands);
            };
            auto sameTyped = [&] {
                for (Value *arg : call->args())
                    if (arg->getType() != call->getType())
                        error(i, "AIR math intrinsic operand/result type mismatch");
            };
            auto named = [&](const char *fast, const char *strict, const std::string &tag) {
                return name == std::string(fast) + tag || name == std::string(strict) + tag;
            };
            if (auto [op,count]=airTrigInstruction(name,suffix); op) {
                sameTyped();
                emitGlsl(op,count);
                return;
            }
            if (!suffix.empty() && named("air.fast_sqrt.", "air.sqrt.", suffix)) {
                sameTyped();
                emitGlsl(31, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_rsqrt.", "air.rsqrt.", suffix)) {
                sameTyped();
                emitGlsl(32, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_ceil.", "air.ceil.", suffix)) {
                sameTyped();
                emitGlsl(9, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_fract.", "air.fract.", suffix)) {
                sameTyped();
                emitGlsl(10, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_exp.", "air.exp.", suffix)) {
                sameTyped();
                emitGlsl(27, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_exp2.", "air.exp2.", suffix)) {
                sameTyped();
                emitGlsl(29, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_log.", "air.log.", suffix)) {
                sameTyped();
                emitGlsl(28, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_log2.", "air.log2.", suffix)) {
                sameTyped();
                emitGlsl(30, 1);
                return;
            }
            if (!suffix.empty() && named("air.fast_pow.", "air.pow.", suffix)) {
                sameTyped();
                emitGlsl(26, 2);
                return;
            }
            if (!suffix.empty() && named("air.fast_fma.", "air.fma.", suffix)) {
                sameTyped();
                emitGlsl(50, 3);
                return;
            }
            if (!suffix.empty() && named("air.fast_step.", "air.step.", suffix)) {
                sameTyped();
                emitGlsl(48, 2);
                return;
            }
            if (call->arg_size() >= 1) {
                auto operand = floatSuffix(call->getArgOperand(0)->getType());
                auto *vector = dyn_cast<FixedVectorType>(call->getArgOperand(0)->getType());
                if (!operand.empty() && vector && named("air.fast_normalize.", "air.normalize.", operand) &&
                    call->getType() == call->getArgOperand(0)->getType()) {
                    emitGlsl(69, 1);
                    return;
                }
                if (!operand.empty() && vector && named("air.fast_length.", "air.length.", operand) &&
                    call->getType() == vector->getElementType()) {
                    emitGlsl(66, 1);
                    return;
                }
                if (!operand.empty() && vector && call->arg_size() == 2 &&
                    named("air.fast_distance.", "air.distance.", operand) &&
                    call->getArgOperand(1)->getType() == call->getArgOperand(0)->getType() &&
                    call->getType() == vector->getElementType()) {
                    emitGlsl(67, 2);
                    return;
                }
                if (!operand.empty() && vector && vector->getNumElements() == 3 && call->arg_size() == 2 &&
                    named("air.fast_cross.", "air.cross.", operand) &&
                    call->getArgOperand(1)->getType() == call->getArgOperand(0)->getType() &&
                    call->getType() == call->getArgOperand(0)->getType()) {
                    emitGlsl(68, 2);
                    return;
                }
                if (!operand.empty() && vector && call->arg_size() == 2 &&
                    named("air.fast_reflect.", "air.reflect.", operand) &&
                    call->getArgOperand(1)->getType() == call->getArgOperand(0)->getType() &&
                    call->getType() == call->getArgOperand(0)->getType()) {
                    emitGlsl(71, 2);
                    return;
                }
            }
            bool floor = call->getType()->getScalarType()->isFloatTy()&&!suffix.empty()&&
                (name=="air.fast_floor."+suffix||name=="air.floor."+suffix);
            if(floor){
                if(call->arg_size()!=1||call->getArgOperand(0)->getType()!=call->getType())
                    error(i,"AIR floor intrinsic operand/result type mismatch");
                // GLSL.std.450 Floor=8 rounds toward negative infinity. In
                // particular, conversion-to-integer truncation is not floor.
                Words::op(w.functions,spv::Op::OpExtInst,{type(i.getType()),id,glslImport(),8u,value(call->getArgOperand(0))});return;
            }
            bool fmod = !suffix.empty() && name == "air.fast_fmod." + suffix;
            bool fabs = !suffix.empty() && (name == "air.fast_fabs." + suffix ||
                                             name == "air.fabs." + suffix);
            bool clamp = !suffix.empty() && (name == "air.fast_clamp." + suffix||name=="air.clamp."+suffix);
            bool maximum=!suffix.empty()&&(name=="air.fast_fmax."+suffix||name=="air.fmax."+suffix);
            bool minimum=!suffix.empty()&&(name=="air.fast_fmin."+suffix||name=="air.fmin."+suffix);
            if(maximum||minimum){
                if(call->arg_size()!=2||call->getArgOperand(0)->getType()!=call->getType()||call->getArgOperand(1)->getType()!=call->getType())error(i,"AIR min/max intrinsic signature mismatch");
                // GLSL.std.450 NMin=79/NMax=80, including one-NaN handling.
                Words::op(w.functions,spv::Op::OpExtInst,{type(i.getType()),id,glslImport(),maximum?80u:79u,value(call->getArgOperand(0)),value(call->getArgOperand(1))});return;
            }
            bool mix = !suffix.empty() && (name == "air.fast_mix." + suffix || name == "air.mix." + suffix);
            if (mix) {
                if (call->arg_size() != 3)
                    error(i, "AIR mix intrinsic argument count mismatch");
                for (Value *arg : call->args())
                    if (arg->getType() != call->getType())
                        error(i, "AIR mix intrinsic operand/result type mismatch");
                // GLSL.std.450 FMix=46 is x*(1-a)+y*a, matching Metal mix.
                Words::op(w.functions, spv::Op::OpExtInst,
                          {type(i.getType()), id, glslImport(), 46u, value(call->getArgOperand(0)),
                           value(call->getArgOperand(1)), value(call->getArgOperand(2))});
                return;
            }
            if (fmod || fabs || clamp) {
                if (call->arg_size() != (clamp ? 3u : fmod ? 2u : 1u))
                    error(i, "AIR math intrinsic argument count mismatch");
                for (Value *arg : call->args())
                    if (arg->getType() != call->getType())
                        error(i, "AIR math intrinsic operand/result type mismatch");
                if (fmod) {
                    // Remainder keeps the dividend's sign. OpFMod instead uses
                    // the divisor's sign and is incorrect for negative inputs.
                    Words::op(w.functions, spv::Op::OpFRem,
                              {type(i.getType()), id, value(call->getArgOperand(0)),
                               value(call->getArgOperand(1))});
                } else {
                    // Published GLSL.std.450 opcodes: FAbs=4, FClamp=43.
                    std::vector<uint32_t> args{type(i.getType()), id, glslImport(), clamp ? (call->getType()->getScalarType()->isHalfTy()||name=="air.clamp."+suffix?81u:43u) : 4u};
                    for (Value *arg : call->args())
                        args.push_back(value(arg));
                    Words::op(w.functions, spv::Op::OpExtInst, args);
                }
                return;
            }
            bool read = name == "air.read_texture_2d.v4f32"||name=="air.read_texture_2d.v4f16",
                 write = name == "air.write_texture_2d.v4f32"||name=="air.write_texture_2d.v4f16";
            if (read || write) {
                unsigned controls=read?2:3;
                if (call->arg_size()!=controls+1 && call->arg_size()!=controls+2)
                    error(i, "unsupported texture intrinsic argument count");
                auto *arg = dyn_cast<Argument>(call->getArgOperand(0));
                if (!arg || !images.count(arg->getArgNo()))
                    error(i, "texture intrinsic requires root image argument");
                auto &image = images.at(arg->getArgNo());
                if (image.arg.sampled || !(image.arg.access & (read ? MINE_AIR_READ : MINE_AIR_WRITE)))
                    error(i, "texture access contradicts metadata");
                auto *coord = dyn_cast<FixedVectorType>(call->getArgOperand(1)->getType());
                if (!coord || coord->getNumElements() != 2 ||
                    !coord->getElementType()->isIntegerTy(32))
                    error(i, "texture coordinate must be int2/uint2");
                auto *result = dyn_cast<FixedVectorType>(read ? call->getType()
                                                              : call->getArgOperand(2)->getType());
                if (!result || result->getNumElements() != 4 ||
                    (image.arg.kind==MINE_AIR_F16?!result->getElementType()->isHalfTy():!result->getElementType()->isFloatTy()) ||
                    (write && !call->getType()->isVoidTy()))
                    error(i, "texture data must be float4");
                for (unsigned n=controls; n<call->arg_size(); n++) {
                    auto *c = dyn_cast<ConstantInt>(call->getArgOperand(n));
                    uint64_t expected=n==controls?0:(read?1:2);
                    if (!c || c->getBitWidth() != 32 || c->getZExtValue() != expected)
                        error(i,"texture access requires level zero and a matching optional access marker");
                }
                const auto coordinate=value(call->getArgOperand(1));
                const bool half=image.arg.kind==MINE_AIR_F16;
                auto *float4=FixedVectorType::get(Type::getFloatTy(k.fn->getContext()),4);
                if (read) {
                    const auto texel=half ? w.id() : id;
                    if (usesSampledImage(image.arg))
                        Words::op(w.functions,spv::Op::OpImageFetch,{type(float4),texel,image.value,coordinate,
                            uint32_t(spv::ImageOperandsMask::Lod),constant(tU32,0)});
                    else
                        Words::op(w.functions,spv::Op::OpImageRead,{type(float4),texel,image.value,coordinate});
                    if (half)
                        Words::op(w.functions,spv::Op::OpFConvert,{type(call->getType()),id,texel});
                } else {
                    auto texel=value(call->getArgOperand(2));
                    if (half) {
                        const auto widened=w.id();
                        Words::op(w.functions,spv::Op::OpFConvert,{type(float4),widened,texel});
                        texel=widened;
                    }
                    Words::op(w.functions,spv::Op::OpImageWrite,{image.value,coordinate,texel});
                }
                return;
            }
            if (name.find("texture") != std::string::npos)
                error(
                    i,
                    "unsupported texture intrinsic (sampling/half/integer/array/MS not admitted)");
        }
        if (auto *shuffle = dyn_cast<ShuffleVectorInst>(&i)) {
            Value *left = shuffle->getOperand(0), *right = shuffle->getOperand(1);
            auto *vector = dyn_cast<FixedVectorType>(left->getType());
            if (!vector)
                error(i, "scalable vector shuffle unsupported");
            unsigned width = vector->getNumElements();
            if (isa<PoisonValue>(left) && llvm::none_of(shuffle->getShuffleMask(),
                [&](int lane) { return lane >= 0 && unsigned(lane) < width; }))
                left = right;
            if (isa<PoisonValue>(right) && llvm::none_of(shuffle->getShuffleMask(),
                [&](int lane) { return lane >= int(width); }))
                right = left;
            std::vector<uint32_t> args{type(i.getType()), id, value(left), value(right)};
            for (int index : shuffle->getShuffleMask()) {
                // LLVM's negative mask element denotes poison, whereas a
                // SPIR-V undefined selector is not a poison propagation rule.
                if(index<0){
                    std::set<std::pair<const Value*,unsigned>>seen;unsigned lane=unsigned(args.size()-4);
                    if(observedLane(shuffle,lane,seen))error(i,"observable poison shuffle mask unsupported");
                    args.push_back(0xffffffffu);
                }else args.push_back(uint32_t(index));
            }
            Words::op(w.functions, spv::Op::OpVectorShuffle, args);
            return;
        }
        if(auto *cast=dyn_cast<BitCastInst>(&i);cast && cast->getType()->isPointerTy() &&
           cast->getOperand(0)->getType()==cast->getType()) {
            auto *input=cast->getOperand(0);
            if(auto shared=sharedPointers.find(input);shared!=sharedPointers.end()) {
                sharedPointers[cast]=shared->second;
                if (auto dynamic=dynamicAddresses.find(input);dynamic!=dynamicAddresses.end())
                    dynamicAddresses[cast]=dynamic->second;
            }
            else if(auto owner=pointerOwner.find(input);owner!=pointerOwner.end() && !buffers.at(owner->second).arg.record) {
                pointerOwner[cast]=owner->second;
                if(auto offset=scalarOffsets.find(input);offset!=scalarOffsets.end())scalarOffsets[cast]=offset->second;
            } else error(i,"pointer bitcast requires a reflected word buffer");
            values[cast]=value(input);
            return;
        }
        if (auto *g = dyn_cast<GetElementPtrInst>(&i)) {
            if (auto *global=dyn_cast<GlobalVariable>(g->getPointerOperand());global && global->getAddressSpace()==3) {
                sharedAccess(*g,*global,id);
                return;
            }
            if (auto input=dynamicAddresses.find(g->getPointerOperand());input!=dynamicAddresses.end()) {
                const auto base=input->second;
                if (g->getNumIndices()!=1 || g->getSourceElementType()!=sharedArguments.at(base.index).arg->sharedElement)
                    error(i,"dynamic threadgroup GEP requires its declared element type and one index");
                uint32_t offset=wordIndex(*g);
                if (!isa<Argument>(g->getPointerOperand())) {
                    uint32_t sum=w.id();
                    Words::op(w.functions,spv::Op::OpIAdd,{tU32,sum,base.offset,offset});
                    offset=sum;
                }
                dynamicAddress(*g,base.index,offset,id);
                return;
            }
            auto owner = pointerOwner.find(g->getPointerOperand());
            if (owner == pointerOwner.end())
                error(i, "GEP pointer has no reflected buffer");
            auto &b = buffers.at(owner->second);
            bool root = isa<Argument>(g->getPointerOperand());
            if (b.arg.record) {
                recordAccess(*g,b,id,root);
            } else {
                if (g->getNumIndices()!=1 || scalar(g->getSourceElementType())!=b.arg.kind)
                    error(i,"scalar buffer GEP requires one index and matching type");
                uint32_t ix=wordIndex(*g);
                if(auto base=scalarOffsets.find(g->getPointerOperand());base!=scalarOffsets.end()) {
                    auto sum=w.id();
                    Words::op(w.functions,spv::Op::OpIAdd,{tU32,sum,base->second,ix});
                    ix=sum;
                }
                scalarOffsets[g]=ix;
                Words::op(w.functions, spv::Op::OpAccessChain,
                          {storagePointer(bufferType(b.arg)), id, b.var, constant(tU32, 0), ix});
            }
            pointerOwner[&i] = owner->second;
            return;
        }
        if (auto *l = dyn_cast<LoadInst>(&i)) {
            if(l->isVolatile() || l->isAtomic() || (!l->getType()->isIntegerTy(8) && l->getAlign().value()<4))
                error(i,"unsupported load volatility/atomic/alignment");
            auto *pointer=l->getPointerOperand();
            uint32_t memory=memoryElement(i,pointer,l->getType(),MINE_AIR_READ);
            uint32_t output=type(l->getType()),loaded=memory==output?id:w.id();
            Words::op(w.functions,spv::Op::OpLoad,{memory,loaded,value(pointer)});
            if(loaded!=id)Words::op(w.functions,memory==tStorageU8?spv::Op::OpUConvert:spv::Op::OpBitcast,{output,id,loaded});
            return;
        }
        if (auto *s = dyn_cast<StoreInst>(&i)) {
            if(s->isVolatile() || s->isAtomic() || (!s->getValueOperand()->getType()->isIntegerTy(8) && s->getAlign().value()<4))
                error(i,"unsupported store volatility/atomic/alignment");
            auto *pointer=s->getPointerOperand(),*input=s->getValueOperand();
            uint32_t memory=memoryElement(i,pointer,input->getType(),MINE_AIR_WRITE),word=value(input);
            if(memory!=type(input->getType())) {
                auto bits=w.id();
                Words::op(w.functions,memory==tStorageU8?spv::Op::OpUConvert:spv::Op::OpBitcast,{memory,bits,word});
                word=bits;
            }
            Words::op(w.functions,spv::Op::OpStore,{value(pointer),word});
            return;
        }
        if (auto *x = dyn_cast<ExtractElementInst>(&i)) {
            auto *vector = x->getVectorOperand();
            auto *t = dyn_cast<FixedVectorType>(vector->getType());
            auto *n = dyn_cast<ConstantInt>(x->getIndexOperand());
            if (!t || !n || n->getZExtValue() >= t->getNumElements())
                error(i, "vector extraction requires constant in-range component");
            Words::op(w.functions, spv::Op::OpCompositeExtract,
                      {type(x->getType()), id, value(vector), uint32_t(n->getZExtValue())});
            return;
        }
        if (auto *x = dyn_cast<InsertElementInst>(&i)) {
            auto *t = cast<FixedVectorType>(x->getType());
            auto *n = dyn_cast<ConstantInt>(x->getOperand(2));
            if (!n || n->getZExtValue() >= t->getNumElements())
                error(i, "vector insertion requires constant in-range component");
            if (isa<PoisonValue>(x->getOperand(0))) {
                for (unsigned lane=0; lane<t->getNumElements(); ++lane) {
                    std::set<std::pair<const Value *, unsigned>> seen;
                    if (lane != n->getZExtValue() && observedLane(x,lane,seen))
                        error(i, "observable poison vector lanes unsupported");
                }
                // Every lane other than the inserted one is unobservable.
                SmallVector<uint32_t, 6> operands{type(t),id};
                operands.append(t->getNumElements(),value(x->getOperand(1)));
                Words::op(w.functions,spv::Op::OpCompositeConstruct,
                          std::span<const uint32_t>(operands.data(),operands.size()));
                return;
            }
            Words::op(w.functions, spv::Op::OpCompositeInsert,
                      {type(x->getType()), id, value(x->getOperand(1)), value(x->getOperand(0)),
                       uint32_t(n->getZExtValue())});
            return;
        }
        if (auto *p = dyn_cast<PHINode>(&i)) {
            std::vector<uint32_t> a{type(p->getType()), id};
            for (unsigned n = 0; n < p->getNumIncomingValues(); n++) {
                a.push_back(value(p->getIncomingValue(n)));
                a.push_back(labels.at(p->getIncomingBlock(n)));
            }
            Words::op(w.functions, spv::Op::OpPhi, a);
            return;
        }
        if (auto *b = dyn_cast<BranchInst>(&i)) {
            if(auto loop=loopMerges.find(i.getParent());loop!=loopMerges.end())
                Words::op(w.functions,spv::Op::OpLoopMerge,{loop->second.first,loop->second.second,0});
            else if(auto merge=merges.find(i.getParent());merge!=merges.end())
                Words::op(w.functions, spv::Op::OpSelectionMerge, {merge->second,0});
            if (b->isUnconditional())
                Words::op(w.functions, spv::Op::OpBranch, {labels.at(b->getSuccessor(0))});
            else {
                Words::op(w.functions, spv::Op::OpBranchConditional,
                          {value(b->getCondition()), labels.at(b->getSuccessor(0)),
                           labels.at(b->getSuccessor(1))});
            }
            return;
        }
        if (isa<ReturnInst>(i)) {
            Words::op(w.functions, spv::Op::OpReturn, {});
            return;
        }
        if (auto *c = dyn_cast<ICmpInst>(&i)) {
            spv::Op op;
            switch (c->getPredicate()) {
            case CmpInst::ICMP_EQ:
                op = spv::Op::OpIEqual;
                break;
            case CmpInst::ICMP_NE:
                op = spv::Op::OpINotEqual;
                break;
            case CmpInst::ICMP_ULT:
                op = spv::Op::OpULessThan;
                break;
            case CmpInst::ICMP_ULE:
                op = spv::Op::OpULessThanEqual;
                break;
            case CmpInst::ICMP_UGT:
                op = spv::Op::OpUGreaterThan;
                break;
            case CmpInst::ICMP_UGE:
                op = spv::Op::OpUGreaterThanEqual;
                break;
            case CmpInst::ICMP_SLT:
                op = spv::Op::OpSLessThan;
                break;
            case CmpInst::ICMP_SLE:
                op = spv::Op::OpSLessThanEqual;
                break;
            case CmpInst::ICMP_SGT:
                op = spv::Op::OpSGreaterThan;
                break;
            case CmpInst::ICMP_SGE:
                op = spv::Op::OpSGreaterThanEqual;
                break;
            default:
                error(i, "unsupported integer comparison");
            }
            Type *operandType = c->getOperand(0)->getType();
            const bool byte = operandType->isIntegerTy(8);
            if (!byte && !operandType->getScalarType()->isIntegerTy(32))
                error(i, "icmp requires scalar i8 or scalar/vector i32 operands");
            auto operand = [&](Value *v) {
                uint32_t word = value(v);
                // SSA bytes occupy the low eight bits of a zero-extended word.
                if (!byte || !c->isSigned()) return word;
                uint32_t extended = w.id();
                signExtendByte(extended, word);
                return extended;
            };
            Words::op(w.functions, op,
                      {type(c->getType()), id, operand(c->getOperand(0)), operand(c->getOperand(1))});
            return;
        }
        if (auto *compare = dyn_cast<FCmpInst>(&i)) {
            if (!compare->getOperand(0)->getType()->getScalarType()->isFloatTy()&&!compare->getOperand(0)->getType()->getScalarType()->isHalfTy())
                error(i, "fcmp requires f32 scalar/vector");
            if (compare->getPredicate() == CmpInst::FCMP_ORD ||
                compare->getPredicate() == CmpInst::FCMP_UNO) {
                uint32_t t = type(i.getType()), a = w.id(), b = w.id();
                Words::op(w.functions, spv::Op::OpIsNan, {t,a,value(compare->getOperand(0))});
                Words::op(w.functions, spv::Op::OpIsNan, {t,b,value(compare->getOperand(1))});
                bool unordered = compare->getPredicate() == CmpInst::FCMP_UNO;
                uint32_t any = unordered ? id : w.id();
                Words::op(w.functions, spv::Op::OpLogicalOr, {t,any,a,b});
                if (!unordered)
                    Words::op(w.functions, spv::Op::OpLogicalNot, {t,id,any});
                return;
            }
            spv::Op op;
            switch (compare->getPredicate()) {
            case CmpInst::FCMP_OEQ: op = spv::Op::OpFOrdEqual; break;
            case CmpInst::FCMP_OGT: op = spv::Op::OpFOrdGreaterThan; break;
            case CmpInst::FCMP_OGE: op = spv::Op::OpFOrdGreaterThanEqual; break;
            case CmpInst::FCMP_OLT: op = spv::Op::OpFOrdLessThan; break;
            case CmpInst::FCMP_OLE: op = spv::Op::OpFOrdLessThanEqual; break;
            case CmpInst::FCMP_ONE: op = spv::Op::OpFOrdNotEqual; break;
            case CmpInst::FCMP_UEQ: op = spv::Op::OpFUnordEqual; break;
            case CmpInst::FCMP_UGT: op = spv::Op::OpFUnordGreaterThan; break;
            case CmpInst::FCMP_UGE: op = spv::Op::OpFUnordGreaterThanEqual; break;
            case CmpInst::FCMP_ULT: op = spv::Op::OpFUnordLessThan; break;
            case CmpInst::FCMP_ULE: op = spv::Op::OpFUnordLessThanEqual; break;
            case CmpInst::FCMP_UNE: op = spv::Op::OpFUnordNotEqual; break;
            default: error(i, "constant floating predicate unsupported");
            }
            Words::op(w.functions, op, {type(i.getType()), id,
                      value(compare->getOperand(0)), value(compare->getOperand(1))});
            return;
        }
        if(auto*cast=dyn_cast<BitCastInst>(&i)){
            auto bits=[&](Type *type){auto*scalar=type->getScalarType();unsigned width=scalar->isHalfTy()?16u:(scalar->isFloatTy()||scalar->isIntegerTy(32))?32u:0u;return width?width*lanes(type):0u;};
            if(!bits(cast->getSrcTy())||bits(cast->getSrcTy())!=bits(cast->getDestTy()))error(i,"bitcast requires equal-width f16/f32/i32 scalar/vector values");
            Words::op(w.functions,spv::Op::OpBitcast,{type(i.getType()),id,value(i.getOperand(0))});return;
        }
        if(i.getOpcode()==Instruction::FPTrunc||i.getOpcode()==Instruction::FPExt){
            auto*from=i.getOperand(0)->getType();auto*to=i.getType();
            if(lanes(from)!=lanes(to)||!((from->getScalarType()->isHalfTy()&&to->getScalarType()->isFloatTy())||(from->getScalarType()->isFloatTy()&&to->getScalarType()->isHalfTy())))error(i,"floating-width conversion requires matching f16/f32 lanes");
            Words::op(w.functions,spv::Op::OpFConvert,{type(to),id,value(i.getOperand(0))});return;
        }
        if (i.getOpcode() == Instruction::FNeg) {
            Words::op(w.functions, spv::Op::OpFNegate, {type(i.getType()), id, value(i.getOperand(0))});
            return;
        }
        if (i.getOpcode() == Instruction::UIToFP || i.getOpcode() == Instruction::SIToFP ||
            i.getOpcode() == Instruction::FPToUI || i.getOpcode() == Instruction::FPToSI) {
            convert(i, i.getOperand(0), i.getOpcode());
            return;
        }
        if (isa<ZExtInst>(i) || isa<SExtInst>(i) || isa<TruncInst>(i)) {
            convertInteger(i);
            return;
        }
        if (auto *s = dyn_cast<SelectInst>(&i)) {
            uint32_t condition=value(s->getCondition());
            if (s->getType()->isPointerTy() && s->getType()->getPointerAddressSpace()==3) {
                auto yes=dynamicAddresses.find(s->getTrueValue()),no=dynamicAddresses.find(s->getFalseValue());
                if (yes==dynamicAddresses.end() || no==dynamicAddresses.end() || yes->second.index!=no->second.index)
                    error(i,"threadgroup pointer selection requires two offsets in the same dynamic allocation");
                uint32_t offset=w.id();
                Words::op(w.functions,spv::Op::OpSelect,{tU32,offset,condition,yes->second.offset,no->second.offset});
                dynamicAddress(*s,yes->second.index,offset,id);
                return;
            }
            // SPIR-V 1.3 requires a vector predicate for a vector result.
            // LLVM also permits one scalar bool to select an entire vector.
            if(s->getCondition()->getType()->isIntegerTy(1))if(auto*vector=dyn_cast<FixedVectorType>(s->getType())){
                auto*predicate=FixedVectorType::get(Type::getInt1Ty(k.fn->getContext()),vector->getNumElements());
                uint32_t broadcast=w.id();std::vector<uint32_t>args{type(predicate),broadcast};args.insert(args.end(),vector->getNumElements(),condition);Words::op(w.functions,spv::Op::OpCompositeConstruct,args);condition=broadcast;
            }
            Words::op(w.functions, spv::Op::OpSelect,
                      {type(s->getType()), id, condition, value(s->getTrueValue()),
                       value(s->getFalseValue())});
            return;
        }
        if (auto *b = dyn_cast<BinaryOperator>(&i)) {
            if (i.getOpcode()==Instruction::FDiv && i.getType()->getScalarType()->isHalfTy() &&
                !b->getFastMathFlags().allowReciprocal()) {
                strictHalfDivision(*b,id); return;
            }
            spv::Op op;
            switch (i.getOpcode()) {
            case Instruction::Add:
                op = spv::Op::OpIAdd;
                break;
            case Instruction::Sub:
                op = spv::Op::OpISub;
                break;
            case Instruction::Mul:
                op = spv::Op::OpIMul;
                break;
            case Instruction::SDiv:
                op = spv::Op::OpSDiv;
                break;
            case Instruction::SRem:
                op = spv::Op::OpSRem;
                break;
            case Instruction::URem:
                op = spv::Op::OpUMod;
                break;
            case Instruction::And:
                op = spv::Op::OpBitwiseAnd;
                break;
            case Instruction::Or:
                op = spv::Op::OpBitwiseOr;
                break;
            case Instruction::Xor:
                op = spv::Op::OpBitwiseXor;
                break;
            case Instruction::Shl:
                op = spv::Op::OpShiftLeftLogical;
                break;
            case Instruction::LShr:
                op = spv::Op::OpShiftRightLogical;
                break;
            case Instruction::AShr:
                op = spv::Op::OpShiftRightArithmetic;
                break;
            case Instruction::FAdd:
                op = spv::Op::OpFAdd;
                break;
            case Instruction::FSub:
                op = spv::Op::OpFSub;
                break;
            case Instruction::FMul:
                op = spv::Op::OpFMul;
                break;
            case Instruction::FDiv:
                op = spv::Op::OpFDiv;
                break;
            case Instruction::FRem:
                op = spv::Op::OpFRem;
                break;
            default:
                error(i, "unsupported binary opcode");
            }
            if (i.getType()->getScalarType()->isIntegerTy(1)) {
                if (i.getOpcode() == Instruction::And)
                    op = spv::Op::OpLogicalAnd;
                else if (i.getOpcode() == Instruction::Or)
                    op = spv::Op::OpLogicalOr;
                else if (i.getOpcode() == Instruction::Xor)
                    op = spv::Op::OpLogicalNotEqual;
                else
                    error(i, "unsupported boolean arithmetic opcode");
            }
            uint32_t t = type(i.getType());
            Words::op(w.functions, op, {t, id, value(b->getOperand(0)), value(b->getOperand(1))});
            if (i.getType()->isFPOrFPVectorTy())
                Words::op(w.annotations, spv::Op::OpDecorate,
                          {id, uint32_t(spv::Decoration::NoContraction)});
            return;
        }
        error(i, "unsupported instruction");
    }
    std::shared_ptr<Payload> emit(const uint32_t local[3], bool guarded,bool allowRegions) {
        // analyze() has populated the actual legalized entry body. Kernel's
        // source contract survives the local CFG clone, unlike module metadata.
        fp32Flush=k.fp32AllowFlush&&requiresFloat32Denorm();
        for (auto *block:order) for (const auto &instruction:*block) {
            const auto *call=dyn_cast<CallInst>(&instruction);
            if (call && call->getCalledFunction() && call->getCalledFunction()->getName()=="air.wg.barrier")
                usesBarrier=true;
        }
        const bool regions=allowRegions && usesBarrier;
        setup(local,guarded,regions);
        uint32_t extent=0,groupOrigin=0;
        std::map<spv::BuiltIn,uint32_t> invocationValues;
        Words::op(w.functions, spv::Op::OpFunction, {tVoid, fn, 0, tFn});
        if(guarded){
            const auto push=uint32_t(spv::StorageClass::PushConstant);
            uint32_t structure=w.id(),pointer=w.id(),vectorPointer=w.id(),bounds=w.id();
            std::vector<uint32_t> fields(1+(regions?5:1),tV3);
            fields[0]=structure;
            Words::op(w.types,spv::Op::OpTypeStruct,fields);
            Words::op(w.annotations,spv::Op::OpDecorate,{structure,uint32_t(spv::Decoration::Block)});
            for (unsigned i=0;i+1<fields.size();++i)
                Words::op(w.annotations,spv::Op::OpMemberDecorate,{structure,i,uint32_t(spv::Decoration::Offset),16*i});
            Words::op(w.types,spv::Op::OpTypePointer,{pointer,push,structure});
            Words::op(w.types,spv::Op::OpTypePointer,{vectorPointer,push,tV3});
            Words::op(w.globals,spv::Op::OpVariable,{pointer,bounds,push});
            Words::op(w.functions,spv::Op::OpLabel,{w.id()});
            const auto field=[&](unsigned member) {
                uint32_t address=w.id(),result=w.id();
                Words::op(w.functions,spv::Op::OpAccessChain,{vectorPointer,address,bounds,constant(tU32,member)});
                Words::op(w.functions,spv::Op::OpLoad,{tV3,result,address});
                return result;
            };
            uint32_t raw=regions?w.id():gidValue;
            Words::op(w.functions,spv::Op::OpLoad,{tV3,raw,gidVar});
            if (regions) {
                // Each physical dispatch consists entirely of active Metal lanes.
                // All lanes enter the original kernel and its workgroup barriers.
                Words::op(w.functions,spv::Op::OpIAdd,{tV3,gidValue,raw,field(1)});
                for (const auto &arg:k.args) {
                    if (arg.invocation==spv::BuiltIn::WorkgroupId) groupOrigin=field(2);
                    if (arg.invocation==spv::BuiltIn::NumWorkgroups) invocationValues[*arg.invocation]=field(3);
                    if (arg.invocation==spv::BuiltIn::EnqueuedWorkgroupSize) invocationValues[*arg.invocation]=field(4);
                    if (arg.invocation==spv::BuiltIn::GlobalSize) extent=field(0);
                }
                Words::op(w.functions,spv::Op::OpBranch,{labels.at(&k.fn->getEntryBlock())});
            } else {
                extent=field(0);
                uint32_t outside=w.id(),test=w.id(),inside=w.id();
                uint32_t bool3=type(FixedVectorType::get(Type::getInt1Ty(k.fn->getContext()),3));
                Words::op(w.functions,spv::Op::OpULessThan,{bool3,test,gidValue,extent});
                Words::op(w.functions,spv::Op::OpAll,{tBool,inside,test});
                Words::op(w.functions,spv::Op::OpSelectionMerge,{labels.at(&k.fn->getEntryBlock()),uint32_t(spv::SelectionControlMask::MaskNone)});
                Words::op(w.functions,spv::Op::OpBranchConditional,{inside,labels.at(&k.fn->getEntryBlock()),outside});
                Words::op(w.functions,spv::Op::OpLabel,{outside});
                Words::op(w.functions,spv::Op::OpReturn,{});
            }
        }
        for (BasicBlock *b : order) {
            Words::op(w.functions, spv::Op::OpLabel, {labels.at(b)});
            if (b == &k.fn->getEntryBlock()) {
                if(!guarded)Words::op(w.functions, spv::Op::OpLoad, {tV3, gidValue, gidVar});
                for (auto &[index,memory]:sharedArguments) {
                    auto *arg=k.fn->getArg(index);
                    dynamicAddress(*arg,index,constant(tU32,0),values.at(arg));
                }
                for (auto [role,var]:invocationVariables) {
                    auto id=w.id();
                    auto sourceType=role==spv::BuiltIn::LocalInvocationIndex?tU32:tV3;
                    Words::op(w.functions,spv::Op::OpLoad,{sourceType,id,var});
                    if (groupOrigin && role==spv::BuiltIn::WorkgroupId) {
                        uint32_t logical=w.id();
                        Words::op(w.functions,spv::Op::OpIAdd,{tV3,logical,id,groupOrigin});
                        id=logical;
                    }
                    invocationValues[role]=id;
                }
                if (nominalGroupSize) {
                    uint32_t actual=nominalGroupSize;
                    if (!regions) invocationValues[spv::BuiltIn::EnqueuedWorkgroupSize]=nominalGroupSize;
                    if (!regions && guarded && invocationValues.count(spv::BuiltIn::LocalInvocationId)) {
                        // Metal counts active lanes in the final partial group.
                        // gid-local is its origin even when the dispatch is 3D.
                        uint32_t origin=w.id(),remaining=w.id();
                        uint32_t localId=invocationValues.at(spv::BuiltIn::LocalInvocationId);
                        Words::op(w.functions,spv::Op::OpISub,{tV3,origin,gidValue,localId});
                        Words::op(w.functions,spv::Op::OpISub,{tV3,remaining,extent,origin});
                        actual=w.id();
                        Words::op(w.functions,spv::Op::OpExtInst,{tV3,actual,glslImport(),38,remaining,nominalGroupSize}); // UMin
                        for (const auto &arg:k.args) if (arg.invocation==spv::BuiltIn::LocalInvocationIndex) {
                            // Metal packs local indices using the active width and height.
                            auto lane=[&](uint32_t vector,unsigned axis) {
                                uint32_t id=w.id();
                                Words::op(w.functions,spv::Op::OpCompositeExtract,{tU32,id,vector,axis});
                                return id;
                            };
                            uint32_t plane=w.id(),row=w.id(),offset=w.id(),index=w.id();
                            Words::op(w.functions,spv::Op::OpIMul,{tU32,plane,lane(actual,1),lane(localId,2)});
                            Words::op(w.functions,spv::Op::OpIAdd,{tU32,row,plane,lane(localId,1)});
                            Words::op(w.functions,spv::Op::OpIMul,{tU32,offset,row,lane(actual,0)});
                            Words::op(w.functions,spv::Op::OpIAdd,{tU32,index,offset,lane(localId,0)});
                            invocationValues[spv::BuiltIn::LocalInvocationIndex]=index;
                        }
                    }
                    invocationValues[spv::BuiltIn::WorkgroupSize]=actual;
                }
                for (const auto &a:k.args) {
                    if (!a.gid && !a.invocation) continue;
                    auto *arg=k.fn->getArg(a.index);
                    auto target=type(arg->getType());
                    if (a.invocation==spv::BuiltIn::GlobalSize) {
                        if (!extent) {
                            extent=w.id();
                            Words::op(w.functions,spv::Op::OpIMul,{tV3,extent,invocationValues.at(spv::BuiltIn::NumWorkgroups),nominalGroupSize});
                        }
                        invocationValues[*a.invocation]=extent;
                    }
                    uint32_t source=a.invocation?invocationValues.at(*a.invocation):gidValue;
                    uint32_t result=values[arg];
                    if (a.invocation==spv::BuiltIn::LocalInvocationIndex || target==tV3) {
                        values[arg]=source;
                        continue;
                    }
                    if (source==result) continue;
                    if (target==tU32)
                        Words::op(w.functions,spv::Op::OpCompositeExtract,{tU32,result,source,0});
                    else
                        Words::op(w.functions,spv::Op::OpVectorShuffle,{target,result,source,source,0,1});
                }
                for (auto &[n, image] : images)
                    Words::op(w.functions, spv::Op::OpLoad, {imageTypes.at(imageKey(image.arg)).first, image.value, image.var});
                for (auto &[n, buf] : buffers) {
                    if (buf.elementPointer)
                        Words::op(w.functions, spv::Op::OpAccessChain,
                                  {storagePointer(bufferType(buf.arg)),
                                   buf.elementPointer,buf.var,constant(tU32,0),constant(tU32,0)});
                }
            }
            for (Instruction &i : *b)
                emitInstruction(i);
        }
        Words::op(w.functions, spv::Op::OpFunctionEnd, {});
        w.functions.insert(w.functions.end(),halfDivisionBody.begin(),halfDivisionBody.end());
        w.functions.insert(w.functions.end(),integerHalfBody.begin(),integerHalfBody.end());
        auto p = std::make_shared<Payload>();
        p->words = w.finish();
        p->localSizeWord = w.entryOffset() + localSizeWord;
        if (nominalGroupSize)
            p->localConstantWord=w.entryOffset()+w.entry.size()+w.debug.size()+w.annotations.size()+localConstantWord;
        p->dynamicGroup=dynamicGroup;
        const auto typesOffset=w.entryOffset()+w.entry.size()+w.debug.size()+w.annotations.size();
        for (auto &slot:p->dynamicGroup) slot.word+=uint32_t(typesOffset);
        p->entry = k.name;
        p->flags = (allowRegions ? MINE_AIR_DISPATCH_REGIONS : 0) |
                   (guarded ? MINE_AIR_DISPATCH_GUARD : 0) |
                   (formatIndependentImages ? MINE_AIR_BIND_TEXTURE_FORMATS : 0);
        p->requirements=tF16?(MINE_AIR_REQUIRE_FLOAT16_IEEE|
            (fp32Flush?MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ:requiresFloat32Denorm()?MINE_AIR_REQUIRE_FLOAT32_DENORM:0)):0;
        if(tStorageU8)p->requirements|=MINE_AIR_REQUIRE_STORAGE8;
        if(usesBarrier)p->requirements|=MINE_AIR_REQUIRE_FULL_WORKGROUPS;
        p->sharedBytes=sharedBytes;
        std::copy(local, local + 3, p->local);
        for (auto &a : k.args)
            if (!a.gid && !a.invocation && !a.sharedElement) {
                if (a.image) {
                    const bool sampled=usesSampledImage(a);
                    const auto kind=sampled ? MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D : MINE_AIR_RESOURCE_IMAGE_2D;
                    const auto component=a.kind==MINE_AIR_F16 ? MINE_AIR_IMAGE_RGBA16_FLOAT : MINE_AIR_IMAGE_RGBA32_FLOAT;
                    const auto format=formatIndependentImages&&!sampled ? MINE_AIR_IMAGE_NONE : component;
                    p->resources.push_back({a.index,1,a.binding,kind,a.access,a.kind,4,0,format,0});
                } else {
                    p->bindings.push_back({a.index, 0, a.binding, a.access, a.kind, a.stride});
                    p->resources.push_back({a.index, 0, a.binding, MINE_AIR_RESOURCE_BUFFER,
                                            a.access, a.kind, 1, a.stride, MINE_AIR_IMAGE_NONE, 0});
                }
            }
        for(auto&[word,sampler]:samplers)p->samplers.push_back(sampler.info);
        std::sort(p->samplers.begin(),p->samplers.end(),[](auto&a,auto&b){return a.binding<b.binding;});
        return p;
    }
};
#include "air_render.inc"
#include "air_argument_buffer.inc"
#include "air_kernel_reflection.inc"
#include "air_argument_lower.inc"
extern "C" {
int mine_air_parse_library(const void *bytes, size_t size, uint32_t encoding,
                           mine_air_library **out, char *message, size_t cap) {
    if (out)
        *out = nullptr;
    diag(message, cap, "");
    try {
        if (!bytes || !size || !out || encoding > 2)
            throw Failure(MINE_AIR_INVALID, "invalid parse arguments");
        auto start = Clock::now();
        auto p = std::make_unique<mine_air_library>();
        p->fingerprint = hash_bytes(bytes, size);
        p->context = std::make_unique<LLVMContext>();
        p->input = MemoryBuffer::getMemBufferCopy(StringRef((const char *)bytes, size), "own-air");
        bool bitcode = isBitcode(static_cast<const unsigned char *>(bytes),
                                 static_cast<const unsigned char *>(bytes) + size);
        if ((encoding == MINE_AIR_LLVM_IR && bitcode) ||
            (encoding == MINE_AIR_LLVM_BITCODE && !bitcode))
            throw Failure(MINE_AIR_INVALID, "input does not match requested encoding");
        if (bitcode) {
            auto parsed = parseBitcodeFile(p->input->getMemBufferRef(), *p->context);
            if (!parsed)
                throw Failure(MINE_AIR_INVALID, toString(parsed.takeError()));
            p->ir = std::move(*parsed);
        } else {
            SMDiagnostic error;
            p->ir = parseIR(p->input->getMemBufferRef(), error, *p->context);
            if (!p->ir) {
                std::string text;
                raw_string_ostream s(text);
                error.print("AIR", s);
                throw Failure(MINE_AIR_INVALID, s.str());
            }
        }
        std::string verify;
        raw_string_ostream stream(verify);
        if (verifyModule(*p->ir, &stream))
            throw Failure(MINE_AIR_INVALID, "LLVM verifier: " + stream.str());
        flattenAirArgumentBuffers(*p->ir,p->indirectBindings);
        p->kernels = metadata(*p->ir);
        p->metrics.parse_ns = ns(start);
        p->metrics.peak_rss_kib = peak();
        *out = p.release();
        return 0;
    } catch (const Failure &e) {
        diag(message, cap, e.what());
        return e.code;
    } catch (const std::exception &e) {
        diag(message, cap, e.what());
        return MINE_AIR_INTERNAL;
    }
}
void mine_air_library_destroy(mine_air_library *p) {
    delete p;
}
size_t mine_air_library_kernel_count(const mine_air_library *p) {
    return p ? p->kernels.size() : 0;
}
const char *mine_air_library_kernel_name(const mine_air_library *p, size_t i) {
    return p && i < p->kernels.size() ? p->kernels[i].name.c_str() : nullptr;
}
mine_air_metrics mine_air_library_metrics(const mine_air_library *p) {
    return p ? p->metrics : mine_air_metrics{};
}
int mine_air_compile_kernel(mine_air_library *p, const char *entry, const mine_air_options *options,
                            mine_air_module **out, char *message, size_t cap) {
    if (out)
        *out = nullptr;
    diag(message, cap, "");
    try {
        if (!p || !entry || !out)
            throw Failure(MINE_AIR_INVALID, "invalid compile arguments");
        mine_air_options o = compileOptions(options);
        std::lock_guard lock(p->mutex);
        auto kernel = std::find_if(p->kernels.begin(), p->kernels.end(),
                                   [&](auto &k) { return k.name == entry; });
        if (kernel == p->kernels.end())
            throw Failure(MINE_AIR_NOT_FOUND, "AIR kernel not found: " + std::string(entry));
        const uint32_t flags=o.flags&kernelOptionFlags;
        const bool guarded=(flags&MINE_AIR_DISPATCH_GUARD)!=0;
        const std::array<uint32_t, 3> local{o.local_size[0], o.local_size[1], o.local_size[2]};
        auto module = std::make_unique<mine_air_module>();

        WorkgroupCache *cache = nullptr;
        TemplateKey key{p->fingerprint, kernel->name, flags};
        if (!(o.flags & MINE_AIR_DISABLE_CACHE)) {
            cache = &p->cache[{size_t(kernel - p->kernels.begin()), flags}];
            if (!cache->base)
                if (auto shared = lookupGlobal(key))
                    cache->base = std::move(shared);
            if (cache->base) {
                auto it = cache->variants.find(local);
                if (it != cache->variants.end()) {
                    module->data = it->second;
                } else {
                    auto start = Clock::now();
                    // Local-size specialization changes only reserved literal words.
                    // specializeLocal does not re-run spvValidate; the template
                    // was validated on first lowering. Do not evict variants:
                    // retained modules keep their shared payloads.
                    auto data = payloadForLocal(cache->base, local);
                    if (cache->variants.size() < maxWorkgroupVariants)
                        cache->variants.emplace(local, data);
                    module->data = std::move(data);
                    module->metrics.emit_ns = ns(start);
                }
                module->metrics.cache_hit = 1;
                module->metrics.peak_rss_kib = peak();
                *out = module.release();
                return 0;
            }
        }
        auto start = Clock::now();
        auto normalized = normalizeKernelCfg(*kernel);
        Lower lower(normalized?normalized->kernel:*kernel,(flags&MINE_AIR_BIND_TEXTURE_FORMATS)!=0);
        lower.analyze();
        module->metrics.lower_ns = ns(start);
        start = Clock::now();
        auto data = lower.emit(o.local_size,guarded,(flags&MINE_AIR_DISPATCH_REGIONS)!=0);
        if (auto bindings=p->indirectBindings.find(kernel->name); bindings!=p->indirectBindings.end())
            data->indirectBindings=bindings->second;
        module->metrics.emit_ns = ns(start);
        start = Clock::now();
        std::string text;
        auto result = validateSpirv(data->words.data(), data->words.size(), &text);
        module->metrics.validate_ns = ns(start);
        if (result != SPV_SUCCESS)
            throw Failure(MINE_AIR_SPIRV_INVALID, text);
        module->data = data;
        module->metrics.peak_rss_kib = peak();
        if (cache) {
            cache->variants.emplace(local, data);
            cache->base = data;
            admitGlobal(std::move(key), data);
        }
        *out = module.release();
        return 0;
    } catch (const Failure &e) {
        diag(message, cap, e.what());
        return e.code;
    } catch (const std::exception &e) {
        diag(message, cap, e.what());
        return MINE_AIR_INTERNAL;
    }
}
void mine_air_module_destroy(mine_air_module *p) {
    delete p;
}
const uint32_t *mine_air_module_words(const mine_air_module *p, size_t *n) {
    if (n)
        *n = p ? p->data->words.size() * 4 : 0;
    return p ? p->data->words.data() : nullptr;
}
const mine_air_binding *mine_air_module_bindings(const mine_air_module *p, size_t *n) {
    if (n)
        *n = p ? p->data->bindings.size() : 0;
    return p ? p->data->bindings.data() : nullptr;
}
const mine_air_resource *mine_air_module_resources(const mine_air_module *p, size_t *n) {
    if (n)
        *n = p ? p->data->resources.size() : 0;
    return p ? p->data->resources.data() : nullptr;
}
const mine_metal_indirect_binding *mine_air_module_indirect_bindings(const mine_air_module *module,size_t *count) {
    if (count) *count=module?module->data->indirectBindings.size():0;
    return module?module->data->indirectBindings.data():nullptr;
}
const mine_air_sampler *mine_air_module_samplers(const mine_air_module *p,size_t*n){if(n)*n=p?p->data->samplers.size():0;return p?p->data->samplers.data():nullptr;}
const uint32_t *mine_air_module_local_size(const mine_air_module *p) {
    return p ? p->data->local : nullptr;
}
uint32_t mine_air_module_flags(const mine_air_module *p){return p?p->data->flags:0;}
const char *mine_air_module_entry(const mine_air_module *p) {
    return p ? p->data->entry.c_str() : nullptr;
}
mine_air_metrics mine_air_module_metrics(const mine_air_module *p) {
    return p ? p->metrics : mine_air_metrics{};
}
int mine_air_cache_lookup(const uint8_t identity[32], const char *entry, const mine_air_options *options,
                          mine_air_module **out) {
    if (out)
        *out = nullptr;
    try {
        if (!identity || !entry || !out)
            throw Failure(MINE_AIR_INVALID, "invalid SPIR-V cache lookup");
        mine_air_options o = compileOptions(options);
        if (o.flags & MINE_AIR_DISABLE_CACHE)
            return MINE_AIR_NOT_FOUND;
        IdentityKey key;
        memcpy(key.id.data(), identity, 32);
        key.name = entry;
        key.flags=o.flags&kernelOptionFlags;
        auto base = lookupIdentity(key);
        if (!base)
            return MINE_AIR_NOT_FOUND;
        const std::array<uint32_t, 3> local{o.local_size[0], o.local_size[1], o.local_size[2]};
        auto module = std::make_unique<mine_air_module>();
        auto start = Clock::now();
        module->data = payloadForLocal(std::move(base), local);
        module->metrics.emit_ns = ns(start);
        module->metrics.cache_hit = 1;
        module->metrics.peak_rss_kib = peak();
        *out = module.release();
        return 0;
    } catch (const Failure &e) {
        return e.code;
    } catch (...) {
        return MINE_AIR_INTERNAL;
    }
}
int mine_air_cache_store(const uint8_t identity[32], const mine_air_module *module) {
    try {
        if (!identity || !module || !module->data || module->dispatchSized || module->data->entry.empty())
            throw Failure(MINE_AIR_INVALID, "invalid SPIR-V cache store");
        IdentityKey key;
        memcpy(key.id.data(), identity, 32);
        key.name = module->data->entry;
        key.flags=module->data->flags;
        admitIdentity(std::move(key), module->data);
        return 0;
    } catch (const Failure &e) {
        return e.code;
    } catch (...) {
        return MINE_AIR_INTERNAL;
    }
}
}

extern "C" uint32_t mine_air_module_requirements(const mine_air_module*m){return m&&m->data?m->data->requirements:0;}
extern "C" int mine_air_module_has_sized_threadgroup(const mine_air_module *module) {
    return module && module->dispatchSized;
}
extern "C" uint32_t mine_air_module_dynamic_threadgroup_mask(const mine_air_module *module) {
    uint32_t mask=0;
    if (module && module->data && !module->dispatchSized)
        for (auto slot:module->data->dynamicGroup) mask|=1u<<slot.index;
    return mask;
}
extern "C" int mine_air_module_size_threadgroup(const mine_air_module *module,const uint32_t lengths[31],
        mine_air_module **out,char *message,size_t capacity) {
    if (out) *out=nullptr;
    try {
        if (!module || !module->data || !out || !lengths || !mine_air_module_dynamic_threadgroup_mask(module))
            throw Failure(MINE_AIR_INVALID,"invalid dynamic threadgroup specialization");
        auto data=std::make_shared<Payload>(*module->data);
        for (auto slot:data->dynamicGroup) {
            uint32_t bytes=lengths[slot.index];
            if (!bytes || bytes%16 || bytes%slot.stride)
                throw Failure(MINE_AIR_INVALID,"dynamic threadgroup memory at index "+std::to_string(slot.index)+
                              " requires a nonzero length aligned to 16 bytes");
            if (bytes>UINT32_MAX-data->sharedBytes)
                throw Failure(MINE_AIR_UNSUPPORTED,"threadgroup memory byte count exceeds 32 bits");
            data->sharedBytes+=bytes;
            data->words[slot.word]=bytes/slot.stride;
        }
        auto result=std::make_unique<mine_air_module>();
        result->dispatchSized=true;
        result->data=std::move(data);
        *out=result.release();
        return MINE_AIR_OK;
    } catch (const Failure &e) { diag(message,capacity,e.what());return e.code; }
      catch (const std::exception &e) { diag(message,capacity,e.what());return MINE_AIR_INTERNAL; }
}
extern "C" uint32_t mine_air_module_workgroup_bytes(const mine_air_module*m){return m&&m->data?m->data->sharedBytes:0;}
