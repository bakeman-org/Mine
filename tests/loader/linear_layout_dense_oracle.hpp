// SPDX-License-Identifier: MIT
// Test-only dense-column oracle retained before the sparse pivot optimization.
// It updates every tableau column so skipped exact zeros and tiny nonzeros
// can be checked independently of the production pivot traversal.
#pragma once
#include <algorithm>
#include <cmath>
#include <functional>
#include <map>
#include <utility>
#include <vector>

namespace reference_layout {
using Row = std::vector<double>;
using Terms = std::vector<std::pair<size_t, double>>;
constexpr double epsilon = 1e-8;
struct Bound {
    Terms terms;
    double limit;
};

/* Rows express A*x <= b with x >= 0. Negative right sides need a temporary
 * basic variable. First minimize those artificials, then optimize the caller's
 * objective using the same feasible basis. Bland's rule breaks pivot ties. */
class Tableau {
    size_t columns;
    std::vector<Row> rows;
    std::vector<size_t> basic;
    std::vector<bool> artificial;
    bool feasible = false;
    void pivot(size_t row, size_t column) {
        Row &p = rows[row];
        double divisor = p[column];
        for (double &v : p)
            v /= divisor;
        p[column] = 1;
        for (size_t i = 0; i < rows.size(); i++)
            if (i != row) {
                double factor = rows[i][column];
                if (std::abs(factor) < epsilon)
                    continue;
                for (size_t j = 0; j < p.size(); j++)
                    rows[i][j] -= factor * p[j];
                rows[i][column] = 0;
            }
        basic[row] = column;
    }
    bool optimize(const Row &cost, bool allowArtificials) {
        Row reduced = cost;
        for (size_t i = 0; i < rows.size(); i++) {
            double w = cost[basic[i]];
            if (!w)
                continue;
            for (size_t j = 0; j < columns; j++)
                reduced[j] -= w * rows[i][j];
        }
        for (;;) {
            size_t enter = columns;
            for (size_t j = 0; j < columns; j++)
                if (reduced[j] > epsilon && (allowArtificials || !artificial[j])) {
                    enter = j;
                    break;
                }
            if (enter == columns)
                return true;
            size_t leave = rows.size();
            double best = 0;
            for (size_t i = 0; i < rows.size(); i++)
                if (rows[i][enter] > epsilon) {
                    double ratio = std::max(0.0, rows[i].back()) / rows[i][enter];
                    if (leave == rows.size() || ratio < best - epsilon ||
                        (std::abs(ratio - best) <= epsilon && basic[i] < basic[leave])) {
                        leave = i;
                        best = ratio;
                    }
                }
            if (leave == rows.size())
                return false;
            pivot(leave, enter);
            double weight = reduced[enter];
            for (size_t j = 0; j < columns; j++)
                reduced[j] -= weight * rows[leave][j];
            reduced[enter] = 0;
        }
    }

  public:
    Tableau(size_t vars, const std::vector<Bound> &bounds) {
        size_t extras = bounds.size();
        for (auto &b : bounds)
            if (b.limit < 0)
                extras++;
        columns = vars + extras;
        artificial.resize(columns);
        size_t next = vars;
        for (auto &b : bounds) {
            Row row(columns + 1);
            double sign = b.limit < 0 ? -1 : 1;
            for (auto [v, k] : b.terms)
                row[v] += sign * k;
            row.back() = sign * b.limit;
            row[next] = sign;
            size_t entry = next++;
            if (sign < 0) {
                entry = next++;
                row[entry] = 1;
                artificial[entry] = true;
            }
            basic.push_back(entry);
            rows.push_back(std::move(row));
        }
    }
    bool prepare() {
        Row cost(columns);
        for (size_t j = 0; j < columns; j++)
            if (artificial[j])
                cost[j] = -1;
        if (!optimize(cost, true))
            return false;
        for (size_t i = rows.size(); i--;) {
            if (!artificial[basic[i]])
                continue;
            if (rows[i].back() > 1e-6)
                return false;
            size_t enter = columns;
            for (size_t j = 0; j < columns; j++)
                if (!artificial[j] && std::abs(rows[i][j]) > epsilon &&
                    std::find(basic.begin(), basic.end(), j) == basic.end()) {
                    enter = j;
                    break;
                }
            if (enter != columns)
                pivot(i, enter);
            else {
                rows.erase(rows.begin() + i);
                basic.erase(basic.begin() + i);
            }
        }
        feasible = true;
        return true;
    }
    // A priority optimum becomes a bound for the next priority. Substitute the
    // current basis into that row, keeping its feasible solution instead of
    // rebuilding and finding the same basis for every priority tier.
    bool restrict(const Bound &bound) {
        size_t slack = columns++;
        artificial.push_back(false);
        for (Row &row : rows)
            row.insert(row.end() - 1, 0);
        Row row(columns + 1);
        for (auto [v, k] : bound.terms)
            row[v] += k;
        row[slack] = 1;
        row.back() = bound.limit;
        for (size_t i = 0; i < rows.size(); i++) {
            double factor = row[basic[i]];
            if (!factor)
                continue;
            for (size_t j = 0; j < row.size(); j++)
                row[j] -= factor * rows[i][j];
            row[basic[i]] = 0;
        }
        if (row.back() < -1e-6)
            return false;
        row.back() = std::max(0., row.back());
        rows.push_back(std::move(row));
        basic.push_back(slack);
        return true;
    }
    bool solve(const Row &objective, Row &solution) {
        if (!feasible && !prepare())
            return false;
        Row cost(columns);
        std::copy(objective.begin(), objective.end(), cost.begin());
        if (!optimize(cost, false))
            return false;
        solution.assign(objective.size(), 0);
        for (size_t i = 0; i < rows.size(); i++)
            if (basic[i] < solution.size())
                solution[basic[i]] = rows[i].back();
        return true;
    }
};
struct Equation {
    Terms terms;
    int relation;
    double constant, priority;
};
class System {
    size_t variables = 0;
    std::vector<Bound> bounds;
    std::map<double, std::vector<size_t>, std::greater<double>> tiers;

  public:
    size_t variable() {
        return variables++;
    }
    void add(Equation eq) {
        size_t error = 0;
        bool soft = eq.priority < 1000;
        if (soft) {
            error = variable();
            tiers[eq.priority].push_back(error);
        }
        auto bound = [&](double sign) {
            Terms terms = eq.terms;
            for (auto &t : terms)
                t.second *= sign;
            if (soft)
                terms.emplace_back(error, -1);
            bounds.push_back({std::move(terms), sign * eq.constant});
        };
        if (eq.relation <= 0)
            bound(1);
        if (eq.relation >= 0)
            bound(-1);
    }
    bool solve(Row &values) {
        if (tiers.empty())
            return Tableau(variables, bounds).solve(Row(variables), values);
        Tableau tableau(variables, bounds);
        for (auto &[priority, errors] : tiers) {
            Row objective(variables);
            for (size_t i : errors)
                objective[i] = -1;
            if (!tableau.solve(objective, values))
                return false;
            Bound freeze{{}, 1e-8};
            for (size_t i : errors) {
                freeze.terms.emplace_back(i, 1);
                freeze.limit += std::max(0.0, values[i]);
            }
            if (!tableau.restrict(freeze))
                return false;
        }
        return true;
    }
};
} // namespace mine::layout
