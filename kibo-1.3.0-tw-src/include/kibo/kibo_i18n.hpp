#pragma once
#include <algorithm>
#include <string_view>
#include "kibo/kibo_i18n_table.inc"

namespace kibo::i18n {

enum class Locale { ZhCn, ZhTw };
// TW build: default to Traditional so the overlay never starts Simplified even
// before a locale name is resolved.
inline Locale g_locale = Locale::ZhTw;

inline void SetLocaleFromName(std::string_view name) noexcept {
    // TW build: only an explicit Simplified preference selects Simplified; every
    // other value (including the launcher's "auto", zh-Hant/zh-HK, en-US, empty,
    // or anything unknown) falls back to Traditional so the overlay never reverts.
    g_locale = (name == "zh-CN" || name == "zh-Hans" || name == "zh-CN.UTF-8" ||
                name == "zh-Hans-CN")
                   ? Locale::ZhCn
                   : Locale::ZhTw;
}

// Keep Simplified literals and untranslated fallback text unchanged. The sorted
// constant table avoids allocations and retains printf formats verbatim.
inline std::string_view Translate(std::string_view key) noexcept {
    if (g_locale != Locale::ZhTw) return key;
    const auto found = std::lower_bound(kSimpToTrad.begin(), kSimpToTrad.end(), key,
        [](const auto& entry, std::string_view value) { return entry.first < value; });
    return found != kSimpToTrad.end() && found->first == key ? found->second : key;
}

inline const char* Tr(const char* simplified) noexcept {
    return Translate(simplified).data();
}

}  // namespace kibo::i18n

#define KT(s) ::kibo::i18n::Tr(s)
