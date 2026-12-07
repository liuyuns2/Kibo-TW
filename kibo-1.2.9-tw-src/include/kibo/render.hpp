#pragma once
#include "kibo/hotkeys.hpp"
#include "kibo/log.hpp"
#include <filesystem>
#include <memory>
#include <string>

namespace kibo {
// Start and Stop belong to the lifecycle thread. Callbacks must not call Stop.
// The game callback runs on the swap-chain window's owning thread; draw runs
// inside an ImGui frame on the presenting thread, including when the menu hides.
class RenderBridge final {
public:
    RenderBridge();
    ~RenderBridge();
    RenderBridge(const RenderBridge&) = delete;
    RenderBridge& operator=(const RenderBridge&) = delete;

    bool Start(void (*game_callback)(void*), void (*draw_callback)(void*),
               void* context, std::string& error);
    void Stop() noexcept;
    // Worker-safe: samples the shared menu key edge, then posts owner work.
    void WakeGameThread() noexcept;
    bool WindowReady() const noexcept;
    void SetMenuVisible(bool visible) noexcept;
    bool MenuVisible() const noexcept;
    // Menu ownership persists across focus loss until it closes or rendering stops.
    bool MenuOwnsInput() const noexcept;
    void SetMenuBinding(const hotkeys::Binding& binding) noexcept;
    void SetLogSink(LogSink sink) noexcept;
    // Set before Start; manual-mapped images cannot resolve their module path.
    void SetAssetRoot(const std::filesystem::path& runtime_root);

private:
    struct State;
    std::unique_ptr<State> state_;
};
}
