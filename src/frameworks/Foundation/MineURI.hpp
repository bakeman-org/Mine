/* SPDX-License-Identifier: MIT */
#pragma once
#include <algorithm>
#include <optional>
#include <string>
#include <string_view>
namespace mine::uri {
using Part = std::optional<std::string>;
using View = std::string_view;
inline bool alpha(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}
inline bool digit(char c) {
    return c >= '0' && c <= '9';
}
inline bool hex(char c) {
    return digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}
inline bool validScheme(View s) {
    return !s.empty() && alpha(s[0]) && std::all_of(s.begin() + 1, s.end(), [](char c) {
        return alpha(c) || digit(c) || c == '+' || c == '-' || c == '.';
    });
}
inline constexpr View userExtra = "!$&'()*+,;=", passwordExtra = "!$&'()*+,;=:",
                      hostExtra = "!$&'()*+,;=[]:", pathExtra = "!$&'()*+,;=:@/",
                      queryExtra = "!$&'()*+,;=:@/?", itemExtra = "!$'()*+,;:@/?";
inline bool allowed(char c, View extra) {
    return alpha(c) || digit(c) || View("-._~").find(c) != View::npos ||
           extra.find(c) != View::npos;
}
inline bool isEncoded(View s, View extra) {
    for (size_t i = 0; i < s.size(); ++i) {
        if (allowed(s[i], extra))
            continue;
        if (s[i] != '%' || i + 2 >= s.size() || !hex(s[i + 1]) || !hex(s[i + 2]))
            return false;
        i += 2;
    }
    return true;
}
inline std::string encode(View raw, View extra) {
    constexpr char digits[] = "0123456789ABCDEF";
    std::string out;
    for (unsigned char c : raw) {
        if (allowed(c, extra))
            out += c;
        else {
            out += '%';
            out += digits[c >> 4];
            out += digits[c & 15];
        }
    }
    return out;
}
struct URI {
    Part scheme, user, password, host, port, query, fragment;
    std::string path;
    bool authority() const {
        return host || user || password || port;
    }
    Part string() const {
        if ((authority() && !path.empty() && path.front() != '/') ||
            (!authority() && path.starts_with("//")))
            return {};
        if (!authority() && !scheme && path.substr(0, path.find('/')).find(':') != View::npos)
            return {};
        std::string out;
        if (scheme)
            out += *scheme + ":";
        if (authority()) {
            out += "//";
            if (user || password) {
                out += user.value_or("");
                if (password)
                    out += ":" + *password;
                out += '@';
            }
            out += host.value_or("");
            if (port)
                out += ":" + *port;
        }
        out += path;
        if (query)
            out += "?" + *query;
        if (fragment)
            out += "#" + *fragment;
        return out;
    }
};
inline Part cut(View &text, char sep) {
    size_t i = text.find(sep);
    if (i == View::npos)
        return {};
    std::string result(text.substr(i + 1));
    text = text.substr(0, i);
    return result;
}
inline std::optional<URI> parse(View input) {
    URI u;
    u.fragment = cut(input, '#');
    u.query = cut(input, '?');
    size_t mark = input.find_first_of(":/");
    if (mark != View::npos && input[mark] == ':') {
        View s = input.substr(0, mark);
        if (!validScheme(s))
            return {};
        u.scheme = s;
        input.remove_prefix(mark + 1);
    }
    if (input.starts_with("//")) {
        input.remove_prefix(2);
        size_t slash = input.find('/');
        View auth = input.substr(0, slash);
        input = slash == View::npos ? View{} : input.substr(slash);
        size_t at = auth.rfind('@');
        if (at != View::npos) {
            View cred = auth.substr(0, at);
            u.password = cut(cred, ':');
            u.user = cred;
            auth.remove_prefix(at + 1);
        }
        if (auth.starts_with("[")) {
            size_t end = auth.find(']');
            if (end == View::npos)
                return {};
            u.host = auth.substr(0, end + 1);
            auth.remove_prefix(end + 1);
            if (!auth.empty()) {
                if (auth.front() != ':')
                    return {};
                u.port = auth.substr(1);
            }
        } else {
            u.port = cut(auth, ':');
            if (auth.find_first_of("[]") != View::npos)
                return {};
            u.host = auth;
        }
        if (u.port && !std::all_of(u.port->begin(), u.port->end(), digit))
            return {};
    }
    u.path = input;
    if (!isEncoded(u.path, pathExtra) || !isEncoded(u.query.value_or(""), queryExtra) ||
        !isEncoded(u.fragment.value_or(""), queryExtra) ||
        !isEncoded(u.user.value_or(""), userExtra) ||
        !isEncoded(u.password.value_or(""), passwordExtra) ||
        !isEncoded(u.host.value_or(""), hostExtra))
        return {};
    return u;
}
// RFC 3986 section 5.2.4. Move entire segments so two adjacent slashes survive.
inline std::string removeDots(View input) {
    std::string output;
    auto pop = [&] {
        auto p = output.rfind('/');
        output.resize(p == std::string::npos ? 0 : p);
    };
    while (!input.empty()) {
        if (input.starts_with("../"))
            input.remove_prefix(3);
        else if (input.starts_with("./"))
            input.remove_prefix(2);
        else if (input.starts_with("/./"))
            input.remove_prefix(2);
        else if (input == "/.") {
            output += '/';
            break;
        } else if (input.starts_with("/../")) {
            input.remove_prefix(3);
            pop();
        } else if (input == "/..") {
            pop();
            output += '/';
            break;
        } else if (input == "." || input == "..")
            break;
        else {
            size_t end = input.find('/', input[0] == '/' ? 1 : 0);
            if (end == View::npos)
                end = input.size();
            output.append(input.substr(0, end));
            input.remove_prefix(end);
        }
    }
    return output;
}
inline URI resolve(const URI &r, const URI &base) {
    if (r.scheme) {
        URI out = r;
        out.path = removeDots(r.path);
        return out;
    }
    if (r.authority()) {
        URI out = r;
        out.scheme = base.scheme;
        out.path = removeDots(r.path);
        return out;
    }
    URI out = base;
    out.fragment = r.fragment;
    if (r.path.empty()) {
        if (r.query)
            out.query = r.query;
        return out;
    }
    out.query = r.query;
    if (r.path.front() == '/')
        out.path = removeDots(r.path);
    else {
        size_t slash = base.path.rfind('/');
        std::string prefix =
            slash == View::npos ? (base.authority() ? "/" : "") : base.path.substr(0, slash + 1);
        out.path = removeDots(prefix + r.path);
    }
    return out;
}
} // namespace mine::uri
