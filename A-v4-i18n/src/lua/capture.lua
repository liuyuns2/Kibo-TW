-- 星結自動捕捉：附近目標 / 指定奇波全圖
-- 設計原則與 Kibo 其餘 Lua 模組一致：
--   * 只呼叫遊戲自身的 C# 介面（CS.*）與協議通道（L_Net），不碰記憶體偏移；
--   * 所有失敗都有中文原因，不靜默成功；
--   * 狀態機由 C++ 每 200ms 驅動一次，本模組不註冊定時器、不阻塞主執行緒。
local function G(k) return rawget(_G, k) end
-- 遊戲的 store 大多是元表懶載入的，rawget 取不到時才走一次普通的 _G 訪問。
local cacheG = {}
local function GGC(k)
  local value = cacheG[k]
  if value ~= nil then return value end
  value = rawget(_G, k)
  if value == nil then
    local ok, lazy = pcall(function() return _G[k] end)
    value = ok and lazy or nil
  end
  if value ~= nil then cacheG[k] = value end
  return value
end

local function GG(k)
  local value = rawget(_G, k)
  if value ~= nil then return value end
  local ok, lazy = pcall(function() return _G[k] end)
  if ok then return lazy end
  return nil
end

local S = G("__kibo_capture")
if type(S) ~= "table" or S.ver ~= 1 then
  S = {ver = 1}
  rawset(_G, "__kibo_capture", S)
end
S.refl = S.refl or {}
S.visited = S.visited or {}
S.log = S.log or {}
S.cooldown = S.cooldown or {}
S.history = S.history or {}
S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}

local ELEMENT_ID = 705283724          -- 與 aura 相同的技能元素（真實倍率）
local ARRIVE_RADIUS = 6.0             -- 到達判定
local WEAKEN_INTERVAL = 0.45          -- 打殘間隔
local MAX_WEAKEN_HITS = 24
local CAPTURE_KEEP_LOG = 6

local clock_offset = 0

local function now()
  local ok, v = pcall(function() return tonumber(CS.UnityEngine.Time.realtimeSinceStartup) end)
  v = ok and v or 0
  return v - clock_offset
end

function S.addClockOffset(seconds)
  clock_offset = clock_offset + (tonumber(seconds) or 0)
  return "ok"
end

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function clean(text, limit)
  local s = tostring(text or ""):gsub("[\r\n|]", " ")
  if #s > (limit or 160) then s = s:sub(1, limit or 160) end
  return s
end

local function note(text)
  local stamp = ""
  if os and os.date then stamp = os.date("%H:%M:%S") end
  local row = string.format("%s %s", stamp, clean(text))
  table.insert(S.log, 1, row)
  while #S.log > CAPTURE_KEEP_LOG do table.remove(S.log) end
end

local function num(value, fallback)
  local v = tonumber(value)
  if not v then return fallback end
  return v
end

local function bounded(value, fallback, low, high)
  local v = num(value, fallback)
  if v < low then v = low end
  if v > high then v = high end
  return v
end

local function flag(value)
  if value == true or value == 1 or value == "1" or value == "true" then return true end
  return false
end

local function toNumber(utility, value)
  if type(value) == "number" then return value end
  if value == nil then return nil end
  local ok, r = pcall(function() return utility.GetFloat(value) end)
  if ok and type(r) == "number" then return r end
  return tonumber(value)
end

local function jsonString(value)
  local s = tostring(value or "")
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n\t]", " ")
  return '"' .. s .. '"'
end

-- 全域性物件 ---------------------------------------------------------------

local function world() return CS.Lens.Gameplay.Modules.Azur.AzurWorld end
local function bigWorld() return CS.Lens.Gameplay.Modules.BigWorld end
local function entityManager() return bigWorld().EntityManager end
local function catchManager() return world().PetCatchManagerMgr end

local function playerManager()
  for _, getter in ipairs({
    function() return world().PlayerManager end,
    function() return world().PlayerMgr end,
    function() return world().PlayerManagerMgr end,
    function() return world().WorldManager and world().WorldManager.PlayerManager end,
    function() return GG("L_PlayerManager") end,
    function() return CS.Lens.Gameplay.Modules.Azur.AzurWorld.PlayerManager end,
    function() return CS.Lens.Gameplay.Modules.Azur.AzurWorld.PlayerManager.Inst end,
  }) do
    local ok, pm = pcall(getter)
    if ok and pm ~= nil then return pm end
  end
  return nil
end

-- C# 字典（xLua）：先按索引器取，再退回 get_Item
local function dictGet(dict, key)
  if not dict then return nil end
  local value
  pcall(function() value = dict[key] end)
  if value == nil then pcall(function() value = dict:get_Item(key) end) end
  if value == nil then pcall(function() value = dict[tostring(key)] end) end
  return value
end

-- 不同客戶端 CanMonsterBeCatch 的引數個數不同（1 參 / 2 參 / 3 參），
-- 這裡逐個嘗試，任何一個返回布林就採用。
local function tryCatchable(handle, hero)
  local mgr = catchManager()
  if not mgr or not handle then return false end
  local attempts = {
    function() return mgr:CanMonsterBeCatch(handle, hero) end,
    function() return mgr:CanMonsterBeCatch(handle) end,
    function() return mgr:CanMonsterBeCatch(handle, hero, true) end,
    function() return mgr:CanMonsterBeCatch(handle, hero, false) end,
  }
  for _, call in ipairs(attempts) do
    local ok, value = pcall(call)
    if ok and type(value) == "boolean" then return value end
  end
  return false
end

local function kinds()
  local k = bigWorld().EEntityType
  return k
end

local function entityOf(handle)
  if not handle or not handle:IsValid() then return nil end
  local e = handle.entity
  if not e or not e.data then return nil end
  return e, e.data
end

local function playerData()
  local em = entityManager()
  local _, md = entityOf(em.ControllingHeroEntity)
  if not md then _, md = entityOf(em.MainPlayer) end
  return md
end

local function playerPosition()
  local md = playerData()
  if not md then return nil end
  local p = md:GetPosition()
  if not p then return nil end
  return {x = tonumber(p.x) or 0, y = tonumber(p.y) or 0, z = tonumber(p.z) or 0}
end

local function distance(a, b)
  if not a or not b then return math.huge end
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- 傳送/篩選用水平距離：點位常在地面標記，怪可能在半空，3D 距離會誤殺
local function distanceXZ(a, b)
  if not a or not b then return math.huge end
  local dx, dz = a.x - b.x, a.z - b.z
  return math.sqrt(dx * dx + dz * dz)
end

-- 名稱解析：與 AF/Elaina 相同的四級回退 -------------------------------
local function monsterName(d)
  local name, source
  local function take(fn, tag)
    if name then return end
    local ok, value = pcall(fn)
    if ok and type(value) == "string" and value ~= "" and value ~= "nil" then
      name = value:gsub("<[^>]*>", "")
      source = tag
    end
  end
  take(function() return d.configName end, "entity")
  take(function() return d.config.name.value end, "config")
  take(function() return d.itemConfig.name.value end, "item_config")
  take(function()
    local tpl = L_GameTpl and L_GameTpl:getMonsterTpl()
    local row = tpl and tpl:getTplById(tonumber(d.configId))
    return row and tpl:getName(row)
  end, "monster_template")
  return name or "", source or "unknown", name ~= nil
end

-- 候選是否還能用：visited 永久排除；tpDone 只排除“又要瞬移過去”的重複傳送。
local function entityBlocked(row)
  if not row or not row.uuid then return false end
  local key = "e" .. tostring(row.uuid)
  if S.visited[key] then return true end
  if S.tpDone and S.tpDone[key] and (row.distance or 0) > ARRIVE_RADIUS then return true end
  return false
end

-- 指定的奇波名字（為空表示不限制）
local function nameAllowed(name)
  local want = S.wanted or {}
  if #want == 0 then return true end
  if not name then return false end
  local text = tostring(name)
  for _, item in ipairs(want) do
    if text:find(item, 1, true) then return true end
  end
  return false
end

-- 特殊個體判定：閃光(IsFlash) / 異色(ColorfulId) / 特殊值(SpecialValue)
-- 特殊個體（與遊戲 EnemyGroupSync/SpecialType 一致）：
--   SpecialTypeParam: 1 異色 / 2 閃光 / 3 閃光異色 / 4 星彩 / 5 閃光星彩
--   SpecialParam>0 或 ColorfulId>0 也算特殊；IsFlash 作為兜底。
-- 名字 ★ 字首（★異色 / ★閃光 / ★閃光異色 / ★星彩 / ★閃光星彩 / ★特殊）
local function starKind(name)
  if not name then return nil end
  local text = tostring(name)
  if text:sub(1, 3) ~= "★" then return nil end
  if text:find("星彩", 1, true) then
    return text:find("閃光", 1, true) and "閃光星彩" or "星彩"
  end
  if text:find("異色", 1, true) then
    return text:find("閃光", 1, true) and "閃光異色" or "異色"
  end
  if text:find("閃光", 1, true) then return "閃光" end
  return "特殊"
end

local SPECIAL_BY_TYPE = {[1]="異色",[2]="閃光",[3]="閃光異色",[4]="星彩",[5]="閃光星彩"}
local function specialKind(d)
  local stype, special, colorful, specialValue, flash = 0, 0, 0, 0, false
  pcall(function() stype = tonumber(d.SpecialTypeParam) or 0 end)
  if stype == 0 then
    pcall(function()
      local raw = d.SpecialTypeParam
      if raw ~= nil then local ok, v = pcall(function() return tonumber(CS.System.Convert.ToInt32(raw)) end); if ok and v then stype = v end end
    end)
  end
  pcall(function() special = tonumber(d.SpecialParam) or 0 end)
  pcall(function() colorful = tonumber(d.ColorfulId) or 0 end)
  pcall(function() specialValue = tonumber(d.SpecialValue) or 0 end)
  pcall(function() flash = d.IsFlash == true end)
  if SPECIAL_BY_TYPE[stype] then return SPECIAL_BY_TYPE[stype] end
  if colorful > 0 then return "異色" end
  if specialValue > 0 then return "星彩" end
  if special > 0 then return "特殊" end
  if flash then return "閃光" end
  return nil
end

local function isMonsterData(d)
  local ok, k = pcall(kinds)
  if ok and k then
    local t = d.entityType
    for _, field in ipairs({"Monster", "KiBoMonster", "KiBoBoss"}) do
      local value = k[field]
      if value ~= nil and t == value then return true end
    end
  end
  -- 列舉不可用時退化：按列舉字串或實體欄位判斷
  local label = tostring(d.entityType or "")
  if label:find("Monster", 1, true) then return true end
  if d.aliveProperty ~= nil and d.configId ~= nil then return true end
  return false
end

local function isBossData(d)
  local k = kinds()
  if d.entityType == k.KiBoBoss then return true end
  local boss = false
  pcall(function() boss = d.IsBoss == true or d.isBoss == true end)
  if boss then return true end
  pcall(function() boss = d.config.isBoss == true end)
  return boss
end

-- 物種 ID：優先 config.petId，退化到敵人表/敵群表推導（野生怪常常沒有 config.petId）
local function resolvePetId(d)
  local id = 0
  pcall(function() id = tonumber(d.config and d.config.petId) or 0 end)
  if id <= 0 then pcall(function() id = tonumber(d.petId) or tonumber(d.petID) or tonumber(d.kiboId) or 0 end) end
  local configId = 0
  pcall(function() configId = tonumber(d.configId) or 0 end)
  if id <= 0 and configId > 0 then
    local tables = CS.Azur.Gameplay.Table
    pcall(function()
      local enemy = tables.TDEnemyTable and tables.TDEnemyTable.GetData(configId, false)
      if enemy then id = tonumber(enemy.petId) or tonumber(enemy.petID) or tonumber(enemy.kiboId) or 0 end
    end)
    if id <= 0 then
      pcall(function()
        local pack = tables.TDEnemyPackTable and tables.TDEnemyPackTable.GetData(configId, false)
        local enemyId = pack and tonumber(pack.enemyId) or 0
        if enemyId > 0 then
          local enemy = tables.TDEnemyTable.GetData(enemyId, false)
          if enemy then id = tonumber(enemy.petId) or tonumber(enemy.petID) or tonumber(enemy.kiboId) or 0 end
        end
      end)
    end
  end
  return id
end

-- 圖鑑 / 捕捉次數：多來源探測，未知返回 nil ----------------------------
-- infoCount 必須先定義：luaStoreInfo/dexCount 都在它之後使用
local function infoCount(info)
  if info == nil then return nil end
  if type(info) == "number" then return tonumber(info) end
  local candidates = {
    info.obtainCount, info.obtain_count, info.ObtainCount,
    info.reportRewardTimes, info.report_reward_times, info.ReportRewardTimes,
    info.surveyCount, info.survey_count, info.SurveyCount,
    info.catchTimes, info.catch_times, info.CatchTimes,
    info.count, info.num, info.value,
  }
  for _, value in ipairs(candidates) do
    local v = tonumber(value)
    if v and v >= 0 then return v end
  end
  -- 兜底：物件裡帶 count/times 的數值欄位
  local ok, found = pcall(function()
    for key, value in pairs(info) do
      local name = tostring(key):lower()
      if name:find("count", 1, true) or name:find("times", 1, true) then
        local v = tonumber(value)
        if v and v >= 0 then return v end
      end
    end
    return nil
  end)
  if ok then return found end
  return nil
end


-- 圖鑑條目：petCatalog[petId] = {obtainCount, reportRewardTimes, lv, exp, rewardedLv, colors, tasks}
local function catalogEntry(petId)
  if not petId or petId <= 0 then return nil end
  local store = GG("L_CatalogStore")
  if not store then return nil end
  local data
  pcall(function() data = store.data end)
  if data == nil then pcall(function() data = store:getData() end) end
  local catalog
  pcall(function() catalog = data and data.petCatalog end)
  if not catalog then return nil end
  local entry
  pcall(function() entry = catalog[petId] end)
  if entry == nil then pcall(function() entry = catalog[tostring(petId)] end) end
  return entry
end

-- 圖鑑計數：L_CatalogStore 是懶載入 store，data 可能是屬性/方法/不同鍵名，
-- 這裡逐層嘗試，命中即返回（探測裡見過 data.petCatalogMap[500097]=3）。
local function catalogMapCount(petId)
  if not petId or petId <= 0 then return nil end
  local store = GG("L_CatalogStore")
  if not store then return nil end
  local data
  pcall(function() data = store.data end)
  if data == nil then pcall(function() data = store.m_data end) end
  if data == nil then pcall(function() data = store:getData() end) end
  if data == nil then return nil end
  for _, field in ipairs({"petCatalogMap", "petCatalog", "catalogMap", "petMap"}) do
    local map
    pcall(function() map = data[field] end)
    if map then
      local value
      pcall(function() value = map[petId] end)
      if value == nil then pcall(function() value = map:get(petId) end) end
      if value == nil then pcall(function() value = map:get_Item(petId) end) end
      if value == nil then pcall(function() value = map[tostring(petId)] end) end
      value = tonumber(value)
      if value then return value, "catalogMap" end
    end
  end
  return nil
end

local function storeFor(className)
  local UI = CS.Lens.Gameplay.UI
  local klass = UI[className]
  if not klass then return nil end
  local ok, store = pcall(function()
    return xlua.get_generic_method(UI.StoreManager, "GetStore")(klass)()
  end)
  return ok and store or nil
end

local function storeApi()
  for _, name in ipairs({"CatalogStore", "PetCatalogStore", "PetHandbookStore", "PetStore", "CollectionHandbookStore", "HandbookStore"}) do
    local store = storeFor(name)
    if store then return store, name end
  end
  return nil
end

-- 遊戲自己的 Lua store（部分客戶端圖鑑資料只在這裡）
local function luaStoreInfo(petId)
  -- L_CatalogStore 是遊戲裡的「圖鑑」store（含奇波圖鑑）；其餘為相容舊命名。
  for _, name in ipairs({"L_CatalogStore", "L_PetHandbookStore", "L_PetStore", "L_CollectionHandbookStore", "L_HandbookStore"}) do
    local store = GG(name)
    if store then
      local info
      pcall(function()
        local data = store.data or store.m_data
        if data and data[petId] then info = data[petId] end
      end)
      if not info then
        for _, method in ipairs({"GetPetCatalogInfo", "getPetCatalogInfo", "GetCatalogInfo", "getCatalogInfo",
                                 "getPetInfo", "GetPetInfo", "getInfo", "GetInfo", "getHandbookInfo"}) do
          pcall(function() info = store[method](store, petId) end)
          if info then break end
        end
      end
      local v = infoCount(info)
      if v then return v, name end
    end
  end
  return nil
end

-- 返回 count, source；count 為 nil 表示無法判定。結果按 petId 快取 60 秒。
local function dexCount(petId, handle)
  local key = petId and petId > 0 and ("p" .. tostring(petId)) or nil
  local cache = S.dexCache
  local cached = key and cache and cache[key]
  local t = now()
  if cached and t < cached.at then return cached.value, cached.source end
  local value, source
  if petId and petId > 0 then
    -- 真實的「已捕捉次數」在 petCatalog[petId].obtainCount（實測 7），
    -- reportRewardTimes 是已領獎次數，lv 是圖鑑等級，三者不能混用。
    -- 與 KiboProbe 同源：PlayerManager.m_PetHandBookInfoDic[petId]
    do
      local pm = playerManager()
      local dict
      if pm then pcall(function() dict = pm.m_PetHandBookInfoDic end) end
      local info = dict and dictGet(dict, petId)
      if info then
        local obtain = tonumber(info.obtainCount)
        if obtain then value, source = obtain, "PetHandBookInfoDic" end
      end
    end
    local entry = catalogEntry(petId)
    if entry then
      local obtain = tonumber(entry.obtainCount)
      if not obtain then pcall(function() obtain = tonumber(entry.obtain_count) end) end
      if obtain then
        value, source = obtain, "petCatalog.obtainCount"
      end
    end
    if not value then value, source = luaStoreInfo(petId) end
    if value then
      if key then S.dexCache = S.dexCache or {}; S.dexCache[key] = {value = value, at = t + 300, source = source} end
      return value, source
    end
    local store = storeApi()
    if store then
      local names = {"getPetInfo", "GetPetInfo", "getInfo", "GetInfo"}
      for _, method in ipairs(names) do
        local ok, info = pcall(function() return store[method](store, petId) end)
        if ok and info then
          local counted = infoCount(info)
          if counted then value, source = counted, "handbook"; break end
        end
      end
    end
  end
  if value == nil and handle then
    local mgr = catchManager()
    if mgr then
      local ok, counted = pcall(function() return mgr.GetTargetMonsterEntityHistoryCatchNum(mgr, handle) end)
      counted = ok and tonumber(counted) or nil
      if counted then value, source = counted, "history" end
    end
  end
  if key and value ~= nil then
    S.dexCache = S.dexCache or {}
    S.dexCache[key] = {value = value, at = t + 300, source = source}
  end
  return value, source or "unknown"
