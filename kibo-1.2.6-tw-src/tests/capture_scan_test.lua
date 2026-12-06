-- Run the production scanner with game objects replaced at the managed boundary.
assert(loadfile('src/lua/capture.lua'))()
local S = __kibo_capture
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
local failed = 0
local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then print('PASS ' .. name)
  else failed = failed + 1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end
local scan = upvalue(S.snapshot, 'scanNear')
local row = upvalue(scan, 'rowFromHandle')
local monsterName = upvalue(row, 'monsterName')

check('JP name fallback through enemy and enemy-pack tables', function()
  CS = {Azur={Gameplay={Table={
    TDEnemyTable={GetData=function(id)
      if id == 310016 then return {id=id,name={value='ハルション'},petId=500045} end
    end},
    TDEnemyPackTable={GetData=function(id)
      if id == 10310016 then return {id=id,enemyId=310016} end
    end},
  }}}}
  for _, id in ipairs({310016,10310016}) do
    local name, source, known = monsterName({configId=id,configName='<color=#fff></color>'})
    assert(name == 'ハルション' and known, 'ordinary Halcyon must resolve its localized name')
    assert(source ~= 'unknown')
  end
  local name, _, known = monsterName({configName='  '})
  assert(name == '' and not known, 'empty display names must not count as identified')
  assert(monsterName({configName='幻蝶'}) == '幻蝶', 'retain working client names')
end)

check('hostile flags stay with their own entity across cache hits', function()
  local BW = {EEntityType={Monster=1,KiBoMonster=2,KiBoBoss=3},ECampType={Monster=1,Monster2=2}}
  upvalue(upvalue(row,'isHostileMonster'),'bigWorld',function() return BW end)
  upvalue(row,'entityManager',function() return {ControllingHeroEntity=99} end)
  upvalue(row,'entityOf',function(data) return {},data end)
  upvalue(row,'tryCatchable',function() return true end)
  upvalue(row,'isBossData',function() return false end)
  upvalue(row,'resolvePetId',function() return 500045 end)
  upvalue(row,'now',function() return 10 end)
  local function data(id,camp)
    return {entityId=id,UUID=id,configName='ハルション',entityType=2,campType=camp,
      GetPosition=function() return {x=0,y=0,z=0} end}
  end
  S.flagsCache = {}
  local hostile, friendly = data(1,1),data(2,3)
  assert(row(hostile,{x=0,y=0,z=0},true).hostile)
  assert(row(friendly,{x=0,y=0,z=0},true).hostile == false)
  assert(row(hostile,{x=0,y=0,z=0},true).hostile == true,
    'a cached hostile creature inherited another entity\'s friendly flag')
  assert(rawget(_G,'hostile') == nil, 'entity flags must not leak into game globals')
end)

check('dex lookups obey the same slice budget as entity reflection', function()
  local clock, builds, queries = 0,0,0
  local list = {Count=48}
  for i=0,47 do list[i]=i end
  upvalue(scan,'now',function() return clock end)
  upvalue(scan,'worldId',function() return 1 end)
  upvalue(scan,'playerPosition',function() return {x=0,y=0,z=0} end)
  upvalue(scan,'entityManager',function()
    return {GetAllMonsters=function() return list end,GetEntity=function(id) return id end}
  end)
  upvalue(scan,'entityOf',function() return {},{GetPosition=function() return {x=1,y=0,z=0} end} end)
  upvalue(scan,'rowFromHandle',function(id)
    builds=builds+1
    return {entity_id=id+1,pet_id=500000+id,uuid=tostring(id),name='pet'..id,distance=1,x=1,y=0,z=0}
  end)
  upvalue(scan,'dexCount',function(id)
    queries=queries+1
    return id%5,'test'
  end)
  S.scanJob,S.scanCache,S.skipSpecial=nil,{},false
  local rows
  for i=1,100 do
    local previousBuilds,previousQueries=builds,queries
    rows=scan(60)
    assert(builds-previousBuilds+queries-previousQueries<=4,
      'the final scan slice performed unbounded dex queries')
    clock=clock+0.01
    if not S.scanJob then break end
  end
  assert(not S.scanJob and #rows==48 and queries==48, 'finish and enrich every nearby creature')
  for _,r in ipairs(rows) do assert(r.dex~=nil and r.dex_source=='test') end
end)
check('ordinary JP butterfly is selected for both spot capture and spot kill', function()
  upvalue(row,'entityOf',function(data) return {},data end)
  local butterfly=row({entityId=45,UUID='u45',configId=10310016,configName='',entityType=2,campType=1,
    GetPosition=function() return {x=1,y=0,z=0} end},{x=0,y=0,z=0},true)
  assert(butterfly.name=='ハルション' and not butterfly.special)
  local spot=upvalue(S.tick,'spotTick')
  upvalue(spot,'scanNear',function() return {butterfly} end)
  S.wanted={'ハルション'}
  S.spotPoints={{x=0,y=0,z=0}}
  S.scanJob,S.skipSpecial,S.recordSpecialOnly=nil,false,false
  S.spotRadius,S.killRadius,S.groupKill=30,20,false
  for _,kill in ipairs({false,true}) do
    S.killing,S.killMode=nil,kill
    local round={stops=S.spotPoints,index=1,phase='settle',settleUntil=100,
      caught={},givenUp={},attempts={},jobs={}}
    S.spotRound=round
    local result=spot({x=0,y=0,z=0},{'ハルション'})
    if kill then
      assert(S.killing and S.killing.entity_id==45,'spot kill dropped ordinary butterfly: '..result)
    else
      assert(#round.jobs==1 and round.jobs[1].uuid=='u45','spot capture dropped ordinary butterfly: '..result)
    end
  end
end)
check('UI snapshots report unfinished scan work until the final slice', function()
  local pending=true
  upvalue(S.snapshot,'playerPosition',function() return {x=0,y=0,z=0} end)
  upvalue(S.snapshot,'scanNear',function()
    S.scanJob=pending and {} or nil
    return {}
  end)
  upvalue(S.snapshot,'ballInventory',function() return {} end)
  upvalue(S.snapshot,'captureState',function() return {} end)
  upvalue(S.snapshot,'pickBall',function() return 0,'none' end)
  S.points,S.uiRows,S.uiScanRequested={},{},true
  local snapshot=S.snapshot()
  assert(snapshot:find('"ready":true',1,true),snapshot)
  assert(snapshot:find('"scanning":true',1,true),'the UI cannot schedule the next bounded scan slice')
  pending=false
  snapshot=S.snapshot()
  assert(snapshot:find('"scanning":false',1,true),'completed scans must return to the idle UI cadence')
end)
assert(failed==0,tostring(failed)..' capture scanner regressions failed')
