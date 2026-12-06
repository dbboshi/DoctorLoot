--------------------------------------------------------------
-- DoctorLoot  SpecLoot.lua
--   给每件装备打"专精标记"——数据来源就是冒险指南（副本手册）
--   里各专精真正能看到的那份掉落清单。
--
--   为什么不继续用"主属性推断"：
--     主属性只能回答"这件装备这个专精吃不吃"，
--     而饰品 / 戒指 / 披风没有主属性、武器还牵扯熟练度；
--     更致命的是"属性表没读到"时只能放行 ——
--     结果就是德鲁伊守护(敏捷) 和 恢复(智力) 的列表一模一样。
--     副本手册本身就按专精给出掉落（DPS / 治疗 / 坦克 各一份），
--     这是唯一的权威口径，照抄一份存到本地，筛选就是纯查表。
--
--   做法：
--     EJ_SetLootFilter(classID, specID)  →  手册只显示该专精的掉落
--     扫 8 个大秘境 + 3 个团本的每个首领 →  收集 itemID
--     记录成位掩码：第 N 位 = 第 N 个专精能拿到这件
--   一个游戏版本只扫一次；运行时完全本地查表，不再碰副本手册。
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

-- 存档格式：口径变了就 +1，旧表自动作废重扫
addon.SPEC_LOOT_FORMAT = 1

local MAX_LOOT_PER_ENCOUNTER = 240
local MAX_ENCOUNTERS          = 60
local MAX_SPEC_BITS           = 48      -- double 精确整数上限，实际 40 左右

local MPLUS_DIFFICULTY = (Enum and Enum.Difficulty and Enum.Difficulty.MythicKeystone) or 23
local RAID_DIFFICULTY  = (Enum and Enum.Difficulty and Enum.Difficulty.Mythic) or 16

local GetLootInfoByIndex = (C_EncounterJournal and C_EncounterJournal.GetLootInfoByIndex)
                        or GetLootInfoByIndex

