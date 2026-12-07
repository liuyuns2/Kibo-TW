#pragma once
#include <filesystem>
#include <map>
#include <string>
#include <variant>

namespace kibo {
using SettingValue = std::variant<bool, double, std::string>;
using SettingValues = std::map<std::string, SettingValue, std::less<>>;

class Settings final {
public:
    static bool Load(const std::filesystem::path& path, SettingValues& values, std::string& error);
    static bool Save(const std::filesystem::path& path, const SettingValues& values, std::string& error);
};
}
