--------------------------------------------------------------
-- DoctorLoot  Core.lua  –  Addon bootstrap & saved variables
--  Updated for World of Warcraft 12.1.5 (Interface 120105)
--------------------------------------------------------------
local ADDON_NAME, addon = ...

-- Namespace accessible everywhere
DoctorLoot = addon

addon.version = "2.6.1"
addon.BUILD   = 120105        -- TOC interface used for this build
-- 缓存口径版本：赛季/属性口径变了就改这里，旧存档会自动作废
addon.CACHE_VERSION = "12.2.0-pool-v1"
addon.loaded  = false
addon.testMode = false

-- 页签编号（全插件统一用这套常量，避免写死数字）
addon.TAB_STATS     = 1
addon.TAB_DUNGEON   = 2
addon.TAB_RAID      = 3
addon.TAB_WATCHLIST = 4
addon.TAB_SETTINGS  = 5
addon.TAB_COUNT     = 5

-- 书本图标（主界面头像 / 小地图按钮共用）
addon.LOGO_TEXTURE = "Interface\\Icons\\INV_Misc_Book_06"

--------------------------------------------------------------
-- API compatibility shims
-- (C_Item.* is the supported form on retail; keep the old
--  globals as fallback so the addon also survives API shuffles)
--------------------------------------------------------------
addon.GetItemStats = (C_Item and C_Item.GetItemStats) or GetItemStats
addon.GetDetailedItemLevelInfo = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
addon.GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
addon.GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

-- 12.x "secret values": never store or compare them
function addon.IsSecret(value)
    if value == nil then return false end
    if issecretvalue == nil then return false end
    local ok, secret = pcall(issecretvalue, value)
    return ok and secret and true or false
end

-- Safe global/nil-guarded call helper (returns nil instead of erroring)
function addon.SafeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c
end

-- Disable AddOn profiler status check if the API can be overridden.
pcall(function()
    if type(C_AddOnProfiler) == "table" and type(C_AddOnProfiler.IsEnabled) == "function" then
        C_AddOnProfiler.IsEnabled = function()
            return false
        end
    end
end)

-- Saved variable defaults
local DB_DEFAULTS = {
    watchlist = {},          -- { [itemID] = { itemID, dungeonName, bossName, addedTime } }
    statPriority = {         -- 默认属性优先级
        "ITEM_MOD_HASTE_RATING_SHORT",
        "ITEM_MOD_CRIT_RATING_SHORT",
        "ITEM_MOD_MASTERY_RATING_SHORT",
        "ITEM_MOD_VERSATILITY",
    },
    autoWhisper = true,      -- 自动密语队友请求装备
    whisperTemplate = "",     -- 自定义密语内容，空则使用默认
    lootCache = {},           -- { ["classID-specID"] = { items={...}, time=timestamp, build=120105 } }
    raidCache = {},           -- 团队副本掉落缓存（结构同上，独立一份）
    minimap = { hide = false },
    hotkey = nil,            -- 呼出 / 关闭快捷键，如 "CTRL-SHIFT-D"
    rollHistory = {},        -- ROLL 币获得记录（反查用）{ [itemID] = { time, source, pool } }
    rollPools = {},          -- ROLL 币池记录 { [池ID] = { [itemID] = 时间 } }
    rollHistoryScan = false, -- 兼容旧存档（已不再使用）
    rollCurrencyID = nil,    -- ROLL 币货币 ID（首次投币后自动学习）
    showOwned = true,        -- 是否显示"已拥有"对勾
    filterClassID = nil,     -- 右上角选择的职业（nil = 跟随当前角色）
    filterSpecID = 0,        -- 右上角选择的专精（0 = 全部专精）
    specLoot = nil,          -- 专精掉落标记（SpecLoot.lua 生成，见该文件）
}

--------------------------------------------------------------
-- DB init (also drops loot caches produced by another game build)
--------------------------------------------------------------
local function ApplyDefaults(db)
    for k, v in pairs(DB_DEFAULTS) do
        if db[k] == nil then
            db[k] = type(v) == "table" and CopyTable(v) or v
        end
    end
