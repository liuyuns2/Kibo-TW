-- Exercise the production selectors and state machine; replace game/protocol boundaries only.
local function upvalue(fn, name, replacement)
  for i = 1, 100 do
    local key, value = debug.getupvalue(fn, i)
    if not key then break end
    if key == name then
      if replacement ~= nil then debug.setupvalue(fn, i, replacement) end
      return value
    end
  end
  error('missing upvalue ' .. name)
end

local function creature(fields)
  local row = {entity_id=42, uuid='u42', name='ハルション', name_known=true,
    pet_id=500045, catchable=true, boss=false, distance=3, x=3, y=0, z=0}
  for key, value in pairs(fields or {}) do row[key] = value end
  return row
end

local function context(rows)
  __kibo_capture = nil
  assert(loadfile('src/lua/capture.lua'))()
  local S, submitted = __kibo_capture, {}
  local handles = {}
  for _, row in ipairs(rows) do handles[row.entity_id] = row end
  local em = {ControllingHeroEntity='hero', GetEntity=function(id) return handles[id] end}
  upvalue(S.tick, 'now', function() return 100 end)
  upvalue(S.tick, 'playerPosition', function() return {x=0,y=0,z=0} end)
  upvalue(S.tick, 'entityManager', function() return em end)
  upvalue(S.tick, 'entityOf', function(handle)
    if handle == 'hero' then return {}, {} end
    if handle then return handle, {UUID=handle.uuid} end
  end)
  upvalue(S.tick, 'rowFromHandle', function(handle)
    local fresh = {}
    for key, value in pairs(handle) do fresh[key] = value end
    fresh.dex = nil -- rowFromHandle defers dex queries to its callers.
    return fresh
  end)
  upvalue(S.tick, 'tryCatchable', function(handle) return handle.catchable end)
  upvalue(S.tick, 'dexCount', function(_, handle) return handle.dex, 'test' end)
  upvalue(S.tick, 'scanNear', function() return rows end)
  upvalue(S.tick, 'captureState', function() return {stage='idle'} end)
  upvalue(S.tick, 'advanceCapture', function() end)
  upvalue(S.tick, 'beginCapture', function(row)
    submitted[#submitted + 1] = row
    return true
  end)
  S.toastFiltered, S.world = true, 1
  local function tick(mode, allowUnknown, targets)
    return S.tick(mode,35,5,12,false,15,allowUnknown,false,targets or '',nil,
      0,0,1,0,0,false,'',true,true,false,false,false,false)
  end
  return S, submitted, tick
end

local failed = 0
local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then print('PASS ' .. name)
  else failed=failed+1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end

check('unknown dex requires an enabled option, a pet id and current catchability', function()
  for _, fields in ipairs({{}, {pet_id=0}, {catchable=false}, {pet_id=0,catchable=false}}) do
    for _, allow in ipairs({false,true}) do
      local candidate=creature(fields)
      local S=context({candidate})
      local pick=upvalue(S.tick,'pickNear')
      local expected=allow and candidate.pet_id>0 and candidate.catchable
      assert((pick(35,5,allow,false)~=nil)==expected,
        'near selection (including close fallback) bypassed unknown-dex rules')
      assert((upvalue(S.tick,'pickUnfilled')(35,5,allow)~=nil)==expected,
        'map unfilled selection bypassed unknown-dex rules')
    end
  end
end)

check('special creatures remain eligible with unknown or full dex', function()
  for _, candidate in ipairs({creature({special='闪光',pet_id=0,catchable=false}),
      creature({special='闪光',dex=8})}) do
    local S=context({candidate})
    assert(upvalue(S.tick,'pickNear')(35,5,false,false)==candidate)
    assert(upvalue(S.tick,'pickUnfilled')(35,5,false)==candidate,
      'unfilled fallback must retain the special-creature exception')
  end
end)

check('named map selection skips an ordinary enemy before choosing a valid Kibo', function()
  local enemy=creature({entity_id=10,uuid='enemy',pet_id=0,catchable=false,distance=20,x=20})
  local pet=creature({entity_id=11,uuid='pet',distance=30,x=30})
  local S, _, tick=context({enemy,pet})
  local result=tick(1,true,'ハルション')
  assert(result=='goto|30.00|0.00|0.00' and S.target==pet,result)
end)

check('list selection uses the same unknown-dex eligibility as named map selection', function()
  local enemy=creature({entity_id=10,uuid='enemy',pet_id=0,catchable=false,distance=20,x=20})
  local pet=creature({entity_id=11,uuid='pet',distance=30,x=30})
  local S, _, tick=context({enemy,pet})
  local result=tick(4,true,'ハルション')
  assert(result=='goto|30.00|0.00|0.00' and S.target==pet,result)
end)

check('static point acquisition rejects ineligible unknown matches', function()
  for _, named in ipairs({false,true}) do
    local enemy=creature({pet_id=0,catchable=false})
    local S, submitted, tick=context({enemy})
    S.mode,S.phase,S.target='near','acquire',{name='point',object_id=100,x=0,y=0,z=0}
    local result=tick(0,true,named and 'ハルション' or '')
    assert(#submitted==0 and S.target==nil,result)
    assert(result:find('点位附近没有可捕捉',1,true),result)
  end
end)

check('retry does not invent a zero count or teleport to an ineligible enemy', function()
  local enemy=creature({pet_id=0,catchable=false,distance=20,x=20})
  local S, submitted, tick=context({enemy})
  S.retry={entity_id=42,uuid='u42',name=enemy.name,at=0,tries=1}
  local result=tick(0,true)
  assert(not result:match('^goto|') and #submitted==0 and S.retry==nil,result)
  local pet=creature({distance=20,x=20})
  S, submitted, tick=context({pet})
  S.retry={entity_id=42,uuid='u42',name=pet.name,at=0,tries=1}
  result=tick(0,true)
  assert(result:match('^goto|') and S.target.dex==nil,
    'an unknown retry count was changed to zero: '..result)
end)

check('submission rechecks catchability and dex instead of trusting a stale target', function()
  local pet=creature({catchable=false})
  local S, submitted, tick=context({pet})
  S.mode,S.phase,S.target='near','acquire',creature({dex=0})
  local result=tick(0,true)
  assert(#submitted==0 and S.target==nil and S.visited.eu42,result)
  assert(result:find('图鉴未知且不符合捕捉条件',1,true),result)
end)

check('known zero and special unknown dex still reach capture; full dex is skipped', function()
  for _, fields in ipairs({{dex=0}, {dex=8}, {special='闪光',pet_id=0,catchable=false}}) do
    local pet=creature(fields)
    local S, submitted, tick=context({pet})
    S.mode,S.phase,S.target='near','acquire',pet
    local result=tick(0,false)
    assert(#submitted==(pet.dex==8 and 0 or 1),result)
    if #submitted>0 then assert(submitted[1].dex==pet.dex,'capture lost the actual dex count') end
  end
end)

assert(failed==0,tostring(failed)..' unknown-dex regressions failed')
