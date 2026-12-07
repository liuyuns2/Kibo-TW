# Kibo-TW — 繁體中文（台服）整合版 Kibo

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![based on CabbirdAP/Kibo](https://img.shields.io/badge/based%20on-CabbirdAP%2FKibo-informational)](https://github.com/CabbirdAP/Kibo)
![platform](https://img.shields.io/badge/platform-Windows%20x64-lightgrey)
![lang](https://img.shields.io/badge/UI-%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-success)
![servers](https://img.shields.io/badge/%E4%BC%BA%E6%9C%8D-%E5%9C%8B%E9%9A%9B%2F%E6%97%A5%2F%E9%99%B8%20%E9%80%9A%E7%94%A8-brightgreen)
[![sister repo: Cabbird-TW](https://img.shields.io/badge/sister%20repo-Cabbird--TW-ff69b4)](https://github.com/liuyuns2/Cabbird-TW)

**Kibo（奇波）是《藍色星原：旅謠》的遊戲內工具**，提供中文選單，把戰鬥、移動、傳送、探索、外觀、家園等功能收在同一個介面裡。這裡是由 **liuyuns2** 維護的 **繁體中文（台灣用語）整合版**，對應上游 **Kibo 1.3.0**。

> 🀄 **介面全繁體**，台灣用語校正過。
> 🌏 **三服通用**：國際服（台港澳）／日服／陸服都能用，啟動器裡選對應客戶端即可；介面語言不受伺服器影響。
> 🔎 **選單縮放預設 0.8**，在高解析度螢幕上選單不會過大（可於設定內 0.8–2.0 調整）。
> 🧩 可和姊妹作 **[Cabbird-TW](https://github.com/liuyuns2/Cabbird-TW)** 同時使用（雙注入）。

---

## 📥 下載與安裝

1. 到 **[Releases](https://github.com/liuyuns2/Kibo-TW/releases)** 下載最新的 `Kibo-TC-1.3.0.zip`（完整運行包）。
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

**官方 Kibo 1.3.0 已原生內建繁體中文的大部分**——i18n 框架、繁中對照表（含星結卡卡名、ID 1000009「無瑕的星結卡」）、覆蓋層字型、zh-Hant 偵測、台服多段傷害相容性修正，皆由上游吸收。相對上游 1.3.0，本整合只剩**一個源碼修正 ＋ 兩項打包層台服預設**：

- **語言回退方向修正（源碼，1 檔，見 `patches/Kibo-1.3.0-TW.patch`）**：上游 1.3.0 把 locale 預設回退方向設為**簡體**（只有明確 `zh-TW`/`zh-HK`/`zh-Hant` 系才切繁體，其餘含啟動器寫入的 `auto`／空值／`en` 一律簡體）。**遊戲內實測證實**：台服環境下覆蓋層部分文字會因此掉回簡體。本整合把 `include/kibo/kibo_i18n.hpp` 的回退**反轉回繁體預設**（只有明確簡體地區 `zh-CN`/`zh-Hans` 才切簡體，其餘一律繁體，初始預設亦為繁體），並**重新編譯 `Kibo.Core.dll`**，覆蓋層不再掉簡。`kibo-1.3.0-tw-src/` ＝上游 1.3.0 ＋ 此 1 檔修正。
- **選單縮放預設 0.8**（打包層）：`Kibo/kibo-settings.json` 預寫 `app.uiScale = 0.8`（上游新機制，範圍 0.8–2.0；預設值 1.0，本包調低以貼近舊版手感）。
- **啟動器台服預設**（打包層）：`KiboLauncher.json` 預設語言繁體中文、客戶端國際服、自動檢查更新關閉、遙測關閉（個人路徑已清空）。

## 🧩 搭配 Cabbird 一起用（雙注入）

Kibo 可以和 **[Cabbird-TW](https://github.com/liuyuns2/Cabbird-TW)** 同時掛載。若兩者選單熱鍵相同，先到 Kibo 啟動器 **設定 → 啟動設定** 改掉 Kibo 的選單鍵（Kibo 預設 `PageUp`、Cabbird 預設 `Insert`，預設不衝突）。然後在 **啟動** 頁勾 **同時載入 Cabbird**、選 Cabbird 運行包目錄，關閉遊戲後按 **啟動並雙注入**，兩份 Core 會在同一次啟動流程裡載入。

## ⚠️ 使用前須知

- 這是**第三方遊戲工具**，請自行評估風險、自負使用責任；本專案與遊戲官方、上游團隊無隸屬關係。
- **外觀／角色試用僅本地可見**，不會改動伺服器資料。
- 遊戲每次更新都可能讓功能暫時失效，請等配套版本再用。

## 🛠️ 從源碼建置

- 工具鏈：Visual Studio 2026 BuildTools（MSVC x64）＋ CMake（VS 內建）；組態 `Release`。
- 現行線源碼在 **`kibo-1.3.0-tw-src/`**（＝上游 1.3.0 ＋ `kibo_i18n.hpp` 回退反轉，見 `patches/Kibo-1.3.0-TW.patch`）；目標 `kibo_payload` → `Kibo.Core.dll`，相依由 CMake FetchContent 自動拉取。
- 免編譯：`prebuilt/1.3.0/Kibo.Core.dll`（3,422,208 bytes，本整合以 `Release` 重編、已含回退反轉、無內嵌建置路徑）放進 Kibo 安裝目錄 `Kibo/` 覆蓋同名檔即可。上一版 `1.2.9` / `1.2.7` / `1.2.6` 與歷史變體 `A/B` 的預編譯與補丁都保留可復原。

<details>
<summary>📂 設定與資料檔（備份用）</summary>

運行目錄（標準包為 `Kibo/`）下：`kibo-settings.json`（功能開關／參數／熱鍵／選單縮放）、`skins.cfg`（外觀記錄）、`tp/`（自訂傳送點）、`profile/`（與 Core 配套的相容資料）。備份個人資料複製前三者即可；更新 `profile/` 時用新版提供的完整檔。匿名使用統計可在根目錄 `KiboLauncher.json` 把 `telemetry.enabled` 設 `false` 關閉。
</details>

## 📄 授權與歸屬

- 本倉庫整體依 **AGPL-3.0-only** 授權（見 [`LICENSE`](LICENSE)），各版目錄保留上游 `NOTICE` 與 `third_party/licenses/`。
- **原專案**：Cabbird Team — [Kibo](https://github.com/CabbirdAP/Kibo)（反編譯脫殼自 [ElainaAL/ElainaAP](https://github.com/ElainaAL/ElainaAP)）。
- **現行線基座**：[CarolBcsi/Kibo](https://github.com/CarolBcsi/Kibo)（＝`2572769996`／Yuhua Yang 維護線），官方 1.3.0 已原生內建完整繁體中文。
- **功能貢獻者**：夜雨（挖礦 PR#21、定點捕捉 spot-capture）、吳瞳。
- **繁中整合**（早期 i18n 框架／繁中語言資料／字型／台服相容；均已被上游吸收）：liuyuns2。

---

## 致上游作者 ∣ Notes for upstream（简体）

> 本节用简体，写给**现行线上游**（CarolBcsi／`2572769996`）与**最初始上游**（Cabbird Team／CabbirdAP，及其反编译脱壳的来源 ElainaAL）。

这是《蓝色星原：旅谣》Kibo 的**繁体中文（台服）整合版**。

- **官方 1.3.0 已原生吸收本整合的绝大部分繁中源码改动**（i18n 框架、对照表含星结卡 1000009「无瑕的星结卡」、覆盖层字体、台服多段伤害回退），非常感谢。历史增量留在 `patches/` 供查阅。
- **唯一仍需的源码修正（1 个文件，`patches/Kibo-1.3.0-TW.patch`）**：locale 默认回退方向。官方 1.3.0 默认回退**简体**（仅明确 `zh-TW`/`zh-HK`/`zh-Hant` 系才繁体，其余含 `auto`／空值／`en` 一律简体）。**台服玩家实测确认**：覆盖层部分文字会因此掉回简体（启动器即便已写 `zh-TW`，仍有路径走到 `auto`／空值）。本整合把 `include/kibo/kibo_i18n.hpp` 的回退**反转回繁体默认**（仅明确简体地区才切简，初始默认亦繁），并重新编译 `Kibo.Core.dll`。**建议上游**：让 `auto`／空值在繁体环境回退繁体（或增一个「繁体优先」开关），繁体用户即可直接使用官方包。`kibo-1.3.0-tw-src/` ＝官方 1.3.0 ＋ 此 1 处修正。
- **打包层台服预设**（不在源码内，属运行包配置）：`kibo-settings.json` 预设 `app.uiScale=0.8`、`KiboLauncher.json` 预设 zh-TW／国际服／关自动更新。
- 依 **AGPL-3.0-only** 公开完整源码（`kibo-1.3.0-tw-src/`）。
- 历史变体 `A-v4-i18n/`、`B-yeyu-native/` 保留备查（基于更早的捕捉底座），其 README 为上游原文。
