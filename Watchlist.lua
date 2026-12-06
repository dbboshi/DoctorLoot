--------------------------------------------------------------
-- DoctorLoot  Watchlist.lua  –  Watched items grouped by dungeon
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local watchFrame
local collapsedDungeons = {}  -- { [dungeonName] = true/false }
local ITEM_ROW_HEIGHT = 42
local HEADER_HEIGHT = 28

--------------------------------------------------------------
-- Build the tab UI
--------------------------------------------------------------
function addon:BuildWatchlistTab(parent)
    watchFrame = parent

    -- Top bar: auto-whisper toggle
    local topBar = CreateFrame("Frame", nil, parent)
    topBar:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -4)
    topBar:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4, -4)
    topBar:SetHeight(100)

    local whisperCB = CreateFrame("CheckButton", "DoctorLootWhisperCB", topBar, "UICheckButtonTemplate")
    whisperCB:SetSize(26, 26)
    whisperCB:SetPoint("TOPLEFT", topBar, "TOPLEFT", 4, 0)
    whisperCB:SetChecked(addon.db and addon.db.autoWhisper ~= false)
    whisperCB.text = whisperCB:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    whisperCB.text:SetPoint("LEFT", whisperCB, "RIGHT", 2, 0)
    whisperCB.text:SetText(L["AUTO_WHISPER"])
    whisperCB:SetScript("OnClick", function(self)
        if addon.db then
            addon.db.autoWhisper = self:GetChecked() and true or false
        end
    end)
    watchFrame.whisperCB = whisperCB

    -- Whisper template label
    local templateLabel = topBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    templateLabel:SetPoint("TOPLEFT", whisperCB, "BOTTOMLEFT", 2, -4)
    templateLabel:SetText(L["WHISPER_TEMPLATE_LABEL"])
    templateLabel:SetTextColor(0.8, 0.8, 0.6)

    -- Multi-line whisper template EditBox with background
    local boxBg = CreateFrame("Frame", nil, topBar, "BackdropTemplate")
    boxBg:SetPoint("TOPLEFT", templateLabel, "BOTTOMLEFT", 0, -2)
    boxBg:SetPoint("RIGHT", topBar, "RIGHT", -8, 0)
    boxBg:SetHeight(50)
    boxBg:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    boxBg:SetBackdropColor(0.03, 0.033, 0.042, 0.85)
    local gold = addon.UI_COLORS and addon.UI_COLORS.gold
    if gold then
        boxBg:SetBackdropBorderColor(gold[1], gold[2], gold[3], 0.45)
    else
        boxBg:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
    end

    local boxScroll = CreateFrame("ScrollFrame", nil, boxBg)
    boxScroll:SetPoint("TOPLEFT", boxBg, "TOPLEFT", 6, -4)
    boxScroll:SetPoint("BOTTOMRIGHT", boxBg, "BOTTOMRIGHT", -6, 4)

    local templateBox = CreateFrame("EditBox", nil, boxScroll)
    local boxWidth = boxScroll:GetWidth()
    templateBox:SetWidth((boxWidth and boxWidth > 1) and boxWidth or 600)
    templateBox:SetMultiLine(true)
    templateBox:SetAutoFocus(false)
    templateBox:SetMaxLetters(255)
    templateBox:SetFontObject(ChatFontNormal)
    boxScroll:SetScrollChild(templateBox)

    local savedTpl = addon.db and addon.db.whisperTemplate or ""
    templateBox:SetText(savedTpl ~= "" and savedTpl or L["LOOT_WHISPER_MSG"])
    templateBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    -- 默认文案在各语言里不一样（切换界面语言时输入框里可能还留着另一种语言的默认值），
    -- 所以"是不是默认"要跟所有语言的默认值比，不能只比当前语言。
    local function IsDefaultTemplate(text)
        if text == nil or text == "" then return true end
        for _, dict in pairs(addon.Locales or {}) do
            if text == dict["LOOT_WHISPER_MSG"] then return true end
        end
        return false
    end

    templateBox:SetScript("OnEditFocusLost", function(self)
        if addon.db then
            local text = self:GetText() or ""
            if IsDefaultTemplate(text) then
                addon.db.whisperTemplate = ""
            else
                addon.db.whisperTemplate = text
            end
        end
    end)
    -- Update width when parent resizes
    boxScroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then templateBox:SetWidth(w) end
    end)
    watchFrame.templateBox = templateBox

    -- Full-area scroll frame
    local scrollFrame = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -2)
    scrollFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -24, 4)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    local width = scrollFrame:GetWidth()
    scrollChild:SetWidth((width and width > 1) and width or 680)
    scrollFrame:SetScrollChild(scrollChild)

    watchFrame.scrollFrame = scrollFrame
    watchFrame.scrollChild = scrollChild
    watchFrame.headers = {}
    watchFrame.rows = {}

    scrollFrame:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then scrollChild:SetWidth(w) end
    end)
