--------------------------------------------------------------
-- DoctorLoot  ItemDB.lua
--   ① 本地"职业 / 专精可用性"判定
--      —— 再也不碰副本手册（EJ）的筛选状态，所以不会和冒险指南联动
--   ② 版本化装备池
--      —— 一个游戏版本只抓一次数据，存进账号存档；
--         小版本更新后自动重建一次，也可手动刷新
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local GetItemInstant = addon.GetItemInfoInstant
local GetItemStats   = addon.GetItemStats

--------------------------------------------------------------
-- 装备类型 → 可装备职业
--------------------------------------------------------------
-- 护甲子类型（item subclassID）
local ARMOR_BY_SUBCLASS = {
    [1] = "CLOTH",
    [2] = "LEATHER",
    [3] = "MAIL",
    [4] = "PLATE",
    [6] = "SHIELD",
}

-- 武器子类型（item subclassID）
local WEAPON_BY_SUBCLASS = {
    [0]  = "AXE_1H",   [1]  = "AXE_2H",
    [2]  = "BOW",      [3]  = "GUN",
    [4]  = "MACE_1H",  [5]  = "MACE_2H",
    [6]  = "POLEARM",  [7]  = "SWORD_1H",
    [8]  = "SWORD_2H", [9]  = "WARGLAIVE",
    [10] = "STAFF",    [13] = "FIST",
    [15] = "DAGGER",   [16] = "THROWN",
    [18] = "CROSSBOW", [19] = "WAND",
}

-- 职业档案：护甲类型 / 可用的主属性 / 可用的武器类型
addon.CLASS_PROFILES = {
    [1]  = { armor = "PLATE",   stats = { "STRENGTH" },
             weapons = { "AXE_1H","AXE_2H","MACE_1H","MACE_2H","SWORD_1H","SWORD_2H","POLEARM","FIST","SHIELD" } },
    [2]  = { armor = "PLATE",   stats = { "STRENGTH","INTELLECT" },
             weapons = { "MACE_1H","MACE_2H","SWORD_1H","SWORD_2H","POLEARM","SHIELD" } },
    [3]  = { armor = "MAIL",    stats = { "AGILITY" },
             weapons = { "AXE_1H","AXE_2H","SWORD_1H","SWORD_2H","POLEARM","STAFF","DAGGER","FIST","BOW","GUN","CROSSBOW" } },
    [4]  = { armor = "LEATHER", stats = { "AGILITY" },
             weapons = { "DAGGER","SWORD_1H","MACE_1H","AXE_1H","FIST" } },
    [5]  = { armor = "CLOTH",   stats = { "INTELLECT" },
             weapons = { "STAFF","MACE_1H","DAGGER","WAND" } },
    [6]  = { armor = "PLATE",   stats = { "STRENGTH" },
             weapons = { "AXE_1H","AXE_2H","SWORD_1H","SWORD_2H","POLEARM" } },
    [7]  = { armor = "MAIL",    stats = { "AGILITY","INTELLECT" },
             weapons = { "AXE_1H","MACE_1H","MACE_2H","STAFF","DAGGER","FIST","SHIELD" } },
    [8]  = { armor = "CLOTH",   stats = { "INTELLECT" },
             weapons = { "STAFF","SWORD_1H","DAGGER","WAND" } },
    [9]  = { armor = "CLOTH",   stats = { "INTELLECT" },
             weapons = { "STAFF","SWORD_1H","DAGGER","WAND" } },
    [10] = { armor = "LEATHER", stats = { "AGILITY","INTELLECT" },
             weapons = { "STAFF","POLEARM","SWORD_1H","MACE_1H","AXE_1H","FIST" } },
    [11] = { armor = "LEATHER", stats = { "AGILITY","INTELLECT" },
             weapons = { "STAFF","MACE_1H","MACE_2H","POLEARM","DAGGER","FIST" } },
    [12] = { armor = "LEATHER", stats = { "AGILITY" },
             weapons = { "SWORD_1H","AXE_1H","FIST","WARGLAIVE" } },
    [13] = { armor = "MAIL",    stats = { "INTELLECT" },
             weapons = { "DAGGER","MACE_1H","SWORD_1H","STAFF" } },
}

