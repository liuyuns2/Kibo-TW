#pragma once
#include <filesystem>
#include <string>
#include <string_view>
namespace kibo { class Il2cpp; namespace battle {
// LoadProfile is Worker-only, before Initialize; all remaining calls are Game-only.
bool LoadProfile(const std::filesystem::path& path, std::string& error);
bool Initialize(Il2cpp& api, std::string& error);
bool Set(std::string_view key, double value, std::string& error);
bool Action(std::string_view key, std::string& error);
void Tick();
bool Stop(std::string& error);
bool Available(std::string_view key);
std::string Reason(std::string_view key);
}}
