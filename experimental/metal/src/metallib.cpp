// SPDX-License-Identifier: MIT -- own bounded MTLB tag/section reader.
// Field layout was derived from read-only file headers; no external translator
// implementation or fixture is used. LLVM bitcode stays with frozen mine_air.
#include "../include/mine_metallib.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
using Clock = std::chrono::steady_clock;
static uint64_t elapsed(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
}
struct Error : std::runtime_error {
    int status;
    Error(int s, const std::string &m) : std::runtime_error(m), status(s) {}
};
static void invalid(const std::string &m) {
    throw Error(MINE_AIR_INVALID, "MTLB: " + m);
}
static void unsupported(const std::string &m) {
    throw Error(MINE_AIR_UNSUPPORTED, "MTLB: " + m);
}
static void diagnostic(char *out, size_t cap, const std::string &m) {
    if (out && cap) {
        size_t n = std::min(cap - 1, m.size());
        memcpy(out, m.data(), n);
        out[n] = 0;
    }
}
struct Span {
    uint64_t offset = 0, size = 0;
};
struct Reader {
    const std::vector<uint8_t> &bytes;
    void range(uint64_t offset, uint64_t size, const char *what) const {
        if (offset > bytes.size() || size > bytes.size() - offset)
            invalid(std::string(what) + " outside file");
    }
    uint64_t integer(uint64_t offset, unsigned width) const {
        range(offset, width, "integer");
        uint64_t n = 0;
        for (unsigned i = 0; i < width; i++)
            n |= uint64_t(bytes[offset + i]) << (i * 8);
        return n;
    }
    bool tag(uint64_t offset, const char *s) const {
        range(offset, 4, "tag");
        return !memcmp(bytes.data() + offset, s, 4);
    }
};
struct Entry {
    std::string name;
    mine_metallib_entry info{};
};
struct Prepared {
    std::unique_ptr<mine_air_library, decltype(&mine_air_library_destroy)> air{
        nullptr, mine_air_library_destroy};
    int status = MINE_AIR_INTERNAL;
    std::string message;
};
struct mine_metallib_library {
    std::vector<uint8_t> bytes;
    std::vector<Entry> entries;
    bool dynamic = false;
    std::string installName;
    std::vector<std::string> dependencies;
    std::map<std::pair<uint64_t, uint64_t>, Prepared> prepared;
    mine_metallib_metrics metrics{};
    std::mutex mutex;
};
static void readDynamicNames(mine_metallib_library &lib, const Reader &r, Span table) {
    r.range(table.offset, table.size, "dynamic library metadata");
    const uint64_t end = table.offset + table.size;
    uint64_t pos = table.offset;
    while (end - pos >= 4) {
        if (r.tag(pos, "ENDT")) {
            if (end - pos != 4) invalid("bytes after dynamic library metadata");
            return;
        }
        if (end - pos < 6) invalid("truncated dynamic library metadata");
        const bool dependency = r.tag(pos, "DYNL"), installName = r.tag(pos, "NAME");
        const uint64_t length = r.integer(pos + 4, 2);
        pos += 6;
        if (length > end - pos) invalid("dynamic library tag outside metadata");
        if (dependency || installName) {
            const char *name = reinterpret_cast<const char *>(lib.bytes.data() + pos);
            if (length < 2 || name[length - 1] != 0 || std::memchr(name, 0, length - 1))
                invalid("invalid dynamic library name");
            if (dependency) {
                lib.dependencies.emplace_back(name, length - 1);
            } else {
                if (!lib.installName.empty()) invalid("duplicate dynamic library install name");
                lib.installName.assign(name, length - 1);
            }
        }
        pos += length;
    }
    invalid("unterminated dynamic library metadata");
}
static void readLibraryExtensions(mine_metallib_library &lib, const Reader &r, uint64_t pos, uint64_t end) {
    while (end - pos >= 4 && !r.tag(pos, "ENDT")) {
        const bool dynamicNames = r.tag(pos, "HDYN");
        if (end - pos < 6) invalid("truncated library extension");
        const uint64_t length = r.integer(pos + 4, 2);
        pos += 6;
        if (length > end - pos) invalid("library extension outside section");
        if (dynamicNames) {
            if (length != 16) invalid("invalid dynamic library metadata span");
            readDynamicNames(lib, r, {r.integer(pos, 8), r.integer(pos + 8, 8)});
        }
        pos += length;
    }
}
static void payload(const Reader &r, mine_metallib_entry &e) {
    r.range(e.air_offset, e.air_size, "AIR payload");
    if (e.air_size < 4)
        invalid("AIR payload shorter than magic");
    uint64_t o = e.air_offset;
    if (r.tag(o, "BC\xc0\xde")) {
        e.wrapper_version = UINT32_MAX;
        e.bitcode_offset = o;
        e.bitcode_size = e.air_size;
        return;
    }
    if (!r.tag(o, "\xde\xc0\x17\x0b"))
        unsupported("AIR payload is not raw or wrapped LLVM bitcode");
    if (e.air_size < 20)
        invalid("truncated LLVM bitcode wrapper");
    e.wrapper_version = r.integer(o + 4, 4);
    if (e.wrapper_version != 0)
        unsupported("LLVM wrapper version " + std::to_string(e.wrapper_version));
    uint64_t rel = r.integer(o + 8, 4), length = r.integer(o + 12, 4);
    if (rel < 20 || rel > e.air_size || length > e.air_size - rel || length < 4)
        invalid("LLVM wrapper payload span outside AIR range");
    if (rel % 4 || length % 4)
        invalid("LLVM wrapper payload is not word aligned");
    if (!r.tag(o + rel, "BC\xc0\xde"))
        invalid("LLVM wrapper does not point to raw bitcode magic");
    e.bitcode_offset = o + rel;
    e.bitcode_size = length;
}
static void read(mine_metallib_library &lib) {
    Reader r{lib.bytes};
    r.range(0, 88, "header");
    if (!r.tag(0, "MTLB"))
        invalid("magic is not MTLB");
    if (r.integer(6, 2) != 2)
        unsupported("container major version " + std::to_string(r.integer(6, 2)));
    if (r.integer(16, 8) != lib.bytes.size())
        invalid("declared file size does not match input size");
    Span functions{r.integer(24, 8), r.integer(32, 8)};
    Span publicData{r.integer(40, 8), r.integer(48, 8)};
    Span privateData{r.integer(56, 8), r.integer(64, 8)};
    Span air{r.integer(72, 8), r.integer(80, 8)};
    // Function size is the sum of length-prefixed records, excluding count.
    // Section gaps may contain a top-level ENDT. Record spans are authoritative.
    if (functions.offset < 88)
        invalid("function table overlaps header");
    r.range(functions.offset, 4, "function count");
    uint64_t count = r.integer(functions.offset, 4), position = functions.offset + 4;
    r.range(position, functions.size, "function records");
    uint64_t end = position + functions.size;
    std::vector<Span> sections{{functions.offset, functions.size + 4}};
    for (auto s : {publicData, privateData, air}) {
        r.range(s.offset, s.size, "section");
        if (s.size) {
            if (s.offset < 88)
                invalid("section overlaps header");
            sections.push_back(s);
        }
    }
    std::sort(sections.begin(), sections.end(), [](auto a, auto b) { return a.offset < b.offset; });
    for (size_t i = 1; i < sections.size(); i++)
        if (sections[i - 1].size > sections[i].offset - sections[i - 1].offset)
            invalid("overlapping sections");
    if (count > functions.size / 8)
        invalid("function count cannot fit record section");
    lib.dynamic = r.integer(10, 1) == 2;
    uint64_t extensionsEnd = lib.bytes.size();
    for (const auto &section : sections)
        if (section.offset >= end) extensionsEnd = std::min(extensionsEnd, section.offset);
    if (extensionsEnd - end >= 4 && (r.tag(end, "HDYN") || r.tag(end, "ILST") ||
                                     r.tag(end, "RLST") || r.tag(end, "UUID")))
        readLibraryExtensions(lib, r, end, extensionsEnd);
    lib.entries.reserve(size_t(count));
    std::set<std::string> names;
    for (uint64_t n = 0; n < count; n++) {
        uint64_t start = position;
        if (position > end || end - position < 4)
            invalid("missing function record length");
        uint64_t length = r.integer(position, 4);
        if (length < 8 || length > end - position)
            invalid("function record length outside section");
        uint64_t recordEnd = position + length;
        position += 4;
        Entry entry;
        bool terminated = false;
        std::set<std::string> known;
        while (position < recordEnd) {
            if (recordEnd - position < 4)
                invalid("truncated function tag");
            std::string tag(reinterpret_cast<const char *>(lib.bytes.data() + position), 4);
            position += 4;
            if (tag == "ENDT") {
                if (position != recordEnd)
                    invalid("bytes after record ENDT");
                terminated = true;
                break;
            }
            if (recordEnd - position < 2)
                invalid("missing tag length");
            uint64_t size = r.integer(position, 2);
            position += 2;
            if (size > recordEnd - position)
                invalid("tag value outside function record");
            if (tag == "NAME" || tag == "TYPE" || tag == "OFFT" || tag == "MDSZ" || tag == "HASH" ||
                tag == "VERS")
                if (!known.insert(tag).second)
                    invalid("duplicate function tag " + tag);
            if (tag == "NAME") {
                if (size < 2 || lib.bytes[position + size - 1] != 0 ||
                    memchr(lib.bytes.data() + position, 0, size - 1))
                    invalid("NAME is not one nonempty NUL-terminated string");
                entry.name.assign(reinterpret_cast<const char *>(lib.bytes.data() + position),
                                  size - 1);
            } else if (tag == "TYPE") {
                if (size != 1)
                    invalid("TYPE length must be one");
                entry.info.function_type = r.integer(position, 1);
            } else if (tag == "MDSZ") {
                if (size != 8)
                    invalid("MDSZ length must be eight");
                entry.info.air_size = r.integer(position, 8);
            } else if (tag == "OFFT") {
                if (size != 24)
                    invalid("OFFT length must be twenty-four");
                uint64_t pub = r.integer(position, 8), priv = r.integer(position + 8, 8),
                         bc = r.integer(position + 16, 8);
                if ((publicData.size ? pub >= publicData.size : pub != 0) ||
                    (privateData.size ? priv >= privateData.size : priv != 0) || bc > air.size)
                    invalid("OFFT relative offset outside section");
                entry.info.public_metadata_offset = publicData.offset + pub;
                entry.info.private_metadata_offset = privateData.offset + priv;
                entry.info.air_offset = air.offset + bc;
            } else if (tag == "HASH") {
                if (size != 32)
                    invalid("HASH length must be thirty-two");
                entry.info.has_hash = 1;
                memcpy(entry.info.hash, lib.bytes.data() + position, 32);
            } else if (tag == "VERS" && size != 8)
                invalid("VERS length must be eight");
            // Unknown tags remain forward-compatible length-delimited metadata.
            position += size;
        }
        if (!terminated)
            invalid("function record missing ENDT at " + std::to_string(start));
        for (const char *required : {"NAME", "TYPE", "OFFT", "MDSZ"})
            if (!known.count(required))
                invalid(std::string("missing function tag ") + required);
        if (!names.insert(entry.name).second)
            unsupported("duplicate function name " + entry.name);
        uint64_t relative = entry.info.air_offset - air.offset;
        if (!entry.info.air_size || entry.info.air_size > air.size - relative)
            invalid("MDSZ extends beyond AIR section");
        payload(r, entry.info);
        lib.entries.push_back(std::move(entry));
    }
    if (position != end)
        invalid("function count does not consume declared records");
}
static int prepare(mine_metallib_library &lib, size_t index, Prepared **out, std::string *error) {
    *out = nullptr;
    const auto &e = lib.entries[index].info;
    auto key = std::make_pair(e.air_offset, e.air_size);
    auto it = lib.prepared.find(key);
    if (it != lib.prepared.end()) {
        lib.metrics.prepare_cache_hits++;
        // Deterministic parse failures are cached too: replay the recorded
        // diagnostic instead of re-entering LLVM with unchanged bytes.
        if (it->second.status != 0) {
            if (error)
                *error = it->second.message;
            return it->second.status;
        }
        *out = &it->second;
        return 0;
    }
    char message[4096]{};
    mine_air_library *air = nullptr;
    auto start = Clock::now();
    int result = mine_air_parse_library(lib.bytes.data() + e.air_offset, size_t(e.air_size),
                                        MINE_AIR_LLVM_BITCODE, &air, message, sizeof message);
    lib.metrics.air_parse_ns += elapsed(start);
    lib.metrics.air_parse_attempts++;
    if (result != 0) {
        // Container bytes are immutable, so a deterministic parse rejection
        // (invalid/unsupported/not-found input) cannot change on retry. Cache
        // the same diagnostic to avoid re-entering LLVM for a broken payload.
        // Internal/transient failures are retried because the next attempt may
        // observe a different environment (memory pressure, I/O).
        if (result != MINE_AIR_INTERNAL) {
            Prepared failed;
            failed.air.reset(nullptr);
            failed.status = result;
            failed.message = message;
            lib.prepared.emplace(key, std::move(failed));
        }
        if (error)
            *error = message;
        return result;
    }
    lib.metrics.prepared_libraries++;
    Prepared value;
    value.air.reset(air);
    value.status = 0;
    value.message = message;
    *out = &lib.prepared.emplace(key, std::move(value)).first->second;
    return 0;
}
extern "C" {
int mine_metallib_parse_library(const void *bytes, size_t size, mine_metallib_library **out,
                                char *message, size_t cap) {
    if (out)
        *out = nullptr;
    diagnostic(message, cap, "");
    try {
        if (!bytes || !out)
            invalid("NULL input or output pointer");
        auto start = Clock::now();
        auto lib = std::make_unique<mine_metallib_library>();
        lib->bytes.assign(static_cast<const uint8_t *>(bytes),
                          static_cast<const uint8_t *>(bytes) + size);
        read(*lib);
        lib->metrics.container_parse_ns = elapsed(start);
        *out = lib.release();
        return 0;
    } catch (const Error &e) {
        diagnostic(message, cap, e.what());
        return e.status;
    } catch (const std::exception &e) {
        diagnostic(message, cap, e.what());
        return MINE_AIR_INTERNAL;
    }
}
void mine_metallib_library_destroy(mine_metallib_library *lib) {
    delete lib;
}
size_t mine_metallib_entry_count(const mine_metallib_library *lib) {
    return lib ? lib->entries.size() : 0;
}
int mine_metallib_is_dynamic(const mine_metallib_library *lib) {
    return lib && lib->dynamic;
}
const char *mine_metallib_install_name(const mine_metallib_library *lib) {
    return lib ? lib->installName.c_str() : nullptr;
}
size_t mine_metallib_dependency_count(const mine_metallib_library *lib) {
    return lib ? lib->dependencies.size() : 0;
}
const char *mine_metallib_dependency_name(const mine_metallib_library *lib, size_t index) {
    return lib && index < lib->dependencies.size() ? lib->dependencies[index].c_str() : nullptr;
}
int mine_metallib_get_entry(const mine_metallib_library *lib, size_t index,
                            mine_metallib_entry *out) {
    if (!lib || !out || index >= lib->entries.size())
        return MINE_AIR_INVALID;
    *out = lib->entries[index].info;
    out->name = lib->entries[index].name.c_str();
    return 0;
}
const void *mine_metallib_entry_air(const mine_metallib_library *lib, size_t index, size_t *size) {
    if (size)
        *size = 0;
    if (!lib || index >= lib->entries.size())
        return nullptr;
    const auto &e = lib->entries[index].info;
    if (size)
        *size = e.air_size;
    return lib->bytes.data() + e.air_offset;
}
int mine_metallib_input_attributes(const mine_metallib_library *lib,size_t index,
        mine_shader_input_attribute *out,size_t count,size_t *written,char *message,size_t capacity) {
    if (written) *written=0;
    if (!lib || index>=lib->entries.size() || lib->entries[index].info.function_type>MINE_METALLIB_FRAGMENT) {
        diagnostic(message,capacity,"MTLB: invalid graphics stage input entry");
        return MINE_AIR_INVALID;
    }
    const auto &entry=lib->entries[index];
    const auto &e=entry.info;
    mine_air_render_input input{lib->bytes.data()+e.bitcode_offset,e.bitcode_size,entry.name.c_str(),
                                e.has_hash?e.hash:nullptr};
    uint32_t stage=e.function_type==MINE_METALLIB_VERTEX?MINE_MSL_VERTEX:MINE_MSL_FRAGMENT;
    return mine_air_render_input_attributes(&input,stage,out,count,written,message,capacity);
}
int mine_metallib_prepare_entry(mine_metallib_library *lib, size_t index, char *message,
                                size_t cap) {
    diagnostic(message, cap, "");
    try {
        if (!lib || index >= lib->entries.size())
            invalid("entry index out of range");
        std::lock_guard lock(lib->mutex);
        Prepared *prepared = nullptr;
        std::string error;
        int status = prepare(*lib, index, &prepared, &error);
        if (status)
            diagnostic(message, cap, "AIR entry " + lib->entries[index].name + ": " + error);
        return status;
    } catch (const Error &e) {
        diagnostic(message, cap, e.what());
        return e.status;
    } catch (const std::exception &e) {
        diagnostic(message, cap, e.what());
        return MINE_AIR_INTERNAL;
    }
}
int mine_metallib_compile_kernel(mine_metallib_library *lib, const char *name,
                                 const mine_air_options *options, mine_air_module **out,
                                 char *message, size_t cap) {
    if (out)
        *out = nullptr;
    diagnostic(message, cap, "");
    try {
        if (!lib || !name || !out)
            invalid("NULL compile argument");
        auto it = std::find_if(lib->entries.begin(), lib->entries.end(),
                               [&](const Entry &e) { return e.name == name; });
        if (it == lib->entries.end())
            throw Error(MINE_AIR_NOT_FOUND, "MTLB: entry not found: " + std::string(name));
        if (it->info.function_type != MINE_METALLIB_KERNEL)
            unsupported("entry " + it->name + " has non-compute TYPE " +
                        std::to_string(it->info.function_type));
        if (it->info.has_hash) {
            mine_air_module *cached = nullptr;
            int hit = mine_air_cache_lookup(it->info.hash, name, options, &cached);
            if (hit == 0) {
                std::lock_guard lock(lib->mutex);
                lib->metrics.compile_calls++;
                *out = cached;
                return 0;
            }
            if (hit != MINE_AIR_NOT_FOUND)
                return hit;
        }
        Prepared *prepared = nullptr;
        std::string error;
        int parsed = 0;
        {
            std::lock_guard lock(lib->mutex);
            parsed = prepare(*lib, it - lib->entries.begin(), &prepared, &error);
            if (!parsed)
                lib->metrics.compile_calls++;
        }
        if (parsed) {
            diagnostic(message, cap, "AIR entry " + it->name + ": " + error);
            return parsed;
        }
        // Prepared records are immutable once inserted and live with the
        // container. Only calls that share an LLVM payload need to serialize.
        int status = mine_air_compile_kernel(prepared->air.get(), name, options, out, message, cap);
        if (!status && it->info.has_hash && *out)
            mine_air_cache_store(it->info.hash, *out);
        return status;
    } catch (const Error &e) {
        diagnostic(message, cap, e.what());
        return e.status;
    } catch (const std::exception &e) {
        diagnostic(message, cap, e.what());
        return MINE_AIR_INTERNAL;
    }
}
int mine_metallib_compile_render_pair(const mine_metallib_library *vertexLibrary,const char *vertex,
                                      const mine_metallib_library *fragmentLibrary,const char *fragment,
                                      mine_air_render_pair **out,char *message,size_t cap) {
    if (out) *out=nullptr;
    diagnostic(message,cap,"");
    try {
        if (!vertexLibrary||!vertex||!out||(!fragmentLibrary!=!fragment)) invalid("invalid render pair arguments");
        auto select=[](const mine_metallib_library &lib,const char *name,uint32_t type) {
            auto entry=std::find_if(lib.entries.begin(),lib.entries.end(),[&](const Entry &e){return e.name==name;});
            if (entry==lib.entries.end()) throw Error(MINE_AIR_NOT_FOUND,"MTLB: graphics entry not found: "+std::string(name));
            if (entry->info.function_type!=type) unsupported("graphics entry stage mismatch: "+entry->name);
            return mine_air_render_input{lib.bytes.data()+entry->info.bitcode_offset,entry->info.bitcode_size,entry->name.c_str(),
                                         entry->info.has_hash?entry->info.hash:nullptr};
        };
        auto v=select(*vertexLibrary,vertex,MINE_METALLIB_VERTEX);
        if(!fragment) return mine_air_render_compile_pair(&v,nullptr,out,message,cap);
        auto f=select(*fragmentLibrary,fragment,MINE_METALLIB_FRAGMENT);
        return mine_air_render_compile_pair(&v,&f,out,message,cap);
    } catch (const Error &e) {
        diagnostic(message,cap,e.what());
        return e.status;
    } catch (const std::exception &e) {
        diagnostic(message,cap,e.what());
        return MINE_AIR_INTERNAL;
    }
}
mine_metallib_metrics mine_metallib_library_metrics(mine_metallib_library *lib) {
    if (!lib)
        return {};
    std::lock_guard lock(lib->mutex);
    return lib->metrics;
}
}
