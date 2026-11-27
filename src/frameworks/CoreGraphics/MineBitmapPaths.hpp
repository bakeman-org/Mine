/* SPDX-License-Identifier: MIT -- shared Mine contour/stroke mathematics adapted
 * from AppKit/MinePaths.hpp, no AppKit headers, objects or linkage. */
#pragma once
#include <CoreGraphics/CGContext.h>
#include "MinePathMath.h"
#include <algorithm>
#include <cmath>
#include <vector>
namespace mine::cgraster {
using P = CGPoint;
enum {Move=0,Line=1,Cubic=2,Close=3};
struct Element {
    int kind;
    P p[3];
};
struct Contour {
    std::vector<P> points;
    bool closed = false;
};
using Contours = std::vector<Contour>;
inline P add(P a, P b) {
    return {a.x + b.x, a.y + b.y};
}
inline P sub(P a, P b) {
    return {a.x - b.x, a.y - b.y};
}
inline P mul(P a, double k) {
    return {a.x * k, a.y * k};
}
inline double dot(P a, P b) {
    return a.x * b.x + a.y * b.y;
}
inline double cross(P a, P b) {
    return a.x * b.y - a.y * b.x;
}
inline double length(P p) {
    return std::sqrt(dot(p, p));
}
inline P halfway(P a, P b) {
    return mul(add(a, b), .5);
}
inline bool same(P a, P b) {
    return a.x == b.x && a.y == b.y;
}
inline int arity(int kind) {
    return kind == Close ? 0 : kind == Cubic ? 3 : 1;
}
struct Box {
    double x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    bool initialized = false;
    void include(P p) {
        if (!initialized) {
            initialized = true;
            x0 = x1 = p.x;
            y0 = y1 = p.y;
        } else {
            x0 = std::min(x0, p.x);
            x1 = std::max(x1, p.x);
            y0 = std::min(y0, p.y);
            y1 = std::max(y1, p.y);
        }
    }
    CGRect rect() const {
        return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
    }
};
inline P cubic(P a, P b, P c, P d, double t) {
    return mine_path_cubic(a,b,c,d,t);
}
inline void extrema(Box &box, P start, P b, P c, P d, bool x) {
    auto v = [x](P p) { return x ? p.x : p.y; };
    double roots[2];unsigned n=mine_path_cubic_extrema(v(start),v(b),v(c),v(d),roots);
    for(unsigned i=0;i<n;++i)box.include(cubic(start,b,c,d,roots[i]));
}
inline CGRect bounds(const std::vector<Element> &path, bool controls) {
    Box box;
    P current = {}, head = {};
    for (const auto &e : path) {
        if (controls)
            for (int i = 0; i < arity(e.kind); i++)
                box.include(e.p[i]);
        switch (e.kind) {
        case Move:
            head = current = e.p[0];
            break;
        case Line:
            current = e.p[0];
            break;
        case Cubic:
            if (!controls) {
                extrema(box, current, e.p[0], e.p[1], e.p[2], true);
                extrema(box, current, e.p[0], e.p[1], e.p[2], false);
            }
            current = e.p[2];
            break;
        default:
            current = head;
            break;
        }
        box.include(current);
    }
    return box.rect();
}
inline double segmentDistance(P p, P a, P b) {
    P v = sub(b, a);
    double squared = dot(v, v);
    if (!squared)
        return length(sub(p, a));
    double at = std::clamp(dot(sub(p, a), v) / squared, 0.0, 1.0);
    return length(sub(p, add(a, mul(v, at))));
}
inline void flattenCurve(std::vector<P> &out, P a, P b, P c, P d, double tol, unsigned depth) {
    if (depth >= 16 || (segmentDistance(b, a, d) <= tol && segmentDistance(c, a, d) <= tol)) {
        out.push_back(d);
        return;
    }
    P ab = halfway(a, b), bc = halfway(b, c), cd = halfway(c, d), abc = halfway(ab, bc),
      bcd = halfway(bc, cd), m = halfway(abc, bcd);
    flattenCurve(out, a, ab, abc, m, tol, depth + 1);
    flattenCurve(out, m, bcd, cd, d, tol, depth + 1);
}
inline Contours flatten(const std::vector<Element> &elements, double tol) {
    Contours contours;
    P current = {}, head = {};
    bool active = false;
    for (const auto &e : elements) {
        if (e.kind == Move) {
            head = current = e.p[0];
            contours.push_back({{current}, false});
            active = true;
            continue;
        }
        if (e.kind == Close) {
            if (active) {
                contours.back().closed = true;
                active = false;
                current = head;
            }
            continue;
        }
        if (!active) {
            head = current;
            contours.push_back({{current}, false});
            active = true;
        }
        if (e.kind == Line) {
            current = e.p[0];
            if (!same(current, contours.back().points.back()))
                contours.back().points.push_back(current);
        } else {
            flattenCurve(contours.back().points, current, e.p[0], e.p[1], e.p[2], tol, 0);
            current = e.p[2];
        }
    }
    return contours;
}
inline void polygon(Contours &out, std::vector<P> pts) {
    double area = 0;
    for (size_t i = 0; i < pts.size(); i++)
        area += cross(pts[i], pts[(i + 1) % pts.size()]);
    if (!area)
        return;
    if (area < 0)
        std::reverse(pts.begin(), pts.end());
    out.push_back({std::move(pts), true});
}
inline void disk(Contours &out, P c, double r, double tol) {
    int count = std::clamp(
        (int)std::ceil(3.141592653589793 * std::sqrt(std::min(r / std::max(tol, .0001), 4000.0))),
        8, 192);
    std::vector<P> pts;
    for (int i = 0; i < count; i++) {
        double t = i * 6.283185307179586 / count;
        pts.push_back(add(c, {r * std::cos(t), r * std::sin(t)}));
    }
    polygon(out, std::move(pts));
}
inline Contours dashed(const Contours &in, std::vector<double> pattern, double phase) {
    if (pattern.empty())
        return in;
    if (pattern.size() % 2) {
        auto copy = pattern;
        pattern.insert(pattern.end(), copy.begin(), copy.end());
    }
    double cycle = 0;
    for (double n : pattern)
        cycle += n;
    Contours result;
    for (const auto &c : in) {
        if (c.points.size() < 2)
            continue;
        size_t idx = 0, first = result.size();
        double offset = std::fmod(phase, cycle);
        if (offset < 0)
            offset += cycle;
        while (offset >= pattern[idx]) {
            offset -= pattern[idx];
            idx = (idx + 1) % pattern.size();
        }
        double left = pattern[idx] - offset;
        Contour *open = nullptr;
        size_t count = c.points.size() + (c.closed ? 1 : 0);
        for (size_t i = 1; i < count; i++) {
            P from = c.points[i - 1], to = c.points[i % c.points.size()], delta = sub(to, from);
            double len = length(delta);
            for (double at = 0; at < len;) {
                double advance = std::min(left, len - at), end = at + advance;
                if (end == at)
                    break;
                if (!(idx & 1)) {
                    P p = add(from, mul(delta, at / len)),
                      q = end == len ? to : add(from, mul(delta, end / len));
                    if (!open) {
                        result.push_back({{p}, false});
                        open = &result.back();
                    }
                    open->points.push_back(q);
                }
                at = end;
                left -= advance;
                if (left <= 0) {
                    do {
                        idx = (idx + 1) % pattern.size();
                        left = pattern[idx];
                    } while (!left);
                    if (idx & 1)
                        open = nullptr;
                }
            }
        }
        if (c.closed && first < result.size() &&
            same(result[first].points.front(), result.back().points.back())) {
            if (first + 1 == result.size())
                result.back().closed = true;
            else {
                auto &tail = result.back().points;
                auto &head = result[first].points;
                tail.insert(tail.end(), head.begin() + 1, head.end());
                head = std::move(tail);
                result.pop_back();
            }
        }
    }
    return result;
}
inline Contours stroke(const Contours &paths, double width, int cap, int join,
                       double miter, double tol) {
    Contours out;
    double r = width / 2;
    for (const auto &c : paths) {
        std::vector<P> pts;
        for (P p : c.points)
            if (pts.empty() || !same(pts.back(), p))
                pts.push_back(p);
        if (c.closed && pts.size() > 1 && same(pts.front(), pts.back()))
            pts.pop_back();
        size_t n = pts.size();
        if (n < 2)
            continue;
        size_t segments = c.closed ? n : n - 1;
        std::vector<P> normals;
        normals.reserve(segments);
        for (size_t i = 0; i < segments; i++) {
            P a = pts[i], b = pts[(i + 1) % n], d = sub(b, a);
            P u = mul(d, 1 / length(d)), normal = {-u.y * r, u.x * r};
            normals.push_back(normal);
            if (!c.closed && cap == kCGLineCapSquare) {
                if (!i)
                    a = sub(a, mul(u, r));
                if (i + 1 == segments)
                    b = add(b, mul(u, r));
            }
            polygon(out, {add(a, normal), add(b, normal), sub(b, normal), sub(a, normal)});
        }
        if (!c.closed && cap == kCGLineCapRound) {
            disk(out, pts.front(), r, tol);
            disk(out, pts.back(), r, tol);
        }
        for (size_t i = c.closed ? 0 : 1; i < (c.closed ? n : n - 1); i++) {
            P p = pts[i], prev = normals[(i + segments - 1) % segments],
              next = normals[i % segments];
            double bend = cross(prev, next);
            if (!bend)
                continue;
            if (join == kCGLineJoinRound) {
                disk(out, p, r, tol);
                continue;
            }
            if (bend > 0) {
                prev = mul(prev, -1);
                next = mul(next, -1);
            }
            P sum = add(prev, next);
            double denom = dot(sum, prev);
            P mid = denom > 0 ? mul(sum, r * r / denom) : P{};
            if (join == kCGLineJoinMiter && denom > 0 && length(mid) <= miter * r)
                polygon(out, {p, add(p, prev), add(p, mid), add(p, next)});
            else
                polygon(out, {p, add(p, prev), add(p, next)});
        }
    }
    return out;
}
struct Edge {
    P lo, hi;
    int direction;
};
inline std::vector<Edge> edges(const Contours &paths, CGAffineTransform matrix, Box &box) {
    std::vector<Edge> result;
    for (const auto &c : paths) {
        if (c.points.size() < 2)
            continue;
        P a = CGPointApplyAffineTransform(c.points.back(),matrix);
        for (P p : c.points) {
            P b = CGPointApplyAffineTransform(p,matrix);
            box.include(b);
            if (a.y < b.y)
                result.push_back({a, b, 1});
            else if (b.y < a.y)
                result.push_back({b, a, -1});
            a = b;
        }
    }
    return result;
}
inline double hit(const Edge &e, double y) {
    return e.lo.x + (y - e.lo.y) * (e.hi.x - e.lo.x) / (e.hi.y - e.lo.y);
}
inline bool contains(const Contours &p, CGPoint point, bool evenOdd) {
    Box bounds;
    auto lines = edges(p, CGAffineTransformIdentity, bounds);
    int winding = 0;
    for (const auto &e : lines)
        if (point.y >= e.lo.y && point.y < e.hi.y && hit(e, point.y) > point.x)
            winding += e.direction;
    return evenOdd ? (winding & 1) != 0 : winding != 0;
}
}
