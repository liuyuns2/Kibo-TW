# Kibo-TW — 繁體中文（台服）整合版 Kibo

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![based on CabbirdAP/Kibo](https://img.shields.io/badge/based%20on-CabbirdAP%2FKibo-informational)](https://github.com/CabbirdAP/Kibo)
![platform](https://img.shields.io/badge/platform-Windows%20x64-lightgrey)
![lang](https://img.shields.io/badge/UI-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-success)
![servers](https://img.shields.io/badge/%E4%BC%BA%E6%9C%8D-%E5%9C%8B%E9%9A%9B%2F%E6%97%A5%2F%E9%99%B8%20%E9%80%9A%E7%94%A8-brightgreen)
[![sister repo: Cabbird-TW](https://img.shields.io/badge/sister%20repo-Cabbird--TW-ff69b4)](https://github.com/liuyuns2/Cabbird-TW)

**Kibo（奇波）是《藍色星原：旅謠》的遊戲內工具**，提供中文選單，把戰鬥、移動、傳送、探索、外觀、家園等功能收在同一個介面裡。這裡是由 **liuyuns2** 維護的 **繁體中文（台灣用語）整合版**。

> 🀄 **介面全繁體**，台灣用語校正過。
> 🌏 **三服通用**：國際服（台港澳）／日服／陸服都能用，啟動器裡選對應客戶端即可；介面語言不受伺服器影響。
> 🧩 可和姊妹作 **[Cabbird-TW](https://github.com/liuyuns2/Cabbird-TW)** 同時使用（雙注入）。

---

## 📥 下載與安裝

1. 到 **[Releases](https://github.com/liuyuns2/Kibo-TW/releases)** 下載最新的 `Kibo-TC-1.2.9.zip`（完整運行包）。
2. 解壓到任意資料夾（路徑不限，但建議全英文路徑）。系統需先裝好 **Visual C++ x64 執行庫**。
3. 執行資料夾裡的 **`KiboLauncher.exe`**。
4. 在啟動器的 **啟動** 頁：
   - **選擇客戶端**（國際／日服／陸服——看你玩哪個服）；
   - **啟動器目錄** 指向官方 `launcher.exe` 所在資料夾，**遊戲目錄** 要直接含 `AzurPromilia.exe`；
   - 確認遊戲已關閉，按 **啟動並附加**，由官方啟動器正常進遊戲。
5. 進遊戲後選單預設顯示。遊戲視窗在前景時，預設 **`PageUp`** 開／關選單、**`End`** 關閉選單；熱鍵可在 **設定 → 熱鍵 → 呼出選單** 改。

> 💡 更新運行包前先關遊戲和啟動器，並備份自己的設定、皮膚記錄與傳送點（見下方「設定與資料」）。

## ✨ 功能一覽

| 分類 | 主要功能 |
| --- | --- |
| **戰鬥** | 無敵、多段攻擊、技能冷卻、能量、暴擊、怪物行為設定 |
| **移動與畫面** | 移速、自由飛行、衝刺、遊戲速度、FOV、幀率、反虛化、自訂 UID |
| **傳送與探索** | 座標傳送、地圖游標傳送、貼地、自訂傳送點、採集目標篩選、自動探索 |
| **ESP 與雷達** | 實體方框、名稱、距離、血量顯示，目標分類、距離篩選、雷達列表 |
| **本地外觀** | 主角衣櫃、角色皮膚、奇波皮膚、宿舍外觀，可儲存／還原／清空記錄 |
| **本地角色試用** | 本地角色試用，以及等級、突破、星級、品階設定 |
| **劇情** | 跳過、連續跳過、自動播放、倍速、選項處理、教學與引導處理、劇情脫困 |
| **拾取與解謎** | 分類拾取、範圍與頻率設定、附近謎題列表、單項解謎、獎勵領取 |
| **家園** | 澆水、收穫、補種、牧場收取、生產獎勵領取 |
| **實用工具** | 自動釣魚、時間與天氣設定、常用介面快捷入口 |

> **外觀與角色試用只作用在你自己的本地畫面**，記錄存在本地檔案。功能可用性看遊戲版本與當前場景，部分要進大世界／家園／宿舍才能用；選單會顯示目前可用狀態與無法啟用的原因。**遊戲更新後請用配套版本的 Core 與相容資料。**

## 🀄 繁體中文整合做了什麼

這版相對官方 Kibo v1.2.9 的在地化增量（完整 diff 見 `patches/Kibo-1.2.9-TW-繁中化.patch`）：

- **介面語言預設繁體**：只有明確简体地區（`zh-CN` 等）才切简体，其餘（含啟動器寫入的 `auto`、`zh-Hant`）一律繁體，避免被系統地區帶成简体。
- **繁中對照補強**：補「大世界收集」頁、星結卡卡名（含 **ID 1000009「無瑕的星結卡」**，遊戲實測確認）、執行狀態提示等。
- **覆蓋層字型**：改用 **微軟正黑粗體（msjhbd）優先**，遊戲內選單文字更粗更清楚。
- **啟動器用詞**：host 繁中 38 處台灣用語校正（刷新／回呼／建置／配接器／重新載入 等）。
- **三服相容**：台服多段傷害相容性修正早期已做，現已被上游吸收，現行線無需另補。

## 🧩 搭配 Cabbird 一起用（雙注入）

Kibo 可以和 **[Cabbird-TW](https://github.com/liuyuns2/Cabbird-TW)** 同時掛載。若兩者選單熱鍵相同，先到 Kibo 啟動器 **設定 → 啟動設定** 改掉 Kibo 的選單鍵（Kibo 預設 `PageUp`、Cabbird 預設 `Insert`，預設不衝突）。然後在 **啟動** 頁勾 **同時載入 Cabbird**、選 Cabbird 運行包目錄，關閉遊戲後按 **啟動並雙注入**，兩份 Core 會在同一次啟動流程裡載入。

## ⚠️ 使用前須知

- 這是**第三方遊戲工具**，請自行評估風險、自負使用責任；本專案與遊戲官方、上游團隊無隸屬關係。
- **外觀／角色試用僅本地可見**，不會改動伺服器資料。
- 遊戲每次更新都可能讓功能暫時失效，請等配套版本再用。

## 🛠️ 從源碼建置

- 工具鏈：Visual Studio 2026 BuildTools（MSVC x64）＋ CMake ＋ Ninja，組態 `RelWithDebInfo`。
- 現行線源碼在 **`kibo-1.2.9-tw-src/`**；目標 `kibo_payload` → `Kibo.Core.dll`，相依由 CMake FetchContent 自動拉取。
- 免編譯：`prebuilt/1.2.9/Kibo.Core.dll`（6,404,096 bytes）放進 Kibo 安裝目錄 `Kibo/` 覆蓋同名檔即可。上一版 `1.2.7` / `1.2.6` 與歷史變體 `A/B` 的預編譯與補丁都保留可復原。

<details>
<summary>📂 設定與資料檔（備份用）</summary>

運行目錄（標準包為 `Kibo/`）下：`kibo-settings.json`（功能開關／參數／熱鍵）、`skins.cfg`（外觀記錄）、`tp/`（自訂傳送點）、`profile/`（與 Core 配套的相容資料）。備份個人資料複製前三者即可；更新 `profile/` 時用新版提供的完整檔。匿名使用統計可在根目錄 `KiboLauncher.json` 把 `telemetry.enabled` 設 `false` 關閉。
</details>

## 📄 授權與歸屬

- 本倉庫整體依 **AGPL-3.0-only** 授權（見 [`LICENSE`](LICENSE)），各版目錄保留上游 `NOTICE` 與 `third_party/licenses/`。
- **原專案**：Cabbird Team — [Kibo](https://github.com/CabbirdAP/Kibo)（反編譯脫殼自 [ElainaAL/ElainaAP](https://github.com/ElainaAL/ElainaAP)）。
- **現行線基座**：[CarolBcsi/Kibo](https://github.com/CarolBcsi/Kibo)（＝`2572769996`／Yuhua Yang 維護線），官方已吸收本整合早期的台灣 i18n 框架。
- **功能貢獻者**：夜雨（挖礦 PR#21、定點捕捉 spot-capture）、吳瞳。
- **繁中整合**（i18n 框架／繁中語言資料／字型／台服相容）：liuyuns2。

---

## 致上游作者 ∣ Notes for upstream（简体）

> 本节用简体，写给**现行线上游**（CarolBcsi／`2572769996`）与**最初始上游**（Cabbird Team／CabbirdAP，及其反编译脱壳的来源 ElainaAL）。

这是《蓝色星原：旅谣》Kibo 的**繁体中文（台服）整合版**，仅做本地化与台服适配，欢迎整合回上游。

- **改动范围（相对官方 v1.2.9，仅 7 个文件，完整 diff 见 `patches/Kibo-1.2.9-TW-繁中化.patch`，可 `git apply -p1` 干净套用）**：
  1. `include/kibo/kibo_i18n.hpp` — locale 默认改繁体（仅明确简体才切简体，避免启动器写 `auto` 时误显简体）；
  2. `include/kibo/kibo_i18n_table.inc` — 对照表补充（大世界收集页、星结卡卡名含 **1000009「无瑕的星结卡」**、执行状态句，546→601 组）；
  3. `include/kibo/menu.hpp` — `CardName(id)` 回退卡名、`card_icon_ids`/`CardRarityColor` 补 1000009（金阶）；
  4. `src/menu_draw.inl` — 星结卡格子改用 `displayName`（游戏名优先，回退 `CardName`）；
  5. `src/features/catch.cpp` — 全图扫描 `points_error` 片段以 `KT()` 包裹，修执行状态页简体残留；
  6. `launcher/locales/host/zh-TW.json` — 启动器 host 繁中台湾用语校正；
  7. `src/render.cpp` — 覆盖层字体改微软正黑粗体 msjhbd 优先（只影响游戏内 ImGui 覆盖层）。
- 感谢上游已吸收本整合早期的 i18n 框架（`kibo_i18n_table.inc` 注释写明 adapted from the Taiwan integration）。`render.cpp` 与上游 1.2.8（快捷键 PageUp/Insert）、1.2.9（双开视窗 `UnityWndClass` 绑定）修复已 3-way 合并共存，未改 `capture.lua`。
- 依 **AGPL-3.0-only** 公开完整源码（`kibo-1.2.9-tw-src/`）。星结卡 1000009 卡面图 `assets/cards/1000009.png` 随源码树与成品提供。
- 历史变体 `A-v4-i18n/`、`B-yeyu-native/` 保留备查（基于更早的捕捉底座），其 README 为上游原文。