-- 专精 → 主属性（用于"选了专精就只留这件专精能吃的主属性装备"）
addon.SPEC_PRIMARY_STAT = {
    [71]  = "STRENGTH",  [72]  = "STRENGTH",  [73]  = "STRENGTH",   -- 战士
    [65]  = "INTELLECT", [66]  = "STRENGTH",  [70]  = "STRENGTH",   -- 圣骑士
    [253] = "AGILITY",   [254] = "AGILITY",   [255] = "AGILITY",    -- 猎人
    [259] = "AGILITY",   [260] = "AGILITY",   [261] = "AGILITY",    -- 潜行者
    [256] = "INTELLECT", [257] = "INTELLECT", [258] = "INTELLECT",  -- 牧师
    [250] = "STRENGTH",  [251] = "STRENGTH",  [252] = "STRENGTH",   -- 死亡骑士
    [262] = "INTELLECT", [263] = "AGILITY",   [264] = "INTELLECT",  -- 萨满
    [62]  = "INTELLECT", [63]  = "INTELLECT", [64]  = "INTELLECT",  -- 法师
    [265] = "INTELLECT", [266] = "INTELLECT", [267] = "INTELLECT",  -- 术士
    [268] = "AGILITY",   [269] = "INTELLECT", [270] = "AGILITY",    -- 武僧
    [102] = "INTELLECT", [103] = "AGILITY",   [104] = "AGILITY",    -- 德鲁伊
    [105] = "INTELLECT",
    [577] = "AGILITY",   [581] = "AGILITY",   [1480] = "AGILITY",   -- 恶魔猎手
    [1467] = "INTELLECT",[1468] = "INTELLECT",[1473] = "INTELLECT", -- 龙希尔
}

local CLASS_COUNT = 13
local ALL_CLASSES  = 8191   -- 2^13 - 1，全部职业

--------------------------------------------------------------
-- 哪些部位"必然有主属性"
--   护甲八件 + 武器 + 盾/副手一定有力量/敏捷/智力之一；
--   项链 / 戒指 / 饰品 / 披风 允许没有（人人可用）。
--   作用：属性表没读到时，绝不能把胸甲当成"无主属性"放行 ——
--   那会让德鲁伊守护(敏捷) / 恢复(智力) 的列表完全一样。
--------------------------------------------------------------
local SLOT_REQUIRES_PRIMARY = {
    HEAD = true, SHOULDER = true, CHEST = true, WRIST = true,
    HANDS = true, WAIST = true, LEGS = true, FEET = true,
    WEAPON = true, OFFHAND = true,
}

local EQUIPLOC_REQUIRES_PRIMARY = {
    INVTYPE_HEAD = true, INVTYPE_SHOULDER = true, INVTYPE_CHEST = true, INVTYPE_ROBE = true,
    INVTYPE_WRIST = true, INVTYPE_HAND = true, INVTYPE_WAIST = true, INVTYPE_LEGS = true,
    INVTYPE_FEET = true,
    INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true,
    INVTYPE_WEAPONOFFHAND = true, INVTYPE_HOLDABLE = true, INVTYPE_SHIELD = true,
    INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true,
}

function addon.SlotRequiresPrimary(slotKey)
    return slotKey ~= nil and SLOT_REQUIRES_PRIMARY[slotKey] == true
end

local function HasClass(mask, classID)
    if not mask or not classID then return true end
    if mask == 0 then return true end
    local bit = 2 ^ (classID - 1)
    return math.floor(mask / bit) % 2 == 1
end
addon.HasClassBit = HasClass

--------------------------------------------------------------
-- 单件装备的职业兼容性
--   返回：classMask（位掩码）, primaryStat（"STRENGTH"/"AGILITY"/"INTELLECT"/nil）,
--         known（true = 属性表真的读到了；此时 pri 为 nil 才表示"确实没有主属性"）
--
--   known 是整个专精筛选的地基：
--     · 属性表读不到（物品库冷启动 / 新装备还没下发）→ known=false，
--       条目"不参与"主属性筛选（宁可多显示），并且**不缓存**，下次再算；
--     · 属性表读到了但没有任何主属性，且部位是护甲/武器 → 说明这是异常数据
--       （护甲不可能没有主属性），同样算 known=false，绝不判成"无主属性"；
--     · 只有项链/戒指/饰品/披风这类部位，pri=nil 才是"真的没有"。
--   老实现用"物品名取到没有"当 known 的判据：名字缓存了、属性表却读不出来时，
--   pri 的 nil 被当成"无主属性"，于是这件装备对所有专精放行 ——
--   德鲁伊守护(敏捷) / 恢复(智力) 切换列表一模一样，就是这么来的。
--------------------------------------------------------------
local compatCache = {}

