#pragma once
#include <cstdint>
#include <string>
#include <string_view>
namespace kibo { class Il2cpp; }
namespace kibo::world_map {
// Game dispatcher only. GroundTeleport is also used by collectible navigation.
bool Initialize(Il2cpp&, std::string& error);
bool Owns(std::string_view key);
bool Available(std::string_view key);
std::string Reason(std::string_view key);
bool Set(std::string_view key, double value, std::string& error);
bool Action(std::string_view key, std::string& error);
bool GroundTeleport(double x, double y, double z, bool has_height, double search_height, std::string& error);
// Cancel only the transfer; retain bindings and any independent exploration scope.
bool CancelTransfer(std::string& error);
// Cancel only the same transfer generation; stale or zero ids are harmless.
bool CancelTransfer(std::uint64_t transfer_id, std::string& error);
std::uint64_t PendingTransferId();
// Exploration holds the original 0x6FF90 scope independently of a pending transfer.
bool SetNoRepatriation(bool enabled, std::string& error);
bool Pending();
void Tick();
bool Stop(std::string& error);
}
