// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/office_abi.h"
#include "../../sdk/include/mine/render_protocol.h"
#include <archive.h>
#include <archive_entry.h>
#include <libxml/parser.h>
#include <libxml/tree.h>
#include <charconv>
#include <clocale>
#include <cstring>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include <sys/mman.h>
#include <sys/resource.h>

namespace {
using namespace std::literals;
using Parts = std::unordered_map<std::string, std::string>;
using XML = std::unique_ptr<xmlDoc, decltype(&xmlFreeDoc)>;
constexpr size_t maxPartBytes = 32 * 1024 * 1024;
constexpr size_t maxEntries = 16384;
constexpr auto typesPart = "[Content_Types].xml"sv;
constexpr auto rootRelations = "_rels/.rels"sv;

struct Namespace {
    const char *standard, *strict;
};
constexpr Namespace types{"http://schemas.openxmlformats.org/package/2006/content-types",
                          "http://purl.oclc.org/ooxml/package/content-types"};
constexpr Namespace package{"http://schemas.openxmlformats.org/package/2006/relationships",
                            "http://purl.oclc.org/ooxml/package/relationships"};
constexpr Namespace rel{"http://schemas.openxmlformats.org/officeDocument/2006/relationships",
                        "http://purl.oclc.org/ooxml/officeDocument/relationships"};
constexpr Namespace word{"http://schemas.openxmlformats.org/wordprocessingml/2006/main",
                         "http://purl.oclc.org/ooxml/wordprocessingml/main"};
constexpr Namespace sheet{"http://schemas.openxmlformats.org/spreadsheetml/2006/main",
                          "http://purl.oclc.org/ooxml/spreadsheetml/main"};
constexpr Namespace slides{"http://schemas.openxmlformats.org/presentationml/2006/main",
                           "http://purl.oclc.org/ooxml/presentationml/main"};
constexpr Namespace drawing{"http://schemas.openxmlformats.org/drawingml/2006/main",
                            "http://purl.oclc.org/ooxml/drawingml/main"};

std::string_view view(const xmlChar *text) {
    return text ? reinterpret_cast<const char *>(text) : "";
}
bool named(const xmlNode *node, std::string_view name, Namespace ns) {
    if (!node || node->type != XML_ELEMENT_NODE || !node->ns || view(node->name) != name) return false;
    auto uri = view(node->ns->href);
    return uri == ns.standard || uri == ns.strict;
}
std::string xmlString(xmlChar *value) {
    std::string result(view(value));
    xmlFree(value);
    return result;
}
std::string property(const xmlNode *node, const char *name) {
    return xmlString(xmlGetNoNsProp(node, BAD_CAST name));
}
std::string relatedId(const xmlNode *node) {
    auto *value = xmlGetNsProp(node, BAD_CAST "id", BAD_CAST rel.standard);
    if (!value) value = xmlGetNsProp(node, BAD_CAST "id", BAD_CAST rel.strict);
    return xmlString(value);
}
const xmlNode *child(const xmlNode *node, std::string_view name, Namespace ns) {
    for (auto *it = node ? node->children : nullptr; it; it = it->next)
        if (named(it, name, ns)) return it;
    return nullptr;
}
XML parsePart(const Parts &parts, const std::string &path) {
    auto it = parts.find(path);
    if (it == parts.end()) return {nullptr, xmlFreeDoc};
    const auto &data = it->second;
    XML tree(xmlReadMemory(data.data(), int(data.size()), nullptr, nullptr,
                           XML_PARSE_NONET | XML_PARSE_NO_XXE | XML_PARSE_NOERROR | XML_PARSE_NOWARNING), xmlFreeDoc);
    if (tree && (tree->intSubset || tree->extSubset)) tree.reset();
    return tree;
}

// Relationships use package-relative URI paths. Resolution never touches the filesystem.
std::string resolve(std::string_view owner, std::string_view name) {
    if (name.empty() || name.starts_with("//") || name.find_first_of("\\:?#") != name.npos) return {};
    std::string result;
    if (name.front() == '/') {
        name.remove_prefix(1);
    } else if (auto slash = owner.rfind('/'); slash != owner.npos) {
        result.assign(owner.substr(0, slash));
    }
    while (!name.empty()) {
        size_t slash = name.find('/');
        auto component = name.substr(0, slash);
        if (component == "..") {
            if (result.empty()) return {};
            size_t parent = result.rfind('/');
            result.resize(parent == result.npos ? 0 : parent);
        } else if (component != "." && !component.empty()) {
            if (!result.empty()) result.push_back('/');
            result.append(component);
        }
        if (slash == name.npos) break;
        name.remove_prefix(slash + 1);
    }
    return result;
}

template<class Select>
std::optional<Parts> loadParts(std::span<const char> input, Select select) {
    std::unique_ptr<archive, decltype(&archive_read_free)> zip(archive_read_new(), archive_read_free);
    if (!zip || archive_read_support_format_zip_seekable(zip.get()) != ARCHIVE_OK ||
        archive_read_open_memory(zip.get(), input.data(), input.size()) != ARCHIVE_OK) return {};
    Parts parts;
    size_t budget = maxPartBytes;
    for (size_t count = 0; count < maxEntries; ++count) {
        archive_entry *entry = nullptr;
        int status = archive_read_next_header(zip.get(), &entry);
        if (status == ARCHIVE_EOF) return parts;
        if (status != ARCHIVE_OK) return {};
        const char *name = archive_entry_pathname_utf8(entry);
        if (!name || archive_entry_filetype(entry) != AE_IFREG) continue;
        std::string path = resolve({}, name);
        if (path.empty() || !select(path)) continue;
        auto size = archive_entry_size(entry);
        if (size < 0 || uint64_t(size) > budget || archive_entry_is_encrypted(entry)) return {};
        std::string data(size_t(size), '\0');
        size_t offset = 0;
        while (offset < data.size()) {
            ssize_t read = archive_read_data(zip.get(), data.data() + offset, data.size() - offset);
            if (read <= 0) return {};
            offset += size_t(read);
        }
        char tail;
        if (archive_read_data(zip.get(), &tail, 1) != 0 ||
            !parts.emplace(std::move(path), std::move(data)).second) return {};
        budget -= size_t(size);
    }
    return {};
}

bool officePartType(std::string_view type, int kind) {
    constexpr auto standard = "application/vnd.openxmlformats-officedocument."sv;
    if (!type.starts_with(standard)) return false;
    type.remove_prefix(standard.size());
    switch (kind) {
        case MINE_OFFICE_WORD:
            return type == "wordprocessingml.document.main+xml" || type == "wordprocessingml.header+xml" ||
                   type == "wordprocessingml.footer+xml";
        case MINE_OFFICE_SHEET:
            return type == "spreadsheetml.sheet.main+xml" || type == "spreadsheetml.worksheet+xml" ||
                   type == "spreadsheetml.sharedStrings+xml";
        case MINE_OFFICE_SLIDES:
            return type == "presentationml.presentation.main+xml" || type == "presentationml.slide+xml";
    }
    return false;
}

std::optional<Parts> loadOffice(std::span<const char> input, int kind) {
    auto controls = loadParts(input, [](auto path) { return path == typesPart; });
    if (!controls) return {};
    auto contentTypes = parsePart(*controls, std::string(typesPart));
    const xmlNode *root = xmlDocGetRootElement(contentTypes.get());
    if (!named(root, "Types", types)) return {};
    std::unordered_map<std::string, bool> overrides;
    std::unordered_set<std::string> extensions;
    for (auto *node = root->children; node; node = node->next) {
        if (named(node, "Override", types)) {
            auto path = resolve({}, property(node, "PartName"));
            if (path.empty() || !overrides.emplace(path, officePartType(property(node, "ContentType"), kind)).second)
                return {};
        } else if (named(node, "Default", types) && officePartType(property(node, "ContentType"), kind)) {
            extensions.insert(property(node, "Extension"));
        }
    }
    return loadParts(input, [&](const std::string &path) {
        if (path.ends_with(".rels")) return true;
        if (auto it = overrides.find(path); it != overrides.end()) return it->second;
        auto dot = path.rfind('.');
        return dot != path.npos && extensions.contains(path.substr(dot + 1));
    });
}

struct Relationship { std::string kind, target; };
using Relationships = std::unordered_map<std::string, Relationship>;
std::optional<Relationships> relationships(const Parts &parts, const std::string &owner) {
    std::string path(rootRelations);
    if (!owner.empty()) {
        size_t slash = owner.rfind('/');
        size_t first = slash == owner.npos ? 0 : slash + 1;
        path = owner.substr(0, first) + "_rels/" + owner.substr(first) + ".rels";
    }
    if (!parts.contains(path)) return owner.empty() ? std::nullopt : std::optional(Relationships{});
    auto tree = parsePart(parts, path);
    const xmlNode *root = xmlDocGetRootElement(tree.get());
    if (!named(root, "Relationships", package)) return {};
    Relationships result;
    for (auto *node = root->children; node; node = node->next) {
        if (!named(node, "Relationship", package) || property(node, "TargetMode") == "External") continue;
        auto type = property(node, "Type");
        size_t slash = type.rfind('/');
        if (slash == type.npos) continue;
        std::string_view prefix(type.data(), slash);
        if (prefix != rel.standard && prefix != rel.strict) continue;
        std::string kind = type.substr(slash + 1);
        if (kind != "officeDocument" && kind != "worksheet" && kind != "sharedStrings" &&
            kind != "slide" && kind != "header" && kind != "footer") continue;
        auto target = resolve(owner, property(node, "Target"));
        auto id = property(node, "Id");
        if (target.empty() || id.empty() ||
            !result.emplace(std::move(id), Relationship{std::move(kind), std::move(target)}).second) return {};
    }
    return result;
}
const Relationship *relationOfKind(const Relationships &relations, std::string_view kind) {
    for (const auto &[id, relation] : relations)
        if (relation.kind == kind) return &relation;
    return nullptr;
}

struct Text {
    size_t limit;
    std::string bytes;
    bool add(std::string_view fragment) {
        if (fragment.size() > limit - bytes.size()) return false;
        bytes.append(fragment);
        return true;
    }
    bool line(std::string_view line) {
        return line.empty() || ((bytes.empty() || add("\n")) && add(line));
    }
};

bool appendRuns(const xmlNode *node, Namespace ns, Text &out) {
    for (; node; node = node->next) {
        if (node->type != XML_ELEMENT_NODE || named(node, "del", word) ||
            named(node, "moveFrom", word) || named(node, "rPh", sheet)) continue;
        if (named(node, "t", ns)) {
            if (!out.add(xmlString(xmlNodeGetContent(node)))) return false;
        } else if (named(node, "tab", ns)) {
            if (!out.add("\t")) return false;
        } else if (named(node, "br", ns) || named(node, "cr", ns)) {
            if (!out.add("\n")) return false;
        } else if (!appendRuns(node->children, ns, out)) {
            return false;
        }
    }
    return true;
}

bool appendParagraphs(const xmlNode *node, Namespace ns, Text &out) {
    for (; node; node = node->next) {
        if (node->type != XML_ELEMENT_NODE || named(node, "del", word) || named(node, "moveFrom", word)) continue;
        if (named(node, "p", ns)) {
            Text paragraph{out.limit - out.bytes.size(), {}};
            if (!appendRuns(node->children, ns, paragraph) || !out.line(paragraph.bytes)) return false;
        } else if (!appendParagraphs(node->children, ns, out)) {
            return false;
        }
    }
    return true;
}

bool appendWordSections(const Parts &parts, const Relationships &relations, const xmlNode *node,
                        std::unordered_set<std::string> &visited, Text &out) {
    for (; node; node = node->next) {
        if (node->type != XML_ELEMENT_NODE) continue;
        bool header = named(node, "headerReference", word);
        bool footer = named(node, "footerReference", word);
        if (header || footer) {
            auto it = relations.find(relatedId(node));
            if (it == relations.end() || it->second.kind != (header ? "header" : "footer")) continue;
            const auto &path = it->second.target;
            if (!visited.insert(path).second) continue;
            auto tree = parsePart(parts, path);
            const xmlNode *root = xmlDocGetRootElement(tree.get());
            if (!named(root, header ? "hdr" : "ftr", word) || !appendParagraphs(root->children, word, out)) return false;
        } else if (!appendWordSections(parts, relations, node->children, visited, out)) {
            return false;
        }
    }
    return true;
}
bool importWord(const Parts &parts, const std::string &path, const xmlNode *root, Text &out) {
    if (!named(root, "document", word)) return false;
    auto *body = child(root, "body", word);
    if (!body || !appendParagraphs(body->children, word, out)) return false;
    auto relations = relationships(parts, path);
    std::unordered_set<std::string> visited;
    return relations && (relations->empty() ||
                         appendWordSections(parts, *relations, body->children, visited, out));
}

bool sharedStrings(const Parts &parts, const Relationships &relations, std::vector<std::string> &strings) {
    auto *source = relationOfKind(relations, "sharedStrings");
    if (!source) return true;
    auto tree = parsePart(parts, source->target);
    const xmlNode *root = xmlDocGetRootElement(tree.get());
    if (!named(root, "sst", sheet)) return false;
    for (auto *node = root->children; node; node = node->next) {
        if (!named(node, "si", sheet)) continue;
        Text entry{maxPartBytes, {}};
        if (!appendRuns(node->children, sheet, entry)) return false;
        strings.push_back(std::move(entry.bytes));
    }
    return true;
}
bool appendCell(const xmlNode *cell, const std::vector<std::string> &strings, Text &row) {
    auto kind = property(cell, "t");
    std::string value;
    std::string_view display;
    if (kind == "inlineStr") {
        auto *inlineString = child(cell, "is", sheet);
        Text entry{row.limit - row.bytes.size(), {}};
        if (inlineString && !appendRuns(inlineString->children, sheet, entry)) return false;
        value = std::move(entry.bytes);
        display = value;
    } else if (auto *entry = child(cell, "v", sheet)) {
        value = xmlString(xmlNodeGetContent(entry));
        display = value;
        if (kind == "s") {
            size_t index = 0;
            const char *end = value.data() + value.size();
            auto result = std::from_chars(value.data(), end, index);
            if (result.ec != std::errc() || result.ptr != end || index >= strings.size()) return false;
            display = strings[index];
        } else if (kind == "b") {
            display = value == "1" ? "TRUE" : "FALSE";
        }
    }
    return display.empty() || ((row.bytes.empty() || row.add("\t")) && row.add(display));
}
bool importSheet(const Parts &parts, const std::string &path, const xmlNode *root, Text &out) {
    if (!named(root, "workbook", sheet)) return false;
    auto relations = relationships(parts, path);
    auto *sheets = child(root, "sheets", sheet);
    std::vector<std::string> strings;
    if (!relations || !sheets || !sharedStrings(parts, *relations, strings)) return false;
    for (auto *entry = sheets->children; entry; entry = entry->next) {
        if (!named(entry, "sheet", sheet)) continue;
        auto relation = relations->find(relatedId(entry));
        if (relation == relations->end() || relation->second.kind != "worksheet") continue;
        auto tree = parsePart(parts, relation->second.target);
        const xmlNode *worksheet = xmlDocGetRootElement(tree.get());
        if (!named(worksheet, "worksheet", sheet) || !out.line(property(entry, "name"))) return false;
        auto *data = child(worksheet, "sheetData", sheet);
        for (auto *line = data ? data->children : nullptr; line; line = line->next) {
            if (!named(line, "row", sheet)) continue;
            Text row{out.limit - out.bytes.size(), {}};
            for (auto *cell = line->children; cell; cell = cell->next) {
                if (named(cell, "c", sheet) && !appendCell(cell, strings, row)) return false;
            }
            if (!out.line(row.bytes)) return false;
        }
    }
    return true;
}

bool importSlides(const Parts &parts, const std::string &path, const xmlNode *root, Text &out) {
    if (!named(root, "presentation", slides)) return false;
    auto relations = relationships(parts, path);
    if (!relations) return false;
    auto *order = child(root, "sldIdLst", slides);
    for (auto *node = order ? order->children : nullptr; node; node = node->next) {
        if (!named(node, "sldId", slides)) continue;
        auto relation = relations->find(relatedId(node));
        if (relation == relations->end() || relation->second.kind != "slide") continue;
        auto tree = parsePart(parts, relation->second.target);
        const xmlNode *slide = xmlDocGetRootElement(tree.get());
        auto *body = child(slide, "cSld", slides);
        if (!named(slide, "sld", slides) || !body || !appendParagraphs(body->children, drawing, out)) return false;
    }
    return true;
}

bool importOffice(std::span<const char> input, int kind, Text &out) {
    auto parts = loadOffice(input, kind);
    if (!parts) return false;
    auto relations = relationships(*parts, {});
    auto *main = relations ? relationOfKind(*relations, "officeDocument") : nullptr;
    if (!main) return false;
    auto tree = parsePart(*parts, main->target);
    const xmlNode *root = xmlDocGetRootElement(tree.get());
    if (kind == MINE_OFFICE_WORD) return importWord(*parts, main->target, root, out);
    if (kind == MINE_OFFICE_SHEET) return importSheet(*parts, main->target, root, out);
    return importSlides(*parts, main->target, root, out);
}

bool writeText(std::string_view value) {
    while (!value.empty()) {
        ssize_t count = write(STDOUT_FILENO, value.data(), value.size());
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return false;
        value.remove_prefix(size_t(count));
    }
    return true;
}

int extract(const char *type, const char *limitArgument) {
    if (strlen(type) != 1 || *type < '1' || *type > '3') return 2;
    const char *end = limitArgument + strlen(limitArgument);
    size_t limit = 0;
    auto parsed = std::from_chars(limitArgument, end, limit);
    if (parsed.ec != std::errc() || parsed.ptr != end || !limit || limit > MINE_OFFICE_MAX_TEXT_BYTES) return 2;
    struct stat status{};
    if (fstat(STDIN_FILENO, &status) || !S_ISREG(status.st_mode) ||
        status.st_size <= 0 || status.st_size > MINE_OFFICE_MAX_BYTES) return 2;
    rlimit cpu{15, 16}, memory{512ull * 1024 * 1024, 512ull * 1024 * 1024};
    setrlimit(RLIMIT_CPU, &cpu);
    setrlimit(RLIMIT_AS, &memory);
    setlocale(LC_CTYPE, "C.UTF-8");
    size_t length = size_t(status.st_size);
    void *mapping = mmap(nullptr, length, PROT_READ, MAP_PRIVATE, STDIN_FILENO, 0);
    if (mapping == MAP_FAILED) return 2;
    Text out{limit, {}};
    bool valid = importOffice({static_cast<const char *>(mapping), length}, *type - '0', out);
    munmap(mapping, length);
    if (!valid) return 3;
    return writeText(out.bytes) ? 0 : 3;
}
} // namespace

int main(int argc, char **argv) {
    if (argc != 4 && argc != 5) return 2;
    bool completion = argc == 5 && !strcmp(argv[4], MINE_RENDER_RESULT_ARGUMENT);
    if (argc == 5 && !completion) return 2;
    if (strcmp(argv[3], "0")) return 2;
    int status = extract(argv[1], argv[2]);
    return completion ? mine_render_complete(status) : status;
}
