#pragma once
#include <filesystem>
#include <string>
#include <string_view>

namespace kibo {
// Pure native format/file bridge. Load/Save belong on the worker; Parse/Format
// do not access the filesystem or managed runtime. Outputs change on success.
class SkinRecords final {
public:
    // Native records JSON, deliberately distinct from world::SaveSelections:
    // {schemaVersion:1,format:"kibo.skins.cfg",unlocks:{heroSkins,playerDress,
    // petSkins,dormSkins},heroes:{configId:positiveInt32Skin},
    // pets:{guid64:nonzeroUInt32Skin},dorm:{hero:nonzeroSignedInt32Skin},
    // player:{meta:null|{sex:uint32,clothesid:uint32,wear:bool},parts:[
    // {type:uint32,id:nonzeroUInt32,stocks:uint32,colors:[{index,colorId}],
    // colorFormularIds:[uint32]}]}}. Parts/colors/formulas retain duplicates.
    static bool Parse(std::string_view cfg, std::string& records_json, std::string& error);
    static bool Format(std::string_view records_json, std::string& cfg, std::string& error);
    // Missing file is success with found=false and leaves records_json intact.
    static bool Load(const std::filesystem::path& runtime_root, std::string& records_json,
                     bool& found, std::string& error);
    static bool Save(const std::filesystem::path& runtime_root, std::string_view records_json,
                     std::string& error);
};
}