--------------------------------------------------------------
-- 专精表：顺序固定（职业 1..13 × 该职业的专精顺序）
--   位掩码靠这个顺序算，所以存档里要存一份 specID 清单做校验；
--   对不上（换了版本 / 增删专精）就整张表作废重扫。
--------------------------------------------------------------
function addon.BuildSpecTable()
    if addon.SPEC_ORDER and #addon.SPEC_ORDER > 0 then return addon.SPEC_ORDER end

    local order, bits, byClass, names = {}, {}, {}, {}
    local n = 0
    local classCount = 13
    if type(GetNumClasses) == "function" then
        local ok, v = pcall(GetNumClasses)
        if ok and type(v) == "number" and v > 0 then classCount = v end
    end

    for classID = 1, classCount do
        byClass[classID] = {}
        local numSpecs = 0
        if type(GetNumSpecializationsForClassID) == "function" then
            local ok, v = pcall(GetNumSpecializationsForClassID, classID)
            if ok and type(v) == "number" then numSpecs = v end
        end
        for i = 1, numSpecs do
            local specID, specName
            if type(GetSpecializationInfoForClassID) == "function" then
                local ok, s, nm = pcall(GetSpecializationInfoForClassID, classID, i)
                if ok and type(s) == "number" and s > 0 then
                    specID = s
                    if type(nm) == "string" and nm ~= "" then specName = nm end
                end
            end
            if specID and not bits[specID] and n < MAX_SPEC_BITS then
                n = n + 1
                order[n] = { specID = specID, classID = classID, name = specName }
                bits[specID] = 2 ^ (n - 1)
                byClass[classID][#byClass[classID] + 1] = specID
                names[specID] = specName
            end
        end
    end

    addon.SPEC_ORDER    = order
    addon.SPEC_BIT      = bits
    addon.SPEC_BY_CLASS = byClass
    addon.SPEC_NAMES    = names
    return order
end

local function PopCount(mask)
    local n = 0
    while mask > 0 do
        if mask % 2 == 1 then n = n + 1 end
        mask = math.floor(mask / 2)
    end
    return n
end
addon.PopCountMask = PopCount

--------------------------------------------------------------
-- 查表：这件装备被哪些专精标记过
--   返回 nil = 本版本没扫到（新装备 / 扫描失败）→ 调用方退回旧判定
--------------------------------------------------------------
function addon.GetSpecLootMask(itemID)
    if not itemID then return nil end
    local db = addon.db
    if type(db) ~= "table" then return nil end
    local store = db.specLoot
    if type(store) ~= "table" or store.valid == false then return nil end
    local bits = store.bits
    if type(bits) ~= "table" then return nil end
    local m = bits[itemID]
    if type(m) ~= "number" or m <= 0 then return nil end
    return m
end

-- 该职业有没有任何一个专精能拿（用于"全部专精"选项）
function addon.MaskHasAnySpecOfClass(mask, classID)
    if not mask or mask <= 0 then return false end
    local list = addon.SPEC_BY_CLASS and addon.SPEC_BY_CLASS[classID]
    if not list or #list == 0 then return true end   -- 不认识的职业：放行
    for _, specID in ipairs(list) do
        local bit = addon.SPEC_BIT[specID]
        if bit and math.floor(mask / bit) % 2 == 1 then return true end
    end
    return false
end

--------------------------------------------------------------
-- 存档是否可用
--------------------------------------------------------------
function addon:SpecLootFresh()
    local db = self.db
    if type(db) ~= "table" then return false end
    local store = db.specLoot
    if type(store) ~= "table" or type(store.bits) ~= "table" then return false end
    if store.valid == false then return false end
    if store.ver ~= addon.SPEC_LOOT_FORMAT then return false end
    if store.addonVer ~= addon.version then return false end
    if store.stamp ~= addon.GetGameStamp() then return false end

    local order = addon.BuildSpecTable()
    if #order == 0 then return false end
    if type(store.order) ~= "table" or #store.order ~= #order then return false end
    for i = 1, #order do
        if store.order[i] ~= order[i].specID then return false end
    end
    if next(store.bits) == nil then return false end
    return true
end

--------------------------------------------------------------
-- 扫描目标：8 个大秘境（史诗钥石）+ 3 个团本（史诗）
--------------------------------------------------------------
function addon:BuildSpecScanTargets()
    local targets = {}

    for _, dg in ipairs(addon.SEASON_DUNGEONS or {}) do
        if dg.journalID then
            targets[#targets + 1] = {
                journalID  = dg.journalID,
                difficulty = MPLUS_DIFFICULTY,
                name       = dg.name,
                isRaid     = false,
            }
        end
    end

    for _, raid in ipairs(addon.CURRENT_RAIDS or {}) do
        if raid.journalID then
            targets[#targets + 1] = {
                journalID  = raid.journalID,
                difficulty = RAID_DIFFICULTY,
                name       = tostring(raid.journalID),
                isRaid     = true,
            }
        end
    end

    return targets
end

--------------------------------------------------------------
-- 单个副本：把"当前筛选下的全部掉落 itemID"塞进 out
--   返回读到的条目数（0 = 这个本没数据 / 选不中）
--------------------------------------------------------------
local function CollectLootIDs(target, out)
    if not addon.SelectJournalInstance(target.journalID) then return 0 end

    addon.SafeCall(EJ_SetDifficulty, target.difficulty)

    local read = 0
    for idx = 1, MAX_ENCOUNTERS do
        local name, _, encID = addon.SafeCall(EJ_GetEncounterInfoByIndex, idx, target.journalID)
        if not name then break end
        if encID then
            addon.SafeCall(EJ_SelectEncounter, encID)
            local missStreak = 0
            for lootIdx = 1, MAX_LOOT_PER_ENCOUNTER do
                if type(GetLootInfoByIndex) ~= "function" then break end
                local ok, info = pcall(GetLootInfoByIndex, lootIdx)
                if not ok then break end
                if type(info) ~= "table" or not info.itemID then
                    -- 容忍列表里的空洞（读到一条就 break 会漏掉后面的装备，
                    -- 套装兑换物往往就排在这些位置后面）
                    missStreak = missStreak + 1
                    if missStreak >= (addon.LOOT_INDEX_MISS_TOLERANCE or 8) then break end
                else
                    missStreak = 0
                    local itemID = info.itemID
                    if not addon.IsSecret(itemID) then
                        out[itemID] = true
                        read = read + 1
                    end
                end
            end
        end
    end
    return read
end

--------------------------------------------------------------
-- 设置战利品筛选（兼容不同客户端的签名）
--   主流版本是 EJ_SetLootFilter(classID, specID)；
--   万一某个版本只吃 specID，用 EJ_GetLootFilter 读回来校验一次，
--   对不上就改用单参数形式，并把正确的形式记下来。
--------------------------------------------------------------
local function ApplyLootFilter(classID, specID)
    if addon._ejFilterForm == 2 then
        pcall(EJ_SetLootFilter, specID)
        return
    end

    pcall(EJ_SetLootFilter, classID, specID)
    if addon._ejFilterForm == 1 then return end
    if type(EJ_GetLootFilter) ~= "function" then return end

    local ok, c, s = pcall(EJ_GetLootFilter)
    if not ok then return end
    if c == classID and s == specID then
        addon._ejFilterForm = 1
        return
    end

    -- 双参数没生效：试单参数
    pcall(EJ_SetLootFilter, specID)
    local ok2, _, s2 = pcall(EJ_GetLootFilter)
    if ok2 and s2 == specID then addon._ejFilterForm = 2 end
end

--------------------------------------------------------------
-- 主扫描：分帧跑，避免登录时卡成一帧
--   每个"帧单位" = 一个专精 × 一个副本
--------------------------------------------------------------
function addon:StartSpecLootScan(force)
    if self.specScanRunning then return end
    if not force and self:SpecLootFresh() then return end
    if type(EJ_SetLootFilter) ~= "function" then
        -- 没有战利品筛选接口：直接放弃，走主属性推断的老路
        self.specLootUnsupported = true
        return
    end

    local order = addon.BuildSpecTable()
    if #order == 0 then return end

    local targets = self:BuildSpecScanTargets()
    if #targets == 0 then return end

    self.specScanRunning = true
    self.specScanProgress = 0
    self.specScanIncomplete = false
    self.specScanFailed = false

    -- 保存手工的筛选状态，扫完还回去（冒险指南开着也不会停在中间态）
    local savedClass, savedSpec = 0, 0
    do
        if type(EJ_GetLootFilter) == "function" then
            local ok, c, s = pcall(EJ_GetLootFilter)
            if ok then savedClass, savedSpec = c or 0, s or 0 end
        end
    end

    self:BeginEJQuiet()

    local bits = {}
    local perSpec = {}          -- 当前专精的 itemID 集合
    local specCounts = {}       -- 每个专精各看到几件（自检用）
    local unionCount, exclusive, multiCount = 0, 0, 0
    local unitsPerFrame = 3
    local si, ti = 1, 1

    local function Restore()
        ApplyLootFilter(savedClass or 0, savedSpec or 0)
        addon.specScanRunning = false
        if addon.EndEJQuiet then addon:EndEJQuiet() end
    end

    local function Commit()
        -- 自检：过滤真的生效时，一定存在"只有一个专精能拿"的装备
        --   （智力皮甲只属于奶德/鸟德、敏捷饰品只属于物理系……）
        --   一件都没有 = EJ_SetLootFilter 没起作用，此时绝不能拿这张表
        --   去筛选（否则全放行，比老方案还糟）。
        for _, m in pairs(bits) do
            local c = PopCount(m)
            if c == 1 then
                exclusive = exclusive + 1
            elseif c > 1 then
                multiCount = multiCount + 1
            end
        end

        -- 判据 ①：只要"各专精看到的集合不是完全相同"，过滤就是生效的。
        --   （最直观的反例：所有专精都看到全部装备 → 每个 count 都 == 并集大小）
        local valid = (unionCount > 0)
        if valid then
            local allEqual = true
            for i = 1, #order do
                if (specCounts[i] or 0) ~= unionCount then allEqual = false; break end
            end
            if allEqual then valid = false end
        end

        -- 判据 ②：各专精读到的件数应在同一量级。某个专精几乎没有数据
        --   = 扫它的时候手册还没下发（或选不中本），这张表会误杀该专精。
        if valid then
            local sum = 0
            for i = 1, #order do sum = sum + (specCounts[i] or 0) end
            local avg = sum / #order
            for i = 1, #order do
                if (specCounts[i] or 0) < avg * 0.3 then
                    valid = false
                    self.specScanIncomplete = true
                    break
                end
            end
        end
        local db = addon.db
        -- 数据不全时不要冲掉上一份有效的表（否则一次"手册没就绪"就把专精筛选打回原形）
        local keepOld = (not valid) and self.specScanIncomplete
            and type(db) == "table"
            and type(db.specLoot) == "table"
            and db.specLoot.valid ~= false
            and db.specLoot.stamp == addon.GetGameStamp()

        if type(db) == "table" and not keepOld then
            db.specLoot = {
                ver      = addon.SPEC_LOOT_FORMAT,
                addonVer = addon.version,    -- 插件版本变了就重扫（专精位定义可能改了）
                stamp    = addon.GetGameStamp(),
                time  = time(),
                order = (function()
                    local t = {}
                    for i = 1, #order do t[i] = order[i].specID end
                    return t
                end)(),
                bits     = bits,
                valid    = valid,
                total    = unionCount,
                exclusive = exclusive,
                shared   = multiCount,
            }
        end

        if valid then
            print(string.format(
                addon.PREFIX .. (L["SPEC_SCAN_DONE"]
                    or "专精掉落标记完成：%d 个专精 / %d 件装备（单专精专属 %d 件 / 多专精共用 %d 件）"),
                #order, unionCount, exclusive, multiCount))
        elseif self.specScanIncomplete then
            -- 数据不全（不是接口不生效）：稍后重试，期间继续用主属性推断
            self.specScanFailed = true
            print(addon.PREFIX .. (L["SPEC_SCAN_INCOMPLETE"]
                or "专精标记不完整：部分专精没读到掉落（冒险指南还在加载），稍后自动重试"))
        else
            print(addon.PREFIX .. (L["SPEC_SCAN_INVALID"]
                or "专精掉落标记无效：冒险指南没有按专精过滤，已退回主属性推断"))
        end

        if addon.ApplyClassFilter then addon:ApplyClassFilter() end
        if addon.RefreshAllTabs then addon:RefreshAllTabs() end
    end

    local RunUnits

    local function Step()
        if not addon.specScanRunning then return end

        -- 单帧出错也要把手册状态还回去，否则 specScanRunning 会一直挂着，
        -- 之后所有扫描（全量 / 团本）都会被堵住。
        local ok, err = pcall(RunUnits)
        if not ok then
            Restore()
            addon.specScanFailed = true
            print(addon.PREFIX .. string.format(
                L["SPEC_SCAN_ERROR"] or "专精标记扫描出错：%s", tostring(err)))
        end
    end

    RunUnits = function()
        local processed = 0
        while processed < unitsPerFrame do
            if si > #order then
                Restore()
                Commit()
                return
            end

            local spec   = order[si]
            local target = targets[ti]

            if ti == 1 then
                -- 换专精：先设筛选。手册的数据是按筛选条件实时给出的，
                -- 但为了保险，紧跟一次"重新选中"把掉落列表刷一遍。
                ApplyLootFilter(spec.classID, spec.specID)
                addon.SafeCall(EJ_SelectInstance, target.journalID)
                perSpec[si] = {}
            end

            local got = perSpec[si]
            CollectLootIDs(target, got)

            ti = ti + 1
            if ti > #targets then
                -- 这个专精扫完了：合并进总位图
                ti = 1
                local bit = addon.SPEC_BIT[spec.specID] or 0
                local count = 0
                for itemID in pairs(got) do
                    count = count + 1
                    if bits[itemID] == nil then unionCount = unionCount + 1 end
                    bits[itemID] = (bits[itemID] or 0) + bit
                end
                perSpec[si] = nil
                specCounts[si] = count
                self.specScanProgress = si
                si = si + 1

                if count == 0 then
                    -- 一个本都读不到（手册没就绪）：本轮作废，别再往下跑
                    Restore()
                    self.specScanFailed = true
                    print(addon.PREFIX .. (L["SPEC_SCAN_FAILED"]
                        or "专精掉落扫描失败：冒险指南还没有数据，稍后会自动重试"))
                    return
                end
            end
            processed = processed + 1
        end

        C_Timer.After(0, Step)
    end

    C_Timer.After(0, function()
        -- 每 8 个专精提示一次，不刷屏
        local lastTick = 0
        local function Ticker()
            if not addon.specScanRunning then return end
            local done = addon.specScanProgress or 0
            if done > 0 and done % 8 == 0 and done ~= lastTick then
                lastTick = done
                print(string.format(addon.PREFIX ..
                    (L["SPEC_SCAN_PROGRESS"] or "正在标记专精掉落… %d / %d"),
                    done, #order))
            end
            if done < #order then C_Timer.After(1, Ticker) end
        end
        C_Timer.After(1, Ticker)
        Step()
    end)
end

--------------------------------------------------------------
-- 统计（/dl debug 用）
--------------------------------------------------------------
function addon:SpecLootStats()
    local db = self.db
    local store = type(db) == "table" and db.specLoot or nil
    if type(store) ~= "table" then return 0, 0, 0, false end
    local n, ex = 0, 0
    for _, mask in pairs(store.bits or {}) do
        n = n + 1
        if PopCount(mask) == 1 then ex = ex + 1 end
    end
    return n, ex, store.total or n, (store.valid ~= false)
end

--------------------------------------------------------------
-- 某件装备能吃它的专精名字（提示用，最多 4 个）
--------------------------------------------------------------
function addon:GetSpecNamesForItem(itemID)
    local mask = addon.GetSpecLootMask(itemID)
    if not mask then return nil end
    local names, truncated = {}, false
    local total = PopCount(mask)
    for _, s in ipairs(addon.SPEC_ORDER or {}) do
        local bit = addon.SPEC_BIT[s.specID]
        if bit and math.floor(mask / bit) % 2 == 1 then
            if #names >= 4 then truncated = true; break end
            names[#names + 1] = s.name or tostring(s.specID)
        end
    end
    if truncated then names[#names + 1] = "…(" .. tostring(total) .. ")" end
    return names
end
