#include "kibo/menu_collection.hpp"
#include <iostream>
#include <stdexcept>

namespace {
using Json=nlohmann::json;
void Check(bool value,const char* message) { if(!value) throw std::runtime_error(message); }
Json Row(int id,double x) {
    return {{"id",id},{"teleport_id",id},{"name","target"},{"x",x},{"y",0},{"z",0},{"completed",false}};
}
Json Collection(const char* metric,Json rows) {
    return {{"official",{{"details",{{"metric",metric},{"items",std::move(rows)}}}}}};
}
}
int main() {
    using namespace kibo::menu;
    try {
        CollectionDetailSelection detail;
        detail.minimap_guide=true; detail.metric=11; detail.egg_filter=2;
        auto normal=Row(1,1); normal["name"]="普通のキボのタマゴ";normal["egg_tier"]=0;
        auto special=Row(2,2);special["name"]="輝くキボのタマゴ";special["egg_tier"]=2;
        auto second=special;second["id"]=3;second["teleport_id"]=3;
        auto collection=Collection("kibo_eggs",Json::array({normal,special,second}));
        auto target=FindNearestMinimapTarget(collection,detail,{0,0,0},true);
        Check(target.valid && target.id==2,"JP egg tier must use canonical table metadata over a misleading spawner name");
        MarkMinimapTargetCompleted(collection,11,2);
        target=FindNearestMinimapTarget(collection,detail,{0,0,0},true);
        Check(target.valid && target.id==3,"the second egg in the same nest must remain selectable");
        MarkMinimapTargetCompleted(collection,11,3);
        Check(!FindNearestMinimapTarget(collection,detail,{0,0,0},true).valid,"completed eggs must be skipped");
        detail.metric=10;detail.gather_name="鉱石";
        auto herb=Row(4,1);herb["name"]="薬草";
        auto ore=Row(5,3);ore["name"]="鉱石";
        collection=Collection("gatherables",Json::array({herb,ore}));
        Check(FindNearestMinimapTarget(collection,detail,{0,0,0},true).id==5,"gathering guide must apply the item filter");
        Check(!FindNearestMinimapTarget(collection,detail,{0,0,0},false).valid,"guide needs a valid player position");
        detail.minimap_guide=false;
        Check(!FindNearestMinimapTarget(collection,detail,{0,0,0},true).valid,"disabled guide must not select a target");
        detail.minimap_guide=true;detail.metric=5;detail.rare=true;
        auto ordinary=Row(6,1);ordinary["rare"]=false;
        auto rare=Row(7,5);rare["rare"]=true;
        collection={{"official",{{"details",{{"metric","starlinks"},{"detect_items",Json::array({ordinary,rare})}}}}}};
        Check(FindNearestMinimapTarget(collection,detail,{0,0,0},true).id==7,"rare-only tracking must apply before nearest selection");
        std::cout<<"collection minimap filters passed\n";
        return 0;
    } catch(const std::exception& exception) { std::cerr<<exception.what()<<'\n';return 1; }
}
