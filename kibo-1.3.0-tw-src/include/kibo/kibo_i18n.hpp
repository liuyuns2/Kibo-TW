#pragma once
#include <algorithm>
#include <string_view>
#include "kibo/kibo_i18n_table.inc"

namespace kibo::i18n {

enum class Locale { ZhCn, ZhTw };
inline Locale g_locale = Locale::ZhCn;

inline void SetLocaleFromName(std::string_view name) noexcept {
    // An explicit Traditional preference selects Traditional. English, unknown
    // and empty values keep the Simplified fallback, so untranslated text stays
    // readable and matches what the launcher resolves.
    g_locale = (name == "zh-TW" || name == "zh-HK" || name == "zh-MO" ||
                name == "zh-Hant" || name == "zh-Hant-TW")
                   ? Locale::ZhTw
                   : Locale::ZhCn;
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
