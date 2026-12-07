#pragma once
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <string_view>
#include <nlohmann/json_fwd.hpp>

namespace kibo {
// Filesystem operations run on the Game/worker side. Snapshot and Resolve only
// read this object's cache and never call the managed runtime or filesystem.
class TeleportPoints final {
public:
    struct Position { double x{}, y{}, z{}; std::int32_t scene{}; };

    explicit TeleportPoints(std::filesystem::path runtime_root);
    ~TeleportPoints();
    TeleportPoints(const TeleportPoints&) = delete;
    TeleportPoints& operator=(const TeleportPoints&) = delete;

    // Original files live in <runtime_root>/tp/*.tp. Also accepts JSON point
    // files in root/custom, and read-only JSON files directly in runtime_root.
    bool Refresh(std::string& error);
    bool Save(std::string_view name, const Position& position, std::string& error,
              std::string* saved_id = nullptr);
    bool Delete(std::string_view id, std::string& error);
    bool Resolve(std::string_view id, std::size_t point, Position& position,
                 std::string& error) const;

    // {ready,error,warnings,files:[{id,name,custom,deletable,source,format,
    //   points:[{name,x,y,z,scene}]}]}. IDs are opaque values from this snapshot.
    nlohmann::json Snapshot() const;
    static bool SafeName(std::string_view name, std::string& sanitized, std::string& error);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