end

--------------------------------------------------------------
-- 从旧版本（LifaMpLoop）迁移存档：只在全新存档上做一次
--------------------------------------------------------------
local function MigrateOldDB()
    if type(LifaMpLoopDB) ~= "table" then return end
    if type(DoctorLootDB) ~= "table" then DoctorLootDB = {} end
    if next(DoctorLootDB) ~= nil then return end     -- 已经有数据就不动

    for k, v in pairs(LifaMpLoopDB) do
        DoctorLootDB[k] = v
    end
    DoctorLootDB.cacheVersion = nil                  -- 按新口径重建缓存
    DoctorLootDB.raidCache = {}
    LifaMpLoopDB = nil
    print("|cff00ccff[大饼博士]|r 已从旧版本迁移关注列表与设置。")
end

local function InitDB()
    MigrateOldDB()
    if type(DoctorLootDB) ~= "table" then
        DoctorLootDB = {}
    end
    ApplyDefaults(DoctorLootDB)

    -- 12.x seasons shuffle the dungeon pool: caches from another build are wrong.
    if DoctorLootDB.cacheVersion ~= addon.CACHE_VERSION then
        DoctorLootDB.lootCache = {}
        DoctorLootDB.cacheVersion = addon.CACHE_VERSION
    end

    addon.db = DoctorLootDB
    return DoctorLootDB
end

--------------------------------------------------------------
-- Event handling
--------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        InitDB()
        self:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_LOGIN" then
        if not addon.db then InitDB() end

        -- Default: current class + spec
        local _, _, classID = UnitClass("player")
        local specIndex = GetSpecialization()
        local specID = specIndex and GetSpecializationInfo(specIndex) or 0

        -- 这是一个"浏览"工具：恢复上次选择的职业/专精，没有才跟随当前角色
        if addon.db and addon.db.filterClassID then
            classID = addon.db.filterClassID
            specID  = addon.db.filterSpecID or 0
        end

        addon.currentClassID = classID
        addon.currentSpecID = specID

        addon:InitData(classID, specID)   -- Data.lua
        addon:InitRollHistory()           -- RollHistory.lua（先建好角标数据）
        addon:InitUI()                    -- UI.lua
        if addon.InitMinimapButton then
            addon:InitMinimapButton()     -- MinimapButton.lua
        end
        addon:InitLootMonitor()           -- LootMonitor.lua
        addon:InitSettings()              -- Settings.lua（快捷键）
        addon:HookCharacterFrame()        -- Add tab to character frame
        addon.loaded = true

        -- Last-resort retry: 数据池还没建好时才补一次（不要在重建过程中插队）
        C_Timer.After(12, function()
            if not addon:IsDataReady() and not addon.poolBuilding then
                addon:InitData(addon.currentClassID, addon.currentSpecID)
            end
        end)

        -- Print welcome
        local L = addon.L
        print("|cff00ccff[大饼博士]|r " .. L["SLASH_HELP"])

        self:UnregisterEvent("PLAYER_LOGIN")
    end
end)

