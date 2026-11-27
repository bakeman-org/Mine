// SPDX-License-Identifier: MIT
#include <algorithm>
#include <any>
#include <charconv>
#include <chrono>
#include <format>
#include <iomanip>
#include <iostream>
#include <limits>
#include <locale>
#include <map>
#include <memory_resource>
#include <optional>
#include <random>
#include <regex>
#include <sstream>
#include <string>
#include <system_error>
#include <variant>
#include <vector>

extern "C" int main() {
    static_assert(sizeof(std::string) == 24);
    std::vector<std::string> words{"pear", "apple", std::string(80, 'z'), "apple"};
    std::sort(words.begin(), words.end());
    std::map<std::string, int> counts;
    for (const auto &word : words)
        ++counts[word];
    if (counts["apple"] != 2 || words.back().size() != 80)
        return 1;
    std::string copied = words.back();
    copied.replace(2, 3, "hello");
    if (copied.substr(2, 5) != "hello" || words.back()[2] != 'z')
        return 2;
    std::any value = copied;
    if (std::any_cast<std::string>(value) != copied)
        return 3;
    try {
        (void)std::any_cast<int>(value);
        return 4;
    } catch (const std::bad_any_cast &) {
    }
    std::optional<int> absent;
    try {
        (void)absent.value();
        return 5;
    } catch (const std::bad_optional_access &) {
    }
    std::variant<int, std::string> choice = std::string("variant");
    if (std::get<std::string>(choice) != "variant")
        return 6;
    try {
        (void)words.at(99);
        return 7;
    } catch (const std::out_of_range &error) {
        if (!*error.what())
            return 8;
    }

    alignas(std::max_align_t) std::byte storage[256];
    std::pmr::monotonic_buffer_resource memory(storage, sizeof storage);
    std::pmr::vector<int> numbers(&memory);
    for (int i = 0; i < 128; ++i)
        numbers.push_back(i);
    if (numbers.back() != 127)
        return 9;
    for (double input : {0.0, -1.25, 1.0e100, std::numeric_limits<double>::denorm_min()}) {
        char buffer[64];
        auto encoded = std::to_chars(buffer, buffer + sizeof buffer, input);
        if (encoded.ec != std::errc{})
            return 10;
        double decoded = 42;
        auto parsed = std::from_chars(buffer, encoded.ptr, decoded);
        if (parsed.ec != std::errc{} || parsed.ptr != encoded.ptr || decoded != input)
            return 11;
    }
    if (std::format("{}:{:04x}:{:.2f}", "value", 42, 1.25) != "value:002a:1.25")
        return 12;
    std::smatch match;
    std::string subject = "Item-123";
    if (!std::regex_match(subject, match, std::regex("([a-z]+)-([0-9]+)", std::regex::icase)) ||
        match[1] != "Item" || match[2] != "123")
        return 13;
    if (std::regex_replace(subject, std::regex("[0-9]+"), "N") != "Item-N")
        return 14;

    std::locale utf8("C.UTF-8");
    if (!std::use_facet<std::ctype<wchar_t>>(utf8).is(std::ctype_base::alpha, L'中'))
        return 15;
    std::stringstream stream;
    stream.imbue(utf8);
    stream << std::hex << 255 << ' ' << std::fixed << std::setprecision(2) << 1.25;
    int integer = 0;
    double floating = 0;
    stream >> std::hex >> integer >> floating;
    if (integer != 255 || floating != 1.25)
        return 16;
    std::wstringstream wide;
    wide.imbue(utf8);
    wide << L"中文 " << 42;
    std::wstring word;
    wide >> word >> integer;
    if (word != L"中文" || integer != 42)
        return 17;
    if (std::system_category().message(EACCES) != "Permission denied" ||
        std::error_code(ENOENT, std::generic_category()) != std::errc::no_such_file_or_directory)
        return 18;
    std::random_device entropy;
    volatile auto random = entropy();
    (void)random;
    auto before = std::chrono::steady_clock::now();
    auto after = std::chrono::steady_clock::now();
    if (std::chrono::system_clock::now().time_since_epoch().count() <= 0 || after < before)
        return 19;
    std::cout << "libcxx:containers exceptions charconv format regex locale random chrono\n";
    return 0;
}
