--------------------------------------------------------------
-- DoctorLoot  RollHistory.lua
--   ROLL 币（晦暗虚空核心 / bonus roll）是按"池"抽取的：
--     · 每个大秘境、每个团本首领各有一个池；
--     · 池内每件装备最多抽到一次；
--     · 一整轮抽完之后，游戏会把这个池子重置。
--   所以插件记录的是"池子里哪几件已经抽到过"，而不是"玩家投过几次币"：
--     db.rollPools[poolID][itemID] = 时间                      —— 池 → 已获得
--     db.rollHistory[itemID]      = { time, source, pool }     —— 反查（骰子角标）
--
--   数据来源：
--     BONUS_ROLL_RESULT —— 游戏给出的唯一权威结果事件（itemLink 就是到手的那件）。
--       老实现还挂了"投币后 40 秒内拿到的装备都算投币结果"的启发式，会把普通
--       掉落误记成投币结果，已经全部删掉：宁可不记，也不能记错。
--     游戏不提供"跨登录查询已获得记录"的接口，因此：
--       · 自动记录只发生在投币出结果的那一刻；
--       · 漏记可以 Ctrl + 右键 手动补；
--       · 装了 SimulationCraft 的话，/dl roll import 可从它的存档补历史。
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local MAX_RECORDS = 1200
local DICE_TEXTURE = "Interface\\Icons\\INV_Misc_Dice_02"

--------------------------------------------------------------
-- ROLL 币池映射（池 ID = 宝箱物品 ID）
--   取自 KeystoneLoot 的 VoidcoreDatabase（12.1.5 / 赛季 17 客户端数据）。
--   大秘境按 challengeModeID 一整个副本一个池；
--   团队副本按首领（EJ encounterID）一人一个池。
--------------------------------------------------------------
local VOIDCORE_BY_CM = {
    [249] = 279621,   -- 诸王之眠
    [250] = 279624,   -- 塞塔里斯神庙
    [399] = 279622,   -- 红玉新生法池
    [584] = 279619,   -- 夺目谷
    [585] = 279625,   -- 虚空之痕竞技场
    [586] = 279620,   -- 纳洛拉克的洞穴
    [587] = 279623,   -- 密谋小径
    [588] = 279618,   -- 毒牙祭坛
}

local VOIDCORE_BY_BOSS = {
    [2849] = 274708,  -- 团本 1317
    [2874] = 278283,  -- 团本 1320
    [2888] = 278285,
    [2894] = 278286,
    [2882] = 278287,
    [2871] = 278288,
    [2887] = 278289,
    [2883] = 278290,
    [2895] = 278284,
    [2896] = 286019,  -- 团本 1324
}

--------------------------------------------------------------
-- 基础读写
--------------------------------------------------------------
local function EnsureStore()
    local db = addon.db
    if type(db) ~= "table" then return nil, nil end
    if type(db.rollHistory) ~= "table" then db.rollHistory = {} end
    if type(db.rollPools) ~= "table" then db.rollPools = {} end
    return db.rollHistory, db.rollPools
end

function addon:HasRolledItem(itemID)
    if not itemID then return false end
    local db = self.db
    if type(db) ~= "table" or type(db.rollHistory) ~= "table" then return false end
    return db.rollHistory[itemID] ~= nil
end

function addon:GetRollRecord(itemID)
    local db = self.db
    if type(db) ~= "table" or type(db.rollHistory) ~= "table" then return nil end
    return db.rollHistory[itemID]
end

function addon:CountRollRecords()
    local n = 0
    local db = self.db
    if type(db) == "table" and type(db.rollHistory) == "table" then
        for _ in pairs(db.rollHistory) do n = n + 1 end
    end
    return n
end

function addon:CountRollPools()
    local n = 0
    local db = self.db
    if type(db) == "table" and type(db.rollPools) == "table" then
        for _, items in pairs(db.rollPools) do
            if type(items) == "table" and next(items) ~= nil then n = n + 1 end
        end
    end
    return n
end

function addon:GetRollBadgeTexture()
    return DICE_TEXTURE