end

--------------------------------------------------------------
-- Create a dungeon group header
--------------------------------------------------------------
local function GetOrCreateHeader(index)
    local sc = watchFrame.scrollChild
    if watchFrame.headers[index] then
        return watchFrame.headers[index]
    end

    local header = CreateFrame("Button", nil, sc)
    header:SetHeight(HEADER_HEIGHT)

    header.bg = header:CreateTexture(nil, "BACKGROUND")
    header.bg:SetAllPoints()
    header.bg:SetColorTexture(0.12, 0.12, 0.12, 0.9)

    header.highlight = header:CreateTexture(nil, "HIGHLIGHT")
    header.highlight:SetAllPoints()
    header.highlight:SetColorTexture(1, 1, 1, 0.05)

    header.arrow = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.arrow:SetPoint("LEFT", header, "LEFT", 8, 0)
    header.arrow:SetWidth(16)

    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.text:SetPoint("LEFT", header.arrow, "RIGHT", 4, 0)
    header.text:SetJustifyH("LEFT")
    header.text:SetTextColor(0, 0.8, 1)

    header.countText = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header.countText:SetPoint("RIGHT", header, "RIGHT", -8, 0)
    header.countText:SetTextColor(0.6, 0.6, 0.6)

    header:SetScript("OnClick", function(self)
        local dName = self.dungeonName
        collapsedDungeons[dName] = not collapsedDungeons[dName]
        addon:RefreshWatchlistTab()
    end)

    watchFrame.headers[index] = header
    return header
end

