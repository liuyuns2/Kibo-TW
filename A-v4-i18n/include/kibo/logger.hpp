#pragma once
#include "kibo/log.hpp"
#include <Windows.h>
#include <atomic>
#include <cstdint>
#include <deque>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>

namespace kibo {
// Producers only enqueue bounded native records; the lifecycle worker owns IO.
class Logger final {
public:
    void Initialize(const std::filesystem::path& directory) noexcept;
    void Write(LogLevel level, std::string_view message) noexcept;
    void Flush(bool force = false) noexcept;
    LogSink Sink() noexcept;
private:
    struct Record { SYSTEMTIME time{}; LogLevel level{}; std::string message; };
    struct Recent { LogLevel level{}; std::string message; ULONGLONG time{}; };
    std::mutex mutex_;
    std::deque<Record> pending_;
    std::deque<Recent> recent_;
    ULONGLONG window_{}, next_flush_{};
    unsigned accepted_{};
    std::atomic_bool enabled_{};
    std::filesystem::path path_;
    std::ofstream file_;
    std::uintmax_t bytes_{};
    bool Open();
    bool Rotate();
};
}
