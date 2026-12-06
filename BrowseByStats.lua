--------------------------------------------------------------
-- DoctorLoot  BrowseByStats.lua  –  Browse loot by stat priority
--   左侧：部位筛选（全部 + 各部位）
--   右侧：属性勾选 / 属性优先级 / 装备列表
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local statsFrame, scrollFrame
local enabledStats = {}   -- { HASTE = true, CRIT = true, ... }
local statOrder = {}       -- ordered list: { "HASTE", "CRIT", ... } for priority weighting

local STAT_LIST = {
    { key = "HASTE",   internalKey = "ITEM_MOD_HASTE_RATING_SHORT",   label = "STAT_HASTE",       color = {1, 1, 0} },
    { key = "CRIT",    internalKey = "ITEM_MOD_CRIT_RATING_SHORT",    label = "STAT_CRIT",        color = {1, 0.27, 0.27} },
    { key = "MASTERY", internalKey = "ITEM_MOD_MASTERY_RATING_SHORT", label = "STAT_MASTERY",     color = {0.27, 1, 0.27} },
    { key = "VERS",    internalKey = "ITEM_MOD_VERSATILITY",          label = "STAT_VERSATILITY", color = {0.53, 0.53, 1} },
}

--------------------------------------------------------------
-- Build the tab UI
--------------------------------------------------------------
function addon:BuildStatsTab(parent)
    statsFrame = parent

    -- 左侧部位筛选
    local slotSidebar = addon:CreateSlotSidebar(parent, function(slotKey)
        addon.slotFilter = slotKey
        if addon.RefreshStatsTab then addon:RefreshStatsTab() end
        if addon.RefreshDungeonTab and addon.mainFrame and addon.mainFrame.activeTab == 2 then
            addon:RefreshDungeonTab()
        end
    end)
    statsFrame.slotSidebar = slotSidebar

    -- 右侧内容区
    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", parent, "TOPLEFT", addon.SLOT_SIDEBAR_WIDTH + 6, 0)
    body:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    -- Top area: stat checkboxes + priority ordering
    local filterBar = CreateFrame("Frame", nil, body)
    filterBar:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    filterBar:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
    filterBar:SetHeight(104)

    local filterBg = filterBar:CreateTexture(nil, "BACKGROUND")
    filterBg:SetAllPoints()
    if addon.GradientTexture then
        addon.GradientTexture(filterBg, { 0.105, 0.112, 0.132, 0.85 }, { 0.045, 0.048, 0.058, 0.85 })
    else
        filterBg:SetColorTexture(0, 0, 0, 0.3)
    end

    local filterLine = filterBar:CreateTexture(nil, "ARTWORK")
    filterLine:SetHeight(1)
    filterLine:SetPoint("BOTTOMLEFT")
    filterLine:SetPoint("BOTTOMRIGHT")
    filterLine:SetColorTexture(1, 1, 1, 0.06)

    -- Instruction label
    local instrLabel = filterBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    instrLabel:SetPoint("TOPLEFT", filterBar, "TOPLEFT", 8, -6)
    instrLabel:SetText(L["FILTER_STATS"])

    -- Stat checkboxes
    filterBar.checkboxes = {}
    for i, statInfo in ipairs(STAT_LIST) do
        local cb = CreateFrame("CheckButton", addon.UIName("DoctorLootStatCB" .. i), filterBar, "UICheckButtonTemplate")
        cb:SetSize(26, 26)
        cb:SetPoint("TOPLEFT", filterBar, "TOPLEFT", 8 + (i - 1) * 150, -20)
        cb:SetChecked(true)

        cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        cb.text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
        cb.text:SetText(L[statInfo.label] or statInfo.key)
        cb.text:SetTextColor(unpack(statInfo.color))

        enabledStats[statInfo.key] = true

        cb:SetScript("OnClick", function(self)
            enabledStats[statInfo.key] = self:GetChecked() and true or false
            addon:RefreshStatsTab()
        end)

        filterBar.checkboxes[i] = cb
    end

    -- Priority label
    local prioLabel = filterBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    prioLabel:SetPoint("TOPLEFT", filterBar, "TOPLEFT", 8, -54)
    prioLabel:SetText(L["STAT_PRIORITY"])

    -- Priority buttons (click to cycle position / simple numbered buttons)
    filterBar.prioButtons = {}
    statOrder = {}

    -- Initialize from saved priority or default
    local savedPrio = addon.db and addon.db.statPriority
    if savedPrio and #savedPrio > 0 then
        for _, internalKey in ipairs(savedPrio) do
            local friendlyKey = addon.STAT_KEYS[internalKey]
            if friendlyKey then
                statOrder[#statOrder + 1] = friendlyKey
            end
        end
    end
    -- Fill any missing stats
    for _, statInfo in ipairs(STAT_LIST) do
        local found = false
        for _, sk in ipairs(statOrder) do
            if sk == statInfo.key then found = true; break end
        end
        if not found then
            statOrder[#statOrder + 1] = statInfo.key
        end
    end

    local function RebuildPrioButtons()
        for _, btn in ipairs(filterBar.prioButtons) do
            btn:Hide()
        end

        for rank, friendlyKey in ipairs(statOrder) do
            local statInfo
            for _, si in ipairs(STAT_LIST) do
                if si.key == friendlyKey then statInfo = si; break end
            end
            if not statInfo then break end

            local btn = filterBar.prioButtons[rank]
            if not btn then
                btn = CreateFrame("Button", nil, filterBar)
                btn:SetSize(130, 20)
                btn.bg = btn:CreateTexture(nil, "BACKGROUND")
                btn.bg:SetAllPoints()
                btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                btn.text:SetPoint("CENTER")

                -- Left click = move up, Right click = move down
                btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                btn:SetScript("OnClick", function(self, button)
                    local idx = self.rank
                    if button == "LeftButton" and idx > 1 then
                        statOrder[idx], statOrder[idx - 1] = statOrder[idx - 1], statOrder[idx]
                        addon:SaveStatPriority()
                        RebuildPrioButtons()
                        addon:RefreshStatsTab()
                    elseif button == "RightButton" and idx < #statOrder then
                        statOrder[idx], statOrder[idx + 1] = statOrder[idx + 1], statOrder[idx]
                        addon:SaveStatPriority()
                        RebuildPrioButtons()
                        addon:RefreshStatsTab()
                    end
                end)

                filterBar.prioButtons[rank] = btn
            end

            btn:SetPoint("TOPLEFT", filterBar, "TOPLEFT", 8 + (rank - 1) * 140, -74)
            btn.rank = rank
            btn.bg:SetColorTexture(statInfo.color[1], statInfo.color[2], statInfo.color[3], 0.25)
            btn.text:SetText(rank .. ". " .. (L[statInfo.label] or statInfo.key))
            btn.text:SetTextColor(statInfo.color[1], statInfo.color[2], statInfo.color[3])
            btn:Show()
        end
    end

    RebuildPrioButtons()
    filterBar.RebuildPrioButtons = RebuildPrioButtons

    statsFrame.filterBar = filterBar

    -- Item list area below filter
    local listArea = CreateFrame("Frame", nil, body)
    listArea:SetPoint("TOPLEFT", filterBar, "BOTTOMLEFT", 0, -4)
    listArea:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)

    scrollFrame = addon:CreateScrollableList(listArea)
    statsFrame.scrollFrame = scrollFrame
end

--------------------------------------------------------------
-- Save stat priority to DB
--------------------------------------------------------------
function addon:SaveStatPriority()
    if not self.db then return end
    local prio = {}
    for _, friendlyKey in ipairs(statOrder) do
        local internalKey = addon.STAT_INTERNAL[friendlyKey]
        if internalKey then
            prio[#prio + 1] = internalKey
        end
    end
    self.db.statPriority = prio
end

--------------------------------------------------------------
-- Refresh
--------------------------------------------------------------
function addon:RefreshStatsTab()
    if not statsFrame or not statsFrame:IsShown() then return end

    if statsFrame.slotSidebar then
        statsFrame.slotSidebar.selected = addon.slotFilter
        statsFrame.slotSidebar.UpdateVisuals()
    end

    if not self:IsDataReady() then
        self:PopulateScrollList(scrollFrame, {})
        return
    end

    -- Collect enabled stat friendly keys
    local activeStats = {}
    for _, friendlyKey in ipairs(statOrder) do
        if enabledStats[friendlyKey] then
            activeStats[#activeStats + 1] = friendlyKey
        end
    end

    if #activeStats == 0 then
        self:PopulateScrollList(scrollFrame, {})
        return
    end

    -- Filter items that have at least one of the enabled stats
    local entries = self:FilterByStats(activeStats)

    -- Apply slot filter
    if addon.slotFilter then
        local filtered = {}
        for _, entry in ipairs(entries) do
            if entry.slotKey == addon.slotFilter then
                filtered[#filtered + 1] = entry
            end
        end
        entries = filtered
    end

    -- Build priority list (only enabled stats, in priority order)
    local priorityInternal = {}
    for _, friendlyKey in ipairs(statOrder) do
        if enabledStats[friendlyKey] then
            local internalKey = addon.STAT_INTERNAL[friendlyKey]
            if internalKey then
                priorityInternal[#priorityInternal + 1] = internalKey
            end
        end
    end

    -- Sort by stat weight
    self:SortByStatPriority(entries, priorityInternal)

    self:PopulateScrollList(scrollFrame, entries)
end