--------------------------------------------------------------
-- Resolve a watchlist entry to something the row renderer can show
-- (falls back to the data stored when the item was added, so items
--  that are not part of the current spec's loot table still show up)
--------------------------------------------------------------
local function ResolveWatchEntry(itemID, info)
    local entry = addon.byItemID and addon.byItemID[itemID]
    if entry then return entry end

    if type(info) ~= "table" then return nil end
    return {
        itemID = itemID,
        name = (addon.ResolveItemName and addon.ResolveItemName(itemID)) or info.name,
        icon = (addon.GetItemIconID and addon.GetItemIconID(itemID)) or info.icon,
        link = info.link,
        slotKey = info.slotKey or "",
        stats = {},
        -- 名字按 id 重新取（客户端语言），存档里的只是兜底
        dungeonName = addon.LocalizeInstanceName(info.journalID or info.instanceID, info.dungeonName),
        bossName = addon.LocalizeBossName(info.encounterID, info.bossName),
        ilvl = info.ilvl or 0,
        myth = (info.ilvl or 0) > 0,
    }
end

--------------------------------------------------------------
-- Refresh
--------------------------------------------------------------
function addon:RefreshWatchlistTab()
    if not watchFrame or not watchFrame:IsShown() then return end

    local sc = watchFrame.scrollChild
    local watchlist = self.db and self.db.watchlist or {}

    -- Hide everything
    for _, h in ipairs(watchFrame.headers) do h:Hide() end
    for _, r in ipairs(watchFrame.rows) do r:Hide() end

    -- Check empty
    local isEmpty = true
    for _ in pairs(watchlist) do isEmpty = false; break end

    if isEmpty then
        if not watchFrame.emptyText then
            watchFrame.emptyText = sc:CreateFontString(nil, "OVERLAY", "GameFontDisableLarge")
            watchFrame.emptyText:SetPoint("CENTER", sc, "CENTER", 0, 0)
        end
        watchFrame.emptyText:SetText(L["WATCHLIST_EMPTY"])
        watchFrame.emptyText:Show()
        sc:SetHeight(200)
        return
    end

    if watchFrame.emptyText then watchFrame.emptyText:Hide() end

    -- Group watched items by dungeon
    local dungeonGroups = {}  -- { { name, entries={} }, ... }
    local dungeonIndex = {}   -- { dungeonName → index in dungeonGroups }
    local orphaned = 0

    for itemID, info in pairs(watchlist) do
        local entry = ResolveWatchEntry(itemID, info)
        if entry then
            local dName = entry.dungeonName
            if not dName or dName == "" then dName = L["UNKNOWN_DUNGEON"] end
            if not dungeonIndex[dName] then
                dungeonGroups[#dungeonGroups + 1] = { name = dName, entries = {} }
                dungeonIndex[dName] = #dungeonGroups
            end
            local group = dungeonGroups[dungeonIndex[dName]]
            group.entries[#group.entries + 1] = entry
        else
            orphaned = orphaned + 1
        end
    end

    -- Sort dungeon groups by name
    table.sort(dungeonGroups, function(a, b) return a.name < b.name end)

    -- Sort items within each group by boss
    for _, group in ipairs(dungeonGroups) do
        table.sort(group.entries, function(a, b)
            if (a.bossName or "") ~= (b.bossName or "") then
                return (a.bossName or "") < (b.bossName or "")
            end
            return (a.itemID or 0) < (b.itemID or 0)
        end)
    end

    -- Layout: headers + rows
    local yOffset = 0
    local headerIdx = 0
    local rowIdx = 0
    local width = watchFrame.scrollFrame:GetWidth()
    if not width or width <= 1 then width = 680 end

    for _, group in ipairs(dungeonGroups) do
        headerIdx = headerIdx + 1
        local header = GetOrCreateHeader(headerIdx)
        header:SetPoint("TOPLEFT", sc, "TOPLEFT", 0, -yOffset)
        header:SetPoint("RIGHT", sc, "RIGHT", 0, 0)
        header.dungeonName = group.name

        local collapsed = collapsedDungeons[group.name]
        header.arrow:SetText(collapsed and "+" or "-")
        header.text:SetText(group.name)
        header.countText:SetText(string.format(L["ITEMS_COUNT"], #group.entries))
        header:Show()

        yOffset = yOffset + HEADER_HEIGHT

        if not collapsed then
            for _, entry in ipairs(group.entries) do
                rowIdx = rowIdx + 1
                if not watchFrame.rows[rowIdx] then
                    watchFrame.rows[rowIdx] = self:CreateItemRow(sc, rowIdx)
                end
                local row = watchFrame.rows[rowIdx]
                row:SetPoint("TOPLEFT", sc, "TOPLEFT", 12, -yOffset)
                row:SetPoint("RIGHT", sc, "RIGHT", 0, 0)
                self:SetItemRowData(row, entry)
                yOffset = yOffset + ITEM_ROW_HEIGHT
            end
        end
    end

    if orphaned > 0 then
        yOffset = yOffset + 6
        if not watchFrame.orphanText then
            watchFrame.orphanText = sc:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            watchFrame.orphanText:SetTextColor(0.6, 0.6, 0.6)
            watchFrame.orphanText:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, -yOffset)
        end
        watchFrame.orphanText:SetPoint("TOPLEFT", sc, "TOPLEFT", 8, -yOffset)
        watchFrame.orphanText:SetText(string.format(L["WATCHLIST_UNRESOLVED"], orphaned))
        watchFrame.orphanText:Show()
        yOffset = yOffset + 20
    elseif watchFrame.orphanText then
        watchFrame.orphanText:Hide()
    end

    sc:SetWidth(width)
    sc:SetHeight(yOffset + 10)
end
