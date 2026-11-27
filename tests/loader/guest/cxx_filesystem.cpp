// SPDX-License-Identifier: MIT
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <locale>
#include <set>
#include <string>
#include <system_error>

namespace fs = std::filesystem;
extern "C" int main(int argc, char **argv) {
    if (argc != 2)
        return 1;
    fs::path root(argv[1]);
    if (!fs::create_directories(root / "nested") || fs::create_directories(root / "nested"))
        return 2;
    const std::string content = "first line\n中文\n";
    {
        std::ofstream output(root / "data", std::ios::binary);
        output.exceptions(std::ios::badbit | std::ios::failbit);
        output << content;
    }
    if (fs::file_size(root / "data") != content.size())
        return 3;
    {
        std::ifstream input(root / "data", std::ios::binary);
        std::string line;
        std::getline(input, line);
        if (line != "first line" || input.tellg() != std::streampos(11))
            return 4;
        input.seekg(-7, std::ios::end);
        std::getline(input, line);
        if (line != "中文")
            return 5;
        input.get();
        if (!input.eof())
            return 6;
    }
    std::locale utf8("C.UTF-8");
    {
        std::wofstream output;
        output.imbue(utf8);
        output.open(root / "wide");
        output.exceptions(std::ios::badbit | std::ios::failbit);
        output << L"你好🙂\n";
    }
    {
        std::wifstream input;
        input.imbue(utf8);
        input.open(root / "wide");
        std::wstring line;
        std::getline(input, line);
        if (line != L"你好🙂")
            return 7;
    }
    if (!fs::copy_file(root / "data", root / "nested/copied"))
        return 8;
    fs::create_hard_link(root / "data", root / "hard");
    fs::create_symlink("data", root / "symbolic");
    if (fs::hard_link_count(root / "data") != 2 || !fs::equivalent(root / "hard", root / "data") ||
        !fs::is_symlink(root / "symbolic") || fs::read_symlink(root / "symbolic") != "data" ||
        fs::canonical(root / "symbolic") != fs::canonical(root / "data"))
        return 9;
    auto timestamp = fs::last_write_time(root / "data") - std::chrono::seconds(17);
    fs::last_write_time(root / "data", timestamp);
    if (fs::last_write_time(root / "data") != timestamp)
        return 10;
    fs::rename(root / "nested/copied", root / "nested/renamed");
    fs::resize_file(root / "nested/renamed", 4);
    std::set<std::string> entries;
    for (const auto &entry : fs::recursive_directory_iterator(root))
        entries.insert(entry.path().lexically_relative(root).string());
    if (entries !=
        std::set<std::string>{"nested", "nested/renamed", "data", "wide", "hard", "symbolic"})
        return 11;
    std::error_code error;
    if (fs::file_size(root / "missing", error) != static_cast<uintmax_t>(-1) ||
        error != std::errc::no_such_file_or_directory)
        return 12;
    try {
        (void)fs::file_size(root / "missing");
        return 13;
    } catch (const fs::filesystem_error &exception) {
        if (exception.path1() != root / "missing" || exception.code() != error)
            return 14;
    }
    if (fs::space(root).capacity == 0 || fs::remove_all(root) != 7)
        return 15;
    std::cout << "libcxx:fstream unicode filesystem links iteration timestamps errors\n";
    return 0;
}
