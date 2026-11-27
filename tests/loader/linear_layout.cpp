// SPDX-License-Identifier: MIT -- compare optimized layout solving with the dense oracle.
#include "../../src/frameworks/AppKit/LinearLayout.hpp"
#include "linear_layout_dense_oracle.hpp"
#include <cstdio>
#include <cstdlib>
#include <random>
using Equation = reference_layout::Equation;
static unsigned cases, feasible, compared;
static unsigned componentCases, componentValues, componentObjectives;
static void check(unsigned vars, const std::vector<Equation> &eqs) {
    reference_layout::System dense;
    mine::layout::System sparse;
    for (unsigned i = 0; i < vars; ++i) {
        dense.variable();
        sparse.variable();
    }
    for (auto &e : eqs) {
        dense.add(e);
        mine::layout::Terms terms;
        for (auto [variable, coefficient] : e.terms)
            terms.emplace_back(variable, coefficient);
        sparse.add({std::move(terms), e.relation, e.constant, e.priority});
    }
    std::vector<double> a, b;
    bool ar = dense.solve(a), br = sparse.solve(b);
    mine::layout::Row required;
    if (sparse.requiredOnly().solve(required) != br) abort();
    ++cases;
    if (ar != br) {
        fprintf(stderr, "feasibility mismatch case %u\n", cases);
        abort();
    }
    if (ar) {
        ++feasible;
        if (a.size() != b.size())
            abort();
        for (unsigned i = 0; i < a.size(); ++i) {
            ++compared;
            if (a[i] != b[i]) {
                fprintf(stderr, "value mismatch case %u index %u dense %.17g sparse %.17g\n", cases,
                        i, a[i], b[i]);
                abort();
            }
        }
    }
}
static double violation(const Equation &eq, const std::vector<double> &values) {
    double residual = -eq.constant;
    for (auto [variable, coefficient] : eq.terms)
        residual += coefficient * values[variable];
    return eq.relation == 0 ? std::abs(residual)
                           : std::max(0., eq.relation < 0 ? residual : -residual);
}
static void checkComponents(unsigned vars, const std::vector<Equation> &eqs) {
    reference_layout::System dense;
    mine::layout::System split;
    for (unsigned i = 0; i < vars; ++i) { dense.variable(); split.variable(); }
    for (const auto &eq : eqs) {
        dense.add(eq);
        mine::layout::Terms terms;
        for (auto [variable, coefficient] : eq.terms)
            terms.emplace_back(variable, coefficient);
        split.add({std::move(terms), eq.relation, eq.constant, eq.priority});
    }
    std::vector<double> a, b;
    const bool ar = dense.solve(a), br = split.solve(b);
    mine::layout::Row required;
    if (split.requiredOnly().solve(required) != br) abort();
    ++componentCases;
    if (ar != br || (ar && a.size() != b.size())) abort();
    if (!ar) return;
    for (double value : b) {
        ++componentValues;
        if (!std::isfinite(value)) abort();
    }
    // Independent tableaux can pick a different solution for an ambiguous
    // layout. Check feasibility and each priority's aggregate optimum, rather
    // than requiring that arbitrary choice to be bit identical.
    std::map<double, std::pair<double, double>, std::greater<double>> costs;
    for (const auto &eq : eqs) {
        double old = violation(eq, a), now = violation(eq, b);
        if (eq.priority >= 1000) {
            if (now > std::max(1e-6, old + 1e-7)) abort();
        } else {
            costs[eq.priority].first += old;
            costs[eq.priority].second += now;
        }
    }
    for (const auto &[priority, cost] : costs) {
        ++componentObjectives;
        if (std::abs(cost.first - cost.second) > 1e-6) abort();
    }
}
int main() {
    check(0, {});
    check(0, {{{}, -1, -1, 1000}});
    check(0, {{{}, -1, 0, 1000}});
    check(1, {{{{0, 1}}, 0, 2, 1000}, {{{0, 1}}, 0, 3, 1000}});
    check(2, {{{{0, 1}, {1, 1e-12}}, 0, 2, 1000},
              {{{1, 1}}, 0, 3, 1000},
              {{{0, 1}}, 0, 4, 750},
              {{{0, 1}}, 0, 5, 250}});
    check(3, {{{{0, 1}, {1, -1}, {2, 1e-14}}, 0, 0, 1000},
              {{{0, 1}, {1, -1}}, 0, 0, 1000},
              {{{2, 1}}, 0, 1, 1000}});
    // A tiny pivot-row entry can cancel a full-size coefficient in another
    // row. Dropping entries merely because they are below epsilon changes the
    // feasible set and loses the preferred value of the second variable.
    check(2, {{{{0, 1}, {1, 1e-12}}, 0, 2, 1000},
              {{{0, 1e12}, {1, 1}}, 0, 2e12, 1000},
              {{{1, 1}}, 0, 20, 750}});
    std::mt19937 rng(0x4d494e45);
    for (unsigned k = 0; k < 1500; ++k) {
        unsigned n = 1 + rng() % 10;
        std::vector<Equation> eqs;
        for (unsigned i = 0; i < n; ++i)
            eqs.push_back({{{i, 1}}, -1, 20, 1000});
        for (unsigned i = 0; i < 24; ++i) {
            unsigned a = rng() % n, b = rng() % n;
            double c = int(rng() % 25) - 5;
            double priority = (rng() % 6 == 0) ? 1000 : (rng() % 2 == 0) ? 750 : 250;
            int relation = int(rng() % 3) - 1;
            reference_layout::Terms terms = {{a, 1}, {b, (rng() % 2) ? 1. : -1.}};
            if (i % 5 == 0)
                terms.emplace_back(rng() % n, 1e-12);
            if (i % 7 == 0)
                terms.emplace_back(rng() % n, 0.);
            eqs.push_back({terms, relation, c, priority});
        }
        check(n, eqs);
    }
    checkComponents(100, {});
    checkComponents(100, {{{}, -1, -1, 1000}});
    checkComponents(100, {{{}, -1, 0, 1000}});
    checkComponents(100, {{{{0, 1}}, 0, 2, 1000}, {{{0, 1}}, 0, 3, 1000}});
    for (unsigned k = 0; k < 96; ++k) {
        std::vector<Equation> eqs;
        for (unsigned block = 0; block < 4; ++block) {
            const unsigned offset = block * 6;
            for (unsigned i = 0; i < 6; ++i) {
                eqs.push_back({{{offset + i, 1}}, -1, 20, 1000});
                eqs.push_back({{{offset + i, 1}}, 0, double(rng() % 25), 750});
            }
            for (unsigned i = 0; i < 24; ++i) {
                const unsigned a = offset + rng() % 6, b = offset + rng() % 6;
                reference_layout::Terms terms = {{a, 1}, {b, (rng() % 2) ? 1. : -1.}};
                if (i % 5 == 0) terms.emplace_back(offset + rng() % 6, 1e-12);
                if (i % 7 == 0) terms.emplace_back(offset + rng() % 6, 0.);
                eqs.push_back({terms, int(rng() % 3) - 1, double(int(rng() % 25) - 5),
                               (rng() % 2) ? 750. : 250.});
            }
        }
        eqs.push_back({{{0, 1}, {12, 1}, {12, -1}}, -1, 20, 1000});
        checkComponents(100, eqs);
    }
    for (double coefficient : {1e-7, 1e-6, 1e-5}) {
        mine::layout::System small, padded;
        small.variable();
        for (unsigned i = 0; i < 100; ++i) padded.variable();
        for (auto *system : {&small, &padded}) {
            system->add({{{0, coefficient}}, 0, 0, 750});
            system->add({{{0, 1}}, 0, 100, 250});
        }
        // This separate component has different priorities; neither it nor
        // the unused variables may consume the first component's priority slack.
        padded.add({{{99, 1}}, 0, 3, 600});
        padded.add({{{99, 1}}, 0, 4, 200});
        std::vector<double> a, b;
        if (!small.solve(a) || !padded.solve(b) || a[0] != b[0]) abort();
    }
    printf("layout-pivot-oracle:%u systems %u feasible %u exact-equal values including priorities "
           "conflicts degeneracy tiny coefficients\n",
           cases, feasible, compared);
    printf("layout-components-oracle:%u systems %u finite values %u matching priority minima\n",
           componentCases, componentValues, componentObjectives);
}
