#pragma once
#include <string>

namespace kibo { class Il2cpp; }
namespace kibo::menu_input {
// Request only publishes menu ownership; safe on Render/window threads.
void Request(bool blocked) noexcept;
// All managed/native game operations and hook lifecycle run on Game.
bool Tick(const Il2cpp& api, bool blocked, std::string& error);
bool Stop(std::string& error);
bool Blocked() noexcept;
// Full-reset latch (defined in menu_input_guard.cpp; PR#21 omitted these decls).
bool ConsumeFullReset() noexcept;
void RequestFullReset() noexcept;
}
