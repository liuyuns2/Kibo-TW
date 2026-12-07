# Kibo-TW — 繁體中文（台服）整合版 Kibo

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![based on CabbirdAP/Kibo](https://img.shields.io/badge/based%20on-CabbirdAP%2FKibo-informational)](https://github.com/CabbirdAP/Kibo)
![platform](https://img.shields.io/badge/platform-Windows%20x64-lightgrey)
![lang](https://img.shields.io/badge/UI-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-success)
[![sister repo: Cabbird-TW](https://img.shields.io/badge/sister%20repo-Cabbird--TW-ff69b4)](https://github.com/liuyuns2/Cabbird-TW)

本仓库是 [Cabbird Team — Kibo](https://github.com/CabbirdAP/Kibo)（《蓝色星原：旅谣》开源辅助工具）的**繁体中文（台服）整合版**，由 liuyuns2 整合。
上游与本仓库均采用 **AGPL-3.0-only**（见 `LICENSE`）。本仓库为修改/衍生作品，依 AGPL 要求公开完整源码。

## 版本结构（现行线 + 历史变体）

**现行线：`kibo-1.2.9-tw-src/`**（基于上游 [CarolBcsi/Kibo](https://github.com/CarolBcsi/Kibo) 的 **Kibo v1.2.9** 源码；CarolBcsi/Kibo 为 CabbirdAP/Kibo 的维护分支＝2572769996 维护线，源码现已公开）。上游 **已吸收本整合早期的 i18n 框架**（`kibo_i18n_table.inc` 注释写明 adapted from the Taiwan integration），因此现行线相对官方 v1.2.9 的改动（`patches/Kibo-1.2.9-TW-繁中化.patch`）**只剩增量在地化**。详见下方「1.2.9 现行线」。预编译：`prebuilt/1.2.9/Kibo.Core.dll`。

> 上一版 1.2.7 保留可复原：补丁 `patches/Kibo-1.2.7-TW-繁中化.patch` ＋ 预编译 `prebuilt/1.2.7/Kibo.Core.dll`（对官方 1.2.7 套用）。1.2.6 亦保留。

**历史变体（保留备查，非现行）**：以下 A / B 为更早、基于不同捕捉底座的历史贡献（1.1.0 / 1.2.1 时期、上游尚未吸收 i18n 时的完整整合树），保留供对照，不再作为现行：

| | `A-v4-i18n/`（历史） | `B-yeyu-native/`（历史） |
|---|---|---|
| 底座 | v4 重构树（Lua 驱动捕捉/挖矿） | 夜雨 spot-capture **原生 C++** 树 |
| 多语言 | **带完整 i18n 框架**，可运行时切换（源码写繁体，zh-CN 查表显简体） | 无 i18n 框架，字符串**繁体直改**（繁体单语） |
| 挖矿 | 按夜雨算法在 wait 指令上**移植重构** | 夜雨**原生**实现 |
| 适合 | 想要**多语言能力**，看这版的 i18n | 想**贴近上游 codebase**，看这版 |

---

## 1.2.9 现行线（相对官方 v1.2.9 的改动）

源码在 `kibo-1.2.9-tw-src/`，补丁 `patches/Kibo-1.2.9-TW-繁中化.patch`（对官方 CarolBcsi/Kibo v1.2.9 干净源码 `git apply -p1`，已验证可干净套用），预编译 `prebuilt/1.2.9/Kibo.Core.dll`（6,404,096 bytes）。上游已内建 i18n 框架与大部分繁简对照，故本 delta **仍仅 7 个文件**、i18n/UI 增量 ＋ 覆盖层字体偏好，**不含多段伤害的源码改动**，也**不改 `src/lua/capture.lua`**：

> **v1.2.7 → v1.2.9 上游变更**（两版皆 bug fix，无新显示字串）：
> - **1.2.8**：修 Kibo 与 Cabbird 同开的选单快捷键冲突——Kibo 默认改用 PageUp（Cabbird 用 Insert），移除 Kibo 隐含的 Insert 选单开关，保留 End 关闭选单＋紧急释放输入。
> - **1.2.9**：修双开时 Kibo 界面被裁进 Cabbird 视窗区域——渲染器与游戏回调**只绑 Unity 游戏视窗**（`UnityWndClass`），避免同进程插件视窗抢先提交后被误绑；另新增双视窗回归测试 `tests/render_window_binding_test.cpp`（`EXCLUDE_FROM_ALL`，不进成品）。
>
> 这两版只改 `src/render.cpp`（编进 Core.dll）＋ CMakeLists（版本号＋测试目标）＋ CI；**我方 7 檔中仅 `render.cpp` 与上游重叠**，已 3-way 合并（上游视窗/快捷键修复 ＋ 我方 msjhbd 字体改动，两者不冲突）。`capture.lua` 1.2.7→1.2.9 未变，其 1.2.7 的未知图鉴状态句仍走 i18n 对照表翻译。

1. `include/kibo/kibo_i18n.hpp` — **locale 默认反转**：改成「仅明确简体（`zh-CN` / `zh-Hans` / `zh-CN.UTF-8` / `zh-Hans-CN`）才切简体，其余（含启动器写入的 `"auto"`、`zh-Hant` 等）一律繁体」，避免启动器按系统地区把 `language` 写成 `auto` 时游戏内误显简体。
2. `include/kibo/kibo_i18n_table.inc` — 对照表 **546 → 601 组**：补「大世界收集」页 44 组、星结卡卡名 10 组（含 **ID 1000009「无瑕的星结卡」**，使用者游戏实测确认）、v1.2.7 新增的「执行状态」捕捉跳过未知图鉴状态句 1 组，另 1 处值修正（「重新整理时间到」→「刷新时间到」）；按 UTF-8 字节排序、同步数组大小。
3. `include/kibo/menu.hpp` — 新增 `CardName(id)`：执行状态的星结卡格子在游戏未提供名称时，用 id 回退显示卡名（普通 / 奇特 / 珍贵 / 闪耀 / 鎏光 / 卓然 / 精美 / 出众 / 无瑕 / 幻彩 的星结卡）。另 `card_icon_ids`（`std::array<int,9>`→`<int,10>`）与 `CardRarityColor` 补 **1000009**（金阶，与鎏光 1000005 共用金框 `IM_COL32(236,190,72,255)`），使无瑕显示卡面图块＋金色稀有度框（非掉成纯文字标签）；配套新增资产 `assets/cards/1000009.png`（252×252 RGBA，运行时由 `render.cpp` 载入，不进本文本补丁，随源码树/成品提供）。
4. `src/menu_draw.inl` — 星结卡格子的标签 / 数量 / 提示改用 `displayName`（游戏名优先，回退 `CardName`，再回退 id）。
5. `src/features/catch.cpp` — 全图扫描 `points_error` 的各片段以 `KT()` 包裹，修「执行状态」页的简体残留。
6. `launcher/locales/host/zh-TW.json` — 启动器 host 繁中 38 处台湾用语校正（刷新 / 回呼 / 建置 / 配接器 / 重新载入 / 克制 / 行程 / 自订 / 背景 等）。
7. `src/render.cpp` — **覆盖层字体改微软正黑粗体 msjhbd 优先**：`LoadFont()` 字体清单改为 `msjhbd → msjh → msyhbd → msyh → simhei → simsun`（微软正黑粗体优先、雅黑粗体/各 regular fallback），覆盖层文字更粗更清楚。注：此改动只影响**游戏内覆盖层**（Core.dll 的 ImGui），不影响启动器。**v1.2.9：此檔另含上游的视窗绑定修复（只绑 `UnityWndClass`）与 1.2.8 的 Insert 快捷键移除，已与我方字体改动 3-way 合并共存。**

> **字体**：覆盖层字体现为**源码改动**（见上第 7 项，`render.cpp` 改微软正黑粗体 msjhbd 优先）；繁中成品维持**不打包** `jf-openhuninn.ttf`（粉圆）。想走粉圆再自行放入字体档即可。
> **多段伤害**：`battle.compatibility.profile.json` 与官方 1.2.6 **一致（未改）**，不在本 delta（上游已吸收）。

> 测试状态：字体 msjhbd 与 i18n/UI 各项在 **1.2.6 已游戏实测 OK**；1.2.9 相对 1.2.6 为上游 capture.lua 捕捉筛选修复（1.2.7）＋ 1 条状态句入表 ＋ 星结卡 1000009 卡名（卡名经使用者游戏实测确认）＋ 1000009 卡面图块/金框 ＋ 上游 1.2.8/1.2.9 的快捷键/双开视窗裁切修复。**双开视窗裁切修复、1000009 卡名/卡面图块显示尚未再次游戏实测**（源码 / 补丁 / DLL 三者已验证一致，补丁可 `-p1` 干净套用于官方 v1.2.9；`assets/cards/1000009.png` 随源码树/成品提供）。

---

## A / B 历史变体的改动与文件定位（历史参考）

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
- 自备 PNG（非抽游戏贴图）：`assets/cards/<id>.png`（**10 张**：1000001-1000009 ＋ 1000091）→ `src/product_icon.cpp` 用 WIC 解码成 D3D11 `Texture2D` + `ShaderResourceView` → `src/render.cpp` 载入 `menu::card_icons` → `src/menu_draw.inl` `AddImage` 绘制，缺图 fallback 文字。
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
- `prebuilt/1.2.9/Kibo.Core.dll`（现行）、`prebuilt/1.2.7/Kibo.Core.dll`、`prebuilt/1.2.6/Kibo.Core.dll`（上一版）与 `prebuilt/{A,B}/Kibo.Core.dll`（历史）为预编译产物（免编译，放入 Kibo 安装目录 `Kibo/` 替换同名文件即可）
- `patches/` 为相对上游的 git-format 补丁，便于逐项 review；现行线用 `Kibo-1.2.9-TW-繁中化.patch`（对官方 v1.2.9），`Kibo-1.2.7-TW-繁中化.patch`（对官方 v1.2.7）、`Kibo-1.2.6-TW-繁中化.patch`（对官方 1.2.6）为上一版，其余为 A/B 历史补丁

## 授权与归属
- 本仓库整体依 **AGPL-3.0-only** 授权（见 `LICENSE`），各版目录保留上游 `NOTICE` 与 `third_party/licenses/`。
- **原项目**：Cabbird Team — [Kibo](https://github.com/CabbirdAP/Kibo)
- **贡献者功能**：挖矿 / 定点捕捉 / 色框 — 夜雨（PR#21、spot-capture）、吴瞳
- **繁中整合**（i18n 框架 / 繁中语言数据 / 粉圆字体 / 台服伤害兼容）：liuyuns2
- **1.2.9 现行线**：上游（CarolBcsi/Kibo，＝2572769996 维护线）已吸收本整合的 i18n 框架；现行线为相对官方 v1.2.9 的增量在地化（对照表补充含星结卡 1000009 卡名 / 收集页 / 执行状态 / 启动器用词 / locale 默认繁体 / 覆盖层字体正黑粗体），整合：liuyuns2。基座源码作者：2572769996（Yuhua Yang）。v1.2.7→v1.2.9 上游为 bug fix（1.2.8 快捷键 PageUp/Insert、1.2.9 双开视窗 UnityWndClass 绑定），仅 render.cpp＋CMakeLists＋CI，本整合未改 capture.lua，render.cpp 已 3-way 合并。
