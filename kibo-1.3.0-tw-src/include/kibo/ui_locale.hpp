#pragma once
#include <Windows.h>
#include <array>
#include <string_view>

namespace kibo::i18n {

inline bool LocaleStartsWith(std::string_view text, std::string_view prefix) noexcept {
    if (text.size() < prefix.size()) return false;
    for (std::size_t i = 0; i < prefix.size(); ++i) {
        const auto lower = [](char c) { return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c; };
        if (lower(text[i]) != lower(prefix[i])) return false;
    }
    return true;
}

// Shared by the launcher and injected Core so Auto resolves to the same language.
inline std::string_view ResolveUiLanguage(
    std::string_view preference, std::string_view windows_locale) noexcept {
    if (preference == "zh-TW" || preference == "zh-CN" || preference == "en-US") return preference;
    if (preference != "auto") return "en-US";
    if ((windows_locale.size() == 5 &&
            (LocaleStartsWith(windows_locale, "zh-TW") || LocaleStartsWith(windows_locale, "zh-HK") ||
             LocaleStartsWith(windows_locale, "zh-MO"))) || LocaleStartsWith(windows_locale, "zh-Hant"))
        return "zh-TW";
    if ((windows_locale.size() == 5 &&
            (LocaleStartsWith(windows_locale, "zh-CN") || LocaleStartsWith(windows_locale, "zh-SG"))) ||
        LocaleStartsWith(windows_locale, "zh-Hans")) return "zh-CN";
    return "en-US";
}

struct UserUiLanguage {
    std::string_view name;
    bool query_failed{};
};

inline UserUiLanguage ResolveUserUiLanguage(std::string_view preference) noexcept {
    if (preference != "auto") return {ResolveUiLanguage(preference, {})};
    std::array<wchar_t, LOCALE_NAME_MAX_LENGTH> locale{};
    const int length = GetUserDefaultLocaleName(locale.data(), static_cast<int>(locale.size()));
    if (length <= 1) return {"en-US", true};
    std::array<char, LOCALE_NAME_MAX_LENGTH * 3> utf8{};
    const int count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, locale.data(), length - 1,
        utf8.data(), static_cast<int>(utf8.size()), nullptr, nullptr);
    if (count <= 0) return {"en-US", true};
    return {ResolveUiLanguage("auto", {utf8.data(), static_cast<std::size_t>(count)})};
}

}  // namespace kibo::i18n
