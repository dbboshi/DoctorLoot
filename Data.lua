--------------------------------------------------------------
-- DoctorLoot  Data.lua  –  Build Mythic+ loot tables from the
-- Encounter Journal  (updated for 12.1.5 / Interface 120105)
--
--  取数思路:
--   1. C_ChallengeMode.GetMapTable() 拿到本赛季大秘境列表
--   2. C_ChallengeMode.GetMapUIInfo() 拿到名字 + UiMapID
--   3. EJ_GetInstanceForMap(mapID) 直接映射到手册副本 ID
--      (12.x 手册新增了 tier/旅程入口，直接映射不再依赖 tier 选择)
--   4. 逐首领 EJ_GetNumLoot / C_EncounterJournal.GetLootInfoByIndex 收装备
--------------------------------------------------------------
local _, addon = ...

local GetItemStats         = addon.GetItemStats
local GetDetailedItemLevel = addon.GetDetailedItemLevelInfo
local GetItemInfoInstant   = addon.GetItemInfoInstant
local IsSecret             = addon.IsSecret
local SafeCall             = addon.SafeCall

-- 大秘境(挑战模式)难度 ID；Enum 缺失时回退到历史值 23
local MPLUS_DIFFICULTY = (Enum and Enum.Difficulty and Enum.Difficulty.MythicKeystone) or 23

-- Namespaced API handles (nil-safe for future API moves)
local GetMapTable        = C_ChallengeMode and C_ChallengeMode.GetMapTable
local GetMapUIInfo       = C_ChallengeMode and C_ChallengeMode.GetMapUIInfo
local GetLootInfoByIndex = (C_EncounterJournal and C_EncounterJournal.GetLootInfoByIndex)
                           or EJ_GetLootInfoByIndex

--------------------------------------------------------------
-- 本赛季大秘境副本池 (12.1.5 / Season 2)
--
--   注意两套完全不同的 ID，混用会导致 EJ_SelectInstance 直接失败、
--   整个插件读不到任何掉落数据：
--     mapID     —— 地图 ID，也等于 instanceID（挑战模式/KeystoneLoot 用）
--     journalID —— 副本手册（EJ）里的 instanceID，EJ_SelectInstance 只用这个
--   例：毒牙祭坛 mapID 2993，但手册 ID 是 1322。
--------------------------------------------------------------
local SEASON_DUNGEONS = {
    { cmID = 249, mapID = 1762, journalID = 1041, name = "诸王之眠",       nameEN = "Kings' Rest" },
    { cmID = 250, mapID = 1877, journalID = 1030, name = "塞塔里斯神庙",   nameEN = "Temple of Sethraliss" },
    { cmID = 399, mapID = 2521, journalID = 1202, name = "红玉新生法池",   nameEN = "Ruby Life Pools" },
    { cmID = 584, mapID = 2859, journalID = 1309, name = "夺目谷",         nameEN = "The Blinding Vale" },
    { cmID = 585, mapID = 2923, journalID = 1313, name = "虚空之痕竞技场", nameEN = "Voidscar Arena" },
    { cmID = 586, mapID = 2825, journalID = 1311, name = "纳洛拉克的洞穴", nameEN = "Den of Nalorakk" },
    { cmID = 587, mapID = 2813, journalID = 1304, name = "密谋小径",       nameEN = "Murder Row" },
    { cmID = 588, mapID = 2993, journalID = 1322, name = "毒牙祭坛",       nameEN = "Altar of Fangs" },
}

-- 静态表里同时存了中英文名：客户端是中文就用中文，否则用英文。
--   运行时优先用客户端给的名字（更准），这里只是手册/挑战模式接口不可用时的兜底。
function addon.StaticDungeonName(dg)
    if type(dg) ~= "table" then return "" end
    if addon.GetClientLocale and addon.GetClientLocale() == "zhCN" then
        return dg.name or dg.nameEN or ""
    end
    return dg.nameEN or dg.name or ""
end

local SEASON_BY_CM = {}
for _, dg in ipairs(SEASON_DUNGEONS) do
    SEASON_BY_CM[dg.cmID] = dg
end

--------------------------------------------------------------
-- 当前版本团队副本（3 个）
--
--   副本手册里存着所有资料片的副本，甚至还有"至暗之夜"这类野外首领分组。
--   之前为了不漏本，把所有 tier 全枚举了一遍 —— 结果是十几年前的团本也被
--   抓进来，属性页签里混满过期装备。这里用白名单钉死当前版本（12.1.5）的
--   3 个团本：只认 journalID（EJ_SelectInstance 用的 ID），名字运行时向手册要。
--
--   白名单是"当前版本"的唯一口径。下个大版本换了团本，把这里的 ID 换掉即可；
--   换之前插件会自动退回"最后一层"（当前资料片）枚举，不会彻底没数据。
--------------------------------------------------------------
local CURRENT_RAIDS = {
    { journalID = 1317, mapID = 2987 },
    { journalID = 1320, mapID = 3004 },
    { journalID = 1324, mapID = 3095 },
}

-- ---------------------------------------------------------------
-- 范围索引（"当前版本关注范围" = 本赛季大秘境 + 当前团本）
--
--   静态表只是**种子**：真正的名单在运行时解析（挑战模式赛季表 / 手册
--   当前资料片层），因为游戏更新可能加副本、赛季也会轮换。
--   解析结果由 SetCurrentScope 登记进下面这几张索引表，并写进账号存档
--   （db.scanScope），这样下次登录不重新扫手册也能正确判断"哪些副本算当前版本"。
--------------------------------------------------------------
local RAID_BY_JOURNAL, DUNGEON_JOURNAL, DUNGEON_MAP = {}, {}, {}
local MAP_TO_CM = {}      -- 地图 ID → 挑战模式 ID（ROLL 币池要用）

-- 静态白名单：定"顺序"用，也是手册接口全挂时的兜底
addon.RAID_WHITELIST      = CURRENT_RAIDS
addon.DUNGEON_WHITELIST   = SEASON_DUNGEONS

local function RebuildScopeIndex()
    RAID_BY_JOURNAL, DUNGEON_JOURNAL, DUNGEON_MAP, MAP_TO_CM = {}, {}, {}, {}
    for _, raid in ipairs(addon.CURRENT_RAIDS or {}) do
        if raid.journalID then RAID_BY_JOURNAL[raid.journalID] = true end
    end
    for _, dg in ipairs(addon.SEASON_DUNGEONS or {}) do
        if dg.journalID then DUNGEON_JOURNAL[dg.journalID] = true end
        if dg.mapID then
            DUNGEON_MAP[dg.mapID] = true
            if dg.cmID then MAP_TO_CM[dg.mapID] = dg.cmID end
        end
    end
end

--------------------------------------------------------------
-- 登记本轮解析出来的"当前版本范围"
--   scope.dungeons / scope.raids 为 { {journalID, mapID, cmID, name}, ... }
--   只传其中一项时，另一项保持不变。
--------------------------------------------------------------
function addon.SetCurrentScope(scope)
    scope = scope or {}
    if type(scope.dungeons) == "table" and #scope.dungeons > 0 then
        addon.SEASON_DUNGEONS = scope.dungeons
    end
    if type(scope.raids) == "table" and #scope.raids > 0 then
        addon.CURRENT_RAIDS = scope.raids
    end
    RebuildScopeIndex()

    -- 落盘：下次登录（不扫手册）时也要能算出同样的范围
    local db = addon.db
    if type(db) == "table" then
        local function Slim(list)
            local out = {}
            for _, e in ipairs(list or {}) do
                out[#out + 1] = {
                    journalID = e.journalID, mapID = e.mapID,
                    cmID = e.cmID, name = e.name,
                }
            end
            return out
        end
        db.scanScope = {
            stamp    = addon.GetGameStamp and addon.GetGameStamp() or nil,
            buildNum = addon.GetGameBuild and addon.GetGameBuild() or nil,
            dungeons = Slim(addon.SEASON_DUNGEONS),
            raids    = Slim(addon.CURRENT_RAIDS),
        }
    end
end

-- 登录时先把上次解析的范围装回去（游戏版本变了就不认，等重抓）
function addon.ApplyStoredScope()
    local db = addon.db
    local scope = type(db) == "table" and db.scanScope or nil
    if type(scope) ~= "table" then return false end
    if addon.GetGameStamp and scope.stamp ~= addon.GetGameStamp() then return false end

    local hasDungeons = type(scope.dungeons) == "table" and #scope.dungeons > 0
    local hasRaids    = type(scope.raids) == "table" and #scope.raids > 0
    if not hasDungeons and not hasRaids then return false end

    if hasDungeons then addon.SEASON_DUNGEONS = scope.dungeons end
    if hasRaids    then addon.CURRENT_RAIDS  = scope.raids end
    RebuildScopeIndex()
    return true
end

function addon.GetChallengeModeIDForMap(mapID)
    if mapID == nil then return nil end
    return MAP_TO_CM[mapID]
end

function addon.IsCurrentRaid(journalID)
    return journalID ~= nil and RAID_BY_JOURNAL[journalID] == true
end

function addon.IsCurrentDungeon(instanceID)
    if instanceID == nil then return false end
    return DUNGEON_MAP[instanceID] == true or DUNGEON_JOURNAL[instanceID] == true
end

-- 条目是否属于"当前版本关注范围"（本赛季大秘境 + 当前团本）
--   池子是跨版本累积的，旧存档 / 旧赛季的条目一律在这里挡掉。
function addon.IsInCurrentScope(entry)
    if type(entry) ~= "table" then return true end
    if entry.isRaid then
        return addon.IsCurrentRaid(entry.journalID or entry.instanceID)
    end
    return addon.IsCurrentDungeon(entry.instanceID or entry.journalID)
end

addon.CURRENT_RAIDS = CURRENT_RAIDS
addon.SEASON_DUNGEONS = SEASON_DUNGEONS
RebuildScopeIndex()

--------------------------------------------------------------
-- 兜底掉落表（按 challengeModeID 索引）
--
--   副本手册需要先被"选中"才能读掉落，登录初期手册数据常常还没就绪。
--   这里保存本赛季每个副本的装备 itemID，手册可用时用来补首领名，
--   手册不可用时保证列表不会全空（此时只是缺首领名，装备/属性照常）。
--   来源：12.1.5 (build 70448) 客户端数据，赛季轮换后需要更新。
--------------------------------------------------------------
local SEASON_LOOT_FALLBACK = {
    [249] = {
        159136, 159137, 159234, 159243, 159288, 159300, 159301, 159304, 159312, 159313, 159369,
        159371, 159409, 159412, 159413, 159418, 159459, 159617, 159618, 159642, 159643, 159644,
        159645, 159667, 159921, 160213, 160216, 239045, 239046, 239047, 239048, 239049, 239050,
        239051, 273649, 278245,
    },
    [250] = {
        158366, 158367, 158368, 158369, 158370, 158373, 158374, 158714, 159247, 159255, 159259,
        159263, 159317, 159327, 159329, 159337, 159375, 159380, 159388, 159425, 159435, 159442,
        159636, 159637, 159664, 162544, 239031, 239032, 239033, 239034, 239035, 239036, 239037,
        278982,
    },
    [399] = {
        193691, 193728, 193748, 193750, 193751, 193752, 193753, 193754, 193755, 193756, 193757,
        193758, 193759, 193761, 193762, 193763, 193764, 193765, 193766, 193767, 256428,
    },
    [584] = {
        250214, 250238, 250254, 250259, 251165, 251180, 251181, 251182, 251183, 251184, 251185,
        251186, 251187, 251188, 251189, 251190, 251191, 251192, 251193, 251194, 251195, 251196,
        251197, 251198, 251199, 251200, 253451, 268728,
    },
    [585] = {
        250224, 250225, 250245, 251218, 251219, 251220, 251221, 251222, 251223, 251224, 251225,
        251226, 251227, 251228, 251229, 251230, 251231, 251232, 251233, 251234, 251235, 252258,
        264336,
    },
    [586] = {
        250229, 250244, 250248, 251143, 251144, 251145, 251146, 251147, 251148, 251149, 251150,
        251151, 251152, 251153, 251154, 251155, 251156, 251158, 251159, 251160, 251173, 251214,
        264332, 271681,
    },
    [587] = {
        250215, 250228, 250243, 250255, 251123, 251124, 251125, 251126, 251127, 251128, 251129,
        251130, 251131, 251132, 251133, 251134, 251135, 251136, 251137, 251138, 251139, 251140,
        251141, 251142, 258045, 263238, 271680,
    },
    [588] = {
        273773, 273774, 273775, 273776, 273777, 273778, 273779, 273780, 273781, 273782, 273783,
        273784, 273785, 273786, 273787, 273789, 273791, 273792, 273793, 273794, 273795, 273796,
        273797, 275070, 276804, 279211,
    },
}

--------------------------------------------------------------
-- 神话 6/6（升级轨道满级）取值
--   本插件只关心大秘境掉落，列表里统一按"神话 6/6"的属性展示，
--   避免不同钥石层数/掉落难度造成装等与属性来回跳。
--------------------------------------------------------------
local MYTH_MAX_ILVL    = 334     -- 12.1.5 神话轨道 6/6 装等
local MYTH_TRACK_BONUS = 12854   -- 神话 6/6 升级轨道标记 bonusID
local BONUS_EPIC       = 1674    -- 史诗品质
local BONUS_NECK_RING  = 13534   -- 戒指/项链附加 bonus

-- 装等差值 → bonusID（与游戏内升级轨道递增规则一致）
local function GetIlvlBonusId(diff)
    if diff < -100 or diff > 900 then return nil end
    if diff <= 200 then return 1472 + diff end
    if diff <= 400 then return 2929 + diff end
    if diff <= 407 then return 9054 + diff end
    if diff <= 410 then return 9056 + diff end
    if diff <= 430 then return 9423 + diff end
    if diff <= 450 then return 9443 + diff end
    if diff <= 600 then return 9467 + diff end
    return 10740 + diff
end

-- SLOT mapping: invType string → category key
-- (明文写字符串，避免某个 INVTYPE_* 常量被移除时整张表在加载期崩掉)
local INVTYPE_TO_SLOT = {
    ["INVTYPE_HEAD"]           = "HEAD",
    ["INVTYPE_NECK"]           = "NECK",
    ["INVTYPE_SHOULDER"]       = "SHOULDER",
    ["INVTYPE_CLOAK"]          = "BACK",
    ["INVTYPE_CHEST"]          = "CHEST",
    ["INVTYPE_ROBE"]           = "CHEST",
    ["INVTYPE_WRIST"]          = "WRIST",
    ["INVTYPE_HAND"]           = "HANDS",
    ["INVTYPE_WAIST"]          = "WAIST",
    ["INVTYPE_LEGS"]           = "LEGS",
    ["INVTYPE_FEET"]           = "FEET",
    ["INVTYPE_FINGER"]         = "FINGER",
    ["INVTYPE_TRINKET"]        = "TRINKET",
    ["INVTYPE_WEAPON"]         = "WEAPON",
    ["INVTYPE_2HWEAPON"]       = "WEAPON",
    ["INVTYPE_WEAPONMAINHAND"] = "WEAPON",
    ["INVTYPE_WEAPONOFFHAND"]  = "OFFHAND",
    ["INVTYPE_SHIELD"]         = "OFFHAND",
    ["INVTYPE_HOLDABLE"]       = "OFFHAND",
    ["INVTYPE_RANGED"]         = "WEAPON",
    ["INVTYPE_RANGEDRIGHT"]    = "WEAPON",
    ["INVTYPE_THROWN"]         = "WEAPON",
}

