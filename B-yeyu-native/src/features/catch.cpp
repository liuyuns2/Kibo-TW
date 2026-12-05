#include "kibo/features/catch.hpp"
#include "kibo/menu_input_guard.hpp"
#include "kibo/features/movement.hpp"
#include "kibo/features/world_map.hpp"
#include "kibo/game_snapshot.hpp"
#include "kibo/il2cpp.hpp"
#include "kibo/lua_bridge.hpp"
#include "kibo/logger.hpp"
#include <ctime>
#include <deque>
#include <filesystem>
#include <fstream>
#include <nlohmann/json.hpp>
#include <windows.h>

#include <algorithm>
#include <array>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace kibo { void CloseMenuForAutomation() noexcept; }

namespace kibo::capture {
namespace {
using Json = nlohmann::json;
LogSink g_log{};

constexpr ULONGLONG kTickInterval = 200;      // 狀態機節拍
constexpr ULONGLONG kGotoTimeout = 9000;      // 一次貼地傳送的等待上限
constexpr double kArriveRadius = 6.0;   // 與 Lua 側 ARRIVE_RADIUS 一致，避免落在 6~8m 又補跳一次
constexpr std::size_t kMaxTargets = 40;
constexpr std::size_t kMaxNameBytes = 64;

std::wstring Widen(std::string_view text) {
    if (text.empty()) return {};
    const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    if (size <= 0) return {};
    std::wstring result(static_cast<std::size_t>(size), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), size);
    return result;
}

struct State {
    Il2cpp* api{};
    LuaBridge* lua{};

    bool initialized{};
    bool bound{};
    std::string init_error;

    bool enabled{};
    int mode{};                    // 0 = 附近，1 = 指定奇波全圖
    int selected_mode{};           // UI 裡最後選中的模式，開啟自動捕捉時恢復
    double radius{35.0};
    int dex_limit{5};   // 固定 5：圖鑑未滿模式下每物種最多抓 5 只
    int wait_seconds{12};
    bool weaken_boss{true};
    double hp_percent{15.0};
    bool allow_unknown{true};
    int ball_override{};   // >0 時強制使用該星結道具 ID，0 = 自動
    double tp_delay{1.5};  // 瞬移後等待 / 兩次瞬移的最小間隔（秒）
    double cap_delay{3.0}; // 兩次捕捉之間的間隔（秒）
    bool map_unfilled{false};        // 指定全圖也抓圖鑑未滿的其它奇波
    bool require_catchable{false};   // 提交前用 CanMonsterBeCatch 預檢
    bool mute_toasts{true};          // 遮蔽全部遊戲提示彈窗
    bool kill_others{false};         // 指定全圖：秒殺非目標/圖鑑滿/非特殊個體
    bool kill_skip_unfilled{true};   // 秒殺只清圖鑑已滿的
    bool auto_enter{false};          // 登入頁自動進入遊戲
    bool point_once{true};           // 到達點位即標記已訪問
    bool skip_boss{true};            // BOSS 一律不抓
    bool skip_air{false};            // 跳過高度差過大的空中奇波
    bool kill_non_special{false};    // 秒殺指定奇波里的非特殊個體
    bool kill_dex_full{false};       // 秒殺圖鑑已滿的奇物
    std::string balls_allowed;  // 允許使用的星結卡 ID（逗號分隔，空 = 全部）

    // ---- 名單模式 ----
    std::filesystem::path storage_path;
    Json waits;                      // {"version":1,"worlds":{"<worldId>":{"x":..,"y":..,"z":..}}}
    bool waits_loaded{};
    int wait_world{};
    std::filesystem::path points_path;
    Json points;                     // {"version":1,"worlds":{"<worldId>":{"spawns":[...]}}}
    bool points_loaded{};
    bool points_checked{};
    int spot_world{};
    double spot_radius{30.0};
    double spot_stagger{0.5};
    int spot_attempts{10};
    bool spot_batch{true};
    bool resume_timer{true};       // 關閉自動捕捉後再開：true=延續計時，false=清空重開
    bool auto_release{false};        // 倉庫滿時自動呼叫外部放生腳本
    std::string release_command;     // 外部命令，{result} 替換為結果檔案路徑
    bool auto_craft{false};
    bool kill_on_full{false};
    double kill_radius{25.0};
    int spot_settle_seconds{10};
    bool record_special_only{false};
    int kill_hits{3};
    bool group_kill{false};
    double map_radius{35.0};
    bool idle_mine{false};
    int idle_mine_return{10};
    bool mining_active{false};
    bool mining_waiting{false};
    ULONGLONG mining_timeout{};
    ULONGLONG mining_check_at{};
    bool mine_scanned{false};
    bool mine_exhausted{false};
    ULONGLONG next_mine_at{};
    bool last_spot_valid{false};
    double last_spot_x{}, last_spot_y{}, last_spot_z{};
    int map_wait{12};
    double dex_radius{35.0};
    int dex_wait{12};
    int release_threshold{550};
    int craft_threshold{200};
    std::string craft_command;
    std::string release_talents{"t1,t2"};
    int task_kind{};                 // 0 = 放生，1 = 製作
    bool releasing{};
    bool task_retry{};
    ULONGLONG task_retry_at{};
    ULONGLONG task_retry_since{};
    ULONGLONG task_clock_start{};
    std::string task_command;
    ULONGLONG release_started{};
    HANDLE release_process{};
    int respawn_seconds{600};        // 一輪完成後等刷新的秒數（從到達第一個目標算起）
    bool verify_capture{true};       // 抓到後確認是否真的進了圖鑑/實體消失
    ULONGLONG wait_until{};
    ULONGLONG wait_reported{~0ull};
    std::string wait_note;

    std::vector<std::string> targets;
    std::string targets_text;
    bool targets_loaded{};
    std::uint64_t targets_revision{};
    // The script keeps its own log for the panel; new lines are mirrored into kibo.log so a run can
    // be read afterwards without asking the player to copy anything.
    std::deque<std::string> forwarded_log;
    // 來自既有全圖掃描（game_snapshot）的奇波點位，作為傳送目標佇列。
    std::string points_text;
    std::size_t point_count{};
    ULONGLONG next_points{};
    std::string points_error;
    ULONGLONG points_at{};
    std::size_t point_total{};
    std::size_t point_group{};
    int world_id{};
    // 遊戲把上次使用的星結卡寫進 PlayerPrefs（登錄檔）；GetCurrentCatchBallId 返回 0 時用它兜底。
    int registry_ball{};
    ULONGLONG registry_ball_at{};
    // 點位為空時自動補掃一次全圖（等價於點一下“掃描全圖”），每個世界冷卻 30 秒。
    int auto_scan_world{-1};
    ULONGLONG next_auto_scan{};

    std::string phase{"idle"};
    std::string status;
    std::string error;

    ULONGLONG next_tick{};
    ULONGLONG next_retry{};
    ULONGLONG next_enter{};
    int enter_attempts{};
    int slow_ticks{};
    ULONGLONG pending_since{};
    bool goto_pending{};
    bool arrived{};
    double goto_x{}, goto_y{}, goto_z{};
    ULONGLONG goto_deadline{};

    std::string snapshot{R"({"ready":false})"};
    ULONGLONG snapshot_at{};
    std::string lua_error;

