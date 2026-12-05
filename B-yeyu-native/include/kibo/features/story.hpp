#pragma once
#include <string>
#include <string_view>
namespace kibo { class Il2cpp; class LuaBridge; }
namespace kibo::story {
struct StatusSnapshot {
    bool available{}, playing{}, bulk{}, skippable{}, paused{}, branch{};
    bool tutorial_known{}, tutorial{}, guide{}, guide_pending{};
    int state{}, fragment_kind{}, tutorial_closed{}, guide_skipped{};
    unsigned skipped{};
    double stuck_seconds{-1}; // Unknown when the required idle-state metadata is unavailable.
    std::string text, error;
};
// Game thread only. The returned value owns native data and may be published to Render.
StatusSnapshot ReadSnapshot();
bool Initialize(Il2cpp&, std::string& error);
bool Initialize(Il2cpp&, LuaBridge&, std::string& error);
bool Set(std::string_view key, double value, std::string& error);
bool Action(std::string_view key, std::string& error);
void Tick();
bool Stop(std::string& error);
bool Available(std::string_view key);
std::string Reason(std::string_view key);
}