end

--------------------------------------------------------------
-- 池：条目 → 池 ID / 池内装备 / 进度
--------------------------------------------------------------
function addon:GetRollPoolForEntry(entry)
    if type(entry) ~= "table" then return nil end

    if entry.isRaid then
        local enc = entry.encounterID or 0
        if enc > 0 then return VOIDCORE_BY_BOSS[enc] end
        return nil
    end

    local mapID = entry.instanceID
    if not mapID then return nil end
    local cmID = addon.GetChallengeModeIDForMap and addon.GetChallengeModeIDForMap(mapID)
    if not cmID then return nil end
    return VOIDCORE_BY_CM[cmID]
end

-- 某件装备属于哪个池（先看记录，再从当前装备池反查）
function addon:GetRollPoolForItem(itemID)
    if type(itemID) ~= "number" then return nil end
    local rec = self:GetRollRecord(itemID)
    if type(rec) == "table" and rec.pool then return rec.pool end

    local entry = self.byItemID and self.byItemID[itemID]
    if entry then return self:GetRollPoolForEntry(entry) end
    return nil
end

-- 池内"当前职业/专精抽得到"的装备（池子是按可用装备重置的）
function addon:GetRollPoolItems(poolID)
    local list = {}
    if not poolID then return list end

    local source = self.pool
    if type(source) ~= "table" or #source == 0 then
        source = self.statsPool or {}
    end

    local classID, specID = self.currentClassID, self.currentSpecID
    for _, entry in ipairs(source) do
        if entry.itemID and self:GetRollPoolForEntry(entry) == poolID
            and self.EntryUsableForClass(entry, classID, specID) then
            list[#list + 1] = entry
        end
    end
    return list
end

-- 返回：已获得件数, 池内总件数
function addon:GetRollPoolProgress(poolID)
    local items = self:GetRollPoolItems(poolID)
    if #items == 0 then return 0, 0 end

    local used = 0
    for _, entry in ipairs(items) do
        if self:HasRolledItem(entry.itemID) then used = used + 1 end
    end
    return used, #items
end

function addon:IsRollPoolComplete(poolID)
    local used, total = self:GetRollPoolProgress(poolID)
    -- total >= 2：只有一件可抽的池子不参与重置判定，否则刚抽到就被清掉
    return total >= 2 and used >= total
end

-- 池子一整轮抽完 → 游戏重置 → 清掉这一池的标记
function addon:ResetRollPool(poolID)
    local history, pools = EnsureStore()
    if not history then return 0 end

    local n = 0
    if pools and type(pools[poolID]) == "table" then
        for itemID in pairs(pools[poolID]) do
            pools[poolID][itemID] = nil
            if history[itemID] then
                history[itemID] = nil
                n = n + 1
            end
        end
        pools[poolID] = nil
    end

    -- 兼容旧记录（没有 pool 字段）：按池内装备清单再清一遍
    local items = self:GetRollPoolItems(poolID)
    for _, entry in ipairs(items) do
        if history[entry.itemID] then
            history[entry.itemID] = nil
            n = n + 1
        end
    end
    return n
end

-- 池子的可读名字（用池内第一条装备的来源拼）
function addon:GetRollPoolLabel(poolID)
    local items = self:GetRollPoolItems(poolID)
    local entry = items[1]
    if entry then
        if entry.isRaid then
            return string.format("%s · %s", tostring(entry.dungeonName or "?"),
                tostring(entry.bossName or "?"))
        end
        return tostring(entry.dungeonName or "?")
    end

    -- 当前职业看不到该池的装备时，用记录里存的来源名兜底
    local db = self.db
    if type(db) == "table" and type(db.rollPools) == "table" and db.rollPools[poolID] then
        for itemID in pairs(db.rollPools[poolID]) do
            local rec = self:GetRollRecord(itemID)
            if type(rec) == "table" and rec.label then return rec.label end
        end
    end
    return "池 " .. tostring(poolID)
end

--------------------------------------------------------------
-- "已拥有"判定（KeystoneLoot 的做法：装备 / 背包 / 银行里有没有）
--   和 ROLL 币记录分开显示：骰子 = 投币拿到的，对勾 = 身上已经有了
--------------------------------------------------------------
local ownedCache = {}

function addon:IsItemOwned(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    local cached = ownedCache[itemID]
    if cached ~= nil then return cached end

    local owned = false
    if type(C_Item) == "table" then
        if type(C_Item.IsEquippedItem) == "function" then
            local ok, equipped = pcall(C_Item.IsEquippedItem, itemID)
            if ok and equipped then owned = true end
        end
        if not owned and type(C_Item.GetItemCount) == "function" then
            local ok, count = pcall(C_Item.GetItemCount, itemID, true)   -- true = 含银行
            if ok and type(count) == "number" and count > 0 then owned = true end
        end
    end

    ownedCache[itemID] = owned
    return owned
end

local function InvalidateOwned()
    wipe(ownedCache)
end
addon.InvalidateOwnedCache = InvalidateOwned

--------------------------------------------------------------
-- 刷新（合并 0.5 秒内的多次写入，避免重复重建列表）
--------------------------------------------------------------
local refreshTimer

local function QueueRefresh()
    if refreshTimer then return end
    refreshTimer = C_Timer.NewTimer(0.5, function()
        refreshTimer = nil
        if addon.RefreshRollBadges then addon:RefreshRollBadges() end
        if addon.mainFrame and addon.mainFrame.activeTab == addon.TAB_SETTINGS
            and addon.RefreshSettingsTab then
            addon:RefreshSettingsTab()
        end
    end)
end

-- 背包 / 装备变化后：清"已拥有"缓存并刷新列表
local function RefreshOwned()
    InvalidateOwned()
    QueueRefresh()
end

--------------------------------------------------------------
-- 写 / 删一条记录
--------------------------------------------------------------
function addon:RecordRollItem(itemID, source, when, poolID)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    if addon.IsSecret and addon.IsSecret(itemID) then return false end

    local history, pools = EnsureStore()
    if not history then return false end

    local entry = self.byItemID and self.byItemID[itemID]
    if not poolID then
        poolID = (entry and self:GetRollPoolForEntry(entry)) or self:GetRollPoolForItem(itemID)
    end

    local isNew = history[itemID] == nil
    local label
    if entry then
        label = entry.isRaid
            and string.format("%s · %s", tostring(entry.dungeonName or "?"), tostring(entry.bossName or "?"))
            or tostring(entry.dungeonName or "?")
    end

    history[itemID] = {
        time   = when or time(),
        source = source or "roll",
        pool   = poolID,
        label  = label,
    }

    if poolID then
        local bucket = pools[poolID]
        if not bucket then bucket = {}; pools[poolID] = bucket end
        bucket[itemID] = history[itemID].time
    end

    -- 上限保护：丢掉最老的一条，避免存档无界膨胀
    if isNew then
        local n = 0
        for _ in pairs(history) do n = n + 1 end
        if n > MAX_RECORDS then
            local oldestID, oldestTime
            for id, rec in pairs(history) do
                local t = (type(rec) == "table" and rec.time) or 0
                if not oldestTime or t < oldestTime then
                    oldestID, oldestTime = id, t
                end
            end
            if oldestID then
                local rec = history[oldestID]
                if type(rec) == "table" and rec.pool and pools[rec.pool] then
                    pools[rec.pool][oldestID] = nil
                end
                history[oldestID] = nil
            end
        end

        -- 新记录时给一句反馈（手动标记由调用方提示）
        if source ~= "manual" then
            local name = (addon.ResolveItemName and addon.ResolveItemName(itemID)) or tostring(itemID)
            print("|cff00ccff[大饼博士]|r " .. string.format(L["ROLL_RECORDED"], name))
        end
    end

    QueueRefresh()
    return isNew
end

function addon:RemoveRollItem(itemID)
    if not itemID then return false end
    local history, pools = EnsureStore()
    if not history or history[itemID] == nil then return false end

    local rec = history[itemID]
    if type(rec) == "table" and rec.pool and pools and pools[rec.pool] then
        pools[rec.pool][itemID] = nil
    end
    history[itemID] = nil
    QueueRefresh()
    return true
end

-- Ctrl + 右键：手动补标记 / 取消
function addon:ToggleRollMark(itemID)
    if not itemID then return end
    local name = (addon.ResolveItemName and addon.ResolveItemName(itemID)) or tostring(itemID)

    if addon:HasRolledItem(itemID) then
        addon:RemoveRollItem(itemID)
        print("|cff00ccff[大饼博士]|r " .. string.format(L["ROLL_MARK_REMOVED"], name))
    else
        addon:RecordRollItem(itemID, "manual")
        print("|cff00ccff[大饼博士]|r " .. string.format(L["ROLL_MARK_ADDED"], name))
    end
    addon:RefreshRollBadges()
end

function addon:ClearRollHistory()
    if not addon.db then return end
    addon.db.rollHistory = {}
    addon.db.rollPools = {}
    self:RefreshRollBadges()
    if self.RefreshSettingsTab then self:RefreshSettingsTab() end
    print("|cff00ccff[大饼博士]|r " .. L["ROLL_RECORD_CLEARED"])
end

--------------------------------------------------------------
-- ROLL 币结果：池满自动重置
--   抽到一件 → 记进池子；如果这一池的可用装备全都抽过了，
--   说明游戏已经（或即将）重置这个池子，那就把标记清空，进入下一轮。
--------------------------------------------------------------
function addon:OnBonusRollItem(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return end

    self:RecordRollItem(itemID, "bonusRoll")

    local poolID = self:GetRollPoolForItem(itemID)
    if not poolID then return end

    if self:IsRollPoolComplete(poolID) then
        local label = self:GetRollPoolLabel(poolID)
        local n = self:ResetRollPool(poolID)
        if n > 0 then
            print("|cff00ccff[大饼博士]|r " ..
                string.format(L["ROLL_POOL_RESET"] or "ROLL 币池已抽完一轮，标记已重置：%s", label))
        end
        if self.RefreshRollBadges then self:RefreshRollBadges() end
    end
end

--------------------------------------------------------------
-- 从 SimulationCraft 存档补历史投币记录
--   （游戏没有跨登录的查询接口，这是唯一能"回溯"的途径）
--------------------------------------------------------------
function addon:ImportSimcBonusRolls()
    local simc = _G.SimulationCraftDB
    local charName = (UnitName and UnitName("player")) or ""
    local realm = (GetRealmName and GetRealmName()) or ""
    local data = simc and simc.char and simc.char[charName .. " - " .. realm]
    local rolls = data and data.bonusRolls

    if type(rolls) ~= "table" or #rolls == 0 then
        print("|cff00ccff[大饼博士]|r " .. (L["ROLL_SIMC_NONE"] or "没有找到 SimulationCraft 的投币记录"))
        return 0
    end

    local added = 0
    for _, roll in ipairs(rolls) do
        local itemID = (type(roll) == "table") and (roll.itemId or roll.itemID) or nil
        if itemID then
            if self:RecordRollItem(itemID, "simc") then added = added + 1 end
        end
    end

    print("|cff00ccff[大饼博士]|r " ..
        string.format(L["ROLL_SIMC_IMPORT"] or "已从 SimulationCraft 导入 %d 条投币记录", added))
    if self.RefreshRollBadges then self:RefreshRollBadges() end
    return added
end

--------------------------------------------------------------
-- 事件
--------------------------------------------------------------
local frame

local function ItemIDFromLink(link)
    if type(link) ~= "string" or link == "" then return nil end
    if addon.IsSecret and addon.IsSecret(link) then return nil end
    local id = link:match("item:(%d+)")
    return id and tonumber(id) or nil
end

-- 投币结果：唯一权威来源。itemLink 不是装备（金币 / 货币）时自动忽略。
local function HandleBonusRollResult(_, typeIdentifier, itemLink, quantity, specID, sex,
    personalLootToast, currencyID)
    if type(currencyID) == "number" and currencyID > 0 and addon.db then
        addon.db.rollCurrencyID = currencyID
    end

    local itemID = ItemIDFromLink(itemLink)
    if itemID then
        addon:OnBonusRollItem(itemID)
    end
end

function addon:InitRollHistory()
    EnsureStore()

    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", function(_, event, ...)
            if event == "BONUS_ROLL_RESULT" then
                HandleBonusRollResult(_, ...)
            elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_EQUIPMENT_CHANGED"
                or event == "PLAYER_ENTERING_WORLD" then
                RefreshOwned()
            end
        end)
    end

    -- 事件名在极端情况下可能不存在，逐个 pcall 注册
    for _, event in ipairs({
        "BONUS_ROLL_RESULT",
        "BAG_UPDATE_DELAYED",
        "PLAYER_EQUIPMENT_CHANGED",
        "PLAYER_ENTERING_WORLD",
    }) do
        pcall(frame.RegisterEvent, frame, event)
    end
end

--------------------------------------------------------------
-- 刷新角标：重绘当前页签
--------------------------------------------------------------
function addon:RefreshRollBadges()
    if not addon.mainFrame or not addon.mainFrame:IsShown() then return end
    local tab = addon.mainFrame.activeTab
    if not tab then return end
    addon:SelectTab(tab)
end

--------------------------------------------------------------
-- 工具提示用的一行池进度
--------------------------------------------------------------
function addon:GetRollPoolTooltipLine(itemID)
    local poolID = self:GetRollPoolForItem(itemID)
    if not poolID then return nil end

    local used, total = self:GetRollPoolProgress(poolID)
    if total <= 0 then return nil end

    if self:HasRolledItem(itemID) then
        return string.format(L["ROLL_POOL_USED"] or "ROLL 币池：已获得 %d / %d（这件已拿过）", used, total)
    end
    return string.format(L["ROLL_POOL_LINE"] or "ROLL 币池：已获得 %d / %d", used, total)
end

--------------------------------------------------------------
-- 调试输出（/dl roll）
--------------------------------------------------------------
function addon:PrintRollHistory()
    local db = self.db or {}
    local history = db.rollHistory or {}
    local pools = db.rollPools or {}

    local itemCount = 0
    for _ in pairs(history) do itemCount = itemCount + 1 end

    local poolIDs = {}
    for poolID, items in pairs(pools) do
        if type(items) == "table" and next(items) ~= nil then
            poolIDs[#poolIDs + 1] = poolID
        end
    end
    table.sort(poolIDs)

    print(string.format("|cff00ccff[大饼博士]|r ROLL 币池：%d 个池 / %d 件（货币 ID: %s）",
        #poolIDs, itemCount, tostring(db.rollCurrencyID or "未知")))

    if itemCount == 0 then
        print("  还没有记录。投币出结果后会自动写入；也可 Ctrl+右键 手动标记，"
            .. "或 /dl roll import 从 SimulationCraft 补历史。")
        return
    end

    for _, poolID in ipairs(poolIDs) do
        local used, total = self:GetRollPoolProgress(poolID)
        print(string.format("  %s（池 %s）  %d / %d",
            self:GetRollPoolLabel(poolID), tostring(poolID), used, total))

        local shown = 0
        for itemID in pairs(pools[poolID]) do
            if shown >= 6 then
                print("      ……")
                break
            end
            shown = shown + 1
            local name = (addon.ResolveItemName and addon.ResolveItemName(itemID)) or tostring(itemID)
            print(string.format("      - %s (#%d)", name, itemID))
        end
    end

    -- 没归到池里的历史记录（手动标记 / 旧版本数据）
    local orphans = 0
    for itemID, rec in pairs(history) do
        local pid = type(rec) == "table" and rec.pool
        if not pid or not pools[pid] then orphans = orphans + 1 end
    end
    if orphans > 0 then
        print(string.format("  未归池的记录: %d 件（旧版数据，仍会显示骰子）", orphans))
    end
end