end

-- 目標掃描 ---------------------------------------------------------------

local function rowFromHandle(handle, origin, trusted)
  local e, d = entityOf(handle)
  if not e or not d then return nil end
  if not trusted and not isMonsterData(d) then return nil end
  local id = tonumber(d.entityId)
  if not id or id <= 0 then return nil end
  local p = d:GetPosition()
  if not p then return nil end
  local pos = {x = tonumber(p.x) or 0, y = tonumber(p.y) or 0, z = tonumber(p.z) or 0}
  local name, source, known = monsterName(d)
  -- 屬性只查一次：同一實體 30 秒內複用（閃光/BOSS/可捕捉都是實體自身的屬性，
  -- 不會每幀變化；換圖或實體過載後由 world 變化統一清空）。
  S.flagsCache = S.flagsCache or {}
  local flags = S.flagsCache[id]
  local tNow = now()
  local special, catchable, boss
  if flags and (tNow - flags.at) < 30 then
    special, catchable, boss = flags.special, flags.catchable, flags.boss
  else
    special = specialKind(d) or starKind(name) or (S.forcedSpecial and S.forcedSpecial[id])
    catchable = tryCatchable(handle, entityManager().ControllingHeroEntity)
    boss = isBossData(d)
    S.flagsCache[id] = {special = special, catchable = catchable, boss = boss, at = tNow}
  end
  local petId = resolvePetId(d)
  -- 只有可捕捉（或需要打殘的 BOSS）才查圖鑑次數，避免每輪對全部實體做反射。
  local count, countSource   -- 圖鑑延後到 scanNear 裡只對最近幾個補查
  local hp, totalHp = 0, 0
  pcall(function()
    local ap = d.aliveProperty
    hp = tonumber(ap.hp) or tonumber(ap.Hp) or 0
    totalHp = tonumber(ap.TotalHp) or tonumber(ap.totalHp) or 0
  end)
  return {
    entity_id = id,
    uuid = tostring(d.UUID),
    name = name,
    name_known = known,
    name_source = source,
    pet_id = petId,
    boss = boss,
    special = special,
    catchable = catchable,
    dex = count,
    dex_source = countSource,
    hp = hp,
    total_hp = totalHp,
    x = pos.x, y = pos.y, z = pos.z,
    distance = distance(origin, pos),
  }
end

