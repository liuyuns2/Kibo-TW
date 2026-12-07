#pragma once
#include <Windows.h>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>
#include "kibo/log.hpp"

namespace kibo {
class RenderBridge;
class TelemetryClient;
class Application final {
public:
    explicit Application(const std::filesystem::path& runtime_root);
    ~Application();
    Application(const Application&) = delete;
    Application& operator=(const Application&) = delete;
    bool Bind(HMODULE game_assembly, std::string& error);
    void OnGameFrame();
    void Draw();
    void WorkerTick();
    bool Ready() const noexcept;
    void RequestStop() noexcept;
    bool Stopped() const noexcept;
    std::string LastError() const;
    std::string DetectedClientRegion() const;
    void SetLogSink(LogSink sink) noexcept;
    void SetStopHandler(void (*handler)(void*), void* context);
    void SetRenderer(RenderBridge* renderer) noexcept;
    void SetTelemetry(TelemetryClient* telemetry) noexcept;
    void ObserveTelemetryFeature(std::string_view feature_id) noexcept;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
