// SPDX-License-Identifier: MIT -- cold/warm SPIR-V translation benchmark.
// Every "cold" sample uses byte-distinct source (an inert trailing comment) so
// the process-global parse/template caches genuinely miss while the shader work
// stays identical. Phase clocks come from the compiler's own metrics; the wall
// clock covers the public API only. No GPU work is inside any clock.
#include "../include/mine_msl.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <sys/resource.h>
#include <vector>
using Clock = std::chrono::steady_clock;
static uint64_t ns(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
}
static char diagnostic[8192];
static void ok(int code) { if (code) throw std::runtime_error(diagnostic); }

static mine_msl_module *compile(mine_msl_library *lib, const char *entry, unsigned stage) {
    mine_msl_module *m{};
    mine_msl_options options{sizeof(options), stage, 0, 0};
    ok(mine_msl_compile_stage(lib, entry, &options, &m, diagnostic, sizeof diagnostic));
    return m;
}

struct Phases {
    uint64_t wall = 0, parse = 0, lower = 0, validate = 0;
    unsigned hits = 0;
};

static uint64_t median(std::vector<uint64_t> v) {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    return v[v.size() / 2];
}

/* Pairs of (vertex, fragment) entries; each pair is compiled twice per request
 * so the numbers describe the whole two-stage translation, not one stage. */
struct PairSpec { const char *vertex; const char *fragment; };

static Phases translate(const std::string &source, const PairSpec &pair, bool cold) {
    Phases result;
    mine_msl_library *library = nullptr;
    auto start = Clock::now();
    ok(mine_msl_parse_library(source.data(), source.size(), &library, diagnostic, sizeof diagnostic));
    auto *vertex = compile(library, pair.vertex, MINE_MSL_VERTEX);
    auto *fragment = compile(library, pair.fragment, MINE_MSL_FRAGMENT);
    result.wall = ns(start);
    result.parse = mine_msl_library_metrics(library).parse_ns;
    for (auto *module : {vertex, fragment}) {
        auto metrics = mine_msl_module_metrics(module);
        result.lower += metrics.lower_emit_ns;
        result.validate += metrics.validate_ns;
        result.hits += metrics.cache_hit;
    }
    (void)cold;
    mine_msl_module_destroy(vertex);
    mine_msl_module_destroy(fragment);
    mine_msl_library_destroy(library);
    return result;
}