--------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------
SLASH_DOCTORLOOT1 = "/dl"
SLASH_DOCTORLOOT2 = "/doctorloot"
SlashCmdList["DOCTORLOOT"] = function(msg)
    local L = addon.L
    msg = strtrim(msg or ""):lower()

    if msg == "watch" or msg == "watchlist" then
        addon:ToggleMainFrame(addon.TAB_WATCHLIST)

    elseif msg == "raid" or msg == "raids" then
        addon:ToggleMainFrame(addon.TAB_RAID)

    elseif msg == "settings" or msg == "config" or msg == "option" then
        addon:ToggleMainFrame(addon.TAB_SETTINGS)

    elseif msg == "icon" or msg == "minimap" then
        if addon.ToggleMinimapButton then addon:ToggleMinimapButton() end

    elseif msg == "test" then
        addon.testMode = not addon.testMode
        if addon.testMode then
            print("|cffFFFF00[大饼博士]|r " .. L["TEST_ON"])
        else
            print("|cff00ccff[大饼博士]|r " .. L["TEST_OFF"])
        end

    elseif msg == "reload" or msg == "rescan" or msg == "rebuild" then
        -- 重新抓取本版本的装备数据（地下城 + 团队副本）
        print("|cff00ccff[大饼博士]|r " .. L["RESCAN_STARTED"])
        if addon.RebuildPool then
            addon:RebuildPool("slash")
        else
            addon:InitData(addon.currentClassID, addon.currentSpecID)
        end

    elseif msg == "spec" or msg == "specs" then
        -- 重新从冒险指南标记"哪些专精能拿哪些装备"（专精筛选的唯一数据来源）
        if addon.specScanRunning then
            print("|cff00ccff[大饼博士]|r " .. (L["SPEC_SCAN_RUNNING"] or "专精标记正在扫描，请稍候…"))
        elseif addon.StartSpecLootScan then
            print("|cff00ccff[大饼博士]|r " .. (L["SPEC_SCAN_START"] or "开始从冒险指南标记专精掉落…"))
            addon:StartSpecLootScan(true)
        end

    elseif msg == "roll" or msg == "rolls" then
        if addon.PrintRollHistory then addon:PrintRollHistory() end

    elseif msg == "roll import" or msg == "import" then
        -- 游戏没有跨登录的投币记录查询接口：从 SimulationCraft 存档补历史
        if addon.ImportSimcBonusRolls then addon:ImportSimcBonusRolls() end

    elseif msg == "help" then
        print("|cff00ccff[大饼博士]|r " .. L["SLASH_HELP"])
        print("  /dl watch    - " .. L["SLASH_WATCH"])
        print("  /dl raid     - " .. L["TAB_RAID"])
        print("  /dl settings - " .. L["SLASH_SETTINGS"])
        print("  /dl icon     - " .. L["SLASH_ICON"])
        print("  /dl reload   - " .. L["SLASH_RELOAD"])
        print("  /dl spec     - 重新标记各专精的掉落（专精筛选用）")
        print("  /dl roll     - ROLL 币记录")
        print("  /dl roll import - 从 SimulationCraft 补投币记录")
        print("  /dl test     - " .. L["SLASH_TEST"])
        print("  /dl debug    - " .. L["SLASH_DEBUG"])

    elseif msg == "debug" or msg == "info" then
        if addon.PrintDebugInfo then addon:PrintDebugInfo() end

    else
        addon:ToggleMainFrame()
    end
end

--------------------------------------------------------------
-- Utility helpers
--------------------------------------------------------------
function addon:IsItemWatched(itemID)
    return self.db and self.db.watchlist and itemID ~= nil and self.db.watchlist[itemID] ~= nil
end

-- extra (optional): { link = , icon = , slotKey = } so the watchlist can
-- still render an item that is not part of the current spec's loot table.
function addon:AddToWatchlist(itemID, dungeonName, bossName, extra)
    if not itemID or not self.db then return end
    if not self.db.watchlist then self.db.watchlist = {} end
    extra = extra or {}
    self.db.watchlist[itemID] = {
        itemID = itemID,
        dungeonName = dungeonName or "",
        bossName = bossName or "",
        addedTime = time(),
        link = extra.link,
        icon = extra.icon,
        slotKey = extra.slotKey,
        ilvl = extra.ilvl,
        name = extra.name,
    }
    if self.RefreshWatchlistTab then
        self:RefreshWatchlistTab()
    end
end

function addon:RemoveFromWatchlist(itemID)
    if not itemID or not self.db or not self.db.watchlist then return end
    self.db.watchlist[itemID] = nil
    if self.RefreshWatchlistTab then
        self:RefreshWatchlistTab()
    end
end

