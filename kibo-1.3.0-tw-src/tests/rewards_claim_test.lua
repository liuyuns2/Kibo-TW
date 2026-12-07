local failures = 0
local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then print('PASS ' .. name)
  else failures=failures+1; print('FAIL ' .. name .. ': ' .. tostring(err)) end
end
local function run(stores,managed)
  local env = {
    CS={Lens={Gameplay={UI={},Modules={Azur={AzurWorld={}}}}}},
    require=function() return nil end,
  }
  if managed then env.CS=managed end
  env._G=env
  setmetatable(env,{__index=function(_,key)
    if stores[key]~=nil then return stores[key] end
    return _G[key]
  end})
  return assert(loadfile('src/lua/rewards.lua','t',env))()
end
check('claim lazy-loaded store rewards without completing unfinished tasks', function()
  local mail,task,chest=0,0,0
  local result=run({
    L_MailStore={getAllMailInfo=function() return {{guid=1,fetch=false}} end,
      req_changeCSProtoFetchMail=function() mail=mail+1 end},
    L_ActivityTaskStore={data={activityTaskList={{taskId=1,finishState=1},{taskId=2,finishState=0}}},
      req_getActivityItemReward=function(_,ids)
        assert(#ids==1 and ids[1]==1);task=task+1
      end,
      getActivityRewardListByIndex=function(_,index)
        return {{canReward=index==1 and 1 or 0,isFinish=false}}
      end,
      req_getActivityTaskReward=function(_,index) assert(index==1);chest=chest+1 end},
  })
  assert(mail==1 and task==1 and chest==1,'rawget silently skipped available lazy game stores')
  assert(result:find('邮件',1,true) and result:find('活跃',1,true))
end)
check('report a failed category while still processing other categories', function()
  local result=run({L_MailStore={getAllMailInfo=function() error('mail not ready') end,
    req_changeCSProtoFetchMail=function() end},
    L_CatalogStore={checkCanGetReward=function() return true end,tryGetReward=function() end}})
  assert(result:match('^1|') and result:find('图鉴',1,true),'one failure aborted other rewards')
  assert(result:find('邮件',1,true) and result:find('mail not ready',1,true),'category errors were swallowed')
end)
check('report missing stores rather than claiming all rewards are unavailable', function()
  local result=run({})
  assert(result:match('^0|') and result:find('未就绪',1,true),'missing game systems need a distinct result')
end)
check('first-share requests use the current client configuration', function()
  local requested={}
  run({L_GameEventStore={checkHasGetFirstShareReward=function() return false end,
    req_CSProtoShareFirstReward=function(_,kind) requested[#requested+1]=kind end},
    L_GameTpl={getShareRewardTpl=function()
      return {data={{rewardId=1,rewardType=1}},getRewardType=function(_,row) return row.rewardType end}
    end}})
  assert(#requested==1 and requested[1]==1,'unconfigured share types were sent to the JP server')
end)
check('shared template availability does not hide a missing required store', function()
  local result=run({L_GameTpl={}})
  local missing=result:match('未就绪：(.*)') or ''
  assert(missing:find('短信',1,true),'an available shared template masked the missing SMS store')
end)
check('a successful managed tower fallback is not reported as unavailable', function()
  local requested=0
  local result=run({}, {Lens={Gameplay={Modules={Azur={AzurWorld={}}},UI={TowerStore={
    getTowerScoreRewards=function() return {{id=1,canGet=true,isGot=false}} end,
    req_CSProtoTowerScoreReward=function() requested=requested+1 end,
  }}}}})
  assert(requested==1)
  local missing=result:match('未就绪：(.*)') or ''
  assert(not missing:find('爬塔',1,true),'working managed fallback was reported as unavailable')
end)
check('a missing exploration sender cannot be counted as a reward request', function()
  local result=run({L_GameTpl={
    getExploreLevelTpl=function() return {
      getExploreRewardTplByMapId=function() return {{id=1}} end,
      getLv=function() return 1 end,getId=function() return 1 end,
      getReward=function() return {1} end,
    } end,
    getWorldCityTpl=function() return {data={[10073]={}}} end,
  },L_WorldExploreStore={getExploreInfo=function() return {lv=1} end,
    getExploreGotId=function() return false end}})
  assert(result:match('^0|'),'missing sender produced a false request count')
  assert(not result:find('worldExplore',1,true),'optional native lookup errors leaked despite a valid Lua store')
end)
check('JP rank rewards use the talent reward table instead of character biography data', function()
  local claimed={}
  local levels={2,4,6}
  local disposed=false
  local tableApi={GetInstance=function(async)
    assert(async==false)
    return {count=3,GetKeysEnumerator=function()
      local iterator={Current=0}
      function iterator:MoveNext() self.Current=self.Current+1;return self.Current<=3 end
      function iterator:Dispose() disposed=true end
      return iterator
    end}
  end,GetData=function(id,printError)
    assert(printError==false)
    return {id=id,level=levels[id]}
  end}
  local result=run({L_HeroStore={
    getAllNormalHero=function() return {{guid=1,rank=5},{guid=2,rank=1},{guid=3,rank=4}} end,
    getHeroRank=function(_,hero) return hero.rank end,
    getHeroGuid=function(_,hero) return hero.guid end,
    getHeroConfigId=function() return 101003 end,
    IsRankRewardGetted=function(_,hero,level) return hero.guid==3 or level==2 end,
    req_heroRankReward=function(_,guid,rank) assert(rank==0);claimed[#claimed+1]=guid end,
  },L_GameTpl={getCharDataTpl=function() return {getTplById=function() return {} end} end}},
  {Azur={Gameplay={Table={TDTalentRankRewardTable=tableApi}}},
    Lens={Gameplay={UI={},Modules={Azur={AzurWorld={}}}}}})
  assert(#claimed==1 and claimed[1]==1,'eligible JP rank rewards were skipped: '..result)
  assert(disposed,'native reward table iterator was not released')
  assert(not result:find('getRankReward',1,true),result)
end)
check('locked JP Pami mailbox is reported separately from missing interfaces', function()
  local unlockClass={}
  local result=run({xlua={get_generic_method=function(_,name)
    assert(name=='GetStore')
    return function(cls)
      assert(cls==unlockClass)
      return function() return {GetOnlySystemUnlock=function(_,id) assert(id==60);return false end} end
    end
  end}}, {Lens={Gameplay={UI={StoreManager={},SystemUnlockStore=unlockClass},
    Modules={Azur={AzurWorld={}}}}}})
  assert(result:find('未解锁：短信',1,true),'locked mailbox needs a clear status: '..result)
  local missing=result:match('未就绪：(.*)') or ''
  assert(not missing:find('短信',1,true),'a locked mailbox was misreported as an adaptation error')
end)
assert(failures==0,tostring(failures)..' reward claim regressions failed')