    std::map<std::string, std::string> reasons;
};

// 手工對映的映象不註冊 atexit：全域性狀態故意不析構，避免程序退出時碰到已銷燬的託管後設資料。
State* g_state{};

[[noreturn]] void Fail(std::string message) { throw std::runtime_error(std::move(message)); }
void Require(bool ok, std::string message) { if (!ok) Fail(std::move(message)); }

State& S() {
    if (!g_state) g_state = new State;
    return *g_state;
}

std::string Trim(std::string_view text) {
    std::size_t begin{};
    std::size_t end = text.size();
    while (begin < end && (text[begin] == ' ' || text[begin] == '\t' || text[begin] == '\r')) ++begin;
    while (end > begin && (text[end - 1] == ' ' || text[end - 1] == '\t' || text[end - 1] == '\r')) --end;
    return std::string(text.substr(begin, end - begin));
}

std::vector<std::string> Split(std::string_view text, char separator) {
    std::vector<std::string> parts;
    std::size_t start = 0;
    while (start <= text.size()) {
        const auto position = text.find(separator, start);
        if (position == std::string_view::npos) { parts.emplace_back(text.substr(start)); break; }
        parts.emplace_back(text.substr(start, position - start));
        start = position + 1;
    }
    return parts;
}

std::string Quote(std::string_view value) {
    std::string out{"\""};
    for (const unsigned char byte : value) {
        if (byte == '"' || byte == '\\') { out += '\\'; out += static_cast<char>(byte); }
        else if (byte == '\n') { out += "\\n"; }
        else if (byte == '\r') { out += "\\r"; }
        else if (byte == '\t') { out += "\\t"; }
        else if (byte < 32 || byte == 127) { out += ' '; }
        else out += static_cast<char>(byte);
    }
    out += '"';
    return out;
}

void RefreshTargetsText() {
    auto& self = S();
    std::string text;
    for (const auto& name : self.targets) {
        if (!text.empty()) text += '\n';
        text += name;
    }
    self.targets_text = std::move(text);
}

void PushTargetsToLua();

std::filesystem::path TargetsPath() {
    auto& self = S();
    if (self.storage_path.empty()) return {};
    return self.storage_path.parent_path() / L"catch-targets.json";
}

void SaveTargetsFile() {
    const auto path = TargetsPath();
    if (path.empty()) return;
    Json document{{"targets", Json::array()}};
    for (const auto& name : S().targets) document["targets"].push_back(name);
    std::ofstream stream(path, std::ios::binary | std::ios::trunc);
    if (!stream) return;
    const auto text = document.dump(2);
    stream.write(text.data(), static_cast<std::streamsize>(text.size()));
}

void LoadTargetsFile() {
    auto& self = S();
    self.targets_loaded = true;
    const auto path = TargetsPath();
    if (path.empty() || !std::filesystem::exists(path)) return;
    std::ifstream stream(path, std::ios::binary);
    if (!stream) return;
    try {
        Json document;
        stream >> document;
        if (!document.contains("targets") || !document["targets"].is_array()) return;
        self.targets.clear();
        for (const auto& item : document["targets"]) {
            if (!item.is_string()) continue;
            auto name = item.get<std::string>();
            if (name.size() > kMaxNameBytes) name.resize(kMaxNameBytes);
            if (!name.empty() && self.targets.size() < kMaxTargets) self.targets.push_back(std::move(name));
        }
        RefreshTargetsText();
        PushTargetsToLua();
    } catch (...) {
    }
}

bool Evaluate(std::string_view source, std::string& result);

void PushTargetsToLua() {
    auto& self = S();
    if (!self.bound) return;
    std::string ignored;
    Evaluate("return __kibo_capture.setTargets(" + Quote(self.targets_text) + ")", ignored);
}

bool Evaluate(std::string_view source, std::string& result) {
    auto& self = S();
    if (!self.lua) { self.lua_error = "Lua 橋未就緒"; return false; }
    std::string error;
    if (!self.lua->Evaluate(source, result, error)) {
        self.lua_error = error.empty() ? "Lua 呼叫失敗" : error;
        return false;
    }
    self.lua_error.clear();
    return true;
}

bool ParseDirective(const std::string& directive, double& x, double& y, double& z) {
    // goto|x|y|z
    std::array<double, 3> values{};
    auto remaining = std::string_view(directive).substr(5);
    for (std::size_t i = 0; i < values.size(); ++i) {
        const auto delimiter = remaining.find('|');
        const auto part = remaining.substr(0, delimiter);
        const auto parsed = std::from_chars(part.data(), part.data() + part.size(), values[i]);
        if (parsed.ec != std::errc{} || parsed.ptr != part.data() + part.size() || !std::isfinite(values[i])) return false;
        if (i + 1 < values.size()) {
            if (delimiter == std::string_view::npos) return false;
            remaining.remove_prefix(delimiter + 1);
        }
    }
    x = values[0];
    y = values[1];
    z = values[2];
    return true;
}

void SetStatus(std::string text) { S().status = std::move(text); }

void RememberError(std::string text) {
    auto& self = S();
    self.error = std::move(text);
    self.next_retry = GetTickCount64() + 1000;
}

// 供 Apply/Set 使用：任何沒見過的 key 都拒絕，避免選單與後端靜默錯位。
bool Known(std::string_view key) {
    static constexpr std::array<std::string_view, 55> keys{
        "enabled", "nearMode", "mapMode", "dexMode", "radius", "dexLimit",
        "waitSeconds", "weakenBoss", "hpPercent", "allowUnknown", "targets", "ball",
        "tpDelay", "capDelay", "skipAir", "balls", "autoEnter", "skipBoss", "pointOnce", "killNonSpecial", "killDexFull", "mapUnfilled", "requireCatchable", "muteToasts", "killOthers", "killSkipUnfilled", "listMode", "respawnSeconds", "verifyCapture", "spotMode", "spotRadius", "spotStagger", "spotAttempts", "spotBatch", "resumeTimer", "autoRelease", "releaseCommand", "autoCraft", "releaseThreshold", "craftThreshold", "craftCommand", "releaseTalents", "killMode", "killOnFull", "killRadius", "spotSettleSeconds", "mapRadius", "mapWait", "dexRadius", "dexWait", "idleMine", "idleMineReturn", "recordSpecialOnly", "killHits", "groupKill"};
    return std::find(keys.begin(), keys.end(), key) != keys.end();
}

bool Goto(double x, double y, double z, std::string& error) {
    auto& self = S();
    if (!world_map::Available("groundTeleport")) {
        error = world_map::Reason("groundTeleport");
        if (error.empty()) error = "貼地傳送不可用";
        return false;
    }
    if (world_map::Pending()) { error.clear(); return false; }
    // 單次傳送，引數與大世界收集頁一致；不再做“取樣失敗再回退”的二次下發，
    // 那會在 Pending 狀態下重複請求，可能把主執行緒卡住。
    if (!world_map::GroundTeleport(x, y, z, true, 200, error)) return false;
    self.goto_pending = true;
    self.arrived = false;
    self.goto_x = x;
    self.goto_y = y;
    self.goto_z = z;
    self.goto_deadline = GetTickCount64() + kGotoTimeout;
    return true;
}

void PollArrival() {
    auto& self = S();
    if (!self.goto_pending) return;
    double x{}, y{}, z{};
    std::string error;
    const bool known = movement::GetPosition(x, y, z, error);
    if (known) {
        const double dx = x - self.goto_x, dz = z - self.goto_z;
        const double dy = y - self.goto_y;
        if (std::sqrt(dx * dx + dz * dz) <= kArriveRadius && std::fabs(dy) <= 80.0) {
            self.goto_pending = false;
            self.arrived = true;
            SetStatus("已到達目標點");
            return;
        }
    }
    if (GetTickCount64() >= self.goto_deadline) {
        // 超時不重試：交給腳本重新評估（全圖模式會把這個點標記為已訪問）。
        self.goto_pending = false;
        self.arrived = true;
        SetStatus("傳送等待超時，重新評估目標");
    }
}

int RegistryBallId() {
    auto& self = S();
    const auto now = GetTickCount64();
    if (self.registry_ball_at && now < self.registry_ball_at) return self.registry_ball;
    self.registry_ball_at = now + 30000;
    int plain = 0, realtime = 0;
    HKEY key{};
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\manjuu\\AzurPromilia", 0, KEY_READ, &key) == ERROR_SUCCESS) {
        wchar_t name[512]{};
        DWORD index = 0, type = 0, data = 0, size = 0, length = 0;
        while (true) {
            length = static_cast<DWORD>(std::size(name));
            size = sizeof(data);
            const auto status = RegEnumValueW(key, index++, name, &length, nullptr, &type,
                reinterpret_cast<LPBYTE>(&data), &size);
            if (status == ERROR_NO_MORE_ITEMS) break;
            if (status != ERROR_SUCCESS || type != REG_DWORD) continue;
            const std::wstring_view view{name, length};
            if (view.find(L"LastUsedRealTimePetCatchBallId") != std::wstring_view::npos) realtime = static_cast<int>(data);
            else if (view.find(L"LastUsedPetCatchBallId") != std::wstring_view::npos) plain = static_cast<int>(data);
        }
        RegCloseKey(key);
    }
    self.registry_ball = plain > 0 ? plain : realtime;
    return self.registry_ball;
}

void RefreshPoints(ULONGLONG interval) {
    auto& self = S();
    if (!self.api || !self.lua || !self.api->IsGameThread()) return;
    const auto now = GetTickCount64();
    if (now < self.next_points) return;
    self.next_points = now + interval;
    try {
        const auto snapshot = game_snapshot::Capture(*self.api, *self.lua, true);
        std::string text;
        std::size_t rows = 0, group_items = 0, total_items = 0;
        std::string collection_error;
        bool collection_ready = false;
        // Points come from the whole collection scan, which covers every map; a teleport into another
        // map's coordinates lands on empty ground, so only this world's points are handed over.
        int current_world{};
        std::string world_error;
        game_snapshot::CurrentWorldId(*self.api, current_world, world_error);
        const auto collection = snapshot.find("collection");
        if (collection != snapshot.end() && collection->is_object()) {
            collection_ready = collection->value("ready", false);
            if (!collection_ready) collection_error = collection->value("error", std::string());
            const auto items = collection->find("items");
            if (items != collection->end() && items->is_array()) {
                total_items = items->size();
                // 先數一遍 group 5 的總數：點位是“按距離排序”的，只取前 N 個會永遠
                // 侷限在玩家附近。這裡按步長抽樣，讓佇列覆蓋整張地圖。
                std::size_t groupTotal = 0;
                for (const auto& item : *items)
                    if (item.is_object() && item.value("group", 0) == 5) ++groupTotal;
                const std::size_t stride = groupTotal > 600 ? (groupTotal + 599) / 600 : 1;
                std::size_t groupSeen = 0;
                for (const auto& item : *items) {
                    if (!item.is_object()) continue;
                    if (item.value("group", 0) != 5) continue;      // 5 = 奇波 / 強敵 / 棲息區 / 刷新點
                    const int item_world = item.value("world", 0);
                    if (current_world > 0 && item_world != 0 && item_world != current_world) continue;
                    ++group_items;
                    if (stride > 1 && (groupSeen++ % stride) != 0) continue;
                    if (rows >= 600) continue;
                    auto name = item.value("name", std::string());
                    if (name.empty()) continue;
                    const auto id = item.value("id", 0);
                    const auto x = item.value("x", 0.0), y = item.value("y", 0.0), z = item.value("z", 0.0);
                    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) continue;
                    std::replace_if(name.begin(), name.end(),
                        [](char c) { return c == '|' || c == '\n' || c == '\r'; }, ' ');
                    auto source = item.value("source", std::string());
                    std::replace_if(source.begin(), source.end(),
                        [](char c) { return c == '|' || c == '\n' || c == '\r'; }, ' ');
                    // 點位行：名稱|座標|地圖物件 id|來源|petId（圖鑑按 petId 索引，用來只挑未滿的點位）
                    const auto pet_id = item.value("pet_id", 0);
                    // The object type separates a real spawn point from a habitat marker.
                    auto kind = item.value("type_name", std::string());
                    std::replace_if(kind.begin(), kind.end(),
                        [](char c) { return c == '|' || c == '\n' || c == '\r'; }, ' ');
                    char line[384]{};
                    std::snprintf(line, sizeof(line), "%s|%.2f|%.2f|%.2f|%d|%s|%d|%s\n",
                        name.c_str(), x, y, z, id, source.c_str(), pet_id, kind.c_str());
                    text += line;
                    ++rows;
                }
            }
        }
        if (current_world > 0) {
            if (self.world_id && current_world != self.world_id) { self.next_points = 0; self.next_tick = GetTickCount64() + 3000; }   // 換圖後立刻重掃下一輪
            self.world_id = current_world;
        }
        self.points_text = std::move(text);
        self.point_group = group_items;
        self.point_count = rows;
        self.points_at = now;
        self.point_total = total_items;
        // 把“為什麼是 0”說清楚：未就緒 / 本圖無點位 / 有結果但缺奇波分組或座標。
        if (!collection_ready) {
            self.points_error = collection_error.empty() ? "全圖掃描未就緒（場景地圖尚未完成載入）"
                                                         : ("全圖掃描未就緒：" + collection_error);
        } else if (rows == 0) {
            if (total_items == 0) self.points_error = "本圖掃描結果為空（該場景沒有可掃描物件）";
            else if (group_items == 0) self.points_error = "掃描到 " + std::to_string(total_items) + " 個物件，但其中沒有奇波分組";
            else self.points_error = "奇波分組有 " + std::to_string(group_items) + " 條，但缺少有效座標或名稱";
        } else {
            self.points_error.clear();
        }
    } catch (const std::exception& exception) {
        self.points_error = exception.what();
    } catch (...) {
        self.points_error = "全圖掃描異常";
    }
}

