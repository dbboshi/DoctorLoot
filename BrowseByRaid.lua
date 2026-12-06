--------------------------------------------------------------
-- DoctorLoot  BrowseByRaid.lua  –  团队副本页签
--   左侧：部位筛选 → 团队副本 / 首领 两级目录（同一页展开）
--   右侧：所选团队副本（或单个首领）的装备
--
--   数据来源同样是副本手册，难度用"史诗团队副本"，
--   不套用大秘境"神话 6/6"口径（见 Data.lua 的 BuildEntryFor）。
--   野外 / 世界首领（例如"至暗之夜"这样的世界首领分组）不算团队副本，
--   扫描时会被剔除。
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local raidFrame, scrollFrame

local RAID_MYTHIC_DIFFICULTY = (Enum and Enum.Difficulty and Enum.Difficulty.Mythic) or 16
local MAX_ENCOUNTERS = 40
local MAX_LOOT_PER_ENCOUNTER = 200
local SIDEBAR_WIDTH = 196

local selectedRaid   -- journalID；nil = 全部团队副本
local selectedBoss   -- 首领名字；nil = 该副本全部首领

addon.raidInstances = {}   -- { { journalID, name, bossCount }, ... }
addon.raidLoot = {}
addon.raidByInstance = {}  -- [journalID] = { entry, ... }
addon.raidByBoss = {}      -- [journalID] = { [bossName] = { entry, ... } }
addon.raidBosses = {}      -- [journalID] = { bossName, ... }（手册顺序）
addon.raidBossOrder = {}   -- [journalID] = { [bossName] = 序号 }（手册顺序，排序用）
addon.raidExcluded = {}    -- 被剔除的副本（野外首领 / 没有史诗掉落），调试用

-- 首领顺序：**只能用手册里的枚举序号**，不能按 encounterID 排。
--   journalEncounterID 是开发期分配的全局 ID，和副本内的实际顺序没有必然
--   关系（外侧路线 / 后续补做的首领常常对不上，例如"烈毒之渊"）。
local BOSS_UNKNOWN_ORDER = 1000000   -- 没有序号时排到最后

-- 团本的显示顺序 = Data.lua 白名单里的顺序
local function RaidRank(journalID)
    for i, raid in ipairs(addon.CURRENT_RAIDS or {}) do
        if raid.journalID == journalID then return i end
    end
    return BOSS_UNKNOWN_ORDER
end

--------------------------------------------------------------
-- 数据：扫团队副本
--
--   只扫"当前版本的 3 个团本"（白名单在 Data.lua 的 CURRENT_RAIDS）。
--   副本手册是分层的（按资料片分 tier），以前为了不漏本会把每一层都枚举
--   一遍，结果把十几年前的团本、野外首领分组全部抓了进来，属性页签里
--   混满过期装备。现在白名单优先，只有白名单一个都选不中（下个大版本
--   换了团本 ID）时才退回"最后一层"枚举，保证不会彻底没数据。
--------------------------------------------------------------
local function RaidDisplayName(journalID)
    local name = addon.SafeCall(EJ_GetInstanceInfo, journalID)
    if type(name) == "string" and name ~= "" and not addon.IsSecret(name) then
        return name
    end
    -- 手册还没就绪：先给个可读占位，等 UI 刷新时还会再取一次
    return string.format(L["RAID_PLACEHOLDER"], tostring(journalID))
end

-- 兜底：只枚举"最后一层"（当前资料片），不再跨资料片全量扫描
local function EnumerateLatestTierRaids()
    local raids, seen = {}, {}
    if type(EJ_GetInstanceByIndex) ~= "function" then return raids end

    local numTiers = addon.SafeCall(EJ_GetNumTiers) or 0
    if numTiers > 0 then addon.SafeCall(EJ_SelectTier, numTiers) end

    for i = 1, 60 do
        local instanceID, name = addon.SafeCall(EJ_GetInstanceByIndex, i, true)
        if not instanceID then break end
        if not seen[instanceID] then
            seen[instanceID] = true
            raids[#raids + 1] = {
                journalID = instanceID,
                name      = name or RaidDisplayName(instanceID),
            }
        end
    end
    return raids
end

-- 世界首领分组（野外 BOSS）不当作团队副本 —— 只按名字判，不再用
-- EJ_IsValidInstanceDifficulty 做"一票否决"：单首领团队副本在个别难度上
-- 取不到合法值，会被整组误判成野外首领，掉落就整块消失了。
local WORLD_BOSS_NAMES = {
    ["至暗之夜"] = true,
    ["Midnight"] = true,
    ["野外首领"] = true,
    ["World Bosses"] = true,
}

local function IsWorldBossInstance(name)
    return type(name) == "string" and WORLD_BOSS_NAMES[name] and true or false
end

