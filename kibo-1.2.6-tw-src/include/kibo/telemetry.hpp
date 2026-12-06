#pragma once

#include <chrono>
#include <filesystem>
#include <memory>
#include <stop_token>
#include <string>
#include <string_view>
#include <vector>

namespace kibo {

inline constexpr wchar_t kDefaultTelemetryEndpoint[] =
    L"https://telemetry-kibo.cabbird.com/v1/collect";

struct TelemetryOptions {
    bool enabled{true};
    std::wstring endpoint{kDefaultTelemetryEndpoint};
    bool allow_loopback_http{};
    // Empty selects the per-Windows-user LocalAppData identity shared across Kibo installations.
    // Its file creation timestamp is sent as firstStartedAt (UTC, whole seconds).
    std::filesystem::path identity_file;
    // Effective UI locale ("zh-CN", "zh-TW", or "en-US").
    std::string language{"zh-CN"};
    // Game region ("cn", "global", "jp", or "unknown").
    std::string client{"unknown"};
    // Whether Kibo is configured to co-load Cabbird (dual injection).
    bool dual_cabbird{};
};

struct LauncherTelemetryUsage {
    std::string theme{"paper"};
    bool custom_background{};
    std::string client{"cn"};
    bool dual_cabbird{};
};

// Reads optional telemetry configuration from KiboLauncher.json next to runtime_root.
[[nodiscard]] TelemetryOptions LoadTelemetryOptions(
    const std::filesystem::path& runtime_root) noexcept;

// Calendar day in Asia/Shanghai (UTC+08:00), shared with Kibo-Telemetry ingestion.
[[nodiscard]] std::string TelemetryDay(std::chrono::system_clock::time_point now);

// Call on a cancellable background thread. Shares the Core UUID but uses a separate
// daily attempt marker so launcher and core are tracked independently.
void ReportLauncherUsage(const TelemetryOptions& options,
    const LauncherTelemetryUsage& usage, std::stop_token stop) noexcept;

class TelemetryClient final {
public:
    explicit TelemetryClient(TelemetryOptions options);
    ~TelemetryClient();
    TelemetryClient(const TelemetryClient&) = delete;
    TelemetryClient& operator=(const TelemetryClient&) = delete;

    // Generic feature telemetry hooks: any catalog or custom feature can report its ID here.
    void ObserveFeature(std::string_view feature_id,
        std::chrono::system_clock::time_point observed_at = std::chrono::system_clock::now()) noexcept;
    void ObserveFeatures(const std::vector<std::string>& feature_ids,
        std::chrono::system_clock::time_point observed_at = std::chrono::system_clock::now()) noexcept;

    // Updates detected game client region ("cn", "global", "jp", "unknown").
    void SetClientRegion(std::string_view client) noexcept;

    // Runs on a dedicated background thread; failures never affect runtime stability.
    void Run(std::stop_token stop) noexcept;

private:
    class Impl;
    std::unique_ptr<Impl> impl_;
};

}  // namespace kibo
