#pragma once
#include <string>
#include <string_view>
namespace kibo { class Il2cpp; class LuaBridge; }
namespace kibo::pickup {
bool Initialize(Il2cpp&, LuaBridge&, std::string& error);
bool Set(std::string_view key, double value, std::string& error);
bool Action(std::string_view key, std::string& error);
void Tick();
bool Stop(std::string& error);
bool Available(std::string_view key);
std::string Reason(std::string_view key);
}
