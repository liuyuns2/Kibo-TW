// Exercise the real state transitions without loading a game or Lua runtime.
#include "../src/features/catch.cpp"
#include <iostream>

namespace {
int mine_cancellations{}, transfer_cancellations{};
int teleports{}, current_world{1}, mine_scan_result{};
bool transfer_pending{}, teleport_failure{}, mine_cancel_failure{}, lua_failure{};
std::vector<std::string> lua_calls;
void Check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
}

namespace kibo {
bool Il2cpp::IsGameThread() const noexcept { return true; }
void CloseMenuForAutomation() noexcept { std::abort(); }
bool LuaBridge::Evaluate(std::string_view source, std::string& result, std::string& error) const {
    if (lua_failure) { error="scan bridge failed"; return false; }
    lua_calls.emplace_back(source); result="ok"; return true;
}
}
namespace kibo::movement {
void CancelMineCollection() {
    ++mine_cancellations;
    if(mine_cancel_failure) throw std::runtime_error("mine restoration blocked");
}
bool Teleport(double x,double y,double z,std::string& error) {
    Check(x==10 && y==20 && z==30,"wrong mining return position");
    ++teleports;
    if (teleport_failure) { error="return blocked"; return false; }
    return true;
}
bool GetPosition(double&,double&,double&,std::string&) { throw std::logic_error("unexpected position read"); }
bool CollectionTargetCleared() { throw std::logic_error("unexpected collection read"); }
bool CollectNextMine(std::string&) { throw std::logic_error("unexpected mining"); }
int MineCollectionStatus(std::string& error) { error="no ore"; return mine_scan_result; }
}
namespace kibo::world_map {
bool Available(std::string_view) { return true; }
std::string Reason(std::string_view) { return {}; }
bool CancelTransfer(std::string&) { ++transfer_cancellations; return true; }
bool CancelTransfer(std::uint64_t,std::string&) { ++transfer_cancellations; return true; }
std::uint64_t PendingTransferId() { return transfer_pending?123:0; }
bool GroundTeleport(double,double,double,bool,double,std::string&) { throw std::logic_error("unexpected ground teleport"); }
bool Pending() { return transfer_pending; }
}
namespace kibo::game_snapshot {
nlohmann::json CaptureCollection(Il2cpp&,const LuaBridge&) { throw std::logic_error("unexpected collection scan"); }
bool RefreshCollection(Il2cpp&,const LuaBridge&,std::string&) { throw std::logic_error("unexpected collection refresh"); }
bool CurrentWorldId(Il2cpp&,int& world,std::string&) { world=current_world; return true; }
}