// ---- 記錄點模式：F7 記錄的多點（catch-points.json） ----
Json& PointsDoc() {
    auto& self = S();
    if (!self.points_loaded) {
        self.points_loaded = true;
        self.points = Json{{"version", 1}, {"worlds", Json::object()}};
        if (!self.points_path.empty()) {
            try {
                std::ifstream stream(self.points_path, std::ios::binary);
                if (stream) {
                    auto document = Json::parse(stream);
                    if (document.is_object() && document.contains("worlds") && document["worlds"].is_object())
                        self.points = std::move(document);
                }
            } catch (...) {}
        }
    }
    return self.points;
}

bool HasAnySpawns() {
    auto& self = S();
    if (!self.points.contains("worlds") || !self.points["worlds"].is_object()) return false;
    for (const auto& entry : self.points["worlds"].items()) {
        const auto& node = entry.value();
        if (node.is_object() && node.contains("spawns") && node["spawns"].is_array() && !node["spawns"].empty()) return true;
    }
    return false;
}

Json& SpotWorldNode(int world) {
    auto& worlds = PointsDoc()["worlds"];
    const auto key = std::to_string(world > 0 ? world : S().world_id);
    if (!worlds.contains(key) || !worlds[key].is_object()) worlds[key] = Json{{"spawns", Json::array()}};
    auto& node = worlds[key];
    if (!node.contains("spawns") || !node["spawns"].is_array()) node["spawns"] = Json::array();
    return node;
}

