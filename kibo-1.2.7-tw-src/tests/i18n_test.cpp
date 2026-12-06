#include "cabbird/i18n.hpp"
#include "kibo/kibo_i18n.hpp"
#include "kibo/menu.hpp"
#include "kibo/telemetry.hpp"
#include <Windows.h>
#include <imgui_internal.h>
#include <nlohmann/json.hpp>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <vector>

namespace {
void Require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

std::vector<unsigned char> ReadFont(const std::filesystem::path& path) {
    std::ifstream input(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
}
}

int main() {
    const std::filesystem::path source{KIBO_TEST_SOURCE_DIR};
    const auto fixture = std::filesystem::temp_directory_path() /
        (L"kibo-i18n-" + std::to_wstring(GetCurrentProcessId()));
    const auto runtime = fixture / L"Kibo";
    try {
        std::filesystem::create_directories(runtime);
        const auto load_language = [&](const char* language) {
            // Use the same parent-directory configuration discovery as a mapped Core.
            std::ofstream output(fixture / L"KiboLauncher.json");
            output << nlohmann::json{{"language", language}, {"telemetry", {{"enabled", false}}}};
            output.close();
            return kibo::LoadTelemetryOptions(runtime);
        };
        Require(load_language("zh-TW").language == "zh-TW", "Core lost the Traditional telemetry locale");
        Require(std::string_view(KT("全角色解锁")) == "全角色解鎖", "Traditional Core labels were not selected");
        Require(std::string_view(KT("点亮全图迷雾")) == "點亮全圖迷霧", "Traditional world labels were not selected");
        Require(load_language("zh-CN").language == "zh-CN", "Simplified telemetry locale changed");
        Require(std::string_view(KT("全角色解锁")) == "全角色解锁", "Simplified Core text changed");
        Require(load_language("en-US").language == "en-US", "English telemetry locale changed");
        Require(std::string_view(KT("全角色解锁")) == "全角色解锁", "Core English fallback must stay Simplified");
        Require(load_language("unsupported").language == "en-US", "Unknown language fallback differs from the launcher");
        Require(std::string_view(KT("全角色解锁")) == "全角色解锁", "Unknown Core locale must stay Simplified");
        const auto automatic = cabbird::ResolveUserLocale(cabbird::LanguagePreference::Auto);
        Require(load_language("auto").language == cabbird::LocaleName(automatic.locale),
            "Launcher and Core resolve Auto differently");
        for (const auto name : {"zh-TW", "zh-HK", "zh-MO", "zh-Hant-TW", "ZH-hAnT"})
            Require(cabbird::ResolveLocale(cabbird::LanguagePreference::Auto, name) == cabbird::Locale::ZhTw,
                "Auto did not recognize a Traditional Windows locale");
        Require(cabbird::ResolveLocale(cabbird::LanguagePreference::Auto, "ja-JP") == cabbird::Locale::EnUs,
            "Japanese Windows locale changed its existing fallback");
        Require(cabbird::LanguagePreferenceName(cabbird::ParseLanguagePreference("zh-TW").preference) == "zh-TW",
            "Saved Traditional preference cannot round-trip");
        const auto catalog = cabbird::LoadHostCatalog(cabbird::Locale::ZhTw, source / "launcher/locales/host");
        Require(catalog.translator && !catalog.used_english_fallback && catalog.diagnostics.empty(),
            "The production Traditional catalog failed validation");
        Require(catalog.translator->Text(cabbird::MessageId::SettingsTraditionalChinese) == "繁體中文",
            "Traditional language option is unavailable");

        ImGui::CreateContext();
        char label[1024];
        kibo::i18n::SetLocaleFromName("zh-CN");
        const auto simplified_id = ImHashStr(kibo::menu::DisplayLabel("应用", label));
        kibo::i18n::SetLocaleFromName("zh-TW");
        const auto* translated = kibo::menu::DisplayLabel("应用", label);
        Require(std::string_view(translated).starts_with("應用###"), "Button text did not change script");
        Require(ImHashStr(translated) == simplified_id, "Changing language changed the ImGui control ID");
        for (const auto* internal : {"##card", "tp##123", "A###shared"})
            Require(ImHashStr(kibo::menu::DisplayLabel(internal, label)) == ImHashStr(internal),
                "Translating a control changed its explicit ImGui ID");

        auto cjk = ReadFont(source / "launcher/assets/fonts/NotoSansCJKsc-Regular.ttf");
        auto rounded = ReadFont(source / "assets/fonts/jf-openhuninn.ttf");
        Require(!cjk.empty() && !rounded.empty(), "Font sources are missing");
        kibo::menu::InstallFonts(cjk.data(), static_cast<int>(cjk.size()), 2.0f,
            rounded.data(), static_cast<int>(rounded.size()));
        Require(ImGui::GetIO().Fonts->Build(), "Traditional font atlas could not be built");
        auto* font = ImGui::GetIO().FontDefault;
        for (const ImWchar glyph : {ImWchar(0x9AD4), ImWchar(0x9583), ImWchar(0x3042), ImWchar(0x30AB)})
            Require(font && font->FindGlyphNoFallback(glyph), "Traditional/Japanese glyph coverage regressed");
        const int traditional_glyph_count = font->Glyphs.Size;
        ImGui::GetIO().Fonts->Clear();
        kibo::i18n::SetLocaleFromName("zh-CN");
        kibo::menu::InstallFonts(cjk.data(), static_cast<int>(cjk.size()), 2.0f,
            rounded.data(), static_cast<int>(rounded.size()));
        Require(ImGui::GetIO().Fonts->Build(), "Simplified font atlas could not be built");
        Require(ImGui::GetIO().FontDefault->Glyphs.Size < traditional_glyph_count,
            "Simplified mode unnecessarily bakes the Traditional glyph set");
        ImGui::DestroyContext();
        std::filesystem::remove(fixture / L"KiboLauncher.json");
        std::filesystem::remove(runtime);
        std::filesystem::remove(fixture);
        std::cout << "Language startup, production catalog, stable control IDs and CJK fonts passed\n";
        return 0;
    } catch (const std::exception& error) {
        if (ImGui::GetCurrentContext()) ImGui::DestroyContext();
        std::cerr << error.what() << '\n';
        return 1;
    }
}
