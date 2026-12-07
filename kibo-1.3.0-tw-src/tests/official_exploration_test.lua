local function upvalue(fn, name)
  for i = 1, 100 do
    local key, value = debug.getupvalue(fn, i)
    if not key then break end
    if key == name then return value end
  end
  error("missing production upvalue: " .. name)
end
local source = arg and arg[1] or "src/lua/official_exploration.lua"
assert(loadfile(source))()
local snapshot = __kibo_official_exploration.snapshot
local inner = upvalue(snapshot, "snapshotInner")
local progress = upvalue(inner, "progress")
local details = upvalue(inner, "detailSnapshot")
local mission = {num=2, complete=false}
local store = {GetMissionInfoById=function() return mission end}
local count, complete = progress(store, {id=1, areaTotal=4})
assert(count == 2 and complete == false, "partial multi-target progress must remain incomplete")
count, complete = progress(store, {id=1, areaTotal=1})
assert(count == 2 and complete == true, "positive single-target progress must be complete")
mission = {num=0, complete=false}
count, complete = progress(store, {id=1, areaTotal=4})
assert(count == 0 and complete == false, "zero progress must remain incomplete")
local checked
CS={Lens={Gameplay={UI={StoreManager={},PlayableStore={}}}}}
xlua={get_generic_method=function()
  return function() return function()
    return {CheckIsCompleted=function(_, id) checked=id; return true end}
  end end
end}
local result = details(1,"challenges",{{metric="challenges",kind="challenge",id=7,
  areaId=1,name="challenge",tag="test",entryId=8,teleportId=7,playId=42}}, {}, {[7]=false})
assert(checked == 42 and result:find('"completed":true',1,true), "challenges must query official PlayableStore by play ID")
assert(result:find('"play_id":42',1,true), "challenge guide must receive the play ID")
print("official exploration: 5 assertions passed")
