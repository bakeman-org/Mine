// SPDX-License-Identifier: MIT
#include "loader.hpp"
#include "commpage.hpp"
#include "../arm64/cpu.hpp"
#include "../bridge/vm.hpp"
#include "../bridge/thread_entry.h"
#include "../launcher/supervisor.hpp"
#include "../platform/font_resources.hpp"
#include "../system/threads.hpp"
#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <limits>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

namespace mine {
namespace {
void startupTrace(const char *phase, std::string_view path = {}, uintptr_t address = 0) {
    static const bool enabled = [] {
        const char *value = std::getenv("MINE_TRACE_STARTUP");
        return value && !std::strcmp(value, "1");
    }();
    if (!enabled)
        return;
    int saved = errno;
    timespec now{};
    clock_gettime(CLOCK_MONOTONIC, &now);
    const auto nanoseconds = uint64_t(now.tv_sec) * 1000000000u + now.tv_nsec;
    std::fprintf(stderr, "{\"event\":\"guest_startup\",\"phase\":%s,\"path\":%s,\"address\":\"0x%llx\",\"monotonic_ns\":%llu,\"pid\":%ld}\n",
                 json(phase).c_str(), json(path).c_str(), (unsigned long long)address,
                 (unsigned long long)nanoseconds, (long)getpid());
    errno = saved;
}
bool hostQtPlatform(std::string_view plugin) {
    auto name = plugin.substr(0, plugin.find(':'));
    return name == "xcb" || name == "wayland" || name == "wayland-egl" ||
           name == "wayland-xcomposite-egl" || name == "wayland-xcomposite-glx";
}
void prepareGuestEnvironment(char **environment, std::vector<char *> &pointers, std::string &platform) {
    constexpr std::string_view qtPlatform = "QT_QPA_PLATFORM=";
    constexpr std::string_view guestOverride = "MINE_GUEST_QT_QPA_PLATFORM=";
    std::string_view configured;
    bool hasOverride = false;
    for (char **entry = environment; *entry; ++entry) {
        std::string_view value(*entry);
        if (value.starts_with(qtPlatform)) {
            configured = value.substr(qtPlatform.size());
        } else if (value.starts_with(guestOverride)) {
            platform = qtPlatform;
            platform += value.substr(guestOverride.size());
            hasOverride = true;
        }
    }
    if (!hasOverride) {
        std::string filtered;
        while (!configured.empty()) {
            const auto separator = configured.find(';');
            auto plugin = configured.substr(0, separator);
            if (!plugin.empty() && !hostQtPlatform(plugin)) {
                if (!filtered.empty()) filtered += ';';
                filtered += plugin;
            }
            if (separator == configured.npos) break;
            configured.remove_prefix(separator + 1);
        }
        if (!filtered.empty()) {
            platform = qtPlatform;
            platform += filtered;
        }
    }
    for (char **entry = environment; *entry; ++entry)
        if (!std::string_view(*entry).starts_with(qtPlatform)) pointers.push_back(*entry);
    if (!platform.empty()) pointers.push_back(platform.data());
    pointers.push_back(nullptr);
}
}
Loader *active_loader = nullptr;
Image::~Image() {
    if (translation)
        translation->invalidateTranslations(reinterpret_cast<uintptr_t>(mapping), mapping_size);
    if (mapping)
        deallocate_guest_vm(current_task_port, reinterpret_cast<uintptr_t>(mapping), mapping_size);
}
bool Image::contains(uintptr_t address, size_t length) const {
    for (const auto &segment : file.segments) {
        auto start = slide + segment.address;
        if (segment.name != "__PAGEZERO" && address >= start && address - start < segment.size &&
            length <= segment.size - (address - start))
            return true;
    }
    return false;
}
bool Image::contains_instructions(uintptr_t address) const {
    // Read-only data can also live in an executable __TEXT segment.
    constexpr uint32_t instructionFlags = 0x80000400; // S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
    for (const auto &segment : file.segments) {
        const uintptr_t start = slide + segment.address;
        if (!(segment.prot & VM_PROT_EXECUTE) || address < start || address - start >= segment.size)
            continue;
        for (const auto &section : segment.sections) {
            const uintptr_t sectionStart = slide + section.address;
            if (address >= sectionStart && address - sectionStart < section.size &&
                ((section.flags & instructionFlags) || (section.flags & 255) == 8)) // S_SYMBOL_STUBS
                return true;
        }
    }
    return false;
}
Image::AddressIndex Image::index_symbols() const {
    AddressIndex index;
    index.exports.reserve(exports.size());
    for (const auto &[export_name, symbol] : exports)
        if (!(symbol.flags & 0x1b)) // Skip TLV, absolute, reexport and resolver entries.
            index.exports.push_back({symbol.value, export_name.c_str() + export_name.starts_with('_')});
    for (const auto &segment : file.segments)
        for (const auto &section : segment.sections)
            index.sections.push_back({slide + section.address, section.size, {}});
    for (const auto &symbol : file.symbols) {
        if ((symbol.type & 0xe0) || (symbol.type & 0x0e) != 0x0e || !symbol.section ||
            symbol.section > index.sections.size() || symbol.name.empty())
            continue;
        auto target = slide + symbol.value;
        auto &section = index.sections[symbol.section - 1];
        if (target >= section.start && target - section.start < section.size)
            section.symbols.push_back({target, symbol.name.c_str() + symbol.name.starts_with('_')});
    }
    // Keep iteration order among aliases so the last same-address name wins.
    auto order = [](auto &symbols) {
        std::stable_sort(symbols.begin(), symbols.end(), [](const auto &left, const auto &right) {
            return left.address < right.address;
        });
    };
    order(index.exports);
    for (auto &section : index.sections)
        order(section.symbols);
    return index;
}
std::pair<const char *, uintptr_t> Image::symbol_at_address(uintptr_t address) const {
    if (!addressIndex) {
        try {
            addressIndex = std::make_unique<AddressIndex>(index_symbols());
        } catch (const std::bad_alloc &) {
            return {};
        }
    }
    // Repeated stack walks resolve the same return PCs in immutable image tables.
    auto &cached = addressIndex->recent[((address >> 2) ^ (address >> 9)) % addressIndex->recent.size()];
    if (cached.valid && cached.pc == address)
        return {cached.symbol.name, cached.symbol.address};
    auto predecessor = [address](const std::vector<AddressSymbol> &symbols) -> AddressSymbol {
        auto upper = std::ranges::upper_bound(symbols, address, {}, &AddressSymbol::address);
        return upper == symbols.begin() ? AddressSymbol{0, nullptr} : *std::prev(upper);
    };
    auto winner = predecessor(addressIndex->exports);
    // Only local symbols in the containing section may override an export.
    for (auto item = addressIndex->sections.rbegin(); item != addressIndex->sections.rend(); ++item) {
        if (address < item->start || address - item->start >= item->size)
            continue;
        const auto local = predecessor(item->symbols);
        if (local.name && local.address >= winner.address)
            winner = local;
        break;
    }
    cached = {address, winner, true};
    return {winner.name, winner.address};
}
fs::path Loader::font_directory() const {
    const fs::path mount = "System/Library/Fonts";
    const auto local = runtime / mount;
    std::error_code error;
    if (cpu == cpu_arm64 && !fs::is_directory(local, error))
        return runtime.parent_path() / mount;
    return local;
}

void Loader::index_image_ranges() const {
    imageRanges.clear();
    for (size_t i = 0; i < images.size(); ++i) {
        const auto &image = *images[i];
        for (const auto &segment : image.file.segments) {
            if (!segment.size || segment.name == "__PAGEZERO") continue;
            const uintptr_t first = image.slide + segment.address;
            const uintptr_t last = first + std::min<uint64_t>(segment.size - 1, UINTPTR_MAX - first);
            imageRanges.push_back({first, last, 0, i});
        }
    }
    std::ranges::sort(imageRanges, {}, &ImageAddressRange::first);
    uintptr_t last = 0;
    for (auto &range : imageRanges)
        range.prefixLast = last = std::max(last, range.last);
}
void Loader::invalidate_image_ranges() {
    // Unique across Loader lifetimes, including placement at a reused address.
    static std::atomic<uint64_t> nextGeneration{1};
    imageRanges.clear();
    imageGeneration.store(nextGeneration.fetch_add(1, std::memory_order_relaxed),
                          std::memory_order_release);
}
const Image *Loader::image_containing(uintptr_t address) const {
    if (imageRanges.empty() && !images.empty()) {
        try { index_image_ranges(); }
        catch (const std::bad_alloc &) {
            imageRanges.clear();
            for (const auto &image : images)
                if (image->contains(address)) return image.get();
            return nullptr;
        }
    }
    auto pos = std::ranges::upper_bound(imageRanges, address, {}, &ImageAddressRange::first);
    size_t firstImage = images.size();
    // Regions can have gaps or overlap. Earlier images take precedence, just
    // as in dyld's enumeration order. Usually only one segment is examined.
    while (pos != imageRanges.begin()) {
        const auto &range = *--pos;
        if (range.prefixLast < address) break;
        if (range.last >= address) firstImage = std::min(firstImage, range.imageIndex);
    }
    return firstImage < images.size() ? images[firstImage].get() : nullptr;
}
bool Loader::image_immutable(uintptr_t address, size_t length) {
    std::lock_guard lock(mutex);
    const auto *image = image_containing(address);
    if (!image || !image->fixed)
        return false;
    // Live VM protection can differ from the original segment protection.
    for (const auto &segment : image->file.segments) {
        auto start = image->slide + segment.address;
        if (segment.name != "__PAGEZERO" && (segment.prot & 3) == 1 && address >= start &&
            address - start < segment.size && length <= segment.size - (address - start))
            return readonly_guest_vm(address, length);
    }
    return false;
}
namespace {
template<typename Resolve>
auto cached_image_query(uintptr_t pc, const std::atomic<uint64_t> &generation,
                        std::recursive_mutex &mutex, Resolve resolve) {
    using Value = decltype(resolve());
    struct Entry {
        uint64_t generation = 0;
        uintptr_t pc = 0;
        Value value{};
    };
    // The thread owns every entry. Hits return copies without touching the image.
    thread_local std::array<Entry, 64> entries{};
    auto &entry = entries[((pc >> 2) ^ (pc >> 9)) % entries.size()];
    const uint64_t current = generation.load(std::memory_order_acquire);
    if (current && entry.generation == current && entry.pc == pc)
        return entry.value;
    std::lock_guard lock(mutex);
    Value result = resolve();
    entry = {generation.load(std::memory_order_relaxed), pc, result};
    return result;
}
}
const void *Loader::image_location(uintptr_t address, bool header) {
    struct Location {
        const void *header;
        const char *path;
    };
    auto location = cached_image_query(address, imageGeneration, mutex, [&]() -> Location {
        const auto *image = image_containing(address);
        if (!image) return {};
        return {reinterpret_cast<void *>(image->header), image->file.path.c_str()};
    });
    return header ? location.header : location.path;
}
bool Loader::find_unwind_sections(uintptr_t address, dyld_unwind_sections &info) {
    info = {};
    auto result = cached_image_query(address, imageGeneration, mutex, [&] {
        const auto *image = image_containing(address);
        return std::pair{image != nullptr, image ? image->unwind_sections() : dyld_unwind_sections{}};
    });
    info = result.second;
    return result.first;
}
const dyld_unwind_sections &Image::unwind_sections() const {
    if (unwindSections) return *unwindSections;
    // Section ranges stay fixed for the entire lifetime of this mapped image.
    dyld_unwind_sections info{};
    info.mh = reinterpret_cast<void *>(header);
    for (const auto &segment : file.segments)
        for (const auto &section : segment.sections) {
            if (!section.size)
                continue;
            if (section.name == "__eh_frame") {
                info.dwarf_section = address(section.address, section.size);
                info.dwarf_section_length = section.size;
            } else if (section.name == "__unwind_info") {
                info.compact_unwind_section = address(section.address, section.size);
                info.compact_unwind_section_length = section.size;
            }
        }
    return unwindSections.emplace(info);
}
uint8_t *Image::address(uint64_t vm, uint64_t size) const {
    for (auto &s : file.segments)
        if (s.name != "__PAGEZERO" && vm >= s.address && vm - s.address <= s.size &&
            size <= s.size - (vm - s.address))
            return reinterpret_cast<uint8_t *>(slide + vm);
    malformed("virtual address outside image: " + file.path.string());
}
uint8_t *Image::location(size_t seg, uint64_t off, uint64_t size) const {
    if (seg >= file.segments.size())
        malformed("invalid fixup segment");
    const auto &s = file.segments[seg];
    if (off > s.size || size > s.size - off || s.name == "__PAGEZERO")
        malformed("fixup exceeds segment");
    return address(s.address + off, size);
}
void Loader::map(Image &image) {
    auto &f = image.file;
    if ((f.cpu != cpu_arm64 && f.cpu != cpu_x86_64) ||
        (f.cpu == cpu_x86_64 && (f.subtype & 0xffffff) != 3) ||
        (f.cpu == cpu_arm64 && (f.subtype & 0xffffff) > 2))
        throw Error("architecture",
                    "unsupported " + MachO::architecture(f.cpu) + " CPU subtype: " + f.path.string());
    if (f.filetype != 2 && f.filetype != 6 && f.filetype != 8)
        throw Error("filetype", "expected executable, dylib or bundle");
    if (f.platform && f.platform != 1)
        throw Error("platform", "only macOS images can execute");
    if (f.encrypted)
        throw Error("encrypted_image", "encrypted Mach-O is unsupported");
    if (f.legacy_relocations)
        throw Error("legacy_relocations", "classic relocation tables are not yet supported");
    for (auto &command : f.commands) {
        if (!(command.type & 0x80000000u))
            continue;
        switch (command.type) {
        case 0x80000018:
        case 0x8000001c:
        case 0x8000001f:
        case 0x80000022:
        case 0x80000023:
        case 0x80000028:
        case 0x80000033:
        case 0x80000034:
            break;
        default:
            throw Error("required_load_command",
                        "unsupported required dyld command " + std::to_string(command.type));
        }
    }
    if (sysconf(_SC_PAGESIZE) != 4096)
        throw Error("host_page_size", "requires 4096-byte host pages", "host");
    uint64_t lo = UINT64_MAX, hi = 0;
    std::vector<std::pair<uint64_t, uint64_t>> ranges;
    for (auto &s : f.segments) {
        if (s.name == "__PAGEZERO" || !s.size)
            continue;
        if ((s.address & 4095) || (s.offset & 4095))
            throw Error("segment_alignment", "segments must have page-aligned VM and file offsets");
        if ((s.prot & 6) == 6)
            throw Error("writable_code", "writable executable segments are not supported");
        if (s.address + s.size > UINT64_MAX - 4095)
            malformed("rounded segment address overflow");
        auto end = (s.address + s.size + 4095) & ~uint64_t(4095);
        lo = std::min(lo, s.address);
        hi = std::max(hi, end);
        ranges.emplace_back(s.address, end);
    }
    std::sort(ranges.begin(), ranges.end());
    for (size_t i = 1; i < ranges.size(); ++i)
        if (ranges[i].first < ranges[i - 1].second)
            malformed("overlapping segments");
    if (hi <= lo || hi - lo > 2ull * 1024 * 1024 * 1024)
        throw Error("image_size", "unsupported image VM span");
    image.mapping_size = hi - lo;
    image.low = lo;
    vm_address_t mapped = 0;
    auto allocation = allocate_image_vm(&mapped, image.mapping_size, cpu == cpu_arm64 ? 16384 : 4096,
                                        cpu == cpu_arm64);
    if (allocation)
        throw Error("map_failed", "guest VM allocation failed: " + std::to_string(allocation),
                    "host");
    image.mapping = reinterpret_cast<void *>(mapped);
    image.slide = reinterpret_cast<uintptr_t>(image.mapping) - lo;
    for (auto &s : f.segments) {
        if (s.name == "__PAGEZERO" || !s.size)
            continue;
        auto p = image.address(s.address, s.size);
        auto protection = protect_guest_vm(current_task_port, reinterpret_cast<uintptr_t>(p),
                                           s.size, false, VM_PROT_READ | VM_PROT_WRITE);
        if (protection)
            throw Error("protect_failed",
                        "guest VM protection failed: " + std::to_string(protection), "host");
        if (s.file_size)
            std::memcpy(p, f.bytes().data.data() + s.offset, s.file_size);
        if (s.offset == 0 && s.file_size >= 32)
            image.header = image.slide + s.address;
    }
    if (!image.header)
        malformed("image has no mapped Mach-O header");
}
fs::path Loader::locate(const std::string &name, const Image &parent, bool dynamic) const {
    // Apps commonly ship libswiftCore / overlay dylibs next to the executable.
    // Mine's Foundation overlay and /usr/lib/swift already provide that ABI.
    // Loading both copies registers duplicate SwiftObject classes and aborts.
    auto runtimeSwift = [&](std::string_view leaf) -> fs::path {
        if (leaf.size() < 12 || !leaf.starts_with("libswift") || !leaf.ends_with(".dylib"))
            return {};
        auto candidate = runtime / "usr/lib/swift" / std::string(leaf);
        return fs::is_regular_file(candidate) ? candidate : fs::path{};
    };
    auto expand = [&](const std::string &value) -> fs::path {
        if (value.starts_with("@loader_path/"))
            return parent.file.path.parent_path() / value.substr(13);
        if (value.starts_with("@executable_path/"))
            return executable.parent_path() / value.substr(17);
        if (value.starts_with("/usr/lib/") || value.starts_with("/System/Library/") ||
            value.starts_with("/usr/local/opt/") || value.starts_with("/opt/homebrew/"))
            return runtime / value.substr(1);
        if (!value.empty() && value[0] == '@')
            throw Error("library_path", "unsupported install-name token: " + value);
        fs::path p = value;
        return p.is_absolute() ? p : parent.file.path.parent_path() / p;
    };
    bool relativeOpen = dynamic && !name.empty() && name.front() != '/' && name.front() != '@';
    if (name.starts_with("@rpath/") || relativeOpen) {
        const auto suffix = relativeOpen ? name : name.substr(7);
        if (auto swift = runtimeSwift(suffix); !swift.empty())
            return swift;
        for (const auto &r : parent.runpaths) {
            auto p = r / suffix;
            if (fs::is_regular_file(p))
                return p;
        }
        // dyld also resolves dependent @rpath entries against the main
        // executable's LC_RPATH list; bundle plugins rely on that fallback.
        if (!images.empty() && &parent != images.front().get()) {
            for (const auto &r : images.front()->runpaths) {
                auto p = r / suffix;
                if (fs::is_regular_file(p))
                    return p;
            }
        }
        // Bundled frameworks live in <App>.app/Contents/Frameworks. Several
        // third-party images omit that rpath, so consult the bundle's sibling
        // Frameworks directory as well.
        auto bundles = executable.parent_path().parent_path() / "Frameworks";
        auto p = bundles / suffix;
        if (fs::is_regular_file(p))
            return p;
        if (!relativeOpen)
            throw Error("missing_library", "cannot resolve " + name + " from " + parent.file.path.string());
        if (name.find('/') == std::string::npos) {
            auto fallback = runtime / "usr/lib" / name;
            if (fs::is_regular_file(fallback)) return fallback;
        }
    }
    auto path = expand(name);
    if (auto swift = runtimeSwift(path.filename().string()); !swift.empty())
        return swift;
    if (!fs::is_regular_file(path))
        throw Error("missing_library", "cannot resolve " + name + " from " +
                                           parent.file.path.string() + " (looked in " +
                                           path.string() + ")");
    return path;
}
Image *Loader::load(const fs::path &path, const std::vector<fs::path> &inherited,
                    std::unique_ptr<MachO> parsed) {
    auto canonical = fs::canonical(path);
    auto key = canonical.string();
    if (auto it = loaded.find(key); it != loaded.end())
        return it->second;
    std::unique_ptr<Image> value;
    // The launcher already parsed its main executable to select architecture and
    // deployment target. Move that immutable snapshot through the supervised
    // fork instead of reading, copying and parsing the same payload again.
    // Inconsistent FAT headers retain the old architecture-specific reparse.
    if (parsed && parsed->cpu == cpu && parsed->selected_cpu == cpu &&
        parsed->path == canonical) {
        parsed->path = canonical;
        value = std::make_unique<Image>(std::move(*parsed));
        startupTrace("main_image_reused", key);
    } else {
        value = std::make_unique<Image>(canonical, cpu);
    }
    auto *image = value.get();
    map(*image);
    if(std::getenv("MINE_TRACE_IMAGES"))
        std::fprintf(stderr,"{\"event\":\"guest_image\",\"path\":%s,\"start\":\"0x%llx\",\"size\":\"0x%llx\",\"slide\":\"0x%llx\",\"pid\":%ld}\n",
            json(key).c_str(),(unsigned long long)image->mapping,(unsigned long long)image->mapping_size,(unsigned long long)image->slide,(long)getpid());
    read_exports(*image);
    // Keep the main executable's snapshot for loaded-code signing checks.
    if (!images.empty())
        image->file.retain_fixup_bytes();
    for (const auto &segment : image->file.segments)
        for (const auto &section : segment.sections)
            if (section.name == "__objc_imageinfo" && section.size >= 8 &&
                (segment.name == "__DATA" || segment.name == "__DATA_CONST" ||
                 segment.name == "__DATA_DIRTY"))
                image->has_objc = true;
    loaded.emplace(key, image);
    images.push_back(std::move(value));
    invalidate_image_ranges();
    // Unusable LC_RPATH entries contribute no directory to the search.
    for (const auto &r : image->file.rpaths) {
        if (r.starts_with("@loader_path/"))
            image->runpaths.push_back(canonical.parent_path() / r.substr(13));
        else if (r == "@loader_path")
            image->runpaths.push_back(canonical.parent_path());
        else if (r.starts_with("@executable_path/"))
            image->runpaths.push_back(executable.parent_path() / r.substr(17));
        else if (r == "@executable_path")
            image->runpaths.push_back(executable.parent_path());
        else if (!r.empty() && r[0] == '/')
            image->runpaths.push_back(r);
    }
    image->runpaths.insert(image->runpaths.end(), inherited.begin(), inherited.end());
    for (auto &d : image->file.dependencies) {
        if (d.name == "/usr/lib/mine/libHost.dylib" ||
            (cpu == cpu_arm64 && d.name == "/usr/lib/mine/libArmHost.dylib")) {
            image->deps.push_back({nullptr, true});
            continue;
        }
        fs::path resolved;
        try {
            resolved = locate(d.name, *image);
        } catch (const Error &e) {
            if (d.weak && e.code == "missing_library") {
                image->deps.push_back({});
                continue;
            }
            throw;
        }
        image->deps.push_back({load(resolved, image->runpaths), false});
    }
    return image;
}
// Mach-O absolute exports may have value zero. The private host bridge only exports
// callable addresses and uses zero for a miss.
std::optional<uintptr_t> Loader::host_export(const std::string &name) {
    if (cpu == cpu_arm64) {
        if (translated)
            if (auto call = arm64::Cpu::hostCall(name))
                return translated->bindHostCall(call, name);
        return std::nullopt;
    }
    if (auto address = bridge_symbol(name))
        return address;
    return std::nullopt;
}
std::optional<uintptr_t> Loader::exported(Image &image, const std::string &name,
                                          std::unordered_set<Image *> &seen) {
    if (!seen.insert(&image).second)
        return std::nullopt;
    auto it = image.exports.find(name);
    if (it != image.exports.end()) {
        auto &e = it->second;
        if (e.flags & 8) {
            if (!e.ordinal || e.ordinal > image.deps.size())
                malformed("invalid re-export ordinal");
            auto &d = image.deps[e.ordinal - 1];
            const auto &sym = e.import_name.empty() ? name : e.import_name;
            return d.host    ? host_export(sym)
                   : d.image ? exported(*d.image, sym, seen)
                             : std::nullopt;
        }
        if (e.flags & 16)
            throw Error("symbol_resolver", "stub-and-resolver export unsupported: " + name);
        return e.value;
    }
    for (size_t i = 0; i < image.deps.size(); ++i)
        if (image.file.dependencies[i].reexport) {
            auto &d = image.deps[i];
            auto p = d.host    ? host_export(name)
                     : d.image ? exported(*d.image, name, seen)
                               : std::nullopt;
            if (p)
                return p;
        }
    return std::nullopt;
}
std::optional<uintptr_t> Loader::resolve(Image &image, const std::string &name, int ordinal,
                                         bool weak, bool forImport) {
    std::optional<uintptr_t> result;
    std::unordered_set<Image *> seen;
    if (ordinal > 0) {
        if (size_t(ordinal) > image.deps.size())
            malformed("bind library ordinal out of range");
        auto &d = image.deps[ordinal - 1];
        result = d.host    ? host_export(name)
                 : d.image ? exported(*d.image, name, seen)
                           : std::nullopt;
        /* Two-level bindings from third-party linkers occasionally record the
         * library the symbol reached through a re-export graph instead of its
         * defining image. When the recorded library lacks the name, fall back
         * to the flat search dyld uses for flat-namespace clients; an image
         * hiding its exports (RTLD_LOCAL dlopen) is skipped. */
        if (!result) {
            for (auto &candidate : images) {
                if (candidate->hidden_exports && candidate.get() != &image)
                    continue;
                seen.clear();
                auto p = exported(*candidate, name, seen);
                if (p) {
                    result = p;
                    break;
                }
            }
        }
    } else if (ordinal == 0) {
        result = exported(image, name, seen);
        /* Swift overlays bind many ABI symbols with library ordinal 0, which
         * means a flat lookup in dyld rather than "this image only". If the
         * reference is unresolved locally, search the loaded flat namespace
         * before treating it as missing. */
        if (!result) {
            for (auto &candidate : images) {
                if (candidate->hidden_exports && candidate.get() != &image)
                    continue;
                seen.clear();
                auto p = exported(*candidate, name, seen);
                if (p) {
                    result = p;
                    break;
                }
            }
        }
    } else if (ordinal == -1)
        result = exported(*images.front(), name, seen);
    else if (ordinal == -2 || ordinal == -3) {
        std::optional<uintptr_t> fallback;
        for (auto &candidate : images) {
            if (candidate->hidden_exports && candidate.get() != &image)
                continue;
            seen.clear();
            auto p = exported(*candidate, name, seen);
            if (!p)
                continue;
            auto entry = candidate->exports.find(name);
            if (entry == candidate->exports.end() || !(entry->second.flags & 4)) {
                result = p;
                break;
            }
            if (!fallback)
                fallback = p;
        }
        if (!result)
            result = fallback;
    } else
        throw Error("bind_ordinal", "unsupported special library ordinal");
    /* Electron and recent Qt releases import a long tail of optional framework
     * APIs which Mine does not provide yet.  Keep the strict resolver as the
     * default, but allow application bring-up to get past binding in one pass.
     * Unknown classes behave as NSObject; unknown data is zero initialized and
     * unknown functions return zero.  This is deliberately opt-in because a
     * neutral result cannot implement the real semantics of every API. */
    static const bool stubMissing = [] {
        const char *value = std::getenv("MINE_STUB_MISSING");
        return value && !std::strcmp(value, "1");
    }();
    if (!result && stubMissing && !weak && ordinal != -3 && cpu == cpu_x86_64) {
        auto findExisting = [&](const char *alternative) -> std::optional<uintptr_t> {
            for (auto &candidate : images) {
                seen.clear();
                if (auto p = exported(*candidate, alternative, seen))
                    return p;
            }
            return std::nullopt;
        };
        const bool data = name.starts_with("_OBJC_") || name.starts_with("__OBJC_") ||
                          name.starts_with("_k") || name.starts_with("__k") ||
                          name.starts_with("___k") || name.starts_with("_UTType") ||
                          name.starts_with("_GCHaptic") || name.starts_with("_MPNowPlayingInfoProperty") ||
                          name == "__CGSDefaultConnection" ||
                          (name.starts_with("_NS") && (name.ends_with("Attribute") ||
                           name.ends_with("Key") || name.ends_with("Name") || name.ends_with("Item"))) ||
                          name.ends_with("AttributeName") || name.ends_with("Notification") ||
                          name.ends_with("ErrorDomain") || name.ends_with("Exception") ||
                          name.ends_with("Identifier") || name.ends_with("OperationLogin") ||
                          name.ends_with("OperationRefresh");
        if (name.starts_with("_OBJC_CLASS_$_"))
            result = findExisting("_OBJC_CLASS_$_NSObject");
        else if (name.starts_with("_OBJC_METACLASS_$_"))
            result = findExisting("_OBJC_METACLASS_$_NSObject");
        else if (name.starts_with("_OBJC_PROTOCOL_$_") || name.starts_with("__OBJC_PROTOCOL_$_"))
            result = findExisting("_OBJC_PROTOCOL_$_NSObject");
        if (!result && data) {
            static std::unordered_map<std::string, uintptr_t> storage;
            auto [entry, inserted] = storage.emplace(name, 0);
            if (inserted)
                entry->second = reinterpret_cast<uintptr_t>(std::calloc(1, 16));
            result = entry->second;
        }
        if (!result) {
            static const auto neutral = +[]() -> uintptr_t {
                if (std::getenv("MINE_TRACE_MISSING_CALLS"))
                    std::fprintf(stderr, "mine: missing function called from %p\n",
                                 __builtin_return_address(0));
                return 0;
            };
            result = reinterpret_cast<uintptr_t>(neutral);
        }
        std::fprintf(stderr, "mine: stubbing missing %s %s\n", data ? "data" : "function",
                     name.c_str());
    }
    if (!result && !weak && ordinal != -3)
        throw Error("missing_symbol", name + " (ordinal " + std::to_string(ordinal) +
                                          ") required by " + image.file.path.string());
    if (result && forImport && translated && translated->pointerAuthenticationEnabled() &&
        arm64e_subtype(image.file.subtype))
        return arm64e_system_entry(*result, name);
    return result;
}

uintptr_t Loader::arm64e_system_entry(uintptr_t address, const std::string &name) const {
    // Preserve an actual interposed symbol. Only route bindings whose selected
    // implementation is the installed unsigned libSystem to its ABI veneer.
    using Veneer = std::pair<std::string_view, const char *>;
    static constexpr Veneer veneers[] = {
        {"___cxa_atexit", "_mine_arm64e_cxa_atexit"},
        {"___tlv_atexit", "_mine_arm64e_tlv_atexit"},
        {"__dyld_register_func_for_add_image", "_mine_arm64e_dyld_register_func_for_add_image"},
        {"__dyld_register_func_for_remove_image", "_mine_arm64e_dyld_register_func_for_remove_image"},
        {"__tlv_atexit", "_mine_arm64e_tlv_atexit"},
        {"_atexit", "_mine_arm64e_atexit"},
        {"_bsearch", "_mine_arm64e_bsearch"},
        {"_dlsym", "_mine_arm64e_dlsym"},
        {"_pthread_create", "_mine_arm64e_pthread_create"},
        {"_pthread_key_create", "_mine_arm64e_pthread_key_create"},
        {"_pthread_key_init_np", "_mine_arm64e_pthread_key_init_np"},
        {"_pthread_once", "_mine_arm64e_pthread_once"},
        {"_qsort", "_mine_arm64e_qsort"},
        {"_sigaction", "_mine_arm64e_sigaction"},
        {"_signal", "_mine_arm64e_signal"},
    };
    auto entry = std::ranges::lower_bound(veneers, std::string_view(name), {}, &Veneer::first);
    if (entry == std::end(veneers) || entry->first != name) return address;
    const auto *image = image_containing(address);
    if (!image || image->file.install_name != "/usr/lib/libSystem.B.dylib" || arm64e_subtype(image->file.subtype))
        return address;
    const auto &path = image->file.path;
    const auto system = runtime / "usr/lib/libSystem.B.dylib";
    std::error_code ec;
    if (path != system && !fs::equivalent(path, system, ec)) return address;
    auto target = image->exports.find(entry->second);
    if (target == image->exports.end())
        throw Error("arm64e_system_abi", "missing ARM64e system entry for " + name, "host");
    return target->second.value;
}
void Loader::setup_tls(Image &image) {
    uint64_t low = UINT64_MAX, high = 0;
    size_t alignment = 16;
    std::vector<uint64_t> initializers;
    for (auto &seg : image.file.segments)
        for (auto &s : seg.sections) {
            auto type = s.flags & 255;
            if (type == 17 || type == 18) {
                low = std::min(low, s.address);
                high = std::max(high, s.address + s.size);
                alignment = std::max(alignment, size_t(1) << s.align);
            }
            if (type == 21) {
                if (s.size % 8)
                    malformed("invalid TLS initializer function section");
                for (uint64_t off = 0; off < s.size; off += 8) {
                    uint64_t fn = 0;
                    std::memcpy(&fn, image.address(s.address + off, 8), 8);
                    if (fn) initializers.push_back(fn);
                }
            }
        }
    if (high > low) {
        if (translated)
            image.tls_key = translated->registerTls(image.address(low, high - low), high - low,
                                                    alignment, std::move(initializers));
        else {
            std::vector<uintptr_t> nativeInits(initializers.begin(), initializers.end());
            register_tls(image, low, high - low, alignment, std::move(nativeInits));
        }
    }
    for (auto &seg : image.file.segments)
        for (auto &s : seg.sections)
            if ((s.flags & 255) == 19) {
                if (s.size % 24 || !image.tls_key)
                    malformed("invalid TLV descriptor section");
                const uintptr_t thunk = translated
                    ? translated->bindHostCall(arm64::Cpu::hostCall("_mine_host_arm64_tlv"))
                    : reinterpret_cast<uintptr_t>(&mine_tlv_thunk);
                for (uint64_t i = 0; i < s.size; i += 24) {
                    auto p = image.address(s.address + i, 24);
                    uint64_t offset;
                    std::memcpy(&offset, p + 16, 8);
                    if (offset >= high - low)
                        malformed("TLV offset exceeds template");
                    std::memcpy(p, &thunk, 8);
                    std::memcpy(p + 8, &image.tls_key, 8);
                }
            }
}
uintptr_t Loader::bind_slot(Image &image, const LazyBind &binding) {
    // A weak coalescing fixup or another first caller may have patched this slot.
    auto target = __atomic_load_n(binding.slot, __ATOMIC_ACQUIRE);
    if (target == binding.helper) {
        auto value = resolve(image, binding.name, binding.ordinal, binding.weak, binding.addend == 0);
        target = value ? *value + binding.addend : 0;
        __atomic_store_n(binding.slot, target, __ATOMIC_RELEASE);
    }
    return target;
}

uintptr_t Loader::resolve_stub(uintptr_t cookie, uint64_t offset) {
    std::lock_guard lock(mutex);
    for (const auto &image : images) {
        if (!image->contains(cookie)) continue;
        const auto it = image->lazy_binds.find(offset);
        if (it == image->lazy_binds.end())
            malformed("stub helper supplied unknown lazy binding offset");
        return bind_slot(*image, it->second);
    }
    malformed("stub helper supplied unknown image address");
}

void Loader::prepare(Image *local_image, bool bind_now) {
    for (auto &image : images)
        if (!image->fixed) {
            image->translation = translated;
            rebase(*image);
            bind(*image, image->file.bind, false, false);
            bind(*image, image->file.lazy_bind, true, false, !bind_now);
            bind(*image, image->file.weak_bind, false, true);
            chained(*image);
            setup_tls(*image);
            for (auto &s : image->file.segments)
                if (s.name != "__PAGEZERO" && s.size) {
                    auto address = reinterpret_cast<uintptr_t>(image->address(s.address, s.size));
                    auto protection = protect_image_vm(address, s.size, int(s.prot), int(s.maxprot));
                    if (protection)
                        throw Error("protect_failed",
                                    "guest VM protection failed: " + std::to_string(protection),
                                    "host");
                }
            image->fixed = true;
            // Lazy bindings own their names and slots after fixup. Only the main
            // executable needs the original file bytes for loaded-code validation.
            if (image != images.front())
                std::vector<uint8_t>().swap(image->file.storage);
        }
    // Darwin RTLD_LOCAL hides the newly opened top image from subsequent flat
    // searches. Its dependencies retain their own visibility. Initial fixups
    // can still resolve that image's own weak/flat references before it is hidden.
    if (local_image)
        local_image->hidden_exports = true;
    bootstrap_objc();
    if (translated && translated->current().exited())
        return;
    if (translated && !objc_map &&
        std::any_of(images.begin(), images.end(), [](const auto &image) { return image->has_objc; }))
        throw Error("arm64_objc", "ARM64 Objective-C images require a registered runtime");
    notify_objc_mapped();
    if (translated && translated->current().exited())
        return;
    for (size_t i = 0; i < images.size(); ++i) {
        auto *image = images[i].get();
        if (image->add_notified)
            continue;
        image->add_notified = true;
        // Callbacks may register callbacks or load another image recursively.
        auto callbacks = add_image_callbacks;
        for (auto callback : callbacks) {
            notify_image_callback(callback, *image);
            if (translated && translated->current().exited())
                return;
        }
    }
}
void Loader::bootstrap_objc() {
    if (objc_bootstrapped)
        return;
    Image *runtime_image = nullptr;
    for (const auto &image : images)
        if (image->file.install_name == "/usr/lib/libobjc.A.dylib") {
            runtime_image = image.get();
            break;
        }
    if (!runtime_image)
        return;
    std::unordered_set<Image *> seen;
    auto entry = exported(*runtime_image, "__objc_init", seen);
    if (!entry.value_or(0))
        throw Error("objc_bootstrap", "libobjc.A.dylib does not export _objc_init");
    // Equivalent to libSystem's early runtime hook. Guard before calling guest
    // code: _objc_init may dlopen libobjc-trampolines before registering callbacks.
    objc_bootstrapped = true;
    const auto count = images.size();
    for (size_t i = 0; i < count; ++i)
        if (images[i]->file.install_name == "/usr/lib/libSystem.B.dylib") {
            // Core CRT/stdio state must exist before objc4 reads its environment.
            // Recursing through libSystem dependencies here would enter dispatch
            // and call _objc_init inside an ordinary constructor, too late for +load.
            std::unordered_set<Image *> system_seen;
            auto startup = exported(*images[i], "_mine_libsystem_init", system_seen);
            if (!startup.value_or(0))
                throw Error("system_bootstrap", "Mine libSystem has no early initialization hook");
            if (translated) {
                const uint64_t arguments[] = {uint64_t(argc), uintptr_t(argv), uintptr_t(envp)};
                translated->current().call(*startup, arguments);
            } else {
                reinterpret_cast<void (*)()>(*startup)();
            }
        }
    if (translated)
        translated->current().call(*entry, {});
    else
        reinterpret_cast<void (*)()>(*entry)();
}
void Loader::notify_objc_mapped() {
    if (!objc_map)
        return;
    std::vector<const char *> paths;
    std::vector<const void *> headers;
    for (const auto &image : images)
        if (image->fixed && image->has_objc && !image->objc_mapped) {
            paths.push_back(translated ? reinterpret_cast<const char *>(
                                            translated->internImageString(image->file.path.native()))
                                       : image->file.path.c_str());
            headers.push_back(reinterpret_cast<void *>(image->header));
        }
    // Mark the whole batch before calling out, so recursive dlopen/registration
    // never delivers an already-notified image for a second time.
    for (const auto &image : images)
        if (image->fixed && image->has_objc)
            image->objc_mapped = true;
    if (headers.empty()) return;
    if (translated) {
        const size_t bytes = headers.size() * sizeof(void *);
        uint64_t address = translated->allocate(2 * bytes);
        if (!address)
            throw Error("arm64_allocation", "unable to allocate the ARM64 Objective-C image table", "host");
        auto release = [this](void *pointer) { translated->release(uintptr_t(pointer)); };
        std::unique_ptr<void, decltype(release)> table(reinterpret_cast<void *>(address), release);
        translated->write(address, paths.data(), bytes);
        translated->write(address + bytes, headers.data(), bytes);
        const uint64_t args[] = {headers.size(), address, address + bytes};
        translated->current().call(reinterpret_cast<uintptr_t>(objc_map), args);
    } else {
        objc_map(unsigned(headers.size()), paths.data(), headers.data());
    }
}
void Loader::notify_objc_image(ObjcImage callback, const Image &image) {
    if (translated) {
        const uint64_t args[] = {translated->internImageString(image.file.path.native()), image.header};
        translated->current().call(reinterpret_cast<uintptr_t>(callback), args);
    } else {
        callback(image.file.path.c_str(), reinterpret_cast<void *>(image.header));
    }
}
void Loader::register_objc(ObjcMapped mapped, ObjcImage init, ObjcImage unmapped) {
    std::lock_guard lock(mutex);
    if (!mapped || !init || !unmapped)
        throw Error("objc_callback", "ObjC notification requires all three callbacks", "input");
    if (objc_map)
        throw Error("objc_callback", "only one Objective-C runtime may register notifications");
    objc_map = mapped;
    objc_init = init;
    objc_unmap = unmapped;
    notify_objc_mapped();
    if (translated && translated->current().exited())
        return;
    // A runtime loaded after application startup also receives +load for images
    // whose ordinary constructors already ran. Reentrant loads are notified by
    // their own initialize() call and excluded here by objc_initialized.
    const auto count = images.size();
    for (size_t i = 0; i < count; ++i) {
        auto *image = images[i].get();
        if (image->initialized && image->objc_mapped && !image->objc_initialized) {
            image->objc_initialized = true;
            notify_objc_image(objc_init, *image);
        }
    }
}
void Loader::register_add_image(ImageCallback callback) {
    std::lock_guard lock(mutex);
    if (!callback)
        throw Error("image_callback", "null add-image callback", "input");
    add_image_callbacks.push_back(callback);
    const auto count = images.size();
    for (size_t i = 0; i < count; ++i) {
        auto *image = images[i].get();
        if (image->fixed) {
            notify_image_callback(callback, *image);
            if (translated && translated->current().exited())
                return;
        }
    }
}
void Loader::notify_image_callback(ImageCallback callback, const Image &image) {
    if (translated) {
        const uint64_t args[] = {image.header, image.slide};
        translated->current().call(reinterpret_cast<uintptr_t>(callback), args);
    } else {
        callback(reinterpret_cast<void *>(image.header), long(image.slide));
    }
}
void Loader::initialize(Image &image) {
    if (image.initialized || image.initializing || (translated && translated->current().exited()))
        return;
    image.initializing = true;
    startupTrace("image_init_begin", image.file.path.string());
    for (size_t i = 0; i < image.deps.size(); ++i)
        if (image.deps[i].image && !image.file.dependencies[i].upward) {
            initialize(*image.deps[i].image);
            if (translated && translated->current().exited())
                return;
        }
    if (objc_init && image.objc_mapped && !image.objc_initialized) {
        image.objc_initialized = true;
        startupTrace("objc_load_begin", image.file.path.string());
        notify_objc_image(objc_init, image);
        if (translated && translated->current().exited())
            return;
        startupTrace("objc_load_end", image.file.path.string());
    }
    for (auto &seg : image.file.segments)
        for (auto &s : seg.sections)
            if ((s.flags & 255) == 9 || (s.flags & 255) == 22) {
                bool offsets = (s.flags & 255) == 22;
                unsigned stride = offsets ? 4 : 8;
                if (s.size % stride)
                    malformed("initializer section size");
                for (uint64_t i = 0; i < s.size; i += stride) {
                    uintptr_t ptr = 0;
                    std::memcpy(&ptr, image.address(s.address + i, stride), stride);
                    if (offsets && ptr > UINTPTR_MAX - image.header)
                        malformed("initializer offset overflow");
                    if (offsets)
                        ptr += image.header;
                    if (!ptr || (offsets && !image.contains(ptr)))
                        malformed("invalid initializer address");
                    startupTrace("constructor_begin", image.file.path.string(), ptr);
                    if (translated) {
                        const uint64_t arguments[] = {uint64_t(argc), uintptr_t(argv), uintptr_t(envp), uintptr_t(apple)};
                        translated->current().call(ptr, arguments);
                        if (translated->current().exited())
                            return;
                    } else
                        reinterpret_cast<void (*)(int, char **, char **, char **)>(ptr)(argc, argv, envp, apple);
                    startupTrace("constructor_end", image.file.path.string(), ptr);
                }
            }
    image.initialized = true;
    image.initializing = false;
    init_order.push_back(&image);
    startupTrace("image_init_end", image.file.path.string());
}
void Loader::register_remove_image(ImageCallback callback) {
    std::lock_guard lock(mutex);
    if (!callback)
        throw Error("image_callback", "null remove-image callback", "input");
    // Unlike add-image notification, removal registration does not replay.
    remove_image_callbacks.push_back(callback);
}
void Loader::notify_remove_image(Image &image) {
    if (image.objc_mapped) {
        image.objc_mapped = false;
        notify_objc_image(objc_unmap, image);
    }
    if (!image.add_notified)
        return;
    image.add_notified = false;
    auto callbacks = remove_image_callbacks;
    for (auto callback : callbacks) {
        notify_image_callback(callback, image);
        if (translated && translated->current().exited())
            return;
    }
}
void Loader::run_finalizer_entry(const AtExit &f) {
    // User finalizers may call into the loader or join another thread.
    // They must not run while holding its registration lock.
    if (translated) {
        auto fn = reinterpret_cast<uintptr_t>(f.fn);
        const uint64_t args[] = {reinterpret_cast<uintptr_t>(f.argument)};
        translated->current().call(fn, f.plain ? std::span<const uint64_t>{} : std::span<const uint64_t>{args});
        if (translated->current().exited())
            return;
    } else if (f.plain)
        reinterpret_cast<void (*)()>(f.fn)();
    else
        f.fn(f.argument);
}
void Loader::finalize(void *dso) {
    for (;;) {
        AtExit f{};
        {
            std::lock_guard lock(mutex);
            auto found =
                std::find_if(finalizers.rbegin(), finalizers.rend(),
                             [&](const AtExit &entry) { return !dso || entry.dso == dso; });
            if (found == finalizers.rend())
                break;
            f = *found;
            finalizers.erase(std::next(found).base());
        }
        run_finalizer_entry(f);
    }
}
void Loader::finish(bool finishCurrentThread) {
    uintptr_t tlv_exit = 0;
    {
        std::lock_guard lock(mutex);
        if (finishing)
            return;
        finishing = true;
        for (const auto &image : images) {
            if (!finishCurrentThread)
                break;
            if (image->file.install_name == "/usr/lib/libSystem.B.dylib") {
                std::unordered_set<Image *> seen;
                tlv_exit = exported(*image, "__tlv_exit", seen).value_or(0);
                break;
            }
        }
    }
    // The exiting thread's C++ thread_local objects precede process finalizers.
    if (tlv_exit) {
        if (translated)
            translated->current().call(tlv_exit, {});
        else
            reinterpret_cast<void (*)()>(tlv_exit)();
    }
    finalize(nullptr);
    if (translated && translated->current().exited())
        return;
    std::vector<Image *> order;
    {
        std::lock_guard lock(mutex);
        order = init_order;
    }
    for (auto it = order.rbegin(); it != order.rend(); ++it) {
        for (auto &seg : (*it)->file.segments)
            for (auto &s : seg.sections)
                if ((s.flags & 255) == 10) {
                    if (s.size % 8)
                        malformed("terminator section size");
                    for (uint64_t i = s.size; i; i -= 8) {
                        uintptr_t p;
                        std::memcpy(&p, (*it)->address(s.address + i - 8, 8), 8);
                        if (translated)
                            translated->current().call(p, {});
                        else
                            reinterpret_cast<void (*)()>(p)();
                    }
                }
    }
}
namespace {
struct LegacyLaunch {
    Loader &loader;
    Image &main;
    size_t env_count;
};

// Install the actual stack vectors before any initializer sees the CRT globals.
void setup_unixthread(uintptr_t *stack, void *context) {
    auto &launch = *static_cast<LegacyLaunch *>(context);
    auto &loader = launch.loader;
    stack[0] = loader.argc;
    char **argv = reinterpret_cast<char **>(stack + 1);
    char **envp = std::copy_n(loader.argv, loader.argc + 1, argv);
    char **apple = std::copy_n(loader.envp, launch.env_count + 1, envp);
    std::copy_n(loader.apple, 2, apple);
    loader.argv = argv;
    loader.envp = envp;
    loader.apple = apple;
    loader.prepare();
    loader.initialize(launch.main);
    startupTrace("legacy_entry_transfer", launch.main.file.path.string());
}

void finish_unixthread(void *result) {
    retire_guest_main_thread(result);
    active_loader->finish();
}
} // namespace
int Loader::run(const fs::path &path, std::vector<std::string> &args, char **environment,
                std::unique_ptr<MachO> parsed_main) {
    executable = fs::canonical(path);
    std::string guestPlatform;
    std::vector<char *> guestEnvironment;
    prepareGuestEnvironment(environment, guestEnvironment, guestPlatform);
    envp = guestEnvironment.data();
    argc = int(args.size());
    std::vector<char *> pointers;
    for (auto &a : args)
        pointers.push_back(a.data());
    pointers.push_back(nullptr);
    argv = pointers.data();
    std::string apple_path = "executable_path=" + executable.string();
    char *apple_values[] = {apple_path.data(), nullptr};
    apple = apple_values;
    active_loader = this;
    set_runtime_font_directory(font_directory().native());
    if (cpu != cpu_arm64) {
        initialize_commpage();
        initialize_main_thread();
    }
    startupTrace("load_begin", executable.string());
    auto *main = load(executable, {}, std::move(parsed_main));
    startupTrace("load_end", executable.string());
    const auto &file = main->file;
    if (file.filetype != 2 || (!file.entry && !file.unixthread))
        throw Error("entry", "expected an executable with LC_MAIN or LC_UNIXTHREAD");
    if (file.unixthread && (!file.unixthread->pc || !file.unixthread->default_state))
        throw Error("entry_state", "LC_UNIXTHREAD requires a default " + MachO::architecture(cpu) + " register state");
    const uint64_t position = file.entry ? *file.entry : *file.unixthread->pc;
    uintptr_t entry = 0;
    for (const auto &s : file.segments) {
        uint64_t base = file.entry ? s.offset : s.address;
        if ((s.prot & 4) && position >= base && position - base < s.file_size) {
            entry = main->slide + s.address + (position - base);
            break;
        }
    }
    if (!entry)
        malformed("entry point not in executable file-backed segment");

    if (cpu == cpu_arm64)
        return run_arm64(*main, entry);

    int result = 0;
    if (file.unixthread) {
        size_t env_count = 0;
        while (envp[env_count]) ++env_count;
        LegacyLaunch launch{*this, *main, env_count};
        // argc, argv + NULL, envp + NULL, executable_path + NULL.
        mine_invoke_unixthread(entry, 1 + pointers.size() + env_count + 1 + 2,
                               setup_unixthread, &launch, finish_unixthread);
    } else {
        startupTrace("prepare_begin", executable.string());
        prepare();
        startupTrace("prepare_end", executable.string());
        initialize(*main);
        startupTrace("main_transfer", executable.string(), entry);
        result = invoke_guest_main(reinterpret_cast<int (*)(int, char **, char **, char **)>(entry),
                                   argc, argv, envp, apple);
        startupTrace("main_return", executable.string(), entry);
        if (std::getenv("MINE_TRACE_STARTUP"))
            std::fprintf(stderr, "mine: guest main result=%d pid=%d\n", result, getpid());
        finish();
    }
    ::fflush(nullptr);
    // This loader runs only in the supervised child. Returning through its
    // C++ destructors would unmap code/argv while unjoined guest threads could
    // still be running. A normal Darwin main return ends the entire process;
    // the kernel reclaims mappings and all threads together after finalizers.
    ::_exit(result);
}

int Loader::run_arm64(Image &main, uintptr_t entry) {
    struct Stack {
        vm_address_t address = 0;
        vm_size_t size = 0;
        ~Stack() {
            if (address)
                deallocate_guest_vm(current_task_port, address, size);
        }
    } stack;
    const std::array<char **, 3> vectors{argv, envp, apple};
    size_t stringBytes = 0, words = 1;
    for (auto vector : vectors) {
        for (auto cursor = vector; *cursor; ++cursor) {
            stringBytes += std::strlen(*cursor) + 1;
            ++words;
        }
        ++words;
    }
    // Space for the initial process vectors is independent of the guest call stack.
    stack.size = ((size_t{8} << 20) + stringBytes + words * sizeof(uint64_t) + 16 + 16383) &
                 ~vm_size_t{16383};
    if (allocate_translated_vm(current_task_port, &stack.address, stack.size, VM_FLAGS_ANYWHERE))
        throw Error("arm64_stack", "unable to allocate the ARM64 process stack", "host");
    arm64::Cpu executor;
    if (arm64e_subtype(main.file.subtype)) executor.enablePointerAuthentication();
    struct Invocation {
        Loader &loader;
        arm64::Cpu &executor;
        ~Invocation() {
            for (auto &image : loader.images)
                image->translation = nullptr;
            loader.translated = nullptr;
        }
    } invocation{*this, executor};
    translated = &executor;

    try {
        auto stringAddress = stack.address + stack.size - stringBytes;
        auto table = (stringAddress - words * sizeof(uint64_t)) & ~uint64_t{15};
        uint64_t cursor = table;
        auto push = [&](uint64_t value) {
            executor.write(cursor, &value, sizeof(value));
            cursor += sizeof(value);
        };
        push(argc);
        std::array<uint64_t, 4> arguments{uint64_t(argc)};
        for (size_t i = 0; i < vectors.size(); ++i) {
            arguments[i + 1] = cursor;
            for (auto s = vectors[i]; *s; ++s) {
                size_t bytes = std::strlen(*s) + 1;
                executor.write(stringAddress, *s, bytes);
                push(stringAddress);
                stringAddress += bytes;
            }
            push(0);
        }
        argv = reinterpret_cast<char **>(arguments[1]);
        envp = reinterpret_cast<char **>(arguments[2]);
        apple = reinterpret_cast<char **>(arguments[3]);
        executor.setEnvironment(arguments[2]);
        executor.setStack(table);
        executor.initializeMainThread(stack.address, stack.size);
        startupTrace("prepare_begin", executable.string());
        prepare();
        startupTrace("prepare_end", executable.string());
        for (const auto &image : images) {
            if (image->file.install_name == "/usr/lib/libSystem.B.dylib") {
                std::unordered_set<Image *> seen;
                auto finalizer = exported(*image, "_mine_arm64_thread_finish", seen);
                if (!finalizer) {
                    seen.clear();
                    finalizer = exported(*image, "__tlv_exit", seen);
                }
                executor.setThreadFinalizer(finalizer.value_or(0));
                break;
            }
        }
        initialize(main);
        int status = executor.exitCode();
        if (!executor.exited()) {
            startupTrace(main.file.unixthread ? "legacy_entry_transfer" : "main_transfer", executable.string(), entry);
            status = main.file.unixthread ? executor.start(entry, table) : int(executor.call(entry, arguments));
            startupTrace("main_return", executable.string(), entry);
        }
        const bool mainThreadFinished = executor.finishMainThread(status);
        const bool processExited = executor.exited();
        if (processExited) status = executor.exitCode();
        if (!processExited || executor.shouldFinalize()) {
            executor.resumeForFinalizers();
            finish(!mainThreadFinished);
            // The supervisor exits the host process without running Linux CRT
            // finalizers. Flush only on a normal guest exit.
            if (!executor.exited() || executor.shouldFinalize())
                std::fflush(nullptr);
        }
        if (executor.exited()) status = executor.exitCode();
        executor.stopThreads(status);
        executor.report();
        return status;
    } catch (...) {
        // A worker may still own a guest stack when the main thread fails.
        // Report the cause before process teardown if the worker cannot return.
        executor.stopThreads(125, std::current_exception());
        throw;
    }
}

void *Loader::open(const char *name, int mode, uintptr_t caller_address) {
    std::lock_guard lock(mutex);
    // dlclose already pins loaded images until process exit, as NODELETE requests.
    constexpr int nodelete = 0x80;
    if (mode & ~(0x11f | nodelete))
        throw Error("dlopen_mode", "unsupported dlopen flags");
    auto acquire = [&](Image *image) -> void * {
        if (!(mode & 4))
            image->hidden_exports = false;
        // RTLD_NODELETE pins the image exactly as dyld does: dlclose releases
        // the handle, but the mapping and every registered finalizer survive.
        if (mode & nodelete)
            image->nodelete = true;
        // RTLD_FIRST is a property of the handle, not the image. Both handle
        // kinds can coexist with independent reference counts.
        auto handle =
            reinterpret_cast<void *>(reinterpret_cast<uintptr_t>(image) | ((mode & 0x100) ? 1 : 0));
        ++handles[handle];
        return handle;
    };
    if (!name) {
        return acquire(images.front().get());
    }
    const std::string_view requested(name);
    const bool leaf = !requested.empty() && requested.front() != '@' && requested.find('/') == requested.npos;
    if ((mode & 0x10) || leaf) {
        // Resolve already-mapped install names without reopening their files.
        const std::string implicit = leaf ? "@rpath/" + std::string(requested) : std::string();
        for (auto &image : images) {
            if (((mode & 0x10) && (image->file.install_name == name || image->file.path == name)) ||
                (leaf && image->file.install_name == implicit)) {
                auto *existing = image.get();
                if (!(mode & 0x10)) {
                    if (!(mode & 4)) existing->hidden_exports = false;
                    prepare((mode & 4) && !existing->fixed ? existing : nullptr, (mode & 2) != 0);
                    initialize(*existing);
                }
                return acquire(existing);
            }
        }
    }
    const Image *caller = image_containing(caller_address);
    if (!caller) caller = images.front().get();
    fs::path p = locate(name, *caller, true);
    if (mode & 0x10) {
        auto found = loaded.find(fs::canonical(p).string());
        if (found == loaded.end())
            throw Error("library_not_loaded",
                        "RTLD_NOLOAD image is not loaded: " + std::string(name));
        return acquire(found->second);
    }
    auto original_count = images.size();
    Image *image;
    try {
        image = load(p, caller->runpaths);
        if (!(mode & 4))
            image->hidden_exports = false;
        prepare((mode & 4) && !image->fixed ? image : nullptr, (mode & 2) != 0);
    } catch (...) {
        // A failed dependency/bind must not leave a half-loaded image that a
        // subsequent dlopen could mistake for a successful previous load.
        while (images.size() > original_count) {
            notify_remove_image(*images.back());
            loaded.erase(images.back()->file.path.string());
            invalidate_image_ranges();
            images.pop_back();
        }
        throw;
    }
    initialize(*image);
    return acquire(image);
}
void *Loader::symbol(void *handle, const char *symbol_name, bool arm64eResult, uintptr_t caller) try {
    std::lock_guard lock(mutex);
    std::string name = "_" + std::string(symbol_name);
    std::unordered_set<Image *> seen;
    const auto result = [&](uintptr_t address) {
        if (arm64eResult && translated && translated->pointerAuthenticationEnabled() && address) {
            address = arm64e_system_entry(address, name);
            const auto *owner = image_containing(address);
            if ((owner && owner->contains_instructions(address)) || translated->hasBoundHostCall(address))
                address = translated->signPointer(0, address, 0);
        }
        return reinterpret_cast<void *>(address);
    };
    if (handle == reinterpret_cast<void *>(-2))
        return result(resolve(*images.front(), name, -2, false, false).value());
    if (handle == reinterpret_cast<void *>(-1)) {
        auto current = std::find_if(images.begin(), images.end(), [&](const auto &image) {
            return image.get() == image_containing(caller);
        });
        if (current == images.end())
            throw Error("dl_caller", "RTLD_NEXT caller is not in a loaded image", "input");
        for (++current; current != images.end(); ++current) {
            if ((*current)->hidden_exports)
                continue;
            seen.clear();
            if (auto address = exported(**current, name, seen))
                return result(*address);
        }
        throw Error("missing_symbol", name + " not exported after RTLD_NEXT caller");
    }
    auto *image = reinterpret_cast<Image *>(reinterpret_cast<uintptr_t>(handle) & ~uintptr_t(1));
    if (!handles.contains(handle))
        throw Error("dl_handle", "invalid or closed dlopen handle", "input");
    if (reinterpret_cast<uintptr_t>(handle) & 1) {
        auto address = exported(*image, name, seen);
        if (!address)
            throw Error("missing_symbol", name + " not exported by RTLD_FIRST image");
        return result(*address);
    }
    if (image == images.front().get())
        return result(resolve(*image, name, -2, false, false).value());
    std::unordered_set<Image *> searched;
    std::function<std::optional<uintptr_t>(Image &)> search =
        [&](Image &current) -> std::optional<uintptr_t> {
        if (!searched.insert(&current).second)
            return std::nullopt;
        seen.clear();
        if (auto address = exported(current, name, seen))
            return address;
        for (auto &dependency : current.deps) {
            auto address = dependency.host    ? host_export(name)
                           : dependency.image ? search(*dependency.image)
                                              : std::nullopt;
            if (address)
                return address;
        }
        return std::nullopt;
    };
    auto p = search(*image);
    if (!p)
        throw Error("missing_symbol", name + " not exported by dlopen image");
    return result(*p);
} catch (const std::exception &error) {
    if (std::getenv("MINE_TRACE_DLOPEN"))
        std::fprintf(stderr,"mine: dlsym(%p, %s, caller=%p): %s\n",handle,symbol_name?symbol_name:"(null)",
                     reinterpret_cast<void *>(caller),error.what());
    throw;
}
int Loader::close(void *handle) {
    std::lock_guard lock(mutex);
    auto it = handles.find(handle);
    if (it == handles.end())
        throw Error("dl_handle", "invalid or closed dlopen handle", "input");
    if (--it->second)
        return 0;
    handles.erase(it);
    auto *target = reinterpret_cast<Image *>(reinterpret_cast<uintptr_t>(handle) & ~uintptr_t(1));
    // Select the unloadable closure in dependency order without running guest
    // code: the closed image first, then dependencies it was the last user of.
    std::vector<Image *> teardown;
    std::vector<Image *> queue{target};
    while (!queue.empty()) {
        auto *image = queue.back();
        queue.pop_back();
        if (!image || !unloadable_now(*image))
            continue;
        image->unloading = true;
        teardown.push_back(image);
        for (const auto &dep : image->deps)
            if (dep.image)
                queue.push_back(dep.image);
    }
    // Execution pass. Guest terminators and remove callbacks may reenter the
    // recursive loader mutex (dlsym, dlopen, dlclose); the same discipline as
    // open()'s failure path applies.
    for (auto *image : teardown)
        teardown_image(*image);
    return 0;
}
bool Loader::unloadable_now(Image &image) {
    if (finishing || image.unloading || !image.initialized || image.initializing)
        return false;
    // The main executable, RTLD_NODELETE images, images with registered TLS
    // templates (the registry is append-only) and ObjC images (objc4-818.2 has
    // no class deregistration) stay pinned until process exit.
    if (&image == images.front().get() || image.nodelete || image.has_objc || image.tls_key)
        return false;
    const uintptr_t plain = reinterpret_cast<uintptr_t>(&image);
    if (handles.contains(reinterpret_cast<void *>(plain)) ||
        handles.contains(reinterpret_cast<void *>(plain | 1)))
        return false;
    for (const auto &entry : images) {
        if (entry.get() == &image || entry->unloading)
            continue;
        for (const auto &dep : entry->deps)
            if (dep.image == &image)
                return false;
    }
    return true;
}
void Loader::run_image_terminators(Image &image) {
    // __mod_term_func lists (S_MOD_TERM_FUNC_POINTERS) run in reverse order of
    // the initializers, matching dyld's teardown of the same section type.
    for (auto seg = image.file.segments.rbegin(); seg != image.file.segments.rend(); ++seg)
        for (auto s = seg->sections.rbegin(); s != seg->sections.rend(); ++s)
            if ((s->flags & 255) == 10) {
                if (s->size % 8)
                    malformed("terminator section size");
                for (int64_t at = int64_t(s->size) - 8; at >= 0; at -= 8) {
                    uintptr_t ptr = 0;
                    std::memcpy(&ptr, image.address(s->address + uint64_t(at), 8), 8);
                    if (!ptr || !image.contains(ptr))
                        malformed("invalid terminator address");
                    if (translated) {
                        translated->current().call(ptr, {});
                        if (translated->current().exited())
                            return;
                    } else
                        reinterpret_cast<void (*)()>(ptr)();
                }
            }
}
void Loader::teardown_image(Image &image) {
    // The recursive mutex stays held across guest code, as in open().
    finalize(reinterpret_cast<void *>(image.header));
    // A DSO-keyed pass alone leaves plain atexit() registrations dangling:
    // the guest shim cannot see its caller, so those carry no DSO token and
    // the exit path would later call into unmapped code. Run and drop every
    // remaining registration whose code lives inside the image going away.
    for (;;) {
        AtExit f{};
        {
            std::lock_guard lock(mutex);
            auto found = std::find_if(finalizers.rbegin(), finalizers.rend(),
                                       [&](const AtExit &entry) {
                                           return image.contains(reinterpret_cast<uintptr_t>(entry.fn));
                                       });
            if (found == finalizers.rend())
                break;
            f = *found;
            finalizers.erase(std::next(found).base());
        }
        run_finalizer_entry(f);
    }
    run_image_terminators(image);
    notify_remove_image(image);
    std::erase(init_order, &image);
    loaded.erase(image.file.path.string());
    auto found = std::find_if(images.begin(), images.end(),
                               [&](const std::unique_ptr<Image> &entry) { return entry.get() == &image; });
    if (found != images.end())
        images.erase(found);
    invalidate_image_ranges();
}
} // namespace mine
