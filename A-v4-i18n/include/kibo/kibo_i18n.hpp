// Core 遊戲內 i18n：以繁體字面值為鍵，zh-CN 時查表回傳簡體；zh-TW 直接回傳原字。
// 預設 ZhTw；由啟動器語言透過 settings 覆寫（見 SetLocaleFromName）。
#pragma once
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include "kibo/kibo_i18n_table.inc"

namespace kibo::i18n {

enum class Locale { ZhTw, ZhCn };
inline Locale g_locale = Locale::ZhTw;

inline void SetLocale(Locale l) noexcept { g_locale = l; }

// 接受啟動器語言字串（zh-TW / zh-CN / en-US…）。英文與未知一律回退 zh-CN（簡體，貼近上游）。
inline void SetLocaleFromName(std::string_view name) noexcept {
    // TW 專版：預設繁體，只有「明確簡中」才切簡體；auto/en-US/空值/未知一律繁體，
    // 避免啟動器依系統地區把 language 改寫成 auto 等值時，遊戲內文案誤顯簡體。
    g_locale = (name == "zh-CN" || name == "zh-Hans" || name == "zh-CN.UTF-8" || name == "zh-Hans-CN") ? Locale::ZhCn : Locale::ZhTw;
}

// 繁體字面值 -> 目前語言字串。zh-TW 直接回原指標（零成本）；zh-CN 查表。
inline const char* Tr(const char* trad) {
    if (g_locale == Locale::ZhTw) return trad;
    static const std::unordered_map<std::string_view, const char*> map = [] {
        std::unordered_map<std::string_view, const char*> m;
        m.reserve(kTradToSimp.size());
        for (const auto& p : kTradToSimp) m.emplace(std::string_view(p.first), p.second);
        return m;
    }();
    const auto it = map.find(std::string_view(trad));
    return it != map.end() ? it->second : trad;
}

}  // namespace kibo::i18n

// 包裹遊戲內顯示用繁體字面值。
#define KT(s) ::kibo::i18n::Tr(s)
