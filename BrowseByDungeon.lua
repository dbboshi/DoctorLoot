--------------------------------------------------------------
-- DoctorLoot  BrowseByDungeon.lua  –  Browse loot by dungeon
--   左侧：部位筛选（全部 + 各部位）→ 地下城列表
--   右侧：该地下城的装备
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local dungeonFrame, scrollFrame
local selectedInstanceID = nil

--------------------------------------------------------------
-- Build the tab UI
--------------------------------------------------------------
function addon:BuildDungeonTab(parent)
    dungeonFrame = parent

    -- 最左：部位筛选
    local slotSidebar = addon:CreateSlotSidebar(parent, function(slotKey)
        addon.slotFilter = slotKey
        if addon.RefreshDungeonTab then addon:RefreshDungeonTab() end
        if addon.RefreshStatsTab and addon.mainFrame and addon.mainFrame.activeTab == 1 then
            addon:RefreshStatsTab()
        end
    end)
    dungeonFrame.slotSidebar = slotSidebar

    -- 左二：地下城列表
    local sidebar = CreateFrame("Frame", nil, parent)
    sidebar:SetPoint("TOPLEFT", parent, "TOPLEFT", addon.SLOT_SIDEBAR_WIDTH + 6, 0)
    sidebar:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", addon.SLOT_SIDEBAR_WIDTH + 6, 0)
    sidebar:SetWidth(170)

    local sidebarBg = sidebar:CreateTexture(nil, "BACKGROUND")
    sidebarBg:SetAllPoints()
    addon.GradientTexture(sidebarBg, { 0.075, 0.080, 0.096, 0.72 }, { 0.020, 0.022, 0.028, 0.72 })

    local sideEdge = sidebar:CreateTexture(nil, "ARTWORK")
    sideEdge:SetWidth(1)
    sideEdge:SetPoint("TOPRIGHT", 0, -4)
    sideEdge:SetPoint("BOTTOMRIGHT", 0, 4)
    sideEdge:SetColorTexture(1, 1, 1, 0.06)

    -- Scrollable sidebar for dungeons（无滚动条，仅鼠标滚轮）
    local sideScroll, sideChild = addon:CreateBareScrollFrame(sidebar)
    sideScroll:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 2, -2)
    sideScroll:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -6, 2)
    sideChild:SetWidth(158)

    sidebar.scrollFrame = sideScroll
    sidebar.scrollChild = sideChild
    sidebar.buttons = {}

    dungeonFrame.sidebar = sidebar

    -- Right: item scroll list
    local listArea = CreateFrame("Frame", nil, parent)
    listArea:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 4, 0)
    listArea:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

    scrollFrame = addon:CreateScrollableList(listArea)
    dungeonFrame.scrollFrame = scrollFrame
end

--------------------------------------------------------------
-- Rebuild sidebar dungeon buttons
--------------------------------------------------------------
local function EnsureSidebarButton(sidebar, index)
    local btn = sidebar.buttons[index]
    if btn then return btn end

    btn = CreateFrame("Button", nil, sidebar.scrollChild)
    btn:SetSize(148, 28)
    addon:StyleListButton(btn)

    btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.text:SetPoint("LEFT", btn, "LEFT", 8, 0)
    btn.text:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
    btn.text:SetJustifyH("LEFT")
    btn.text:SetWordWrap(false)
    btn.text:SetTextColor(addon.UI_COLORS.textGold[1], addon.UI_COLORS.textGold[2], addon.UI_COLORS.textGold[3])

    addon:ForwardMouseWheel(btn, sidebar.scrollFrame)

    btn:SetScript("OnClick", function(self)
        selectedInstanceID = self.instanceID
        addon:RefreshDungeonTab()
    end)

    sidebar.buttons[index] = btn
    return btn
end

local function RebuildDungeonSidebar()
    local sidebar = dungeonFrame.sidebar
    if not sidebar then return end

    local scrollChild = sidebar.scrollChild
    for _, btn in ipairs(sidebar.buttons) do
        btn:Hide()
    end

    local dungeons = addon.dungeons or {}
    local rowCount = #dungeons + 1   -- 第一项留给"全部地下城"
    scrollChild:SetHeight(rowCount * 30 + 4)

    -- 第一项：全部地下城。instanceID = nil 表示"不做副本过滤"，
    -- 数据层 FilterByDungeon(nil) 会返回整个 allLoot。
    local allBtn = EnsureSidebarButton(sidebar, 1)
    allBtn:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -2)
    allBtn:SetSize(scrollChild:GetWidth() or 148, 28)
    allBtn.instanceID = nil
    allBtn.text:SetText(L["ALL_DUNGEONS"] or "全部地下城")
    allBtn:Show()

    for i, dg in ipairs(dungeons) do
        local index = i + 1
        local btn = EnsureSidebarButton(sidebar, index)
        btn:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -(index - 1) * 30 - 2)
        btn:SetSize(scrollChild:GetWidth() or 148, 28)
        btn.instanceID = dg.instanceID
        btn.text:SetText(dg.name)
        btn:Show()
    end
    -- selectedInstanceID 为 nil 时即"全部地下城"，是默认选中项
end

--------------------------------------------------------------
-- Refresh
--------------------------------------------------------------
function addon:RefreshDungeonTab()
    if not dungeonFrame or not dungeonFrame:IsShown() then return end

    if dungeonFrame.slotSidebar then
        dungeonFrame.slotSidebar.selected = addon.slotFilter
        dungeonFrame.slotSidebar.UpdateVisuals()
    end

    RebuildDungeonSidebar()

    -- Update sidebar highlights
    if dungeonFrame.sidebar then
        for _, btn in ipairs(dungeonFrame.sidebar.buttons) do
            addon:SetListButtonSelected(btn, btn.instanceID == selectedInstanceID)
        end
    end

    if not self:IsDataReady() then
        self:PopulateScrollList(scrollFrame, {})
        return
    end

    local entries = self:FilterByDungeon(selectedInstanceID)

    -- 部位筛选
    if addon.slotFilter then
        local filtered = {}
        for _, entry in ipairs(entries) do
            if entry.slotKey == addon.slotFilter then
                filtered[#filtered + 1] = entry
            end
        end
        entries = filtered
    end

    -- Group by boss name for display: sort by bossName then itemID
    table.sort(entries, function(a, b)
        if (a.bossName or "") ~= (b.bossName or "") then
            return (a.bossName or "") < (b.bossName or "")
        end
        return (a.itemID or 0) < (b.itemID or 0)
    end)

    self:PopulateScrollList(scrollFrame, entries)
end