int main() {
    using namespace kibo::capture;
    try {
        auto& state=S();
        kibo::LuaBridge lua;
        state.initialized=state.bound=true; state.lua=&lua;
        std::string error;
        lua_failure=true;
        Check(!UiCommand("scan",{},error) && error=="scan bridge failed","scan failure was reported as success");
        lua_failure=false;
        auto set=[&](std::string_view key, double value) { Check(Set(key,value,error),error.c_str()); };
        for (const auto [key,mode] : std::initializer_list<std::pair<std::string_view,int>>{
            {"nearMode",0},{"mapMode",1},{"dexMode",2},{"listMode",4},{"spotMode",5},{"killMode",6}}) {
            state.mode=state.selected_mode=(mode==0?6:0);
            state.wait_until=999; state.wait_reported=42; state.wait_note="previous route";
            state.next_tick=state.next_retry=999; state.goto_pending=true; state.goto_deadline=999;
            state.mining_scanning=state.mining_active=state.mining_waiting=true;
            state.mine_exhausted=true; state.task_retry=true; state.releasing=true;
            const auto mines=mine_cancellations, transfers=transfer_cancellations;
            const auto calls=lua_calls.size();
            set(key,1);
            Check(state.mode==mode && state.selected_mode==mode,"mode selection failed");
            Check(!state.wait_until && state.wait_reported==~0ull && state.wait_note.empty(),"old mode countdown survived");
            Check(!state.next_tick && !state.next_retry && !state.goto_pending && !state.goto_deadline,"old mode retry or transfer survived");
            Check(!state.task_retry && !state.releasing,"old mode helper survived");
            Check(!state.mining_scanning && !state.mining_active && !state.mining_waiting && !state.mine_exhausted,"old mode mining survived");
            Check(mine_cancellations>mines && transfer_cancellations>transfers,"mode change did not cancel game work");
            Check(std::find(lua_calls.begin()+calls,lua_calls.end(),"return __kibo_capture.stop()")!=lua_calls.end(),"old Lua work survived mode change");
            state.wait_until=999;
            set(key,1); Check(state.wait_until==999,"same mode reset countdown");
            set(key,0); Check(state.wait_until==999,"disabled mode toggle reset countdown");
        }
        for (const bool resume : {false,true}) {
            set("resumeTimer",resume?1:0);
            state.mode=state.selected_mode=5; state.wait_until=999;
            set("enabled",0); set("enabled",1);
            Check(state.wait_until==(resume?999ull:0ull),"pause/resume ignored countdown preference");
        }
        kibo::Il2cpp runtime;
        state.api=&runtime;
        state.enabled=state.idle_mine=true;
        state.last_spot_valid=true; state.last_spot_world=1;
        state.last_spot_x=10; state.last_spot_y=20; state.last_spot_z=30;
        state.wait_until=GetTickCount64()+10000;
        state.mining_active=state.mining_waiting=true;
        teleport_failure=true;
        Tick();
        Check(state.error=="return blocked","failed mining return was reported as success");
        Check(state.mining_active,"failed mining return cannot be retried");
        teleport_failure=false;
        transfer_pending=true;
        const auto before=teleports;
        Tick();
        Check(teleports==before,"mining return overwrote an unrelated pending transfer");
        transfer_pending=false;
        Tick();
        Check(!state.mining_active && !state.mining_waiting && teleports==before+1,"mining return did not retry after the transfer finished");

        state.wait_until=GetTickCount64()+60000;
        state.mining_active=state.mining_scanning=true;
        state.mining_check_at=0;
        mine_scan_result=-1; teleport_failure=true;
        Tick();
        const auto before_exhausted_retry=teleports;
        teleport_failure=false;
        Tick();
        Check(state.mine_exhausted && !state.mining_active && teleports==before_exhausted_retry+1,
            "ore exhaustion did not retry a failed return before starting another scan");
        state.mine_exhausted=false;

        state.mining_active=state.mining_waiting=true;
        mine_cancel_failure=true;
        Check(!Set("idleMine",0,error) && state.idle_mine && state.mining_active,
            "failed mining cancellation disabled its retry path");
        Check(error=="mine restoration blocked","mining cancellation error was lost");
        mine_cancel_failure=false;
        set("idleMine",0);
        Check(!state.idle_mine && !state.mining_active && state.wait_until,
            "closing idle mining did not finish its return and retain the wait");

        state.idle_mine=state.mining_active=state.mining_waiting=true;
        state.wait_until=GetTickCount64()+14000;
        state.next_retry=GetTickCount64()+60000;
        current_world=2;
        const auto before_world_change=teleports;
        Tick();
        Check(!state.wait_until && !state.mining_active && !state.last_spot_valid,
            "world change retained the old mining wait");
        Check(teleports==before_world_change,"world change returned to old-world mining coordinates");
        current_world=1;

        transfer_pending=true;
        state.mining_active=state.mining_waiting=true;
        state.goto_transfer_id=0;
        set("enabled",0);
        Check(transfer_pending && !state.enabled && !state.mining_active,
            "disabling capture cancelled an unrelated transfer or retained mining");
        state.enabled=true; state.mining_scanning=true;
        set("dexMode",1);
        Check(transfer_pending && !state.mining_scanning,"mode change cancelled an unrelated transfer or retained mining");
        Check(Stop(error),error.c_str());
        Check(transfer_pending && !state.initialized,"capture cleanup cancelled an unrelated transfer");
        std::cout<<"capture mode transitions and pause/resume passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr<<error.what()<<'\n'; return 1;
    }
}
