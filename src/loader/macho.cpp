// SPDX-License-Identifier: MIT
#include "macho.hpp"
#include <algorithm>
#include <cstring>
#include <fstream>
#include <limits>
#include <sstream>

namespace mine {
void Bytes::check(uint64_t off, uint64_t n) const {
    if (off > data.size() || n > data.size() - off)
        malformed("file range exceeds input");
}
uint8_t Bytes::u8(uint64_t off) const {
    check(off, 1);
    return data[off];
}
uint16_t Bytes::u16(uint64_t off) const {
    check(off, 2);
    return uint16_t(data[off]) | (uint16_t(data[off + 1]) << 8);
}
uint32_t Bytes::u32(uint64_t off) const {
    check(off, 4);
    uint32_t v = 0;
    for (int i = 3; i >= 0; --i)
        v = (v << 8) | data[off + i];
    return v;
}
uint64_t Bytes::u64(uint64_t off) const {
    check(off, 8);
    return u32(off) | (uint64_t(u32(off + 4)) << 32);
}
uint32_t Bytes::be32(uint64_t off) const {
    check(off, 4);
    uint32_t v = 0;
    for (int i = 0; i < 4; ++i)
        v = (v << 8) | data[off + i];
    return v;
}
uint64_t Bytes::be64(uint64_t off) const {
    check(off, 8);
    return (uint64_t(be32(off)) << 32) | be32(off + 4);
}
std::string_view Bytes::str_view(uint64_t off, uint64_t end) const {
    if (end < off)
        malformed("invalid string range");
    check(off, end - off);
    if (off == end)
        malformed("unterminated string");
    const auto *start = reinterpret_cast<const char *>(data.data() + off);
    const auto *terminator = static_cast<const char *>(std::memchr(start, 0, end - off));
    if (!terminator)
        malformed("unterminated string");
    return {start, static_cast<size_t>(terminator - start)};
}
std::string Bytes::str(uint64_t off, uint64_t end) const {
    return std::string(str_view(off, end));
}
std::string Bytes::name(uint64_t off) const {
    check(off, 16);
    size_t n = 0;
    while (n < 16 && data[off + n])
        ++n;
    return std::string(reinterpret_cast<const char *>(data.data() + off), n);
}
Bytes Bytes::sub(uint64_t off, uint64_t n) const {
    check(off, n);
    return {data.subspan(off, n)};
}
Bytes MachO::range_bytes(Range range) const {
    const uint64_t file_offset = slice_offset + range.offset;
    if (file_offset < storage_offset)
        malformed("Mach-O range precedes retained file data");
    return Bytes{storage}.sub(file_offset - storage_offset, range.size);
}

void MachO::retain_fixup_bytes() {
    // After mapping a dependency and reading its exports, only its dyld streams
    // are needed to fix up the completed dependency graph.
    uint64_t first = slice_size, end = 0;
    for (Range range : {rebase, bind, lazy_bind, weak_bind, chained}) {
        if (range.size) {
            first = std::min<uint64_t>(first, range.offset);
            end = std::max(end, uint64_t(range.offset) + range.size);
        }
    }
    if (!end) {
        std::vector<uint8_t>().swap(storage);
        return;
    }
    const auto retained = bytes().sub(first, end - first).data;
    if (retained.size() != storage.size()) {
        std::vector<uint8_t>(retained.begin(), retained.end()).swap(storage);
        storage_offset = slice_offset + first;
    }
}

std::string MachO::architecture(uint32_t c) {
    if (c == cpu_x86_64)
        return "x86_64";
    if (c == cpu_arm64)
        return "arm64";
    if (c == 7)
        return "i386";
    if (c == 12)
        return "arm";
    return "unknown:" + std::to_string(c);
}
MachO::MachO(const fs::path &file, uint32_t requested_cpu) : path(file) {
    std::ifstream in(file, std::ios::binary | std::ios::ate);
    if (!in)
        throw Error("file_open", "cannot read " + file.string(), "input");
    auto length = in.tellg();
    if (length < 0 || uint64_t(length) > 2ull * 1024 * 1024 * 1024)
        malformed("invalid or excessive file size");
    const uint64_t file_size = uint64_t(length);
    // Inspect only the universal header/table before choosing a slice. Reading
    // the entire file first also copies and faults every unused architecture.
    storage.resize(size_t(std::min<uint64_t>(file_size, 8)));
    in.seekg(0);
    if (!in.read(reinterpret_cast<char *>(storage.data()), storage.size()))
        malformed("short file read");
    Bytes whole{storage};
    slice_size = file_size;
    auto magic = whole.be32(0);
    const bool universal = magic == 0xcafebabe || magic == 0xcafebabf;
    const size_t prefix_size = storage.size();
    if (universal) {
        uint32_t count = whole.be32(4);
        uint64_t stride = magic == 0xcafebabf ? 32 : 20;
        const uint64_t table_size = uint64_t(count) * stride;
        if (file_size < 8 || table_size > file_size - 8)
            malformed("file range exceeds input");
        storage.resize(size_t(8 + table_size));
        if (!in.read(reinterpret_cast<char *>(storage.data() + 8), table_size))
            malformed("short file read");
        whole = Bytes{storage};
        int best = -1;
        for (uint32_t i = 0; i < count; ++i) {
            uint64_t p = 8 + i * stride;
            uint32_t c = whole.be32(p);
            uint32_t variant = whole.be32(p + 4) & 0xffffff;
            auto off = stride == 32 ? whole.be64(p + 8) : whole.be32(p + 8);
            auto size = stride == 32 ? whole.be64(p + 16) : whole.be32(p + 12);
            if (off > file_size || size > file_size - off)
                malformed("file range exceeds input");
            architectures.push_back(c);
            if (requested_cpu && c != requested_cpu)
                continue;
            int rank = 0;
            if (c == cpu_x86_64)
                rank = variant == 3 ? 4 : 1;
            if (c == cpu_arm64)
                rank = variant <= 1 ? 3 : 2;
            if (rank > best) {
                slice_offset = off;
                slice_size = size;
                selected_cpu = c;
                best = rank;
            }
        }
        if (!count)
            malformed("empty universal binary");
        if (best < 0)
            throw Error("architecture", architecture(requested_cpu) + " slice unavailable: " + file.string());
        storage_offset = slice_offset;
    }
    storage.resize(size_t(slice_size));
    const size_t retained_prefix = universal ? 0 : prefix_size;
    if (universal) in.seekg(std::streamoff(storage_offset));
    if (!in.read(reinterpret_cast<char *>(storage.data() + retained_prefix), storage.size() - retained_prefix))
        malformed("short file read");
    auto b = bytes();
    if (b.u32(0) != 0xfeedfacf)
        throw Error("macho_format", "only little-endian 64-bit Mach-O slices are supported",
                    "unsupported");
    b.check(0, 32);
    cpu = b.u32(4);
    if (!universal) selected_cpu = cpu;
    subtype = b.u32(8);
    if (requested_cpu && requested_cpu != cpu)
        throw Error("architecture", "expected " + architecture(requested_cpu) + ", found " +
                                        architecture(cpu) + ": " + file.string());
    filetype = b.u32(12);
    flags = b.u32(24);
    if (architectures.empty())
        architectures.push_back(cpu);
    uint32_t count = b.u32(16), cmdsize = b.u32(20);
    b.check(32, cmdsize);
    uint64_t end = 32ull + cmdsize, off = 32;
    if (count > cmdsize / 8)
        malformed("load command count exceeds command area");
    uint32_t symoff = 0, nsyms = 0, stroff = 0, strsize = 0;
    auto range = [&](uint64_t p) {
        Range r{b.u32(p), b.u32(p + 4)};
        b.check(r.offset, r.size);
        return r;
    };
    for (uint32_t i = 0; i < count; ++i) {
        if (off + 8 > end)
            malformed("truncated load command");
        auto cmd = b.u32(off), size = b.u32(off + 4);
        if (size < 8 || size % 8 || size > end - off)
            malformed("invalid load command size");
        auto c = b.sub(off, size);
        commands.push_back({cmd, size, off});
        auto cstring = [&](uint64_t field, uint32_t minimum) {
            auto p = c.u32(field);
            if (p < minimum)
                malformed("load command string overlaps header");
            return c.str(p, size);
        };
        switch (cmd) {
        case 0x19: {
            c.check(0, 72);
            Segment s{c.name(8), c.u64(24), c.u64(32), c.u64(40),
                      c.u64(48), c.u32(56), c.u32(60), {}};
            if (s.size > std::numeric_limits<uint64_t>::max() - s.address)
                malformed("segment address overflow");
            if (s.file_size > s.size || (s.prot & ~7u) || (s.maxprot & ~7u) ||
                (s.prot & ~s.maxprot))
                malformed("invalid segment layout/protection");
            b.check(s.offset, s.file_size);
            auto n = c.u32(64);
            c.check(72, uint64_t(n) * 80);
            for (uint32_t j = 0; j < n; ++j) {
                uint64_t p = 72 + uint64_t(j) * 80;
                Section sec{c.name(p + 16), c.name(p),     c.u64(p + 32),
                            c.u64(p + 40),  c.u32(p + 48), c.u32(p + 52),
                            c.u32(p + 64),  c.u32(p + 68), c.u32(p + 72)};
                if (sec.address < s.address || sec.address - s.address > s.size ||
                    sec.size > s.size - (sec.address - s.address) || sec.align > 31)
                    malformed("section exceeds segment");
                auto type = sec.flags & 255;
                if (type != 1 && type != 12 && type != 18)
                    b.check(sec.offset, sec.size);
                s.sections.push_back(sec);
            }
            segments.push_back(std::move(s));
            break;
        }
        case 0xc:
        case 0x80000018:
        case 0x8000001f:
        case 0x80000023:
            c.check(0, 24);
            dependencies.push_back(
                {cstring(8, 24), cmd == 0x80000018, cmd == 0x8000001f, cmd == 0x80000023});
            break;
        case 0xd:
            c.check(0, 24);
            install_name = cstring(8, 24);
            break;
        case 0x8000001c:
            c.check(0, 12);
            rpaths.push_back(cstring(8, 12));
            break;
        case 5: { // LC_UNIXTHREAD: a list of (flavor, 32-bit word count, state).
            if (entry || unixthread)
                malformed("multiple executable entry commands");
            auto &initial = unixthread.emplace();
            c.check(8, 8);
            for (uint64_t pos = 8; pos < size;) {
                auto flavor = c.u32(pos), words = c.u32(pos + 4);
                uint64_t length = uint64_t(words) * 4;
                pos += 8;
                c.check(pos, length);
                if ((cpu == cpu_x86_64 && flavor == 4) || (cpu == cpu_arm64 && flavor == 6)) {
                    const unsigned registers = cpu == cpu_arm64 ? 34 : 21;
                    const unsigned pc = cpu == cpu_arm64 ? 32 : 16;
                    if (words != registers * 2 || initial.pc)
                        malformed("invalid 64-bit thread state entry");
                    for (unsigned reg = 0; reg < registers; ++reg) {
                        uint64_t value = c.u64(pos + reg * 8);
                        if (reg == pc)
                            initial.pc = value;
                        else if (value)
                            initial.default_state = false;
                    }
                } else {
                    initial.default_state = false;
                }
                pos += length;
            }
            break;
        }
        case 0x80000028:
            if (entry || unixthread)
                malformed("multiple executable entry commands");
            c.check(0, 24);
            entry = c.u64(8);
            break;
        case 0xb:
            c.check(0, 80);
            legacy_relocations = c.u32(68) != 0 || c.u32(76) != 0;
            b.check(c.u32(64), uint64_t(c.u32(68)) * 8);
            b.check(c.u32(72), uint64_t(c.u32(76)) * 8);
            break;
        case 0x2:
            c.check(0, 24);
            symoff = c.u32(8);
            nsyms = c.u32(12);
            stroff = c.u32(16);
            strsize = c.u32(20);
            break;
        case 0x22:
        case 0x80000022:
            c.check(0, 48);
            rebase = range(off + 8);
            bind = range(off + 16);
            weak_bind = range(off + 24);
            lazy_bind = range(off + 32);
            exports = range(off + 40);
            break;
        case 0x80000033:
            c.check(0, 16);
            exports = range(off + 8);
            break;
        case 0x80000034:
            c.check(0, 16);
            chained = range(off + 8);
            break;
        case 0x24:
            c.check(0, 16);
            platform = 1;
            minimum_os = c.u32(8);
            sdk = c.u32(12);
            break;
        case 0x32:
            c.check(0, 24);
            platform = c.u32(8);
            minimum_os = c.u32(12);
            sdk = c.u32(16);
            c.check(24, uint64_t(c.u32(20)) * 8);
            break;
        case 0x21:
        case 0x2c:
            c.check(0, 20);
            encrypted = c.u32(16) != 0;
            break;
        default:
            break;
        }
        off += size;
    }
    if (off != end)
        malformed("load commands do not fill declared area");
    b.check(symoff, uint64_t(nsyms) * 16);
    b.check(stroff, strsize);
    for (uint32_t i = 0; i < nsyms; ++i) {
        uint64_t p = symoff + uint64_t(i) * 16;
        auto index = b.u32(p);
        if (index >= strsize)
            malformed("symbol string index out of bounds");
        symbols.push_back({b.str(uint64_t(stroff) + index, uint64_t(stroff) + strsize), b.u8(p + 4),
                           b.u8(p + 5), b.u16(p + 6), b.u64(p + 8)});
    }
}
std::string MachO::inspect() const {
    std::ostringstream o;
    o << "{\"path\":" << json(path.string()) << ",\"architecture\":" << json(architecture(cpu))
      << ",\"architectures\":[";
    for (size_t i = 0; i < architectures.size(); ++i) {
        if (i)
            o << ',';
        o << json(architecture(architectures[i]));
    }
    o << "],\"filetype\":" << filetype << ",\"slice_offset\":" << slice_offset
      << ",\"platform\":" << platform << ",\"minimum_os\":" << json(version(minimum_os))
      << ",\"sdk\":" << json(version(sdk)) << ",\"entry_offset\":";
    if (entry)
        o << *entry;
    else
        o << "null";
    if (unixthread) {
        o << ",\"unixthread_pc\":";
        if (unixthread->pc) o << *unixthread->pc;
        else o << "null";
    }
    o << ",\"install_name\":" << json(install_name)
      << ",\"encrypted\":" << (encrypted ? "true" : "false") << ",\"fixups\":{\"dyld_info\":"
      << ((rebase.size || bind.size || lazy_bind.size) ? "true" : "false")
      << ",\"chained\":" << (chained.size ? "true" : "false")
      << ",\"export_trie\":" << (exports.size ? "true" : "false") << "},\"dependencies\":[";
    for (size_t i = 0; i < dependencies.size(); ++i) {
        if (i)
            o << ',';
        auto &d = dependencies[i];
        o << "{\"name\":" << json(d.name) << ",\"weak\":" << (d.weak ? "true" : "false")
          << ",\"reexport\":" << (d.reexport ? "true" : "false") << '}';
    }
    o << "],\"rpaths\":[";
    for (size_t i = 0; i < rpaths.size(); ++i) {
        if (i)
            o << ',';
        o << json(rpaths[i]);
    }
    o << "],\"load_commands\":[";
    for (size_t i = 0; i < commands.size(); ++i) {
        if (i)
            o << ',';
        auto &c = commands[i];
        o << "{\"command\":" << c.type << ",\"size\":" << c.size << ",\"offset\":" << c.offset
          << '}';
    }
    o << "],\"segments\":[";
    for (size_t i = 0; i < segments.size(); ++i) {
        if (i)
            o << ',';
        auto &s = segments[i];
        o << "{\"name\":" << json(s.name) << ",\"address\":" << s.address << ",\"size\":" << s.size
          << ",\"protection\":" << s.prot << '}';
    }
    o << "],\"imports\":[";
    bool first = true;
    for (auto &s : symbols)
        if (!(s.type & 0xe0) && (s.type & 0x0e) == 0 && (s.type & 1)) {
            if (!first)
                o << ',';
            first = false;
            o << "{\"name\":" << json(s.name) << ",\"ordinal\":" << (s.desc >> 8)
              << ",\"weak\":" << ((s.desc & 0x40) ? "true" : "false") << '}';
        }
    o << "]}";
    return o.str();
}
} // namespace mine