local worldId
local function scanNear(radius)
  S.scanCache = S.scanCache or {}
  local cached = S.scanCache
  local t0 = now()
  local city = worldId()
  if cached.world ~= city then S.scanJob, S.scanCache = nil, {world=city}; cached = S.scanCache end
  if not S.scanJob and cached.at and (t0 - cached.at) < 2 and (cached.radius or 0) >= radius then
    return cached.rows, nil
  end
  local origin = playerPosition()
  if not origin then S.scanJob, S.scanCache = nil, {}; return {}, "尚未進入大世界" end
  local job = S.scanJob
  if job and (job.world ~= city or job.radius < radius or distance(origin, job.origin) > math.max(10, radius * 0.5)) then
    job, S.scanJob, S.scanCache = nil, nil, {world=city}
    cached = S.scanCache
  end
  if not job then
    local em, list, trusted = entityManager(), nil, false
    pcall(function() list = em.GetAllMonsters() end)
    if list then trusted = true else pcall(function() list = em.GetAllEntities() end) end
    if not list then return {}, "實體表不可用" end
    job = {list=list, index=0, rows={}, seen={}, world=city, radius=radius, origin=origin, trusted=trusted}
    S.scanJob = job
  end
  local list, trusted = job.list, job.trusted
  local count = tonumber(list.Count) or 0
  if count < 0 or count > 100000 then S.scanJob = nil; return {}, "實體數量異常" end
  local rows, handled, budget = job.rows, 0, 4
  while job.index < count and handled < 16 and budget > 0 do
    if handled > 0 and now() - t0 >= 0.0015 then break end
    local i = job.index
    job.index, handled = i + 1, handled + 1
    pcall(function()
      -- 先做便宜的座標距離過濾，再進入昂貴的欄位反射（閃光/BOSS/可捕捉/圖鑑）
      local near = false
      pcall(function()
        local e, d = entityOf(list[i])
        if e and d then
          local p = d:GetPosition()
          if p then
            local pos = {x = tonumber(p.x) or 0, y = tonumber(p.y) or 0, z = tonumber(p.z) or 0}
            near = distance(origin, pos) <= radius
          end
        end
      end)
      if near and budget > 0 then
        budget = budget - 1
        local row = rowFromHandle(list[i], origin, trusted)
        if row and row.distance <= radius and not job.seen[row.entity_id] then
          job.seen[row.entity_id] = true
          rows[#rows + 1] = row
        end
      end
    end)
  end
  table.sort(rows, function(a, b) return a.distance < b.distance end)
  if job.index < count then
    return cached.rows or rows, nil
  end
  while #rows > 80 do table.remove(rows) end
  -- 圖鑑次數：最近 10 個無條件查詢；更遠的只有在“搜尋/到達半徑”內才查，
  -- 其餘留空（列表顯示 ?），避免對整屏實體做託管查詢。
  local radiusLimit = S.radius or 30
  for index, row in ipairs(rows) do
    if index > 10 and (row.distance or 0) > radiusLimit then
      row.dex, row.dex_source = nil, "trimmed"
    elseif row.dex == nil and row.pet_id and row.pet_id > 0 then
      local handle
      pcall(function() handle = entityManager().GetEntity(row.entity_id) end)
      row.dex, row.dex_source = dexCount(row.pet_id, handle)
    end
  end
  S.scanCache = {at=now(), radius=radius, rows=rows, world=city}
  S.scanJob = nil
  return rows, nil
end

-- 全圖刷新點（靜態地圖物件） -------------------------------------------
worldId = function()
  local w = world()
  local city = 0
  pcall(function() city = tonumber(w.Instance.CurWorldId) or 0 end)
  if city <= 0 then pcall(function() city = tonumber(w.CurWorldId) or 0 end) end
  return city
end

local function mapService()
  local w = world()
  local service = nil
  pcall(function() service = w.service end)
  if not service then return nil end
  local map = nil
  pcall(function() map = service.map end)
  return map
end

local function typeOfName(name)
  local ok, value = pcall(function() return bigWorld().EWorldObjectType[name] end)
  if ok and value ~= nil then return value end
  return nil
end

-- 全圖點位：由 C++ 從既有「大世界收集 / 全圖掃描」資料注入。
-- 行格式 name|x|y|z|id|source，id<0 表示當前已載入的活體奇波（-entityId）。
local function parsePoints(text)
  local rows = {}
  for line in tostring(text or ""):gmatch("[^\n]+") do
    local name, x, y, z, id, source, pet, kind = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if not name then
      name, x, y, z, id, source = line:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    end
    if name and #name > 0 then
      local px, py, pz = tonumber(x), tonumber(y), tonumber(z)
      if px and py and pz and finite(px) and finite(py) and finite(pz) then
        rows[#rows + 1] = {
          name = name, x = px, y = py, z = pz,
          object_id = tonumber(id) or 0, source = source or "",
          pet = tonumber(pet) or 0, kind = kind or "",
        }
      end
    end
  end
  return rows
end

local function pointKey(row)
  return "p:" .. tostring(row.object_id or 0)
end

-- 最近且未訪問的點位；wanted 為空表示任意奇波。
local function pickPoint(wanted, origin, minDistance, staticOnly)
  local liveBest, liveDistance
  local staticBest, staticDistance
  local liveCount, staticCount = 0, 0
  for _, row in ipairs(S.points or {}) do
    if not S.visited[pointKey(row)] then
      local match = (#wanted == 0)
      if not match then
        for _, want in ipairs(wanted) do
          if row.name:find(want, 1, true) then match = true; break end
        end
      end
      if match then
        row.distance = distance(origin, row)
        if minDistance and row.distance < minDistance then match = false end
        local isLive = (row.source == "live_entity") or (tonumber(row.object_id) or 0) < 0
        if staticOnly and isLive then match = false end
        if isLive then
          liveCount = liveCount + 1
          if not liveDistance or row.distance < liveDistance then liveBest, liveDistance = row, row.distance end
        else
          staticCount = staticCount + 1
          if not staticDistance or row.distance < staticDistance then staticBest, staticDistance = row, row.distance end
        end
      end
    end
  end
  S.pointStats = {live = liveCount, placed = staticCount}
  return liveBest or staticBest
end

-- 打殘：複用真實傷害元素（BOSS 只能打殘，不能捕捉） -------------------
local function structArgument(parameterType)
  local ok, v = pcall(function() return parameterType:GetField("s_default", 80):GetValue(nil) end)
  if ok and v ~= nil then return v end
  return CS.System.Array.CreateInstance(parameterType, 1)[0]
end

local function parseElement(element, config, verify, refl)
  if not refl.parseReady then
    local methods = element:GetType():GetMethods(60)
    for i = 0, methods.Length - 1 do
      local c = methods[i]
      if tostring(c.Name) == "Parse" then
        local n = c:GetParameters().Length
        if n == 3 then refl.parseCurrent = c
        elseif n == 4 and not refl.parseLegacy then refl.parseLegacy = c end
      end
    end
    if refl.parseCurrent then
      local ok, pt = pcall(function() return refl.parseCurrent:GetParameters()[1].ParameterType end)
      if ok and pt then
        local built, v = pcall(structArgument, pt)
        if built then refl.parseArg1 = v; refl.hasParseArg1 = true end
      end
    end
    refl.parseReady = true
  end
  local flags = CS.System.Reflection.BindingFlags.Default
  local cur = refl.parseCurrent
  if cur then
    local args = CS.System.Array.CreateInstance(typeof(CS.System.Object), 3)
    args[0] = config; args[2] = verify
    if refl.hasParseArg1 then args[1] = refl.parseArg1 end
    local ok = pcall(function() return cur:Invoke(element, flags, nil, args, nil) end)
    if ok then return end
    args[1] = nil
    cur:Invoke(element, flags, nil, args, nil)
    return
  end
  local legacy = assert(refl.parseLegacy, "傷害元素 Parse 介面缺失")
  local args = CS.System.Array.CreateInstance(typeof(CS.System.Object), 4)
  args[0] = config; args[3] = verify
  local skill = CS.System.Array.CreateInstance(typeof(CS.System.Int32), 1); skill[0] = 0
  CS.System.Array.Copy(skill, 0, args, 1, 1)
  local src = CS.System.Array.CreateInstance(typeof(CS.System.UInt64), 1); src[0] = 0
  CS.System.Array.Copy(src, 0, args, 2, 1)
  legacy:Invoke(element, flags, nil, args, nil)
end

local function hitOnce(handle, me, md, refl)
  local BW = bigWorld()
  local pool = CS.Lens.Framework.ClassManager
  local config = refl.skillConfig or BW.SkillConfigManager.GetElement(ELEMENT_ID)
  if not (config and config.isValid) then error("技能元素不可用") end
  refl.skillConfig = config
  local damageElemType = refl.damageElemType or typeof(BW.DamageElement)
  refl.damageElemType = damageElemType
  local defaultCollision = refl.defaultCollision or BW.AddElementStruct.DEFAULT.collisionInfo
  refl.defaultCollision = defaultCollision
  local gmVerifyType = CS.Protocal.Cs.SkillVerifyType.SkillVerifyTypeGM
  local TimeUtility = CS.Azur.Gameplay.Core.Misc.TimeUtility

  local element = assert(pool.Get(damageElemType), "傷害元素池為空")
  local handedOff = false
  local ok, err = pcall(function()
    element.isRemote = false
    element.RemoveWhenSwitchClient = false
    element.uniqueId = 0
    element.parentUniqueId = 0
    element:SetExecutor(me, handle, me, nil)
    local verify = CS.CustomBattleVerifyInfo()
    verify.skillVerifyType = gmVerifyType
    verify.opTime = math.floor(TimeUtility.NowMillisecond)
    parseElement(element, config, verify, refl)
    element.numberLayers = 1
    element:SetCurrentCollisionInfo(defaultCollision)
    handedOff = true
    handle.entity:Execute(element)
  end)
  if not handedOff then pcall(function() pool.Free(element) end) end
  if not ok then error(err) end
end

-- 秒殺指定實體：每 tick 打一次，血量為 0 或實體消失即完成
local function killStep()
  local job = S.killing
  if not job then return nil end
  if job.tries >= 30 then S.killing = nil; return "giveup" end
  local handle
  pcall(function() handle = entityManager().GetEntity(job.entity_id) end)
  if not handle then S.killing = nil; return "gone" end
  local _, d = entityOf(handle)
  if not d then S.killing = nil; return "gone" end
  if specialKind(d) or starKind(job.name) then
    S.killing = nil          -- 特殊個體永不秒殺
    return "skipped"
  end
  local hp = 0
  pcall(function() hp = tonumber(d.aliveProperty.hp) or 0 end)
  if hp <= 0 then S.killing = nil; return "dead" end
  job.tries = job.tries + 1
  local me = entityManager().ControllingHeroEntity
  local ok, err = pcall(hitOnce, handle, me, d, S.refl)
  if not ok then
    S.killError = tostring(err)
    note("秒殺失敗：" .. tostring(err))
    S.killing = nil
    return "failed"
  end
  if job.tries % 5 == 0 then
    local hp2 = 0
    pcall(function() hp2 = tonumber(d.aliveProperty.hp) or 0 end)
    note(string.format("秒殺 %s：第 %d 次，HP %d", tostring(job.name or ""), job.tries, hp2))
  end
  return "hitting"
end

local function hpPercent(d, MFU)
  local ap = d and d.aliveProperty
  if not ap then return nil end
  local hp = tonumber(ap.hp)
  local total = tonumber(ap.TotalHp) or tonumber(ap.totalHp)
  if type(hp) ~= "number" then hp = toNumber(MFU, ap.hp) end
  if type(total) ~= "number" then total = toNumber(MFU, ap.TotalHp) end
  if not hp or not total or total <= 0 then return nil end
  return hp / total * 100, hp, total
end

-- 把表/物件的前若干個欄位拼成 k=v,k=v（用於探測真實欄位名）
local function dumpFields(value, limit)
  local parts = {}
  if value == nil then return "nil" end
  pcall(function()
    for key, field in pairs(value) do
      if #parts >= (limit or 12) then break end
      local ok, text = pcall(tostring, field)
      parts[#parts + 1] = tostring(key) .. "=" .. (ok and text or "?")
    end
  end)
  if #parts == 0 then
    -- 使用者資料物件：按常見欄位名試讀
    for _, name in ipairs({"lv", "level", "obtainCount", "obtain_count", "catchTimes", "count", "num", "exp", "reportRewardTimes", "surveyCount"}) do
      local ok, v = pcall(function() return value[name] end)
      if ok and v ~= nil then parts[#parts + 1] = name .. "=" .. tostring(v) end
    end
  end
  return #parts > 0 and table.concat(parts, ",") or "empty"
end

-- LangString / 普通字串統一轉文字
local function langText(value)
  if value == nil then return nil end
  if type(value) == "string" then return #value > 0 and value or nil end
  local ok, text = pcall(function() return value.value end)
  if ok and type(text) == "string" and #text > 0 then return text end
  local ok2, text2 = pcall(function() return value.Value end)
  if ok2 and type(text2) == "string" and #text2 > 0 then return text2 end
  return nil
end

-- 道具中文名：多來源探測並快取
-- 道具名查詢會觸發遊戲彈窗（不存在物品型別），暫時停用，統一顯示“星結卡<ID>”
local CARD_NAMES = {
  [1000001] = "普通的星結卡",
  [1000002] = "奇特的星結卡",
  [1000003] = "珍貴的星結卡",
  [1000004] = "閃耀的星結卡",
  [1000005] = "鎏光的星結卡",
  [1000006] = "卓然的星結卡",
  [1000007] = "精美的星結卡",
  [1000008] = "出眾的星結卡",
  [1000091] = "幻彩的星結卡",
}
local function itemName(id)
  return CARD_NAMES[tonumber(id) or 0] or ""
end

-- 清點背包裡的星結卡：先讀背包容器，退化到按已知 ID 區間逐個查詢。
local function pushBall(list, id, count)
  id, count = tonumber(id) or 0, tonumber(count) or 0
  if id <= 0 or count <= 0 then return end
  for _, row in ipairs(list) do
    if row.id == id then
      if count > row.count then row.count = count end
      return
    end
  end
  list[#list + 1] = {id = id, count = count, name = itemName(id)}
end

local function ballInventory()
  S.ballCache = S.ballCache or {}
  local tNow = now()
  if S.ballCache.at and (tNow - S.ballCache.at) < 30 and S.ballCache.list then
    return S.ballCache.list
  end
  local list = {}
  local bag = world() and world().BagMgr
  if bag then
    pcall(function()
      local dict = bag.m_items or bag.m_itemDic or bag.items
      if dict and dict.GetEnumerator then
        local it = dict:GetEnumerator()
        while it:MoveNext() do
          local entry = it.Current
          if entry then
            local id = tonumber(entry.Key) or tonumber(entry.value and entry.value.configId)
            local count = tonumber(entry.Value)
            if type(count) ~= "number" and entry.value then
              count = tonumber(entry.value.count) or tonumber(entry.value.num)
            end
            pushBall(list, id, count)
          end
        end
        if it.Dispose then pcall(function() it:Dispose() end) end
      end
    end)
    if #list == 0 then
      if S.cardProbe then
        -- 只刷新之前確認存在的卡，避免再次探測未知 ID 觸發遊戲提示。
        for _, row in ipairs(S.cardProbe) do
          local ok, count = pcall(function() return bag:getItemNumByItemId(row.id) end)
          if ok then row.count = tonumber(count) or 0 end
          pushBall(list, row.id, row.count)
        end
      else
        -- 先查已知區間（每會話只查一次，結果快取）；卡名查詢已停用，不會再觸發彈窗。
        local ids, seenIds = {}, {}
        for id = 1000001, 1000032 do ids[#ids + 1] = id; seenIds[id] = true end
        if not seenIds[1000091] then ids[#ids + 1] = 1000091; seenIds[1000091] = true end -- 幻彩
        for id in pairs(S.allowBalls or {}) do
          if not seenIds[id] then seenIds[id] = true; ids[#ids + 1] = id end
        end
        local manual = tonumber(S.ballOverride) or 0
        if manual > 0 and not seenIds[manual] then ids[#ids + 1] = manual end
        table.sort(ids)
        S.cardProbe = {}
        for _, id in ipairs(ids) do
          local n = 0
          pcall(function() n = tonumber(bag:getItemNumByItemId(id)) or 0 end)
          if n > 0 then
            pushBall(list, id, n)
            S.cardProbe[#S.cardProbe + 1] = {id = id, count = n, name = ""}
          end
        end
      end
    end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  S.ballCache.at = tNow
  S.ballCache.list = list
  return list
end

-- 捕捉成功率：不同客戶端方法名不同，逐個嘗試；返回百分比或 nil

-- 選卡：手動指定 > 遊戲當前選中 > 登錄檔裡上次使用的卡
local function ballAllowed(id)
  if S.allowAllBalls then return true end
  return (S.allowBalls and S.allowBalls[id]) == true
end

-- 選卡順序：手動（且被允許）→ 遊戲當前（且被允許）→ 允許列表裡數量最多的 → 登錄檔兜底
local function pickBall()
  local override = tonumber(S.ballOverride) or 0
  if override > 0 and ballAllowed(override) then return override, "manual" end
  local mgr = catchManager()
  if mgr then
    local current = 0
    pcall(function() current = tonumber(mgr:GetCurrentCatchBallId()) or 0 end)
    if current > 0 and ballAllowed(current) then return current, "current" end
  end
  local best, bestCount
  for _, row in ipairs(ballInventory()) do
    if ballAllowed(row.id) then
      if not bestCount or row.count > bestCount then best, bestCount = row.id, row.count end
    end
  end
  if best then return best, "allowed" end
  local fallback = tonumber(S.ballFallback) or 0
  if fallback > 0 and ballAllowed(fallback) then return fallback, "registry" end
  return 0, "blocked"
end

-- 捕捉協議（申請卡 → 提交捕獲 → 確認結算，失敗退卡） -------------------
local function captureState()
  S.cap = S.cap or {stage = "idle"}
  return S.cap
end

local function netApi()
  local L = GG("L_Net")
  if L and L.sendMessage then return L end
  return nil
end

local function send(id, label, payload, callback)
  local net = netApi()
  if not net then return false, "遊戲協議通道不可用" end
  local ok, err = pcall(function()
    net:sendMessage(id, payload, callback, nil, {isMask = false})
  end)
  if not ok then return false, tostring(err) end
  note(label .. "：" .. tostring(id))
  return true
end

local function protoIds()
  local ok, ids = pcall(require, "proto.MsgGenCode")
  if not ok or not ids then return nil, "協議表不可用" end
  return ids
end

local function handleOf(row)
  if not row or not row.entity_id then return nil end
  local ok, h = pcall(function() return entityManager().GetEntity(row.entity_id) end)
  return ok and h or nil
end

local function beginCapture(row, waitSeconds)
  local cap = captureState()
  if cap.stage ~= "idle" and cap.stage ~= "done" and cap.stage ~= "failed" then
    return false, "上一次捕捉尚未結束"
  end
  if not row or not row.uuid then return false, "目標無效" end
  local ids, idError = protoIds()
  if not ids then return false, idError end
  if ids.CSProtoCatchPetCard ~= 11223 or ids.CSProtoCatchPet ~= 10714 or ids.CSProtoCatchPetPlayOver ~= 11224 then
    return false, "星結協議版本不匹配"
  end
  local mgr = catchManager()
  if not mgr then return false, "星結管理器不可用" end
  local ball, ballSource = pickBall()
  if not ball or ball <= 0 then
    if S.allowAllBalls == false then
      return false, "沒有可用的星結卡（允許列表裡數量都是 0，或手動卡不在允許列表）"
    end
    return false, "未取到星結卡 ID（可在捕捉頁手動填寫卡 ID）"
  end
  cap.ball_source = ballSource
  local bag = world().BagMgr
  if bag then
    local have = 0
    pcall(function() have = tonumber(bag:getItemNumByItemId(ball)) or 0 end)
    if have <= 0 then return false, "當前星結道具數量不足" end
    cap.ball_count = have
  end
  local petStore = G("L_PetStore")
  if petStore and petStore.checkPetBoxCanAdd then
    local canAdd = true
    pcall(function() canAdd = petStore:checkPetBoxCanAdd() == true end)
    if not canAdd then note("奇波倉庫可能已滿，仍嘗試提交") end
  end
  local uuid = tonumber(row.uuid)
  if not uuid or math.type(uuid) ~= "integer" or tostring(uuid) ~= row.uuid then
    return false, "目標 UUID 無法無損轉換為協議整數"
  end
  local rt = nil
  pcall(function() rt = mgr:GetRealTimePetCatchInstance() end)
  if rt then
    local active = false
    pcall(function() active = rt.IsActive == true end)
    if active then pcall(function() rt:Exit(false) end) end
  end

  S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}
  S.stats.attempt = (S.stats.attempt or 0) + 1
  note(string.format("嘗試捕捉 %s dex=%s 距離=%.1fm", tostring(row.name or "?"), tostring(row.dex), tonumber(row.distance) or 0))
  local freshBefore = dexCount(tonumber(row.pet_id) or 0, handleOf(row))
  cap.dex_before = freshBefore or tonumber(row.dex) or 0
  cap.ball_name = itemName(ball)
  cap.stage = "card"
  cap.uuid = uuid
  cap.ball = ball
  cap.key = nil
  cap.deadline = now() + bounded(waitSeconds, 12, 1, 30)
  cap.row = row
  local ok, err = send(ids.CSProtoCatchPetCard, "申請星結卡",
    {client_param = uuid, item_id = ball, is_create = true},
    function(rsp, code)
      if cap.stage ~= "card" then return end
      local c = tonumber(code) or 0
      if c ~= 0 then cap.stage = "failed"; cap.error = "申請星結卡被拒絕（" .. c .. "）"; return end
      if type(rsp) ~= "table" then cap.stage = "failed"; cap.error = "申請星結卡回包為空"; return end
      local key = tonumber(rsp.catch_key)
      if not key or key <= 0 then cap.stage = "failed"; cap.error = "伺服器未返回有效星結卡憑據"; return end
      cap.key = key
      cap.stage = "pet"
      cap.deadline = now() + bounded(waitSeconds, 12, 1, 30)
      local em = entityManager()
      local h = em.GetEntity(row.entity_id)
      local _, d = entityOf(h)
      if not d or tostring(d.UUID) ~= row.uuid then
        -- 實體已變化：退還星結卡，避免白扣道具
        cap.stage = "refund"
        send(ids.CSProtoCatchPetCard, "歸還未使用星結卡",
          {client_param = uuid, item_id = ball, is_create = false, catch_key = key},
          function() cap.stage = "failed"; cap.error = "目標已離開，星結卡已歸還" end)
        return
      end
      local p = d:GetPosition()
      local payload = {
        tar_id = uuid, item_id = ball, catch_key = key,
        day_weather = tonumber(CS.System.Convert.ToInt32(
          CS.Lens.Gameplay.Modules.Azur.GameTime.GetServerPeriod())) or 0,
        position = {x = tonumber(p.x), y = tonumber(p.y), z = tonumber(p.z)},
      }
      send(ids.CSProtoCatchPet, "提交星結捕獲", payload, function(rsp2, code2)
        local c2 = tonumber(code2) or 0
        if cap.stage ~= "pet" then return end
        if c2 ~= 0 then cap.stage = "failed"; cap.error = "提交星結被拒絕（" .. c2 .. "）"; return end
        local success = type(rsp2) == "table" and rsp2.success == true
        cap.success = success
        cap.guid = rsp2 and tostring(rsp2.guid or 0) or "0"
        cap.stage = "over"
        cap.deadline = now() + bounded(waitSeconds, 12, 1, 30)
        send(ids.CSProtoCatchPetPlayOver, "確認星結結算",
          {tar_id = uuid, day_weather = tonumber(CS.System.Convert.ToInt32(
            CS.Lens.Gameplay.Modules.Azur.GameTime.GetServerPeriod())) or 0},
          function(_, code3)
            local c3 = tonumber(code3) or 0
            if c3 ~= 0 then
              cap.stage = "done"
              cap.error = "結算確認被拒絕（" .. c3 .. "），捕獲結果以伺服器為準"
              return
            end
            cap.stage = "done"
            if not success then
              S.history = S.history or {}
              table.insert(S.history, 1, {
                t = os and os.date and os.date("%H:%M:%S") or "--:--:--",
                name = tostring(row and row.name or cap.uuid),
                before = cap.dex_before or 0,
                after = cap.dex_before or 0,
                ok = false,
                ball = cap.ball or 0,
                ballName = cap.ball_name or "",
                special = (cap.row and cap.row.special) or nil,
              })
              while #S.history > 50 do table.remove(S.history) end
            end
            if success then
              local caughtName = tostring(row and row.name or cap.uuid)
              S.dexCache = {}
              local before = tonumber(cap.dex_before) or 0
              local after = before + 1
              local petId = cap.row and tonumber(cap.row.pet_id) or 0
              if petId and petId > 0 then
                local counted = dexCount(petId, nil)
                -- 伺服器的圖鑑同步可能晚於結算包，讀數還是舊值時至少按 +1 記，
                -- 避免歷史裡出現“3→3”。
                if counted then after = math.max(counted, before + 1) end
              end
              S.history = S.history or {}
              local record = {
                t = os and os.date and os.date("%H:%M:%S") or "--:--:--",
                name = caughtName,
                before = before,
                after = after,
                ok = true,
                ball = cap.ball or 0,
                ballName = cap.ball_name or "",
                special = (cap.row and cap.row.special) or nil,
              }
              table.insert(S.history, 1, record)
              while #S.history > 50 do table.remove(S.history) end
              -- 捕捉後立即強制重讀圖鑑（必要時 1 秒後重試，最多 5 次）
              if petId and petId > 0 then
                S.dexReflow = {petId = petId, row = record, before = before, tries = 0, at = now() + 1}
              end
              note("星結成功：" .. caughtName)
            else
              cap.error = "伺服器返回星結未成功：" .. tostring(row.name or row.uuid)
            end
          end)
      end)
    end)
  if not ok then
    cap.stage = "idle"
    return false, tostring(err)
  end
  return true, nil
end

local function advanceCapture()
  local cap = captureState()
  if cap.stage == "idle" or cap.stage == "done" or cap.stage == "failed" then return nil end
  if now() > (cap.deadline or 0) then
    local stage = cap.stage
    cap.stage = "failed"
    cap.error = "星結協議等待回包超時（" .. tostring(stage) .. "），未重複提交"
    return cap.error
  end
  return nil
end

-- 主狀態機 ---------------------------------------------------------------
local function phaseReset()
  S.phase = "idle"
  S.target = nil
  S.weakenHits = 0
  S.nextWeaken = 0
end

local function targetKey(row)
  if not row then return "" end
  if row.uuid then return "u:" .. tostring(row.uuid) end
  if row.object_id then return "p:" .. tostring(row.object_id) end
  return ""
end

-- 返回 row, err, detail。detail 說明“為什麼一個都沒選出來”，便於介面直接顯示。
-- 特殊個體優先：在大範圍（預設 150m）內找閃光/異色/星彩，跳過已訪問與 BOSS
local function pickSpecial(radius)
  local limit = math.max(radius, 150)
  local rows = scanNear(limit)
  local best, bestDistance
  for _, row in ipairs(rows) do
    local key = row.uuid and ("e" .. tostring(row.uuid)) or nil
    if row.special and not (key and S.visited[key]) and not (row.boss and S.skipBoss) then
      if not bestDistance or (row.distance or 0) < bestDistance then best, bestDistance = row, row.distance or 0 end
    end
  end
  return best
end

-- 只挑圖鑑未滿的（用於“指定全圖也抓未滿”這條路徑：它必須真正看圖鑑，
-- 不能被指定全圖模式的 ignoreDex 關掉過濾）
local function pickUnfilled(radius, dexLimit, allowUnknown)
  local rows = scanNear(radius)
  local best, bestDistance
  for _, row in ipairs(rows) do
    local key = row.uuid and ("e" .. tostring(row.uuid)) or nil
    if not entityBlocked(row) and not (row.boss and S.skipBoss) then
      local open
      if row.dex ~= nil then open = row.dex < dexLimit
      else open = allowUnknown and true or false end
      if open and (not bestDistance or (row.distance or 0) < bestDistance) then
        best, bestDistance = row, row.distance or 0
      end
    end
  end
  return best
end

-- 點位自帶 petId：只有圖鑑還沒滿 5 只的物種才值得傳過去。返回 nil 表示這批點位
-- 沒有 petId（舊資料），呼叫方退回原來的“盲傳任意點位”。
local function unfilledPointNames(dexLimit)
  local names, known, seen = {}, false, {}
  for _, row in ipairs(S.points or {}) do
    local pet = tonumber(row.pet) or 0
    -- A habitat marker names the species that live around it but holds no creature on arrival.
    local habitat = tostring(row.kind or "") == "KiboArea"
    if pet > 0 and not habitat then
      known = true
      local count = dexCount(pet)
      if (count == nil or count < dexLimit) and row.name and #row.name > 0 and not seen[row.name] then
        seen[row.name] = true
        names[#names + 1] = row.name
      end
    end
  end
  if not known then return nil end
  return names
end

local function pickNear(radius, dexLimit, allowUnknown, weakenBoss)
  local rows, err = scanNear(radius)
  if err then return nil, err end
  local origin = playerPosition()
  local t = now()
  local cooled, full, blocked, airborne = 0, 0, 0, 0
  local specialBest, specialDistance
  local originY = origin and origin.y or 0
  for _, row in ipairs(rows) do
    local entityKey = row.uuid and ("e" .. tostring(row.uuid)) or nil
    local untilTime = S.cooldown[row.uuid]
    if entityBlocked(row) then
      blocked = blocked + 1
    elseif row.boss and S.skipBoss then
      blocked = blocked + 1
    elseif row.special then
      -- 特殊個體無檢視鑑上限，且優先順序最高
      if not specialDistance or (row.distance or 0) < specialDistance then
        specialBest, specialDistance = row, row.distance or 0
      end
    elseif S.skipAir and math.abs((row.y or originY) - originY) > 12 then
      airborne = airborne + 1
    elseif untilTime and t < untilTime then
      cooled = cooled + 1
    elseif (not row.catchable) and row.boss then
      -- 只有 BOSS 必須先打殘；普通奇波即使介面返回不可捕捉也照常嘗試（結果由伺服器裁決）。
      blocked = blocked + 1
    else
      local dex = row.dex
      local done = false
      if dex ~= nil and not S.ignoreDex then done = dex >= dexLimit end
      if dex == nil and not allowUnknown then done = true end
      if done then full = full + 1 else return row, nil, nil end
    end
  end
  if specialBest then return specialBest end
  -- 先挑“站在這裡就能抓”的（≤ ARRIVE_RADIUS），避免剛落地就飛走
  local closeBest, closeDistance
  for _, row in ipairs(rows) do
    local key = row.uuid and ("e" .. tostring(row.uuid)) or nil
    if (row.distance or 0) <= ARRIVE_RADIUS and not entityBlocked(row)
       and not (row.boss and S.skipBoss) then
      local full = (not S.ignoreDex) and row.dex ~= nil and row.dex >= dexLimit
      if not full and (not closeDistance or (row.distance or 0) < closeDistance) then
        closeBest, closeDistance = row, row.distance or 0
      end
    end
  end
  if closeBest then return closeBest end
  if #rows == 0 then return nil, nil, "半徑內沒有奇波" end
  return nil, nil, string.format("附近 %d 隻：冷卻 %d · 圖鑑已滿 %d · 不可捕捉 %d · 空中 %d",
    #rows, cooled, full, blocked, airborne)
end

local function pickSpawn(targets, origin)
  local rows, err = scanSpawnPoints(targets, origin)
  if err then return nil, err, rows end
  for _, row in ipairs(rows) do
    if not S.visited[targetKey(row)] then return row, nil, rows end
  end
  -- 刷新點名稱與奇波名對不上時（不同客戶端的表結構差異），退化為按刷新點順序巡點：
  -- 到達後仍會按名稱實體匹配，命中才捕捉，未命中的點會被標記為已訪問。
  if #rows == 0 then
    local candidates = S.spawnAll or {}
    for _, row in ipairs(candidates) do
      if not S.visited[targetKey(row)] then return row, nil, rows end
    end
  end
  return nil, nil, rows
end


-- ===== 記錄點模式：到點等載入 + 錯峰批次投擲 =====
local function spotStops(points)
  local stops = {}
  for _, p in ipairs(points or {}) do
    local last = stops[#stops]
    if last and distance(last, p) <= 6 then
      -- 離上一個點太近：合併成一個點，保留順序
    else
      stops[#stops + 1] = {x = p.x, y = p.y, z = p.z}
    end
  end
  return stops
end

local function spotSubmitJob(job)
  local ids, idError = protoIds()
  if not ids then job.stage = "failed"; job.error = idError or "協議表不可用"; return end
  if ids.CSProtoCatchPetCard ~= 11223 or ids.CSProtoCatchPet ~= 10714 or ids.CSProtoCatchPetPlayOver ~= 11224 then
    job.stage = "failed"; job.error = "星結協議版本不匹配"; return
  end
  local ball = pickBall()
  if not ball or ball <= 0 then job.stage = "failed"; job.error = "沒有可用的星結卡"; return end
  local bag = world() and world().BagMgr
  if bag then
    local have = 0
    pcall(function() have = tonumber(bag:getItemNumByItemId(ball)) or 0 end)
    if have <= 0 then job.stage = "failed"; job.error = "當前星結道具數量不足"; return end
  end
  local uuid = tonumber(job.uuid)
  if not uuid or math.type(uuid) ~= "integer" or tostring(uuid) ~= job.uuid then
    job.stage = "failed"; job.error = "目標 UUID 無法轉換"; return
  end
  local waitSeconds = bounded(S.waitSeconds or 12, 12, 1, 30)
  job.ball = ball
  job.ball_name = itemName(ball)
  do
    local store = GG("L_PetStore")
    if store then
      local okCheck, canAdd = pcall(function() return store:checkPetBoxCanAdd() end)
      if okCheck and canAdd == false then note("奇波倉庫可能已滿，仍嘗試提交") end
    end
  end
  job.stage = "card"
  job.deadline = now() + waitSeconds
  S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}
  S.stats.attempt = (S.stats.attempt or 0) + 1
  send(ids.CSProtoCatchPetCard, "申請星結卡", {client_param = uuid, item_id = ball, is_create = true},
    function(rsp, code)
      if job.stage ~= "card" then return end
      local c = tonumber(code) or 0
      if c ~= 0 then job.stage = "failed"; job.error = "申請星結卡被拒絕（" .. c .. "）"; return end
      if type(rsp) ~= "table" then job.stage = "failed"; job.error = "申請星結卡回包為空"; return end
      local key = tonumber(rsp.catch_key)
      if not key or key <= 0 then job.stage = "failed"; job.error = "伺服器未返回星結卡憑據"; return end
      job.key = key
      job.stage = "pet"
      job.deadline = now() + waitSeconds
      local em = entityManager()
      local h = em.GetEntity(job.entity_id)
      local _, d = entityOf(h)
      if not d or tostring(d.UUID) ~= job.uuid then
        job.stage = "failed"; job.error = "目標已離開"; return
      end
      local p = d:GetPosition()
      send(ids.CSProtoCatchPet, "提交星結捕獲", {
        tar_id = uuid, item_id = ball, catch_key = key,
        day_weather = tonumber(CS.System.Convert.ToInt32(
          CS.Lens.Gameplay.Modules.Azur.GameTime.GetServerPeriod())) or 0,
        position = {x = tonumber(p.x), y = tonumber(p.y), z = tonumber(p.z)},
      }, function(rsp2, code2)
        if job.stage ~= "pet" then return end
        local c2 = tonumber(code2) or 0
        if c2 ~= 0 then job.stage = "failed"; job.error = "提交星結被拒絕（" .. c2 .. "）"; return end
        job.server_success = type(rsp2) == "table" and rsp2.success == true
        job.stage = "over"
        job.deadline = now() + waitSeconds
        send(ids.CSProtoCatchPetPlayOver, "確認星結結算", {
          tar_id = uuid, day_weather = tonumber(CS.System.Convert.ToInt32(
            CS.Lens.Gameplay.Modules.Azur.GameTime.GetServerPeriod())) or 0,
        }, function(_, code3)
          local c3 = tonumber(code3) or 0
          job.stage = "done"
          job.ok = (c3 == 0) and job.server_success
          if not job.ok then job.error = c3 ~= 0 and ("結算確認被拒絕（" .. c3 .. "）") or "星結未成功" end
        end)
      end)
    end)
end

local function spotJobVerify(job)
  local handle
  pcall(function() handle = entityManager().GetEntity(job.entity_id) end)
  local _, d = entityOf(handle)
  local stillThere = d ~= nil and tostring(d.UUID) == job.uuid
  local hp = 0
  if d then pcall(function() hp = tonumber(d.aliveProperty.hp) or 0 end) end
  if (not stillThere) or hp <= 0 then return true end
  local before = tonumber(job.dex_before) or 0
  if job.pet_id and tonumber(job.pet_id) and tonumber(job.pet_id) > 0 and before > 0 then
    S.dexCache = S.dexCache or {}
    S.dexCache["p" .. tostring(job.pet_id)] = nil
    local counted = dexCount(tonumber(job.pet_id), handle)
    if counted and counted > before then return true end
  end
  return false
end

local function spotResolveJob(R, job)
  local key = job.uuid
  S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}
  do
    local before = tonumber(job.dex_before) or 0
    local caught = job.stage == "caught"
    S.history = S.history or {}
    table.insert(S.history, 1, {
      t = os and os.date and os.date("%H:%M:%S") or "--:--:--",
      name = tostring(job.name or ""),
      before = before,
      after = caught and (before + 1) or before,
      ok = caught,
      ball = job.ball or 0,
      ballName = job.ball_name or "",
      special = job.special,
    })
    while #S.history > 50 do table.remove(S.history) end
  end
  if job.stage == "caught" then
    R.caught[key] = true
    R.attempts[key] = nil
    S.stats.ok = (S.stats.ok or 0) + 1
    S.dexCache = {}
    note(string.format("抓到 %s（第 %d 個點）", tostring(job.name or ""), R.index or 0))
  else
    local attempts = (R.attempts[key] or 0) + 1
    R.attempts[key] = attempts
    S.stats.fail = (S.stats.fail or 0) + 1
    S.stats.last = tostring(job.error or "星結失敗")
    if job.special then
      note(string.format("%s 是閃光奇波，第 %d 次失敗（%s），繼續抓", tostring(job.name or ""), attempts, tostring(job.error or "")))
    elseif attempts >= (S.spotAttempts or 10) then
      R.givenUp[key] = true
      if job.entity_id then
        S.killing = {entity_id = job.entity_id, name = job.name, tries = 0, hp0 = 0}
        note(string.format("%s 連續 %d 次沒抓到，改為擊殺", tostring(job.name or ""), attempts))
      else
        note(string.format("%s 連續 %d 次沒抓到，本輪放棄", tostring(job.name or ""), attempts))
      end
    else
      note(string.format("%s 第 %d 次失敗（%s），繼續補投", tostring(job.name or ""), attempts, tostring(job.error or "")))
    end
  end
end

local function spotJobsTick(R)
  local jobs = R.jobs
  if not jobs or #jobs == 0 then return end
  local t = now()
  for i = #jobs, 1, -1 do
    local job = jobs[i]
    if job.stage == "card" or job.stage == "pet" or job.stage == "over" then
      if t >= (job.deadline or 0) then job.stage = "failed"; job.error = "星結協議等待超時" end
    elseif job.stage == "done" then
      if job.ok then
        if S.verifyCapture then
          job.stage = "verify"; job.verify_until = t + 8
        else
          job.stage = "caught"
        end
      else
        job.stage = "failed"; job.error = job.error or "星結未成功"
      end
    elseif job.stage == "verify" then
      if spotJobVerify(job) then
        job.stage = "caught"
      elseif t >= (job.verify_until or 0) then
        job.stage = "failed"; job.error = "未確認抓到（圖鑑沒加、實體還在）"
      end
    end
    if job.stage == "caught" or job.stage == "failed" then
      table.remove(jobs, i)
      spotResolveJob(R, job)
    end
  end
end

local function spotEnqueue(R, row)
  local key = tostring(row.uuid)
  if not key or R.caught[key] or R.givenUp[key] then return end
  for _, job in ipairs(R.jobs or {}) do if job.uuid == key then return end end
  local job = { uuid = key, entity_id = row.entity_id, name = row.name or "", stage = "queued",
                pet_id = row.pet_id, special = row.special, dex_before = tonumber(row.dex) or 0 }
  pcall(function()
    local counted = dexCount(tonumber(row.pet_id) or 0, handleOf(row))
    if counted then job.dex_before = counted end
  end)
  R.jobs[#R.jobs + 1] = job
end

local function petBoxCount()
  local store = GG("L_PetStore")
  if not store then return 0 end
  local ok, list = pcall(function() return store:getPetList() end)
  if not ok or type(list) ~= "table" then return 0 end
  local count = 0
  for _ in pairs(list) do count = count + 1 end
  return count
end

local function catchCardCount()
  local ball = pickBall()
  local w = world()
  if not ball or ball <= 0 or not w or not w.BagMgr then return 0 end
  local ok, value = pcall(function() return w.BagMgr:getItemNumByItemId(ball) end)
  if not ok then return 0 end
  return tonumber(value) or 0
end

local function spotNextStop(R)
  R.index = R.index + 1
  R.jobs = {}
  R.phase = "travel"
  R.retried = false
  S.scanCache = {}
  if R.index > #R.stops then
    if not S.cycleInit then
      S.cycleInit = true
      S.cycleDelayUntil = now() + 2.0
    end
    if now() < (S.cycleDelayUntil or 0) then
      return string.format("busy|等待 %.1fs 後處理放生/製作", (S.cycleDelayUntil or now()) - now())
    end
    local threshold = S.releaseThreshold or 550
    local card_threshold = S.craftThreshold or 200
    if S.killMode then
      if S.autoCraft and not S.cycleCraftDone then
        S.cycleCraftDone = true
        local cards = catchCardCount()
        if cards < card_threshold then
          note(string.format("殺怪模式：星結卡 %d 張，低於 %d，先製作", cards, card_threshold))
          return string.format("craft|星結卡 %d 張，低於 %d，開始製作", cards, card_threshold)
        end
      end
    elseif S.killOnFull then
      local count = petBoxCount()
      if count >= threshold then
        if S.autoCraft and not S.cycleCraftDone then
          S.cycleCraftDone = true
          local cards = catchCardCount()
          if cards < card_threshold then
            note(string.format("星結卡 %d 張，低於 %d，先製作", cards, card_threshold))
            return string.format("craft|星結卡 %d 張，低於 %d，開始製作", cards, card_threshold)
          end
        end
        S.cycleReleaseDone = nil
        S.cycleCraftDone = nil
        local seconds = math.floor((R.t0 or now()) + (S.respawnSeconds or 600) - now())
        S.spotRound = nil
        return string.format("killmode|%d|奇波數量 %d 隻，達到 %d，本輪結束後轉殺怪模式",
          math.max(0, seconds), count, threshold)
      end
      if S.autoCraft and not S.cycleCraftDone then
        S.cycleCraftDone = true
        local cards = catchCardCount()
        if cards < card_threshold then
          note(string.format("星結卡 %d 張，低於 %d，先製作", cards, card_threshold))
          return string.format("craft|星結卡 %d 張，低於 %d，開始製作", cards, card_threshold)
        end
      end
    else
      if not S.cycleReleaseDone then
        S.cycleReleaseDone = true
        local count = petBoxCount()
        if count > threshold then
          note(string.format("奇波小屋 %d 隻，超過 %d，先放生", count, threshold))
          return string.format("release|奇波小屋 %d 隻，超過 %d，開始放生", count, threshold)
        end
      end
      if S.autoCraft and not S.cycleCraftDone then
        S.cycleCraftDone = true
        local cards = catchCardCount()
        if cards < card_threshold then
          note(string.format("星結卡 %d 張，低於 %d，先製作", cards, card_threshold))
          return string.format("craft|星結卡 %d 張，低於 %d，開始製作", cards, card_threshold)
        end
      end
    end
    S.cycleReleaseDone = nil
    S.cycleCraftDone = nil
    S.cycleInit = nil
    local seconds = math.floor((R.t0 or now()) + (S.respawnSeconds or 600) - now())
    S.spotRound = nil
    if seconds > 0 then
      return string.format("wait|%d|記錄點：本輪 %d 個點完成，原地待機等待刷新", seconds, #R.stops)
    end
    return "rescan|記錄點：本輪完成，立即開始下一輪"
  end
  return string.format("busy|前往第 %d 個點", R.index)
end

function S.recordSpecialCreature(candidate)
  S.specialRecords = S.specialRecords or {}
  local key = tostring(candidate.uuid)
  for _, row in ipairs(S.specialRecords) do
    if row.key == key then return end
  end
  S.specialRecords[#S.specialRecords + 1] = {
    key = key,
    name = tostring(candidate.name or ""),
    kind = tostring(candidate.special or ""),
    x = candidate.x, y = candidate.y, z = candidate.z,
    at = now(),
  }
  note(string.format("記錄特殊個體：%s（%s）", tostring(candidate.name or ""), tostring(candidate.special or "")))
end

function S.exportSpecialRecords()
  local lines = {}
  for _, row in ipairs(S.specialRecords or {}) do
    lines[#lines + 1] = string.format("%s|%s|%.1f|%.1f|%.1f", row.name, row.kind, row.x or 0, row.y or 0, row.z or 0)
  end
  return table.concat(lines, "\n")
end

function S.clearSpecialRecords()
  S.specialRecords = {}
  return "ok"
end

local function spotTick(origin, nameList)
  local points = S.spotPoints or {}
  if #points == 0 then return "idle|記錄點模式：還沒有記錄點，走到刷新點按 F7 記錄" end
  if #nameList == 0 and not S.killMode then return "idle|記錄點模式：請先新增要抓的奇波名稱" end
  local t = now()
  if S.killing then
    local state = nil
    for _ = 1, math.max(1, math.min(10, S.killHits or 3)) do
      state = killStep()
      if state ~= "hitting" or not S.killing then break end
    end
    if state == "hitting" then
      return string.format("busy|擊殺 %s（第 %d 次）", S.killing.name or "", S.killing.tries)
    end
    local finished = S.killing and S.killing.name or ""
    S.killing = nil
    if state == "dead" then
      S.killCount = (S.killCount or 0) + 1
      if finished ~= "" then note("已擊殺：" .. finished .. "（累計 " .. tostring(S.killCount) .. "）") end
    elseif state == "gone" then
      S.killGone = (S.killGone or 0) + 1
      if finished ~= "" then note("目標消失：" .. finished .. "（消失 " .. tostring(S.killGone) .. "）") end
    elseif state == "giveup" then
      S.killGiveUp = (S.killGiveUp or 0) + 1
      if finished ~= "" then note("放棄擊殺：" .. finished .. "（放棄 " .. tostring(S.killGiveUp) .. "）") end
    end
    if not S.killing and S.killQueue and #S.killQueue > 0 then
      S.killing = table.remove(S.killQueue, 1)
      return string.format("busy|擊殺 %s", tostring(S.killing.name or ""))
    end
  end
  local R = S.spotRound
  if not R then
    R = { stops = spotStops(points), index = 0, phase = "travel", t0 = 0,
          caught = {}, givenUp = {}, attempts = {}, jobs = {}, retried = false }
    S.spotRound = R
  end
  spotJobsTick(R)
  if R.phase == "travel" then
    if R.index == 0 then R.index = 1 end
    local stop = R.stops[R.index]
    if not stop then return spotNextStop(R) end
    if distance(origin, stop) <= ARRIVE_RADIUS then
      if (R.t0 or 0) <= 0 then R.t0 = t end
      R.phase = "settle"
      R.settleUntil = t + (S.spotSettleSeconds or 10)
      R.retried = false
      S.scanCache = {}
      return string.format("busy|到達第 %d 個點，等待奇波載入", R.index)
    end
    if R.retried then
      note(string.format("第 %d 個點兩次傳送都沒到位，跳過", R.index))
      return spotNextStop(R)
    end
    R.retried = true
    return string.format("goto|%.2f|%.2f|%.2f", stop.x, stop.y, stop.z)
  end
  if R.phase == "settle" then
    if S.killMode then
      R.killed = R.killed or {}
      local radius = S.killRadius or S.spotRadius or 30
      local fresh, victims = 0, {}
      for _, candidate in ipairs(scanNear(radius)) do
        if (candidate.special or candidate.name_known) and (candidate.distance or 0) <= radius then
          local key = tostring(candidate.uuid)
          if not R.caught[key] and not R.givenUp[key] and not R.killed[key] then
            if candidate.special and not candidate.boss then
              if S.recordSpecialOnly then
                S.recordSpecialCreature(candidate)
              else
                spotEnqueue(R, candidate)
                fresh = fresh + 1
              end
            elseif candidate.name_known and nameAllowed(candidate.name) and #victims < 8 then
              victims[#victims + 1] = candidate
            end
          end
        end
      end
      if #victims > 0 and S.groupKill then
        S.killQueue = S.killQueue or {}
        for _, target in ipairs(victims) do
          local key = tostring(target.uuid)
          if not R.killed[key] then
            R.killed[key] = true
            S.killQueue[#S.killQueue + 1] = {entity_id = target.entity_id, name = target.name, hp0 = target.hp}
          end
        end
        if not S.killing and #S.killQueue > 0 then
          S.killing = table.remove(S.killQueue, 1)
          return string.format("busy|擊殺 %s", tostring(S.killing.name or ""))
        end
      elseif #victims > 0 then
        local target = victims[1]
        R.killed[tostring(target.uuid)] = true
        S.killing = {entity_id = target.entity_id, name = target.name, tries = 0, hp0 = target.hp}
        return string.format("busy|擊殺 %s", tostring(target.name or ""))
      end
      if fresh > 0 then
        R.phase = "capture"
        R.nextSubmit = 0
        return string.format("busy|第 %d 個點發現 %d 隻閃光奇波，開始捕捉", R.index, fresh)
      end
      if t >= (R.settleUntil or 0) then
        note(string.format("第 %d 個點選殺完成，跳轉", R.index))
        return spotNextStop(R)
      end
      return string.format("busy|第 %d 個點繼續掃描（%.0fs）", R.index, (R.settleUntil or t) - t)
    end
    local fresh = 0
    for _, candidate in ipairs(scanNear(S.spotRadius or 30)) do
      if (candidate.special or (candidate.name_known and nameAllowed(candidate.name)))
         and (candidate.distance or 0) <= (S.spotRadius or 30) then
        local key = tostring(candidate.uuid)
        if candidate.special and S.recordSpecialOnly then
          S.recordSpecialCreature(candidate)
        elseif not R.caught[key] and not R.givenUp[key] then
          spotEnqueue(R, candidate); fresh = fresh + 1
        end
      end
    end
    if fresh > 0 then
      R.phase = "capture"
      R.nextSubmit = 0
      return string.format("busy|第 %d 個點發現 %d 隻名單奇波，開始投擲", R.index, fresh)
    end
    if t >= (R.settleUntil or 0) then
      note(string.format("第 %d 個點等了 %d 秒沒刷出名單奇波，跳過", R.index, S.spotSettleSeconds or 10))
      return spotNextStop(R)
    end
    return string.format("busy|第 %d 個點等待載入（%.0fs）", R.index, (R.settleUntil or t) - t)
  end
  if R.phase == "capture" then
    local queued, inflight = 0, 0
    for _, job in ipairs(R.jobs) do
      if job.stage == "queued" then queued = queued + 1 else inflight = inflight + 1 end
    end
    if queued > 0 then
      local canSubmit = (S.spotBatch ~= false) or inflight == 0
      if canSubmit and t >= (R.nextSubmit or 0) then
        local job
        for _, j in ipairs(R.jobs) do if j.stage == "queued" then job = j; break end end
        if job then spotSubmitJob(job); R.nextSubmit = t + (S.spotStagger or 0.5) end
      end
      return string.format("busy|第 %d 個點投擲中（排隊 %d，進行中 %d）", R.index, queued, inflight)
    end
    if inflight > 0 then
      return string.format("busy|第 %d 個點等待 %d 個星結結果", R.index, inflight)
    end
    local remain = 0
    S.scanCache = {}
    for _, candidate in ipairs(scanNear(S.spotRadius or 30)) do
      if candidate.name_known and nameAllowed(candidate.name)
         and (candidate.distance or 0) <= (S.spotRadius or 30) then
        local key = tostring(candidate.uuid)
        if not R.caught[key] and not R.givenUp[key] and (R.attempts[key] or 0) < (S.spotAttempts or 10) then
          spotEnqueue(R, candidate); remain = remain + 1
        end
      end
    end
    if remain > 0 then
      R.nextSubmit = 0
      return string.format("busy|第 %d 個點補投 %d 隻", R.index, remain)
    end
    return spotNextStop(R)
  end
  return "busy"
end

local installToastFilter

function S.tick(mode, radius, dexLimit, waitSeconds, weaken, hpPct, allowUnknown, arrived, targets, points, ballFallback, ballOverride, world, tpDelay, capDelay, skipAir, ballList, skipBoss, pointOnce, killNonSpecial, killDexFull, mapUnfilled, requireCatchable, muteToasts, killOthers, killSkipUnfilled, respawnSeconds, verifyCapture, spotRadius, spotStagger, spotAttempts, spotBatch, resumeTimer, autoRelease, autoCraft, releaseThreshold, craftThreshold, killOnFull, killRadius, spotSettleSeconds, recordSpecialOnly, killHits, groupKill)
  local okAll, ret = pcall(function()
    radius = bounded(radius, 25, 1, 120)
    dexLimit = 5   -- 固定 5：圖鑑未滿模式每物種抓 5 只；指定全圖不受限制
    waitSeconds = bounded(waitSeconds, 12, 1, 30)
    weaken = flag(weaken)
    hpPct = bounded(hpPct, 15, 5, 60)
    allowUnknown = flag(allowUnknown)
    -- C++ 傳 0/1；字串形式也接受，避免呼叫方改動引數型別後模式靜默失效。
    local modeNumber = tonumber(mode)
    if mode == "map" or modeNumber == 1 then mode = "map"
    elseif mode == "dex" or modeNumber == 2 then mode = "dex"
    elseif mode == "list" or modeNumber == 4 then mode = "list"
    elseif mode == "spot" or modeNumber == 5 then mode = "spot"
    elseif mode == "kill" or modeNumber == 6 then mode = "kill"
    else mode = "near" end
    S.mode = mode
    local nameList = {}
    for item in tostring(targets or ""):gmatch("[^\n]+") do
      item = item:gsub("^%s+", ""):gsub("%s+$", "")
      if #item > 0 then nameList[#nameList + 1] = item end
    end
    S.wanted = nameList
    S.ignoreDex = (mode == "map" or mode == "list")   -- 指定全圖 / 名單：不受圖鑑上限限制
    S.points = parsePoints(points)
    S.respawnSeconds = math.max(0, math.min(7200, num(respawnSeconds, 600)))
    S.verifyCapture = (verifyCapture == nil) or flag(verifyCapture)
    S.spotRadius = bounded(spotRadius, 30, 5, 500)
    S.spotStagger = bounded(spotStagger, 0.5, 0.1, 10)
    S.spotAttempts = math.max(1, math.min(100, math.floor(num(spotAttempts, 10))))
    S.spotBatch = (spotBatch == nil) or flag(spotBatch)
    S.resumeTimer = (resumeTimer == nil) or flag(resumeTimer)
    S.autoRelease = (autoRelease ~= nil) and flag(autoRelease) or false
    S.autoCraft = (autoCraft ~= nil) and flag(autoCraft) or false
    S.releaseThreshold = math.max(0, math.min(600, math.floor(num(releaseThreshold, 550))))
    S.craftThreshold = math.max(0, math.min(999999, math.floor(num(craftThreshold, 200))))
    S.killOnFull = (killOnFull ~= nil) and flag(killOnFull) or false
    S.killRadius = bounded(killRadius, 25, 5, 120)
    S.spotSettleSeconds = bounded(spotSettleSeconds, 10, 2, 60)
    S.recordSpecialOnly = (recordSpecialOnly ~= nil) and flag(recordSpecialOnly) or false
    S.killHits = math.max(1, math.min(10, tonumber(killHits) or 3))
    S.groupKill = (groupKill ~= nil) and flag(groupKill) or false
    if mode == "spot" or mode == "kill" then
      S.spotPoints = {}
      for line in tostring(points or ""):gmatch("[^\n]+") do
        local x, y, z = line:match("^P|([^|]*)|([^|]*)|([^|]*)$")
        local px, py, pz = tonumber(x), tonumber(y), tonumber(z)
        if px and py and pz then S.spotPoints[#S.spotPoints + 1] = {x = px, y = py, z = pz} end
      end
    end
    S.waitPoint = nil
    if mode == "list" then
      for line in tostring(points or ""):gmatch("[^\n]+") do
        local x, y, z = line:match("^W|([^|]*)|([^|]*)|([^|]*)$")
        local px, py, pz = tonumber(x), tonumber(y), tonumber(z)
        if px and py and pz then S.waitPoint = {x = px, y = py, z = pz} end
      end
    end
    S.ballFallback = tonumber(ballFallback) or 0
    local nextBallOverride = tonumber(ballOverride) or 0
    if nextBallOverride ~= S.ballOverride then S.ballCache, S.cardProbe = nil, nil end
    S.ballOverride = nextBallOverride
    S.tpDelay = bounded(tpDelay, 1.5, 0, 15)
    S.capDelay = bounded(capDelay, 3, 0, 60)
    S.skipAir = flag(skipAir)
    S.skipBoss = skipBoss == nil or flag(skipBoss)
    S.radius = radius
    -- 指定全圖模式不受“圖鑑次數上限”約束（使用者點名要抓的就必須抓）
    S.ignoreDex = (mode == "map" or mode == "list")
    S.pointOnce = pointOnce == nil or flag(pointOnce)
    S.enabled = true   -- 走到這裡說明 C++ 正在驅動捕捉；快照據此決定是否允許掃描
    S.killNonSpecial = flag(killNonSpecial)
    S.killDexFull = flag(killDexFull)
    S.mapUnfilled = flag(mapUnfilled)
    S.requireCatchable = (requireCatchable == nil) or flag(requireCatchable)
    S.muteAllToasts = (muteToasts == nil) or flag(muteToasts)
    S.killOthers = flag(killOthers)
    S.killSkipUnfilled = (killSkipUnfilled == nil) or flag(killSkipUnfilled)
    if not S.toastFiltered then installToastFilter() end
    local worldNow = tonumber(world) or 0
    if worldNow > 0 and S.world and S.world ~= worldNow then
      -- 換圖：上一張圖的 visited 不能沿用到新圖。
      S.visited = {}
      S.flagsCache = {}
      S.nearMark = {}
      S.tpDone = {}
      S.tpLog = {}
      S.failCount = {}
      S.dexCache = {}
      S.scanCache = {}
      S.scanJob = nil
      S.snapCache = {}
      S.uiRows = nil
      S.target = nil
      S.phase = "idle"
      S.arrived_at = nil
    end
    if worldNow > 0 then S.world = worldNow end

    -- 1) 進行中的星結協議優先：只觀察回包，絕不重複提交。
    local cap = captureState()
    local timeout = advanceCapture()
    if timeout then return "ERR|" .. clean(timeout) end
    if cap.stage == "card" or cap.stage == "pet" or cap.stage == "over" or cap.stage == "refund" then
      return "busy|星結協議：" .. tostring(cap.stage)
    end
    if cap.stage == "failed" then
      S.uiRows = scanNear(60)
      S.dexCache = {}
      local why = cap.error or "星結失敗"
      S.capture_after = now() + (S.capDelay or 0)
      if cap.uuid then S.cooldown[tostring(cap.uuid)] = now() + 10 end
      cap.stage = "idle"
      phaseReset()
      return "ERR|" .. clean(why)
    end
    if cap.stage == "done" then
      S.capture_after = now() + (S.capDelay or 0)
      local success = cap.success
      local why = cap.error
      if success and mode == "list" and S.verifyCapture and cap.uuid then
        local r = cap.row or {}
        S.verify = {
          uuid = tostring(cap.uuid), entity_id = r.entity_id, name = r.name or "",
          pet_id = r.pet_id, before = cap.dex_before or 0,
          deadline = now() + 8,
        }
        cap.stage = "idle"
        phaseReset()
        return "busy|已提交星結，等待確認是否真的抓到"
      end
      if cap.uuid then
        local key = tostring(cap.uuid)
        S.failCount = S.failCount or {}
        if success then
          S.cooldown[key] = now() + 3
          S.failCount[key] = nil
          S.visited["e" .. key] = true
          S.retry = nil
          S.uiRows = scanNear(60)
        else
          local tries = (S.failCount[key] or 0) + 1
          S.failCount[key] = tries
          local fatal = (why or ""):find("不可星結", 1, true) or (why or ""):find("不可捕捉", 1, true)
                        or (why or ""):find("無法星結", 1, true)
          if fatal then
            S.visited["e" .. key] = true
            S.failCount[key] = nil
            note("伺服器判定不可星結，放棄該目標")
          elseif tries < 5 then
            -- 鎖定這隻：等「兩次捕捉間隔」後原地重試，不切換目標
            S.retry = {
              uuid = key,
              entity_id = cap.row and cap.row.entity_id or nil,
              name = cap.row and cap.row.name or "",
              at = now() + (S.capDelay or 3),
              tries = tries,
            }
          else
            S.cooldown[key] = now() + (S.capDelay or 3)
            S.visited["e" .. key] = true           -- 連續 3 次失敗才放棄
            S.failCount[key] = nil
          end
        end
      end
      -- 無論成功失敗都清空圖鑑快取：下一次掃描改用伺服器最新次數，
      -- 否則列表會停留在舊值（之前 TTL 60 秒，看起來像“不刷新”）。
      S.dexCache = {}
      cap.stage = "idle"
      phaseReset()
      S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}
      if success then
        S.stats.ok = (S.stats.ok or 0) + 1
        if cap.row and cap.row.special then
          S.specialStats = S.specialStats or {}
          S.specialStats[cap.row.special] = (S.specialStats[cap.row.special] or 0) + 1
        end
        return "idle|星結成功"
      end
      S.stats.fail = (S.stats.fail or 0) + 1
      S.stats.last = clean(why or "星結未成功")
      return "ERR|" .. clean(why or "星結未成功")
    end

    -- 名單模式：複核上一次星結是否真的成功（伺服器可能假成功）
    if S.verify then
      local v = S.verify
      local handle
      pcall(function() handle = entityManager().GetEntity(v.entity_id) end)
      local _, d = entityOf(handle)
      local stillThere = d ~= nil and tostring(d.UUID) == v.uuid
      local hp = 0
      if d then pcall(function() hp = tonumber(d.aliveProperty.hp) or 0 end) end
      local dexNow
      if v.pet_id and tonumber(v.pet_id) and tonumber(v.pet_id) > 0 and (v.before or 0) > 0 then
        S.dexCache = S.dexCache or {}
        S.dexCache["p" .. tostring(v.pet_id)] = nil
        local ok, counted = pcall(dexCount, tonumber(v.pet_id), handle)
        if ok then dexNow = counted end
      end
      local dexOk = dexNow ~= nil and (v.before or 0) > 0 and dexNow > (v.before or 0)
      local confirmed = dexOk or (not stillThere) or hp <= 0
      if confirmed then
        S.verify = nil
        S.visited["e" .. v.uuid] = true
        S.stats = S.stats or {attempt = 0, ok = 0, fail = 0, last = ""}
        S.stats.ok = (S.stats.ok or 0) + 1
        S.failCount = S.failCount or {}
        S.failCount[v.uuid] = nil
        note("確認抓到：" .. tostring(v.name or "") .. (dexOk and "（圖鑑 +1）" or ""))
        return "idle|星結成功"
      end
      if now() < (v.deadline or 0) then
        return string.format("busy|等待確認抓捕結果：%s", tostring(v.name or ""))
      end
      S.verify = nil
      local key = v.uuid
      S.failCount = S.failCount or {}
      local tries = (S.failCount[key] or 0) + 1
      S.failCount[key] = tries
      if tries < 5 then
        S.retry = {
          uuid = key, entity_id = v.entity_id, name = v.name or "",
          at = now() + (S.capDelay or 3), tries = tries,
        }
        note(string.format("未確認抓到 %s，重試第 %d 次", tostring(v.name or ""), tries))
        return "ERR|未確認抓捕成功，重試 " .. tostring(v.name or "")
      end
      S.visited["e" .. key] = true
      S.failCount[key] = nil
      note("多次未確認，跳過：" .. tostring(v.name or ""))
      return "ERR|多次未確認抓捕，跳過 " .. tostring(v.name or "")
    end
    -- 2) 基礎狀態
    local origin = playerPosition()
    if not origin then return "idle|尚未進入大世界" end
    local em = entityManager()
    local me, md = entityOf(em.ControllingHeroEntity)
    if not md then me, md = entityOf(em.MainPlayer) end
    if not md then return "idle|等待玩家實體" end

    -- 到達後實體 id 可能已變化：丟棄舊目標重新選擇。
    if S.dexReflow and now() >= S.dexReflow.at then
      local petId = S.dexReflow.petId
      S.dexCache = S.dexCache or {}
      S.dexCache["p" .. tostring(petId)] = nil
      local value = dexCount(petId, nil)
      if value and value > (S.dexReflow.before or 0) then
        if S.dexReflow.row then S.dexReflow.row.after = value end
        S.dexReflow = nil
      else
        S.dexReflow.tries = (S.dexReflow.tries or 0) + 1
        if S.dexReflow.tries >= 5 then
          S.dexReflow = nil
        else
          S.dexReflow.at = now() + 1
        end
      end
    end
    if arrived and mode == "list" then
      if S.listWaitPending then
        S.listWaitPending = false
        S.listWaitReached = true
      elseif (S.listT0 or 0) <= 0 then
        S.listT0 = now()
      end
    end
    if arrived then
      -- 傳送結束（成功或超時）都把這個點位記為已訪問，避免在同一處反覆傳送。
      if S.target and S.target.object_id and S.pointOnce ~= false then S.visited[pointKey(S.target)] = true end
      -- 活體目標：標記“已傳送過”，避免再次把它當瞬移目標；但不禁用捕捉。
      if S.target and S.target.uuid and not S.target.object_id then
        S.tpDone = S.tpDone or {}
        S.tpDone["e" .. tostring(S.target.uuid)] = true
      end
      -- 如果“到達”之後離它還是很遠，說明這次傳送沒成功（被拒/超時），
      -- 必須放棄這隻，否則會在同一個目標上反覆瞬移（嘗試數永遠是 0）。
      if S.target and S.target.uuid and not S.target.object_id then
        local here = playerPosition()
        if here and distance(here, S.target) > ARRIVE_RADIUS + 2 then
          S.visited["e" .. tostring(S.target.uuid)] = true
          S.transportFails = (S.transportFails or 0) + 1
          note("傳送未到位，放棄目標：" .. tostring(S.target.name or ""))
        end
      end
      -- 注意：活體目標這裡不能標記已訪問，否則落地後它會被跳過、永遠不抓。
      -- 活體的 visited 只在“捕捉成功”或“連續失敗 5 次放棄”時才寫。
      -- 記錄“傳送到過哪些點”（點位名 + 座標，最多 200 條）
      do
        local point = S.target or {}
        S.tpCount = (S.tpCount or 0) + 1
        S.tpLog = S.tpLog or {}
        table.insert(S.tpLog, 1, string.format("%s @ %.0f,%.0f",
          tostring(point.name or "點位"), tonumber(point.x) or 0, tonumber(point.z) or 0))
        while #S.tpLog > 200 do table.remove(S.tpLog) end
      end
      -- 站在這個點上時，6m 內的奇波都視為已傳送（同一批不用逐個再跳）
      do
        local origin = playerPosition()
        if origin then
          S.nearMark = S.nearMark or {}
          S.forcedSpecial = S.forcedSpecial or {}
          S.uiRows = scanNear(60)   -- 落地掃一次：介面列表就以這次為準
          if now() >= (S.arriveNoteAt or 0) then
            S.arriveNoteAt = now() + 5
            local rows = S.uiRows or {}
            local best
            for _, r in ipairs(rows) do
              if not best or (r.distance or 9e9) < (best.distance or 9e9) then best = r end
            end
            note(string.format("到達 %s：附近 %d 隻%s", tostring(S.target and S.target.name or "點位"), #rows,
              best and string.format("（最近 %s %.1fm dex=%s special=%s）", tostring(best.name or "?"),
                best.distance or 0, tostring(best.dex), tostring(best.special)) or "（空）"))
            local pet, wantDex = S.target and tonumber(S.target.pet) or 0, nil
            if pet > 0 then wantDex = dexCount(pet) end
            note(string.format("點位期望 pet=%d dex=%s kind=%s", pet, tostring(wantDex), tostring(S.target and S.target.kind or "")))
          end
          local pointKind = starKind(S.target and S.target.name or nil)
          for _, near in ipairs(scanNear(12)) do
            if (near.distance or 999) <= 6 and near.uuid then
              S.nearMark["e" .. tostring(near.uuid)] = true
              if pointKind then S.forcedSpecial[near.entity_id] = pointKind end
            end
          end
        end
      end
      -- A spawn point usually shows nothing until AOI has loaded it, and leaving at once meant the
      -- route never made a single attempt. Stay a moment when the arrival was a point and it is empty.
      if S.target and S.target.object_id and #scanNear(12) == 0 then
        S.arriveWait = now() + 12
        -- A filtered route can land on points that never hold a creature (habitat markers): after a
        -- few empty arrivals, sweep the whole map again instead of insisting on the species names.
        S.emptyPoints = (S.emptyPoints or 0) + 1
      else
        S.arriveWait = nil
        S.emptyPoints = 0
      end
      S.target = nil
      S.phase = "idle"
      S.weakenHits = 0
      S.arrived_at = now()
      S.teleport_after = now() + (S.tpDelay or 0)
    end
    if S.teleport_after and now() < S.teleport_after then
      return string.format("busy|已到達，等待瞬移延遲 %.1fs", S.teleport_after - now())
    end

    if S.enableCheck then
      S.enableCheck = false
      if S.killOnFull and mode == "spot" and petBoxCount() >= (S.releaseThreshold or 550) then
        return "killmode|0|奇波數量達到閾值，直接轉殺怪"
      end
    end
    -- 記錄點模式走獨立狀態機（到點等載入 + 批次投擲）
    if mode == "spot" or mode == "kill" then
      S.killMode = (mode == "kill")
      return spotTick(origin, nameList)
    end

    -- 3) 打殘（BOSS 不可直接捕捉）
    if S.phase == "weaken" and S.target then
      local h = em.GetEntity(S.target.entity_id)
      local _, d = entityOf(h)
      if not d then
        S.target = nil
        S.phase = "idle"
      else
        if tryCatchable(h, me) then
          S.phase = "acquire"
        else
          local pct = hpPercent(d, CS.Lens.Gameplay.Utility.MyFloatUtility)
          if pct and pct <= hpPct then
            S.cooldown[S.target.uuid] = now() + 10
            S.target = nil
            S.phase = "idle"
            return "ERR|目標血量已低於打殘閾值但仍不可捕捉，換下一個"
          end
          if now() >= (S.nextWeaken or 0) then
            S.nextWeaken = now() + WEAKEN_INTERVAL
            S.weakenHits = (S.weakenHits or 0) + 1
            if S.weakenHits > MAX_WEAKEN_HITS then
              S.cooldown[S.target.uuid] = now() + 10
              S.target = nil
              S.phase = "idle"
              return "ERR|打殘次數超限，換下一個目標"
            end
            local okHit, hitErr = pcall(hitOnce, h, me, d, S.refl)
            if not okHit then
              S.target = nil
              S.phase = "idle"
              return "ERR|打殘失敗：" .. clean(hitErr)
            end
          end
          return "busy|打殘 " .. tostring(S.target.name or "") .. "（第 " .. tostring(S.weakenHits or 0) .. " 次）"
        end
      end
    end

    -- 3.5) 捕捉冷卻期間原地等待，不要急著瞬移（否則冷卻還沒結束就已經飛到下一個點）
    if now() < (S.capture_after or 0) and (S.phase == "idle" or S.phase == "acquire") then
      return string.format("busy|等待捕捉間隔 %.1fs", S.capture_after - now())
    end

    -- 3.5) 秒殺任務優先：非特殊個體 / 圖鑑已滿的怪
    if S.killing then
      local state = killStep()
      if state == "hitting" then
        return string.format("busy|秒殺 %s（第 %d 次）", S.killing.name or "", S.killing.tries)
      end
      local finished = S.killing and S.killing.name or ""
      S.killing = nil
      if state == "dead" then
        S.killCount = (S.killCount or 0) + 1
        -- 殺掉之後把腳下的刷新點也標記掉，避免又瞬移回這個位置繼續空轉
        local here = playerPosition()
        if here then
          for _, point in ipairs(S.points or {}) do
            if distance(here, point) <= 12 then S.visited[pointKey(point)] = true end
          end
        end
        if finished ~= "" then note("已秒殺：" .. finished .. "（累計 " .. tostring(S.killCount) .. "）") end
      end
    end

    -- 3.6) 有掛起的重試目標：原地等間隔後重試同一只，絕不切換目標
    if S.retry then
      if now() < S.retry.at then
        return string.format("busy|等待重試 %s（第 %d/5 次）%.1fs", S.retry.name, S.retry.tries, S.retry.at - now())
      end
      local handle
      pcall(function() handle = entityManager().GetEntity(S.retry.entity_id) end)
      local fresh = handle and rowFromHandle(handle, origin, true)
      if fresh then
        fresh.dex = fresh.dex or 0
        S.target = fresh
        S.retry = nil
        S.phase = (fresh.distance or 0) > ARRIVE_RADIUS and "idle" or "acquire"
        if S.phase == "idle" then
          return string.format("goto|%.2f|%.2f|%.2f", fresh.x, fresh.y, fresh.z)
        end
      else
        -- 實體已經不在了：放棄這次重試
        S.retry = nil
      end
    end

    -- 4) 選擇目標：先看半徑內已載入的活體，再退到全圖點位
    if S.phase == "idle" or not S.target then
      -- Hold at a freshly reached point long enough for the creature to appear.
      if S.arriveWait then
        if now() < S.arriveWait then
          return string.format("busy|到達點位，等待載入 %.1fs", S.arriveWait - now())
        end
        S.arriveWait = nil
      end
      local row
      if mode == "map" then
        if #nameList == 0 then return "idle|請先選擇要捕捉的奇波名稱" end
        -- 指定全圖只抓“你點名的”奇波：先在同名活體裡挑（特殊個體優先 → 未滿優先 → 最近），
        -- 不再把未選中的奇波當目標。
        local function matchesWanted(candidate)
          if not candidate.name then return false end
          for _, want in ipairs(nameList) do
            if candidate.name:find(want, 1, true) then return true end
          end
          return false
        end
        local nearby, scanError = scanNear(math.max(radius, 120))
        if scanError then return "ERR|" .. clean(scanError) end
        if S.scanJob then return "busy|正在掃描附近奇波" end
        local namedRows = {}
        for _, candidate in ipairs(nearby) do
          local key = candidate.uuid and ("e" .. tostring(candidate.uuid)) or nil
          -- 點名目標 + 特殊個體（閃光/異色/星彩）都抓；其它未選中的普通奇波不抓
          local captured = candidate.uuid and S.visited["e" .. tostring(candidate.uuid)]
          if (matchesWanted(candidate) or candidate.special)
             and not captured and not (candidate.boss and S.skipBoss) then
            namedRows[#namedRows + 1] = candidate
          end
        end
        -- ① 同名裡的特殊個體優先抓
        for _, candidate in ipairs(namedRows) do
          if candidate.special and not entityBlocked(candidate)
             and (not row or (candidate.distance or 0) < (row.distance or 0)) then row = candidate end
        end
        -- ② 開關開啟時：同名裡“非特殊”的直接秒殺（優先於抓未滿/任意同名）
        if not row and S.killNonSpecial then
          local victim
          for _, candidate in ipairs(namedRows) do
            local captured = candidate.uuid and S.visited["e" .. tostring(candidate.uuid)]
            if not candidate.special and not captured
               and (not victim or (candidate.distance or 0) < (victim.distance or 0)) then victim = candidate end
          end
          if victim then
            S.killing = {entity_id = victim.entity_id, name = victim.name, tries = 0, hp0 = victim.hp}
            note(string.format("開始秒殺 %s（HP %s）", tostring(victim.name or ""), tostring(victim.hp or 0)))
            if (victim.distance or 0) > 20 then
              return string.format("goto|%.2f|%.2f|%.2f", victim.x, victim.y, victim.z)
            end
            return string.format("busy|秒殺非特殊個體 %s", tostring(victim.name or ""))
          end
        end
        -- ③ 其餘情況：抓未滿的 / 任意同名
        if not row then
          for _, candidate in ipairs(namedRows) do
            local open = candidate.dex == nil or candidate.dex < 5
            if open and not entityBlocked(candidate)
               and (not row or (candidate.distance or 0) < (row.distance or 0)) then row = candidate end
          end
        end
        if not row then
          for _, candidate in ipairs(namedRows) do
            if not entityBlocked(candidate) then row = candidate; break end
          end
        end
        -- 開關：指定全圖時也順手抓“圖鑑未滿”的其它奇波
        if not row and S.mapUnfilled then
          row = pickUnfilled(math.max(radius, 60), 5, allowUnknown)
        end
        -- 開關：指定全圖裡秒殺“非目標 + 非特殊”的其它個體（圖鑑滿的自然也在內）
        if not row and S.killOthers then
          local victim
          for _, candidate in ipairs(scanNear(math.max(radius, 60))) do
            local isNamed = false
            for _, want in ipairs(nameList) do
              if candidate.name and candidate.name:find(want, 1, true) then isNamed = true; break end
            end
            local dexFull = candidate.dex ~= nil and candidate.dex >= 5
            local keepBecauseUnfilled = S.killSkipUnfilled and not dexFull
            local captured = candidate.uuid and S.visited["e" .. tostring(candidate.uuid)]
            local killThis = (not candidate.special) and (not captured)
                             and (not (candidate.boss and S.skipBoss))
                             and (not isNamed)             -- 點名的預設不殺
                             and (not keepBecauseUnfilled) -- 圖鑑沒滿的預設不殺
            if killThis then
              if not victim or (candidate.distance or 0) < (victim.distance or 0) then victim = candidate end
            end
          end
          if victim then
            S.killing = {entity_id = victim.entity_id, name = victim.name, tries = 0, hp0 = victim.hp}
            note(string.format("開始秒殺 %s（HP %s）", tostring(victim.name or ""), tostring(victim.hp or 0)))
            if (victim.distance or 0) > 20 then
              return string.format("goto|%.2f|%.2f|%.2f", victim.x, victim.y, victim.z)
            end
            return string.format("busy|秒殺 %s", tostring(victim.name or ""))
          end
        end
        if not row then row = pickPoint(nameList, origin) end
        if not row then
          -- 還沒有同名點位：退到“任意未訪問點位”，全圖挨個瞬移過去找
          row = pickPoint({}, origin, nil, true)   -- 指定全圖漫遊時只走刷新點/棲息區
        end
        if not row then
          if #(S.points or {}) > 0 and now() >= (S.rescan_at or 0) then
            S.visited = {}
            S.rescan_at = now() + 5
            return string.format("rescan|目標點位已走完（上一輪 %d 個），重新掃描全圖", #(S.points or {}))
          end
          return string.format("idle|全圖點位都走過了（%d 個），重新掃描中", #(S.points or {}))
        end
      elseif mode == "list" then
        if #nameList == 0 then return "idle|名單模式：請先在“附近奇波”裡新增要抓的奇波名稱" end
        local function wanted(candidate)
          if not candidate.name then return false end
          for _, want in ipairs(nameList) do
            if candidate.name:find(want, 1, true) then return true end
          end
          return false
        end
        -- 名單模式：只抓名單裡的奇波，先活體後點位；不秒殺、不巡邏全圖。
        local best, bestDistance
        for _, candidate in ipairs(scanNear(math.max(radius, 120))) do
          local captured = candidate.uuid and S.visited["e" .. tostring(candidate.uuid)]
          if wanted(candidate) and not captured and not entityBlocked(candidate)
             and not (candidate.boss and S.skipBoss) then
            if not bestDistance or (candidate.distance or 0) < bestDistance then
              best, bestDistance = candidate, candidate.distance or 0
            end
          end
        end
        row = best
        if not row then row = pickPoint(nameList, origin) end
        if not row then
          -- 名單裡的目標都處理完了：先去待機點，再按 t0 + 刷新秒數等待
          local wp = S.waitPoint
          if wp and not S.listWaitReached then
            if not S.listWaitPending then
              S.listWaitPending = true
              return string.format("goto|%.2f|%.2f|%.2f", wp.x, wp.y, wp.z)
            end
            return "busy|前往待機點"
          end
          if (S.listT0 or 0) <= 0 then
            return "wait|60|名單模式：沒有匹配到名單內的點位，60 秒後重試"
          end
          local seconds = math.floor((S.listT0 or now()) + (S.respawnSeconds or 600) - now())
          S.visited = {}
          S.listT0 = 0
          S.listWaitReached = false
          S.listWaitPending = false
          if seconds > 0 then
            return string.format("wait|%d|名單模式：本輪完成，原地待機等待刷新", seconds)
          end
          return "rescan|名單模式：本輪完成，立即開始下一輪"
        end
      else
        local nearby, scanError = scanNear(radius)
        if scanError then return "ERR|" .. clean(scanError) end
        if S.scanJob then return "busy|正在掃描附近奇波" end
        if S.killDexFull then
          for _, candidate in ipairs(nearby) do
            local key = candidate.uuid and ("e" .. tostring(candidate.uuid)) or nil
            if candidate.dex ~= nil and candidate.dex >= dexLimit
               and not (key and S.visited[key]) and not candidate.special
               and (candidate.distance or 999) <= 20 then
              S.killing = {entity_id = candidate.entity_id, name = candidate.name, tries = 0}
              S.visited["e" .. tostring(candidate.uuid)] = true
              return string.format("busy|秒殺圖鑑已滿 %s（%d/%d）", tostring(candidate.name or ""), candidate.dex, dexLimit)
            end
          end
        end
        local live = pickSpecial(radius)
        local detail
        if not live then live, scanError, detail = pickNear(radius, dexLimit, allowUnknown, weaken) end
        if scanError then return "ERR|" .. clean(scanError) end
        if not live and detail and now() >= (S.whyNoteAt or 0) then
          S.whyNoteAt = now() + 5
          note("無可抓目標：" .. tostring(detail))
        end
        if not live and mode == "dex" then
          -- 半徑內沒有未滿的：先擴一圈（最多 2 倍半徑）找，避免為了遠處的點位放棄眼前的目標
          live = pickNear(math.min(radius * 2, 120), dexLimit, allowUnknown, weaken)
        end
        row = live
        if not row then
          -- 半徑內沒有可抓的（包括圖鑑已滿），就退到全圖最近的未訪問點位，
          -- 不再因為“25m 內沒有”而停在原地。
          -- One blind sweep after a streak of empty points, then back to the filtered route: a sticky
          -- fallback would turn the whole session into the old map-wide wandering.
          local blind = (S.emptyPoints or 0) >= 3
          if blind then S.emptyPoints = 0 end
          local wanted = blind and nil or unfilledPointNames(dexLimit)
          if wanted then
            if #wanted == 0 then
              phaseReset()
              return string.format("idle|圖鑑未滿的物種沒有剩餘點位（點位 %d 個）", #(S.points or {}))
            end
            row = pickPoint(wanted, origin, radius)
          else
            row = pickPoint({}, origin, radius)
          end
          if not row then
            phaseReset()
            -- 一輪點位已經全部訪問過：清空 visited 並請求重新掃描，形成
            -- “掃描 → 按遠近依次瞬移 → 掃完再掃一次”的迴圈。
            if #(S.points or {}) > 0 and now() >= (S.rescan_at or 0) then
              S.visited = {}
              S.rescan_at = now() + 20
              return string.format("rescan|點位已走完（上一輪 %d 個），重新掃描全圖", #(S.points or {}))
            end
            if mode == "dex" then
              return string.format("idle|全圖圖鑑未滿的目標已走完（點位 %d 個）", #(S.points or {}))
            end
            return string.format("idle|沒有需要捕捉的奇波（%s；點位 %d 個）",
              detail or "無候選", #(S.points or {}))
          end
        end
      end
      S.target = row
      if (row.distance or 0) > ARRIVE_RADIUS then
        if now() < (S.next_tp_at or 0) then
          return string.format("busy|等待瞬移間隔 %.1fs", S.next_tp_at - now())
        end
        S.next_tp_at = now() + (S.tpDelay or 0)
        S.phase = "travel"
        return string.format("goto|%.2f|%.2f|%.2f", row.x, row.y, row.z)
      end
      if not row.uuid then S.visited[pointKey(row)] = true end
      S.phase = "acquire"
    end

    -- 5) 提交星結：活體目標直接校驗；點位目標先按名稱（或最近可用）找實體
    local row = S.target
    if not row then return "idle" end
    if not row.uuid or row.object_id then
      -- 點位來自已載入活體（id<0 = -entityId）時直接定位，避免再依賴一次實體掃描。
      if row.object_id and row.object_id < 0 then
        local direct = em.GetEntity(-row.object_id)
        local live = direct and rowFromHandle(direct, origin, true)
        if live and live.catchable ~= false then
          if S.mode ~= "map" or nameAllowed(live.name) or live.special then
            S.target = live
            S.visited[pointKey(row)] = true
            row = live
          else
            -- 指定全圖：這個點位上的怪不是點名目標，跳過
            S.visited[pointKey(row)] = true
            S.target = nil
            S.phase = "idle"
            return "idle|點位上的奇波不是指定目標，繼續尋找"
          end
        end
      end
      if not row.uuid or row.object_id then
      -- 靜態刷新點是一整片區域，落地後用更大的半徑找實體；活體點位不需要。
      local rows = scanNear(math.max(radius + 40, 120))
      if S.scanJob then return "busy|正在掃描附近奇波" end
      local match
      if #nameList > 0 then
        for _, candidate in ipairs(rows) do
          if candidate.name_known then
            for _, want in ipairs(nameList) do
              if candidate.name:find(want, 1, true) then match = candidate; break end
            end
          end
          if match then break end
        end
      else
        for _, candidate in ipairs(rows) do
          local full = (not S.ignoreDex) and candidate.dex ~= nil and candidate.dex >= dexLimit
          if not full and (candidate.catchable or not candidate.boss) then match = candidate; break end
        end
        if not match then
          for _, candidate in ipairs(rows) do
            local full = (not S.ignoreDex) and candidate.dex ~= nil and candidate.dex >= dexLimit
            if not full and candidate.boss and weaken then match = candidate; break end
          end
        end
      end
      if not match then
        if now() - (S.arrived_at or 0) < 1.5 then return "busy|等待奇波載入" end
        S.visited[pointKey(row)] = true
        S.target = nil
        S.phase = "idle"
        return "idle|點位附近沒有可捕捉的奇波，標記已訪問"
      end
      S.target = match
      S.visited[pointKey(row)] = true
      row = match
      end
    end
    local h = em.GetEntity(row.entity_id)
    local _, d = entityOf(h)
    if not d or tostring(d.UUID) ~= tostring(row.uuid) then
      S.target = nil
      S.phase = "idle"
      return "idle|目標實體已變化，重新搜尋"
    end
    local catchable = tryCatchable(h, me)
    if not catchable and not row.special and S.requireCatchable ~= false then
      S.visited["e" .. tostring(row.uuid)] = true
      S.target = nil
      S.phase = "idle"
      return string.format("idle|客戶端判定不可星結，跳過 %s", tostring(row.name or ""))
    end
    if not catchable and row.boss then
      if weaken then
        S.phase = "weaken"
        S.weakenHits = 0
        S.nextWeaken = 0
        return "busy|BOSS 不可捕捉，開始打殘"
      end
      S.cooldown[row.uuid] = now() + 8
      S.target = nil
      S.phase = "idle"
      return "idle|BOSS 需打殘，已跳過"
    end
    local current = rowFromHandle(h, origin)
    if current then S.target = current end

    if not S.ignoreDex and not S.target.special and S.target.pet_id and S.target.pet_id > 0 then
      local fresh = dexCount(S.target.pet_id, handleOf(S.target))
      if fresh and fresh >= dexLimit then
        S.visited[pointKey(S.target)] = true
        S.target = nil
        S.phase = "idle"
        return string.format("idle|圖鑑已滿（%d/%d），跳過", fresh, dexLimit)
      end
    end
    if now() < (S.capture_after or 0) then
      return string.format("busy|等待捕捉間隔 %.1fs", S.capture_after - now())
    end
    local okBegin, beginErr = beginCapture(S.target, waitSeconds)
    if not okBegin then
      if S.target.uuid then
        S.failCount = S.failCount or {}
        local key = tostring(S.target.uuid)
        local tries = (S.failCount[key] or 0) + 1
        S.failCount[key] = tries
        if tries < 5 then
          S.retry = {
            uuid = key,
            entity_id = S.target.entity_id,
            name = S.target.name or "",
            at = now() + (S.capDelay or 3),
            tries = tries,
          }
        else
          S.cooldown[S.target.uuid] = now() + (S.capDelay or 3)
          S.visited["e" .. key] = true               -- 連續 3 次失敗才放棄
          S.failCount[key] = nil
        end
      end
      S.target = nil
      S.phase = "idle"
      return "ERR|" .. clean(beginErr)
    end
    return "busy|提交星結：" .. tostring(S.target.name or "")
  end)
  if okAll then return ret end
  return "ERR|" .. clean(ret)
end

function S.snapshot()
  local okAll, ret = pcall(function()
    local origin = playerPosition()
    local rows = {}
    local err
    if origin then
      -- 介面列表只在“事件”上刷新：瞬移落地 / 捕捉結束 / 換圖 / 手動刷新 / 首次為空。
      rows = S.uiRows or {}
      if S.uiScanRequested or S.scanJob or (#rows == 0 and S.enabled ~= false) then
        rows, err = scanNear(60)
        S.uiRows = rows
        if not S.scanJob then S.uiScanRequested = false end
      end
    end
    local near = {}
    for i, row in ipairs(rows) do
      if i > 40 then break end
      near[#near + 1] = string.format(
        '{"name":%s,"uuid":%s,"entityId":%d,"petId":%d,"dist":%.1f,"dex":%s,"dexSrc":%s,"boss":%s,"catchable":%s,"hp":%.0f,"totalHp":%.0f,"visited":%s}',
        jsonString(row.name), jsonString(row.uuid), row.entity_id or 0, row.pet_id or 0, row.distance or 0,
        row.dex ~= nil and tostring(row.dex) or "null",
        jsonString(row.dex_source or ""),
        row.boss and "true" or "false",
        row.catchable and "true" or "false",
        row.hp or 0, row.total_hp or 0, (row.uuid and (S.visited["e" .. tostring(row.uuid)] or (S.tpDone or {})["e" .. tostring(row.uuid)] or (S.nearMark or {})["e" .. tostring(row.uuid)])) and "true" or "false")
    end
    local pointRows = {}
    if origin then
      local sorted = {}
      for _, point in ipairs(S.points or {}) do sorted[#sorted + 1] = point end
      table.sort(sorted, function(a, b) return distance(origin, a) < distance(origin, b) end)
      for index, point in ipairs(sorted) do
        if index > 30 then break end
        pointRows[#pointRows + 1] = string.format(
          '{"name":%s,"dist":%.1f,"visited":%s,"id":%d}',
          jsonString(point.name or ""), distance(origin, point),
          S.visited[pointKey(point)] and "true" or "false",
          tonumber(point.object_id) or 0)
      end
    end
    local ballRows = {}
    for i, row in ipairs(ballInventory()) do
      if i > 10 then break end
      ballRows[#ballRows + 1] = string.format('{"id":%d,"count":%d,"name":%s}', row.id, row.count, jsonString(row.name or ""))
    end
    local targetJson = "null"
    if S.target then
      local kind = (S.target.uuid and not S.target.object_id) and "creature" or "point"
      targetJson = string.format('{"name":%s,"kind":%s,"dex":%s,"dexSrc":%s}',
        jsonString(S.target.name or ""), jsonString(kind),
        S.target.dex ~= nil and tostring(S.target.dex) or "null",
        jsonString(S.target.dex_source or ""))
    end
    local history = {}
    for i, item in ipairs(S.history or {}) do
      if i > 50 then break end
      if type(item) == "table" then
        history[#history + 1] = string.format(
          '{"t":%s,"name":%s,"before":%d,"after":%d,"ok":%s,"ball":%d,"ballName":%s,"special":%s}',
          jsonString(item.t or ""), jsonString(item.name or ""),
          tonumber(item.before) or 0, tonumber(item.after) or 0,
          item.ok and "true" or "false", tonumber(item.ball) or 0,
          jsonString(item.ballName or ""), jsonString(item.special or ""))
      else
        history[#history + 1] = jsonString(tostring(item))
      end
    end
    local wanted = {}
    for _, name in ipairs(S.wanted or {}) do wanted[#wanted + 1] = jsonString(name) end
    local logs = {}
    for _, line in ipairs(S.log or {}) do logs[#logs + 1] = jsonString(line) end
    local cap = captureState()
    -- 未在捕捉時也去讀一次當前星結卡，介面才能確認“卡選沒選”。
    local ball, ballSource = pickBall()
    local ballCount = 0
    if ball > 0 then
      local bag = world().BagMgr
      if bag then pcall(function() ballCount = tonumber(bag:getItemNumByItemId(ball)) or 0 end) end
    end
    return string.format(
      '{"ready":true,"phase":%s,"mode":%s,"ball":%d,"ballCount":%d,"ballSource":%s,"balls":[%s],"target":%s,"history":[%s],"stats":{"attempt":%d,"ok":%d,"fail":%d,"last":%s},"special":%s,"probe":%s,"capStage":%s,"capError":%s,"scanError":%s,"targets":[%s],"near":[%s],"killCount":%d,"tpCount":%d,"tpLog":[%s],"pointList":[%s],"log":[%s]}',
      jsonString(S.phase or "idle"), jsonString(S.mode or "near"),
      ball, ballCount, jsonString(ballSource or ""),
      table.concat(ballRows, ","), targetJson, table.concat(history, ","),
      tonumber(S.stats and S.stats.attempt) or 0, tonumber(S.stats and S.stats.ok) or 0,
      tonumber(S.stats and S.stats.fail) or 0, jsonString((S.stats and S.stats.last) or ""),
      jsonString((function()
        local parts = {}
        for kind, count in pairs(S.specialStats or {}) do parts[#parts + 1] = string.format("%s %d", kind, count) end
        table.sort(parts)
        return table.concat(parts, " · ")
      end)()),
      jsonString(S.probeText or ""),
      jsonString(cap.stage or "idle"), jsonString(cap.error or ""),
      jsonString(err or ""),
      table.concat(wanted, ","), table.concat(near, ","),
      tonumber(S.killCount) or 0,
      tonumber(S.tpCount) or 0, (function()
        local out = {}
        for i, line in ipairs(S.tpLog or {}) do
          if i > 20 then break end
          out[#out + 1] = jsonString(line)
        end
        return table.concat(out, ",")
      end)(),
      table.concat(pointRows, ","), table.concat(logs, ","))
  end)
  if okAll then return ret end
  return '{"ready":false,"error":' .. jsonString(tostring(ret)) .. '}'
end

-- 一鍵探測：把圖鑑/背包相關物件是否存在寫進日誌，便於排查“圖鑑未知”
function S.probe()
  local okAll, ret = pcall(function()
    local out = {}
    local function add(key, value) out[#out + 1] = key .. "=" .. tostring(value) end

    -- 1) 關鍵全域性是否存在（rawget / 懶載入）
    for _, name in ipairs({"L_CatalogStore", "L_PetStore", "L_GameTpl", "L_Config", "L_WordsTpl", "L_DataUtil", "L_StoreManager", "L_Net", "L_BagStore"}) do
      local raw = G(name) and "y" or "n"
      local lazy = raw == "y" and "y" or (GG(name) and "y" or "n")
      add(name, raw .. "/" .. lazy)
    end

    -- 2) 最近一隻奇波：把所有可能存次數的容器都 dump 出來
    local rows = scanNear(80)
    local row = rows and rows[1]
    if row then
      add("nearest", string.format("%s petId=%s dex=%s src=%s", tostring(row.name), tostring(row.pet_id), tostring(row.dex), tostring(row.dex_source)))
      local petId = tonumber(row.pet_id) or 0
      local store = GG("L_CatalogStore")
      local data
      if store then pcall(function() data = store.data end) end
      if data == nil and store then pcall(function() data = store:getData() end) end
      if data and petId > 0 then
        for _, field in ipairs({"petCatalog", "petAttr", "petCatalogMap", "waitGetRewardInfo", "cachedPetCatalogNew", "petElementAttr"}) do
          local box
          pcall(function() box = data[field] end)
          if box then
            local value
            pcall(function() value = box[petId] end)
            if value == nil then pcall(function() value = box[tostring(petId)] end) end
            add("cat." .. field, value ~= nil and dumpFields(value, 16) or "nil")
          end
        end
      end
      local petStore = GG("L_PetStore")
      if petStore and petStore.getPetCatalogInfo and petId > 0 then
        local info
        pcall(function() info = petStore:getPetCatalogInfo(petId) end)
        add("store.getPetCatalogInfo", dumpFields(info, 16))
      end
    else
      add("nearest", "none")
    end

    -- 3) 捕捉管理器：把所有和 Rate/Catch/Probab 有關的方法與欄位列出來
    local mgr = catchManager()
    if mgr then
      local methods = {}
      pcall(function()
        local list = mgr:GetType():GetMethods(60)
        for i = 0, list.Length - 1 do
          local name = tostring(list[i].Name)
          if name:find("Rate") or name:find("Catch") or name:find("Probab") then
            methods[#methods + 1] = name .. "/" .. tostring(list[i]:GetParameters().Length)
          end
        end
      end)
      add("mgr.methods", table.concat(methods, ","))
      local fields = {}
      pcall(function()
        local list = mgr:GetType():GetFields(60)
        for i = 0, list.Length - 1 do
          local name = tostring(list[i].Name)
          if name:find("Rate") or name:find("Catch") or name:find("Ball") then fields[#fields + 1] = name end
        end
      end)
      add("mgr.fields", table.concat(fields, ","))
    end

    -- 4) 模板：卡名（L_GameTpl 的方法掛在元表上，pairs 看不到）
    local game = GG("L_GameTpl")
    if game then
      local mt = getmetatable(game)
      if mt then
        local names = {}
        local index = (type(mt) == "table" and mt.__index) or mt
        pcall(function() for key in pairs(index) do if type(key) == "string" and #names < 24 then names[#names + 1] = key end end end)
        table.sort(names)
        add("tpl.meta", table.concat(names, ","))
      end
      for _, cardId in ipairs({}) do
        local attempts = {}
        pcall(function()
          if game.getItemTpl then
            local tpl = game:getItemTpl()
            if tpl and tpl.getTplById then
              local tplRow = tpl:getTplById(cardId)
              attempts[#attempts + 1] = "getTplById=" .. dumpFields(tplRow, 6)
              if tplRow and tpl.getName then attempts[#attempts + 1] = "name=" .. tostring(tpl:getName(tplRow)) end
            end
          end
        end)
        pcall(function() if game.getItemTplById then attempts[#attempts + 1] = "getItemTplById=" .. dumpFields(game:getItemTplById(cardId), 6) end end)
        pcall(function() if game.getItemName then attempts[#attempts + 1] = "getItemName=" .. tostring(game:getItemName(cardId)) end end)
        add("item" .. tostring(cardId), table.concat(attempts, " ; "))
      end
    end

    local login = {}
    pcall(function()
      for key in pairs(_G) do
        if type(key) == "string" and (key:find("Login") or key:find("Enter") or key:find("Start") or key:find("Loading")) and #login < 16 then
          login[#login + 1] = key
        end
      end
    end)
    table.sort(login)
    add("loginGlobals", table.concat(login, ","))
    local registry = GG("L_ManagerRegistry")
    if registry then
      local keys = {}
      pcall(function() for key in pairs(registry) do if #keys < 20 then keys[#keys + 1] = tostring(key) end end end)
      add("registry", table.concat(keys, ","))
    end

    for _, name in ipairs({"L_WordsTpl", "L_Config", "L_DataUtil", "L_Lang"}) do
      local obj = GG(name)
      if obj then
        local keys = {}
        pcall(function() for key in pairs(obj) do if #keys < 12 then keys[#keys + 1] = tostring(key) end end end)
        local mt = getmetatable(obj)
        if mt then
          local index = (type(mt) == "table" and mt.__index) or mt
          pcall(function() for key in pairs(index) do if #keys < 24 then keys[#keys + 1] = tostring(key) end end end)
        end
        add(name .. ".keys", table.concat(keys, ","))
      end
      local tries = {}
      local words = GG("L_WordsTpl")
      if words then
        for _, method in ipairs({"getWord", "GetWord", "getText", "GetText", "getName", "GetName"}) do
          local fn
          pcall(function() fn = words[method] end)
          if type(fn) == "function" then
            for _, key in ipairs({tostring(1000001), "item_1000001", "1000001_name"}) do
              local ok, value = pcall(function() return fn(words, key) end)
              if ok and value ~= nil then tries[#tries + 1] = method .. "(" .. key .. ")=" .. tostring(value) end
            end
          end
        end
      end
      if #tries > 0 then add(name .. ".try", table.concat(tries, " ; ")) end
    end

    do
      local pm = playerManager()
      add("PlayerManager", pm and "y" or "n")
      if pm then
        local hand, prob
        pcall(function() hand = pm.m_PetHandBookInfoDic end)
        pcall(function() prob = pm.m_serverCatchProbabilityDict end)
        local function sizeOf(dict)
          if not dict then return "nil" end
          local count = -1
          pcall(function() count = dict.Count or dict.count or -1 end)
          return tostring(count)
        end
        add("handbookDict", sizeOf(hand))
        add("probabilityDict", sizeOf(prob))
      end
    end

    do
      local toasts = {}
      pcall(function()
        for key in pairs(_G) do
          if type(key) == "string" and (key:find("Msg") or key:find("Tip") or key:find("Toast") or key:find("Fly")) and #toasts < 20 then
            toasts[#toasts + 1] = key
          end
        end
      end)
      table.sort(toasts)
      add("toastGlobals", table.concat(toasts, ","))
      add("toastWrapped", tostring(S.toastWrapped or 0))
    end

    local text = table.concat(out, " § ")
    S.probeText = text
    note(string.format("探測完成：%d 段（已寫入“複製診斷資訊”）", #out))
    return "ok|" .. string.format("探測完成：%d 段，點“複製診斷資訊”取全文", #out)
  end)
  if okAll then return ret end
  return "ERR|" .. clean(ret)
end

-- 登入頁自動進入：逐個嘗試常見入口（找不到就返回 had=none，便於探測）
function S.tryEnter()
  local tried = {}
  local function attempt(label, fn)
    local ok, err = pcall(fn)
    tried[#tried + 1] = label .. "=" .. (ok and "ok" or clean(err))
    return ok
  end
  for _, name in ipairs({"L_LoginMgr", "L_LoginManager", "L_LoginStore", "L_PlayerManager", "L_LoadingMediator"}) do
    local obj = GG(name)
    if obj then
      for _, method in ipairs({"EnterGame", "enterGame", "StartGame", "startGame", "EnterWorld", "enterWorld", "OnClickEnter", "Login", "login", "Enter"}) do
        local fn
        pcall(function() fn = obj[method] end)
        if type(fn) == "function" then
          if attempt(name .. "." .. method, function() return fn(obj) end) then
            return "ok|" .. table.concat(tried, ",")
          end
        end
      end
    end
  end
  local cs = CS and CS.Lens and CS.Lens.Gameplay
  if cs then
    for _, path in ipairs({"Login", "Modules.Login", "Modules.Azur"}) do
      pcall(function()
        local mod = cs
        for part in tostring(path):gmatch("[^%.]+") do mod = mod and mod[part] end
        if mod then
          for _, method in ipairs({"EnterGame", "StartGame", "Login"}) do
            local fn = mod[method]
            if type(fn) == "function" then attempt("CS." .. path .. "." .. method, function() return fn() end) end
          end
        end
      end)
    end
  end
  return "ERR|" .. (#tried > 0 and table.concat(tried, ",") or "未找到登入入口")
end

-- 遮蔽捕捉失敗時的提示彈窗（例如“戰鬥單位不存在”）
local TOAST_NAMES = {"L_FlyMsg", "L_FlyMsgMgr", "L_MessageMgr", "L_TipMgr", "L_TipsMgr",
                     "L_ToastMgr", "L_FlyWordMgr", "L_UIManager", "L_MsgBoxMgr", "L_NoticeMgr",
                     "L_MessageBoxMgr", "L_AlertMgr"}
local TOAST_METHODS = {"show", "Show", "showMsg", "ShowMsg", "tip", "Tip", "showTip", "ShowTip",
                       "addMsg", "AddMsg", "fly", "Fly", "showFlyMsg", "ShowFlyMsg",
                       "showMessage", "ShowMessage", "alert", "Alert", "popup", "Popup"}
local BLOCK_WORDS = {
  "戰鬥單位不存在", "單位不存在", "目標不存在",
  "不可星結", "無法星結", "不可捕捉", "星結失敗",
  "不存在物品型別", "物品型別不存在", "物品不存在", "道具不足", "條件不足",
}

function installToastFilter()
  if S.toastFiltered then return end
  local wrapped = 0
  for _, name in ipairs(TOAST_NAMES) do
    local obj = GGC(name)
    if obj then
      for _, method in ipairs(TOAST_METHODS) do
        local fn
        pcall(function() fn = obj[method] end)
        if type(fn) == "function" then
          local ok = pcall(function()
            obj[method] = function(self, text, ...)
              if S.muteAllToasts then return end          -- 全遮蔽：任何提示都不彈
              local message = tostring(text or "")
              for _, word in ipairs(BLOCK_WORDS) do
                if message:find(word, 1, true) then return end
              end
              return fn(self, text, ...)
            end
          end)
          if ok then wrapped = wrapped + 1 end
        end
      end
    end
  end
  -- C# 靜態類：Lens.Gameplay.UI.Page.FlyMsgManager（ShowFlyMsg / ShowCommonTip 等）
  local csTargets = {
    {"Lens.Gameplay.UI.Page.FlyMsgManager", {"ShowFlyMsg", "ShowCommonTip", "ShowCommonTips", "OpenCommonTip", "ShowCommonTipFLua"}},
    {"Lens.Gameplay.UI.FlyMsgManager", {"ShowFlyMsg", "ShowCommonTip", "ShowCommonTips", "OpenCommonTip"}},
  }
  for _, target in ipairs(csTargets) do
    local cls
    pcall(function()
      cls = CS
      for part in tostring(target[1]):gmatch("[^%.]+") do cls = cls and cls[part] end
    end)
    if cls then
      for _, method in ipairs(target[2]) do
        local ok = pcall(function()
          cls[method] = function(...) return nil end
        end)
        if ok then wrapped = wrapped + 1 end
      end
    end
  end
  S.toastFiltered = wrapped > 0
  S.toastWrapped = wrapped
  return wrapped
end

-- nil 保留上一份輸入，空字串清空。未變化的文字不再解析分配。
function S.setInputs(targets, points, ballList)
  if targets ~= nil and (targets ~= S.targetsText or not S.wanted) then
    S.targetsText, S.wanted = targets, {}
    for item in tostring(targets):gmatch("[^\n]+") do
      local name = item:gsub("^%s+", ""):gsub("%s+$", "")
      if #name > 0 then S.wanted[#S.wanted + 1] = name end
    end
  end
  if points ~= nil and (points ~= S.pointsText or not S.points) then
    S.pointsText, S.points = points, parsePoints(points)
  end
  if ballList ~= nil and (ballList ~= S.ballListText or not S.allowBalls) then
    S.ballCache, S.cardProbe = nil, nil
    S.ballListText, S.allowBalls = ballList, {}
    local anyAllowed = false
    for token in tostring(ballList):gmatch("[^,%s]+") do
      local id = tonumber(token)
      if id and id > 0 then S.allowBalls[id] = true; anyAllowed = true end
    end
    S.allowAllBalls = not anyAllowed
  end
  return "ok"
end

-- 未在捕捉時也允許 C++ 推送上下文（卡兜底 / 手動卡 / 世界 ID / 允許列表）
-- 介面“刷新附近奇波”按鈕：清快取，下次快照重掃
function S.refreshUi()
  S.uiRows = nil
  S.scanJob = nil
  S.scanCache = {}
  S.snapCache = {}
  S.uiScanRequested = true
  return "ok"
end

function S.setContext(ballFallback, ballOverride, world, ballList, enabled)
  S.enabled = flag(enabled)
  S.ballFallback = tonumber(ballFallback) or 0
  local nextBallOverride = tonumber(ballOverride) or 0
  if nextBallOverride ~= S.ballOverride then S.ballCache, S.cardProbe = nil, nil end
  S.ballOverride = nextBallOverride
  local worldNow = tonumber(world) or 0
  if worldNow > 0 and S.world ~= worldNow then
    S.visited, S.flagsCache, S.dexCache, S.scanCache, S.snapCache = {}, {}, {}, {}, {}
    S.scanJob, S.target, S.phase, S.arrived_at = nil, nil, "idle", nil
    S.world = worldNow
  end
  S.setInputs(nil, nil, ballList)
  return "ok"
end


-- 放生介面診斷 v7：快速選擇/確認頁的綁定、回撥、選項結構（只讀）
function S.probeUI()
  local lines = {}
  local function add(text) lines[#lines + 1] = tostring(text) end
  add("Kibo UI probe: " .. tostring(now()))
  local ui = GG("L_UI")
  add("L_UI=" .. (ui and "yes" or "no"))
  local function dumpMethods(label, page)
    if type(page) ~= "table" then return end
    local methods = page.methods
    if type(methods) ~= "table" then add(label .. " no methods"); return end
    local fns = {}
    for key, fn in pairs(methods) do if type(fn) == "function" then fns[#fns + 1] = tostring(key) end end
    table.sort(fns)
    add(label .. " methods: " .. table.concat(fns, ","))
    local mods = page.modules
    if type(mods) == "table" then
      for key, mod in pairs(mods) do
        local mf = {}
        if type(mod) == "table" then
          for name, fn in pairs(mod) do if type(fn) == "function" then mf[#mf + 1] = tostring(name) end end
        end
        table.sort(mf)
        if #mf > 0 then add(label .. " module " .. tostring(key) .. ": " .. table.concat(mf, ",")) end
      end
    end
  end
  if ui then
    local ok, pages = pcall(function() return ui:getAllPages() end)
    add("getAllPages=" .. tostring(ok) .. " type=" .. type(pages))
    if ok and type(pages) == "table" then
      for key, page in pairs(pages) do
        local name = type(key) == "string" and key or (type(page) == "table" and page.name) or nil
        add("PAGE " .. tostring(name))
        dumpMethods("  " .. tostring(name), page)
      end
    end
    local candidates = {"pageProduct","pageProductMain","pageCraft","pageCraftMain","pageMake","pageManufacture",
      "pageWorkbench","pageProductPet","pagePetProduct","pagePetBox","pagePetReleaseQuickSelect","pagePetReleaseConfirm",
      "pagePet","pagePetHouse","pagePetCraft","pageCraftPet"}
    for _, name in ipairs(candidates) do
      local open = false
      if ui.checkPageOpen then pcall(function() open = ui:checkPageOpen(name) == true end) end
      if open then
        add("OPEN " .. name)
        local page = nil
        pcall(function() page = ui:getPage(name) end)
        dumpMethods("  " .. name, page)
      end
    end
  end
  local okLoaded, loaded = pcall(function() return package.loaded end)
  if okLoaded and type(loaded) == "table" then
    for name, mod in pairs(loaded) do
      if type(name) == "string" then
        local lower = name:lower()
        if lower:find("product") or lower:find("craft") or lower:find("make") then
          add("MODULE " .. name)
          if type(mod) == "table" then
            local fns = {}
            for key, fn in pairs(mod) do if type(fn) == "function" then fns[#fns + 1] = tostring(key) end end
            table.sort(fns)
            add("  funcs: " .. table.concat(fns, ","))
          end
        end
      end
    end
  end
  local function signature(label, fn)
    if type(fn) ~= "function" then add(label .. " not function"); return end
    local ok, info = pcall(debug.getinfo, fn, "uS")
    if ok and info then add(label .. " params=" .. tostring(info.nparams) .. " ups=" .. tostring(info.nups)) end
  end
  local function dumpClassFields(label, cls)
    if type(cls) ~= "table" then add(label .. " type=" .. type(cls)); return end
    local fields = {}
    for key, value in pairs(cls) do
      if type(value) ~= "function" then fields[#fields + 1] = tostring(key) .. ":" .. type(value) end
    end
    table.sort(fields)
    add(label .. " fields: " .. table.concat(fields, ","))
    for _, getter in ipairs({"getInstance","instance","_instance","inst","singleton"}) do
      local value = cls[getter]
      if type(value) == "function" then
        local ok, inst = pcall(function() return value(cls) end)
        add(label .. ":" .. getter .. "() ok=" .. tostring(ok) .. " type=" .. type(inst))
        if ok and type(inst) == "table" then
          local fns = {}
          for key, fn in pairs(inst) do if type(fn) == "function" then fns[#fns + 1] = tostring(key) end end
          table.sort(fns)
          add(label .. " instance funcs: " .. table.concat(fns, ","))
        end
      elseif value ~= nil then
        add(label .. "." .. getter .. " type=" .. type(value))
      end
    end
  end
  local pm = nil
  pcall(function() pm = require("ui.manager.product.productManager") end)
  if not pm then pcall(function() pm = GG("ui.manager.product.productManager") end) end
  add("productManager=" .. type(pm))
  dumpClassFields("pm", pm)
  local store = nil
  pcall(function() store = require("ui.store.product.productStore") end)
  if not store then pcall(function() store = GG("ui.store.product.productStore") end) end
  add("productStore=" .. type(store))
  dumpClassFields("store", store)
  if type(store) == "table" then
    for _, name in ipairs({"req_CSProtoSimpleProductStart","req_CSProtoProductStartImmediately","getHadProductRecordNumById","getFastProductMap"}) do
      local fn = store[name]
      if type(fn) == "function" then
        local ok, info = pcall(debug.getinfo, fn, "uS")
        if ok and info then add("store." .. name .. " params=" .. tostring(info.nparams)) end
      end
    end
  end
  if type(pm) == "table" then
    for _, name in ipairs({"req_CSProtoSimpleProductStart","req_CSProtoProductStartImmediately","getMaxCanProductNum",
        "getQuickProductDataList","getProductDataListForPageProduct","getProductState","isMaterialEnough",
        "getCanDoMaxNum","req_CSProtoSimpleProductCancel"}) do signature("pm." .. name, pm[name]) end
    local ok, list = pcall(function() return pm:getQuickProductDataList() end)
    add("quickList ok=" .. tostring(ok) .. " type=" .. type(list))
    if ok and type(list) == "table" then
      local count, first = 0, nil
      for _, entry in pairs(list) do count = count + 1; if not first then first = entry end end
      add("quickList count=" .. count)
      if type(first) == "table" then
        local keys = {}
        for key in pairs(first) do keys[#keys + 1] = tostring(key) end
        table.sort(keys)
        add("quick sample keys: " .. table.concat(keys, ","))
      end
    end
  end
  local tpl = nil
  pcall(function() tpl = require("ui.configTpl.productsTpl") end)
  if not tpl then pcall(function() tpl = GG("ui.configTpl.productsTpl") end) end
  add("productsTpl=" .. type(tpl))
  if type(tpl) == "table" then
    local ok, list = pcall(function() return tpl:getList() end)
    add("productList ok=" .. tostring(ok) .. " type=" .. type(list) .. " err=" .. tostring(ok and "" or list))
    if ok and type(list) == "table" then
      local count, samples = 0, {}
      for _, row in pairs(list) do
        count = count + 1
        if #samples < 5 and type(row) == "table" then
          local name = ""
          pcall(function() name = tpl:getName(tpl:getId(row)) or "" end)
          samples[#samples + 1] = tostring(tpl:getId(row)) .. ":" .. tostring(name)
        end
      end
      add("productList count=" .. count .. " samples=" .. table.concat(samples, ";"))
    end
  end
  local function looksLikeStore(value)
    if type(value) ~= "table" then return false end
    local a = value["req_CSProtoSimpleProductStart"]
    local b = value["getQuickProductDataList"]
    local c = value["req_CSProtoProductStartImmediately"]
    return type(a) == "function" or type(b) == "function" or type(c) == "function"
  end
  local function dumpStore(label, value)
    local fns = {}
    for key, fn in pairs(value) do
      if type(fn) == "function" then fns[#fns + 1] = tostring(key) end
    end
    table.sort(fns)
    add(label .. " funcs: " .. table.concat(fns, ","))
    local fields = {}
    for key, field in pairs(value) do
      if type(field) ~= "function" then fields[#fields + 1] = tostring(key) .. ":" .. type(field) end
    end
    table.sort(fields)
    add(label .. " fields: " .. table.concat(fields, ","))
  end
  for _, name in ipairs({"L_ProductStore","L_ProductManager","L_Product","L_ProductAction","L_HomeProductStore","L_ProductState"}) do
    local value = GG(name)
    add("GG " .. name .. "=" .. type(value))
    if looksLikeStore(value) then dumpStore("  " .. name, value) end
  end
  local found = 0
  for key, value in pairs(_G) do
    if found < 8 and looksLikeStore(value) then
      found = found + 1
      add("GLOBAL STORE " .. tostring(key))
      dumpStore("  " .. tostring(key), value)
    end
  end
  local okLoaded2, loaded2 = pcall(function() return package.loaded end)
  if okLoaded2 and type(loaded2) == "table" then
    for key, value in pairs(loaded2) do
      if found < 16 and looksLikeStore(value) then
        found = found + 1
        add("LOADED STORE " .. tostring(key))
        dumpStore("  " .. tostring(key), value)
      end
    end
  end
  add("done")
  return table.concat(lines, "\n")
end

function S.probeRelease()
  local lines = {}
  local function add(text) lines[#lines + 1] = tostring(text) end
  add("Kibo release UI probe v7")
  add("clock=" .. tostring(now()))
  local function signature(label, fn)
    if type(fn) ~= "function" then add(label .. " not function"); return end
    local ok, info = pcall(debug.getinfo, fn, "uS")
    if not ok or type(info) ~= "table" then add(label .. " info err"); return end
    local ups = {}
    for i = 1, 10 do
      local name = debug.getupvalue(fn, i)
      if not name then break end
      ups[#ups + 1] = tostring(name)
    end
    add(label .. " params=" .. tostring(info.nparams) .. " ups=" .. table.concat(ups, ","))
  end
  local function dumpTable(label, obj, depth, numeric)
    if type(obj) ~= "table" then add(label .. " type=" .. type(obj)); return end
    local fields, items = {}, {}
    for key, value in pairs(obj) do
      if type(key) == "number" then
        items[#items + 1] = tostring(key) .. ":" .. type(value)
      elseif type(key) == "string" then
        if type(value) == "function" then
          fields[#fields + 1] = key .. ":fn"
        elseif type(value) == "table" then
          fields[#fields + 1] = key .. ":table"
        else
          fields[#fields + 1] = key .. "=" .. tostring(value)
        end
      end
    end
    table.sort(fields); table.sort(items)
    add(label .. " fields: " .. table.concat(fields, ","))
    if #items > 0 then add(label .. " numeric(" .. #items .. "): " .. table.concat(items, ",")) end
    if depth > 0 then
      for key, value in pairs(obj) do
        if type(key) == "string" and type(value) == "table" and key ~= "class" and key ~= "cls" and key ~= "parent" and key ~= "modules" and key ~= "bindComponentsCache" and key ~= "uiBinding" and key ~= "csharpPage" and key ~= "config" then
          dumpTable(label .. "." .. key, value, depth - 1, false)
        end
      end
    end
  end
  local ui = GG("L_UI")
  local function pageOf(name)
    local page = nil
    if ui and ui.getPage then pcall(function() page = ui:getPage(name) end) end
    return page
  end
  local quick = nil
  if ui and ui.checkPageOpen and ui:checkPageOpen("pagePetReleaseQuickSelect") then quick = pageOf("pagePetReleaseQuickSelect") end
  if quick then
    add("QUICK SELECT")
    local options = quick.options
    if type(options) == "table" then
      dumpTable("quick.options", options, 1, false)
      if type(options.callback) == "function" then signature("quick.options.callback", options.callback) end
    end
    if type(quick.bind) == "table" then dumpTable("quick.bind", quick.bind, 1, false) end
    local methods = quick.methods
    if type(methods) == "table" then
      for key, fn in pairs(methods) do signature("quick.methods." .. tostring(key), fn) end
    end
    local mods = quick.modules
    if type(mods) == "table" then
      for key, mod in pairs(mods) do dumpTable("quick.modules." .. tostring(key), mod, 2, true) end
    end
  end
  local confirm = nil
  if ui and ui.checkPageOpen and ui:checkPageOpen("pagePetReleaseConfirm") then confirm = pageOf("pagePetReleaseConfirm") end
  if confirm then
    add("CONFIRM")
    local options = confirm.options
    if type(options) == "table" then
      dumpTable("confirm.options", options, 1, false)
      if type(options.pets) == "table" then
        local count, first = 0, nil
        for _, pet in pairs(options.pets) do count = count + 1; if not first then first = pet end end
        add("confirm.options.pets count=" .. count)
        if type(first) == "table" then dumpTable("confirm.pet sample", first, 1, false) end
      end
    end
    if type(confirm.bind) == "table" then dumpTable("confirm.bind", confirm.bind, 1, false) end
    local methods = confirm.methods
    if type(methods) == "table" then
      for key, fn in pairs(methods) do signature("confirm.methods." .. tostring(key), fn) end
    end
    local mods = confirm.modules
    if type(mods) == "table" then
      for key, mod in pairs(mods) do
        dumpTable("confirm.modules." .. tostring(key), mod, 1, true)
        if type(mod) == "table" and type(mod.methods) == "table" then
          for name, fn in pairs(mod.methods) do signature("confirm.modules." .. tostring(key) .. ".methods." .. tostring(name), fn) end
        end
      end
    end
    if type(confirm.rewards) == "table" then dumpTable("confirm.rewards", confirm.rewards, 0, false) end
  end
  local managerClass = nil
  pcall(function() managerClass = require("ui.manager.pet.petReleaseManager") end)
  if managerClass then
    dumpTable("managerClass", managerClass, 0, false)
    if type(managerClass.instance) == "table" then
      dumpTable("managerClass.instance", managerClass.instance, 1, false)
    end
  end
  local found = 0
  pcall(function()
    for key, value in pairs(_G) do
      if found < 10 and type(key) == "string" and type(value) == "table" then
        local hasManager = false
        pcall(function() hasManager = type(value.selectGuids) == "table" and type(value.setPetSelectedRelease) == "function" end)
        if hasManager then
          add("GLOBAL LIVE MANAGER " .. key)
          dumpTable("  " .. key, value, 1, false)
          found = found + 1
        end
      end
    end
  end)
  if found == 0 then add("no global live manager") end
  add("done")
  return table.concat(lines, "\n")
end

function S.openPetBox()
  local ui = GG("L_UI")
  if not ui then return "no-ui" end
  local ok, err = pcall(function() return ui:open("pagePetBox") end)
  if ok then return "ok" end
  local ok2, err2 = pcall(function() return ui:createPage("pagePetBox") end)
  if ok2 then return "created" end
  return "fail:" .. tostring(err) .. "/" .. tostring(err2)
end

function S.onEnabled()
  S.enableCheck = true
  return "ok"
end

function S.taskFinished()
  S.releasePending = false
  S.cycleDelayUntil = now() + 2.5
  return "ok"
end

function S.releaseFinished()
  S.releasePending = false
  S.releaseCooldownUntil = now() + 600
  return "ok"
end

function S.setTargets(text)
  local list = {}
  for item in tostring(text or ""):gmatch("[^\n]+") do
    item = item:gsub("^%s+", ""):gsub("%s+$", "")
    if #item > 0 then list[#list + 1] = item end
  end
  S.wanted = list
  return "ok"
end

function S.setResumeTimer(value)
  S.resumeTimer = (value == nil) or flag(value)
  return "ok"
end

function S.stop()
  -- resumeTimer=true：保留本輪計時和進度，重開後繼續倒計時；
  -- resumeTimer=false：清空計時和進度，重開後從第一點開始新一輪。
  if not S.resumeTimer then
    S.spotRound = nil
    S.listT0 = 0
    S.listWaitReached = false
    S.listWaitPending = false
    S.verify = nil
    S.visited = {}
    S.tpDone = {}
    S.nearMark = {}
    S.retry = nil
    S.phase = "idle"
    S.target = nil
    S.emptyPoints = 0
  end
  local cap = captureState()
  cap.stage = "idle"
  cap.error = nil
  phaseReset()
  S.scanJob = nil
  S.killing, S.retry = nil, nil
  S.ballCache = nil
  S.cooldown = {}
  return "ok"
end

-- 名單模式：待機結束後由 C++ 呼叫，清掉本輪進度重新開始
function S.resumeSweep()
  S.spotRound = nil
  S.visited = {}
  S.tpDone = {}
  S.nearMark = {}
  S.retry = nil
  S.verify = nil
  S.target = nil
  S.phase = "idle"
  S.listT0 = 0
  S.listWaitReached = false
  S.listWaitPending = false
  S.emptyPoints = 0
  note("刷新等待結束，開始下一輪名單捕捉")
  return "ok"
end
function S.reset()
  S.scanJob, S.scanCache, S.snapCache = nil, {}, {}
  S.killing, S.retry = nil, nil
  S.ballCache, S.cardProbe = nil, nil
  phaseReset()
  S.visited = {}
  S.history = {}
  S.log = {}
  S.cooldown = {}
  S.cap = {stage = "idle"}
  return "ok"
end

return "ok"
