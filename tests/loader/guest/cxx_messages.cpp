// SPDX-License-Identifier: MIT
#include <iostream>
#include <locale>
#include <string>
extern "C" int main(int argc, char **argv) {
    if (argc != 2)
        return 1;
    std::locale utf8("C.UTF-8");
    const auto &messages = std::use_facet<std::messages<char>>(utf8);
    auto catalog = messages.open(argv[1], utf8);
    if (catalog < 0 || messages.get(catalog, 1, 1, "missing") != "hello" ||
        messages.get(catalog, 1, 7, "missing") != "中文" ||
        messages.get(catalog, 2, 1, "missing") != "missing")
        return 2;
    messages.close(catalog);
    const auto &wide = std::use_facet<std::messages<wchar_t>>(utf8);
    catalog = wide.open(argv[1], utf8);
    if (catalog < 0 || wide.get(catalog, 1, 7, L"missing") != L"中文")
        return 3;
    wide.close(catalog);
    std::cout << "libcxx:messages darwin-catalog unicode fallback\n";
    return 0;
}
