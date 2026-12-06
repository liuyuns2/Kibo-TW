#pragma once
#include "kibo/il2cpp.hpp"
#include <string>
#include <string_view>

namespace kibo {
class LuaBridge final {
public:
    bool Bind(Il2cpp& api, std::string& error);
    bool Ready(std::string& error) const;
    bool Evaluate(std::string_view source, std::string& result, std::string& error) const;
private:
    Il2cpp* api_{};
    const void* is_started_{};
    const void* do_string_{};
};
}
