// SPDX-License-Identifier: MIT
#pragma once
#include "macho.hpp"
#include "../../sdk/include/mine/unwind_abi.h"
#include <array>
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace mine {
namespace arm64 { class Cpu; }
struct Export {
    uint64_t value = 0, flags = 0, ordinal = 0;
    std::string import_name;
};
struct LazyBind {
    uintptr_t *slot;
    uintptr_t helper;
    std::string name;
    int ordinal;
    int64_t addend;
    bool weak;
};
struct Image;
struct DepRef {
    Image *image = nullptr;
    bool host = false;
};
struct Image {
    MachO file;
    void *mapping = nullptr;
    uint64_t mapping_size = 0, low = 0, slide = 0, header = 0;
    arm64::Cpu *translation = nullptr;
    std::vector<DepRef> deps;
    std::vector<fs::path> runpaths;
    std::unordered_map<std::string, Export> exports;
    std::unordered_map<uint64_t, LazyBind> lazy_binds;
    bool fixed = false, initialized = false, initializing = false;
    bool add_notified = false;
    bool has_objc = false, objc_mapped = false, objc_initialized = false;
    bool hidden_exports = false;
    bool nodelete = false, unloading = false;
    uint64_t tls_key = 0;
    explicit Image(const fs::path &path, uint32_t cpu = 0) : file(path, cpu) {}
    explicit Image(MachO &&parsed) : file(std::move(parsed)) {}
    ~Image();
    uint8_t *address(uint64_t vm, uint64_t size = 1) const;
    uint8_t *location(size_t segment, uint64_t offset, uint64_t size = 8) const;
    bool contains(uintptr_t address, size_t length = 1) const;
    bool contains_instructions(uintptr_t address) const;
    // The caller holds the owning loader's mutex.
    std::pair<const char *, uintptr_t> symbol_at_address(uintptr_t address) const;
    const dyld_unwind_sections &unwind_sections() const;

  private:
    struct AddressSymbol {
        uintptr_t address;
        const char *name;
    };
    struct AddressSection {
        uintptr_t start;
        uint64_t size;
        std::vector<AddressSymbol> symbols;
    };
    struct AddressIndex {
        struct CachedLookup {
            uintptr_t pc = 0;
            AddressSymbol symbol{};
            bool valid = false;
        };
        std::vector<AddressSymbol> exports;
        std::vector<AddressSection> sections;
        std::array<CachedLookup, 32> recent{};
    };
    AddressIndex index_symbols() const;
    mutable std::unique_ptr<AddressIndex> addressIndex;
    mutable std::optional<dyld_unwind_sections> unwindSections;
};
struct AtExit {
    void (*fn)(void *);
    void *argument;
    void *dso;
    bool plain;
};
class Loader {
  public:
    std::recursive_mutex mutex;
    fs::path runtime, executable;
    uint32_t cpu;
    arm64::Cpu *translated = nullptr;
    std::vector<std::unique_ptr<Image>> images;
    std::vector<Image *> init_order;
    std::vector<AtExit> finalizers;
    using ImageCallback = void (*)(const void *, long);
    std::vector<ImageCallback> add_image_callbacks;
    std::vector<ImageCallback> remove_image_callbacks;
    using ObjcMapped = void (*)(unsigned, const char *const *, const void *const *);
    using ObjcImage = void (*)(const char *, const void *);
    ObjcMapped objc_map = nullptr;
    ObjcImage objc_init = nullptr, objc_unmap = nullptr;
    bool objc_bootstrapped = false;
    std::unordered_map<std::string, Image *> loaded;
    std::unordered_map<void *, size_t> handles;
    int argc = 0;
    char **argv = nullptr;
    char **envp = nullptr;
    char **apple = nullptr;
    bool finishing = false;
    explicit Loader(fs::path prefix, uint32_t architecture = cpu_x86_64)
        : runtime(std::move(prefix)), cpu(architecture) {}
    fs::path font_directory() const;
    Image *load(const fs::path &, const std::vector<fs::path> &inherited = {},
                std::unique_ptr<MachO> parsed = {});
    fs::path locate(const std::string &, const Image &, bool dynamic = false) const;
    void prepare(Image *local_image = nullptr, bool bind_now = false);
    uintptr_t bind_slot(Image &, const LazyBind &);
    void initialize(Image &);
    void finish(bool finishCurrentThread = true);
    void finalize(void *dso);
    void register_add_image(ImageCallback);
    void register_remove_image(ImageCallback);
    void notify_image_callback(ImageCallback, const Image &);
    void notify_remove_image(Image &);
    const Image *image_containing(uintptr_t address) const; // Caller holds mutex.
    const void *image_location(uintptr_t address, bool header);
    bool image_immutable(uintptr_t address, size_t length);
    bool find_unwind_sections(uintptr_t address, dyld_unwind_sections &);
    void register_objc(ObjcMapped, ObjcImage, ObjcImage);
    void notify_objc_mapped();
    void notify_objc_image(ObjcImage, const Image &);
    void bootstrap_objc();
    int run(const fs::path &, std::vector<std::string> &arguments, char **environment,
            std::unique_ptr<MachO> parsed_main = {});
    int run_arm64(Image &, uintptr_t entry);
    std::optional<uintptr_t> host_export(const std::string &);
    uintptr_t resolve_stub(uintptr_t cookie, uint64_t offset);
    std::optional<uintptr_t> resolve(Image &, const std::string &, int ordinal, bool weak, bool forImport = true);
    std::optional<uintptr_t> exported(Image &, const std::string &, std::unordered_set<Image *> &);
    void *open(const char *, int, uintptr_t caller);
    void *symbol(void *, const char *, bool arm64eResult = false, uintptr_t caller = 0);
    int close(void *);
    // dlclose reclamation, mirroring dyld: an image whose last dlopen handle and
    // last dependent both disappear runs its __cxa_atexit registrations, its
    // __mod_term_func list, then unmaps and invalidates translations.
    bool unloadable_now(Image &);
    void run_image_terminators(Image &);
    void run_finalizer_entry(const AtExit &f);
    void teardown_image(Image &);
    void map(Image &);
    void read_exports(Image &);
    void rebase(Image &);
    void bind(Image &, Range, bool lazy, bool weak, bool defer = false);
    void chained(Image &);
    void setup_tls(Image &);

  private:
    uintptr_t arm64e_system_entry(uintptr_t address, const std::string &name) const;
    struct ImageAddressRange {
        uintptr_t first, last, prefixLast;
        size_t imageIndex;
    };
    mutable std::vector<ImageAddressRange> imageRanges;
    std::atomic<uint64_t> imageGeneration{0};
    void invalidate_image_ranges();
    void index_image_ranges() const;
};
extern Loader *active_loader;
uintptr_t bridge_symbol(const std::string &);
uintptr_t system_symbol(const std::string &);
void *tls_address(uint64_t key, uint64_t offset);
void register_tls(Image &, uint64_t address, uint64_t size, size_t alignment,
                  std::vector<uintptr_t> initializers = {});
extern "C" void mine_tlv_thunk();
} // namespace mine