addon.INVTYPE_TO_SLOT = INVTYPE_TO_SLOT

-- Stat key → friendly key for our filters
local STAT_KEYS = {
    ["ITEM_MOD_CRIT_RATING_SHORT"]    = "CRIT",
    ["ITEM_MOD_HASTE_RATING_SHORT"]   = "HASTE",
    ["ITEM_MOD_MASTERY_RATING_SHORT"] = "MASTERY",
    ["ITEM_MOD_VERSATILITY"]          = "VERS",
}
addon.STAT_KEYS = STAT_KEYS

-- Reverse map
addon.STAT_INTERNAL = {
    CRIT    = "ITEM_MOD_CRIT_RATING_SHORT",
    HASTE   = "ITEM_MOD_HASTE_RATING_SHORT",
    MASTERY = "ITEM_MOD_MASTERY_RATING_SHORT",
    VERS    = "ITEM_MOD_VERSATILITY",
}

-- All slot categories in display order
addon.SLOT_ORDER = {
    "HEAD", "NECK", "SHOULDER", "BACK", "CHEST", "WRIST",
    "HANDS", "WAIST", "LEGS", "FEET", "FINGER", "TRINKET",
    "WEAPON", "OFFHAND",
}

-- Map slot key → localized name
addon.SLOT_LOCALE_KEY = {
    HEAD = "SLOT_HEAD", NECK = "SLOT_NECK", SHOULDER = "SLOT_SHOULDER",
    BACK = "SLOT_BACK", CHEST = "SLOT_CHEST", WRIST = "SLOT_WRIST",
    HANDS = "SLOT_HANDS", WAIST = "SLOT_WAIST", LEGS = "SLOT_LEGS",
    FEET = "SLOT_FEET", FINGER = "SLOT_FINGER", TRINKET = "SLOT_TRINKET",
    WEAPON = "SLOT_WEAPON", OFFHAND = "SLOT_OFFHAND",
}

--------------------------------------------------------------
-- Data store
--------------------------------------------------------------
addon.allLoot = {}
addon.dungeons = {}
addon.bySlot = {}
addon.byDungeon = {}
addon.byItemID = {}
addon.mapIDToInstance = {}

-- scan state
local scanGen      = 0      -- incremented per scan, guards stale callbacks
local dataReady    = false
local finalized    = false
local knownItemIDs = {}
local encounterQueue = {}
local stalls       = {}
local eventFrame   = CreateFrame("Frame")

-- fresh accumulation tables
local loot         = {}
local bySlotFresh  = {}
local byDungeonFresh = {}
local byItemIDFresh  = {}
local dungeonsFresh  = {}
-- 手册这一轮"确认过"的东西：用来剔除静态占位里手册并没有的条目
local ejSeen       = {}   -- [itemID] = true
local ejHasData    = {}   -- [instanceID] = true（手册读到过该副本的掉落）
local ejComplete   = {}   -- [instanceID] = true（该副本所有首领都读到了掉落）
local encounterTries = {} -- ["journalID-encounterID"] = 已读过几次空
local journalTier  = {}   -- [journalID] = 手册里所在的层（避免反复试层）

--------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------
local function ComputeStats(link)
    local stats, rawStats = {}, nil
    if not link then return stats, rawStats end
    local ok, statsTable = pcall(GetItemStats, link)
    if not ok or type(statsTable) ~= "table" then return stats, rawStats end
    rawStats = statsTable
    for statKey, friendlyKey in pairs(STAT_KEYS) do
        local value = statsTable[statKey]
        if type(value) == "number" and not IsSecret(value) then
            stats[friendlyKey] = value
        end
    end
    return stats, rawStats
end

local function GetItemILvl(link, itemID)
    if link then
        local ok, lvl = pcall(GetDetailedItemLevel, link)
        if ok and type(lvl) == "number" and lvl > 0 then return lvl end
    end
    local ok, _, _, _, lvl = pcall(addon.GetItemInfo, link or itemID)
    if ok and type(lvl) == "number" then return lvl end
    return 0
end

-- 客户端已缓存的物品名 / 图标（不依赖副本手册）
local function GetCachedItemName(itemID)
    if not itemID then return nil end
    local ok, name = pcall(addon.GetItemInfo, itemID)
    if ok and type(name) == "string" and name ~= "" and not IsSecret(name) then
        return name
    end
    return nil
end

--------------------------------------------------------------
-- 图标解析
--
--   12.x 里名字能查到、图标却拿不到是很常见的情况：
--   C_Item.GetItemIconByID 在物品"详表"未落库时会返回空，
--   或者干脆返回 134400（= INV_Misc_QuestionMark，一张
--   蓝底的问号图），于是整张列表看起来"全是蓝色图标"。
--
--   这里按可靠性排序多路取，并且把占位图直接判为失败：
--     1. GetItemInfoInstant 的第 5 个返回值（物品缓存的即时信息，
--        不依赖详表，IsEquipmentItem 能读到 classID 就说明它可用）
--     2. C_Item.GetItemIconByID
--     3. 旧式 GetItemIcon
--     4. GetItemInfo 的第 10 个返回值 (texture)
--------------------------------------------------------------
local PLACEHOLDER_ICON_ID = 134400   -- INV_Misc_QuestionMark 的文件 ID

local function AcceptIcon(icon)
    if icon == nil then return nil end
    if IsSecret(icon) then return nil end

    if type(icon) == "number" then
        if icon <= 0 or icon == PLACEHOLDER_ICON_ID then return nil end
        return icon
    end
    if type(icon) == "string" then
        if icon == "" then return nil end
        -- 占位问号（路径形式）
        if icon:find("INV_Misc_QuestionMark", 1, true) then return nil end
        return icon
    end
    return nil
end

local function GetItemIconID(itemID)
    if not itemID or IsSecret(itemID) then return nil end

    -- 1) 即时信息里的图标（最可靠：不需要物品详表加载）
    local ok, _, _, _, _, icon = pcall(GetItemInfoInstant, itemID)
    if ok then
        local good = AcceptIcon(icon)
        if good then return good end
    end

    -- 2) 命名空间 API
    if type(C_Item) == "table" and type(C_Item.GetItemIconByID) == "function" then
        local ok2, icon2 = pcall(C_Item.GetItemIconByID, itemID)
        if ok2 then
            local good = AcceptIcon(icon2)
            if good then return good end
        end
    end

    -- 3) 旧式全局函数
    if type(GetItemIcon) == "function" then
        local ok3, icon3 = pcall(GetItemIcon, itemID)
        if ok3 then
            local good = AcceptIcon(icon3)
            if good then return good end
        end
    end

    -- 4) GetItemInfo 第 10 个返回值 = 图标纹理
    local ok4, _, _, _, _, _, _, _, _, _, icon4 = pcall(addon.GetItemInfo, itemID)
    if ok4 then
        local good = AcceptIcon(icon4)
        if good then return good end
    end

    return nil
end
addon.GetItemIconID = GetItemIconID
addon.AcceptIcon = AcceptIcon

--------------------------------------------------------------
-- 物品名解析：客户端物品库可能是冷的（首次登录 / 新赛季新装备），
-- C_Item.GetItemInfo 会先返回 nil。这里多路兜底，绝不把 itemID 当名字显示。
--------------------------------------------------------------
local function AcceptItemName(name)
    if type(name) ~= "string" or name == "" then return nil end
    if IsSecret(name) then return nil end
    if name:match("^%d+$") then return nil end   -- 纯数字 = 没解析出来
    return name
end

local function ResolveItemName(itemID)
    if not itemID or IsSecret(itemID) then return nil end

    if type(C_Item) == "table" then
        if type(C_Item.GetItemNameByID) == "function" then
            local ok, name = pcall(C_Item.GetItemNameByID, itemID)
            local good = ok and AcceptItemName(name)
            if good then return good end
        end
        if type(C_Item.GetItemInfo) == "function" then
            local ok, name = pcall(C_Item.GetItemInfo, itemID)
            local good = ok and AcceptItemName(name)
            if good then return good end
        end
    end
    local ok, name = pcall(addon.GetItemInfo, itemID)
    if ok then return AcceptItemName(name) end
    return nil
end
addon.ResolveItemName = ResolveItemName

-- 品质（用于名称着色）；取不到时返回 nil
local function GetItemQuality(itemID)
    if not itemID or IsSecret(itemID) then return nil end
    if type(C_Item) == "table" and type(C_Item.GetItemQualityByID) == "function" then
        local ok, quality = pcall(C_Item.GetItemQualityByID, itemID)
        if ok and type(quality) == "number" then return quality end
    end
    local ok, _, _, quality = pcall(addon.GetItemInfo, itemID)
    if ok and type(quality) == "number" then return quality end
    return nil
end
addon.GetItemQuality = GetItemQuality

local function GetSlotKey(itemID, infoSlot)
    local ok, _, _, _, equipLoc = pcall(GetItemInfoInstant, itemID)
    if ok and equipLoc and INVTYPE_TO_SLOT[equipLoc] then
        return INVTYPE_TO_SLOT[equipLoc]
    end
    if infoSlot and INVTYPE_TO_SLOT[infoSlot] then
        return INVTYPE_TO_SLOT[infoSlot]
    end
    return ""
end

-- 单个首领的掉落条数上限（用于逐条探测 GetLootInfoByIndex）
local MAX_LOOT_PER_ENCOUNTER = 200

-- 连续读不到掉落条目多少次才认为"到底了"
--   手册的列表里偶尔会夹着读不出来的条目；一读到 nil 就 break 会把
--   后面的装备整段丢掉（列表"不全"的主因之一）。
local LOOT_INDEX_MISS_TOLERANCE = 8
addon.LOOT_INDEX_MISS_TOLERANCE = LOOT_INDEX_MISS_TOLERANCE

-- 官方没有稳定的"掉落条数"接口（EJ_GetNumLoot 在部分版本已不可用），
-- 直接逐条读，读到 nil 即结束。
local function GetLootEntry(index)
    if type(GetLootInfoByIndex) ~= "function" then return nil end
    local info = SafeCall(GetLootInfoByIndex, index)
    if info and type(info) == "table" and info.itemID then return info end
    return nil
end

--------------------------------------------------------------
-- 只保留"可穿戴装备"：材料 / 图纸 / 坐骑 / 玩具 / 幻化包裹等一律丢弃
--------------------------------------------------------------
-- C_Item.GetItemInfoInstant 的返回值：
--   itemID, itemType, itemSubType, itemEquipLoc, icon, classID, ...
-- 注意 classID 是第 6 个返回值，错位会把 icon 当成 classID，
-- 结果每一件装备都被判成"非装备"，整个列表为空。
local function IsEquipmentItem(itemID)
    if not itemID then return false end
    local ok, _, _, _, equipLoc, _, classID = pcall(GetItemInfoInstant, itemID)
    if not ok or type(classID) ~= "number" or IsSecret(classID) then return false end
    -- 2 = 武器, 4 = 护甲
    if classID ~= 2 and classID ~= 4 then return false end
    if not equipLoc or equipLoc == "" or equipLoc == "INVTYPE_NON_EQUIP" then return false end
    if type(C_Item) == "table" and type(C_Item.IsCosmeticItem) == "function" then
        local ok2, cosmetic = pcall(C_Item.IsCosmeticItem, itemID)
        if ok2 and cosmetic then return false end
    end
    return true
end

-- 供其它模块使用（ROLL 币记录要判断"是不是装备"）
addon.IsEquipmentItem = IsEquipmentItem

--------------------------------------------------------------
-- 套装兑换物（团本首领掉落的"毒织神像 / 毒铸雕像"这类代币）
--
--   12.x 的套装不是直接掉部件，而是掉**兑换物**（Venom Idol / Remnant /
--   Icon / Relic / Effigy 之类的杂项物品），拿去跟 NPC 换对应部位。
--   它们 classID = 15（杂项）、不能装备，所以被上面的 IsEquipmentItem
--   一律丢掉 —— 结果就是"团本首领的套装物品一件都没有"。
--
--   这里单独认出来：杂项 + 不是坐骑/玩具（这两类也算杂项，但玩家在
--   掉落表里看到坐骑会觉得莫名其妙）。是否收进列表由调用方决定
--   （目前只有团队副本页签用 allowTokens 打开，属性页签仍然只要装备）。
--------------------------------------------------------------
local function IsMountOrToy(itemID)
    if type(C_MountJournal) == "table" and type(C_MountJournal.GetMountFromItem) == "function" then
        local ok, mountID = pcall(C_MountJournal.GetMountFromItem, itemID)
        if ok and type(mountID) == "number" and mountID > 0 then return true end
    end
    if type(C_ToyBox) == "table" and type(C_ToyBox.GetToyInfo) == "function" then
        local ok, name = pcall(C_ToyBox.GetToyInfo, itemID)
        if ok and name ~= nil then return true end
    end
    return false
end

local function IsTokenItem(itemID)
    if not itemID then return false end
    local ok, _, _, _, _, _, classID = pcall(GetItemInfoInstant, itemID)
    if not ok or type(classID) ~= "number" or IsSecret(classID) then return false end
    -- 15 = 杂项（毒织神像 / 毒铸残片 这类兑换物）
    --  5 = 材料（终王的"沉眠盘蛇古玩"这类可换任意部位的兑换物）
    if classID ~= 15 and classID ~= 5 then return false end
    if IsMountOrToy(itemID) then return false end
    return true
end
addon.IsTokenItem = IsTokenItem

-- 物品基础装等（不含任何升级）
local function GetBaseIlvl(itemID)
    if not itemID then return nil end
    local ok, _, _, ilvl = pcall(GetDetailedItemLevel, itemID)
    if ok and type(ilvl) == "number" and ilvl > 0 and not IsSecret(ilvl) then
        return ilvl
    end
    return nil
end

