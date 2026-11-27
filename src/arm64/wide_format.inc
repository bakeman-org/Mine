// SPDX-License-Identifier: MIT
enum class WideArg {
    Unused, Word, NarrowString, WideString, LongDouble,
    CountByte, CountShort, CountInt, CountLong
};

// Determine which Apple varargs words contain strings, write destinations or
// a Darwin long double, whose representation differs from the native x86 ABI.
bool wideFormatArguments(std::wstring_view format, std::vector<WideArg> &arguments) {
    size_t position = 0, next = 0;
    bool numbered = false, sequential = false;
    const auto digit = [](wchar_t c) { return c >= L'0' && c <= L'9'; };
    const auto argumentIndex = [&] {
        size_t end = position, number = 0;
        while (end < format.size() && digit(format[end])) {
            const auto unit = size_t(format[end] - L'0');
            number = number <= (SIZE_MAX - unit) / 10 ? number * 10 + unit : SIZE_MAX;
            ++end;
        }
        if (end == position || end == format.size() || format[end] != L'$') return size_t(0);
        position = end + 1;
        return number ? number : SIZE_MAX;
    };
    const auto add = [&](size_t index, WideArg argument) {
        if (index) numbered = true;
        else { sequential = true; index = ++next; }
        if ((numbered && sequential) || index > format.size()) return false;
        if (arguments.size() < index) arguments.resize(index, WideArg::Unused);
        auto &entry = arguments[index - 1];
        if (entry != WideArg::Unused && entry != argument) return false;
        entry = argument;
        return true;
    };
    const auto width = [&] {
        if (position < format.size() && format[position] == L'*') {
            ++position;
            return add(argumentIndex(), WideArg::Word);
        }
        while (position < format.size() && digit(format[position])) ++position;
        return true;
    };
    while (position < format.size()) {
        if (format[position++] != L'%') continue;
        if (position < format.size() && format[position] == L'%') { ++position; continue; }
        const auto index = argumentIndex();
        constexpr std::wstring_view flags = L"-+ #0'";
        while (position < format.size() && flags.find(format[position]) != flags.npos) ++position;
        if (!width()) return false;
        if (position < format.size() && format[position] == L'.') {
            ++position;
            if (!width()) return false;
        }
        if (position == format.size()) return false;
        const auto start = position;
        constexpr std::wstring_view modifiers = L"hljztLq";
        if (modifiers.find(format[position]) != modifiers.npos) {
            const auto letter = format[position++];
            if ((letter == L'h' || letter == L'l') &&
                position < format.size() && format[position] == letter) ++position;
        }
        if (position == format.size()) return false;
        const auto length = format.substr(start, position - start);
        const auto conversion = format[position++];
        WideArg argument;
        constexpr std::wstring_view floating = L"aAeEfFgG";
        constexpr std::wstring_view integers = L"diouxX";
        if (floating.find(conversion) != floating.npos) {
            if (!length.empty() && length != L"l" && length != L"L") return false;
            argument = length == L"L" ? WideArg::LongDouble : WideArg::Word;
        } else if (integers.find(conversion) != integers.npos) {
            if (length == L"L") return false;
            argument = WideArg::Word;
        } else if (conversion == L's' || conversion == L'S') {
            if (!length.empty() && length != L"l") return false;
            argument = conversion == L'S' || length == L"l" ? WideArg::WideString : WideArg::NarrowString;
        } else if (conversion == L'c' || conversion == L'C' || conversion == L'p') {
            if (!length.empty() && (length != L"l" || conversion == L'p')) return false;
            argument = WideArg::Word;
        } else if (conversion == L'n') {
            if (length == L"L") return false;
            if (length.empty()) argument = WideArg::CountInt;
            else if (length == L"h") argument = WideArg::CountShort;
            else if (length == L"hh") argument = WideArg::CountByte;
            else argument = WideArg::CountLong;
        } else {
            return false;
        }
        if (!add(index, argument)) return false;
    }
    return std::ranges::find(arguments, WideArg::Unused) == arguments.end();
}

void translatedWideFormat(Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        const auto format = wideString(cpu, s.x[2]);
        std::vector<WideArg> arguments;
        if (!wideFormatArguments(format, arguments)) {
            setError(cpu, EINVAL);
            s.x[0] = UINT64_MAX;
            return;
        }
        const auto capacity = s.x[1];
        if (capacity > PTRDIFF_MAX / sizeof(wchar_t)) {
            setError(cpu, EOVERFLOW);
            s.x[0] = UINT64_MAX;
            return;
        }
        auto *output = capacity ? static_cast<wchar_t *>(cpu.writable(s.x[0], capacity * sizeof(wchar_t))) : nullptr;
        struct alignas(16) WidePair { uint64_t words[2]; };
        std::vector<WidePair> native(arguments.size());
        auto *overflow = reinterpret_cast<char *>(native.data());
        size_t offset = 0;
        if (!arguments.empty()) cpu.readable(s.x[3], arguments.size() * sizeof(uint64_t));
        for (size_t index = 0; index < arguments.size(); ++index) {
            const auto argument = arguments[index];
            uint64_t value;
            cpu.read(s.x[3] + index * sizeof(value), &value, sizeof(value));
            switch (argument) {
            case WideArg::NarrowString:
                if (value) cpu.cString(value);
                break;
            case WideArg::WideString:
                if (value) wideString(cpu, value);
                break;
            case WideArg::CountByte: cpu.writable(value, 1); break;
            case WideArg::CountShort: cpu.writable(value, 2); break;
            case WideArg::CountInt: cpu.writable(value, 4); break;
            case WideArg::CountLong: cpu.writable(value, 8); break;
            default: break;
            }
            if (argument == WideArg::LongDouble) {
                static_assert(alignof(long double) == 16 && sizeof(long double) == 16);
                const long double widened = std::bit_cast<double>(value);
                offset = (offset + 15) & ~size_t{15};
                std::memcpy(overflow + offset, &widened, sizeof(widened));
                offset += sizeof(widened);
            } else {
                std::memcpy(overflow + offset, &value, sizeof(value));
                offset += sizeof(value);
            }
        }
        using Print = int (*)(wchar_t *, size_t, const wchar_t *, unsigned, unsigned, void *, void *, void *);
        static const auto print = reinterpret_cast<Print>(format_symbol("_mine_host_vswprintf"));
        s.x[0] = withDarwinErrno(cpu, [&] {
            // All SysV GP and FP registers are exhausted, so glibc consumes
            // the aligned overflow area built above.
            return print(output, capacity, format.data(), 48, 304, overflow, nullptr,
                         reinterpret_cast<void *>(s.x[4]));
        });
    });
}