-- 团队副本难度：先用史诗；读不到任何掉落时依次降级再试，
-- 避免某个难度在单首领副本上不可用导致"整个副本没数据"。
local RAID_DIFFICULTY_ATTEMPTS = {
    RAID_MYTHIC_DIFFICULTY,
    (Enum and Enum.Difficulty and Enum.Difficulty.Heroic) or 15,
    (Enum and Enum.Difficulty and Enum.Difficulty.Normal) or 14,
}

--------------------------------------------------------------
-- 本轮"当前团本"名单
--
--   ① 静态白名单（Data.lua 的 CURRENT_RAIDS）优先，决定显示顺序；
--   ② 再自动追加"当前资料片层里比白名单更新的团本" —— 游戏更新加了新团本
--      时，即使没更新插件也能自己发现（EJ 的 instanceID 在同一资料片内
--      按开放顺序递增，新团本一定比白名单里最新的大）；
--   ③ 白名单整个都选不中（大版本换了 ID）→ 退回整层枚举，至少不会没数据。
--------------------------------------------------------------
local function RaidNameIfExists(journalID)
    if not journalID then return nil end
    local name = addon.SafeCall(EJ_GetInstanceInfo, journalID)
    if type(name) == "string" and name ~= "" and not addon.IsSecret(name) then
        return name
    end
    return nil
end