bool SavePoints(std::string& error) {
    auto& self = S();
    if (self.points_path.empty()) { error = "未配置資料目錄"; return false; }
    try {
        const auto text = PointsDoc().dump(2) + "\n";
        const auto path = self.points_path;
        if (!path.parent_path().empty()) std::filesystem::create_directories(path.parent_path());
        const auto staging = path.wstring() + L".tmp";
        std::ofstream stream(std::filesystem::path(staging), std::ios::binary | std::ios::trunc);
        if (!stream) { error = "無法寫入 catch-points.json"; return false; }
        stream.write(text.data(), static_cast<std::streamsize>(text.size()));
        stream.flush();
        stream.close();
        if (!MoveFileExW(staging.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            error = "無法替換 catch-points.json";
            return false;
        }
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

std::string SpotText() {
    auto& self = S();
    std::string text;
    try {
        for (const auto& point : SpotWorldNode(self.spot_world)["spawns"]) {
            if (!point.is_object()) continue;
            char line[128]{};
            std::snprintf(line, sizeof(line), "P|%.2f|%.2f|%.2f\n",
                point.value("x", 0.0), point.value("y", 0.0), point.value("z", 0.0));
            text += line;
        }
    } catch (...) {}
    return text;
}

bool RecordSpot(std::string& error) {
    auto& self = S();
    if (self.api) {
        int world{};
        std::string world_error;
        if (game_snapshot::CurrentWorldId(*self.api, world, world_error) && world > 0) self.spot_world = world;
    }
    double x{}, y{}, z{};
    if (!movement::GetPosition(x, y, z, error)) {
        if (error.empty()) error = "無法讀取玩家座標";
        return false;
    }
    auto& spawns = SpotWorldNode(self.spot_world)["spawns"];
    spawns.push_back(Json{{"x", x}, {"y", y}, {"z", z}});
    if (!SavePoints(error)) return false;
    char text[128]{};
    std::snprintf(text, sizeof(text), "已記錄第 %d 個點（最後一個是待機點）", static_cast<int>(spawns.size()));
    SetStatus(text);
    return true;
}

void ClearSpots() {
    auto& self = S();
    SpotWorldNode(self.spot_world)["spawns"] = Json::array();
    std::string error;
    if (!SavePoints(error)) RememberError(error);
    std::string ignored;
    Evaluate("return __kibo_capture.resumeSweep()", ignored);
    SetStatus("已清空當前世界的記錄點");
}

bool DeleteSpot(int index) {
    auto& self = S();
    auto& spawns = SpotWorldNode(self.spot_world)["spawns"];
    if (index < 0 || static_cast<std::size_t>(index) >= spawns.size()) return false;
    spawns.erase(spawns.begin() + index);
    std::string error;
    if (!SavePoints(error)) { RememberError(error); return false; }
    std::string ignored;
    Evaluate("return __kibo_capture.resumeSweep()", ignored);
    char text[96]{};
    std::snprintf(text, sizeof(text), "已刪除第 %d 個點，剩 %d 個", index + 1, static_cast<int>(spawns.size()));
    SetStatus(text);
    return true;
}

bool ExportPoints(std::string& error) {
    auto& self = S();
    try {
        const auto text = PointsDoc().dump(2) + "\n";
        const auto path = self.points_path.parent_path() / L"spot-points-export.json";
        std::ofstream stream(path, std::ios::binary | std::ios::trunc);
        if (!stream) { error = "無法寫入 spot-points-export.json"; return false; }
        stream.write(text.data(), static_cast<std::streamsize>(text.size()));
        stream.flush();
        if (!stream.good()) { error = "匯出失敗"; return false; }
        SetStatus("已匯出點位到 spot-points-export.json（可改完再匯入）");
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

bool ImportPoints(std::string& error) {
    auto& self = S();
    try {
        const auto path = self.points_path.parent_path() / L"spot-points-export.json";
        std::ifstream stream(path, std::ios::binary);
        if (!stream) { error = "找不到 spot-points-export.json"; return false; }
        auto document = Json::parse(stream);
        if (!document.is_object() || !document.contains("worlds") || !document["worlds"].is_object()) {
            error = "檔案格式不對";
            return false;
        }
        self.points = std::move(document);
        self.points_loaded = true;
        if (!SavePoints(error)) return false;
        if (self.bound) {
            std::string ignored;
            Evaluate("return __kibo_capture.resumeSweep()", ignored);
        }
        SetStatus("已匯入點位");
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

// ---- 名單模式：待機點儲存（catch-spots.json） ----
Json& WaitsDoc() {
    auto& self = S();
    if (!self.waits_loaded) {
        self.waits_loaded = true;
        self.waits = Json{{"version", 1}, {"worlds", Json::object()}};
        if (!self.storage_path.empty()) {
            try {
                std::ifstream stream(self.storage_path, std::ios::binary);
                if (stream) {
                    auto document = Json::parse(stream);
                    if (document.is_object() && document.contains("worlds") && document["worlds"].is_object())
                        self.waits = std::move(document);
                }
            } catch (...) {}
        }
    }
    return self.waits;
}

bool SaveWaits(std::string& error) {
    auto& self = S();
    if (self.storage_path.empty()) { error = "未配置資料目錄"; return false; }
    try {
        const auto text = WaitsDoc().dump(2) + "\n";
        const auto path = self.storage_path;
        if (!path.parent_path().empty()) std::filesystem::create_directories(path.parent_path());
        const auto staging = path.wstring() + L".tmp";
        std::ofstream stream(std::filesystem::path(staging), std::ios::binary | std::ios::trunc);
        if (!stream) { error = "無法寫入 catch-spots.json"; return false; }
        stream.write(text.data(), static_cast<std::streamsize>(text.size()));
        stream.flush();
        stream.close();
        if (!MoveFileExW(staging.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            error = "無法替換 catch-spots.json";
            return false;
        }
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

int WaitWorldId() {
    auto& self = S();
    return self.wait_world > 0 ? self.wait_world : self.world_id;
}

std::string WaitLine() {
    auto& self = S();
    try {
        auto& worlds = WaitsDoc()["worlds"];
        const auto key = std::to_string(WaitWorldId());
        const auto found = worlds.find(key);
        if (found == worlds.end() || !found->is_object()) return {};
        char line[160]{};
        std::snprintf(line, sizeof(line), "W|%.2f|%.2f|%.2f\n",
            found->value("x", 0.0), found->value("y", 0.0), found->value("z", 0.0));
        return line;
    } catch (...) { return {}; }
}

bool RecordWaitPoint(std::string& error) {
    auto& self = S();
    if (self.api) {
        int world{};
        std::string world_error;
        if (game_snapshot::CurrentWorldId(*self.api, world, world_error) && world > 0) self.wait_world = world;
    }
    double x{}, y{}, z{};
    if (!movement::GetPosition(x, y, z, error)) {
        if (error.empty()) error = "無法讀取玩家座標";
        return false;
    }
    WaitsDoc()["worlds"][std::to_string(WaitWorldId())] = Json{{"x", x}, {"y", y}, {"z", z}};
    if (!SaveWaits(error)) return false;
    SetStatus("已記錄待機點（每輪抓完後會飛到這附近等待刷新）");
    return true;
}

void ClearWaitPoint() {
    WaitsDoc()["worlds"].erase(std::to_string(WaitWorldId()));
    std::string error;
    if (!SaveWaits(error)) RememberError(error);
    std::string ignored;
    Evaluate("return __kibo_capture.resumeSweep()", ignored);
    SetStatus("已清除待機點");
}

std::string BuildTickSource() {
    auto& self = S();
    const auto targets = Quote(self.targets_text);
    auto spot_text = self.points_text;
    if (self.mode == 4 && !spot_text.empty() && spot_text.back() != '\n') spot_text += '\n';
    if (self.mode == 4) spot_text += WaitLine();
    if (self.mode == 5 || self.mode == 6) spot_text = SpotText();
    const auto points = Quote(spot_text);
    char head[320]{};
    std::snprintf(head, sizeof(head),
        "return __kibo_capture.tick(%d,%.1f,%d,%d,%s,%.1f,%s,%s,",
        self.mode,
        self.mode == 1 ? self.map_radius : (self.mode == 2 ? self.dex_radius : self.radius),
        self.dex_limit,
        self.mode == 1 ? self.map_wait : (self.mode == 2 ? self.dex_wait : self.wait_seconds),
        self.weaken_boss ? "true" : "false", self.hp_percent,
        self.allow_unknown ? "true" : "false",
        self.arrived ? "true" : "false");
    return std::string(head) + targets + "," + points + "," + std::to_string(RegistryBallId()) + "," +
        std::to_string(self.ball_override) + "," + std::to_string(self.world_id) + "," +
        std::to_string(self.tp_delay) + "," + std::to_string(self.cap_delay) + "," +
        (self.skip_air ? "true" : "false") + "," + Quote(self.balls_allowed) + "," +
        (self.skip_boss ? "true" : "false") + "," + (self.point_once ? "true" : "false") + "," +
        (self.kill_non_special ? "true" : "false") + "," + (self.kill_dex_full ? "true" : "false") + "," + (self.map_unfilled ? "true" : "false") + "," + (self.require_catchable ? "true" : "false") + "," + (self.mute_toasts ? "true" : "false") + "," + (self.kill_others ? "true" : "false") + "," + (self.kill_skip_unfilled ? "true" : "false") + "," +
        std::to_string(self.respawn_seconds) + "," + (self.verify_capture ? "true" : "false") + "," +
        std::to_string(self.spot_radius) + "," + std::to_string(self.spot_stagger) + "," +
        std::to_string(self.spot_attempts) + "," + (self.spot_batch ? "true" : "false") + "," +
        (self.resume_timer ? "true" : "false") + "," +
        (self.auto_release ? "true" : "false") + "," + (self.auto_craft ? "true" : "false") + "," +
        std::to_string(self.release_threshold) + "," + std::to_string(self.craft_threshold) + "," +
        (self.kill_on_full ? "true" : "false") + "," + std::to_string(self.kill_radius) + "," + std::to_string(self.spot_settle_seconds) + "," + (self.record_special_only ? "true" : "false") + "," + std::to_string(self.kill_hits) + "," + (self.group_kill ? "true" : "false") + ")";
}
}   // namespace

void SetStorageDirectory(const std::filesystem::path& root) {
    auto& self = S();
    self.storage_path = root.empty() ? std::filesystem::path() : (root / L"catch-spots.json");
    self.points_path = root.empty() ? std::filesystem::path() : (root / L"catch-points.json");
    self.waits_loaded = false;
    self.points_loaded = false;
    self.points_checked = false;
    self.targets_loaded = false;
    self.points = Json::object();
    self.waits = Json::object();
}


void SetLogSink(LogSink sink) { g_log = sink; }

bool Initialize(Il2cpp& api, LuaBridge& lua, std::string& error) {
    error.clear();
    auto& self = S();
    if (self.initialized && (self.api != &api || self.lua != &lua)) {
        error = "更換執行時時請先停止捕捉";
        return false;
    }
    if (!api.IsGameThread()) { error = "捕捉初始化必須在 Unity 遊戲執行緒"; return false; }
    self.api = &api;
    self.lua = &lua;
    try {
        std::string ready;
        if (!lua.Evaluate("return type(rawget(_G,'__kibo_capture'))", ready, error)) return false;
        Require(ready == "table", "__kibo_capture 模組未載入（具體 Lua 異常見 kibo.log）");
        self.reasons.clear();
        for (const auto key : {"enabled", "nearMode", "mapMode", "dexMode", "radius", "dexLimit",
                               "waitSeconds", "weakenBoss", "hpPercent", "allowUnknown", "targets", "ball",
                               "tpDelay", "capDelay", "skipAir", "balls", "autoEnter", "skipBoss", "pointOnce", "killNonSpecial", "killDexFull", "mapUnfilled", "requireCatchable", "muteToasts", "killOthers", "killSkipUnfilled", "listMode", "respawnSeconds", "verifyCapture", "spotMode", "spotRadius", "spotStagger", "spotAttempts", "spotBatch", "resumeTimer"}) {
            self.reasons[key] = "";
        }
        WaitsDoc();
        PointsDoc();
        if (!world_map::Available("groundTeleport")) self.reasons["enabled"] = world_map::Reason("groundTeleport");
        self.bound = true;
        self.initialized = true;
        self.init_error.clear();
        return true;
    } catch (const std::exception& exception) {
        self.init_error = exception.what();
        error = self.init_error;
        return false;
    }
}

bool Set(std::string_view key, double value, std::string& error) {
    error.clear();
    auto& self = S();
    try {
        Require(self.initialized, "捕捉尚未初始化");
        Require(std::isfinite(value), "捕捉引數必須是有限數值");
        Require(Known(key) || key == "scan" || key == "reset", "未知的捕捉設定項");
        const bool disable = value == 0 && (key == "enabled" || key == "nearMode" || key == "mapMode");
        if (!disable) Require(Available(key), Reason(key));
        const bool on = value != 0;
        if (key == "enabled") {
            self.enabled = on;
            if (on) self.mode = self.selected_mode;
        if (!on) {
            // 關閉時清掉等待/重試狀態，避免重新開啟後卡在上一輪的等待裡。
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.task_retry = false;
            self.mining_active = false;
            self.mining_waiting = false;
        }
        { std::string line = "capture: set enabled=" + std::string(on ? "true" : "false") + " mode=" + std::to_string(self.mode) + " selected=" + std::to_string(self.selected_mode); g_log(LogLevel::info, line); }
            if (on) { std::string ignored; Evaluate("return __kibo_capture.onEnabled()", ignored); }
            self.next_tick = 0;
            self.arrived = false;
            {
                // 先把當前的“關閉再開是否延續計時”告訴腳本，再由 stop() 決定保留還是清空。
                std::string ignored;
                char source[96]{};
                std::snprintf(source, sizeof(source), "return __kibo_capture.setResumeTimer(%s)",
                    self.resume_timer ? "true" : "false");
                Evaluate(source, ignored);
                Evaluate("return __kibo_capture.stop()", ignored);
            }
            if (!self.resume_timer) {
                self.wait_until = 0;
                self.wait_reported = ~0ull;
                self.wait_note.clear();
            }
            if (!on) {
                // 關閉時取消任何在途貼地傳送，避免 PlayerToOutStuck 抑制殘留導致角色失控。
                std::string cancel_error;
                world_map::CancelTransfer(cancel_error);
                self.phase = "idle";
                self.status.clear();
            }
        } else if (key == "nearMode") {
            if (on) { self.mode = 0; self.selected_mode = 0; }
        } else if (key == "mapMode") {
            if (on) { self.mode = 1; self.selected_mode = 1; }
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.next_tick = 0;
        } else if (key == "dexMode") {
            if (on) { self.mode = 2; self.selected_mode = 2; }
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.next_tick = 0;
        } else if (key == "ball") self.ball_override = static_cast<int>(std::clamp(value, 0.0, 99999999.0));
        else if (key == "tpDelay") self.tp_delay = std::clamp(value, 0.0, 15.0);
        else if (key == "capDelay") self.cap_delay = std::clamp(value, 0.0, 60.0);
        else if (key == "skipAir") self.skip_air = on;
        else if (key == "autoEnter") self.auto_enter = on;
        else if (key == "skipBoss") self.skip_boss = on;
        else if (key == "pointOnce") self.point_once = on;
        else if (key == "killNonSpecial") self.kill_non_special = on;
        else if (key == "killDexFull") self.kill_dex_full = on;
        else if (key == "mapUnfilled") self.map_unfilled = on;
        else if (key == "requireCatchable") self.require_catchable = on;
        else if (key == "muteToasts") self.mute_toasts = on;
        else if (key == "killOthers") self.kill_others = on;
        else if (key == "killSkipUnfilled") self.kill_skip_unfilled = on;
        else if (key == "radius") self.radius = std::clamp(value, 5.0, 120.0);
        else if (key == "waitSeconds") self.wait_seconds = static_cast<int>(std::clamp(value, 1.0, 30.0));
        else if (key == "weakenBoss") self.weaken_boss = on;
        else if (key == "hpPercent") self.hp_percent = std::clamp(value, 5.0, 60.0);
        else if (key == "listMode") {
            if (on) { self.mode = 4; self.selected_mode = 4; }
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.next_tick = 0;
            self.next_tick = 0;
        }
        else if (key == "killMode") {
            if (on) { self.mode = 6; self.selected_mode = 6; }
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.next_tick = 0;
            { std::string line = "capture: set killMode=" + std::string(on ? "true" : "false") + " mode=" + std::to_string(self.mode); g_log(LogLevel::info, line); }
        } else if (key == "spotMode") {
            if (on) { self.mode = 5; self.selected_mode = 5; }
            self.wait_until = 0;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.next_tick = 0;
            self.next_tick = 0;
            { std::string line = "capture: set spotMode=" + std::string(on ? "true" : "false") + " mode=" + std::to_string(self.mode); g_log(LogLevel::info, line); }
        }
        else if (key == "spotRadius") self.spot_radius = std::clamp(value, 5.0, 500.0);
        else if (key == "spotStagger") self.spot_stagger = std::clamp(value, 0.1, 10.0);
        else if (key == "spotAttempts") self.spot_attempts = static_cast<int>(std::clamp(value, 1.0, 100.0));
        else if (key == "spotBatch") self.spot_batch = on;
        else if (key == "respawnSeconds") self.respawn_seconds = static_cast<int>(std::clamp(value, 0.0, 7200.0));
        else if (key == "verifyCapture") self.verify_capture = on;
        else if (key == "resumeTimer") self.resume_timer = on;
        else if (key == "autoRelease") self.auto_release = on;
        else if (key == "killOnFull") self.kill_on_full = on;
        else if (key == "killRadius") self.kill_radius = std::clamp(value, 5.0, 120.0);
        else if (key == "spotSettleSeconds") self.spot_settle_seconds = static_cast<int>(std::clamp(value, 2.0, 60.0));
        else if (key == "mapRadius") self.map_radius = std::clamp(value, 5.0, 120.0);
        else if (key == "mapWait") self.map_wait = static_cast<int>(std::clamp(value, 1.0, 30.0));
        else if (key == "dexRadius") self.dex_radius = std::clamp(value, 5.0, 120.0);
        else if (key == "dexWait") self.dex_wait = static_cast<int>(std::clamp(value, 1.0, 30.0));
        else if (key == "idleMine") self.idle_mine = on;
        else if (key == "idleMineReturn") self.idle_mine_return = static_cast<int>(std::clamp(value, 5.0, 120.0));
        else if (key == "recordSpecialOnly") self.record_special_only = on;
        else if (key == "killHits") self.kill_hits = static_cast<int>(std::clamp(value, 1.0, 10.0));
        else if (key == "groupKill") self.group_kill = on;
        else if (key == "autoCraft") self.auto_craft = on;
        else if (key == "releaseThreshold") self.release_threshold = static_cast<int>(std::clamp(value, 0.0, 600.0));
        else if (key == "craftThreshold") self.craft_threshold = static_cast<int>(std::clamp(value, 0.0, 999999.0));
        else if (key == "allowUnknown") self.allow_unknown = on;
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

bool SetText(std::string_view key, std::string_view value, std::string& error) {
    error.clear();
    auto& self = S();
    try {
        Require(self.initialized, "捕捉尚未初始化");
        if (key != "targets" && key != "balls" && key != "releaseCommand" && key != "craftCommand" && key != "releaseTalents") { error = "未知的捕捉文字設定項"; return false; }
        if (key == "releaseTalents") {
            self.release_talents = Trim(value);
            if (self.release_talents.size() > 32) self.release_talents.resize(32);
            self.next_tick = 0;
            return true;
        }
        if (key == "craftCommand") {
            self.craft_command = Trim(value);
            if (self.craft_command.size() > 512) self.craft_command.resize(512);
            self.next_tick = 0;
            return true;
        }
        if (key == "releaseCommand") {
            self.release_command = Trim(value);
            if (self.release_command.size() > 512) self.release_command.resize(512);
            self.next_tick = 0;
            return true;
        }
        if (key == "balls") {
            self.balls_allowed = Trim(value);
            if (self.balls_allowed.size() > 200) self.balls_allowed.resize(200);
            self.next_tick = 0;
            return true;
        }
        if (Trim(value).empty()) return true;
        std::vector<std::string> names;
        std::size_t offset = 0;
        std::size_t total = 0;
        while (offset <= value.size()) {
            const auto line_end = value.find('\n', offset);
            const auto line = Trim(value.substr(offset, line_end == std::string_view::npos ? value.size() - offset : line_end - offset));
            if (!line.empty()) {
                auto name = line;
                if (name.size() > kMaxNameBytes) name.resize(kMaxNameBytes);
                // 配置裡的字串在載入時會被截斷到 1023 位元組，這裡留出餘量避免半截名字。
                if (total + name.size() + 1 > 900) break;
                if (std::find(names.begin(), names.end(), name) == names.end() && names.size() < kMaxTargets) {
                    total += name.size() + 1;
                    names.push_back(name);
                }
            }
            if (line_end == std::string_view::npos) break;
            offset = line_end + 1;
        }
        self.targets = std::move(names);
        RefreshTargetsText();
        SaveTargetsFile();
        PushTargetsToLua();
        self.next_tick = 0;
        self.next_points = 0;
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

void StartTask(std::string command, int kind);

bool UiCommand(std::string_view action, std::string_view name, std::string& error) {
    error.clear();
    auto& self = S();
    if (action == "runRelease" || action == "runCraft") {
        try {
            Require(self.initialized, "捕捉尚未初始化");
            if (self.releasing) { error = "已有放生/製作任務在執行"; return false; }
            StartTask(action == "runRelease" ? self.release_command : self.craft_command,
                      action == "runRelease" ? 0 : 1);
            return true;
        } catch (const std::exception& exception) { error = exception.what(); return false; }
    }
    try {
        Require(self.initialized, "捕捉尚未初始化");
        if (!self.targets_loaded && self.bound && !self.storage_path.empty()) LoadTargetsFile();
        if (!self.points_checked && self.bound && !self.points_path.empty()) {
            self.points_checked = true;
            try {
                PointsDoc();
                if (!HasAnySpawns()) {
                    const auto export_path = self.points_path.parent_path() / L"spot-points-export.json";
                    if (std::filesystem::exists(export_path)) {
                        std::string import_error;
                        ImportPoints(import_error);
                    }
                }
            } catch (...) {
            }
        }
        if (action == "addTarget") {
            auto trimmed = Trim(name);
            if (trimmed.empty()) { error = "請填寫奇波名稱"; return false; }
            if (trimmed.size() > kMaxNameBytes) trimmed.resize(kMaxNameBytes);
            if (std::find(self.targets.begin(), self.targets.end(), trimmed) != self.targets.end()) return true;
            if (self.targets.size() >= kMaxTargets) { error = "捕捉目標數量已達上限"; return false; }
            self.targets.push_back(std::move(trimmed));
            RefreshTargetsText();
            SaveTargetsFile();
            ++self.targets_revision;
            self.next_tick = 0;
            return true;
        }
        if (action == "removeTarget") {
            const auto trimmed = Trim(name);
            std::erase(self.targets, trimmed);
            RefreshTargetsText();
            SaveTargetsFile();
            ++self.targets_revision;
            self.next_tick = 0;
            return true;
        }
        if (action == "exportTargets") {
            SaveTargetsFile();
            SetStatus("已匯出奇波名字到 catch-targets.json");
            return true;
        }
        if (action == "importTargets") {
            LoadTargetsFile();
            self.targets_revision++;
            self.next_tick = 0;
            SetStatus("已從 catch-targets.json 匯入奇波名字");
            return true;
        }
        if (action == "clearTargets") {
            self.targets.clear();
            RefreshTargetsText();
            SaveTargetsFile();
            ++self.targets_revision;
            return true;
        }
        if (action == "mineTest") {
            if (!self.api || !self.lua) { error = "遊戲還未就緒"; return false; }
            std::string scan_error;
            game_snapshot::RefreshCollection(*self.api, *self.lua, scan_error);
            std::string mine_error;
            movement::Set("collectGroup", 3, mine_error);
            bool ok = false;
            for (const char* keyword : {"礦", "鉱", "鉄", "採掘", "採集"}) {
                movement::SetText("collectKeyword", keyword, mine_error);
                mine_error.clear();
                if (movement::Action("collectNext", mine_error)) { ok = true; break; }
            }
            {
                char line[512]{};
                std::snprintf(line, sizeof(line), "capture: mine test %s err=%s", ok ? "ok" : "fail", mine_error.c_str());
                g_log(LogLevel::info, line);
            }
            SetStatus(ok ? ("挖礦測試：" + mine_error) : ("挖礦測試失敗：" + mine_error));
            return true;
        }
        if (action == "exportSpecialRecords") {
            std::string dump;
            if (!Evaluate("return __kibo_capture.exportSpecialRecords()", dump)) { error = "匯出特殊記錄失敗"; return false; }
            const auto path = self.storage_path.parent_path() / L"special-records.txt";
            std::ofstream stream(path, std::ios::binary | std::ios::trunc);
            if (!stream) { error = "無法寫入 special-records.txt"; return false; }
            stream.write(dump.data(), static_cast<std::streamsize>(dump.size()));
            SetStatus("特殊個體記錄已匯出 Kibo\special-records.txt");
            return true;
        }
        if (action == "clearSpecialRecords") {
            std::string ignored;
            Evaluate("return __kibo_capture.clearSpecialRecords()", ignored);
            SetStatus("特殊個體記錄已清空");
            return true;
        }
        if (action == "probeUI") {
            std::string dump;
            if (!Evaluate("return __kibo_capture.probeUI()", dump)) {
                error = self.lua_error.empty() ? "介面診斷失敗" : self.lua_error;
                return false;
            }
            const auto path = self.storage_path.parent_path() / L"ui-probe.txt";
            std::ofstream stream(path, std::ios::binary | std::ios::trunc);
            if (!stream) { error = "無法寫入 ui-probe.txt"; return false; }
            stream.write(dump.data(), static_cast<std::streamsize>(dump.size()));
            stream.flush();
            SetStatus("介面診斷已寫入 Kibo\ui-probe.txt");
            return true;
        }
        if (action == "probeRelease") {
            std::string dump;
            if (!Evaluate("return __kibo_capture.probeRelease()", dump)) {
                error = self.lua_error.empty() ? "放生診斷失敗" : self.lua_error;
                return false;
            }
            const auto path = self.storage_path.parent_path() / L"release-probe.txt";
            std::ofstream stream(path, std::ios::binary | std::ios::app);
            if (!stream) { error = "無法寫入 release-probe.txt"; return false; }
            const auto header = std::string("\n===== probe ") + std::to_string(GetTickCount64()) + " =====\n";
            stream.write(header.data(), static_cast<std::streamsize>(header.size()));
            stream.write(dump.data(), static_cast<std::streamsize>(dump.size()));
            stream.write("\n", 1);
            stream.flush();
            SetStatus("放生診斷已寫入 Kibo/release-probe.txt");
            self.snapshot_at = 0;
            return true;
        }
        if (action == "probe") {
            std::string result;
            if (Evaluate("return __kibo_capture.probe()", result) && result.starts_with("ok|")) SetStatus(result.substr(3));
            else SetStatus(result.empty() ? "探測失敗" : result);
            self.snapshot_at = 0;
            return true;
        }
        if (action == "scan") { self.next_tick = 0; self.snapshot_at = 0; SetStatus("已請求刷新附近奇波"); return true; }
        if (action == "recordWaitPoint") {
            const bool ok = RecordWaitPoint(error);
            self.snapshot_at = 0;
            return ok;
        }
        if (action == "clearWaitPoint") {
            ClearWaitPoint();
            self.snapshot_at = 0;
            self.next_tick = 0;
            return true;
        }
        if (action == "recordSpot") {
            const bool ok = RecordSpot(error);
            self.snapshot_at = 0;
            return ok;
        }
        if (action == "clearSpots") {
            ClearSpots();
            self.snapshot_at = 0;
            self.next_tick = 0;
            return true;
        }
        if (action == "deleteSpot") {
            const auto trimmed = Trim(name);
            int index{};
            const auto parsed = std::from_chars(trimmed.data(), trimmed.data() + trimmed.size(), index);
            if (parsed.ec != std::errc{} || parsed.ptr != trimmed.data() + trimmed.size()) { error = "點位序號無效"; return false; }
            const bool removed = DeleteSpot(index);
            self.snapshot_at = 0;
            self.next_tick = 0;
            if (!removed) { error = "刪除點位失敗"; return false; }
            return true;
        }
        if (action == "exportSpots") {
            const bool ok = ExportPoints(error);
            self.snapshot_at = 0;
            return ok;
        }
        if (action == "importSpots") {
            const bool ok = ImportPoints(error);
            self.snapshot_at = 0;
            self.next_tick = 0;
            return ok;
        }
        if (action == "reset") {
            self.next_points = 0;
            self.auto_scan_world = -1;
            self.next_auto_scan = 0;
            std::string ignored;
            Evaluate("return __kibo_capture.reset()", ignored);
            self.phase = "idle";
            self.status.clear();
            self.error.clear();
            self.snapshot_at = 0;
            return true;
        }
        error = "未知的捕捉介面指令";
        return false;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

bool Action(std::string_view key, std::string& error) {
    return UiCommand(key, {}, error);
}

// Login screen auto enter, called by Application while gameplay_active is false.
void AutoEnter() {
    auto& self = S();
    if (!self.auto_enter) return;
    const auto now = GetTickCount64();
    if (now < self.next_enter) return;
    self.next_enter = now + 1500;
    std::string result;
    if (!Evaluate("return __kibo_capture.tryEnter()", result)) return;
    if (result.starts_with("ok|")) {
        self.enter_attempts = 0;
        SetStatus("auto enter requested");
    } else {
        ++self.enter_attempts;
        if (self.enter_attempts <= 3) SetStatus("auto enter: no entry found");
    }
}

std::filesystem::path ReleaseResultPath() {
    auto& self = S();
    if (self.storage_path.empty()) return {};
    return self.storage_path.parent_path() / L"release-result.txt";
}

void ResetReleasePending() {
    std::string ignored;
    Evaluate("return __kibo_capture.taskFinished()", ignored);
}

void PauseLuaClock() {
    auto& self = S();
    if (!self.task_clock_start) return;
    const auto elapsed = (GetTickCount64() - self.task_clock_start) / 1000.0;
    self.task_clock_start = 0;
    if (elapsed > 0.5 && self.bound) {
        char text[96]{};
        std::snprintf(text, sizeof(text), "return __kibo_capture.addClockOffset(%.3f)", elapsed);
        std::string ignored;
        Evaluate(text, ignored);
    }
}

void BeginTaskRetry(const std::string& outcome) {
    auto& self = S();
    if (self.release_process) { CloseHandle(self.release_process); self.release_process = nullptr; }
    self.releasing = false;
    self.release_started = 0;
    ResetReleasePending();
    PauseLuaClock();
    self.task_retry = true;
    self.task_retry_since = GetTickCount64();
    self.task_retry_at = self.task_retry_since + 60000;
    SetStatus(outcome + "，1 分鐘後重試");
}

void FinishRelease(std::string outcome) {
    auto& self = S();
    if (self.release_process) { CloseHandle(self.release_process); self.release_process = nullptr; }
    self.releasing = false;
    self.release_started = 0;
    self.task_retry = false;
    self.task_command.clear();
    PauseLuaClock();
    ResetReleasePending();
    SetStatus(outcome.empty() ? (self.task_kind == 0 ? "自動放生完成" : "自動製作完成") : outcome);
    std::error_code ec;
    std::filesystem::remove(ReleaseResultPath(), ec);
}

void PollRelease() {
    auto& self = S();
    const auto path = ReleaseResultPath();
    std::string content;
    if (!path.empty()) {
        std::ifstream stream(path, std::ios::binary);
        if (stream) std::getline(stream, content);
    }
    if (!content.empty()) {
        if (content.rfind("ok", 0) == 0) FinishRelease(self.task_kind == 0 ? "自動放生完成" : "自動製作完成");
        else if (content.rfind("fail", 0) == 0) BeginTaskRetry(self.task_kind == 0 ? "自動放生失敗（看腳本輸出）" : "自動製作失敗（看腳本輸出）");
        else FinishRelease(content);
        return;
    }
    if (self.release_process && WaitForSingleObject(self.release_process, 0) == WAIT_OBJECT_0) {
        BeginTaskRetry("外部放生腳本結束，但沒有返回結果");
        return;
    }
    if (self.release_started && GetTickCount64() - self.release_started > 300000) {
        if (self.release_process) TerminateProcess(self.release_process, 1);
        BeginTaskRetry("自動放生超時（5 分鐘）");
    }
}

std::string Utf8Path(const std::filesystem::path& path) {
    const auto wide = path.wstring();
    const int bytes = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr);
    std::string text(static_cast<std::size_t>(bytes > 0 ? bytes : 0), '\0');
    if (bytes > 0) WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), text.data(), bytes, nullptr, nullptr);
    return text;
}

void StartTask(std::string command, int kind) {
    auto& self = S();
    CloseMenuForAutomation();
    self.task_kind = kind;
    if (command.empty() && !self.storage_path.empty()) {
        const auto root = self.storage_path.parent_path();
        const auto folder = kind == 0 ? L"release_bot" : L"craft_bot";
        const auto file = kind == 0 ? L"release_bot.py" : L"craft_bot.py";
        const std::array<std::filesystem::path, 3> candidates{
            root / L"tools" / folder / file,
            root.parent_path() / folder / file,
            root / folder / file,
        };
        for (const auto& script : candidates) {
            std::error_code exists_error;
            if (std::filesystem::exists(script, exists_error)) {
                command = "python \"" + Utf8Path(script) + "\" --once --delay 3";
                if (kind == 0) command += " --talents {talents}";
                command += " --result {result}";
                break;
            }
        }
    if (command.empty()) {
        g_log(LogLevel::warning, kind == 0 ? "capture: release command empty" : "capture: craft command empty");
    }
    }
    if (command.find("--delay") == std::string::npos) command += " --delay 3";
    if (command.find("--pid") == std::string::npos) command += " --pid " + std::to_string(GetCurrentProcessId());
    if (!self.storage_path.empty()) {
        const auto folder = kind == 0 ? L"release_bot" : L"craft_bot";
        const auto file = kind == 0 ? "release_bot.py" : "craft_bot.py";
        const auto position = command.find(file);
        if (position != std::string::npos) {
            auto start = command.find_last_of(" \"", position);
            start = (start == std::string::npos) ? 0 : start + 1;
            const auto token = command.substr(start, position - start + std::strlen(file));
            if (token.find(':') == std::string::npos) {
                const auto root = self.storage_path.parent_path();
                const std::array<std::filesystem::path, 3> candidates{
                    root / L"tools" / folder / file,
                    root.parent_path() / folder / file,
                    root / folder / file,
                };
                for (const auto& script : candidates) {
                    std::error_code exists_error;
                    if (std::filesystem::exists(script, exists_error)) {
                        command.replace(start, token.size(), "\"" + Utf8Path(script) + "\"");
                        break;
                    }
                }
            }
        }
    }
    if (command.empty()) {
        self.releasing = false;
        self.next_retry = GetTickCount64() + 60000;
        ResetReleasePending();
        SetStatus(kind == 0 ? "沒有配置放生命令" : "沒有配置製作命令");
        return;
    }
    const auto path = ReleaseResultPath();
    if (path.empty()) {
        self.releasing = false;
        self.next_retry = GetTickCount64() + 60000;
        ResetReleasePending();
        SetStatus("放生結果檔案路徑不可用");
        return;
    }
    std::error_code ec;
    std::filesystem::remove(path, ec);
    if (kind == 0) {
        const auto talent_marker = command.find("{talents}");
        if (talent_marker != std::string::npos) command.replace(talent_marker, 9, self.release_talents.empty() ? "t1,t2" : self.release_talents);
    }
    const auto marker = command.find("{result}");
    if (marker != std::string::npos) {
        const auto wide_path = path.wstring();
        const int bytes = WideCharToMultiByte(CP_UTF8, 0, wide_path.c_str(),
            static_cast<int>(wide_path.size()), nullptr, 0, nullptr, nullptr);
        std::string utf8(static_cast<std::size_t>(bytes > 0 ? bytes : 0), '\0');
        if (bytes > 0) WideCharToMultiByte(CP_UTF8, 0, wide_path.c_str(),
            static_cast<int>(wide_path.size()), utf8.data(), bytes, nullptr, nullptr);
        command.replace(marker, 8, "\"" + utf8 + "\"");
    }
    std::wstring wide = Widen(command);
    if (wide.empty()) {
        self.releasing = false;
        self.next_retry = GetTickCount64() + 60000;
        ResetReleasePending();
        SetStatus("放生命令無法轉換");
        return;
    }
    if (kind == 0) {
        std::string opened;
        Evaluate("return __kibo_capture.openPetBox()", opened);
        if (!opened.empty()) g_log(LogLevel::info, "capture: release open pet box: " + opened);
        Sleep(400);
    }
    g_log(LogLevel::info, "capture: task command: " + command);
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process{};
    HANDLE task_log = INVALID_HANDLE_VALUE;
    if (!self.storage_path.empty()) {
        const auto log_path = self.storage_path.parent_path() / L"task-output.log";
        SECURITY_ATTRIBUTES attributes{sizeof(attributes), nullptr, TRUE};
        task_log = CreateFileW(log_path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, &attributes,
            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (task_log != INVALID_HANDLE_VALUE) {
            startup.dwFlags |= STARTF_USESTDHANDLES;
            startup.hStdOutput = task_log;
            startup.hStdError = task_log;
        }
    }
    if (!CreateProcessW(nullptr, wide.data(), nullptr, nullptr, task_log != INVALID_HANDLE_VALUE ? TRUE : FALSE,
            CREATE_NO_WINDOW, nullptr, nullptr, &startup, &process)) {
        if (task_log != INVALID_HANDLE_VALUE) CloseHandle(task_log);
        self.releasing = false;
        self.next_retry = GetTickCount64() + 60000;
        ResetReleasePending();
        SetStatus((kind == 0 ? "啟動放生腳本失敗（錯誤碼 " : "啟動製作腳本失敗（錯誤碼 ") + std::to_string(GetLastError()) + "）");
        return;
    }
    CloseHandle(process.hThread);
    if (task_log != INVALID_HANDLE_VALUE) CloseHandle(task_log);
    g_log(LogLevel::info, std::string("capture: start task ") + (kind == 0 ? "release" : "craft"));
    self.release_process = process.hProcess;
    self.release_started = GetTickCount64();
    self.releasing = true;
    self.task_retry = false;
    self.task_command = command;
    self.task_clock_start = GetTickCount64();
    SetStatus(kind == 0 ? "正在自動放生…" : "正在自動製作…");
}

void Tick() {
    auto& self = S();
    if (!self.initialized || !self.api || !self.api->IsGameThread()) return;
    try {
        if (!self.targets_loaded && !self.storage_path.empty()) LoadTargetsFile();
        const auto now = GetTickCount64();
        if (self.releasing) { PollRelease(); return; }
    if (self.task_retry) {
        const auto now = GetTickCount64();
        if (now >= self.task_retry_at) {
            const auto waited = (now - self.task_retry_since) / 1000.0;
            self.task_retry = false;
            if (self.bound) {
                char text[96]{};
                std::snprintf(text, sizeof(text), "return __kibo_capture.addClockOffset(%.3f)", waited);
                std::string ignored;
                Evaluate(text, ignored);
            }
            if (!self.task_command.empty()) StartTask(self.task_command, self.task_kind);
        }
        return;
    }
        // 傳送在途超時保護：貼地傳送會掛 PlayerToOutStuck 抑制位置校正，
        // 若傳輸一直不結束，角色會被“釘住”無法移動。超過 6 秒強制取消。
        if (world_map::Pending()) {
            if (!self.pending_since) self.pending_since = GetTickCount64();
            else if (GetTickCount64() - self.pending_since > 6000) {
                std::string cancel_error;
                world_map::CancelTransfer(cancel_error);
                self.pending_since = 0;
                SetStatus("傳送超時已取消");
            }
        } else {
            self.pending_since = 0;
        }

        if (!self.enabled) {
            self.arrived = false;
            // 關閉狀態也把上下文推給 Lua（卡兜底 / 世界 ID），並低頻取樣點位，
            // 這樣介面上的“點位 N”“星結道具”反映的是真實資料狀態。
            std::string ignored;
            static ULONGLONG next_context{};
            if (GetTickCount64() < next_context) return;
            next_context = GetTickCount64() + 5000;
            char context[160]{};
            std::snprintf(context, sizeof(context), "return __kibo_capture.setContext(%d,%d,%d,%s,%s)",
                RegistryBallId(), self.ball_override, self.world_id, Quote(self.balls_allowed).c_str(),
                self.enabled ? "true" : "false");
            Evaluate(context, ignored);
            RefreshPoints(30000);   // 關閉狀態：30 秒才取樣一次，避免無謂遍歷
            return;
        }
        // 名單模式一輪結束後的待機：不調 Lua、不掃點位，只刷倒計時
        if (self.wait_until) {
            if (now < self.wait_until) {
                const auto remaining = (self.wait_until - now + 999) / 1000;
                if (remaining != self.wait_reported) {
                    self.wait_reported = remaining;
                    const auto minutes = remaining / 60;
                    const auto seconds = remaining % 60;
                    char text[320]{};
                    if (!self.wait_note.empty())
                        std::snprintf(text, sizeof(text), "%s（剩餘 %llu 分 %02llu 秒）", self.wait_note.c_str(),
                            static_cast<unsigned long long>(minutes), static_cast<unsigned long long>(seconds));
                    else
                        std::snprintf(text, sizeof(text), "名單模式待機：%llu 分 %02llu 秒",
                            static_cast<unsigned long long>(minutes), static_cast<unsigned long long>(seconds));
                    self.phase = "wait";
                    SetStatus(text);
                }
                if (self.idle_mine && !self.mine_exhausted) {
                    const auto remaining_ms = self.wait_until - now;
                    if (remaining_ms > static_cast<ULONGLONG>(self.idle_mine_return + 4) * 1000) {
                        if (self.mining_waiting) {
                            if (now >= self.mining_check_at) {
                                self.mining_check_at = now + 1000;
                                if (movement::CollectionTargetCleared() || now >= self.mining_timeout) {
                                    self.mining_waiting = false;
                                    self.next_mine_at = now + 500;
                                    SetStatus("礦點已破壞，前往下一個");
                                } else {
                                    SetStatus("已到達礦點，等待破壞…");
                                }
                            }
                        } else if (now >= self.next_mine_at) {
                            if (!self.mine_scanned) {
                                self.mine_scanned = true;
                                std::string scan_error;
                                const bool scanned = game_snapshot::RefreshCollection(*self.api, *self.lua, scan_error);
                                {
                                    char line[512]{};
                                    std::snprintf(line, sizeof(line), "capture: idle mine scan=%s err=%s", scanned ? "ok" : "fail", scan_error.c_str());
                                    g_log(LogLevel::info, line);
                                }
                            }
                            std::string mine_error;
                            movement::Set("collectGroup", 3, mine_error);
                            bool mine_ok = false;
                            for (const char* keyword : {"礦", "鉱", "鉄", "採掘", "採集"}) {
                                std::string keyword_error;
                                movement::SetText("collectKeyword", keyword, keyword_error);
                                mine_error.clear();
                                if (movement::Action("collectNext", mine_error)) { mine_ok = true; break; }
                            }
                            {
                                char line[512]{};
                                std::snprintf(line, sizeof(line),
                                    "capture: idle mine collectNext=%s remaining=%llu err=%s",
                                    mine_ok ? "ok" : "fail",
                                    static_cast<unsigned long long>(remaining_ms / 1000), mine_error.c_str());
                                g_log(LogLevel::info, line);
                            }
                            if (mine_ok) {
                                self.mining_active = true;
                                self.mining_waiting = true;
                                self.mining_timeout = now + 20000;
                                self.mining_check_at = now + 1500;
                                SetStatus("已到達礦點，等待破壞…");
                            } else {
                                if (self.mining_active) {
                                    self.mine_exhausted = true;
                                    self.mining_active = false;
                                    if (self.last_spot_valid) {
                                        std::string back_error;
                                        movement::Teleport(self.last_spot_x, self.last_spot_y, self.last_spot_z, back_error);
                                    }
                                    SetStatus("沒有可挖的礦了，返回記錄點");
                                } else {
                                    SetStatus("等待期挖礦：沒有可用礦點或傳送不可用");
                                    self.next_mine_at = now + 5000;
                                }
                            }
                            if (!mine_ok) {
                                std::string line = "capture: idle mine target unavailable: " + mine_error;
                                g_log(LogLevel::info, line);
                            }
                        }
                    } else if (self.mining_active || self.mining_waiting) {
                        g_log(LogLevel::info, "capture: idle mine returning to last spot");
                        self.mining_active = false;
                        self.mining_waiting = false;
                        if (self.last_spot_valid) {
                            std::string back_error;
                            movement::Teleport(self.last_spot_x, self.last_spot_y, self.last_spot_z, back_error);
                        }
                        SetStatus("挖礦結束，返回最後一個記錄點");
                    }
                }
                return;
            }
            self.wait_until = 0;
            self.mine_scanned = false;
            self.mine_exhausted = false;
            self.mining_active = false;
            self.mining_waiting = false;
            self.wait_reported = ~0ull;
            self.wait_note.clear();
            self.arrived = false;
            std::string ignored;
            Evaluate("return __kibo_capture.resumeSweep()", ignored);
            self.next_tick = 0;
            self.phase = "rescan";
            SetStatus("刷新時間到，開始下一輪名單捕捉");
        }
        if (now < self.next_retry) return;
        if (now < self.next_tick) return;
        self.next_tick = now + kTickInterval;

        PollArrival();

        // 傳送在途時不重複下發指令，等落地或超時後再讓腳本決策。
        // world_map 自己會有 3.5 秒的抑制視窗，必須以它的狀態為準，否則會刷出
        // "A ground teleport is already pending"。
        if (self.goto_pending || world_map::Pending()) { self.phase = "travel"; return; }

        RefreshPoints(3000);
        if (self.world_id > 0) { self.wait_world = self.world_id; self.spot_world = self.world_id; }

        // 點位為空時自動補掃：0 條點位通常意味著剛進圖 / 換圖，或還沒觸發過服務端雷達。
        if (self.point_count == 0 && !self.goto_pending) {
            int world{};
            std::string world_error;
            if (game_snapshot::CurrentWorldId(*self.api, world, world_error) && world > 0
                && (world != self.auto_scan_world || now >= self.next_auto_scan)) {
                std::string scan_error;
                const bool started = game_snapshot::RefreshCollection(*self.api, *self.lua, scan_error);
                self.auto_scan_world = world;
                self.next_auto_scan = now + 30000;
                self.next_points = 0;                       // 立即重建點位
                SetStatus(started ? "點位為空，已自動觸發全圖掃描"
                                  : (scan_error.empty() ? "自動全圖掃描失敗" : scan_error));
                if (!started) RememberError(scan_error.empty() ? "自動全圖掃描失敗" : scan_error);
            }
        }

        std::string directive;
        const auto tick_start = GetTickCount64();
        if (!Evaluate(BuildTickSource(), directive)) {
            RememberError(self.lua_error.empty() ? "捕捉狀態機呼叫失敗" : self.lua_error);
            return;
        }
        // 看門狗：單次腳本呼叫超過 2 秒說明掃描/反射把主執行緒拖住了，自動停用避免整局卡死。
        {
            const auto tick_cost = GetTickCount64() - tick_start;
            if (tick_cost > 2000) {
                ++self.slow_ticks;
                self.next_tick = GetTickCount64() + 5000;   // 先冷卻 5 秒，避免連續拖住主執行緒
                char message[160]{};
                std::snprintf(message, sizeof(message), "capture tick took %llu ms, pausing 5s (%d)",
                    static_cast<unsigned long long>(tick_cost), self.slow_ticks);
                SetStatus(message);
                if (self.slow_ticks >= 3) {
                    self.enabled = false;                   // 連續三次就徹底停，交給使用者手動開
                    SetStatus("capture auto-stopped after repeated slow ticks");
                }
                return;
            }
            if (tick_cost < 500) self.slow_ticks = 0;
        }
        self.error.clear();
        if (directive.starts_with("goto|")) {
            double x{}, y{}, z{};
            if (!ParseDirective(directive, x, y, z)) { RememberError("捕捉目標座標無效"); return; }
            std::string goto_error;
            if (!Goto(x, y, z, goto_error)) {
                RememberError(goto_error.empty() ? "貼地傳送被拒絕" : goto_error);
                self.arrived = true;               // 讓腳本重新評估，避免卡死在同一目標
                return;
            }
            if (self.mode == 5 || self.mode == 6) {
                self.last_spot_x = x; self.last_spot_y = y; self.last_spot_z = z; self.last_spot_valid = true;
            }
            self.phase = "travel";
            char text[96]{};
            std::snprintf(text, sizeof(text), "前往目標 %.1f , %.1f , %.1f", x, y, z);
            SetStatus(text);
            self.arrived = false;                  // 已消費本幀的到達標記
            return;
        }
        self.arrived = false;
        if (directive.starts_with("rescan")) {
            // 點位走完：立刻重掃一輪，下一幀按新資料繼續。
            self.next_points = 0;
            self.phase = "rescan";
            SetStatus(directive.size() > 7 ? directive.substr(7) : "點位已走完，重新掃描");
            return;
        }
        if (directive.starts_with("wait|")) {
            const auto parts = Split(directive, '|');
            long long seconds{};
            bool valid = false;
            if (parts.size() >= 2) {
                const auto& text = parts[1];
                const auto parsed = std::from_chars(text.data(), text.data() + text.size(), seconds);
                valid = parsed.ec == std::errc{} && parsed.ptr == text.data() + text.size() && seconds > 0;
            }
            if (!valid) { RememberError("待機時長無效"); return; }
            seconds = std::clamp<long long>(seconds, 1, 7200);
            self.wait_until = now + static_cast<ULONGLONG>(seconds) * 1000;
            self.wait_reported = ~0ull;
            self.phase = "wait";
            self.wait_note.clear();
            self.next_mine_at = 0;
            self.mining_active = false;
            self.mining_waiting = false;
            self.mine_scanned = false;
            if (parts.size() >= 3 && !parts[2].empty()) {
                self.wait_note = parts[2];
                SetStatus(self.wait_note);
            }
            return;
        }
        if (directive.starts_with("release|")) {
            g_log(LogLevel::info, "capture: cycle release requested");
            SetStatus(directive.substr(8));
            StartTask(self.release_command, 0);
            return;
        }
        if (directive.starts_with("craft|")) {
            g_log(LogLevel::info, "capture: cycle craft requested");
            SetStatus(directive.substr(6));
            StartTask(self.craft_command, 1);
            return;
        }
        if (directive.starts_with("killmode|")) {
            const auto body = directive.substr(9);
            const auto split = body.find('|');
            long long seconds = 0;
            std::string text = body;
            if (split != std::string::npos) {
                std::from_chars(body.data(), body.data() + split, seconds);
                text = body.substr(split + 1);
            }
            self.mode = 6;
            self.next_tick = 0;
            self.phase = "rescan";
            if (seconds > 0) {
                self.wait_until = now + static_cast<ULONGLONG>(seconds) * 1000;
                self.wait_reported = ~0ull;
                self.wait_note = text;
            }
            SetStatus(text.empty() ? "轉殺怪模式" : text);
            return;
        }
        if (directive.starts_with("busy|")) {
            self.phase = "busy";
            SetStatus(directive.substr(5));
            return;
        }
        if (directive.starts_with("idle")) {
            self.phase = "idle";
            SetStatus(directive.size() > 5 ? directive.substr(5) : "待機");
            return;
        }
        if (directive.starts_with("ERR|")) {
            self.phase = "idle";
            RememberError(directive.substr(4));
            return;
        }
        self.phase = "idle";
        SetStatus(directive);
    } catch (const std::exception& exception) {
        RememberError(exception.what());
    } catch (...) {
        RememberError("捕捉狀態機異常");
    }
}

bool Stop(std::string& error) {
    error.clear();
    auto& self = S();
    if (!self.api) return true;
    try {
        if (!self.api->IsGameThread()) { error = "停止捕捉必須在 Unity 遊戲執行緒"; return false; }
        self.enabled = false;
        if (self.releasing) {
            if (self.release_process) { TerminateProcess(self.release_process, 1); CloseHandle(self.release_process); self.release_process = nullptr; }
            self.releasing = false;
        }
        self.goto_pending = false;
        self.arrived = false;
        std::string ignored;
        Evaluate("return __kibo_capture.stop()", ignored);
        std::string cancel_error;
        world_map::CancelTransfer(cancel_error);
        self.phase = "idle";
        self.status.clear();
        self.error.clear();
        self.lua_error.clear();
        self.reasons.clear();
        self.initialized = false;
        self.bound = false;
        self.api = nullptr;
        self.lua = nullptr;
        return true;
    } catch (const std::exception& exception) { error = exception.what(); return false; }
}

bool Available(std::string_view) {
    // 傳送是否可用在使用時報給使用者：目標就在身邊時不需要傳送，仍應允許捕捉。
    return S().initialized;
}

std::string Reason(std::string_view key) {
    auto& self = S();
    if (!self.initialized) return self.init_error.empty() ? "捕捉尚未初始化" : self.init_error;
    if ((key == "enabled" || key == "nearMode" || key == "mapMode" || key == "scan" || key == "reset")
        && !world_map::Available("groundTeleport")) {
        auto why = world_map::Reason("groundTeleport");
        return why.empty() ? "貼地傳送不可用" : why;
    }
    const auto found = self.reasons.find(std::string(key));
    if (found != self.reasons.end()) return found->second;
    return {};
}

std::string SnapshotJson() {
    auto& self = S();
    const auto now = GetTickCount64();
    if (now < self.snapshot_at) return self.snapshot;
    self.snapshot_at = now + 300;
    if (!self.initialized || !self.lua) {
        Json fallback{{"ready", false}};
        if (!self.init_error.empty()) fallback["initError"] = self.init_error;
        else if (!self.lua_error.empty()) fallback["initError"] = self.lua_error;
        self.snapshot = fallback.dump();
        return self.snapshot;
    }
    std::string text;
    std::string error;
    if (!self.lua->Evaluate("return __kibo_capture.snapshot()", text, error)) {
        Json fallback{{"ready", false}, {"error", error.empty() ? "捕捉快照不可用" : error}};
        self.snapshot = fallback.dump();
        return self.snapshot;
    }
    try {
        auto document = Json::parse(text);
        document["ready"] = true;
        document["enabled"] = self.enabled;
        document["mode"] = self.mode == 1 ? "map" : (self.mode == 2 ? "dex" : (self.mode == 4 ? "list" : (self.mode == 5 ? "spot" : "near")));
        document["phase"] = self.phase;
        document["status"] = self.status;
        document["error"] = self.error;
        document["dexLimit"] = self.dex_limit;
        document["radius"] = self.radius;
        document["hpPercent"] = self.hp_percent;
        document["weakenBoss"] = self.weaken_boss;
        document["arrived"] = self.arrived;
        document["travel"] = self.goto_pending;
        document["points"] = self.point_count;
        document["ballFallback"] = RegistryBallId();
        document["ballSetting"] = self.ball_override;
        document["tpDelay"] = self.tp_delay;
        document["capDelay"] = self.cap_delay;
        document["skipAir"] = self.skip_air;
        document["autoEnter"] = self.auto_enter;
        document["skipBoss"] = self.skip_boss;
        document["pointOnce"] = self.point_once;
        document["respawnSeconds"] = self.respawn_seconds;
        document["verifyCapture"] = self.verify_capture;
        document["spotRadius"] = self.spot_radius;
        document["spotStagger"] = self.spot_stagger;
        document["spotAttempts"] = self.spot_attempts;
        document["spotBatch"] = self.spot_batch;
        try {
            auto& spawns = SpotWorldNode(self.spot_world)["spawns"];
            document["spotSpawns"] = static_cast<std::int64_t>(spawns.size());
            Json list = Json::array();
            int index = 0;
            for (const auto& point : spawns) {
                if (!point.is_object() || list.size() >= 200) continue;
                list.push_back(Json{{"index", index}, {"x", point.value("x", 0.0)}, {"z", point.value("z", 0.0)}});
                ++index;
            }
            document["spotList"] = std::move(list);
        } catch (...) {}
        try {
            auto& worlds = WaitsDoc()["worlds"];
            const auto found = worlds.find(std::to_string(WaitWorldId()));
            const bool has = found != worlds.end() && found->is_object();
            document["waitPoint"] = has;
            if (has) { document["waitX"] = found->value("x", 0.0); document["waitZ"] = found->value("z", 0.0); }
        } catch (...) {}
        document["waitNote"] = self.wait_note;
        document["waitRemain"] = (self.wait_until && now < self.wait_until)
            ? static_cast<double>(self.wait_until - now) / 1000.0 : 0.0;
        document["ballsAllowed"] = self.balls_allowed;
        document["pointsError"] = self.points_error;
        document["pointsTotal"] = self.point_total;
    document["pointsGroup"] = self.point_group;
        document["pointsAge"] = self.points_at ? static_cast<double>(now - self.points_at) / 1000.0 : 0.0;
        Json wanted = Json::array();
        for (const auto& name : self.targets) wanted.push_back(name);
        document["wanted"] = std::move(wanted);
        // Mirror the script's new log lines into kibo.log (newest last), then remember them.
        if (const auto logs = document.find("log"); logs != document.end() && logs->is_array()) {
            std::vector<std::string> fresh;
            for (const auto& entry : *logs) {
                if (!entry.is_string() || fresh.size() >= 8) break;
                auto line = entry.get<std::string>();
                if (std::find(self.forwarded_log.begin(), self.forwarded_log.end(), line) != self.forwarded_log.end()) break;
                fresh.push_back(std::move(line));
            }
            for (auto it = fresh.rbegin(); it != fresh.rend(); ++it) g_log(LogLevel::info, "capture: " + *it);
            for (auto& line : fresh) self.forwarded_log.push_back(std::move(line));
            while (self.forwarded_log.size() > 64) self.forwarded_log.pop_front();
        }
        self.snapshot = document.dump();
    } catch (const std::exception& exception) {
        Json fallback{{"ready", false}, {"error", std::string("捕捉快照解析失敗: ") + exception.what()}};
        self.snapshot = fallback.dump();
    }
    return self.snapshot;
}

std::string TargetsText() {
    const auto& self = S();
    return self.targets_text;
}

std::uint64_t TargetsRevision() noexcept {
    const auto& self = S();
    return self.targets_revision;
}
}
