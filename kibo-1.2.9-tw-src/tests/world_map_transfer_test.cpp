// Exercise production transfer ownership and restoration without the game runtime.
#include "../src/features/world_map.cpp"
#include <iostream>

namespace {
bool restore_failure{};
void Check(bool ok,const char* message) {
    if(!ok) throw std::runtime_error(message);
}
}
namespace kibo {
MethodHook::~MethodHook() = default;
bool Il2cpp::IsGameThread() const noexcept { return true; }
ManagedObject* Il2cpp::Invoke(const void*,void*,void**,std::string& error) const {
    if(restore_failure) error="restore failed";
    return nullptr;
}
void* Il2cpp::FindClass(std::string_view,std::string_view) const { std::abort(); }
void* Il2cpp::FindClassUnique(std::string_view) const { std::abort(); }
const void* Il2cpp::FindMethod(void*,std::string_view,std::span<const std::string_view>,std::string_view,bool) const { std::abort(); }
void* Il2cpp::FindField(void*,std::string_view,std::string_view,bool) const { std::abort(); }
bool Il2cpp::ResolveMethodDispatch(const void*,MethodDispatch&,std::string&) const { std::abort(); }
bool Il2cpp::ValidateHookBody(const void*,std::string_view,std::string&,bool*) const { std::abort(); }
bool Il2cpp::ProfileInteger(std::string_view,int&,std::string&) const { std::abort(); }
bool MethodHook::Install(const Il2cpp&,const void*,void*,void**,std::string&) { std::abort(); }
bool MethodHook::Disable(std::string&) { std::abort(); }
bool MethodHook::Remove(std::string&) { std::abort(); }
std::string MethodHook::CoverageError() const { std::abort(); }
}
namespace kibo::movement {
bool Teleport(double,double,double,std::string&) { std::abort(); }
bool GetPosition(double&,double&,double&,std::string&) { std::abort(); }
}

int main() {
    using namespace kibo::world_map;
    try {
        kibo::Il2cpp runtime;
        api=&runtime;
        std::string error;
        transfer.id=10; transfer.active=true;
        Check(PendingTransferId()==10,"pending transfer has no generation");
        Check(CancelTransfer(0,error) && Pending(),"unowned cancellation changed the transfer");
        Check(CancelTransfer(9,error) && Pending(),"stale cancellation changed the transfer");
        transfer.id=11;
        Check(CancelTransfer(10,error) && Pending(),"mining cancelled a replacement transfer");
        Check(CancelTransfer(11,error) && !Pending(),"owned transfer was not cancelled");

        transfer.id=12; transfer.active=transfer.checks_owned=true;
        transfer.component=std::make_unique<kibo::ManagedRoot>();
        restore_failure=true;
        Check(!CancelTransfer(12,error) && error=="restore failed" && transfer.checks_owned,
            "failed restoration lost its owner or error");
        restore_failure=false;
        Check(CancelTransfer(12,error) && !transfer.checks_owned && !Pending(),
            "owned restoration could not be retried after the active flag cleared");
        std::cout<<"owned map transfer cancellation passed\n";
        return 0;
    } catch(const std::exception& error) {
        std::cerr<<error.what()<<'\n'; return 1;
    }
}