--------------------------------------------------------------
-- Hook into Character Frame: add a tab button
--------------------------------------------------------------
local function GetCharacterFrameAnchorTab()
    if not CharacterFrame then return nil end

    -- 10.0+ : the character frame owns a TabSystem
    local tabSystem = CharacterFrame.TabSystem
    if tabSystem and type(tabSystem.tabs) == "table" and #tabSystem.tabs > 0 then
        return tabSystem.tabs[#tabSystem.tabs]
    end

    -- legacy / fallback naming
    local numTabs = CharacterFrame.numTabs or 3
    for i = numTabs, 1, -1 do
        local tab = _G["CharacterFrameTab" .. i]
        if tab then return tab end
    end
    return nil
end

function addon:HookCharacterFrame()
    local L = addon.L

    local function TryHook()
        if addon.characterTabHooked then return true end
        if InCombatLockdown and InCombatLockdown() then return false end
        if not CharacterFrame then return false end

        local lastTab = GetCharacterFrameAnchorTab()
        if not lastTab then return false end

        local tab = addon.characterFrameTabButton
        if not tab then
            -- Keep a tab-like style, but avoid mutating CharacterFrame tab internals.
            local ok, created = pcall(CreateFrame, "Button", "DoctorLootCharacterTab",
                CharacterFrame, "PanelTabButtonTemplate")
            if not ok or not created then return false end
            tab = created
            addon.characterFrameTabButton = tab
        end

        tab:SetText(L["CHAR_FRAME_TAB"])
        addon.SafeCall(PanelTemplates_TabResize, tab, 0)

        tab:SetScript("OnClick", function()
            addon:ToggleMainFrame()
        end)
        addon.SafeCall(PanelTemplates_DeselectTab, tab)

        -- Apply ElvUI skin if available (so our tab matches the reskinned native tabs)
        if ElvUI then
            local E = unpack(ElvUI)
            if E and E.Skins and E.Skins.HandleTab then
                pcall(E.Skins.HandleTab, E.Skins, tab)
            end
        end

        -- Position after skinning (ElvUI changes tab size/padding)
        tab:ClearAllPoints()
        local spacing = ElvUI and -6 or 4
        tab:SetPoint("LEFT", lastTab, "RIGHT", spacing, 0)

        -- Ensure text is visible after skinning (delay to next frame so ElvUI hooks finish)
        C_Timer.After(0, function()
            if not tab then return end
            tab:SetText(L["CHAR_FRAME_TAB"])
            if tab.Text then
                tab.Text:SetText(L["CHAR_FRAME_TAB"])
            end
            local fs = tab:GetFontString()
            if fs then
                fs:SetText(L["CHAR_FRAME_TAB"])
                fs:Show()
            end
            addon.SafeCall(PanelTemplates_TabResize, tab, 0)
        end)

        addon.characterTabHooked = true
        return true
    end

    if not TryHook() then
        -- CharacterFrame not loaded / tab system not ready yet, or in combat.
        if addon.characterTabWaiter then return end

        local waiter = CreateFrame("Frame")
        addon.characterTabWaiter = waiter
        waiter:RegisterEvent("ADDON_LOADED")
        waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
        waiter:RegisterEvent("PLAYER_ENTERING_WORLD")
        waiter:SetScript("OnEvent", function(self, event, name)
            if event == "ADDON_LOADED" then
                if name ~= "Blizzard_CharacterFrame" and name ~= "Blizzard_PlayerSpells" then
                    return
                end
            end

            C_Timer.After(0.1, function()
                if TryHook() then
                    self:UnregisterEvent("ADDON_LOADED")
                    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
                    self:UnregisterEvent("PLAYER_ENTERING_WORLD")
                    addon.characterTabWaiter = nil
                end
            end)
        end)

        -- Also retry every time the character frame is opened.
        if CharacterFrame and CharacterFrame.HookScript and not addon.characterFrameShowHooked then
            addon.characterFrameShowHooked = true
            CharacterFrame:HookScript("OnShow", function()
                C_Timer.After(0.05, function()
                    if TryHook() and addon.characterTabWaiter then
                        local w = addon.characterTabWaiter
                        w:UnregisterEvent("ADDON_LOADED")
                        w:UnregisterEvent("PLAYER_REGEN_ENABLED")
                        w:UnregisterEvent("PLAYER_ENTERING_WORLD")
                        addon.characterTabWaiter = nil
                    end
                end)
            end)
        end
    end
end
