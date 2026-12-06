#pragma once
#include <string_view>

namespace kibo {
enum class LogLevel { info, warning, error };

struct LogSink {
    using Callback = void (*)(void*, LogLevel, std::string_view) noexcept;
    Callback callback{};
    void* context{};
    void operator()(LogLevel level, std::string_view message) const noexcept {
        if (callback) callback(context, level, message);
    }
};
}
