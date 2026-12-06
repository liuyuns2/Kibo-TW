#pragma once
#include <filesystem>
#include <string>
#include <string_view>
#include <vector>
namespace kibo { class Il2cpp; class LuaBridge; }
namespace kibo::world_puzzle {
struct UnitSnapshot {
    int id{}, worldmap_id{}, type{};
    double x{}, y{}, z{}, distance{};
    bool running{}, finished{}, rewards_claimed{}, settling{}, eligible{};
    std::string name, status;
};
struct PuzzleSnapshot {
    bool available{}, blocked{}, items_known{};
    int pending_id{};
    std::vector<UnitSnapshot> items;
    std::string error;
};
// Game thread only: no managed objects or metadata pointers escape in the result.
PuzzleSnapshot ReadSnapshot();
// Game thread only. action is "solve" or "claim"; id is a playable ID, not a world-map ID.
bool ActionForUnit(std::string_view action, int id, std::string& error);
// Worker: prepares immutable compatibility data before Game initialization.
bool LoadProfile(const std::filesystem::path& path, std::string& error);
// Game domain only. Settings are persisted by the application.
bool Initialize(Il2cpp& api, std::string& error);
bool Initialize(Il2cpp& api, LuaBridge& lua, std::string& error);
bool Owns(std::string_view key);
bool Available(std::string_view key);
std::string Reason(std::string_view key);
bool Set(std::string_view key, double value, std::string& error);
bool Action(std::string_view key, std::string& error);
void Tick();
bool Stop(std::string& error);
}
