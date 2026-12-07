#include "kibo/product_icon.hpp"
#include "embedded_icon.hpp"
#include <Windows.h>
#include <d3d11.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <filesystem>
#include <fstream>
#include <vector>

namespace kibo {
namespace {
ID3D11ShaderResourceView* CreateIconFromMemory(ID3D11Device* device, const BYTE* bytes, DWORD length) noexcept {
    if (!device) return nullptr;
    try {
        struct Apartment {
            HRESULT result{CoInitializeEx(nullptr, COINIT_MULTITHREADED)};
            ~Apartment() { if (SUCCEEDED(result)) CoUninitialize(); }
        } apartment;
        if (FAILED(apartment.result) && apartment.result != RPC_E_CHANGED_MODE) return nullptr;
        using Microsoft::WRL::ComPtr;
        ComPtr<IWICImagingFactory> factory;
        if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&factory)))) return nullptr;
        ComPtr<IWICStream> stream;
        if (FAILED(factory->CreateStream(&stream)) || FAILED(stream->InitializeFromMemory(
            const_cast<BYTE*>(bytes), length))) return nullptr;
        ComPtr<IWICBitmapDecoder> decoder;
        if (FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder))) return nullptr;
        ComPtr<IWICBitmapFrameDecode> frame;
        if (FAILED(decoder->GetFrame(0, &frame))) return nullptr;
        UINT width{}, height{};
        if (FAILED(frame->GetSize(&width, &height)) || !width || !height) return nullptr;
        ComPtr<IWICFormatConverter> converter;
        if (FAILED(factory->CreateFormatConverter(&converter)) || FAILED(converter->Initialize(frame.Get(),
            GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom))) return nullptr;
        const UINT stride = width * 4;
        std::vector<BYTE> pixels(static_cast<std::size_t>(stride) * height);
        if (FAILED(converter->CopyPixels(nullptr, stride, static_cast<UINT>(pixels.size()), pixels.data()))) return nullptr;
        D3D11_TEXTURE2D_DESC description{};
        description.Width = width; description.Height = height;
        description.MipLevels = description.ArraySize = description.SampleDesc.Count = 1;
        description.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        description.Usage = D3D11_USAGE_IMMUTABLE;
        description.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        D3D11_SUBRESOURCE_DATA data{pixels.data(), stride, 0};
        ComPtr<ID3D11Texture2D> texture;
        if (FAILED(device->CreateTexture2D(&description, &data, &texture))) return nullptr;
        ComPtr<ID3D11ShaderResourceView> view;
        if (FAILED(device->CreateShaderResourceView(texture.Get(), nullptr, &view))) return nullptr;
        return view.Detach();
    } catch (...) { return nullptr; }
}
}

ID3D11ShaderResourceView* CreateProductIcon(ID3D11Device* device) noexcept {
    return CreateIconFromMemory(device, assets::logo_png, static_cast<DWORD>(sizeof(assets::logo_png)));
}

ID3D11ShaderResourceView* CreateIconFromFile(ID3D11Device* device, const wchar_t* path) noexcept {
    if (!device || !path) return nullptr;
    try {
        // Decode through the same memory stream as the logo: filename decoding
        // proved unreliable on the hooked render thread in the TW icon patch.
        std::ifstream file{std::filesystem::path(path), std::ios::binary | std::ios::ate};
        const std::streamoff length = file.tellg();
        if (!file || length <= 0 || length > (64ll << 20)) return nullptr;
        std::vector<BYTE> bytes(static_cast<std::size_t>(length));
        if (!file.seekg(0).read(reinterpret_cast<char*>(bytes.data()), length)) return nullptr;
        return CreateIconFromMemory(device, bytes.data(), static_cast<DWORD>(bytes.size()));
    } catch (...) { return nullptr; }
}
}
