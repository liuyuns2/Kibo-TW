// A same-process overlay presenting first must never become Kibo's render/input owner.
// Exercise the real Win32 windows, DXGI hooks and RenderBridge; no game injection.
#include "kibo/render.hpp"
#include <Windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <iostream>
#include <stdexcept>

namespace {
using Microsoft::WRL::ComPtr;

void Check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

struct RenderWindow {
    const wchar_t* class_name;
    HWND window{};
    ComPtr<IDXGISwapChain> swap;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;

    explicit RenderWindow(const wchar_t* name) : class_name(name) {
        const auto instance = GetModuleHandleW(nullptr);
        WNDCLASSEXW cls{};
        cls.cbSize = sizeof(cls);
        cls.lpfnWndProc = DefWindowProcW;
        cls.hInstance = instance;
        cls.lpszClassName = class_name;
        Check(RegisterClassExW(&cls) != 0, "register fixture window class");
        window = CreateWindowExW(0, class_name, L"Kibo render regression", WS_OVERLAPPEDWINDOW,
            0, 0, 320, 240, nullptr, nullptr, instance, nullptr);
        Check(window != nullptr, "create fixture window");
        DXGI_SWAP_CHAIN_DESC desc{};
        desc.BufferDesc.Width = 320;
        desc.BufferDesc.Height = 240;
        desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount = 2;
        desc.OutputWindow = window;
        desc.Windowed = TRUE;
        desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
        Check(SUCCEEDED(D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE,
            nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &desc, swap.GetAddressOf(),
            device.GetAddressOf(), nullptr, context.GetAddressOf())), "create real DXGI swap chain");
    }
    ~RenderWindow() {
        swap.Reset();
        context.Reset();
        device.Reset();
        if (window) DestroyWindow(window);
        UnregisterClassW(class_name, GetModuleHandleW(nullptr));
    }
    LONG_PTR Procedure() const { return GetWindowLongPtrW(window, GWLP_WNDPROC); }
    void Present(bool present1) {
        if (present1) {
            ComPtr<IDXGISwapChain1> extended;
            Check(SUCCEEDED(swap.As(&extended)), "query Present1 interface");
            DXGI_PRESENT_PARAMETERS params{};
            Check(SUCCEEDED(extended->Present1(0, 0, &params)), "Present1 succeeds");
        } else Check(SUCCEEDED(swap->Present(0, 0)), "Present succeeds");
    }
};

struct Callbacks {
    unsigned draws{}, ticks{};
    DWORD game_thread{};
    static void Draw(void* context) { ++static_cast<Callbacks*>(context)->draws; }
    static void Tick(void* context) {
        auto& self = *static_cast<Callbacks*>(context);
        ++self.ticks;
        self.game_thread = GetCurrentThreadId();
    }
};

void Pump() {
    MSG message{};
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
}

void Run(bool overlay_first, bool present1) {
    RenderWindow game(L"UnityWndClass");
    RenderWindow overlay(L"CabbirdPluginPlatformWindow");
    RenderWindow other(L"KiboUnrelatedRenderWindow");
    const auto game_proc = game.Procedure();
    const auto overlay_proc = overlay.Procedure();
    const auto other_proc = other.Procedure();
    Callbacks callbacks;
    kibo::RenderBridge bridge;
    bridge.SetMenuVisible(false);
    std::string error;
    Check(bridge.Start(&Callbacks::Tick, &Callbacks::Draw, &callbacks, error), error.c_str());

    if (overlay_first) {
        overlay.Present(present1);
        Check(!bridge.WindowReady(), "Cabbird's first Present must not bind Kibo");
        other.Present(present1);
        Check(!bridge.WindowReady(), "an unrelated same-process window must not bind Kibo");
        Pump();
        Check(callbacks.draws == 0 && callbacks.ticks == 0, "ignored windows must not run Kibo callbacks");
    }
    game.Present(present1);
    Pump();
    Check(bridge.WindowReady(), "Unity's swap chain must bind Kibo");
    Check(callbacks.draws == 1 && callbacks.ticks == 1, "Unity must receive draw and game callbacks");
    Check(callbacks.game_thread == GetCurrentThreadId(), "game work must run on Unity window owner");
    Check(game.Procedure() != game_proc, "Kibo input must attach to Unity window");

    overlay.Present(present1);
    other.Present(present1);
    Pump();
    Check(callbacks.draws == 1 && callbacks.ticks == 1, "overlay frames must not drive Kibo");
    Check(overlay.Procedure() == overlay_proc && other.Procedure() == other_proc,
        "Kibo must leave other window input procedures unchanged");
    Check(SUCCEEDED(game.swap->ResizeBuffers(0, 400, 300, DXGI_FORMAT_UNKNOWN, 0)), "resize game buffers");
    game.Present(present1);
    Pump();
    Check(callbacks.draws == 2 && callbacks.ticks == 2, "Unity rendering must survive resize");
    bridge.Stop();
    Check(game.Procedure() == game_proc, "Stop must restore Unity input procedure");
    std::cout << "PASS " << (overlay_first ? "overlay-first " : "game-first ")
              << (present1 ? "Present1" : "Present") << '\n';
}
}

int main() {
    try {
        for (bool present1 : {false, true})
            for (bool overlay_first : {true, false}) Run(overlay_first, present1);
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "FAIL: " << error.what() << '\n';
        return 1;
    }
}