int main(int argc, char **argv) {
    try {
        if (argc < 2) return 2;
        std::ifstream input(argv[1]);
        std::string base{std::istreambuf_iterator<char>(input), {}};
        if (base.empty()) throw std::runtime_error("missing authored fixture");
        /* Same work, byte-distinct source: a trailing comment changes only the
         * fingerprint, never the parsed program or emitted code. */
        /* Same source bytes plus an inert comment: identical emitted module, so
         * this measures "re-translate a shader whose source text changed". */
        auto variant = [&](unsigned salt) {
            return base + "\n// cold-sample " + std::to_string(salt) + "\n";
        };
        /* Genuinely different shader: one float literal changes, so the emitted
         * SPIR-V differs every sample and the validator must actually run. */
        auto distinctVariant = [&](unsigned salt) {
            std::string text = base;
            /* Numerically change one authored constant: the parsed program and
             * the emitted SPIR-V words both differ on every sample, so neither
             * the validator memo nor the module cache can answer. */
            /* Change both stages so neither module can reuse an earlier
             * validation or cache entry. */
            std::string scale = "0." + std::to_string(100 + (salt % 800)) + "f";
            auto fragment = text.find("* paint.intensity;");
            if (fragment == std::string::npos)
                throw std::runtime_error("fixture lost the authored intensity product");
            text.replace(fragment, 19, "* paint.intensity * " + scale + ";");
            auto vertex = text.find("attrs.vertexPaint * scene.amplitude;");
            if (vertex == std::string::npos)
                throw std::runtime_error("fixture lost the authored amplitude product");
            /* Replace the full statement so the added literal keeps the
             * authored declaration alone; only the expression changes. */
            auto statement = text.rfind("\n", vertex);
            auto end = text.find(";", vertex);
            if (statement == std::string::npos || end == std::string::npos)
                throw std::runtime_error("fixture vertex statement is not recognizable");
            text.replace(statement + 1, end + 1 - (statement + 1),
                         "    result.interpolatedPaint = attrs.vertexPaint * scene.amplitude * "
                         + scale + ";");
            return text;
        };
        const unsigned samples = argc > 2 ? unsigned(std::stoul(argv[2])) : 64;
        struct Row { std::string name; PairSpec pair; };
        std::vector<Row> rows{
            {"same_shader_new_source_text", {"placeShape", "paintShape"}},
            {"distinct_shader_each_sample", {"placeShape", "paintShape"}},
        };
        std::cout << "{\"scope\":\"authored VS+FS pairs; compiler API clocks only; no GPU/application time\","
                  << "\"samples_per_mode\":" << samples << ",\"pairs\":[";
        for (size_t r = 0; r < rows.size(); r++) {
            std::vector<Phases> cold, warm;
            /* One cached library reused for every warm sample. */
            mine_msl_library *shared = nullptr;
            ok(mine_msl_parse_library(base.data(), base.size(), &shared, diagnostic, sizeof diagnostic));
            auto *warmVertex = compile(shared, rows[r].pair.vertex, MINE_MSL_VERTEX);
            auto *warmFragment = compile(shared, rows[r].pair.fragment, MINE_MSL_FRAGMENT);
            size_t referenceWords[2]{};
            const uint32_t *reference[2]{mine_msl_module_words(warmVertex, &referenceWords[0]),
                                        mine_msl_module_words(warmFragment, &referenceWords[1])};
            std::vector<uint32_t> expected[2]{
                {reference[0], reference[0] + referenceWords[0]},
                {reference[1], reference[1] + referenceWords[1]}};
            mine_msl_module_destroy(warmVertex);
            mine_msl_module_destroy(warmFragment);
            bool distinct = r == 1;
            for (unsigned i = 0; i < samples; i++) {
                cold.push_back(translate(distinct ? distinctVariant(i + 1) : variant(i + 1),
                                         rows[r].pair, true));
                auto warmStart = Clock::now();
                auto *v = compile(shared, rows[r].pair.vertex, MINE_MSL_VERTEX);
                auto *f = compile(shared, rows[r].pair.fragment, MINE_MSL_FRAGMENT);
                Phases p;
                p.wall = ns(warmStart);
                for (auto *m : {v, f}) {
                    auto metrics = mine_msl_module_metrics(m);
                    p.parse += metrics.parse_ns;
                    p.lower += metrics.lower_emit_ns;
                    p.validate += metrics.validate_ns;
                    p.hits += metrics.cache_hit;
                }
                size_t count = 0;
                auto *words = mine_msl_module_words(v, &count);
                if (count != expected[0].size() || memcmp(words, expected[0].data(), count * 4))
                    throw std::runtime_error("warm path changed the emitted vertex code");
                warm.push_back(p);
                mine_msl_module_destroy(v);
                mine_msl_module_destroy(f);
            }
            /* Cold output must equal warm output byte for byte (skipped for the
             * deliberately distinct-shader row, whose code legitimately differs). */
            if (!distinct) {
                auto phases = translate(variant(samples + 1), rows[r].pair, true);
                mine_msl_library *check{};
                ok(mine_msl_parse_library(variant(samples + 1).data(), variant(samples + 1).size(),
                                          &check, diagnostic, sizeof diagnostic));
                auto *v = compile(check, rows[r].pair.vertex, MINE_MSL_VERTEX);
                size_t count = 0;
                auto *words = mine_msl_module_words(v, &count);
                if (count != expected[0].size() || memcmp(words, expected[0].data(), count * 4))
                    throw std::runtime_error("cold path changed the emitted vertex code");
                mine_msl_module_destroy(v);
                mine_msl_library_destroy(check);
                (void)phases;
            }
            auto medianOf = [](const std::vector<Phases> &rows, uint64_t Phases::*field) {
                std::vector<uint64_t> values;
                for (auto &row : rows) values.push_back(row.*field);
                return median(std::move(values));
            };
            if (r) std::cout << ",";
            std::cout << "{\"pair\":\"" << rows[r].name << "\",\"cold\":{"
                      << "\"wall_ns\":" << medianOf(cold, &Phases::wall)
                      << ",\"parse_ns\":" << medianOf(cold, &Phases::parse)
                      << ",\"lower_emit_ns\":" << medianOf(cold, &Phases::lower)
                      << ",\"validate_ns\":" << medianOf(cold, &Phases::validate) << "}"
                      << ",\"warm\":{"
                      << "\"wall_ns\":" << medianOf(warm, &Phases::wall)
                      << ",\"parse_ns\":" << medianOf(warm, &Phases::parse)
                      << ",\"lower_emit_ns\":" << medianOf(warm, &Phases::lower)
                      << ",\"validate_ns\":" << medianOf(warm, &Phases::validate) << "}"
                      << ",\"warm_cache_hits\":" << warm.front().hits
                      << ",\"code_bytes\":" << expected[0].size() * 4 << "}";
            mine_msl_library_destroy(shared);
        }
        rusage use{};
        getrusage(RUSAGE_SELF, &use);
        std::cout << "],\"peak_rss_kib\":" << use.ru_maxrss << "}\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << "\n";
        return 1;
    }
}
