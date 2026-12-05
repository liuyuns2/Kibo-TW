#pragma once
#include <algorithm>
#include <cmath>
#include <limits>

namespace kibo::esp {
struct Vec3 { float x{}, y{}, z{}; };
struct Rect { float left{}, bottom{}, right{}, top{}; };
inline bool Finite(Vec3 value) {
    return std::isfinite(value.x) && std::isfinite(value.y) && std::isfinite(value.z);
}
inline bool ValidBounds(Vec3 low, Vec3 high) {
    return Finite(low) && Finite(high) && high.x >= low.x && high.y >= low.y && high.z >= low.z &&
        (high.x > low.x || high.y > low.y || high.z > low.z);
}
template<class Project> bool ProjectBounds(Vec3 low, Vec3 high, Project&& project, Rect& output) {
    if (!ValidBounds(low, high)) return false;
    Rect rect{std::numeric_limits<float>::infinity(), std::numeric_limits<float>::infinity(),
              -std::numeric_limits<float>::infinity(), -std::numeric_limits<float>::infinity()};
    for (unsigned corner = 0; corner < 8; ++corner) {
        const auto point = project(Vec3{corner & 1 ? high.x : low.x, corner & 2 ? high.y : low.y,
                                       corner & 4 ? high.z : low.z});
        // A bound crossing the camera plane needs clipping; omit its box instead
        // of inventing a screen rectangle from only the visible corners.
        if (!Finite(point) || point.z <= 0) return false;
        rect.left = std::min(rect.left, point.x); rect.right = std::max(rect.right, point.x);
        rect.bottom = std::min(rect.bottom, point.y); rect.top = std::max(rect.top, point.y);
    }
    if (rect.right <= rect.left || rect.top <= rect.bottom) return false;
    output = rect;
    return true;
}
}