local function ResolveCurrentRaids()
    local raids, seen = {}, {}
    local maxWhitelist, namedCount, whitelistTotal = 0, 0, 0

    for _, def in ipairs(addon.RAID_WHITELIST or {}) do
        local jid = def.journalID
        if jid then
            whitelistTotal = whitelistTotal + 1
            if jid > maxWhitelist then maxWhitelist = jid end
            local name = RaidNameIfExists(jid)
            if name then
                namedCount = namedCount + 1
                if not seen[jid] then
                    seen[jid] = true
                    raids[#raids + 1] = {
                        journalID = jid, mapID = def.mapID, name = name, whitelisted = true,
                    }
                end
            end
        end
    end

    -- 白名单一个名字都读不出来：手册还没就绪，这时候枚举出来的东西不可信
    -- （会把整个资料片的团本都当成"当前版本"）。直接放弃这一轮，等下次重试。
    if whitelistTotal > 0 and namedCount == 0 then return nil end

    local discovered = EnumerateLatestTierRaids()
    local whitelistMiss = (#raids == 0 and whitelistTotal == 0)
    local discoveredCount = 0

    for _, raid in ipairs(discovered) do
        local take = not seen[raid.journalID]
            and not IsWorldBossInstance(raid.name)
            and (whitelistMiss or raid.journalID > maxWhitelist)
        if take then
            seen[raid.journalID] = true
            raids[#raids + 1] = raid
            discoveredCount = discoveredCount + 1
        end
    end

    return raids, discoveredCount, whitelistMiss
end

local raidSeen = {}   -- [itemID] = true

local function AddRaidEntry(entry)
    if not entry or not entry.itemID then return nil end
    if raidSeen[entry.itemID] then return nil end
    raidSeen[entry.itemID] = true

    addon.raidLoot[#addon.raidLoot + 1] = entry

    local byInst = addon.raidByInstance[entry.journalID]
    if not byInst then
        byInst = {}
        addon.raidByInstance[entry.journalID] = byInst
    end
    byInst[#byInst + 1] = entry

    return entry
end

local function AddBossEntry(entry)
    if not entry or not entry.bossName or entry.bossName == "" then return end
    local byBoss = addon.raidByBoss[entry.journalID]
    if not byBoss then
        byBoss = {}
        addon.raidByBoss[entry.journalID] = byBoss
    end
    local bucket = byBoss[entry.bossName]
    if not bucket then
        bucket = {}
        byBoss[entry.bossName] = bucket
        local bossList = addon.raidBosses[entry.journalID]
        if not bossList then
            bossList = {}
            addon.raidBosses[entry.journalID] = bossList
        end
        bossList[#bossList + 1] = entry.bossName
    end
    bucket[#bucket + 1] = entry

    -- 记下这个首领在手册里的枚举序号（同一个首领的多件掉落取最小值）
    local order = addon.raidBossOrder[entry.journalID]
    if not order then
        order = {}
        addon.raidBossOrder[entry.journalID] = order
    end
    local idx = entry.bossIndex
    if idx and (order[entry.bossName] == nil or idx < order[entry.bossName]) then
        order[entry.bossName] = idx
    end
end

local GetLootInfoByIndex = (C_EncounterJournal and C_EncounterJournal.GetLootInfoByIndex)
                          or EJ_GetLootInfoByIndex

local function CollectRaidBossLoot(raidName, journalID, encounterID, bossName, specID, bossIndex)
    addon.SafeCall(EJ_SelectEncounter, encounterID)

    local missTolerance = addon.LOOT_INDEX_MISS_TOLERANCE or 8
    local missStreak = 0
    local read = 0
    local tokenSlots = {}   -- 这个首领掉的兑换物对应哪些部位
    for idx = 1, MAX_LOOT_PER_ENCOUNTER do
        local info = addon.SafeCall(GetLootInfoByIndex, idx)
        if type(info) ~= "table" or not info.itemID then
            -- 手册列表里偶尔夹着读不出来的条目：容忍连续若干个空洞，
            -- 不能"读到一条空就收工"（那会让后面的装备整段消失）
            missStreak = missStreak + 1
            if missStreak >= missTolerance then break end
        else
            missStreak = 0
            local entry = addon.BuildEntryFor(info, {
                dungeonName   = raidName,
                encounterName = bossName,
                instanceID    = journalID,
                journalID     = journalID,
                encounterID   = encounterID,
                specID        = specID,
                bossIndex     = bossIndex,
                raidMode      = true,
                allowTokens   = true,     -- 套装兑换物也是首领掉落，必须收
            })
            if entry then
                entry.bossIndex = entry.bossIndex or bossIndex
                if AddRaidEntry(entry) then
                    AddBossEntry(entry)
                    read = read + 1
                    if entry.isToken and addon.TierSlotForToken then
                        local slotKey = addon.TierSlotForToken(info.itemID)
                        if slotKey and slotKey ~= "ANY" then
                            tokenSlots[slotKey] = true
                        end
                    end
                end
            end
        end
    end

    -- 12.x 的 EJ 只列"兑换物"，换出来的成品部件（有属性、有装等）
    -- 根本不在任何首领的掉落表里。按这个首领掉的代币部位把 13 个职业的
    -- 套装部件补进来，团本页签能查属性，属性页签也能筛到套装。
    if next(tokenSlots) and addon.BuildTierPieceEntries then
        local enc = {
            dungeonName   = raidName,
            encounterName = bossName,
            instanceID    = journalID,
            journalID     = journalID,
            encounterID   = encounterID,
            specID        = specID,
            bossIndex     = bossIndex,
            raidMode      = true,
        }
        for slotKey in pairs(tokenSlots) do
            local pieces = addon:BuildTierPieceEntries(slotKey, enc)
            for _, piece in ipairs(pieces or {}) do
                piece.bossIndex = piece.bossIndex or bossIndex
                if AddRaidEntry(piece) then
                    AddBossEntry(piece)
                    read = read + 1
                end
            end
        end
    end
    return read
end

function addon:ScanRaidJournal()
    if type(EJ_SelectInstance) ~= "function" then return 0 end

    -- 扫描期间接管副本手册：抓完把浏览位置还给冒险指南
    if self.BeginEJQuiet then self:BeginEJQuiet() end

    -- 当前版本的团本名单：白名单 + 自动发现（见 ResolveCurrentRaids）
    local raids, discoveredCount, whitelistMiss = ResolveCurrentRaids()
    if not raids or #raids == 0 then
        -- nil = 手册还没就绪（不是"没有团本"）：这一轮先不扫，等下次重试
        if self.EndEJQuiet then self:EndEJQuiet() end
        return 0
    end
    if whitelistMiss then
        print(addon.PREFIX .. L["RAID_WHITELIST_MISS"])
    elseif discoveredCount > 0 then
        print(string.format(addon.PREFIX .. L["RAID_DISCOVERED"], discoveredCount))
    end

    -- 登记本轮范围：CommitPool / IsCurrentRaid 要认这些团本，
    -- 否则新发现的团本装备会被"范围过滤"挡在池子外。
    if addon.SetCurrentScope then addon.SetCurrentScope({ raids = raids }) end

    addon.raidInstances = {}
    addon.raidLoot = {}
    addon.raidByInstance = {}
    addon.raidByBoss = {}
    addon.raidBosses = {}
    addon.raidBossOrder = {}
    addon.raidExcluded = {}
    raidSeen = {}

    -- 抓的是"全部职业 / 全部专精"的完整掉落：玩家在冒险指南里设了
    -- 职业/专精筛选的话，先临时切成"全部"，扫完还回去。否则团本池会
    -- 永久缺掉别的职业的装备和套装兑换物。
    local filterToken = self.PushAllLootFilter and self:PushAllLootFilter() or nil

    local specID = self.currentSpecID or 0
    local total = 0

    for _, raid in ipairs(raids) do
        -- 名字在手册加载前后可能变化：这里有真名就刷新一次
        if raid.whitelisted then
            local realName = RaidDisplayName(raid.journalID)
            if realName then raid.name = realName end
        end

        if addon.SelectJournalInstance(raid.journalID) then
            -- 同样不设 EJ 战利品筛选（会让冒险指南跟着变）
            local bossCount, raidLootCount = 0, 0

            -- 史诗难度取不到掉落时依次降级重试（单首领副本偶尔会这样）
            for _, difficulty in ipairs(RAID_DIFFICULTY_ATTEMPTS) do
                addon.SafeCall(EJ_SetDifficulty, difficulty)
                bossCount, raidLootCount = 0, 0
                for idx = 1, MAX_ENCOUNTERS do
                    local name, _, encID = addon.SafeCall(EJ_GetEncounterInfoByIndex, idx, raid.journalID)
                    if not name then break end
                    if encID then
                        bossCount = bossCount + 1
                        -- idx 就是手册里的显示顺序，首领排序只认它
                        local n = CollectRaidBossLoot(raid.name, raid.journalID, encID, name, specID, idx)
                        raidLootCount = raidLootCount + n
                        total = total + n
                    end
                end
                if raidLootCount > 0 then break end
            end

            if bossCount > 0 and raidLootCount > 0 then
                addon.raidInstances[#addon.raidInstances + 1] = {
                    journalID = raid.journalID,
                    name      = raid.name,
                    bossCount = bossCount,
                }
            else
                addon.raidExcluded[#addon.raidExcluded + 1] =
                    raid.name .. (IsWorldBossInstance(raid.name)
                        and L["RAID_EXCL_WORLD_BOSS"] or L["RAID_EXCL_NO_LOOT"])
            end
        else
            addon.raidExcluded[#addon.raidExcluded + 1] = raid.name .. L["RAID_EXCL_NOT_IN_JOURNAL"]
        end
    end

    -- 扫描结束：恢复副本手册状态（含战利品筛选），并标记本轮完成
    if filterToken and self.PopAllLootFilter then self:PopAllLootFilter(filterToken) end
    if self.EndEJQuiet then self:EndEJQuiet() end
    self.raidScanDone = true
    self.raidDataBuilt = total > 0

    return total
end

--------------------------------------------------------------
-- 从版本化装备池重建团队副本视图
--   （登录 / 切换职业都走这里，不碰副本手册）
--------------------------------------------------------------
function addon:RebuildRaidFromPool()
    local pool = self.pool
    if type(pool) ~= "table" or #pool == 0 then return false end

    local classID, specID = self.currentClassID, self.currentSpecID

    self.raidInstances  = {}
    self.raidLoot       = {}
    self.raidByInstance = {}
    self.raidByBoss     = {}
    self.raidBosses     = {}
    self.raidBossOrder  = {}

    local instSeen = {}
    -- [journalID] = { [bossName] = { idx = 手册序号, enc = 最小 encounterID } }
    local bossSort = {}

    for _, entry in ipairs(pool) do
        -- 池子里可能还留着旧赛季 / 旧资料片的团本（合并模式不会删旧条目）：
        -- 这里按当前版本白名单挡一道，页签只显示这 3 个团本
        if entry.isRaid and addon.IsCurrentRaid(entry.journalID or entry.instanceID)
            and self.EntryUsableForClass(entry, classID, specID) then
            self.raidLoot[#self.raidLoot + 1] = entry

            local ji = entry.journalID or 0
            local byInst = self.raidByInstance[ji]
            if not byInst then byInst = {}; self.raidByInstance[ji] = byInst end
            byInst[#byInst + 1] = entry

            local byBoss = self.raidByBoss[ji]
            if not byBoss then byBoss = {}; self.raidByBoss[ji] = byBoss end
            local bossName = entry.bossName or ""
            local bucket = byBoss[bossName]
            if not bucket then bucket = {}; byBoss[bossName] = bucket end
            bucket[#bucket + 1] = entry

            if not instSeen[ji] then
                instSeen[ji] = {
                    journalID = ji,
                    name      = entry.dungeonName ~= "" and entry.dungeonName
                                    or string.format(L["RAID_PLACEHOLDER"], tostring(ji)),
                    bossCount = 0,
                }
                self.raidInstances[#self.raidInstances + 1] = instSeen[ji]
                bossSort[ji] = {}
            end

            local sort = bossSort[ji]
            local rec = sort[bossName]
            if not rec then rec = {}; sort[bossName] = rec end
            local bx = entry.bossIndex
            if bx and (rec.idx == nil or bx < rec.idx) then rec.idx = bx end
            local encID = entry.encounterID or 0
            if rec.enc == nil or encID < rec.enc then rec.enc = encID end
        end
    end

    -- 首领排序：**手册序号优先**（idx 就是冒险指南里的显示顺序），
    --   没有序号（旧池子）才退回 encounterID，再退名字。
    --   以前一律按 encounterID 排，遇到"烈毒之渊"这种 ID 顺序和实际顺序
    --   不一致的副本就会排错。
    for _, inst in ipairs(self.raidInstances) do
        local sort = bossSort[inst.journalID] or {}
        local names = {}
        for name in pairs(sort) do names[#names + 1] = name end
        table.sort(names, function(a, b)
            local ra, rb = sort[a] or {}, sort[b] or {}
            local oa = ra.idx or (BOSS_UNKNOWN_ORDER + (ra.enc or 0))
            local ob = rb.idx or (BOSS_UNKNOWN_ORDER + (rb.enc or 0))
            if oa ~= ob then return oa < ob end
            return a < b
        end)
        self.raidBosses[inst.journalID] = names
        inst.bossCount = #names

        local orderMap = {}
        for i, name in ipairs(names) do orderMap[name] = i end
        self.raidBossOrder[inst.journalID] = orderMap
    end

    -- 团本之间按白名单顺序（当前版本 3 个团本的固有顺序），名字兜底
    table.sort(self.raidInstances, function(a, b)
        local ra, rb = RaidRank(a.journalID), RaidRank(b.journalID)
        if ra ~= rb then return ra < rb end
        return (a.name or "") < (b.name or "")
    end)

    self.raidDataBuilt = #self.raidLoot > 0
    return self.raidDataBuilt
end

--------------------------------------------------------------
-- 缓存
--------------------------------------------------------------
addon.RAID_CACHE_VERSION = "12.1.5-raid-v7"   -- v3：只缓存当前版本 3 个团本
                                              -- v4：带上套装兑换物与首领序号
                                              -- v5：带上 isTierPiece（否则重载后分区失效）
                                              -- v6：套装部件按神话 6/6（334）缓存

local function CacheKey()
    return "raid-" .. tostring(addon.currentClassID or 0) .. "-" .. tostring(addon.currentSpecID or 0)
end

function addon:SaveRaidCache()
    if not self.db then return end
    if type(self.db.raidCache) ~= "table" then self.db.raidCache = {} end
    if #(self.raidLoot or {}) == 0 then return end

    local items = {}
    for _, e in ipairs(self.raidLoot) do
        items[#items + 1] = {
            itemID = e.itemID, name = e.name, icon = e.icon, quality = e.quality,
            link = e.link, baseLink = e.baseLink, slotKey = e.slotKey,
            stats = e.stats, rawStats = e.rawStats, ilvl = e.ilvl,
            dungeonName = e.dungeonName, bossName = e.bossName,
            instanceID = e.instanceID, journalID = e.journalID, encounterID = e.encounterID,
            isToken = e.isToken, isTierPiece = e.isTierPiece,
            bossIndex = e.bossIndex,
        }
    end

    self.db.raidCache[CacheKey()] = {
        items = items,
        time = time(),
        version = addon.RAID_CACHE_VERSION,
    }
end

function addon:LoadRaidCache()
    if not self.db or type(self.db.raidCache) ~= "table" then return false end
    local cache = self.db.raidCache[CacheKey()]
    if type(cache) ~= "table" or type(cache.items) ~= "table" or #cache.items == 0 then
        return false
    end
    if cache.version ~= addon.RAID_CACHE_VERSION then return false end

    self.raidInstances = {}
    self.raidLoot = {}
    self.raidByInstance = {}
    self.raidByBoss = {}
    self.raidBosses = {}
    self.raidBossOrder = {}
    raidSeen = {}

    local seenRaid = {}
    for _, ci in ipairs(cache.items) do
        local journalID = ci.journalID or ci.instanceID or 0
        -- 旧缓存里可能存着别的资料片的团本：只认当前版本的 3 个
        if addon.IsCurrentRaid(journalID) then
            local entry = {
                itemID = ci.itemID, name = ci.name,
                icon = addon.AcceptIcon and addon.AcceptIcon(ci.icon) or ci.icon,
                quality = ci.quality,
                link = ci.link, baseLink = ci.baseLink, slotKey = ci.slotKey or "",
                stats = ci.stats or {}, rawStats = ci.rawStats or {},
                ilvl = ci.ilvl or 0, dungeonName = ci.dungeonName or "",
                bossName = ci.bossName or "", instanceID = ci.instanceID or 0,
                journalID = journalID, encounterID = ci.encounterID or 0,
                isToken = ci.isToken, isTierPiece = ci.isTierPiece,
                bossIndex = ci.bossIndex,
                isRaid = true, myth = false,
            }
            AddRaidEntry(entry)
            AddBossEntry(entry)

            if not seenRaid[entry.journalID] then
                seenRaid[entry.journalID] = true
                self.raidInstances[#self.raidInstances + 1] = {
                    journalID = entry.journalID,
                    name = entry.dungeonName ~= "" and entry.dungeonName
                        or string.format(L["RAID_PLACEHOLDER"], tostring(entry.journalID)),
                    bossCount = 0,
                }
            end
        end
    end

    -- 缓存里一条当前版本的团本都没有：当作没有缓存，交给懒加载去扫
    if #self.raidLoot == 0 then return false end

    for _, inst in ipairs(self.raidInstances) do
        inst.bossCount = #(self.raidBosses[inst.journalID] or {})
    end
    return true
end

function addon:HasRaidData()
    return #(self.raidLoot or {}) > 0
end

-- 某个团本里收了几件套装兑换物（/dl debug 自检用）
function addon:CountRaidTokens(journalID)
    local list = (self.raidByInstance and journalID and self.raidByInstance[journalID]) or {}
    local n = 0
    for _, e in ipairs(list) do
        if e.isToken then n = n + 1 end
    end
    return n
end

-- 懒加载：第一次打开团队副本页签 / 重建记录时调用
function addon:EnsureRaidData(force)
    if self.raidScanRunning or self.poolBuilding then return end
    if not force and self.raidDataBuilt then return end

    -- 专精标记扫描正在跑：它临时接管了副本手册的筛选状态，
    -- 两个扫描交错会互相污染（掉落会变成某个专精的子集），排队等它结束。
    if self.specScanRunning then
        C_Timer.After(2, function()
            if addon.EnsureRaidData then addon:EnsureRaidData(force) end
        end)
        return
    end

    -- 本版本的数据池里已经有团队副本 → 直接展开，扫都不扫
    if not force and self:IsPoolLoaded() then
        if self:RebuildRaidFromPool() then return end
    end

    self.raidScanRunning = true
    C_Timer.After(force and 0 or 0.2, function()
        local ok, count = pcall(function() return addon:ScanRaidJournal() end)
        addon.raidScanRunning = false

        if ok and count and count > 0 then
            addon.raidDataBuilt = true
            -- ① 并入存档池（合并模式，不会冲掉地下城数据）
            -- ② 重算视图：statsPool 补上团队副本装备 —— 属性页签
            --    从此能看到团队副本掉落（以前这里就是断的）
            if addon.MergeRaidIntoPool then addon:MergeRaidIntoPool() end
            -- 新并入的条目可能还没算属性（物品库冷启动）：再补算一轮
            if addon.StartDataAutoFill then addon:StartDataAutoFill() end
        elseif not ok then
            addon.raidDataBuilt = false
            print(string.format(addon.PREFIX .. L["RAID_SCAN_FAILED"], tostring(count)))
        end

        if addon.RefreshRaidTab then addon:RefreshRaidTab() end
        if addon.RefreshStatsTab and addon.mainFrame
            and addon.mainFrame.activeTab == addon.TAB_STATS then
            addon:RefreshStatsTab()
        end

        -- 团本数据刚补进来：装备池里多了新物品，专精标记也要覆盖到它们
        if ok and count and count > 0 and addon.StartSpecLootScan
            and not addon:SpecLootFresh() then
            C_Timer.After(1.5, function() addon:StartSpecLootScan() end)
        end
    end)
end

--------------------------------------------------------------
-- UI
--------------------------------------------------------------
function addon:BuildRaidTab(parent)
    raidFrame = parent

    -- 最左：部位筛选
    local slotSidebar = addon:CreateSlotSidebar(parent, function(slotKey)
        addon.slotFilter = slotKey
        if addon.RefreshRaidTab then addon:RefreshRaidTab() end
    end)
    raidFrame.slotSidebar = slotSidebar

    -- 左二：团队副本 / 首领 两级目录
    local sidebar = CreateFrame("Frame", nil, parent)
    sidebar:SetPoint("TOPLEFT", parent, "TOPLEFT", addon.SLOT_SIDEBAR_WIDTH + 6, 0)
    sidebar:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", addon.SLOT_SIDEBAR_WIDTH + 6, 0)
    sidebar:SetWidth(SIDEBAR_WIDTH)

    local bg = sidebar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    addon.GradientTexture(bg, { 0.075, 0.080, 0.096, 0.72 }, { 0.020, 0.022, 0.028, 0.72 })

    local edge = sidebar:CreateTexture(nil, "ARTWORK")
    edge:SetWidth(1)
    edge:SetPoint("TOPRIGHT", 0, -4)
    edge:SetPoint("BOTTOMRIGHT", 0, 4)
    edge:SetColorTexture(1, 1, 1, 0.06)

    local scroll, child = addon:CreateBareScrollFrame(sidebar)
    scroll:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 2, -6)
    scroll:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -6, 4)
    child:SetWidth(SIDEBAR_WIDTH - 12)

    sidebar.scrollFrame = scroll
    sidebar.scrollChild = child
    sidebar.buttons = {}
    sidebar.rowCount = 0
    raidFrame.sidebar = sidebar

    -- 右侧装备列表
    local listArea = CreateFrame("Frame", nil, parent)
    listArea:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 6, 0)
    listArea:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    scrollFrame = addon:CreateScrollableList(listArea)
    raidFrame.scrollFrame = scrollFrame

    -- 先上缓存，真正的扫描等页签打开时再做
    if self:LoadRaidCache() then
        self.raidDataBuilt = true
    end
    self:RefreshRaidTab()
end

--------------------------------------------------------------
-- 侧栏：两级目录
--------------------------------------------------------------
local ROW_H_RAID = 26
local ROW_H_BOSS = 22
local ROW_GAP = 2

local function GetSidebarButton(index)
    local sidebar = raidFrame.sidebar
    local btn = sidebar.buttons[index]
    if btn then return btn end

    btn = CreateFrame("Button", nil, sidebar.scrollChild)
    addon:StyleListButton(btn)

    btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.text:SetPoint("LEFT", btn, "LEFT", 8, 0)
    btn.text:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    btn.text:SetJustifyH("LEFT")
    btn.text:SetWordWrap(false)

    btn:SetScript("OnClick", function(self)
        if self.onClick then self.onClick(self) end
    end)

    addon:ForwardMouseWheel(btn, sidebar.scrollFrame)

    sidebar.buttons[index] = btn
    return btn
end

local function BuildRows()
    local rows = {}

    rows[#rows + 1] = {
        kind = "all",
        label = L["RAID_ALL_RAIDS"],
        selected = (selectedRaid == nil),
        isRaid = true,
        onClick = function()
            selectedRaid = nil
            selectedBoss = nil
            addon:RefreshRaidTab()
        end,
    }

    for _, raid in ipairs(addon.raidInstances or {}) do
        rows[#rows + 1] = {
            kind = "raid",
            label = raid.name,
            isRaid = true,
            selected = (selectedRaid == raid.journalID and selectedBoss == nil),
            onClick = function()
                selectedRaid = raid.journalID
                selectedBoss = nil
                addon:RefreshRaidTab()
            end,
        }

        for _, bossName in ipairs(addon.raidBosses and addon.raidBosses[raid.journalID] or {}) do
            rows[#rows + 1] = {
                kind = "boss",
                label = bossName,
                isRaid = false,
                selected = (selectedRaid == raid.journalID and selectedBoss == bossName),
                onClick = function()
                    selectedRaid = raid.journalID
                    selectedBoss = bossName
                    addon:RefreshRaidTab()
                end,
            }
        end
    end

    return rows
end

local function RenderSidebar()
    local sidebar = raidFrame.sidebar
    if not sidebar then return end

    for _, btn in ipairs(sidebar.buttons) do btn:Hide() end

    local rows = BuildRows()
    local y = -2

    for i, row in ipairs(rows) do
        local btn = GetSidebarButton(i)
        local h = row.isRaid and ROW_H_RAID or ROW_H_BOSS

        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", sidebar.scrollChild, "TOPLEFT", 0, y)
        btn:SetPoint("RIGHT", sidebar.scrollChild, "RIGHT", 0, 0)
        btn:SetHeight(h)

        btn.text:SetText(row.label)
        btn.text:SetPoint("LEFT", btn, "LEFT", row.isRaid and 8 or 20, 0)

        if row.isRaid then
            -- 副本名：和"地下城"列表一致的黄色
            if row.kind == "all" then
                btn.text:SetFontObject(GameFontNormalSmall)
            else
                btn.text:SetFontObject(GameFontNormal)
            end
            btn.text:SetTextColor(addon.UI_COLORS.textGold[1], addon.UI_COLORS.textGold[2], addon.UI_COLORS.textGold[3])
            btn.bg:SetColorTexture(0.17, 0.165, 0.14, 0.55)
        else
            -- 首领名：白色
            btn.text:SetFontObject(GameFontNormalSmall)
            btn.text:SetTextColor(0.88, 0.88, 0.90)
            btn.bg:SetColorTexture(0.13, 0.135, 0.16, 0.45)
        end

        btn.onClick = row.onClick
        addon:SetListButtonSelected(btn, row.selected)
        btn:Show()

        y = y - h - ROW_GAP
    end

    sidebar.rowCount = #rows
    sidebar.scrollChild:SetHeight(math.max(60, -y + 6))
end

--------------------------------------------------------------
-- 刷新
--------------------------------------------------------------
function addon:RefreshRaidTab()
    if not raidFrame or not raidFrame:IsShown() then return end

    if not self:HasRaidData() and not self.raidScanRunning then
        self:EnsureRaidData(false)
    end

    if raidFrame.slotSidebar then
        raidFrame.slotSidebar.selected = addon.slotFilter
        raidFrame.slotSidebar.UpdateVisuals()
    end

    -- 选中的副本在重建后可能已经不存在（换了专精 / 赛季），回落到"全部"
    if selectedRaid and not addon.raidByInstance[selectedRaid] then
        selectedRaid = nil
        selectedBoss = nil
    end
    if selectedBoss and selectedRaid
        and not (addon.raidByBoss[selectedRaid] and addon.raidByBoss[selectedRaid][selectedBoss]) then
        selectedBoss = nil
    end

    RenderSidebar()

    if not self:HasRaidData() then
        self:PopulateScrollList(scrollFrame, {})
        return
    end

    local entries = {}
    if selectedRaid == nil then
        for _, e in ipairs(addon.raidLoot) do entries[#entries + 1] = e end
    elseif selectedBoss and addon.raidByBoss[selectedRaid]
        and addon.raidByBoss[selectedRaid][selectedBoss] then
        for _, e in ipairs(addon.raidByBoss[selectedRaid][selectedBoss]) do
            entries[#entries + 1] = e
        end
    else
        for _, e in ipairs(addon.raidByInstance[selectedRaid] or {}) do
            entries[#entries + 1] = e
        end
    end

    -- 部位筛选
    if addon.slotFilter then
        local filtered = {}
        for _, e in ipairs(entries) do
            if e.slotKey == addon.slotFilter then filtered[#filtered + 1] = e end
        end
        entries = filtered
    end

    -- 排序：副本 → 首领（**手册顺序**）→ 装备
    --   首领既不能按名字排（中文/拼音乱序），也不能按 encounterID 排
    --   （那不是副本内的顺序），只能用扫描时记下的手册序号。
    local function BossOrderOf(e)
        local order = addon.raidBossOrder and addon.raidBossOrder[e.journalID or 0]
        return (order and order[e.bossName or ""]) or BOSS_UNKNOWN_ORDER
    end
    table.sort(entries, function(a, b)
        if (a.dungeonName or "") ~= (b.dungeonName or "") then
            return (a.dungeonName or "") < (b.dungeonName or "")
        end
        local oa, ob = BossOrderOf(a), BossOrderOf(b)
        if oa ~= ob then return oa < ob end
        if (a.bossName or "") ~= (b.bossName or "") then
            return (a.bossName or "") < (b.bossName or "")
        end
        -- 兑换后才存在的套装部件永远排在首领真实掉落之后
        local ta, tb = a.isTierPiece and 1 or 0, b.isTierPiece and 1 or 0
        if ta ~= tb then return ta < tb end
        return (a.itemID or 0) < (b.itemID or 0)
    end)

    self:PopulateScrollList(scrollFrame, self:BuildRaidRows(entries))
end

--------------------------------------------------------------
-- 团本列表行构建
--
--   结构（一次看多个首领时）：
--     首领标题
--     ├ 这个首领的可掉落装备（含兑换物）
--     └ 这个首领的套装成品部件（名字后面带黄色"（套装部件 · 需兑换）"）
--
--   硬性保证：
--     ① 每个首领分组内部**显式分两段**（normals / tiers），不依赖排序结果 ——
--        排序一旦有闪失，普通装备就会跑到套装部件后面；
--     ② 每个首领前面立一个标题，避免上一个首领的套装部件和下一个首领的
--        普通掉落连成一片；
--     ③ 套装部件不再插分割线：靠名字后缀就能一眼认出，列表更紧凑。
--   entries 必须已按 副本 → 首领 排好序（同一首领的条目连续）。
--------------------------------------------------------------
function addon:BuildRaidRows(entries)
    local list = {}
    if type(entries) ~= "table" or #entries == 0 then return list end

    -- 先看这份列表里有几个分组 / 几个团本，决定要不要标题、标题带不带副本名
    local groupCount, raidCount = 0, 0
    do
        local gj, gb, raids = nil, nil, {}
        for _, e in ipairs(entries) do
            local ji, bn = e.journalID or 0, e.bossName or ""
            if ji ~= gj or bn ~= gb then
                groupCount = groupCount + 1
                gj, gb = ji, bn
            end
            if not raids[ji] then raids[ji] = true; raidCount = raidCount + 1 end
        end
    end
    local showHeaders = groupCount > 1

    local noBossLabel = L["RAID_NO_BOSS"] or "其他掉落"
    local i = 1
    while i <= #entries do
        local entry = entries[i]
        local ji = entry.journalID or 0
        local bn = entry.bossName or ""
        local j = i
        while j + 1 <= #entries
            and (entries[j + 1].journalID or 0) == ji
            and (entries[j + 1].bossName or "") == bn do
            j = j + 1
        end

        local normals, tiers = {}, {}
        for k = i, j do
            if entries[k].isTierPiece then
                tiers[#tiers + 1] = entries[k]
            else
                normals[#normals + 1] = entries[k]
            end
        end

        if showHeaders then
            list[#list + 1] = {
                __header = true,
                label = (bn ~= "" and bn) or noBossLabel,
                hint  = (raidCount > 1 and entry.dungeonName) or nil,
            }
        end

        for _, e in ipairs(normals) do list[#list + 1] = e end
        for _, e in ipairs(tiers) do list[#list + 1] = e end

        i = j + 1
    end
    return list
end

-- 旧名字保留（历史调用 / 测试脚本还在用）
addon.BuildRaidRowsWithDividers = addon.BuildRaidRows
