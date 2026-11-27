// SPDX-License-Identifier: MIT
#pragma once

namespace mine::cgraster {
// A sweep decomposes filled regions into non-overlapping trapezoids. Splitting
// at the crossings keeps every edge order invariant inside a sweep interval.
inline Contours subtractContours(const Contours &outer, const Contours &cut, bool evenOdd) {
    struct SweepEdge {
        P low, high;
        int winding;
        bool subtract;
        double x(double y) const { return low.x + (high.x - low.x) * ((y - low.y) / (high.y - low.y)); }
    };
    std::vector<SweepEdge> edges;
    std::vector<double> levels;
    auto append = [&](const Contours &contours, bool subtract) {
        for (const auto &contour : contours) {
            const auto &points = contour.points;
            if (points.size() < 3) continue;
            for (size_t index = 0, previous = points.size()-1; index < points.size(); previous = index++) {
                P a = points[previous], b = points[index];
                if (a.y == b.y) continue;
                if (a.y < b.y) edges.push_back({a,b,1,subtract});
                else edges.push_back({b,a,-1,subtract});
                levels.push_back(a.y);
                levels.push_back(b.y);
            }
        }
    };
    append(outer, false);
    if (edges.empty()) return {};
    append(cut, true);
    std::sort(edges.begin(), edges.end(), [](const auto &a, const auto &b) { return a.low.y < b.low.y; });
    for (size_t i=0; i<edges.size(); ++i) {
        const auto &a = edges[i];
        for (size_t j=i+1; j<edges.size() && edges[j].low.y < a.high.y; ++j) {
            const auto &b = edges[j];
            double bottom = b.low.y, top = std::min(a.high.y, b.high.y);
            double lower = a.x(bottom)-b.x(bottom), upper = a.x(top)-b.x(top);
            if ((lower < 0 && upper > 0) || (lower > 0 && upper < 0))
                levels.push_back(bottom+(top-bottom)*(lower/(lower-upper)));
        }
    }
    std::sort(levels.begin(), levels.end());
    levels.erase(std::unique(levels.begin(), levels.end()), levels.end());

    struct Crossing { const SweepEdge *edge; double midpoint; };
    std::vector<const SweepEdge *> active;
    std::vector<Crossing> crossings;
    size_t next = 0;
    Contours result;
    auto inside = [evenOdd](int value) { return evenOdd ? (value & 1) != 0 : value != 0; };
    for (size_t index=1; index<levels.size(); ++index) {
        double lower = levels[index-1], upper = levels[index], center = lower+(upper-lower)/2;
        if (!(center > lower && center < upper)) continue;
        active.erase(std::remove_if(active.begin(), active.end(), [center](const auto *edge) {
            return edge->high.y <= center;
        }), active.end());
        while (next < edges.size() && edges[next].low.y < center) {
            if (edges[next].high.y > center) active.push_back(&edges[next]);
            ++next;
        }
        crossings.clear();
        for (const auto *edge : active) crossings.push_back({edge,edge->x(center)});
        std::sort(crossings.begin(), crossings.end(), [](const auto &a, const auto &b) { return a.midpoint < b.midpoint; });
        int winding = 0, exclusion = 0;
        const Crossing *left = nullptr;
        for (const auto &right : crossings) {
            const bool filled = inside(winding) && !inside(exclusion);
            (right.edge->subtract ? exclusion : winding) += right.edge->winding;
            if (!filled && inside(winding) && !inside(exclusion)) left = &right;
            else if (filled && (!inside(winding) || inside(exclusion))) {
                if (left && left->midpoint < right.midpoint) {
                    result.push_back({{{left->edge->x(lower),lower},{right.edge->x(lower),lower},
                                       {right.edge->x(upper),upper},{left->edge->x(upper),upper}},true});
                }
                left = nullptr;
            }
        }
    }
    return result;
}
}
