# Kibo-TW — 繁體中文（台服）整合版 Kibo

<<<<<<< HEAD
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![based on CabbirdAP/Kibo](https://img.shields.io/badge/based%20on-CabbirdAP%2FKibo-informational)](https://github.com/CabbirdAP/Kibo)
![platform](https://img.shields.io/badge/platform-Windows%20x64-lightgrey)
![lang](https://img.shields.io/badge/UI-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-success)
[![sister repo: Cabbird-TW](https://img.shields.io/badge/sister%20repo-Cabbird--TW-ff69b4)](https://github.com/liuyuns2/Cabbird-TW)

=======
>>>>>>> 913e603 (feat(cards): star-card face images via launcher-provided asset root)
本仓库是 [Cabbird Team — Kibo](https://github.com/CabbirdAP/Kibo)（《蓝色星原：旅谣》开源辅助工具）的**繁体中文（台服）整合版**，由 liuyuns2 整合。
上游与本仓库均采用 **AGPL-3.0-only**（见 `LICENSE`）。本仓库为修改/衍生作品，依 AGPL 要求公开完整源码。

提供 **A / B 两个版本**，一个仓库两个目录，clone 一次即可对照：

| | `A-v4-i18n/` | `B-yeyu-native/` |
|---|---|---|
| 底座 | v4 重构树（Lua 驱动捕捉/挖矿） | 夜雨 spot-capture **原生 C++** 树 |
| 多语言 | **带完整 i18n 框架**，可运行时切换（源码写繁体，zh-CN 查表显简体） | 无 i18n 框架，字符串**繁体直改**（繁体单语） |
| 挖矿 | 按夜雨算法在 wait 指令上**移植重构** | 夜雨**原生**实现 |
| 适合 | 想要**多语言能力**，看这版的 i18n | 想**贴近上游 codebase**，看这版 |

---

## 主要改动与文件定位

### 1. i18n 多语言框架【仅 A ｜本整合原创 ｜最可复用】
- `include/kibo/kibo_i18n.hpp` — `Locale` 枚举、`g_locale`、`SetLocaleFromName()`、`Tr()`、`KT()` 宏
- `include/kibo/kibo_i18n_table.inc` — **繁↔简对照表（421 组，覆盖全部 UI 字符串）**
- `src/telemetry.cpp` — 从 `KiboLauncher.json` 的 `"language"` 字段读取并调用 `SetLocaleFromName()`

做法：显示字符串用 `KT("繁体字面")` 包裹；`zh-TW` 直接返回繁体，`zh-CN` 查表返回简体。
若要走「简体 source + 外部语言档」方向，把对照表方向反过来即可，框架不动。

> 台服专版行为：`SetLocaleFromName()` **默认繁体**，仅明确 `zh-CN`/`zh-Hans` 才切简体，
> 避免启动器按系统地区把 `language` 写成 `auto` 时游戏内误显简体。

### 2. 等待期真挖矿 idleMine【基于夜雨 PR#21】
- **A**：`src/features/catch.cpp`（`RunIdleMine()`，挂在 `wait` 指令等待期）、`src/features/movement.cpp`（`CollectionTargetCleared()`、`collect_target_id`）、`src/menu_draw.inl`、`src/features/catch_catalog.json`（`catch.mineTest`）
- **B**：夜雨**原生**实现（catch.cpp 名单模式等待块内）
- 归属：算法来自 **夜雨 PR#21**（A 移植重构、B 原生）。

### 3. 定点捕捉 / 定点杀怪 / 名单模式【夜雨 spot-capture / 吴瞳】
- `src/features/catch.cpp`（mode 4/5/6）、`src/lua/capture.lua`

### 4. 星结卡色框 / 收集页【夜雨 / 吴瞳】
- `include/kibo/menu.hpp`、`src/menu_collection.cpp`、`src/lua/capture.lua`、`src/menu_draw.inl`、`include/kibo/menu_glyph_ranges.hpp`

### 4b. 星结卡卡面图【本整合，参考 2572769996/Kibo】
- 自备 PNG（非抽游戏贴图）：`assets/cards/<id>.png`（9 张）→ `src/product_icon.cpp` 用 WIC 解码成 D3D11 `Texture2D` + `ShaderResourceView` → `src/render.cpp` 载入 `menu::card_icons` → `src/menu_draw.inl` `AddImage` 绘制，缺图 fallback 文字。
- **路径机制（关键）**：Core.dll 被启动器**手动映射**注入，`GetModuleFileName` 抓不到路径，故改用启动器注入时传入的 `runtime_root`（`render.SetAssetRoot()`，`src/compat/bootstrap.cpp` 调用），从 `assets/cards/` 载入。运行时卡图位于 `Kibo/assets/cards/`。

### 5. 粉圆字体 jf-openhuninn【本整合 ｜外部开源字体】
- `src/render.cpp` — 运行时优先加载 `<模块目录>/assets/fonts/jf-openhuninn.ttf`，缺失回退 msjhbd/msjh/msyhbd/msyh/simhei/simsun
- 运行时需置于 `Kibo/assets/fonts/jf-openhuninn.ttf`
- **授权**：justfont 粉圆体（jf-openhuninn），SIL Open Font License 1.1；再分发请遵循 OFL。

### 6. 台服多段伤害兼容【本整合 ｜台服专属】
- `src/features/battle.compatibility.profile.json` — 为非日服（global/cn）补一条**无 jpEvidence 的同字节 pattern**，修复台服多段伤害被日服闸门跳过失效。

### 7. UI 缩放 app.uiScale
- `src/application.cpp`（id `"app.uiScale"`）— 疊加層/菜單整体缩放。

> 测试状态：A 版游戏内**疊加層繁中已实测 OK**；两版**星结卡卡面图已实测显示 OK**；两版的**挖矿行为尚未游戏实测**。

---

## 构建
- 工具链：Visual Studio 2026 BuildTools（MSVC x64）+ CMake + Ninja，配置 `RelWithDebInfo`
- 预设见各版目录 `CMakePresets.json`；目标 `kibo_payload` → `Kibo.Core.dll`
- 依赖经 CMake FetchContent 自动拉取（minhook / nlohmann_json 等）
- `prebuilt/{A,B}/Kibo.Core.dll` 为预编译产物（免编译，放入 Kibo 安装目录 `Kibo/` 替换同名文件即可）
- `patches/` 为相对上游的 git-format 补丁，便于逐项 review

## 授权与归属
- 本仓库整体依 **AGPL-3.0-only** 授权（见 `LICENSE`），各版目录保留上游 `NOTICE` 与 `third_party/licenses/`。
- **原项目**：Cabbird Team — [Kibo](https://github.com/CabbirdAP/Kibo)
- **贡献者功能**：挖矿 / 定点捕捉 / 色框 — 夜雨（PR#21、spot-capture）、吴瞳
- **繁中整合**（i18n 框架 / 繁中语言数据 / 粉圆字体 / 台服伤害兼容）：liuyuns2