function addon.GetItemClassCompat(itemID, itemLink)
    if not itemID then return 0, nil, false end
    local cached = compatCache[itemID]
    if cached then return cached.mask, cached.pri, cached.known end

    local mask, pri = 0, nil

    local ok, _, itemType, _, equipLoc, _, classID, subclassID = pcall(GetItemInstant, itemID)
    if not ok or addon.IsSecret(classID) then
        return 0, nil, false     -- 数据还没到位：调用方按"全部职业可用"处理
    end

    local armorType, weaponType
    if classID == 4 then
        armorType = ARMOR_BY_SUBCLASS[subclassID]
    elseif classID == 2 then
        weaponType = WEAPON_BY_SUBCLASS[subclassID]
    end
    -- 项链 / 戒指 / 饰品 / 披风 / 副手：子类型为 0，armorType 为 nil → 人人可用

    -- 主属性：读属性表。
    --   优先用调用方给的链接（副本手册链接带完整 bonus 上下文，
    --   物品本身还没进本地缓存时也能解析），其次 GetItemInfo 的链接，
    --   最后才是 "item:ID" 与裸 itemID。
    local statsTable
    if type(GetItemStats) == "function" then
        local candidates = {}
        if type(itemLink) == "string" and itemLink ~= "" and not addon.IsSecret(itemLink) then
            candidates[#candidates + 1] = itemLink
        end
        local okL, _, fullLink = pcall(addon.GetItemInfo, itemID)
        if okL and type(fullLink) == "string" and fullLink ~= "" and not addon.IsSecret(fullLink) then
            candidates[#candidates + 1] = fullLink
        end
        candidates[#candidates + 1] = "item:" .. tostring(itemID)
        candidates[#candidates + 1] = itemID

        for _, arg in ipairs(candidates) do
            local ok2, t = pcall(GetItemStats, arg)
            if ok2 and type(t) == "table" and next(t) ~= nil then
                statsTable = t
                break
            end
        end
    end
    if statsTable then
        if type(statsTable["ITEM_MOD_INTELLECT"]) == "number" then
            pri = "INTELLECT"
        elseif type(statsTable["ITEM_MOD_AGILITY"]) == "number" then
            pri = "AGILITY"
        elseif type(statsTable["ITEM_MOD_STRENGTH"]) == "number" then
            pri = "STRENGTH"
        end
    end

    for cid = 1, CLASS_COUNT do
        local profile = addon.CLASS_PROFILES[cid]
        if profile then
            local usable = true
            if armorType == "SHIELD" then
                usable = false
                for _, w in ipairs(profile.weapons) do
                    if w == "SHIELD" then usable = true; break end
                end
            elseif armorType then
                usable = (armorType == profile.armor)
            elseif weaponType then
                usable = false
                for _, w in ipairs(profile.weapons) do
                    if w == weaponType then usable = true; break end
                end
            end
            if usable then
                mask = mask + 2 ^ (cid - 1)
            end
        end
    end

    if mask == 0 then mask = ALL_CLASSES end   -- 判不出来就放行，别把装备藏起来

    -- known = 属性表真的读到了
    local known = (statsTable ~= nil)
    -- 护甲 / 武器不可能没有主属性：读不到就是"没读到"，不是"没有"
    if known and pri == nil and equipLoc and EQUIPLOC_REQUIRES_PRIMARY[equipLoc] then
        known = false
    end

    if known then
        compatCache[itemID] = { mask = mask, pri = pri, known = true }
    end
    return mask, pri, known
end

function addon.ClearClassCompatCache()
    compatCache = {}
end

--------------------------------------------------------------
-- 条目是否属于当前选择的职业 / 专精
--   ① 专精标记（SpecLoot.lua 从副本手册抄下来的真实掉落清单）
--      —— 有标记就完全以它为准，这是唯一能真正区分"同职业不同专精"的口径
--   ② 没有标记时退回：甲种 / 武器类型 → 职业掩码（clsMask）
--   ③ 再退：主属性（力量/敏捷/智力）→ 专精
--------------------------------------------------------------
function addon.EntryUsableForClass(entry, classID, specID)
    if not classID or classID == 0 then return true end

    -- ⓪ 兑换后的套装部件：一套一职业，职业由静态表钉死。
    --    套装对所有专精通用（同职业任何专精都能用），所以只按职业掩码判定，
    --    不再走"专精标记 / 主属性"两条路 —— 否则皮甲职业之间会互相串。
    if entry.isTierPiece then
        local mask = entry.clsMask
        if mask and mask ~= 0 then return HasClass(mask, classID) end
        return true
    end

    -- ① 专精标记
    if entry.itemID and addon.GetSpecLootMask then
        local smask = addon.GetSpecLootMask(entry.itemID)
        if smask then
            if specID and specID ~= 0 then
                local bit = addon.SPEC_BIT and addon.SPEC_BIT[specID]
                if bit then
                    return math.floor(smask / bit) % 2 == 1
                end
            end
            -- "全部专精" / 不认识的专精：这个职业只要有一系能拿就显示
            return addon.MaskHasAnySpecOfClass(smask, classID)
        end
    end

    -- ② 职业掩码
    local mask = entry.clsMask
    if mask and mask ~= 0 and not HasClass(mask, classID) then
        return false
    end

    local pri = entry.pri
    if pri and pri ~= "" then
        local allowed
        local profile = addon.CLASS_PROFILES[classID]
        if specID and specID ~= 0 then
            local s = addon.SPEC_PRIMARY_STAT[specID]
            if s then allowed = { [s] = true } end
        end
        if not allowed and profile then
            allowed = {}
            for _, s in ipairs(profile.stats) do allowed[s] = true end
        end
        if allowed and not allowed[pri] then
            return false
        end
    end

    return true
end

--------------------------------------------------------------
-- 版本化装备池
--   存档结构：
--     DoctorLootDB.itemPool = {
--         stamp = { build = "12.1.5|120105", ver = 5, time = 1763..., n = 1812 },
--         items = { [itemID] = { ... 紧凑字段 ... } },
--     }
--------------------------------------------------------------
--   v4: 修正 pr/pv（主属性"未知"不再被写成"没有"），旧池子必须重建一次
--   v5: 池子收敛到"当前版本关注范围"（8 个大秘境 + 3 个团本），
--       旧池子含全部资料片团本，必须重建把它清掉
--   v6: 主属性判定改用"属性表是否读到"，并修掉"护甲没有主属性"的错误记录
--       （v5 及以前的存档里，这类条目会让专精筛选完全失效）—— 必须重建
--   v7: ① 收进团队副本的套装兑换物（tk）；② 记下首领在手册里的序号（bx），
--       首领顺序不再按 encounterID 猜 —— 必须重建一次
--   v8: 补进"兑换物换出来的成品套装部件"（EJ 掉落表里没有这些 itemID）。
--       旧池子只有代币，没有部件，必须重建一次
--   v9: 套装部件补记 isTierPiece（tp），并修掉图标错位（v8 存的是 classID=4，
--       显示成纯绿方块）、职业掩码被甲种覆盖（德鲁伊下串出盗贼套装）—— 必须重建
--   v10: 戳记里加上"抓取时的插件版本"（addonVer）。插件更新后本地分类逻辑
--       可能变了（甲种 / 套装 / 首领顺序…），旧数据必须重抓才不会和代码打架
--   v11: 套装成品部件改按"神话 6/6"口径展示（219 → 334）。旧池子里存的是
--       基础装等的属性/装等，必须重建；不重建也会被 AutoFill 纠正，但会先闪一下 219
--   v12: 戳记里加上"抓取时的客户端语言"（locale）。物品名/副本名/首领名是客户端
--       语言的快照，换语言后必须重抓才能保证界面里没有混着两种语言
addon.POOL_FORMAT = 12

-- 版本戳：用"游戏小版本 + Interface"而不是 build 号。
--   小版本内装备数据是静态的；真正的热修（build 号变化）会由
--   PoolStaleReason 单独判定，这里保持粗粒度即可。
function addon.GetGameStamp()
    local ok, version, build, buildNum, toc = pcall(GetBuildInfo)
    if not ok then return "unknown" end
    local ver = tostring(version or "?")
    return ver .. "|" .. tostring(toc or addon.BUILD or 0)
end

-- 更细的 build 号（用于判定热修 + 界面显示）
function addon.GetGameBuild()
    local ok, _, build, buildNum = pcall(GetBuildInfo)
    if not ok then return "?" end
    return tostring(build or buildNum or "?")
end

--------------------------------------------------------------
-- 池子为什么不能用（nil = 可以用）
--   返回原因码，调用方负责翻译成提示文字：
--     "empty"  第一次安装 / 清过存档：还没有任何抓取记录
--     "format" 装备池格式升级（本地字段含义变了）
--     "addon"  插件版本变了：分类逻辑可能变了，旧数据不能再用
--     "game"   游戏小版本变了（新增副本 / 装备）
--     "build"  游戏 build 号变了（热修也可能塞进新装备）
--     "locale" 客户端语言变了：存档里的副本/首领/物品名是旧语言，必须重抓
--------------------------------------------------------------
function addon:PoolStaleReason()
    local pool = self:GetPool()
    if type(pool) ~= "table" or type(pool.items) ~= "table" then return "empty" end
    local stamp = pool.stamp
    if type(stamp) ~= "table" then return "format" end
    if (stamp.ver or 0) ~= addon.POOL_FORMAT then return "format" end
    if (stamp.n or 0) <= 0 then return "empty" end
    if stamp.addonVer ~= addon.version then return "addon" end
    if stamp.build ~= addon.GetGameStamp() then return "game" end
    if stamp.buildNum ~= addon.GetGameBuild() then return "build" end
    -- 客户端语言变了：池子里的名字是旧语言的快照，界面会中英混排
    local poolLocale = stamp.locale or addon.GetClientLocale()
    if poolLocale ~= addon.GetClientLocale() then return "locale" end
    return nil
end

-- 结构上还能读（格式对得上）—— 版本戳过期时用来"先显示旧数据，后台重抓"
function addon:IsPoolFormatOk()
    local pool = self:GetPool()
    if type(pool) ~= "table" or type(pool.items) ~= "table" then return false end
    local stamp = pool.stamp
    if type(stamp) ~= "table" then return false end
    return (stamp.ver or 0) == addon.POOL_FORMAT and (stamp.n or 0) > 0
end

function addon:GetPool()
    local db = self.db
    if not db then return nil end
    return db.itemPool
end

-- 池子是否可用于当前游戏版本（同时要求"和当前插件版本匹配"）
function addon:IsPoolValid()
    return self:PoolStaleReason() == nil
end

function addon:GetPoolStamp()
    local pool = self:GetPool()
    return type(pool) == "table" and pool.stamp or nil
end

function addon:IsPoolLoaded()
    return type(self.pool) == "table" and #self.pool > 0
end

-- 展开一条紧凑记录为运行时条目
local function ExpandRecord(rec)
    if type(rec) ~= "table" or not rec.id then return nil end

    -- 抓取时物品数据还没下发的新装备（clsMask 为 0 / 主属性未知）：登录后再补算一次
    --   rec.pv == 1 表示抓取时属性表已经读到过，rec.pr 的 nil 就是"确实没有主属性"
    local mask, pri = rec.cm or 0, rec.pr
    local priKnown = (rec.pv == 1) or (rec.pr ~= nil)
    -- 兑换后的套装部件：职业是静态表钉死的（一套一职业），不能再用
    -- 甲种反推 —— 否则皮甲职业之间会互相串（德鲁伊下看到盗贼套装）。
    local isTierPiece = (rec.tp == 1)
    -- 护甲 / 武器不可能没有主属性：存档里是 nil 就说明当时没读到（旧版还会被
    -- 错误地写成"已确认无主属性"），这类条目必须重算，否则永远逃过专精筛选。
    local suspect = (not isTierPiece) and (pri == nil)
        and addon.SlotRequiresPrimary and addon.SlotRequiresPrimary(rec.sk)
    if (not isTierPiece) and (mask == 0 or not priKnown or suspect) and addon.GetItemClassCompat then
        local m2, p2, known2 = addon.GetItemClassCompat(rec.id, rec.bl)
        if m2 and m2 ~= 0 then mask = m2 end
        if known2 then
            pri, priKnown = p2, true
        elseif suspect then
            priKnown = false          -- 还是读不到：留待 AutoFill 继续补算
        elseif pri == nil and p2 ~= nil then
            pri = p2
        end
    end

    local entry = {
        itemID      = rec.id,
        name        = rec.n,
        icon        = rec.ic,
        quality     = rec.q,
        slotKey     = rec.sk or "",
        link        = rec.lk,
        baseLink    = rec.bl,
        stats       = rec.st or {},
        ilvl        = rec.il or 0,
        -- 副本名 / 首领名不存语言：运行时要客户端当前语言的版本，
        --   存档里的名字只是兜底（客户端手册没就绪时用）
        dungeonName = addon.LocalizeInstanceName(rec.ji or rec.ii, rec.dn),
        bossName    = addon.LocalizeBossName(rec.ei, rec.bn),
        instanceID  = rec.ii or 0,
        journalID   = rec.ji or rec.ii or 0,
        encounterID = rec.ei or 0,
        clsMask     = mask,
        pri         = pri,
        priKnown    = priKnown,
        myth        = rec.my and true or false,
        isRaid      = (rec.src == "raid") or nil,
        isToken     = (rec.tk == 1) or nil,
        isTierPiece = isTierPiece or nil,
        bossIndex   = rec.bx,
        fromPool    = true,
    }
    -- 属性 / 装等是"抓取那一刻"的快照：那时物品库可能是冷的，
    -- 之后 AutoFill（Data.lua）会补算一次，这里只做个标记。
    -- 套装兑换物本来就没有属性/装等，别让它一直挂在待补算队列里。
    if not entry.isToken and (next(entry.stats) == nil or (entry.ilvl or 0) <= 0) then
        entry.needsRefresh = true
    end
    return entry
end

-- 从存档恢复装备池
--   allowStale = true 时，即使版本戳过期（换了插件版本 / 游戏打了补丁）
--   也先把旧数据挂上去显示 —— 后台会立刻重抓，抓完替换掉。
--   否则登录后到重抓完成这段时间，界面是空的。
function addon:LoadPool(allowStale)
    if self:IsPoolLoaded() then return true end
    if not self:IsPoolValid() then
        if not (allowStale and self:IsPoolFormatOk()) then return false end
    end

    local pool = self:GetPool()
    local list = {}
    for _, rec in pairs(pool.items) do
        local entry = ExpandRecord(rec)
        if entry then list[#list + 1] = entry end
    end
    if #list == 0 then return false end

    table.sort(list, function(a, b)
        if (a.dungeonName or "") ~= (b.dungeonName or "") then
            return (a.dungeonName or "") < (b.dungeonName or "")
        end
        return (a.itemID or 0) < (b.itemID or 0)
    end)

    self.pool = list
    return true
end

-- 把一条运行时条目压成紧凑记录
local function CompactRecord(entry, source)
    local name = entry.name
    if not name and addon.ResolveItemName then
        name = addon.ResolveItemName(entry.itemID)
    end
    return {
        id  = entry.itemID,
        n   = name,
        ic  = entry.icon,
        q   = entry.quality,
        sk  = entry.slotKey,
        lk  = entry.link,
        bl  = entry.baseLink,
        st  = entry.stats,
        il  = entry.ilvl,
        dn  = entry.dungeonName,
        bn  = entry.bossName,
        ii  = entry.instanceID,
        ji  = entry.journalID,
        ei  = entry.encounterID,
        cm  = entry.clsMask,
        pr  = entry.pri,                      -- nil = 未知 / 确实没有，靠 pv 区分
        pv  = entry.priKnown and 1 or nil,    -- 1 = 抓取时属性表已读到，pr 可信
        my  = entry.myth and true or nil,
        tk  = entry.isToken and 1 or nil,     -- 1 = 套装兑换物（团本）
        tp  = entry.isTierPiece and 1 or nil, -- 1 = 兑换后的套装部件（静态补录）
        bx  = entry.bossIndex,                -- 首领在手册里的序号（决定首领顺序）
        src = source or (entry.isRaid and "raid" or "dungeon"),
    }
end

-- 提交装备池：sourceList 是主要来源，extraLists 会被并入（团队副本）
--   opts.merge = true 时用"合并"模式：
--     保留池子里已有的条目，只把新条目（通常是团队副本）加进去。
--     团队副本是懒加载的（第一次打开页签才扫），这一刻地下城数据已经在池里了，
--     不能再用全量写法把地下城数据冲掉。
function addon:CommitPool(sourceList, extraLists, opts)
    if not self.db then return 0 end
    opts = opts or {}
    local merge = opts.merge and true or false

    local items, count, total, skipped = {}, 0, 0, 0

    -- 池子只存"当前版本关注范围"（8 个大秘境 + 3 个团本）。
    --   之前 merge 会把 existing 原样复制回来，旧赛季/旧资料片的条目就永远
    --   留在池子里 —— 属性页签因此会显示几年前团本的装备。
    local function RecordInScope(rec)
        if type(rec) ~= "table" then return false end
        if not addon.IsInCurrentScope then return true end
        return addon.IsInCurrentScope({
            isRaid     = (rec.src == "raid"),
            instanceID = rec.ii,
            journalID  = rec.ji,
        })
    end

    local existingItems
    if merge then
        local existing = self:GetPool()
        if type(existing) == "table" and type(existing.items) == "table" then
            existingItems = existing.items
        end
    end

    local function Run(useFilter)
        items, count, total = {}, 0, 0

        if existingItems then
            for id, rec in pairs(existingItems) do
                if useFilter and not RecordInScope(rec) then
                    skipped = skipped + 1
                else
                    items[id] = rec
                    total = total + 1
                end
            end
        end

        local function Add(entry, src)
            if not entry or not entry.itemID then return end
            if useFilter and addon.IsInCurrentScope and not addon.IsInCurrentScope(entry) then
                skipped = skipped + 1
                return
            end
            local old = items[entry.itemID]
            if old then
                -- 合并模式：团队副本条目允许被新扫出来的数据覆盖（补首领名 / 属性）
                if merge and src == "raid" and old.src == "raid" then
                    items[entry.itemID] = CompactRecord(entry, src)
                end
                return
            end
            items[entry.itemID] = CompactRecord(entry, src)
            count = count + 1
        end

        for _, entry in ipairs(type(sourceList) == "table" and sourceList or {}) do
            Add(entry, "dungeon")
        end
        for _, list in ipairs(extraLists or {}) do
            for _, entry in ipairs(list or {}) do Add(entry, "raid") end
        end
    end

    Run(true)

    -- 自检：范围表和客户端数据对不上（版本更新后静态 ID 过期）时，
    -- 过滤会把所有条目都挡掉。这种情况下宁可多存，也不能落一个空池 ——
    -- 空池会让每次登录都重建一次。
    if count == 0 and total == 0 and skipped > 0 then
        skipped = 0
        Run(false)
        if count > 0 then
            print(addon.PREFIX .. L["SCOPE_MISMATCH"])
        end
    end

    -- merge 模式下即使没有新条目，只要池子里还有有效数据也要写一次：
    -- 旧资料片团本正是靠这一次"重写"被清理掉的。
    if count == 0 and total == 0 then return 0 end

    self.db.itemPool = {
        stamp = {
            build    = addon.GetGameStamp(),
            buildNum = addon.GetGameBuild and addon.GetGameBuild() or nil,
            addonVer = addon.version,      -- 抓取时的插件版本：升级后自动失效重抓
            locale   = addon.GetClientLocale(),  -- 抓取时的客户端语言（名字快照的语言）
            ver      = addon.POOL_FORMAT,
            time     = time(),
            n        = total + count,
        },
        items = items,
    }
    -- 旧版按职业分桶的缓存已无意义
    self.db.lootCache = {}
    self.db.raidCache = {}

    return count
end

-- 池子里有没有团队副本数据（没有的话登录后台补扫一次）
function addon:PoolHasRaid()
    local pool = self:GetPool()
    if type(pool) ~= "table" or type(pool.items) ~= "table" then return false end
    for _, rec in pairs(pool.items) do
        if type(rec) == "table" and rec.src == "raid" then return true end
    end
    return false
end

-- 池子覆盖了几个"当前版本团本"（have, want）
--   只要有一个团本没进池，就说明上次扫描没扫全，登录后补扫一次。
function addon:PoolRaidCount()
    local want = #(addon.CURRENT_RAIDS or {})
    local pool = self:GetPool()
    if type(pool) ~= "table" or type(pool.items) ~= "table" then return 0, want end

    local seen, n = {}, 0
    for _, rec in pairs(pool.items) do
        if type(rec) == "table" and rec.src == "raid" then
            local key = rec.ji or rec.ii
            if addon.IsCurrentRaid and addon.IsCurrentRaid(key) and not seen[key] then
                seen[key] = true
                n = n + 1
            end
        end
    end
    return n, want
end

--------------------------------------------------------------
-- 团队副本懒加载完成后：并入存档池 + 重算视图
--
--   旧流程的两个缺口（"属性"页签看不到团队副本装备的原因）：
--     ① 扫完只放在内存 addon.raidLoot 里，没写进 itemPool
--        —— 重登就丢，而且 CommitPool 要求地下城列表非空，
--           走"读池子"路径时地下城列表是空的，于是永远写不进去；
--     ② 扫完没有重算 statsPool —— 属性页签的数据源就是它，
--        所以哪怕内存里有团队副本装备，属性页签也不会显示
--        （例如解放基希克斯的掉落）。
--------------------------------------------------------------
function addon:MergeRaidIntoPool()
    local raidList = self.raidLoot
    if type(raidList) ~= "table" then raidList = {} end

    -- 只合并"这一轮真正扫出来的"条目：从池子里展开的条目（fromPool）
    -- 已经在存档里了，而且它们是被职业筛选过的，写回去会丢别的职业的装备
    local fresh = {}
    for _, entry in ipairs(raidList) do
        if entry and entry.itemID and not entry.fromPool then
            fresh[#fresh + 1] = entry
        end
    end

    -- 池子里还残留旧资料片团本时，即使这一轮没有新数据也要重写一次
    -- （CommitPool 的 merge 分支会把范围外的记录剔掉）
    local needClean = false
    if self:IsPoolValid() then
        local raw = self:GetPool()
        for _, rec in pairs((raw and raw.items) or {}) do
            if type(rec) == "table" and rec.src == "raid"
                and addon.IsCurrentRaid and not addon.IsCurrentRaid(rec.ji or rec.ii) then
                needClean = true
                break
            end
        end
    end

    local n = 0
    if (#fresh > 0 or needClean) and self:IsPoolValid() then
        n = self:CommitPool(nil, { fresh }, { merge = true })
        if n > 0 or needClean then
            self.pool = nil                 -- 强制从存档重新展开一次
            self:LoadPool()
        end
    end
    if self.ApplyClassFilter then
        self:ApplyClassFilter()             -- 重算 statsPool / byDungeon / raidByInstance
    end
    return n
end

function addon:ClearPool()
    if self.db then
        self.db.itemPool = nil
        self.db.lootCache = {}
        self.db.raidCache = {}
    end
    self.pool = nil
end

--------------------------------------------------------------
-- 重建装备池（全量抓一次）
--   顺序：地下城 → 团队副本 → 合并存档
--------------------------------------------------------------
function addon:RebuildPool(reason)
    if self.poolBuilding then
        self.poolRebuildQueued = true
        return
    end
    self.poolBuilding = true
    self.poolRebuildQueued = false
    self.poolBuildStarted = GetTime()
    self.dungeonScanDone = false
    self.raidScanDone = false
    self.raidStarted = false
    self.scanCompleted = false

    local L = addon.L
    print(addon.PREFIX .. (L["POOL_REBUILD_START"] or "正在抓取本版本装备数据…"))

    -- 旧池先留着给界面看，抓完再替换
    local started = pcall(function() self:RunFullScan(self.currentClassID, self.currentSpecID) end)
    if not started then
        self.dungeonScanDone = true      -- 起不来就别让流程干等
    end

    local ticker
    ticker = C_Timer.NewTicker(1, function()
        if not self.poolBuilding then
            if ticker then ticker:Cancel() end
            return
        end

        -- 第一步完成后开始抓团队副本
        if self.dungeonScanDone and not self.raidStarted then
            self.raidStarted = true
            pcall(function()
                if self.ScanRaidJournal then self:ScanRaidJournal() end
            end)
            self.raidScanDone = true
        end

        local timedOut = (GetTime() - (self.poolBuildStarted or 0)) > 60
        if (self.dungeonScanDone and self.raidScanDone) or timedOut then
            if ticker then ticker:Cancel() end
            self:FinishPoolBuild(reason, timedOut)
        end
    end)
end

function addon:FinishPoolBuild(reason, timedOut)
    self.poolBuilding = false

    local dungeonLoot = self.scanLoot or {}
    local raidLoot = (self.raidLoot) or {}

    -- 防空池：只抓到静态兜底表（几十件）说明手册没读成功，
    -- 这时候写存档会把"残缺数据"当成"本版本完整数据"存下来，之后再也不重建。
    local MIN_POOL_SIZE = 40
    local n = 0
    if self.scanCompleted and #dungeonLoot >= MIN_POOL_SIZE then
        n = self:CommitPool(dungeonLoot, { raidLoot })
    end

    if n > 0 then
        self.pool = nil                      -- 强制从存档重新展开一次
        if self:LoadPool() then
            self:ApplyClassFilter()
            -- 新数据里的属性/装等可能是空的：补算一轮
            if self.StartDataAutoFill then self:StartDataAutoFill() end
        end
        print(string.format(addon.PREFIX ..
            (addon.L["POOL_REBUILD_DONE"] or "装备数据已更新：%d 件"), n))
    else
        print(addon.PREFIX ..
            (addon.L["POOL_REBUILD_FAILED"] or "装备数据抓取失败，稍后可手动刷新"))
    end

    -- 池子换了，界面全部重刷
    if self.RefreshAllTabs then self:RefreshAllTabs() end
    if self.RefreshSettingsTab then self:RefreshSettingsTab() end

    if self.poolRebuildQueued then
        self.poolRebuildQueued = false
        C_Timer.After(1, function() addon:RebuildPool(reason) end)
    end
end

--------------------------------------------------------------
-- 调试信息
--------------------------------------------------------------
function addon:PoolSummary()
    local stamp = self:GetPoolStamp()
    if not stamp then return L["POOL_INFO_NONE"] or "?" end
    local when = stamp.time and date("%Y-%m-%d %H:%M", stamp.time) or "?"
    local ver = (stamp.build or "?"):gsub("|", " · ")
    local av = stamp.addonVer or "?"
    -- 例：v2.6.4（插件） · 12.1.5 · 120105（游戏） · 396 件 · 2026-11-21 21:30
    return string.format(L["POOL_SUMMARY_FMT"],
        av, ver, tostring(stamp.buildNum or "?"), tostring(stamp.n or 0), when)
end
