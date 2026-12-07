// Exercise the production wardrobe path with an IL2CPP boundary double.
// JP tables can expose keys without allocating the legacy offset dictionary.
#include "../src/features/world_wardrobe.cpp"
#include <iostream>

namespace kibo {
struct ManagedObject {
    int kind{};
    int value{};
};
}
namespace {
using kibo::ManagedObject;
enum { Reference, Integer, Boolean, Iterator, Unsigned };
enum MethodId { Instance, Count, Begin, Move, Current, Dispose, Constructor,
                SetUnlocks, Sync, ArraySet, Manager, Player, UnlockedCount };
int methods[13]{};
int classes[5]{};
ManagedObject table, player, manager, unlocks, response;
ManagedObject iterator{Iterator}, scalar{Integer}, flag{Boolean};
std::vector<std::unique_ptr<ManagedObject>> allocations;
std::vector<int> rows{101, 0, -1, 205, 309};
std::vector<std::uint32_t> submitted;
int disposed{}, syncs{};
bool fail_current{};

void Check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
const void* Method(MethodId id) { return &methods[id]; }
ManagedObject* Allocate(int kind = Reference) {
    allocations.push_back(std::make_unique<ManagedObject>(ManagedObject{kind}));
    return allocations.back().get();
}
}
namespace kibo {
bool Il2cpp::IsGameThread() const noexcept { return true; }
ManagedObject* Il2cpp::Invoke(const void* method, void* instance, void** args,
                              std::string& error) const {
    error.clear();
    if (method == Method(Instance)) return &table;
    if (method == Method(Manager)) return &manager;
    if (method == Method(Player)) return &player;
    if (method == Method(Count) || method == Method(UnlockedCount)) {
        scalar.value = method == Method(Count) ? static_cast<int>(rows.size()) : 2;
        return &scalar;
    }
    if (method == Method(Begin)) { iterator.value = -1; return &iterator; }
    if (method == Method(Move)) {
        Check(instance == &iterator.value, "iterator must be invoked as an unboxed value type");
        flag.value = ++iterator.value < static_cast<int>(rows.size());
        return &flag;
    }
    if (method == Method(Current)) {
        if (fail_current) { error = "key reader failed"; return nullptr; }
        scalar.value = rows.at(iterator.value); return &scalar;
    }
    if (method == Method(Dispose)) { ++disposed; return nullptr; }
    if (method == Method(Constructor)) return nullptr;
    if (method == Method(ArraySet)) {
        auto* boxed = static_cast<ManagedObject*>(args[0]);
        submitted.at(*static_cast<int*>(args[1])) = static_cast<std::uint32_t>(boxed->value);
        return nullptr;
    }
    if (method == Method(SetUnlocks)) return nullptr;
    if (method == Method(Sync)) {
        Check(instance == &player, "unlock response targeted another player");
        ++syncs; return nullptr;
    }
    throw std::runtime_error("unexpected managed invocation");
}
const void* Il2cpp::FindMethod(void*, std::string_view name,
        std::span<const std::string_view> args, std::string_view result, bool is_static) const {
    Check(!is_static && args.empty(), "unexpected enumerator method shape");
    if (name == "GetKeysEnumerator" && result == "@value") return Method(Begin);
    if (name == "MoveNext" && result == "System.Boolean") return Method(Move);
    if (name == "get_Current" && result == "System.Int32") return Method(Current);
    if (name == "Dispose" && result == "System.Void") return Method(Dispose);
    if (name == "get_Count" && result == "System.Int32") return Method(UnlockedCount);
    throw std::runtime_error("unexpected method lookup");
}
void* Il2cpp::FindClass(std::string_view, std::string_view) const { std::abort(); }
void* Il2cpp::FindClassUnique(std::string_view) const { std::abort(); }
void* Il2cpp::FindField(void*, std::string_view, std::string_view, bool) const { std::abort(); }
std::string Il2cpp::TypeName(const void*) const { std::abort(); }
std::string Il2cpp::String(ManagedObject*) const { std::abort(); }
std::size_t Il2cpp::ArrayLength(ManagedObject*) const { std::abort(); }
ManagedObject* Il2cpp::ArrayElement(ManagedObject*, std::size_t, std::string&) const { std::abort(); }
}
namespace kibo::world {
bool CompletePacket(ManagedObject*, ManagedObject*, int, std::string&) { std::abort(); }
}

int main() {
    using namespace kibo::world_wardrobe;
    kibo::Il2cpp runtime;
    try {
        runtime.gchandle_new = [](ManagedObject* o, bool) -> void* { return o; };
        runtime.gchandle_get_target = [](void* o) { return static_cast<ManagedObject*>(o); };
        runtime.gchandle_free = [](void*) {};
        runtime.object_get_class = [](ManagedObject* o) -> void* { return &classes[o->kind]; };
        runtime.class_is_valuetype = [](void* c) { return c != &classes[Reference]; };
        runtime.class_value_size = [](void* c, std::uint32_t*) -> std::int32_t {
            return c == &classes[Boolean] ? sizeof(bool) : sizeof(int);
        };
        runtime.object_unbox = [](ManagedObject* o) -> void* { return &o->value; };
        runtime.object_new = [](void* c) {
            return c == &classes[Unsigned] ? Allocate(Unsigned) : &response;
        };
        runtime.array_new = [](void*, std::size_t count) {
            submitted.assign(count, 0); return Allocate();
        };
        runtime.field_get_value = [](ManagedObject* owner, void*, void* out) {
            // The offset dictionary is null; the player's owned-clothes set is valid.
            *static_cast<ManagedObject**>(out) = owner == &player ? &unlocks : nullptr;
        };
        api = &runtime;
        b.table = Method(Instance); b.table_count = Method(Count); b.table_keys = Method(Begin);
        b.manager = Method(Manager); b.player = Method(Player);
        b.u32 = &classes[Unsigned]; b.sync_ctor = Method(Constructor);
        b.set_unlocks = Method(SetUnlocks); b.sync_clothes = Method(Sync);
        b.array_set = Method(ArraySet);
        snapshot = std::make_unique<Snapshot>(); snapshot->player = Hold(&player);

        Unlock();
        Check(submitted == std::vector<std::uint32_t>{101, 205, 309} && syncs == 1,
              "JP key-list table did not unlock every positive clothing ID");
        Check(disposed == 1, "clothing iterator was not disposed after success");

        ready = true; clothing_catalog_known = false;
        const auto status = ReadSnapshot();
        Check(status.error.empty() && status.counts_known && status.clothing_count == 3 &&
              status.unlocked_count == 2, "wardrobe counts still depend on the offset dictionary");

        fail_current = true;
        try { Unlock(); Check(false, "failed key reader was accepted"); }
        catch (const std::runtime_error& e) { Check(std::string(e.what()) == "key reader failed", "reader error was lost"); }
        Check(disposed == 3 && syncs == 1, "failed enumeration leaked or partially unlocked clothes");
        fail_current = false; rows.clear(); clothing_catalog_known = false;
        const auto empty = ReadSnapshot();
        Check(!empty.counts_known && !clothing_catalog_known && !empty.error.empty(),
              "empty clothing table was cached as a complete catalog");
        snapshot.reset(); api = nullptr;
        std::cout << "wardrobe JP table enumeration passed\n";
        return 0;
    } catch (const std::exception& error) {
        snapshot.reset();
        std::cerr << error.what() << '\n'; return 1;
    }
}
