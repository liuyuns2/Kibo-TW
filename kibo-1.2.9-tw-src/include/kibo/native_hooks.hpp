#pragma once
#include <atomic>
#include <array>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

namespace kibo {
class Il2cpp;
// Individual hooks use MinHook's decoded trampolines. The owner must disable and
// drain every callback before Remove, and must outlive all callback invocations.
class NativeHook final {
public:
    NativeHook() = default;
    NativeHook(const NativeHook&) = delete;
    NativeHook& operator=(const NativeHook&) = delete;
    bool Install(void* target, void* detour, void** original, std::string& error);
    bool Disable(std::string& error);
    bool Remove(std::string& error);
    bool Installed() const noexcept { return target_ != nullptr; }
    bool Enabled() const noexcept { return enabled_; }
private:
    void* target_{};
    bool enabled_{};
};

// Same disable -> drain callbacks -> remove contract as NativeHook. Interpreted
// methods replace their verified pointer slots; AOT methods use MinHook.
// Even a failed install may own slots if rollback needs another cleanup attempt.
class MethodHook final {
public:
    MethodHook() = default;
    ~MethodHook();
    MethodHook(const MethodHook&) = delete;
    MethodHook& operator=(const MethodHook&) = delete;
    bool Install(const Il2cpp& api, const void* method, void* detour, void** original, std::string& error);
    bool Disable(std::string& error);
    bool Remove(std::string& error);
    bool Installed() const noexcept { return method_ != nullptr || native_.Installed(); }
    // Game thread only. Replaces reset slots only while their original function
    // and exact MethodInfo ownership still match the installed hook.
    bool Refresh(std::string& error);
    static bool RefreshAll(const Il2cpp& api, std::string& error);
    bool Healthy() const noexcept { return healthy_.load(std::memory_order_acquire); }
    // An AOT call site may omit an unused hidden MethodInfo argument. Only the
    // per-method interpreter route requires this trailing value for identity.
    bool MatchesMethod(const void* method) const noexcept {
        return !interpreted_.load(std::memory_order_acquire) || (method && method == method_);
    }
    std::string CoverageError() const;
private:
    struct Slot {
        void** address{};
        void* original{};
        bool patched{};
        unsigned long restore_protection{};
    };
    bool Exchange(Slot& slot, void* expected, void* desired, bool installing, std::string& error);
    bool RestoreSlots(std::string& error);
    void SetCoverage(bool healthy, const std::string& error);
    void Register();
    void Unregister();
    NativeHook native_;
    std::vector<Slot> slots_;
    const void* method_{};
    const void* declaring_class_{};
    const Il2cpp* api_{};
    void* entry_{};
    void* detour_{};
    void* trampoline_{};
    std::array<std::uint8_t, 16> native_patch_{};
    std::size_t native_patch_size_{};
    std::uint64_t refresh_count_{}, refresh_failures_{};
    bool active_{};
    bool registered_{};
    std::atomic_bool healthy_{true};
    std::atomic_bool interpreted_{true};
    mutable std::mutex coverage_mutex_;
    std::string coverage_error_;
};
}
