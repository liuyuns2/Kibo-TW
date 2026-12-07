#pragma once
#include "kibo/il2cpp.hpp"
#include <stdexcept>

namespace kibo {
// HeroEntity/MonsterEntity/ItemEntity can hide Entity.data with a more specific
// field. Read the explicitly declared base storage, never a same-named shadow.
// Null base storage is legitimate while an entity is being created/recycled.
inline ManagedObject* ReadEntityBaseData(const Il2cpp& api, ManagedObject* entity) {
    if (!api.IsGameThread()) throw std::runtime_error("Entity data access requires the Game thread");
    if (!entity) throw std::runtime_error("Entity object is unavailable");
    auto* declared=api.FindClassInImage("Assembly-CSharp","Lens.Gameplay.Modules.BigWorld","Entity");
    if (!declared || api.class_is_valuetype(declared)) throw std::runtime_error("Entity declaration metadata is unavailable");
    const auto derives=[&](ManagedObject* object,void* base) {
        auto* klass=api.object_get_class(object);
        for (unsigned depth=0;klass && depth<256;++depth,klass=api.class_get_parent(klass))
            if (klass==base) return true;
        return false;
    };
    if (!derives(entity,declared)) throw std::runtime_error("Entity data owner does not derive from the game Entity class");
    auto* field=api.FindField(declared,"data","Lens.Gameplay.Modules.BigWorld.BaseData",false);
    if (!field) throw std::runtime_error("Entity.data is not the required instance BaseData field");
    auto* data_class=api.class_from_type(api.field_get_type(field));
    if (!data_class || api.class_is_valuetype(data_class)) throw std::runtime_error("Entity.data is not a reference to BaseData");
    ManagedObject* data{};api.field_get_value(entity,field,&data);
    if (!data) return nullptr;
    if (!derives(data,data_class)) throw std::runtime_error("Entity.data does not contain a BaseData instance");
    return data;
}
}
