#pragma once
struct ID3D11Device;
struct ID3D11ShaderResourceView;

namespace kibo {
// Creates one render-device-owned texture from the bundled, unmodified PNG.
// The caller owns the returned reference; nullptr permits the text fallback.
ID3D11ShaderResourceView* CreateProductIcon(ID3D11Device* device) noexcept;
}