--------------------------------------------------------------
-- 生成"神话 6/6"版本的物品链接
--   客户端会按 link 里的 bonusID 解析出 334 装等对应的属性，
--   所以 C_Item.GetItemStats / GameTooltip 直接拿到的就是满级数值。
--------------------------------------------------------------
local function BuildMythLink(itemID, specID)
    if not itemID or IsSecret(itemID) then return nil end
    local baseIlvl = GetBaseIlvl(itemID)
    if not baseIlvl then return nil end

    local bonuses = {}
    local levelBonus = GetIlvlBonusId(MYTH_MAX_ILVL - baseIlvl)
    if levelBonus then bonuses[#bonuses + 1] = levelBonus end
    bonuses[#bonuses + 1] = MYTH_TRACK_BONUS       -- 神话 6/6 升级轨道
    bonuses[#bonuses + 1] = BONUS_EPIC             -- 史诗品质

    local ok, _, _, _, equipLoc = pcall(GetItemInfoInstant, itemID)
    if ok and (equipLoc == "INVTYPE_FINGER" or equipLoc == "INVTYPE_NECK") then
        bonuses[#bonuses + 1] = BONUS_NECK_RING    -- 戒指/项链额外 bonus
    end

    local level = 80
    if type(UnitLevel) == "function" then
        local ok2, lvl = pcall(UnitLevel, "player")
        if ok2 and type(lvl) == "number" and lvl > 0 then level = lvl end
    end

    -- "全部专精"时用玩家当前专精，否则部分装备的属性换算会取默认值
    local spec = tonumber(specID) or 0
    if spec == 0 and type(GetSpecialization) == "function" and type(GetSpecializationInfo) == "function" then
        local ok3, specIndex = pcall(GetSpecialization)
        if ok3 and specIndex then
            local ok4, sid = pcall(GetSpecializationInfo, specIndex)
            if ok4 and type(sid) == "number" then spec = sid end
        end
    end

    return string.format("item:%d:%s:::%d:%d:::%d:%s",
        itemID, "::::", level, spec, #bonuses, table.concat(bonuses, ":"))
end

addon.BuildMythLink = BuildMythLink

--------------------------------------------------------------
-- 把 "item:xxx:..." 这种原始 item 字符串包成真正的超链接。
--   （FontString:SetText 直接写原始串会显示成一串数字，聊天/试穿也不认）
--------------------------------------------------------------
function addon:ToItemHyperlink(link, itemID)
    if type(link) ~= "string" or link == "" then return nil end
    if link:find("|H", 1, true) then return link end   -- 已经是超链接

    local name = ResolveItemName(itemID) or ""
    if name == "" then
        -- 名字还没加载出来时，用物品 ID 占位（只在链接内部，不直接展示）
        name = "item:" .. tostring(itemID or "")
    end
    return "|cnIQ4:|H" .. link .. "|h[" .. name .. "]|h|r"
end

local function ResetScanState()
    loot = {}
    bySlotFresh = {}
    byDungeonFresh = {}
    byItemIDFresh = {}
    dungeonsFresh = {}
    encounterQueue = {}
    stalls = {}
    knownItemIDs = {}
    ejSeen = {}
    ejHasData = {}
    ejComplete = {}
    encounterTries = {}
    journalTier = {}
    finalized = false
end

-- 重建索引（剔除条目后调用）
local function RebuildIndexes()
    bySlotFresh = {}
    byDungeonFresh = {}
    byItemIDFresh = {}
    knownItemIDs = {}
    for _, entry in ipairs(loot) do
        byItemIDFresh[entry.itemID] = entry
        knownItemIDs[entry.itemID] = true
        if entry.slotKey and entry.slotKey ~= "" then
            local bucket = bySlotFresh[entry.slotKey]
            if not bucket then
                bucket = {}
                bySlotFresh[entry.slotKey] = bucket
            end
            bucket[#bucket + 1] = entry
        end
        local dungeonBucket = byDungeonFresh[entry.instanceID]
        if not dungeonBucket then
            dungeonBucket = {}
            byDungeonFresh[entry.instanceID] = dungeonBucket
        end
        dungeonBucket[#dungeonBucket + 1] = entry
    end
end

--------------------------------------------------------------
-- 手册对本副本确实有数据后，去掉该副本"手册里没有"的静态占位条目
-- （否则选单一专精时会看到别的专精/别的甲种装备）
--------------------------------------------------------------
local function PruneUnconfirmedFallback()
    local keep = {}
    local removed = 0
    for _, entry in ipairs(loot) do
        local drop = false
        if entry.fromFallback
            and ejComplete[entry.instanceID]
            and not ejSeen[entry.itemID] then
            drop = true
        end
        if drop then
            removed = removed + 1
        else
            keep[#keep + 1] = entry
        end
    end
    if removed == 0 then return 0 end
    loot = keep
    RebuildIndexes()
    return removed
end

--------------------------------------------------------------
-- Encounter Journal instance lookup
--------------------------------------------------------------
local function EnumerateEJInstances()
    local list, seen = {}, {}

    local function ScanCurrentSelection()
        local idx = 1
        while idx <= 300 do
            -- raw pcall: EJ_GetInstanceByIndex returns 11 values, mapID is the last
            local ok, instanceID, name, _, _, _, _, _, _, _, _, mapID =
                pcall(EJ_GetInstanceByIndex, idx, false)
            if not ok or not instanceID then break end
            if not seen[instanceID] then
                seen[instanceID] = true
                list[#list + 1] = { instanceID = instanceID, name = name, mapID = mapID }
            end
            idx = idx + 1
        end
    end

    local numTiers = SafeCall(EJ_GetNumTiers) or 0
    if numTiers > 0 and type(EJ_SelectTier) == "function" then
        for tier = 1, numTiers do
            pcall(EJ_SelectTier, tier)
            ScanCurrentSelection()
        end
        pcall(EJ_SelectTier, numTiers)
    else
        ScanCurrentSelection()
    end

    return list
end

-- 12.x 的副本手册是分层的（本赛季 / 各资料片），跨资料片副本（如 Kings' Rest）
-- 直接 EJ_SelectInstance 会失败，随后读到的还是上一个副本的首领 —— 那是脏数据。
-- 这里逐个 tier 试选，直到 EJ_GetCurrentInstance() 真的等于目标副本。
local function SelectJournalInstance(instanceID)
    if not instanceID or instanceID == 0 then return false end

    local hasCurrent = type(EJ_GetCurrentInstance) == "function"

    -- 无法判定（接口缺失 / 返回 nil）时按“选中成功”处理，避免误判成全部失败
    local function Check()
        if not hasCurrent then return true end
        local cur = SafeCall(EJ_GetCurrentInstance)
        if cur == nil then return true end
        return cur == instanceID
    end

    -- 上次确认过的层：先切回那一层，避免每次都从头试
    local knownTier = journalTier[instanceID]
    if knownTier and knownTier > 0 then
        SafeCall(EJ_SelectTier, knownTier)
        pcall(EJ_SelectInstance, instanceID)
        if Check() then return true end
    end

    pcall(EJ_SelectInstance, instanceID)
    if Check() then return true end

    -- 分层手册：换层再试
    local numTiers = SafeCall(EJ_GetNumTiers) or 0
    for tier = 1, numTiers do
        SafeCall(EJ_SelectTier, tier)
        pcall(EJ_SelectInstance, instanceID)
        if Check() then
            journalTier[instanceID] = tier
            return true
        end
    end
    return false
end

addon.SelectJournalInstance = SelectJournalInstance

-- Resolve the season's challenge mode maps to journal instance IDs.
-- 严格只从挑战模式列表出发：拿不到就少显示，绝不"把手册里所有地下城都列出来"。
local function ResolveSeasonInstances(cmList)
    local result, seen = {}, {}
    local ejInstances

    for _, cm in ipairs(cmList) do
        local season = cm.cmID and SEASON_BY_CM[cm.cmID]
        local journalID

        -- 1) 本赛季已知映射（最稳，注意用的是手册 ID 而不是地图 ID）
        if season then
            journalID = season.journalID
        end

        -- 2) 地图 ID → 手册副本
        if not journalID and cm.mapID and cm.mapID > 0
            and type(EJ_GetInstanceForMap) == "function" then
            journalID = SafeCall(EJ_GetInstanceForMap, cm.mapID)
        end

        -- 3) 名字匹配（只在需要时枚举一次手册）
        if not journalID and cm.name then
            if not ejInstances then ejInstances = EnumerateEJInstances() end
            for _, inst in ipairs(ejInstances) do
                if inst.name == cm.name then
                    journalID = inst.instanceID
                    break
                end
            end
        end

        if journalID and journalID ~= 0 and not seen[journalID] then
            seen[journalID] = true

            -- 名字优先用客户端的（会跟随语言），其次本赛季静态名
            local ejName = SafeCall(EJ_GetInstanceInfo, journalID)
            if type(ejName) ~= "string" or ejName == "" or IsSecret(ejName) then
                ejName = (season and addon.StaticDungeonName and addon.StaticDungeonName(season))
                    or cm.name or "?"
            end

            result[#result + 1] = {
                journalID  = journalID,
                -- 池子里的 instanceID 一直用"地图 ID"（地下城页签 / ROLL 币池都按它对）；
                -- 没有地图 ID 时才退手册 ID
                instanceID = cm.mapID or (season and season.mapID) or journalID,
                name       = ejName,
                cmID       = cm.cmID,
                mapID      = cm.mapID or (season and season.mapID),
            }
        end
    end

    return result
end

--------------------------------------------------------------
-- Entry building
--   只收"可穿戴装备"，属性/装等一律按神话 6/6 计算。
--------------------------------------------------------------
local function ScaleStats(stats, ratio)
    local out = {}
    for key, value in pairs(stats or {}) do
        if type(value) == "number" then
            out[key] = math.floor(value * ratio + 0.5)
        else
            out[key] = value
        end
    end
    return out
end

-- 给条目算上"神话 6/6"链接与属性；客户端数据没到位时先按装等比例估算
local function ApplyMythData(entry, specID)
    local baseLink = entry.baseLink
    local mythLink = BuildMythLink(entry.itemID, specID)
    local stats, rawStats, ilvl, myth = {}, nil, 0, false

    if mythLink then
        local mythIlvl = GetItemILvl(mythLink, entry.itemID)
        local s, r = ComputeStats(mythLink)
        if mythIlvl and mythIlvl >= MYTH_MAX_ILVL - 5 and next(s) ~= nil then
            -- 客户端已按满级 bonus 解析出正确数值
            stats, rawStats, ilvl, myth = s, r, mythIlvl, true
            entry.pendingMyth = false

            -- 极端情况：客户端忽略了 link 上的 bonus（数值与基础版一模一样），
            -- 那就退回按装等比例估算，避免"标着 334 却显示基础属性"。
            local baseIlvl = GetBaseIlvl(entry.itemID)
            if baseIlvl and baseIlvl > 0 and baseIlvl < mythIlvl - 5 then
                local baseStats = ComputeStats(baseLink)
                if next(baseStats) ~= nil then
                    local same = true
                    for key, value in pairs(baseStats) do
                        if s[key] ~= value then same = false; break end
                    end
                    if same then
                        stats = ScaleStats(baseStats, mythIlvl / baseIlvl)
                        rawStats = baseStats
                    end
                end
            end
        else
            -- 物品数据还没缓存 / bonusID 解析失败：用基础属性按装等比例估算
            local s2, r2 = ComputeStats(baseLink)
            if next(s2) ~= nil then s, r = s2, r2 end
            local baseIlvl = GetBaseIlvl(entry.itemID)
            if baseIlvl and baseIlvl > 0 and next(s) ~= nil then
                s = ScaleStats(s, MYTH_MAX_ILVL / baseIlvl)
            end
            stats, rawStats, ilvl, myth = s, r, MYTH_MAX_ILVL, true
            entry.pendingMyth = true
        end
    else
        stats, rawStats = ComputeStats(baseLink)
        ilvl = GetItemILvl(baseLink, entry.itemID)
        entry.pendingMyth = false
    end

    entry.link     = (myth and mythLink) or baseLink
    entry.stats    = stats or {}
    entry.rawStats = rawStats
    entry.ilvl     = ilvl or 0
    entry.myth     = myth
end

addon.ApplyMythData = ApplyMythData

--------------------------------------------------------------
-- 运行时补算
--   装备池存的是"抓取那一刻"的快照：物品库冷启动时（首次登录 /
--   新赛季新装备），属性、装等、主属性都可能还是空的。空的属性会被
--   属性页签当成"没有可筛选属性"直接丢掉 —— 这就是"属性页签装备不全"。
--   这里登录后再补算一次，并把结果写回同一个条目对象（视图共享引用）。
--------------------------------------------------------------
function addon.RecomputeEntryStats(entry)
    if not entry or not entry.itemID then return false end
    local changed = false

    if not entry.name then
        local n = ResolveItemName(entry.itemID)
        if n then entry.name = n; changed = true end
    end
    if not entry.icon then
        local i = GetItemIconID(entry.itemID)
        if i then entry.icon = i; changed = true end
    end

    -- 手册没给链接时用客户端物品链接兜底
    if not entry.baseLink and type(addon.GetItemInfo) == "function" then
        local ok, _, link = pcall(addon.GetItemInfo, entry.itemID)
        if ok and type(link) == "string" and link ~= "" and not IsSecret(link) then
            entry.baseLink = link
            changed = true
        end
    end

    if entry.isRaid and not entry.isTierPiece then
        -- 团队副本：按物品自身数值展示，不套大秘境"神话 6/6"口径
        if entry.baseLink and (next(entry.stats or {}) == nil or (entry.ilvl or 0) <= 0) then
            local s, r = ComputeStats(entry.baseLink)
            if next(s) ~= nil then
                entry.stats = s
                entry.rawStats = r or entry.rawStats
                changed = true
            end
            if (entry.ilvl or 0) <= 0 then
                local il = GetItemILvl(entry.baseLink, entry.itemID)
                if il and il > 0 then entry.ilvl = il; changed = true end
            end
        end
    elseif entry.isTierPiece or not entry.isRaid then
        -- 地下城 / 兑换后的套装部件：重算"神话 6/6"链接与属性
        --   （即使手册没给链接也能算：BuildMythLink 只需要 itemID + 基础装等）
        --   套装部件旧存档里存的是 219 的基础数值，靠这里一次性纠到 334。
        if next(entry.stats or {}) == nil or (entry.ilvl or 0) <= 0
            or (entry.isTierPiece and (entry.ilvl or 0) ~= MYTH_MAX_ILVL)
            or entry.pendingMyth then
            ApplyMythData(entry, addon.currentSpecID)
            changed = true
        end
    end

    -- 主属性 / 职业掩码：抓取时物品库没下发就会是"未知"，现在再算一次
    --   suspect：护甲/武器部位 pri 却是 nil —— 说明存档里那条是"没读到"，
    --   即使 priKnown 为 true（旧版错误地登记成"无主属性"）也要重算。
    local suspect = (not entry.isTierPiece) and (entry.pri == nil)
                    and addon.SlotRequiresPrimary
                    and addon.SlotRequiresPrimary(entry.slotKey)
    -- 套装部件：职业由静态表钉死，不参与这里的"甲种反推"重算
    if addon.GetItemClassCompat and not entry.isTierPiece
        and ((entry.clsMask == nil or entry.clsMask == 0)
             or (entry.pri == nil and not entry.priKnown)
             or suspect) then
        local m, p, known = addon.GetItemClassCompat(entry.itemID, entry.baseLink)
        if m and m ~= 0 and m ~= entry.clsMask then
            entry.clsMask = m
            changed = true
        end
        if known then
            if entry.pri ~= p or not entry.priKnown then
                entry.pri, entry.priKnown = p, true
                changed = true
            end
        elseif p ~= nil and entry.pri == nil then
            entry.pri = p
            changed = true
        elseif suspect and entry.priKnown then
            -- 旧存档把"没读到"记成了"没有主属性"：改回未知，下次继续补算
            entry.priKnown = false
            changed = true
        end
    end

    return changed
end

--------------------------------------------------------------
-- 登录后自动补算（异步，跑几轮等物品库下发完）
--------------------------------------------------------------
function addon:StartDataAutoFill()
    if self.autoFillRunning then return end
    self.autoFillRunning = true

    local rounds = 0
    local function Pass()
        rounds = rounds + 1
        local changed, pending = 0, 0
        local seen = {}

        local function Check(entry)
            if not entry or not entry.itemID or seen[entry.itemID] then return end
            seen[entry.itemID] = true

            if addon.RecomputeEntryStats(entry) then changed = changed + 1 end

            if next(entry.stats or {}) == nil or (entry.ilvl or 0) <= 0 then
                pending = pending + 1
                if type(C_Item) == "table" and type(C_Item.RequestLoadItemDataByID) == "function" then
                    pcall(C_Item.RequestLoadItemDataByID, entry.itemID)
                end
            end
        end

        for _, entry in ipairs(self.pool or {}) do Check(entry) end
        if not (type(self.pool) == "table" and #self.pool > 0) then
            for _, entry in ipairs(self.allLoot or {}) do Check(entry) end
            for _, entry in ipairs(self.allRaid or {}) do Check(entry) end
        end

        if changed > 0 then
            self:ApplyClassFilter()
            if self.OnDataReady then self:OnDataReady() end
        end

        if pending > 0 and rounds < 6 then
            C_Timer.After(4, Pass)
        else
            self.autoFillRunning = false
        end
    end

    C_Timer.After(3, Pass)
end

local function BuildEntry(info, enc)
    if not info or not info.itemID or IsSecret(info.itemID) then return nil end

    local itemID = info.itemID
    -- 材料、图纸、坐骑、玩具等非装备掉落直接跳过。
    -- forceEquipment 只给"兑换后的成品套装部件"用：它们是真装备，
    -- 但刚进客户端时物品数据没缓存，IsEquipmentItem 会误判成非装备。
    if not enc.forceEquipment and not IsEquipmentItem(itemID) then return nil end

    local slotKey = GetSlotKey(itemID, info.slot)
    -- 部位认不出来也**不再丢弃**：留在"全部"里（只是没法按部位筛选）。
    -- 以前这里 return nil，新装备的部位数据还没下发时整件就消失了，
    -- 表现出来就是"装备显示不全"。

    local baseLink = info.link
    if baseLink and IsSecret(baseLink) then baseLink = nil end

    local name = info.name
    if name and IsSecret(name) then name = nil end
    local icon = AcceptIcon(info.icon)

    -- 手册不一定给名字/图标；始终以客户端解析结果为准，避免显示成 itemID
    name = ResolveItemName(itemID) or AcceptItemName(name) or GetCachedItemName(itemID)
    if not icon then icon = GetItemIconID(itemID) end

    local entry = {
        itemID      = itemID,
        name        = name,          -- 可能为 nil：界面显示"载入中"，加载完成后自动刷新
        icon        = icon,
        quality     = GetItemQuality(itemID),
        baseLink    = baseLink,
        slot        = "",
        slotKey     = slotKey,
        dungeonName = enc.dungeonName,
        bossName    = enc.encounterName or "",
        instanceID  = enc.instanceID,
        journalID   = enc.journalID or enc.instanceID,
        encounterID = enc.encounterID or 0,
    }

    -- 职业兼容性在本地算（不再依赖副本手册的"战利品筛选"状态），
    -- 所以切换职业只是重新过滤一遍内存，不会触发任何重扫。
    -- 这里把副本手册给的链接一并传进去：手册链接带完整 bonus 上下文，
    -- 物品还没进本地缓存时也能读出主属性（专精筛选全靠它）。
    if addon.GetItemClassCompat then
        entry.clsMask, entry.pri, entry.priKnown =
            addon.GetItemClassCompat(itemID, entry.baseLink)
    end

    ApplyMythData(entry, enc.specID)
    return entry
end

--------------------------------------------------------------
-- 套装兑换物条目（团本专用，见 IsTokenItem）
--   没有属性、没有装等，只有名字/图标/首领，以及"能换哪个部位"的猜测。
--------------------------------------------------------------
-- 兑换物名字 → 部位（best effort）
--   12.x 的套装代币名字是"甲种前缀 + 部位后缀"：
--     Venomwoven/…woven = 布甲，Venomcured = 皮甲，Venomcast = 锁甲，Venomforged = 板甲
--     Idol = 手 / Remnant = 肩 / Icon = 胸 / Relic = 腿 / Effigy = 头
--   中文客户端的名字不一定带这些词，认不出来就留空 —— 只影响"按部位筛选"，
--   不影响显示，也绝不会把东西藏起来。
local TOKEN_SLOT_HINTS = {
    HANDS    = { "手套", "Idol", "Gauntlet", "Glove" },
    SHOULDER = { "肩", "Remnant", "Spaulder", "Mantle" },
    CHEST    = { "胸", "Icon", "Chest", "Vestment" },
    LEGS     = { "腿", "Relic", "Leggings", "Tassets" },
    HEAD     = { "头", "Effigy", "Helm", "Crown" },
}

-- 甲种前缀 → 用这身甲的职业（认不出来就当"所有职业可用"）
local TOKEN_ARMOR_HINTS = {
    CLOTH   = { "Venomwoven", "毒织" },
    LEATHER = { "Venomcured", "毒革", "毒皮" },
    MAIL    = { "Venomcast", "毒链", "毒锁" },
    PLATE   = { "Venomforged", "毒铸", "毒锻" },
}

local function GuessTokenSlot(name, infoSlot)
    if infoSlot and INVTYPE_TO_SLOT[infoSlot] then return INVTYPE_TO_SLOT[infoSlot] end
    if type(name) ~= "string" or name == "" then return "" end
    for slotKey, hints in pairs(TOKEN_SLOT_HINTS) do
        for _, hint in ipairs(hints) do
            if name:find(hint, 1, true) then return slotKey end
        end
    end
    return ""
end

local function GuessTokenArmorMask(name)
    if type(name) ~= "string" or name == "" then return 8191 end
    for armorType, hints in pairs(TOKEN_ARMOR_HINTS) do
        for _, hint in ipairs(hints) do
            if name:find(hint, 1, true) then
                local mask = 0
                for cid = 1, 13 do
                    local profile = addon.CLASS_PROFILES and addon.CLASS_PROFILES[cid]
                    if profile and profile.armor == armorType then
                        mask = mask + 2 ^ (cid - 1)
                    end
                end
                if mask > 0 then return mask end
            end
        end
    end
    return 8191      -- 2^13-1：认不出来就所有职业都能看到（宁可多显示）
end

local function BuildTokenEntry(info, enc)
    local itemID = info.itemID
    local baseLink = info.link
    if baseLink and IsSecret(baseLink) then baseLink = nil end
    -- 兑换物没有属性表，GetItemInfo 的链接只用来显示 tooltip
    if not baseLink and type(addon.GetItemInfo) == "function" then
        local okL, _, link = pcall(addon.GetItemInfo, itemID)
        if okL and type(link) == "string" and link ~= "" and not IsSecret(link) then
            baseLink = link
        end
    end

    local name = ResolveItemName(itemID) or AcceptItemName(info.name) or GetCachedItemName(itemID)
    local icon = AcceptIcon(info.icon) or GetItemIconID(itemID)

    return {
        itemID      = itemID,
        name        = name,
        icon        = icon,
        quality     = GetItemQuality(itemID),
        baseLink    = baseLink,
        link        = baseLink,
        slot        = "",
        slotKey     = GuessTokenSlot(name, info.slot),
        stats       = {},
        ilvl        = 0,
        dungeonName = enc.dungeonName,
        bossName    = enc.encounterName or "",
        instanceID  = enc.instanceID,
        journalID   = enc.journalID or enc.instanceID,
        encounterID = enc.encounterID or 0,
        bossIndex   = enc.bossIndex,
        clsMask     = GuessTokenArmorMask(name),   -- 按甲种前缀缩小职业范围
        pri         = nil,
        priKnown    = false,
        isRaid      = true,
        isToken     = true,
        myth        = false,
    }
end

--------------------------------------------------------------
-- 12.x 团本套装：兑换"之后"的部件（不在 EJ 掉落表里）
--   冒险指南只列兑换物（见 IsTokenItem）。真正有属性、能看的 5 件装备
--   是拿兑换物找 Kirana 换出来的，EJ 里查不到 —— 所以团本页签以前
--   只能看到代币，属性页签更是完全没有套装。
--   这里按 itemID 静态补一份，让两个页签都能查到真实属性和装等。
--
--   数据口径：12.1 Season 2 / Venomous Abyss，13 个职业各 5 件。
--   itemID 按职业连续排列，偏移固定：
--     +0 肩 / +1 腿 / +2 头 / +3 手 / +5 胸
--   换赛季时替换下面 13 个起始 ID 和 TIER_TOKEN_SLOT 即可。
--------------------------------------------------------------
local TIER_SET_BASE_ID = {
    [1]  = 271454,  -- 战士     Jade Warlord's Dominion
    [2]  = 271463,  -- 圣骑士   Radiance of the Consecrated Flame
    [3]  = 271490,  -- 猎人     Skulking Viper's Ambush
    [4]  = 271508,  -- 潜行者   Chosen Bloodslayer's Hexweave
    [5]  = 271553,  -- 牧师     Cosmic Penitent's Raiment
    [6]  = 271472,  -- 死亡骑士 Baleful Grave-Knight's Crucible
    [7]  = 271481,  -- 萨满     Ophidian Oracle's Prophecy
    [8]  = 271562,  -- 法师     Primal Leywarden's Attire
    [9]  = 271544,  -- 术士     Damned Necrolyte's Shattered Restraints
    [10] = 271517,  -- 武僧     Guile of the Monkey King
    [11] = 271526,  -- 德鲁伊   Bark of the Enigmatic Dreamwatcher
    [12] = 271535,  -- 恶魔猎手 Abyssal Doomhound's Pursuit
    [13] = 271499,  -- 唤魔师   Echo of Calamity
}
local TIER_PIECE_OFFSETS = {
    { 0, "SHOULDER" }, { 1, "LEGS" }, { 2, "HEAD" },
    { 3, "HANDS" },    { 5, "CHEST" },
}
local TIER_SLOT_EQUIPLOC = {
    HEAD = "INVTYPE_HEAD", SHOULDER = "INVTYPE_SHOULDER", CHEST = "INVTYPE_CHEST",
    HANDS = "INVTYPE_HAND", LEGS = "INVTYPE_LEGS",
}

-- 代币 itemID → 能换的部位
local TIER_TOKEN_SLOT = {
    [270909] = "ANY",   -- Ula'tek 的沉眠盘蛇古玩：任意部位，不在这里展开（会在掉它的首领下列代币本身）
    [270910] = "HANDS",    [270911] = "HANDS",    [270912] = "HANDS",    [270913] = "HANDS",
    [270914] = "HEAD",     [270915] = "HEAD",     [270916] = "HEAD",     [270917] = "HEAD",
    [270918] = "LEGS",     [270919] = "LEGS",     [270920] = "LEGS",     [270921] = "LEGS",
    [270922] = "SHOULDER", [270923] = "SHOULDER", [270924] = "SHOULDER", [270925] = "SHOULDER",
    [270926] = "CHEST",    [270927] = "CHEST",    [270928] = "CHEST",    [270929] = "CHEST",
}

function addon.TierSlotForToken(itemID)
    return TIER_TOKEN_SLOT[itemID]
end

-- 给某个部位生成 13 个职业的套装部件条目（enc 里要带 raidMode = true）
function addon:BuildTierPieceEntries(slotKey, enc)
    if type(slotKey) ~= "string" or slotKey == "ANY" then return nil end
    enc = enc or {}
    enc.forceEquipment = true
    -- 套装成品部件官方只按"基础装等"（219）挂在兑换结果上，但玩家要的是
    -- 神话 6/6 满级后的数值（334），所以统一按大秘境那套神话口径算。
    enc.forceMyth = true
    local out = {}
    for classID, baseID in pairs(TIER_SET_BASE_ID) do
        for _, piece in ipairs(TIER_PIECE_OFFSETS) do
            if piece[2] == slotKey then
                local itemID = baseID + piece[1]
                -- GetItemInfoInstant 返回：itemID, itemType, itemSubType,
                --   itemEquipLoc, icon, classID, subclassID
                --   以前这里多写了一个 name/link，后面的值整体错位：icon 拿到的是
                --   classID（4 = 护甲），SetTexture(4) 就会画成纯绿色方块。
                local ok, _, _, _, equipLoc, icon = pcall(GetItemInfoInstant, itemID)
                if not ok then ok = false end

                -- 名字：C_Item 能直接给（冷缓存时为 nil，交给界面显示"载入中"）
                local name
                if type(C_Item) == "table" and type(C_Item.GetItemNameByID) == "function" then
                    local okN, n = pcall(C_Item.GetItemNameByID, itemID)
                    if okN and type(n) == "string" and n ~= "" and not addon.IsSecret(n) then
                        name = n
                    end
                end

                -- EJ 里没有这些装备，只能拿客户端自己的完整链接；链接不对
                -- 就读不出属性表，属性页签会把它们当成空条目丢掉。
                local link
                if type(addon.GetItemInfo) == "function" then
                    local okL, _, clientLink = pcall(addon.GetItemInfo, itemID)
                    if okL and type(clientLink) == "string" and clientLink ~= ""
                        and not addon.IsSecret(clientLink) then
                        link = clientLink
                    end
                end
                -- 客户端还没缓存这件装备时也要先建条目（名字显示"载入中"），
                -- 属性由 StartDataAutoFill 在物品库就绪后补算。
                if type(C_Item) == "table" and type(C_Item.RequestLoadItemDataByID) == "function" then
                    pcall(C_Item.RequestLoadItemDataByID, itemID)
                end
                local entry = self.BuildEntryFor({
                    itemID = itemID,
                    name   = ok and name or nil,
                    link   = ok and link or nil,
                    icon   = ok and icon or nil,
                    slot   = (ok and equipLoc and equipLoc ~= "" and equipLoc)
                             or TIER_SLOT_EQUIPLOC[slotKey],
                }, enc)
                if entry then
                    entry.isTierPiece = true
                    -- 静态表已经钉死职业，别让"物品还没缓存"把职业范围放宽成全员
                    entry.clsMask = 2 ^ (classID - 1)
                    out[#out + 1] = entry
                end
            end
        end
    end
    return out
end

--------------------------------------------------------------
-- 供团队副本模块复用：
--   raidMode = true 时不套用"大秘境神话 6/6"口径，按物品自身数值展示，
--   否则团队副本装备会被算成大秘境装等，属性失真。
--   allowTokens = true 时把套装兑换物也收进来（团本页签要，属性页签不要）。
--------------------------------------------------------------
function addon.BuildEntryFor(info, enc)
    enc = enc or {}
    local entry = BuildEntry(info, enc)

    -- 不可装备、但确实是首领掉落的套装兑换物
    if not entry and enc.allowTokens and type(info) == "table" and info.itemID
        and not IsSecret(info.itemID) and IsTokenItem(info.itemID) then
        entry = BuildTokenEntry(info, enc)
    end
    if not entry then return nil end

    if enc.bossIndex and not entry.bossIndex then entry.bossIndex = enc.bossIndex end

    if enc.raidMode then
        local baseLink = entry.baseLink
        -- 手册没给链接（有时只给 itemID）：用客户端自己的物品链接兜底，
        -- 否则这件团队副本装备读不到属性，属性页签就会把它漏掉
        if not baseLink and type(addon.GetItemInfo) == "function" then
            local ok2, _, link = pcall(addon.GetItemInfo, entry.itemID)
            if ok2 and type(link) == "string" and link ~= "" and not IsSecret(link) then
                baseLink = link
                entry.baseLink = link
            end
        end
        if entry.isToken then
            -- 兑换物没有属性可算：别让它进 AutoFill 的待补算队列
            entry.stats        = {}
            entry.rawStats     = nil
            entry.ilvl         = 0
            entry.link         = baseLink
            entry.needsRefresh = false
        elseif enc.forceMyth then
            -- 兑换后的套装部件：按"神话 6/6"口径展示（334 装等），
            -- 不跟团本的"物品自身数值"走 —— 官方给的是 219 的基础版。
            ApplyMythData(entry, enc.specID)
            entry.isRaid      = true
            entry.needsRefresh = false
            return entry
        elseif baseLink then
            local s, r = ComputeStats(baseLink)
            entry.stats    = s or {}
            entry.rawStats = r or {}
            entry.ilvl     = GetItemILvl(baseLink, entry.itemID) or 0
            entry.link     = baseLink
        else
            -- 链接还没拿到：不要留 Myth 口径的数值，标记待补算
            entry.stats        = {}
            entry.rawStats     = nil
            entry.ilvl         = 0
            entry.link         = nil
            entry.needsRefresh = true
        end
        entry.myth        = false
        entry.pendingMyth = false
        entry.isRaid      = true
    end

    return entry
end

-- 把条目挂到列表/索引上（同一 itemID 只会存在一份）
local function AddLootEntry(entry)
    if not entry or not entry.itemID then return nil end
    local existing = byItemIDFresh[entry.itemID]
    if existing then return existing end

    byItemIDFresh[entry.itemID] = entry
    knownItemIDs[entry.itemID] = true
    loot[#loot + 1] = entry

    if entry.slotKey and entry.slotKey ~= "" then
        local bucket = bySlotFresh[entry.slotKey]
        if not bucket then
            bucket = {}
            bySlotFresh[entry.slotKey] = bucket
        end
        bucket[#bucket + 1] = entry
    end

    local dungeonBucket = byDungeonFresh[entry.instanceID]
    if dungeonBucket then
        dungeonBucket[#dungeonBucket + 1] = entry
    end

    return entry
end

--------------------------------------------------------------
-- Collect loot for one encounter. Returns true when the journal
-- data for this encounter was available.
--------------------------------------------------------------
function addon:CollectEncounter(enc)
    if not SelectJournalInstance(enc.journalID or enc.instanceID) then
        return false            -- 手册还没法选中这个副本（分层未就绪）
    end
    SafeCall(EJ_SetDifficulty, MPLUS_DIFFICULTY)
    -- 注意：这里不再调用 EJ_SetLootFilter。
    -- 那个接口改的是"副本手册"的全局筛选状态，会让冒险指南跟着变，
    -- 而且并不会真的过滤 GetLootInfoByIndex 的返回，等于白改。
    -- 职业/专精筛选改由 ItemDB.lua 在本地完成。
    SafeCall(EJ_SelectEncounter, enc.encounterID)

    local readAny = false
    local missStreak = 0
    for lootIdx = 1, MAX_LOOT_PER_ENCOUNTER do
        local info = GetLootEntry(lootIdx)
        if info then
            missStreak = 0
            readAny = true
            local itemID = info.itemID
            if itemID and not IsSecret(itemID) then
                ejSeen[itemID] = true
                local existing = byItemIDFresh[itemID]
                if existing then
                    -- 静态兜底先占位的条目：补上首领名与手册链接
                    if (not existing.bossName or existing.bossName == "") and enc.encounterName then
                        existing.bossName = enc.encounterName
                    end
                    if (not existing.dungeonName or existing.dungeonName == "") and enc.dungeonName then
                        existing.dungeonName = enc.dungeonName
                    end
                    if (not existing.encounterID or existing.encounterID == 0) and enc.encounterID then
                        existing.encounterID = enc.encounterID
                        existing.journalID = enc.journalID or existing.journalID
                        existing.instanceID = enc.instanceID or existing.instanceID
                    end
                    if info.link and not IsSecret(info.link) and not existing.baseLink then
                        existing.baseLink = info.link
                        ApplyMythData(existing, enc.specID)
                    end
                else
                    AddLootEntry(BuildEntry(info, enc))
                end
            end
        else
            -- 手册的掉落列表偶尔会夹着读不出来的条目（占位/还没下发）。
            -- 以前读到一条就 break，后面的装备整段丢掉 —— 列表"不全"就是这么来的。
            -- 现在容忍连续若干次空洞，连续读空超过阈值才认为真的到底了。
            missStreak = missStreak + 1
            if missStreak >= LOOT_INDEX_MISS_TOLERANCE then break end
        end
    end

    if not readAny then
        -- 第一次读到空当作"手册还没加载完"，再读一次仍为空才认定该首领
        -- 当前专精确实没有掉落，避免整轮扫描被一个空首领卡住。
        local key = tostring(enc.journalID) .. "-" .. tostring(enc.encounterID)
        encounterTries[key] = (encounterTries[key] or 0) + 1
        return encounterTries[key] >= 2
    end

    ejHasData[enc.instanceID] = true
    return true
end

--------------------------------------------------------------
-- Publish: 把本轮收集到的数据挂到 addon 上
--   （表是引用共享的，后续补到的首领名/属性会直接反映出来）
--------------------------------------------------------------
function addon:PublishData()
    -- scanLoot 是"未按职业过滤"的完整抓取结果，也是写进存档的装备池来源
    self.scanLoot = loot
    self.byItemID = byItemIDFresh

    if #dungeonsFresh > 0 then
        self.dungeons = dungeonsFresh
    end

    -- 界面看到的 allLoot / bySlot / byDungeon 是过滤后的视图
    self:ApplyClassFilter()

    dataReady = #loot > 0
    if dataReady and self.StartNameWatcher then
        self:StartNameWatcher()
    end
    if self.OnDataReady then
        self:OnDataReady()
    end
end

--------------------------------------------------------------
-- 切换专精前：把"护甲/武器却没有主属性"的可疑条目再算一次
--   这些条目多半是抓取时物品库还没下发、属性表读不出来。
--   算不到的不会被判成"无主属性"（GetItemClassCompat 会返回 known=false），
--   所以这里只会修正能修正的，不会误杀。
--   返回修正的条数。
--------------------------------------------------------------
function addon:RecomputeSpecCompatibility()
    local pool = self.pool
    if type(pool) ~= "table" or #pool == 0 then return 0 end
    if not addon.GetItemClassCompat or not addon.SlotRequiresPrimary then return 0 end

    local fixed = 0
    for _, entry in ipairs(pool) do
        -- 套装部件的职业由静态表钉死，**绝不能**再用甲种/属性反推覆盖
        -- （皮甲四职业共用，覆盖后德鲁伊下会冒出盗贼套装）
        if entry.itemID and not entry.isTierPiece
            and entry.pri == nil and addon.SlotRequiresPrimary(entry.slotKey) then
            local m, p, known = addon.GetItemClassCompat(entry.itemID, entry.baseLink)
            if m and m ~= 0 then entry.clsMask = m end
            if known then
                entry.pri, entry.priKnown = p, true
                fixed = fixed + 1
            else
                -- 护甲/武器不可能没有主属性：这是"没读到"，不是"没有"。
                -- 旧存档可能把它登记成了"已确认无主属性"，这里改回未知。
                entry.priKnown = false
            end
        end
    end
    return fixed
end

--------------------------------------------------------------
-- 本地职业 / 专精过滤
--   数据源：addon.pool（存档装备池，全职业通用）
--           池子还没建好时退回本轮扫描结果
--   产出：  allLoot / bySlot / byDungeon  —— 地下城页签 + 属性页签
--           allRaid                       —— 团队副本页签（见 BrowseByRaid）
--   只做一次内存遍历，切换职业是"瞬间"的，不会触发任何重扫。
--------------------------------------------------------------
function addon:ApplyClassFilter()
    local pool = self.pool
    local fromPool = type(pool) == "table" and #pool > 0

    local classID, specID = self.currentClassID, self.currentSpecID
    local out, outRaid = {}, {}
    local bySlotB, byDungeonB, byRaidInst = {}, {}, {}
    local byID = {}
    local dungeons = {}

    ------------------------------------------------------------
    -- ① 池子路径：一份数据搞定所有职业
    ------------------------------------------------------------
    if fromPool then
        local dungeonSeen = {}
        for _, entry in ipairs(pool) do
            byID[entry.itemID] = entry

            -- 只保留"当前版本关注范围"：8 个大秘境 + 3 个团本。
            -- 池子是合并写入的，旧赛季/旧资料片的条目可能还在里面。
            if addon.IsInCurrentScope(entry) then
                -- 地下城侧栏：不受职业筛选影响，否则换职业后有些本会"消失"
                if not entry.isRaid and entry.instanceID and not dungeonSeen[entry.instanceID] then
                    dungeonSeen[entry.instanceID] = true
                    dungeons[#dungeons + 1] = {
                        instanceID = entry.instanceID,
                        journalID  = entry.journalID or entry.instanceID,
                        name       = entry.dungeonName ~= "" and entry.dungeonName
                                     or string.format(addon.L["DUNGEON_PLACEHOLDER"],
                                          tostring(entry.instanceID)),
                        bosses     = {},
                    }
                end

                if self.EntryUsableForClass(entry, classID, specID) then
                    local bucket = entry.isRaid and outRaid or out
                    bucket[#bucket + 1] = entry

                    if entry.slotKey and entry.slotKey ~= "" then
                        local sb = bySlotB[entry.slotKey]
                        if not sb then sb = {}; bySlotB[entry.slotKey] = sb end
                        sb[#sb + 1] = entry
                    end

                    if entry.isRaid then
                        local ji = entry.journalID or entry.instanceID or 0
                        local ri = byRaidInst[ji]
                        if not ri then ri = {}; byRaidInst[ji] = ri end
                        ri[#ri + 1] = entry
                    else
                        local iid = entry.instanceID or 0
                        local bucket2 = byDungeonB[iid]
                        if not bucket2 then bucket2 = {}; byDungeonB[iid] = bucket2 end
                        bucket2[#bucket2 + 1] = entry
                    end
                end
            end
        end

        -- 池子按副本名排过序，这里保持即可
        if #dungeons > 0 then
            self.dungeons = dungeons
        end

    ------------------------------------------------------------
    -- ② 首次抓数据：直接对扫描结果做同一套过滤
    ------------------------------------------------------------
    else
        local source = self.scanLoot
        if type(source) ~= "table" or #source == 0 then source = {} end
        local raidSource = self.raidLoot or {}

        for _, entry in ipairs(source) do
            byID[entry.itemID] = entry
            if addon.IsInCurrentScope(entry) and self.EntryUsableForClass(entry, classID, specID) then
                out[#out + 1] = entry
                if entry.slotKey and entry.slotKey ~= "" then
                    local sb = bySlotB[entry.slotKey]
                    if not sb then sb = {}; bySlotB[entry.slotKey] = sb end
                    sb[#sb + 1] = entry
                end
                local iid = entry.instanceID or 0
                local bucket2 = byDungeonB[iid]
                if not bucket2 then bucket2 = {}; byDungeonB[iid] = bucket2 end
                bucket2[#bucket2 + 1] = entry
            end
        end

        for _, entry in ipairs(raidSource) do
            byID[entry.itemID] = entry
            if addon.IsInCurrentScope(entry) and self.EntryUsableForClass(entry, classID, specID) then
                outRaid[#outRaid + 1] = entry
                if entry.slotKey and entry.slotKey ~= "" then
                    local sb = bySlotB[entry.slotKey]
                    if not sb then sb = {}; bySlotB[entry.slotKey] = sb end
                    sb[#sb + 1] = entry
                end
                local ji = entry.journalID or entry.instanceID or 0
                local ri = byRaidInst[ji]
                if not ri then ri = {}; byRaidInst[ji] = ri end
                ri[#ri + 1] = entry
            end
        end
    end

    self.allLoot   = out
    self.allRaid   = outRaid
    self.bySlot    = bySlotB
    self.byDungeon = byDungeonB
    self.byItemID  = byID
    self.raidByInstance = byRaidInst

    -- 属性页签用：地下城 + 团队副本
    --   套装兑换物没有属性，不进属性池（否则属性页签会被一堆空行占满）
    local statsPool = {}
    for _, e in ipairs(out) do statsPool[#statsPool + 1] = e end
    for _, e in ipairs(outRaid) do
        if not e.isToken then statsPool[#statsPool + 1] = e end
    end
    self.statsPool = statsPool

    -- 团队副本页签的两级目录也按同一份过滤结果重建
    if self.RebuildRaidFromPool then
        pcall(function() self:RebuildRaidFromPool() end)
    end

    dataReady = (#out + #outRaid) > 0
        or (#(self.scanLoot or {}) > 0)
        or (#(self.pool or {}) > 0)

    -- 诊断：选了专精时，实际被"主属性不符"挡掉了多少件
    --   （"全部专精"能看、当前专精不能看 → 真正的专精差异）
    --   用来确认天赋筛选真的生效：/dl debug 会打印这个数字。
    if specID and specID ~= 0 then
        local blocked = 0
        local scanList = fromPool and pool or (self.scanLoot or {})
        for _, entry in ipairs(scanList) do
            if addon.IsInCurrentScope(entry)
                and self.EntryUsableForClass(entry, classID, 0)
                and not self.EntryUsableForClass(entry, classID, specID) then
                blocked = blocked + 1
            end
        end
        if #(self.raidLoot or {}) > 0 then
            for _, entry in ipairs(self.raidLoot) do
                if addon.IsInCurrentScope(entry)
                    and self.EntryUsableForClass(entry, classID, 0)
                    and not self.EntryUsableForClass(entry, classID, specID) then
                    blocked = blocked + 1
                end
            end
        end
        self.specFilterCount = blocked
    else
        self.specFilterCount = 0
    end
end

--------------------------------------------------------------
-- Finalize: 结算本轮扫描（可重复调用，只做发布/存盘）
--------------------------------------------------------------
function addon:FinalizeData()
    if finalized then
        self:PublishData()
        return
    end
    finalized = true

    if eventFrame:IsEventRegistered("EJ_LOOT_DATA_RECIEVED") then
        eventFrame:UnregisterEvent("EJ_LOOT_DATA_RECIEVED")
    end
    eventFrame:SetScript("OnEvent", nil)

    -- 手册确认过数据的副本：清掉手册里没有的静态占位
    PruneUnconfirmedFallback()

    self:FixMissingEJLinks()
    self:PublishData()

    -- 扫描结束，把副本手册的浏览位置还给冒险指南
    self:EndEJQuiet()
    self.dungeonScanDone = true
    self.scanCompleted = (#loot > 0)

    if #loot == 0 then
        if not dataReady then
            print(addon.PREFIX .. addon.L["SCAN_FAILED"])
        end
        return
    end

    self:QueueMissingItemData(scanGen)

    -- 装备池到手之后，再按冒险指南的专精战利品筛选扫一遍
    --   （SpecLoot.lua）：给每件装备打"哪些专精能吃"的标记。
    --   这一步必须放在"无筛选全量扫描"之后 —— 它会临时接管手册的筛选状态，
    --   反过来做会让装备池只剩某一个专精的子集。
    if addon.StartSpecLootScan then
        C_Timer.After(1.5, function() addon:StartSpecLootScan() end)
    end
end

--------------------------------------------------------------
-- Async touch-up for entries that were missing link/stats/ilvl
--   物品首次扫描时客户端可能还没缓存，加载完成后重算神话 6/6 属性。
--------------------------------------------------------------
function addon:QueueMissingItemData(gen)
    local todo = {}
    for _, entry in ipairs(loot) do
        local missingStats = next(entry.stats) == nil
        if entry.pendingMyth or not entry.myth or entry.ilvl == 0 or missingStats
            or not entry.name then
            todo[#todo + 1] = entry
        end
        if #todo >= 400 then break end
    end
    if #todo == 0 then return end

    local specID = self.currentSpecID

    local remaining = #todo
    local done = false
    local function Finish()
        if done or gen ~= scanGen then return end
        done = true
        if self.OnDataReady then self:OnDataReady() end
    end

    local function Step()
        remaining = remaining - 1
        if remaining <= 0 then Finish() end
    end

    -- 有些物品客户端始终加载不出来（ID 过期 / 数据未下发），
    -- 不能因此永远不刷新界面。
    C_Timer.After(4, Finish)

    local canRequest = type(C_Item) == "table" and type(C_Item.RequestLoadItemDataByID) == "function"

    for _, entry in ipairs(todo) do
        if canRequest then pcall(C_Item.RequestLoadItemDataByID, entry.itemID) end

        local ok, item = pcall(Item.CreateFromItemID, Item, entry.itemID)
        if ok and item then
            pcall(item.ContinueOnItemLoad, item, function()
                if gen == scanGen then
                    pcall(function()
                        local itemName = item:GetItemName()
                        if itemName and not IsSecret(itemName) then entry.name = itemName end
                        local itemIcon = AcceptIcon(item:GetItemIcon())
                        if itemIcon then
                            entry.icon = itemIcon
                        elseif not entry.icon then
                            entry.icon = GetItemIconID(entry.itemID)
                        end
                        local itemLink = item:GetItemLink()
                        if itemLink and not IsSecret(itemLink) and not entry.baseLink then
                            entry.baseLink = itemLink
                        end

                        -- 物品数据已就绪：重算神话 6/6 链接与属性
                        ApplyMythData(entry, specID)
                    end)
                end
                Step()
            end)
        else
            Step()
        end
    end
end

--------------------------------------------------------------
-- 名称补全看门狗：物品库是冷的时，名字要等服务器下发。
--   持续重试若干次；始终拿不到就标记为"未知装备"，界面不会再显示 itemID。
--------------------------------------------------------------
function addon:StartNameWatcher()
    if self.nameWatcherRunning then return end
    self.nameWatcherRunning = true

    local runs = 0
    local function Tick()
        runs = runs + 1
        local missing = 0
        local missingIcons = 0

        for _, entry in ipairs(self.allLoot or {}) do
            -- 图标同样可能比名字晚到，缺了就再解析一次
            if entry.icon == nil then
                entry.icon = GetItemIconID(entry.itemID)
                if entry.icon == nil then missingIcons = missingIcons + 1 end
            end
            if not entry.name then
                local resolved = ResolveItemName(entry.itemID)
                if resolved then
                    entry.name = resolved
                else
                    missing = missing + 1
                    if type(C_Item) == "table" and type(C_Item.RequestLoadItemDataByID) == "function" then
                        pcall(C_Item.RequestLoadItemDataByID, entry.itemID)
                    end
                end
            end
        end

        if (missing > 0 or missingIcons > 0) and runs < 12 then
            C_Timer.After(5, Tick)
            return
        end

        -- 重试用尽：仍然没有名字的条目标记为"未知装备"
        if missing > 0 then
            for _, entry in ipairs(self.allLoot or {}) do
                if not entry.name then entry.nameUnknown = true end
            end
        end

        self.nameWatcherRunning = false
        if addon.OnDataReady then addon:OnDataReady() end
    end

    C_Timer.After(3, Tick)
end

--------------------------------------------------------------
-- 物品数据在打开界面之后才加载完的情况：
--   监听 ITEM_DATA_LOAD_RESULT，补名字/图标/链接并刷新当前页。
--------------------------------------------------------------
local itemWaiter = CreateFrame("Frame")
itemWaiter:RegisterEvent("ITEM_DATA_LOAD_RESULT")

local refreshQueued = false
local function QueueViewRefresh()
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.2, function()
        refreshQueued = false
        if addon.OnDataReady then addon:OnDataReady() end
    end)
end

itemWaiter:SetScript("OnEvent", function(_, _, itemID, success)
    if not itemID or success == false then return end
    local entry = (addon.byItemID and addon.byItemID[itemID]) or byItemIDFresh[itemID]
    if not entry then return end

    local name = ResolveItemName(itemID)
    local icon = GetItemIconID(itemID)
    local changed = false
    if name and entry.name ~= name then entry.name = name; changed = true end
    if icon and entry.icon ~= icon then entry.icon = icon; changed = true end
    if not entry.baseLink then
        local ok, _, link = pcall(addon.GetItemInfo, itemID)
        if ok and type(link) == "string" and not IsSecret(link) then
            entry.baseLink = link
            changed = true
        end
    end

    if changed then
        ApplyMythData(entry, addon.currentSpecID)
        QueueViewRefresh()
    end
end)

--------------------------------------------------------------
-- 兜底：用静态掉落表把本赛季副本填满
--   手册不可用时（登录初期、EJ 接口变动）界面不会是空的；
--   手册可用后 CollectEncounter 会补上首领名和更准确的链接。
--------------------------------------------------------------
local function SeedFallbackLoot(specID)
    local added = 0
    for _, dg in ipairs(dungeonsFresh) do
        local ids = dg.cmID and SEASON_LOOT_FALLBACK[dg.cmID]
        if ids then
            for _, itemID in ipairs(ids) do
                if not byItemIDFresh[itemID] then
                    local entry = BuildEntry({ itemID = itemID }, {
                        dungeonName   = dg.name,
                        encounterName = "",
                        instanceID    = dg.instanceID,
                        encounterID   = 0,
                        specID        = specID,
                    })
                    if entry then
                        entry.fromFallback = true
                        AddLootEntry(entry)
                        added = added + 1
                    end
                end
            end
        end
    end
    return added
end

--------------------------------------------------------------
-- 逐个副本扫手册：选副本 → 选难度 → 逐首领读掉落
--   返回本副本读到的数据（0 = 手册这一轮不可用）
--------------------------------------------------------------
-- 不同版本 EJ_GetEncounterInfoByIndex 的参数个数不一样（少数版本要带副本 ID）
local function GetEncounterByIndex(idx, journalID)
    local name, desc, encID = SafeCall(EJ_GetEncounterInfoByIndex, idx)
    if not name and journalID then
        name, desc, encID = SafeCall(EJ_GetEncounterInfoByIndex, idx, journalID)
    end
    return name, desc, encID
end

--------------------------------------------------------------
-- 兜底首领表（万一 EJ_GetEncounterInfoByIndex 不可用/返回空，
--   仍然能按 encounterID 直接选中首领读掉落；名字用 EJ_GetEncounterInfo 取）
--------------------------------------------------------------
local SEASON_ENCOUNTERS_FALLBACK = {
    [249] = { 2139, 2140, 2142, 2143 },           -- 诸王之眠
    [250] = { 2124, 2125, 2126, 2127 },           -- 塞塔里斯神庙
    [399] = { 2606, 2609, 2623 },                 -- 红玉新生法池
    [584] = { 3199, 3200, 3201, 3202 },           -- 夺目谷
    [585] = { 3285, 3286, 3287 },                 -- 虚空之痕竞技场
    [586] = { 3207, 3208, 3209 },                 -- 纳洛拉克的洞穴
    [587] = { 3101, 3102, 3103, 3105 },           -- 密谋小径
    [588] = { 3456, 3457, 3458 },                 -- 毒牙祭坛
}

function addon:ScanJournal(gen, instList)
    if gen ~= scanGen then return 0 end

    local okCount = 0
    local specID = self.currentSpecID or 0

    -- 抓的必须是"全部职业 / 全部专精"的完整掉落（见 PushAllLootFilter）
    local filterToken = self.PushAllLootFilter and self:PushAllLootFilter() or nil

    for _, inst in ipairs(instList) do
        if gen ~= scanGen then break end

        if SelectJournalInstance(inst.journalID) then
            SafeCall(EJ_SetDifficulty, MPLUS_DIFFICULTY)
            -- 不设战利品筛选：抓的是"全部职业都能看到的完整掉落"，
            -- 之后由本地筛选按职业/专精过滤（见 ItemDB.lua）。

            local bossIdx = 1
            local found = false
            local bossTotal, bossWithData = 0, 0
            while bossIdx <= 60 do
                local encounterName, _, journalEncounterID =
                    GetEncounterByIndex(bossIdx, inst.journalID)
                if not encounterName then break end

                if journalEncounterID then
                    bossTotal = bossTotal + 1
                    local haveData = self:CollectEncounter({
                        journalID     = inst.journalID,
                        instanceID    = inst.instanceID,
                        encounterID   = journalEncounterID,
                        encounterName = encounterName,
                        dungeonName   = inst.name,
                        specID        = specID,
                    })
                    if haveData then
                        found = true
                        bossWithData = bossWithData + 1
                    end
                end
                bossIdx = bossIdx + 1
            end

            -- 索引枚举拿不到首领：用静态首领表兜底
            if bossIdx == 1 then
                local fallback = inst.cmID and SEASON_ENCOUNTERS_FALLBACK[inst.cmID]
                if fallback then
                    for _, encID in ipairs(fallback) do
                        local name = SafeCall(EJ_GetEncounterInfo, encID) or ""
                        bossTotal = bossTotal + 1
                        local haveData = self:CollectEncounter({
                            journalID     = inst.journalID,
                            instanceID    = inst.instanceID,
                            encounterID   = encID,
                            encounterName = name,
                            dungeonName   = inst.name,
                            specID        = specID,
                        })
                        if haveData then
                            found = true
                            bossWithData = bossWithData + 1
                        end
                    end
                end
            end

            -- 只有"所有首领都读到掉落"的副本才认为手册数据完整
            if bossTotal > 0 and bossWithData >= bossTotal then
                ejComplete[inst.instanceID] = true
            end

            if found then okCount = okCount + 1 end
        end
    end

    -- 把玩家原来的战利品筛选还回去（手动跳过扫描时也要还）
    if filterToken and self.PopAllLootFilter then self:PopAllLootFilter(filterToken) end

    -- 读到东西就立刻发给界面（首领名是逐个副本补上的，不必等全部扫完）
    if okCount > 0 then
        self:PublishData()
    end

    return okCount
end

--------------------------------------------------------------
-- 副本手册（EJ）"静默模式"
--   扫描必然要 EJ_SelectTier / EJ_SelectInstance / EJ_SetDifficulty，
--   而这些改的是全局状态 —— 冒险指南（EncounterJournal）读的是同一份，
--   所以扫描前记下当前浏览位置，扫描后原样恢复，两边互不干扰。
--------------------------------------------------------------
local ejSavedState

-- 调试输出（/dl test 打开后才打印）
local function Trace(fmt, ...)
    if not addon.testMode then return end
    print("|cff00ccff[DoctorLoot]|r " .. string.format(fmt, ...))
end

local function PeekEJ(fn)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn)
    if ok then return a end
    return nil
end

function addon:BeginEJQuiet()
    if ejSavedState then return end
    ejSavedState = {
        tier       = PeekEJ(EJ_GetCurrentTier),
        instance   = PeekEJ(EJ_GetCurrentInstance),
        encounter  = PeekEJ(EJ_GetCurrentEncounter),
        difficulty = PeekEJ(EJ_GetDifficulty),
    }
end

function addon:EndEJQuiet()
    -- 战利品筛选一并收尾（扫描正常结束时会先 pop，这里是出错时的兜底）
    if self.RestoreLootFilter then self:RestoreLootFilter() end

    local saved = ejSavedState
    if not saved then return end
    ejSavedState = nil


    Trace("EJ quiet restore: tier=%s instance=%s encounter=%s diff=%s",
        tostring(saved.tier), tostring(saved.instance),
        tostring(saved.encounter), tostring(saved.difficulty))

    -- 按"层 → 副本 → 首领 → 难度"的顺序恢复，能恢复多少算多少
    if saved.tier then SafeCall(EJ_SelectTier, saved.tier) end
    if saved.instance then pcall(EJ_SelectInstance, saved.instance) end
    if saved.encounter and type(EJ_SelectEncounter) == "function" then
        pcall(EJ_SelectEncounter, saved.encounter)
    end
    if saved.difficulty then SafeCall(EJ_SetDifficulty, saved.difficulty) end

    -- 冒险指南如果开着，让它按恢复后的位置重画一次，避免停在中间状态
    if EncounterJournal then
        C_Timer.After(0, function()
            if EncounterJournal:IsShown() and type(EncounterJournal_Update) == "function" then
                pcall(EncounterJournal_Update)
            end
        end)
    end
end

--------------------------------------------------------------
-- 扫描期的"战利品筛选"接管
--
--   副本手册的掉落列表是跟着**战利品筛选（职业/专精）**走的。玩家只要在
--   冒险指南里把筛选调成自己的职业专精，GetLootInfoByIndex 读回来的就
--   只剩那一个专精的清单 —— 全量扫描抓到的装备池会永久缺一大块
--   （症状：装备显示不全、别的职业的套装兑换物一件都没有）。
--
--   所以扫描期间强制切到"全部职业 / 全部专精"，扫完原样还回去。
--   客户端不认这个取值（或没有接口）就整套放弃，绝不留中间态。
--------------------------------------------------------------
local function GetLootFilter()
    if type(EJ_GetLootFilter) ~= "function" then return nil end
    local ok, c, s = pcall(EJ_GetLootFilter)
    if not ok then return nil end
    if c == nil and s == nil then return { class = 0, spec = 0, known = false } end
    return { class = c or 0, spec = s or 0, known = true }
end

local function IsAllLootFilter(f)
    if not f then return false end
    return (f.class == 0 or f.class == nil) and (f.spec == 0 or f.spec == nil)
end

-- 已经接管但还没还回去的那一次（扫描中途出错时靠它自愈）
local pendingLootFilter

function addon:PushAllLootFilter()
    if type(EJ_SetLootFilter) ~= "function" then return nil end

    -- 上一次没收尾（扫描中途报错）：先把玩家的设置还回去再重新接管
    if pendingLootFilter then self:RestoreLootFilter() end

    local saved = GetLootFilter()
    if saved and IsAllLootFilter(saved) then
        return { saved = saved, changed = false }      -- 已经是"全部"，不用动
    end

    local applied
    if pcall(EJ_SetLootFilter, 0, 0) then
        applied = true
    else
        applied = pcall(EJ_SetLootFilter, nil, nil)
    end

    -- 读回来校验：值没变（还是玩家那一套）说明这个客户端不认 0/0
    if applied then
        local now = GetLootFilter()
        if now ~= nil and not IsAllLootFilter(now) then applied = false end
    end

    if not applied then
        if saved then pcall(EJ_SetLootFilter, saved.class or 0, saved.spec or 0) end
        return nil
    end

    local token = { saved = saved, changed = true }
    pendingLootFilter = token
    return token
end

function addon:PopAllLootFilter(token)
    if pendingLootFilter == token then pendingLootFilter = nil end
    if type(token) ~= "table" or not token.changed then return end
    if type(EJ_SetLootFilter) ~= "function" then return end
    local saved = token.saved
    pcall(EJ_SetLootFilter, (saved and saved.class) or 0, (saved and saved.spec) or 0)
end

-- 兜底：扫描过程中途报错时，把玩家的战利品筛选还原（无 pending 时是空操作）
function addon:RestoreLootFilter()
    local token = pendingLootFilter
    pendingLootFilter = nil
    if type(token) ~= "table" or not token.changed then return end
    if type(EJ_SetLootFilter) ~= "function" then return end
    local saved = token.saved
    pcall(EJ_SetLootFilter, (saved and saved.class) or 0, (saved and saved.spec) or 0)
end

--------------------------------------------------------------
-- 登录后台任务：补算属性 + 补齐团队副本数据
--   这两件事以前都靠"用户自己点开对应页签"才会发生，导致：
--     · 属性页签里团队副本装备缺失（团队副本没扫过就没数据）
--     · 旧存档里属性/主属性是空的条目一直空着
--------------------------------------------------------------
function addon:ScheduleStartupFill()
    if self.startupFillScheduled then return end
    self.startupFillScheduled = true

    C_Timer.After(2, function()
        if addon.StartDataAutoFill then addon:StartDataAutoFill() end
    end)

    -- 池子里团队副本不全（旧存档 / 上次没扫成功）：后台补扫一次。
    --   判据是"当前版本 3 个团本覆盖了几个"，缺一个都算不全 ——
    --   只看"有没有任意团本数据"会漏掉扫到一半的情况。
    C_Timer.After(6, function()
        if addon.poolBuilding or addon.raidScanRunning then return end

        local have, want = 0, 0
        if addon.PoolRaidCount then have, want = addon:PoolRaidCount() end

        if want == 0 then
            if addon.PoolHasRaid and addon:PoolHasRaid() then return end
            if addon.EnsureRaidData then addon:EnsureRaidData(false) end
            return
        end
        if have >= want then return end
        -- 池子已有部分团本时，普通路径会直接复用池子不再扫描，所以这里要强制扫
        if addon.EnsureRaidData then addon:EnsureRaidData(true) end
    end)

    -- 专精标记缺失（旧存档 / 上次没扫成功 / 换了赛季）：
    --   等副本手册就绪后补扫一次。这是"换专精列表会变"的唯一数据来源。
    C_Timer.After(10, function()
        if addon.specScanRunning or addon.poolBuilding then return end
        if not addon.StartSpecLootScan then return end
        addon:StartSpecLootScan()
        -- 手册这时可能还没下发数据：失败则 20 秒后再试一次
        C_Timer.After(20, function()
            if addon.specScanRunning then return end
            if addon.specScanFailed and addon.StartSpecLootScan then
                addon.specScanFailed = false
                addon:StartSpecLootScan()
            end
        end)
    end)
end

--------------------------------------------------------------
-- InitData —— 插件唯一的入口
--   装备数据在一个游戏版本内是静态的：
--     · 存档里已有"本版本 + 本插件版本"抓的数据 → 直接展开、本地筛选
--     · 没有 / 版本对不上            → 走一次全量扫描（RunFullScan）
--
--   "版本对不上"的三种情况（见 ItemDB.PoolStaleReason）：
--     插件更新过（本地分类逻辑可能改了） / 游戏小版本更新 / 游戏 build 变了。
--   任何一种都强制重抓一次，保证存档里的数据和当前插件代码是配套的。
--------------------------------------------------------------
function addon:InitData(classID, specID)
    self.currentClassID = classID or self.currentClassID
    self.currentSpecID  = specID or self.currentSpecID

    -- 上次解析出的"当前版本范围"先装回去：不重新扫手册也能正确过滤旧数据
    if not addon.scopeApplied then
        addon.scopeApplied = true
        if addon.ApplyStoredScope then addon.ApplyStoredScope() end
    end

    if self:IsPoolValid() and self:LoadPool() then
        self:ApplyClassFilter()
        if self.OnDataReady then self.OnDataReady() end
        self:ScheduleStartupFill()
        return
    end

    -- 已经在抓数据了：不要重复排队（否则会互相触发，一直重建）
    if self.poolBuilding then return end

    local reason = self:PoolStaleReason()
    local stamp  = self:GetPoolStamp()

    -- 戳记过期但格式还能读：先把旧数据挂上去显示，别让界面空着等重抓
    if reason and reason ~= "empty" and self:LoadPool(true) then
        self:ApplyClassFilter()
        if self.OnDataReady then self.OnDataReady() end
        self:ScheduleStartupFill()
    end

    if reason == "addon" and stamp then
        print(addon.PREFIX .. string.format(addon.L["POOL_STALE_ADDON"],
            tostring(stamp.addonVer or "?"), tostring(addon.version or "?")))
    elseif reason == "game" or reason == "build" then
        print(addon.PREFIX .. addon.L["POOL_STALE_AUTO"])
    elseif reason == "locale" then
        -- 客户端语言换了：池子里的名字是旧语言，必须按新语言重抓
        print(addon.PREFIX .. addon.L["POOL_LOCALE"])
    end

    self:RebuildPool("init")
end

--------------------------------------------------------------
-- RunFullScan: 解析本赛季副本 → 先出静态掉落 → 再异步补手册数据
--------------------------------------------------------------
function addon:RunFullScan(classID, specID)
    -- 专精标记扫描会临时接管副本手册的筛选状态：
    --   这时做全量扫描，抓到的只是某一个专精的子集 —— 等它跑完再来。
    if self.specScanRunning then
        local tries = (self.rescanWaitTries or 0) + 1
        self.rescanWaitTries = tries
        if tries <= 30 then
            C_Timer.After(1, function() addon:RunFullScan(classID, specID) end)
            return
        end
    end
    self.rescanWaitTries = nil

    scanGen = scanGen + 1
    local gen = scanGen
    self.scanGen = gen

    ResetScanState()
    dataReady = false
    self.mapIDToInstance = {}

    self.currentClassID = classID or self.currentClassID
    self.currentSpecID  = specID or self.currentSpecID

    -- 扫描期间保存/恢复副本手册的浏览状态，避免把冒险指南带跑
    self:BeginEJQuiet()
    SafeCall(EJ_SetDifficulty, MPLUS_DIFFICULTY)

    -- 本赛季大秘境列表：
    --   **以挑战模式赛季表为准**（C_ChallengeMode.GetMapTable）——
    --   赛季轮换 / 游戏更新加本，这里会自己变，不用改插件。
    --   静态表只做两件事：① 定展示顺序；② 接口不可用时兜底。
    --   以前要求"API 给出的 cmID 必须和静态表完全一致"，只要赛季一换
    --   就整个退回静态表，新副本永远出不来。
    local cmList = {}
    do
        local orderOf = {}
        for i, dg in ipairs(SEASON_DUNGEONS) do orderOf[dg.cmID] = i end

        local apiList
        local mapTable = SafeCall(GetMapTable)
        if type(mapTable) == "table" and #mapTable > 0 then
            apiList = {}
            for _, cmID in ipairs(mapTable) do
                if type(cmID) == "number" and cmID > 0 then
                    local name, mapID = SafeCall(GetMapUIInfo, cmID)
                    local known = SEASON_BY_CM[cmID]
                    apiList[#apiList + 1] = {
                        cmID  = cmID,
                        name  = (type(name) == "string" and name ~= "" and not IsSecret(name) and name)
                                or (known and known.name) or ("Dungeon " .. cmID),
                        mapID = (type(mapID) == "number" and mapID > 0 and mapID)
                                or (known and known.mapID),
                        -- 静态表里有的按静态顺序；没见过的新本排到后面（按 cmID）
                        order = orderOf[cmID] or (1000 + cmID),
                    }
                end
            end
            if #apiList == 0 then apiList = nil end
        end

        if apiList then
            table.sort(apiList, function(a, b)
                if a.order ~= b.order then return a.order < b.order end
                return a.cmID < b.cmID
            end)
            cmList = apiList
            self.seasonCMFromAPI = true
        else
            for _, dg in ipairs(SEASON_DUNGEONS) do
                cmList[#cmList + 1] = { cmID = dg.cmID, name = dg.name, mapID = dg.mapID }
            end
            self.seasonCMFromAPI = false
        end
        self.seasonCMCount = #cmList
    end

    local instances = ResolveSeasonInstances(cmList)
    if #instances == 0 then
        -- 挑战模式/手册接口都不认这些 ID 时，退回本赛季静态表，
        -- 至少保证副本池正确、列表有装备可看。
        for _, dg in ipairs(SEASON_DUNGEONS) do
            instances[#instances + 1] = {
                journalID  = dg.journalID,
                instanceID = dg.mapID,
                name       = addon.StaticDungeonName and addon.StaticDungeonName(dg) or dg.name,
                cmID       = dg.cmID,
                mapID      = dg.mapID,
            }
        end
    end
    if #instances == 0 then
        print(addon.PREFIX .. addon.L["SCAN_FAILED"])
        self.dungeonScanDone = true      -- 让装备池构建流程继续往下走，不要干等
        self:EndEJQuiet()
        return
    end

    -- 登记本轮解析出的赛季范围：装备池只保留这些副本的条目，
    -- 同时写进存档，保证下次登录（不扫手册）算出来的范围一致。
    do
        local dgScope = {}
        for _, inst in ipairs(instances) do
            dgScope[#dgScope + 1] = {
                journalID = inst.journalID,
                mapID     = inst.mapID or inst.instanceID,
                cmID      = inst.cmID,
                name      = inst.name,
            }
        end
        addon.SetCurrentScope({ dungeons = dgScope })
    end

    -- 副本列表（侧边栏）
    for _, inst in ipairs(instances) do
        dungeonsFresh[#dungeonsFresh + 1] = {
            instanceID = inst.instanceID,
            journalID  = inst.journalID,
            cmID       = inst.cmID,
            name       = inst.name or "?",
            bosses     = {},
        }
        byDungeonFresh[inst.instanceID] = byDungeonFresh[inst.instanceID] or {}
        if inst.cmID then
            self.mapIDToInstance[inst.cmID] = inst.instanceID
        end
    end

    -- ① 先填静态掉落（立即可见，不依赖手册）
    SeedFallbackLoot(self.currentSpecID or 0)
    self:PublishData()
    -- 落盘统一由 FinishPoolBuild 合并写装备池，这里不再写旧缓存
    self:QueueMissingItemData(gen)

    -- ② 再补手册数据（首领名 / 手册链接 / 静态表之外的新装备）
    --    手册 API 在异常情况下可能直接报错，这里兜住：报错了也只是没有首领名，
    --    静态掉落仍然在列表里。
    local ok = 0
    pcall(function() ok = self:ScanJournal(gen, instances) end)
    if ok >= #instances then
        -- 8 个本全部读到：直接结算
        self:FinalizeData()
        return
    end

    -- 手册还没就绪（或只读到一部分）：隔 3 秒重试，最多 4 次
    local attempt = 0
    local function Retry()
        if gen ~= scanGen or finalized then return end
        attempt = attempt + 1
        local okNow = 0
        pcall(function() okNow = addon:ScanJournal(gen, instances) end)
        if okNow >= #instances or attempt >= 4 then
            addon:FinalizeData()
        else
            C_Timer.After(3, Retry)
        end
    end
    C_Timer.After(3, Retry)

    -- 手册数据到手时会发这个事件：能提前补上首领名，不必等下一次重试
    if not eventFrame:IsEventRegistered("EJ_LOOT_DATA_RECIEVED") then
        eventFrame:RegisterEvent("EJ_LOOT_DATA_RECIEVED")
        eventFrame:SetScript("OnEvent", function(_, event)
            if event ~= "EJ_LOOT_DATA_RECIEVED" then return end
            eventFrame:UnregisterEvent("EJ_LOOT_DATA_RECIEVED")
            eventFrame:SetScript("OnEvent", nil)
            if gen ~= scanGen or finalized then return end
            local okNow = 0
            pcall(function() okNow = addon:ScanJournal(gen, instances) end)
            if okNow >= #instances then
                addon:FinalizeData()
            end
        end)
    end
end

--------------------------------------------------------------
-- Second pass: re-query EJ for items that had nil/plain links
--------------------------------------------------------------
function addon:FixMissingEJLinks()
    local numTiers = SafeCall(EJ_GetNumTiers)
    if numTiers and numTiers > 0 then
        SafeCall(EJ_SelectTier, numTiers)
    end
    SafeCall(EJ_SetDifficulty, MPLUS_DIFFICULTY)

    local needsFix = {}
    for _, entry in ipairs(self.allLoot) do
        -- 还没有神话 6/6 链接，或属性/装等没算出来
        if entry.pendingMyth or not entry.myth or entry.ilvl <= 0 or next(entry.stats) == nil then
            if entry.encounterID and entry.encounterID ~= 0 then
                local journalID = entry.journalID or entry.instanceID
                local key = tostring(journalID) .. "-" .. tostring(entry.encounterID)
                if not needsFix[key] then
                    needsFix[key] = { journalID = journalID, encounterID = entry.encounterID, entries = {} }
                end
                needsFix[key].entries[#needsFix[key].entries + 1] = entry
            end
        end
    end

    local specID = self.currentSpecID

    for _, group in pairs(needsFix) do
        if SelectJournalInstance(group.journalID) then
            SafeCall(EJ_SetDifficulty, MPLUS_DIFFICULTY)
            SafeCall(EJ_SelectEncounter, group.encounterID)

            local ejLookup = {}
            for idx = 1, MAX_LOOT_PER_ENCOUNTER do
                local info = GetLootEntry(idx)
                if not info then break end
                if info.itemID and info.link and not IsSecret(info.link) then
                    ejLookup[info.itemID] = info.link
                end
            end

            for _, entry in ipairs(group.entries) do
                local newLink = ejLookup[entry.itemID]
                if newLink then entry.baseLink = newLink end
                ApplyMythData(entry, specID)
            end
        end
    end
end

function addon:IsDataReady()
    return dataReady
end

-- 手册数据是否已经拿到（至少有一件装备知道是哪个首领掉的）
function addon:HasJournalData()
    for _, entry in ipairs(self.allLoot or {}) do
        if entry.bossName and entry.bossName ~= "" then return true end
    end
    return false
end

--------------------------------------------------------------
-- Sorting by stat priority (bitwise approach)
--------------------------------------------------------------
-- statPriority: ordered list of internal stat keys, index 1 = highest bit
-- Example: {CRIT, MASTERY, VERS, HASTE}, item with HASTE+MASTERY → bits = 0101
-- 1) Higher bit pattern ranks first
-- 2) Same bit pattern → compare stat values in priority order, higher first
function addon:SortByStatPriority(items, statPriority)
    if not statPriority or #statPriority == 0 then return items end

    local n = #statPriority
    local bitOf = {}     -- friendlyKey → bit value (highest priority = highest bit)
    local prioKeys = {}  -- ordered friendly keys
    for i, internalKey in ipairs(statPriority) do
        local fk = STAT_KEYS[internalKey]
        if fk then
            bitOf[fk] = 2 ^ (n - i)   -- pos 1 → highest bit
            prioKeys[#prioKeys + 1] = fk
        end
    end

    local function bitPattern(entry)
        local bits = 0
        for fk, bv in pairs(bitOf) do
            if entry.stats[fk] then
                bits = bits + bv
            end
        end
        return bits
    end

    table.sort(items, function(a, b)
        local ba, bb = bitPattern(a), bitPattern(b)
        if ba ~= bb then
            return ba > bb
        end
        for _, fk in ipairs(prioKeys) do
            local va = a.stats[fk] or 0
            local vb = b.stats[fk] or 0
            if va ~= vb then
                return va > vb
            end
        end
        return (a.itemID or 0) < (b.itemID or 0)
    end)

    return items
end

--------------------------------------------------------------
-- Filter helpers (return copies so callers can sort freely)
--------------------------------------------------------------
local function CopyList(src)
    if not src then return {} end
    local out = {}
    for i = 1, #src do out[i] = src[i] end
    return out
end

function addon:FilterBySlot(slotKey)
    return CopyList(self.bySlot[slotKey])
end

function addon:FilterByDungeon(instanceID)
    -- nil = "全部地下城"：用已经按职业/专精筛好的地下城全量列表，
    -- 不要再走 byDungeon[nil]，那只会得到空表。
    if instanceID == nil then
        return CopyList(self.allLoot)
    end
    return CopyList(self.byDungeon[instanceID])
end

-- Filter items: all secondary stats on the item must be in the enabled list
--   数据源是 statsPool —— 地下城 + 团队副本，切换职业后自动跟着变
--
--   四个副属性全开时的特殊处理：没有副属性的装备（部分饰品）以前会被
--   "hasAny == false" 直接丢掉 —— 这也是属性页签装备不全的原因之一。
--   全开时它们按"不违反任何筛选条件"放行，排在列表末尾（权重为 0）。
function addon:FilterByStats(enabledStats)
    local enabled = {}
    for _, statFriendly in ipairs(enabledStats) do
        enabled[statFriendly] = true
    end
    local includeStatless = (#enabledStats >= 4)   -- 4 = 暴击/急速/精通/全能全开
    local result = {}
    for _, entry in ipairs(self.statsPool or self.allLoot or {}) do
        local dominated = false
        local hasAny = false
        for fk in pairs(entry.stats) do
            hasAny = true
            if not enabled[fk] then
                dominated = true
                break
            end
        end
        if not dominated and (hasAny or includeStatless) then
            result[#result + 1] = entry
        end
    end
    return result
end

--------------------------------------------------------------
-- Cache（旧版：按 classID-specID 分桶）
--   2.2.0 起已被"版本化装备池"（DoctorLootDB.itemPool）取代，
--   登录与切职业都不再读写这里。保留代码只为兼容旧存档清理。
--------------------------------------------------------------
local MAX_CACHE_ENTRIES = 24
local MAX_CACHE_AGE = 30 * 24 * 3600   -- 30 days

function addon:GetCache()
    if not self.db or type(self.db.lootCache) ~= "table" then return nil end
    local cacheKey = (self.currentClassID or 0) .. "-" .. (self.currentSpecID or 0)
    local cache = self.db.lootCache[cacheKey]
    if type(cache) ~= "table" or type(cache.items) ~= "table" or #cache.items == 0 then
        return nil
    end
    -- 只有同一数据版本（同赛季、同为神话 6/6 口径）的缓存才可用
    if cache.cacheVersion ~= addon.CACHE_VERSION then return nil end
    return cache
end

function addon:SaveToCache()
    if not self.db then return end
    if type(self.db.lootCache) ~= "table" then self.db.lootCache = {} end
    if #self.allLoot == 0 then return end   -- never wipe a good cache

    local cacheKey = (self.currentClassID or 0) .. "-" .. (self.currentSpecID or 0)
    local items = {}
    for _, entry in ipairs(self.allLoot) do
        items[#items + 1] = {
            itemID = entry.itemID,
            name = entry.name,
            icon = entry.icon,
            quality = entry.quality,
            link = entry.link,
            baseLink = entry.baseLink,
            slotKey = entry.slotKey,
            stats = entry.stats,
            rawStats = entry.rawStats,
            dungeonName = entry.dungeonName,
            bossName = entry.bossName,
            instanceID = entry.instanceID,
            journalID = entry.journalID,
            encounterID = entry.encounterID,
            ilvl = entry.ilvl,
            myth = entry.myth,
        }
    end
    self.db.lootCache[cacheKey] = {
        items = items,
        time  = time(),
        build = addon.BUILD,
        cacheVersion = addon.CACHE_VERSION,
    }
    self:PruneCache()
end

function addon:PruneCache()
    local cache = self.db and self.db.lootCache
    if type(cache) ~= "table" then return end

    local now = time()
    for key, value in pairs(cache) do
        if type(value) ~= "table" or value.cacheVersion ~= addon.CACHE_VERSION
            or (value.time and (now - value.time) > MAX_CACHE_AGE) then
            cache[key] = nil
        end
    end

    -- keep only the most recent N spec caches
    local keys = {}
    for key, value in pairs(cache) do
        keys[#keys + 1] = { key = key, time = value.time or 0 }
    end
    if #keys > MAX_CACHE_ENTRIES then
        table.sort(keys, function(a, b) return a.time > b.time end)
        for i = MAX_CACHE_ENTRIES + 1, #keys do
            cache[keys[i].key] = nil
        end
    end
end

--------------------------------------------------------------
-- Cache: load loot data from SavedVariables (instant display)
--------------------------------------------------------------
function addon:LoadFromCache(cachedItems)
    self.allLoot = {}
    self.bySlot = {}
    self.byDungeon = {}
    self.byItemID = {}
    local dungeonSet = {}

    for _, ci in ipairs(cachedItems) do
        local entry = {
            itemID = ci.itemID,
            name = AcceptItemName(ci.name),
            icon = AcceptIcon(ci.icon),
            quality = ci.quality,
            link = ci.link,
            baseLink = ci.baseLink,
            slot = "",
            slotKey = ci.slotKey or "",
            stats = ci.stats or {},
            rawStats = ci.rawStats or {},
            dungeonName = ci.dungeonName or "",
            bossName = ci.bossName or "",
            instanceID = ci.instanceID or 0,
            journalID = ci.journalID or ci.instanceID or 0,
            encounterID = ci.encounterID or 0,
            ilvl = ci.ilvl or 0,
            myth = ci.myth,
        }
        self.allLoot[#self.allLoot + 1] = entry
        if entry.itemID then self.byItemID[entry.itemID] = entry end

        if entry.slotKey ~= "" then
            if not self.bySlot[entry.slotKey] then
                self.bySlot[entry.slotKey] = {}
            end
            self.bySlot[entry.slotKey][#self.bySlot[entry.slotKey] + 1] = entry
        end

        if entry.instanceID and entry.instanceID ~= 0 then
            if not self.byDungeon[entry.instanceID] then
                self.byDungeon[entry.instanceID] = {}
            end
            self.byDungeon[entry.instanceID][#self.byDungeon[entry.instanceID] + 1] = entry
            dungeonSet[entry.instanceID] = entry.dungeonName
        end
    end

    -- Rebuild dungeons list from cached data
    local rebuild = {}
    for instID, instName in pairs(dungeonSet) do
        rebuild[#rebuild + 1] = {
            instanceID = instID,
            name = instName or "",
            bosses = {},
        }
    end
    table.sort(rebuild, function(a, b) return a.name < b.name end)
    self.dungeons = rebuild

    dataReady = true
    if self.StartNameWatcher then
        self:StartNameWatcher()
    end
    if self.OnDataReady then
        self:OnDataReady()
    end
end

--------------------------------------------------------------
-- /dl debug : 排查用输出
--------------------------------------------------------------
function addon:PrintDebugInfo()
    local L = addon.L
    local prefix = addon.PREFIX
    print(prefix .. "v" .. tostring(addon.version) .. " / cache " .. tostring(addon.CACHE_VERSION))

    -- 装备数据池（版本化的全量数据，一个版本只抓一次）
    print(string.format(L["DBG_POOL"], addon.PoolSummary and addon:PoolSummary() or "?"))
    print(string.format(L["DBG_GAME"], tostring(addon.GetGameStamp and addon:GetGameStamp() or "?")))
    print(string.format(L["DBG_MEMPOOL"],
        #(addon.pool or {}), #(addon.allLoot or {}), #(addon.allRaid or addon.raidLoot or {})))

    local mapTable = SafeCall(GetMapTable)
    if type(mapTable) == "table" and #mapTable > 0 then
        local ids = {}
        for _, id in ipairs(mapTable) do ids[#ids + 1] = tostring(id) end
        print("  GetMapTable: " .. table.concat(ids, ", "))
    else
        print(L["DBG_MAPTABLE_OFF"])
    end

    -- 手册接口可用性
    local apiChecks = {
        { "EJ_SelectInstance",                     EJ_SelectInstance },
        { "EJ_GetEncounterInfoByIndex",            EJ_GetEncounterInfoByIndex },
        { "EJ_GetInstanceInfo",                    EJ_GetInstanceInfo },
        { "C_EncounterJournal.GetLootInfoByIndex", C_EncounterJournal and C_EncounterJournal.GetLootInfoByIndex },
        { "C_Item.GetItemStats",                   C_Item and C_Item.GetItemStats },
    }
    for _, item in ipairs(apiChecks) do
        print(string.format("  %s: %s", item[1],
            type(item[2]) == "function" and L["DBG_OK"] or L["DBG_MISSING"]))
    end

    local dungeons = self.dungeons or {}
    print(string.format(L["DBG_SCOPE"], #SEASON_DUNGEONS, #CURRENT_RAIDS))
    print(string.format(L["DBG_SEASON_SRC"],
        self.seasonCMFromAPI and L["DBG_SEASON_SRC_API"] or L["DBG_SEASON_SRC_STATIC"],
        self.seasonCMCount or #SEASON_DUNGEONS))
    print(string.format(L["DBG_DUNGEONS"], #dungeons))
    for _, dg in ipairs(dungeons) do
        local count = (self.byDungeon and self.byDungeon[dg.instanceID] and #self.byDungeon[dg.instanceID]) or 0
        print(string.format(L["DBG_DUNGEON_LINE"],
            tostring(dg.name), tostring(dg.journalID), tostring(dg.instanceID), count))
    end

    print(string.format(L["DBG_RAIDS"],
        #(self.raidInstances or {}), #(self.raidLoot or {}),
        self.CountRollPools and self:CountRollPools() or 0,
        self.CountRollRecords and self:CountRollRecords() or 0))
    for _, raid in ipairs(self.raidInstances or {}) do
        local cnt = (self.raidByInstance and self.raidByInstance[raid.journalID]
                     and #self.raidByInstance[raid.journalID]) or 0
        local bosses = (self.raidBosses and self.raidBosses[raid.journalID]) or {}
        print(string.format(L["DBG_RAID_LINE"],
            tostring(raid.name), tostring(raid.journalID), raid.bossCount or 0, cnt,
            self.CountRaidTokens and self:CountRaidTokens(raid.journalID) or 0))
        if #bosses > 0 then
            print(string.format(L["DBG_BOSS_ORDER"], table.concat(bosses, L["ARROW"])))
        end
    end

    -- 职业/专精筛选自检：主属性"未知"的条目越多，天赋筛选就越不准
    local priUnknown, priNone, priHit = 0, 0, 0
    for _, entry in ipairs(self.pool or self.allLoot or {}) do
        if entry.pri == nil and not entry.priKnown then
            priUnknown = priUnknown + 1
        elseif entry.pri then
            priHit = priHit + 1
        else
            priNone = priNone + 1
        end
    end
    print(string.format(L["DBG_PRI"], priHit, priNone, priUnknown))
    print(string.format(L["DBG_FILTER"],
        tostring(self.currentClassID), tostring(self.currentSpecID)))

    -- 专精筛选自检：主属性 + 实际挡掉的件数（0 说明专精筛选没起作用）
    local PRI_LABEL = {
        STRENGTH  = L["DBG_PRI_STRENGTH"],
        AGILITY   = L["DBG_PRI_AGILITY"],
        INTELLECT = L["DBG_PRI_INTELLECT"],
    }
    local specPri = addon.SPEC_PRIMARY_STAT and addon.SPEC_PRIMARY_STAT[self.currentSpecID or 0]
    print(string.format(L["DBG_SPEC_PRI"],
        specPri and (PRI_LABEL[specPri] or specPri) or L["DBG_SPEC_ALL"],
        self.specFilterCount or 0))

    -- 专精掉落标记（SpecLoot）：这是专精筛选真正依赖的数据
    if self.SpecLootStats then
        local n, ex, total, valid = self:SpecLootStats()
        if valid and n > 0 then
            print(string.format(L["DBG_SPEC_MARK"], n, ex, #(addon.SPEC_ORDER or {})))
        elseif self.specLootUnsupported then
            print(L["DBG_SPEC_UNSUPPORTED"])
        elseif self.specScanRunning then
            print(string.format(L["DBG_SPEC_SCANNING"],
                self.specScanProgress or 0, #(addon.SPEC_ORDER or {})))
        else
            print(L["DBG_SPEC_NOT_YET"])
        end
    end

    -- 被剔除的副本（野外首领 / 无史诗掉落）
    if self.raidExcluded and #self.raidExcluded > 0 then
        print(string.format(L["DBG_EXCLUDED"], table.concat(self.raidExcluded, L["LIST_SEP"])))
    end

    local withBoss, mythCount, fallbackCount = 0, 0, 0
    for _, entry in ipairs(self.allLoot or {}) do
        if entry.bossName and entry.bossName ~= "" then withBoss = withBoss + 1 end
        if entry.myth then mythCount = mythCount + 1 end
        if entry.fromFallback then fallbackCount = fallbackCount + 1 end
    end
    print(string.format(L["DBG_ENTRIES"],
        #(self.allLoot or {}), withBoss, mythCount, fallbackCount))

    -- 图标来源自检：API 是否存在 + 前几件的实际取值
    print(string.format(L["DBG_ICON_API"],
        (type(C_Item) == "table" and type(C_Item.GetItemIconByID) == "function")
            and L["DBG_OK"] or L["DBG_MISSING"],
        type(GetItemIcon) == "function" and L["DBG_OK"] or L["DBG_MISSING"],
        type(GetItemInfoInstant) == "function" and L["DBG_OK"] or L["DBG_MISSING"]))
    print(string.format(L["DBG_QUALITY_TABLE"],
        type(ITEM_QUALITY_COLORS) == "table" and L["DBG_OK"] or L["DBG_MISSING"]))

    local shown = 0
    for _, entry in ipairs(self.allLoot or {}) do
        if shown >= 5 then break end
        shown = shown + 1
        print(string.format(L["DBG_SAMPLE"],
            entry.itemID,
            tostring(entry.name or "?"),
            tostring(entry.icon),
            type(entry.icon),
            tostring(entry.quality)))
    end
end
