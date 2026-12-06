--------------------------------------------------------------
-- DoctorLoot  UI.lua  –  Main frame, tabs, shared UI helpers
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local FRAME_WIDTH = 940
local FRAME_HEIGHT = 620
local TAB_HEIGHT = 30
local ITEM_ROW_HEIGHT = 42
local CONTENT_INSET = 10
local SLOT_SIDEBAR_WIDTH = 104
addon.SLOT_SIDEBAR_WIDTH = SLOT_SIDEBAR_WIDTH

addon.UI = {}

--------------------------------------------------------------
-- 配色：深色玻璃底 + 暗金描边（比纯黑底更有层次）
--------------------------------------------------------------
local COL = {
    panelBg     = { 0.043, 0.047, 0.058, 0.97 },
    panelTop    = { 0.121, 0.129, 0.152, 1.00 },
    panelBottom = { 0.024, 0.026, 0.033, 1.00 },
    gold        = { 0.741, 0.616, 0.365 },
    textGold    = { 1.000, 0.840, 0.420 },
    textNormal  = { 0.620, 0.625, 0.670 },
    hairline    = { 1, 1, 1, 0.06 },
    rowAlt      = { 1, 1, 1, 0.022 },
    rowHover    = { 1, 1, 1, 0.06 },
    selectFill  = { 0.741, 0.616, 0.365, 0.16 },
}
addon.UI_COLORS = COL

-- 纹理渐变（12.x 支持 CreateColor + SetGradient；失败则退回纯色）
local function GradientTexture(tex, c1, c2)
    if tex.SetGradient and CreateColor then
        local ok = pcall(tex.SetGradient, tex, "VERTICAL",
            CreateColor(c1[1], c1[2], c1[3], c1[4] or 1),
            CreateColor(c2[1], c2[2], c2[3], c2[4] or 1))
        if ok then return end
    end
    tex:SetColorTexture((c1[1] + c2[1]) / 2, (c1[2] + c2[2]) / 2, (c1[3] + c2[3]) / 2,
        ((c1[4] or 1) + (c2[4] or 1)) / 2)
end
addon.GradientTexture = GradientTexture

-- 一条 1px 的细线
local function Hairline(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetHeight(1)
    t:SetColorTexture(r, g, b, a or 0.06)
    return t
end

--------------------------------------------------------------
-- Main frame
--------------------------------------------------------------
local mainFrame

-- 界面代数：切换语言时整个主界面会重建一次，重建出来的框架必须换名字，
-- 否则会和上一代重名（同名框架在客户端里是全局变量，容易互相干扰）。
local uiGeneration = 0

-- 给带全局名的子框架起名：第一代用原名，之后加后缀
function addon.UIName(base)
    if uiGeneration <= 1 then return base end
    return base .. "_" .. tostring(uiGeneration)
end

-- 顶栏语言按钮的高亮：每次重建主界面时按当前 addon.lang 重刷一遍
local function RefreshLangButtons(f)
    if not f or not f.langBtns then return end
    local cur = addon:GetLanguage()
    for code, btn in pairs(f.langBtns) do
        local label = (code == "zhCN") and L["LANG_NAME_ZH"] or L["LANG_SHORT_EN"]
        local color = (code == cur) and "|cffffd100" or "|cff9d9d9d"
        btn:SetText(color .. label .. "|r")
    end
end

local function CreateMainFrame()
    uiGeneration = uiGeneration + 1
    addon.uiGeneration = uiGeneration
    local frameName = (uiGeneration <= 1) and "DoctorLootMainFrame"
        or ("DoctorLootMainFrame_" .. tostring(uiGeneration))
    local f = CreateFrame("Frame", frameName, UIParent, "BackdropTemplate")
    if uiGeneration > 1 then
        -- UISpecialFrames / 其它按名字查找的地方一律还认 DoctorLootMainFrame
        _G["DoctorLootMainFrame"] = f
    end
    f:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)

    -- 外框：1px 暗金描边
    f:SetBackdrop({
        bgFile   = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
        insets   = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    f:SetBackdropColor(COL.panelBg[1], COL.panelBg[2], COL.panelBg[3], COL.panelBg[4])
    f:SetBackdropBorderColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.55)

    -- 主体渐变
    f.bgGradient = f:CreateTexture(nil, "BACKGROUND")
    f.bgGradient:SetPoint("TOPLEFT", 1, -1)
    f.bgGradient:SetPoint("BOTTOMRIGHT", -1, 1)
    GradientTexture(f.bgGradient, COL.panelTop, COL.panelBottom)

    -- 内衬线（离边框 5px 的极淡白线，做出"双层卡纸"的层次）
    f.innerLine = CreateFrame("Frame", nil, f, "BackdropTemplate")
    f.innerLine:SetPoint("TOPLEFT", 5, -5)
    f.innerLine:SetPoint("BOTTOMRIGHT", -5, 5)
    f.innerLine:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    f.innerLine:SetBackdropBorderColor(1, 1, 1, 0.05)

    ------------------------------------------------------------
    -- 顶部标题带
    ------------------------------------------------------------
    f.header = CreateFrame("Frame", nil, f)
    f.header:SetPoint("TOPLEFT", 6, -6)
    f.header:SetPoint("TOPRIGHT", -6, -6)
    f.header:SetHeight(54)

    local headerBg = f.header:CreateTexture(nil, "BACKGROUND")
    headerBg:SetAllPoints()
    GradientTexture(headerBg, { 0.180, 0.192, 0.224, 1 }, { 0.070, 0.075, 0.090, 1 })

    local headerLine = Hairline(f.header, "ARTWORK", COL.gold[1], COL.gold[2], COL.gold[3], 0.40)
    headerLine:SetPoint("BOTTOMLEFT")
    headerLine:SetPoint("BOTTOMRIGHT")

    -- 书本 logo（带 1px 金边）
    local logo = CreateFrame("Frame", nil, f.header, "BackdropTemplate")
    logo:SetSize(38, 38)
    logo:SetPoint("LEFT", 10, 0)
    logo:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    logo:SetBackdropColor(0, 0, 0, 0.65)
    logo:SetBackdropBorderColor(COL.gold[1], COL.gold[2], COL.gold[3], 0.75)
    logo.icon = logo:CreateTexture(nil, "ARTWORK")
    logo.icon:SetPoint("TOPLEFT", 2, -2)
    logo.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    logo.icon:SetTexture(addon.LOGO_TEXTURE)
    logo.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    f.logo = logo

    f.titleText = f.header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.titleText:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -3)
    f.titleText:SetText(L["ADDON_NAME"])
    f.titleText:SetTextColor(0.98, 0.90, 0.70)

    f.subTitle = f.header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.subTitle:SetPoint("TOPLEFT", f.titleText, "BOTTOMLEFT", 1, -3)
    f.subTitle:SetText(string.format("v%s  ·  %s", tostring(addon.version or ""), L["ADDON_SUBTITLE"]))
    f.subTitle:SetTextColor(0.52, 0.52, 0.57)

    f.closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.closeBtn:SetSize(24, 24)
    f.closeBtn:SetPoint("TOPRIGHT", -6, -8)
    f.closeBtn:SetScript("OnClick", function() f:Hide() end)

    ------------------------------------------------------------
    -- 页签
    ------------------------------------------------------------
    f.tabContainer = CreateFrame("Frame", nil, f)
    f.tabContainer:SetPoint("TOPLEFT", f.header, "BOTTOMLEFT", 4, -8)
    f.tabContainer:SetPoint("TOPRIGHT", f.header, "BOTTOMRIGHT", -4, -8)
    f.tabContainer:SetHeight(TAB_HEIGHT)

    local tabLine = Hairline(f, "ARTWORK", 1, 1, 1, 0.07)
    tabLine:SetPoint("TOPLEFT", f.tabContainer, "BOTTOMLEFT", 0, 2)
    tabLine:SetPoint("TOPRIGHT", f.tabContainer, "BOTTOMRIGHT", 0, 2)

    ------------------------------------------------------------
    -- 内容区
    ------------------------------------------------------------
    f.content = CreateFrame("Frame", nil, f)
    f.content:SetPoint("TOPLEFT", f.tabContainer, "BOTTOMLEFT", 0, -4)
    f.content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -CONTENT_INSET, CONTENT_INSET)

    -- 右上角：职业/专精下拉
    f.navArea = CreateFrame("Frame", nil, f.header)
    f.navArea:SetSize(206, 24)
    f.navArea:SetPoint("RIGHT", f.header, "RIGHT", -34, 0)

    -- 紧挨职业选择左侧：界面语言切换（中文 / EN）
    -- 按钮放在 header 里，重建主界面时会一并重建；不用像设置页那样单独刷新。
    f.langBtns = {}
    local langAnchor = f.navArea
    for _, code in ipairs({ "enUS", "zhCN" }) do
        local langCode = code   -- Lua 5.1：循环变量会被复用，闭包必须自己留一份
        local btn = CreateFrame("Button", nil, f.header, "UIPanelButtonTemplate")
        btn:SetSize(52, 24)
        btn:SetPoint("RIGHT", langAnchor, "LEFT", -6, 0)
        btn:SetScript("OnClick", function() addon:SetLanguage(langCode) end)
        btn:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(L["SETTINGS_LANGUAGE"], 1, 0.90, 0.60)
            GameTooltip:AddLine(L["SETTINGS_LANGUAGE_DESC"], 0.82, 0.82, 0.86, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        f.langBtns[code] = btn
        langAnchor = btn
    end
    RefreshLangButtons(f)

    f.tabs = {}
    f.tabFrames = {}
    f.activeTab = nil

    f:Hide()
    return f
end

--------------------------------------------------------------
-- Class/Spec dropdown (top-right of main frame)
--------------------------------------------------------------
local function BuildClassSpecData()
    local data = {} -- { { classID, className, classColor, specs = { {specID, specName}, ... } }, ... }
    -- class/spec APIs have been reshuffled a few times; never break the UI over them
    pcall(function()
        for classID = 1, GetNumClasses() do
            local classInfo = C_CreatureInfo.GetClassInfo(classID)
            if classInfo then
                local classColor = C_ClassColor.GetClassColor(classInfo.classFile)
                local entry = {
                    classID = classID,
                    className = classInfo.className,
                    classFile = classInfo.classFile,
                    color = classColor,
                    specs = {},
                }
                for specIdx = 1, GetNumSpecializationsForClassID(classID) do
                    local specID, specName = GetSpecializationInfoForClassID(classID, specIdx)
                    if specID then
                        entry.specs[#entry.specs + 1] = { specID = specID, specName = specName }
                    end
                end
                data[#data + 1] = entry
            end
        end
    end)
    return data
end

local function CreateClassSpecDropdown(parent)
    local dropdown = CreateFrame("Button", nil, parent)
    dropdown:SetSize(200, 24)
    dropdown:SetPoint("RIGHT", parent, "RIGHT", 0, 0)

    dropdown.bg = dropdown:CreateTexture(nil, "BACKGROUND")
    dropdown.bg:SetAllPoints()
    dropdown.bg:SetColorTexture(0.06, 0.065, 0.08, 0.92)

    dropdown.border = dropdown:CreateTexture(nil, "BORDER")
    dropdown.border:SetPoint("TOPLEFT", -1, 1)
    dropdown.border:SetPoint("BOTTOMRIGHT", 1, -1)
    dropdown.border:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.35)

    dropdown.text = dropdown:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dropdown.text:SetPoint("LEFT", 6, 0)
    dropdown.text:SetPoint("RIGHT", -18, 0)
    dropdown.text:SetJustifyH("LEFT")
    dropdown.text:SetWordWrap(false)

    dropdown.arrow = dropdown:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dropdown.arrow:SetPoint("RIGHT", -4, 0)
    dropdown.arrow:SetText("\226\150\188")

    -- Menu frame (two-level: class list → spec sub-list)
    local menu = CreateFrame("Frame", "DoctorLootClassSpecMenu", dropdown)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetClampedToScreen(true)
    menu.bg = menu:CreateTexture(nil, "BACKGROUND")
    menu.bg:SetAllPoints()
    menu.bg:SetColorTexture(0.05, 0.055, 0.07, 0.97)
    menu.border = menu:CreateTexture(nil, "BORDER")
    menu.border:SetPoint("TOPLEFT", -1, 1)
    menu.border:SetPoint("BOTTOMRIGHT", 1, -1)
    menu.border:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.30)
    menu:EnableMouse(true)
    menu:Hide()

    local subMenu = CreateFrame("Frame", "DoctorLootSpecSubMenu", menu)
    subMenu:SetFrameStrata("FULLSCREEN_DIALOG")
    subMenu:SetClampedToScreen(true)
    subMenu.bg = subMenu:CreateTexture(nil, "BACKGROUND")
    subMenu.bg:SetAllPoints()
    subMenu.bg:SetColorTexture(0.05, 0.055, 0.07, 0.97)
    subMenu.border = subMenu:CreateTexture(nil, "BORDER")
    subMenu.border:SetPoint("TOPLEFT", -1, 1)
    subMenu.border:SetPoint("BOTTOMRIGHT", 1, -1)
    subMenu.border:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.30)
    subMenu:EnableMouse(true)
    subMenu:Hide()

    local classSpecData = BuildClassSpecData()
    local classButtons = {}
    local specButtons = {}

    local BTN_W, BTN_H = 160, 18

    -- Build class buttons
    for i, cls in ipairs(classSpecData) do
        local btn = CreateFrame("Button", nil, menu)
        btn:SetSize(BTN_W, BTN_H)
        btn:SetPoint("TOPLEFT", menu, "TOPLEFT", 2, -(i - 1) * BTN_H - 2)

        btn.highlight = btn:CreateTexture(nil, "HIGHLIGHT")
        btn.highlight:SetAllPoints()
        btn.highlight:SetColorTexture(1, 1, 1, 0.1)

        btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        btn.text:SetPoint("LEFT", 4, 0)
        btn.text:SetText(cls.className)
        if cls.color then
            btn.text:SetTextColor(cls.color.r, cls.color.g, cls.color.b)
        end

        btn.arrowText = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        btn.arrowText:SetPoint("RIGHT", -2, 0)
        btn.arrowText:SetText("|TInterface\\ChatFrame\\ChatFrameExpandArrow:12:12|t")
        btn.arrowText:SetTextColor(0.5, 0.5, 0.5)

        btn:SetScript("OnEnter", function(self)
            -- Show spec sub-menu
            for _, sb in ipairs(specButtons) do sb:Hide() end
            subMenu:SetPoint("TOPLEFT", self, "TOPRIGHT", 1, 0)

            -- "All specs" option
            if not specButtons[0] then
                local allBtn = CreateFrame("Button", nil, subMenu)
                allBtn:SetSize(BTN_W, BTN_H)
                allBtn.highlight = allBtn:CreateTexture(nil, "HIGHLIGHT")
                allBtn.highlight:SetAllPoints()
                allBtn.highlight:SetColorTexture(1, 1, 1, 0.1)
                allBtn.text = allBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                allBtn.text:SetPoint("LEFT", 4, 0)
                specButtons[0] = allBtn
            end
            local allBtn = specButtons[0]
            allBtn:SetPoint("TOPLEFT", subMenu, "TOPLEFT", 2, -2)
            allBtn.text:SetText(addon.L["ALL_SPECS"])
            if cls.color then
                allBtn.text:SetTextColor(cls.color.r, cls.color.g, cls.color.b)
            end
            allBtn:SetScript("OnClick", function()
                addon.currentClassID = cls.classID
                addon.currentSpecID = 0
                local label = cls.className
                if cls.color then
                    dropdown.text:SetText(cls.color:WrapTextInColorCode(label))
                else
                    dropdown.text:SetText(label)
                end
                menu:Hide(); subMenu:Hide()
                addon:ReloadDataForFilter(cls.classID, 0)
            end)
            allBtn:Show()

            local specCount = #cls.specs
            for si, spec in ipairs(cls.specs) do
                local sbtn = specButtons[si]
                if not sbtn then
                    sbtn = CreateFrame("Button", nil, subMenu)
                    sbtn:SetSize(BTN_W, BTN_H)
                    sbtn.highlight = sbtn:CreateTexture(nil, "HIGHLIGHT")
                    sbtn.highlight:SetAllPoints()
                    sbtn.highlight:SetColorTexture(1, 1, 1, 0.1)
                    sbtn.text = sbtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                    sbtn.text:SetPoint("LEFT", 4, 0)
                    specButtons[si] = sbtn
                end
                sbtn:SetPoint("TOPLEFT", subMenu, "TOPLEFT", 2, -si * BTN_H - 2)
                sbtn.text:SetText(spec.specName)
                if cls.color then
                    sbtn.text:SetTextColor(cls.color.r, cls.color.g, cls.color.b)
                end
                sbtn:SetScript("OnClick", function()
                    addon.currentClassID = cls.classID
                    addon.currentSpecID = spec.specID
                    local label = cls.className .. " - " .. spec.specName
                    if cls.color then
                        dropdown.text:SetText(cls.color:WrapTextInColorCode(label))
                    else
                        dropdown.text:SetText(label)
                    end
                    menu:Hide(); subMenu:Hide()
                    addon:ReloadDataForFilter(cls.classID, spec.specID)
                end)
                sbtn:Show()
            end

            subMenu:SetSize(BTN_W + 4, (specCount + 1) * BTN_H + 4)
            subMenu:Show()
        end)

        classButtons[i] = btn
    end

    menu:SetSize(BTN_W + 4, #classSpecData * BTN_H + 4)
    menu:SetPoint("TOPRIGHT", dropdown, "BOTTOMRIGHT", 0, -1)

    dropdown:SetScript("OnClick", function()
        if menu:IsShown() then
            menu:Hide(); subMenu:Hide()
        else
            menu:Show()
        end
    end)

    -- Auto-close on outside click
    menu:SetScript("OnUpdate", function(self)
        if not self:IsMouseOver() and not subMenu:IsMouseOver() and not dropdown:IsMouseOver() then
            if IsMouseButtonDown("LeftButton") then
                self:Hide(); subMenu:Hide()
            end
        end
    end)

    -- Set initial text
    local function SetInitialLabel()
        local cID = addon.currentClassID
        local sID = addon.currentSpecID
        for _, cls in ipairs(classSpecData) do
            if cls.classID == cID then
                local label = cls.className
                for _, spec in ipairs(cls.specs) do
                    if spec.specID == sID then
                        label = cls.className .. " - " .. spec.specName
                        break
                    end
                end
                if cls.color then
                    dropdown.text:SetText(cls.color:WrapTextInColorCode(label))
                else
                    dropdown.text:SetText(label)
                end
                return
            end
        end
        dropdown.text:SetText("")
    end
    SetInitialLabel()

    return dropdown
end

--------------------------------------------------------------
-- Tab system (custom buttons, no legacy templates)
--------------------------------------------------------------
local TAB_WIDTH = 88
local TAB_SELECTED_FILL = { COL.gold[1], COL.gold[2], COL.gold[3], 0.16 }
local TAB_NORMAL_FILL   = { 0, 0, 0, 0.32 }
local TAB_TEXT_SELECTED = { COL.textGold[1], COL.textGold[2], COL.textGold[3] }
local TAB_TEXT_NORMAL   = { 0.62, 0.625, 0.67 }

local function SelectTabVisual(tab)
    tab.bg:SetColorTexture(unpack(TAB_SELECTED_FILL))
    tab.text:SetTextColor(unpack(TAB_TEXT_SELECTED))
    tab.bottomLine:Show()
end

local function DeselectTabVisual(tab)
    tab.bg:SetColorTexture(unpack(TAB_NORMAL_FILL))
    tab.text:SetTextColor(unpack(TAB_TEXT_NORMAL))
    tab.bottomLine:Hide()
end

local function CreateTab(parent, index, text)
    local tab = CreateFrame("Button", addon.UIName("DoctorLootTab" .. index), parent.tabContainer)
    tab:SetID(index)
    tab:SetSize(TAB_WIDTH, TAB_HEIGHT)

    tab.bg = tab:CreateTexture(nil, "BACKGROUND")
    tab.bg:SetAllPoints()
    tab.bg:SetColorTexture(unpack(TAB_NORMAL_FILL))

    tab.highlight = tab:CreateTexture(nil, "HIGHLIGHT")
    tab.highlight:SetAllPoints()
    tab.highlight:SetColorTexture(unpack(COL.rowHover))

    -- 选中态：底部 2px 金色下划线
    tab.bottomLine = tab:CreateTexture(nil, "OVERLAY")
    tab.bottomLine:SetHeight(2)
    tab.bottomLine:SetPoint("BOTTOMLEFT")
    tab.bottomLine:SetPoint("BOTTOMRIGHT")
    tab.bottomLine:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.95)
    tab.bottomLine:Hide()

    -- 右侧分隔线
    tab.sep = tab:CreateTexture(nil, "ARTWORK")
    tab.sep:SetWidth(1)
    tab.sep:SetPoint("TOPRIGHT", 0, -6)
    tab.sep:SetPoint("BOTTOMRIGHT", 0, 8)
    tab.sep:SetColorTexture(1, 1, 1, 0.07)

    tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tab.text:SetPoint("CENTER", 0, 1)
    tab.text:SetText(text)
    tab.text:SetTextColor(unpack(TAB_TEXT_NORMAL))

    tab:SetScript("OnClick", function(self)
        addon:SelectTab(self:GetID())
    end)

    if index == 1 then
        tab:SetPoint("BOTTOMLEFT", parent.tabContainer, "BOTTOMLEFT", 0, 0)
    else
        tab:SetPoint("LEFT", parent.tabs[index - 1], "RIGHT", 1, 0)
    end

    parent.tabs[index] = tab
    return tab
end

function addon:SelectTab(tabIndex)
    if not mainFrame or not tabIndex then return end
    if not mainFrame.tabs[tabIndex] then return end
    for i, frame in pairs(mainFrame.tabFrames) do
        if frame then frame:Hide() end
    end
    for i, tab in pairs(mainFrame.tabs) do
        DeselectTabVisual(tab)
    end

    if mainFrame.tabFrames[tabIndex] then
        mainFrame.tabFrames[tabIndex]:Show()
    end
    SelectTabVisual(mainFrame.tabs[tabIndex])
    mainFrame.activeTab = tabIndex

    -- Trigger refresh
    if tabIndex == self.TAB_STATS and self.RefreshStatsTab then
        self:RefreshStatsTab()
    elseif tabIndex == self.TAB_DUNGEON and self.RefreshDungeonTab then
        self:RefreshDungeonTab()
    elseif tabIndex == self.TAB_RAID and self.RefreshRaidTab then
        self:RefreshRaidTab()
    elseif tabIndex == self.TAB_WATCHLIST and self.RefreshWatchlistTab then
        self:RefreshWatchlistTab()
    elseif tabIndex == self.TAB_SETTINGS and self.RefreshSettingsTab then
        self:RefreshSettingsTab()
    end
end

--------------------------------------------------------------
-- 通用面板底：深色玻璃 + 1px 细边（页签内容、侧栏都用它）
--------------------------------------------------------------
function addon:ApplyPanelStyle(frame, alpha)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    GradientTexture(bg, { 0.070, 0.075, 0.090, alpha or 0.55 },
                        { 0.020, 0.022, 0.028, alpha or 0.55 })

    local b = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    b:SetAllPoints()
    b:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    b:SetBackdropBorderColor(1, 1, 1, 0.06)
    frame.panelBorder = b
    frame.panelBg = bg
    return bg
end

--------------------------------------------------------------
-- Create a tab content frame
--------------------------------------------------------------
local function CreateTabContentFrame(parent, index)
    local f = CreateFrame("Frame", nil, parent.content)
    f:SetAllPoints(parent.content)
    addon:ApplyPanelStyle(f, 0.5)
    f:Hide()
    parent.tabFrames[index] = f
    return f
end

--------------------------------------------------------------
-- Shared: 无滚动条的滚动框架
--   用普通 ScrollFrame + 鼠标滚轮替代 ScrollFrameTemplate，
--   这样右侧不会再出现一根常驻的拖动条（滑块）。
--------------------------------------------------------------
function addon:CreateBareScrollFrame(parent)
    local scroll = CreateFrame("ScrollFrame", nil, parent)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetWidth(100)
    scroll:SetScrollChild(child)
    scroll.scrollChild = child

    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll() or 0
        local maxScroll = self:GetVerticalScrollRange() or 0
        cur = cur - (delta or 0) * 36
        if cur < 0 then cur = 0 end
        if cur > maxScroll then cur = maxScroll end
        self:SetVerticalScroll(cur)
    end)

    scroll:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then child:SetWidth(w) end
    end)

    return scroll, child
end

--------------------------------------------------------------
-- 让列表按钮也能滚动所属列表（鼠标停在按钮上时滚轮可用）
--------------------------------------------------------------
function addon:ForwardMouseWheel(btn, scrollFrame)
    if not btn or not scrollFrame then return end
    btn:EnableMouseWheel(true)
    btn:SetScript("OnMouseWheel", function(_, delta)
        local cur = scrollFrame:GetVerticalScroll() or 0
        local maxScroll = scrollFrame:GetVerticalScrollRange() or 0
        cur = cur - (delta or 0) * 40
        if cur < 0 then cur = 0 end
        if cur > maxScroll then cur = maxScroll end
        scrollFrame:SetVerticalScroll(cur)
    end)
end

--------------------------------------------------------------
-- 通用列表按钮样式（部位栏 / 地下城 / 团队副本树共用）
--------------------------------------------------------------
function addon:StyleListButton(btn)
    btn.bg = btn.bg or btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    btn.bg:SetColorTexture(0.14, 0.145, 0.17, 0.55)

    btn.highlight = btn.highlight or btn:CreateTexture(nil, "HIGHLIGHT")
    btn.highlight:SetAllPoints()
    btn.highlight:SetColorTexture(COL.rowHover[1], COL.rowHover[2], COL.rowHover[3], COL.rowHover[4])

    -- 选中态：金色填充 + 左侧 2px 金条
    btn.selectedTex = btn.selectedTex or btn:CreateTexture(nil, "OVERLAY")
    btn.selectedTex:SetAllPoints()
    btn.selectedTex:SetColorTexture(COL.selectFill[1], COL.selectFill[2], COL.selectFill[3], COL.selectFill[4])
    btn.selectedTex:Hide()

    btn.selectedBar = btn.selectedBar or btn:CreateTexture(nil, "OVERLAY")
    btn.selectedBar:SetWidth(2)
    btn.selectedBar:SetPoint("TOPLEFT", 0, 0)
    btn.selectedBar:SetPoint("BOTTOMLEFT", 0, 0)
    btn.selectedBar:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.95)
    btn.selectedBar:Hide()

    return btn
end

function addon:SetListButtonSelected(btn, selected)
    if not btn then return end
    if selected then
        if btn.selectedTex then btn.selectedTex:Show() end
        if btn.selectedBar then btn.selectedBar:Show() end
    else
        if btn.selectedTex then btn.selectedTex:Hide() end
        if btn.selectedBar then btn.selectedBar:Hide() end
    end
end

--------------------------------------------------------------
-- Shared: 左侧部位筛选栏（"全部" + 每个部位）
--   onSelect(slotKey)  slotKey == nil 表示"全部"
--------------------------------------------------------------
function addon:CreateSlotSidebar(parent, onSelect)
    local sidebar = CreateFrame("Frame", nil, parent)
    sidebar:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    sidebar:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    sidebar:SetWidth(SLOT_SIDEBAR_WIDTH)

    local bg = sidebar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    GradientTexture(bg, { 0.075, 0.080, 0.096, 0.72 }, { 0.020, 0.022, 0.028, 0.72 })

    -- 右缘 1px 分隔线
    local edge = sidebar:CreateTexture(nil, "ARTWORK")
    edge:SetWidth(1)
    edge:SetPoint("TOPRIGHT", 0, -4)
    edge:SetPoint("BOTTOMRIGHT", 0, 4)
    edge:SetColorTexture(1, 1, 1, 0.06)

    local scroll, child = addon:CreateBareScrollFrame(sidebar)
    scroll:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 2, -6)
    scroll:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -6, 4)
    child:SetWidth(SLOT_SIDEBAR_WIDTH - 12)

    local options = { { key = nil, label = L["ALL_SLOTS"] } }
    for _, slotKey in ipairs(addon.SLOT_ORDER) do
        local locKey = addon.SLOT_LOCALE_KEY[slotKey]
        options[#options + 1] = { key = slotKey, label = L[locKey] or slotKey }
    end

    sidebar.buttons = {}
    sidebar.selected = addon.slotFilter   -- nil = 全部（两个页签共享）

    local function UpdateVisuals()
        for _, btn in ipairs(sidebar.buttons) do
            addon:SetListButtonSelected(btn, btn.slotKey == sidebar.selected)
        end
    end

    local BTN_H = 24
    for i, opt in ipairs(options) do
        local btn = CreateFrame("Button", nil, child)
        btn:SetSize(SLOT_SIDEBAR_WIDTH - 12, BTN_H)
        btn:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(i - 1) * (BTN_H + 2) - 2)
        addon:StyleListButton(btn)

        btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        btn.text:SetPoint("CENTER")
        btn.text:SetText(opt.label)
        btn.text:SetTextColor(0.86, 0.86, 0.88)

        addon:ForwardMouseWheel(btn, scroll)

        btn.slotKey = opt.key
        btn:SetScript("OnClick", function(self)
            sidebar.selected = self.slotKey
            UpdateVisuals()
            if onSelect then onSelect(self.slotKey) end
        end)

        sidebar.buttons[i] = btn
    end
    child:SetHeight(#options * (BTN_H + 2) + 4)

    sidebar.UpdateVisuals = UpdateVisuals
    UpdateVisuals()

    return sidebar
end

--------------------------------------------------------------
-- Shared: Scrollable item list
--------------------------------------------------------------
function addon:CreateScrollableList(parent)
    local scrollFrame = CreateFrame("ScrollFrame", nil, parent, "ScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -4)
    scrollFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -24, 4)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    -- GetWidth() is 0 until the frame is laid out; 0 is truthy in Lua, so never
    -- assign it directly or the list would be zero-width.
    local width = scrollFrame:GetWidth()
    if not width or width <= 1 then width = FRAME_WIDTH - 60 end
    scrollChild:SetWidth(width)
    scrollFrame:SetScrollChild(scrollChild)

    scrollFrame.scrollChild = scrollChild
    scrollFrame.rows = {}

    scrollFrame:SetScript("OnSizeChanged", function(self, w)
        if w and w > 1 then
            scrollChild:SetWidth(w)
        end
    end)

    return scrollFrame
end

--------------------------------------------------------------
-- 套装部件悬浮链接：按"当前查看的专精"实时构造。
--
-- 12.1 的 2/4 件套效果是**按专精区分**的：同一件套装，武器战/狂战/防战
-- 看到的效果文字完全不同，客户端靠 item link 里的 specID 决定显示哪一套。
-- 装备池里的套装链接是扫描时缓存的（specID 定死在那一刻），如果直接拿它
-- SetHyperlink，切到别的职业/专精后 tooltip 里就会显示错的套装效果。
--
-- 这里跟 KeystoneLoot 的做法对齐：每次展示都重新按当前专精生成链接。
-- 只对套装部件生效；普通装备沿用缓存链接（它们的属性与专精无关）。
--------------------------------------------------------------
function addon:ResolveRowHyperlink(row)
    local itemID = row.itemID
    local link = row.itemLink
    if itemID and row.isTierPiece and addon.BuildMythLink then
        local spec = addon.currentSpecID
        if not spec or spec == 0 then spec = nil end   -- nil → BuildMythLink 回退到玩家当前专精
        local fresh = addon.BuildMythLink(itemID, spec)
        if fresh then link = fresh end
    end
    if not link then return nil end
    return (addon.ToItemHyperlink and addon.ToItemHyperlink(link, itemID)) or link
end

--------------------------------------------------------------
-- Shared: Create an item row
--------------------------------------------------------------
function addon:CreateItemRow(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ITEM_ROW_HEIGHT)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * ITEM_ROW_HEIGHT)
    row:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    row:EnableMouse(true)

    -- 隔行微弱底色 + 底部 1px 细线：比纯平底色更有层次
    if index % 2 == 0 then
        row.altBg = row:CreateTexture(nil, "BACKGROUND")
        row.altBg:SetAllPoints()
        row.altBg:SetColorTexture(COL.rowAlt[1], COL.rowAlt[2], COL.rowAlt[3], COL.rowAlt[4])
    end

    row.sep = row:CreateTexture(nil, "ARTWORK")
    row.sep:SetHeight(1)
    row.sep:SetPoint("BOTTOMLEFT", 6, 0)
    row.sep:SetPoint("BOTTOMRIGHT", -6, 0)
    row.sep:SetColorTexture(1, 1, 1, 0.05)

    -- Background highlight
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(COL.rowHover[1], COL.rowHover[2], COL.rowHover[3], COL.rowHover[4])

    -- Watching indicator (left bar)
    row.watchBar = row:CreateTexture(nil, "OVERLAY")
    row.watchBar:SetSize(3, ITEM_ROW_HEIGHT - 4)
    row.watchBar:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.watchBar:SetColorTexture(0, 0.8, 1, 1)
    row.watchBar:Hide()

    -- Icon (with quality-colored border; epic = purple)
    row.iconBox = CreateFrame("Frame", nil, row)
    row.iconBox:SetSize(ITEM_ROW_HEIGHT - 4, ITEM_ROW_HEIGHT - 4)
    row.iconBox:SetPoint("LEFT", row, "LEFT", 6, 0)

    row.iconBg = row.iconBox:CreateTexture(nil, "BACKGROUND")
    row.iconBg:SetAllPoints()
    row.iconBg:SetColorTexture(0, 0, 0, 0.85)

    row.icon = row.iconBox:CreateTexture(nil, "ARTWORK")
    row.icon:SetPoint("TOPLEFT", row.iconBox, "TOPLEFT", 2, -2)
    row.icon:SetPoint("BOTTOMRIGHT", row.iconBox, "BOTTOMRIGHT", -2, 2)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    -- 品质边框（史诗=紫色），四边用纯色贴图拼，避免依赖 BackdropTemplate
    local BORDER = 2
    row.borderEdges = {}
    local function Edge(a, b, horizontal)
        local t = row.iconBox:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(1, 0, 1, 1)     -- 默认品红：万一没被覆盖，一眼能看出是 bug
        t:SetPoint(a, row.iconBox, a, 0, 0)
        t:SetPoint(b, row.iconBox, b, 0, 0)
        if horizontal then t:SetHeight(BORDER) else t:SetWidth(BORDER) end
        row.borderEdges[#row.borderEdges + 1] = t
    end
    Edge("TOPLEFT", "TOPRIGHT", true)
    Edge("BOTTOMLEFT", "BOTTOMRIGHT", true)
    Edge("TOPLEFT", "BOTTOMLEFT", false)
    Edge("TOPRIGHT", "BOTTOMRIGHT", false)

    -- ROLL 币角标（图标左下角的小骰子）
    row.diceBadge = CreateFrame("Frame", nil, row)
    row.diceBadge:SetSize(15, 15)
    row.diceBadge:SetPoint("BOTTOMLEFT", row.iconBox, "BOTTOMLEFT", -3, -3)
    row.diceBadge:SetFrameStrata(row:GetFrameStrata())
    row.diceBadge:SetFrameLevel(row:GetFrameLevel() + 5)

    row.diceBadge.bg = row.diceBadge:CreateTexture(nil, "BACKGROUND")
    row.diceBadge.bg:SetAllPoints()
    row.diceBadge.bg:SetColorTexture(0.03, 0.03, 0.04, 0.96)

    row.diceBadge.edge = row.diceBadge:CreateTexture(nil, "BORDER")
    row.diceBadge.edge:SetPoint("TOPLEFT", -1, 1)
    row.diceBadge.edge:SetPoint("BOTTOMRIGHT", 1, -1)
    row.diceBadge.edge:SetColorTexture(COL.gold[1], COL.gold[2], COL.gold[3], 0.9)

    row.diceBadge.dice = row.diceBadge:CreateTexture(nil, "ARTWORK")
    row.diceBadge.dice:SetPoint("TOPLEFT", 1, -1)
    row.diceBadge.dice:SetPoint("BOTTOMRIGHT", -1, 1)
    row.diceBadge.dice:SetTexture("Interface\\Icons\\INV_Misc_Dice_02")
    row.diceBadge.dice:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    -- 图标贴图万一不可用，用"骰"字兜底（英文客户端用 R）
    row.diceBadge.fallback = row.diceBadge:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.diceBadge.fallback:SetPoint("CENTER", 0, 0)
    row.diceBadge.fallback:SetText(L["DICE_FALLBACK"])
    row.diceBadge.fallback:SetTextColor(1, 0.82, 0)
    row.diceBadge.fallback:Hide()

    row.diceBadge:Hide()

    -- "已拥有"标记（KeystoneLoot 同款对勾），贴在图标左上角。
    -- 单独做一个子框架 + 抬高 FrameLevel：品质边框是 iconBox 上的 OVERLAY 纹理，
    -- 同一层里只按创建顺序绘制，纹理挂在父框架上也压不过兄弟子框架的内容。
    -- 用更高 FrameLevel 的框架才能稳定盖在图标和边框之上，且不被裁切。
    row.ownedFrame = CreateFrame("Frame", nil, row)
    row.ownedFrame:SetSize(18, 18)
    row.ownedFrame:SetPoint("TOPLEFT", row.iconBox, "TOPLEFT", -2, 2)
    row.ownedFrame:SetFrameStrata(row:GetFrameStrata())
    row.ownedFrame:SetFrameLevel(row:GetFrameLevel() + 6)

    row.ownedMark = row.ownedFrame:CreateTexture(nil, "OVERLAY")
    row.ownedMark:SetAllPoints()
    local hasCheckAtlas = false
    if type(C_Texture) == "table" and type(C_Texture.GetAtlasInfo) == "function" then
        local okAtlas, info = pcall(C_Texture.GetAtlasInfo, "common-icon-checkmark")
        hasCheckAtlas = okAtlas and info ~= nil
    end
    if hasCheckAtlas then
        pcall(row.ownedMark.SetAtlas, row.ownedMark, "common-icon-checkmark")
    else
        row.ownedMark:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    end
    row.ownedMark:Hide()

    -- Item name
    row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.nameText:SetPoint("TOPLEFT", row.iconBox, "TOPRIGHT", 10, -2)
    row.nameText:SetPoint("RIGHT", row, "RIGHT", -300, 0)
    row.nameText:SetJustifyH("LEFT")
    row.nameText:SetWordWrap(false)

    -- Sub info (dungeon + boss + token tag)
    --   这一行独占整行宽度：以前右边界被钉在 -300（给属性文字留位），
    --   套装兑换物的副标题特别长，单行放不下就被裁成 "..."。
    --   属性文字挪到第一行右侧后，副标题可以用满整行。
    row.subText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.subText:SetPoint("TOPLEFT", row.nameText, "BOTTOMLEFT", 0, -2)
    row.subText:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.subText:SetJustifyH("LEFT")
    row.subText:SetTextColor(0.6, 0.6, 0.6)
    -- 只显示一行：空间不够就交给客户端显示 "..."，不折行、不撑高行高。
    row.subText:SetWordWrap(false)

    -- 套装部件标签（第二行最右侧）
    --   放在名字后面时：名字本身是紫色的，接一长串黄色字既挤又容易被
    --   名字区宽度截断（显示成"（套装部件 · 需…"）。挪到副标题行右端、
    --   文案压成"套装 · 需兑换"，既完整又不挤名字。
    row.tierTag = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.tierTag:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -18)
    row.tierTag:SetJustifyH("RIGHT")
    row.tierTag:SetTextColor(1, 0.82, 0)
    row.tierTag:SetWordWrap(false)
    row.tierTag:SetText(L["TAG_TIER_PIECE"] or "套装 · 需兑换")
    row.tierTag:Hide()

    -- Stats text (right side of the FIRST line, same row as the item name)
    row.statsText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.statsText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -2)
    row.statsText:SetJustifyH("RIGHT")
    row.statsText:SetWidth(286)
    row.statsText:SetWordWrap(false)

    -- Tooltip on hover
    row:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")

        -- 优先用（神话 6/6）链接；套装部件按当前专精实时重建，
        -- 否则 2/4 件套效果会停留在扫描时的专精上（见 ResolveRowHyperlink）。
        local shown = false
        local hyperlink = addon:ResolveRowHyperlink(self)
        if hyperlink then
            shown = pcall(GameTooltip.SetHyperlink, GameTooltip, hyperlink)
        end
        if not shown and type(GameTooltip.SetItemByID) == "function" then
            shown = pcall(GameTooltip.SetItemByID, GameTooltip, self.itemID)
        end
        if not shown then
            local fallback = (addon.ResolveItemName and addon.ResolveItemName(self.itemID))
                or L["ITEM_NAME_LOADING"]
            GameTooltip:SetText(fallback, 1, 1, 1)
        end

        if addon:IsItemWatched(self.itemID) then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["WATCHING"], 0, 0.8, 1)
        else
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L["CLICK_TO_WATCH"], 0.5, 0.5, 0.5)
        end

        if addon.HasRolledItem and addon:HasRolledItem(self.itemID) then
            GameTooltip:AddLine(L["ROLL_BADGE_TIP"], 1, 0.82, 0)
        end
        -- ROLL 币池进度：本池已抽到几件 / 共几件（抽完一轮游戏会重置）
        if addon.GetRollPoolTooltipLine then
            local poolLine = addon:GetRollPoolTooltipLine(self.itemID)
            if poolLine then
                GameTooltip:AddLine(poolLine, 0.55, 0.75, 1)
            end
        end
        GameTooltip:AddLine(L["ROLL_MARK_HINT"], 0.45, 0.45, 0.5)

        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
    end)

    -- Right click: toggle watchlist (Ctrl + 右键 = 手动标记 / 取消 ROLL 币记录)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        if button == "RightButton" and self.itemID then
            if IsControlKeyDown() and addon.ToggleRollMark then
                addon:ToggleRollMark(self.itemID)
                if mainFrame and mainFrame.activeTab then
                    addon:SelectTab(mainFrame.activeTab)
                end
                return
            end
            if addon:IsItemWatched(self.itemID) then
                addon:RemoveFromWatchlist(self.itemID)
            else
                addon:AddToWatchlist(self.itemID, self.dungeonName, self.bossName, {
                    link = self.itemLink,
                    icon = self.itemIcon,
                    slotKey = self.slotKey,
                    ilvl = self.itemIlvl,
                    -- 名字只是快照：显示时按 id 向客户端要当前语言的名字
                    journalID = self.journalID,
                    encounterID = self.encounterID,
                    name = (addon.ResolveItemName and addon.ResolveItemName(self.itemID)) or self.itemName,
                })
            end
            -- Refresh current view
            if mainFrame and mainFrame.activeTab then
                addon:SelectTab(mainFrame.activeTab)
            end
        elseif button == "LeftButton" then
            local hyperlink = addon:ResolveRowHyperlink(self)
            if IsModifiedClick("DRESSUP") and hyperlink then
                pcall(DressUpItemLink, hyperlink)
            elseif IsModifiedClick("CHATLINK") and hyperlink then
                pcall(ChatEdit_InsertLink, hyperlink)
            end
        end
    end)

    return row
end

--------------------------------------------------------------
-- Shared: Populate an item row with data
--------------------------------------------------------------
local function ShortNumber(value)
    if type(value) ~= "number" then return "" end
    if type(BreakUpLargeNumbers) == "function" then
        local ok, text = pcall(BreakUpLargeNumbers, value)
        if ok and type(text) == "string" then return text end
    end
    return tostring(value)
end

--------------------------------------------------------------
-- 名称解析（界面侧）：物品库冷启动时先显示占位并请求加载，
-- 数据到手后由 Data.lua 的 ITEM_DATA_LOAD_RESULT 回调刷新。
--------------------------------------------------------------
local function QueueItemNameLoad(itemID)
    if not itemID then return end
    if type(C_Item) == "table" and type(C_Item.RequestLoadItemDataByID) == "function" then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

-- 名称着色：直接用 RGB，和图标边框走同一套颜色，不会出现名字与边框不一致
local function ColorizeItemName(name, r, g, b)
    if type(r) ~= "number" then return name end
    return string.format("|cff%02x%02x%02x%s|r",
        math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), name)
end

--------------------------------------------------------------
-- 品质颜色 / 图标绘制
--------------------------------------------------------------
local QUALITY_RGB_FALLBACK = {
    [0] = { 0.62, 0.62, 0.62 },   -- 粗糙
    [1] = { 1.00, 1.00, 1.00 },   -- 普通
    [2] = { 0.12, 1.00, 0.00 },   -- 优秀（绿）
    [3] = { 0.00, 0.44, 0.87 },   -- 精良（蓝）
    [4] = { 0.64, 0.21, 0.93 },   -- 史诗（紫）
    [5] = { 1.00, 0.50, 0.00 },   -- 传说（橙）
    [6] = { 0.90, 0.80, 0.50 },   -- 神器
    [7] = { 0.00, 0.80, 1.00 },   -- 传家宝
}

-- 大秘境掉落全部是史诗品质。物品库给的品质有时是"基础品质"
-- （普通/精良），照着它画边框就会变成蓝边，所以列表统一按史诗绘制。
local DISPLAY_QUALITY = 4
local EPIC_RGB = { 0.639, 0.207, 0.933 }   -- #a335ee

local function GetQualityRGB(quality)
    if quality == DISPLAY_QUALITY then
        return EPIC_RGB[1], EPIC_RGB[2], EPIC_RGB[3]
    end
    if type(quality) == "number" and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] then
        local c = ITEM_QUALITY_COLORS[quality].color
        if c then return c.r, c.g, c.b end
    end
    local fb = QUALITY_RGB_FALLBACK[quality or DISPLAY_QUALITY] or QUALITY_RGB_FALLBACK[DISPLAY_QUALITY]
    return fb[1], fb[2], fb[3]
end

-- 图标既可能是纹理路径（"Interface\\Icons\\..."）、文件 ID（数字），
-- 也可能是 atlas 名称，三种都要能画出来。
-- 取不到时清空纹理（只留深色底），不再画蓝色问号占位图 ——
-- 那张 INV_Misc_QuestionMark 蓝底问号极容易被误认成"蓝色装备图标"。
local function AtlasExists(name)
    local ok, info
    if type(C_Texture) == "table" and type(C_Texture.GetAtlasInfo) == "function" then
        ok, info = pcall(C_Texture.GetAtlasInfo, name)
    elseif type(GetAtlasInfo) == "function" then
        ok, info = pcall(GetAtlasInfo, name)
    end
    return ok and info ~= nil
end

local function ApplyRowIcon(row, icon)
    if icon == nil or icon == "" then
        row.icon:SetTexture(nil)
        return
    end
    if type(icon) == "string" and not icon:find("\\", 1, true) and not icon:find("/", 1, true) then
        if AtlasExists(icon) then
            local ok = pcall(row.icon.SetAtlas, row.icon, icon)
            if ok then return end
        end
    end
    row.icon:SetTexture(icon)
end

local function ApplyQualityBorder(row, quality)
    local r, g, b = GetQualityRGB(quality)
    for _, edge in ipairs(row.borderEdges or {}) do
        edge:SetColorTexture(r, g, b, 1)
    end
end

-- 显示品质固定为史诗（本列表不收录非史诗掉落）
local function ResolveEntryQuality(entry)
    if type(entry.quality) ~= "number" and addon.GetItemQuality then
        entry.quality = addon.GetItemQuality(entry.itemID)   -- 仅用于 /dl debug 排查
    end
    return DISPLAY_QUALITY
end

local function GetDisplayName(entry)
    local name = addon.ResolveItemName and addon.ResolveItemName(entry.itemID)
    if not name then
        local stored = entry.name
        if type(stored) == "string" and stored ~= "" and not stored:match("^%d+$")
            and not addon.IsSecret(stored) then
            name = stored
        end
    end

    if not name then
        QueueItemNameLoad(entry.itemID)
        if entry.nameUnknown then
            return "|cff9d9d9d" .. L["ITEM_NAME_UNKNOWN"] .. "|r"
        end
        return "|cff9d9d9d" .. L["ITEM_NAME_LOADING"] .. "|r"
    end

    local r, g, b = GetQualityRGB(ResolveEntryQuality(entry))
    return ColorizeItemName(name, r, g, b)
end

function addon:SetItemRowData(row, entry)
    row.itemID = entry.itemID
    row.itemLink = entry.link
    row.itemName = entry.name
    row.itemIlvl = entry.ilvl
    row.slotKey = entry.slotKey
    row.dungeonName = entry.dungeonName
    row.bossName = entry.bossName
    row.journalID = entry.journalID
    row.encounterID = entry.encounterID
    row.isTierPiece = entry.isTierPiece and true or nil

    -- Icon + quality border（史诗=紫色边框）
    local quality = ResolveEntryQuality(entry)

    local icon = entry.icon
    if not icon and addon.GetItemIconID then
        icon = addon.GetItemIconID(entry.itemID)
        entry.icon = icon
    end
    ApplyRowIcon(row, icon)
    ApplyQualityBorder(row, quality)
    row.itemIcon = icon
    row.quality = quality

    -- 套装部件：本身不掉落、要用兑换物换，在第二行最右侧标一个黄色标签。
    --   （以前是插分割线，后来改成跟在名字后面，但名字区放不下、会被截断。）
    row.nameText:SetText(GetDisplayName(entry))

    -- 副标题只保留"地下城 · 首领"，不再显示装等/神话档位
    local subParts = {}
    if entry.dungeonName and entry.dungeonName ~= "" then
        subParts[#subParts + 1] = entry.dungeonName
    end
    if entry.bossName and entry.bossName ~= "" then
        subParts[#subParts + 1] = entry.bossName
    end
    -- 套装兑换物：没有属性/装等，标一下免得被当成"数据没读到"
    if entry.isToken then
        local tag = L["TAG_TIER_TOKEN"] or "套装兑换物"
        if entry.slotKey and entry.slotKey ~= "" then
            local locKey = addon.SLOT_LOCALE_KEY and addon.SLOT_LOCALE_KEY[entry.slotKey]
            local slotName = locKey and L[locKey] or nil
            if slotName then tag = tag .. string.format(L["PAREN_FMT"], slotName) end
        end
        subParts[#subParts + 1] = "|cffa335ee" .. tag .. "|r"
    end
    row.subText:SetText(table.concat(subParts, "  |  "))

    -- 第二行排版：套装部件时给右侧标签让出位置，否则副标题用满整行
    row.subText:ClearAllPoints()
    row.subText:SetPoint("TOPLEFT", row.nameText, "BOTTOMLEFT", 0, -2)
    if entry.isTierPiece then
        row.tierTag:Show()
        row.subText:SetPoint("RIGHT", row.tierTag, "LEFT", -6, 0)
    else
        row.tierTag:Hide()
        row.subText:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    end

    -- Build stats string: sorted by value descending, no numbers
    local statList = {}
    local statColors = {
        CRIT = "|cffFF4444",
        HASTE = "|cffFFFF00",
        MASTERY = "|cff44FF44",
        VERS = "|cff8888FF",
    }
    local statNames = {
        CRIT = L["STAT_CRIT"],
        HASTE = L["STAT_HASTE"],
        MASTERY = L["STAT_MASTERY"],
        VERS = L["STAT_VERSATILITY"],
    }
    for fk, val in pairs(entry.stats) do
        statList[#statList + 1] = { key = fk, val = val }
    end
    table.sort(statList, function(a, b) return a.val > b.val end)

    local statParts = {}
    for _, s in ipairs(statList) do
        local color = statColors[s.key] or "|cffFFFFFF"
        local name = statNames[s.key] or s.key
        statParts[#statParts + 1] = color .. name .. "|r " .. ShortNumber(s.val)
    end
    row.statsText:SetText(table.concat(statParts, "  "))

    -- Watch indicator
    if addon:IsItemWatched(entry.itemID) then
        row.watchBar:Show()
    else
        row.watchBar:Hide()
    end

    -- ROLL 币角标：本角色已经用 ROLL 币拿到过这件装备
    if row.diceBadge then
        if addon.HasRolledItem and addon:HasRolledItem(entry.itemID) then
            row.diceBadge:Show()
        else
            row.diceBadge:Hide()
        end
    end

    -- 已拥有标记：身上 / 背包 / 银行里已经有这件装备（可在设置里关掉）
    if row.ownedMark then
        local showOwned = not addon.db or addon.db.showOwned ~= false
        if showOwned and addon.IsItemOwned and addon:IsItemOwned(entry.itemID) then
            row.ownedMark:Show()
        else
            row.ownedMark:Hide()
        end
        -- 不再压暗图标：对勾自己可见就够了，装备图标保持原样。
        row.icon:SetAlpha(1)
    end

    row:Show()
end

--------------------------------------------------------------
-- Shared: Populate scroll list with entries
--------------------------------------------------------------
-- 分组标题：一次看多个首领（整个团本 / 全部团本）时，用它在每个首领的
--   掉落前面立一个标题。没有它的话，上一个首领的"套装部件"下面紧跟着
--   下一个首领的普通掉落，看上去就像套装区里混进了普通装备。
--   （套装部件不再插分割线，靠名字后面的黄色"（套装部件 · 需兑换）"区分。）
--   entries 里形如 { __header = true, label = "首领名", hint = "副本名" }。
local HEADER_HEIGHT = 32

local function GetHeaderRow(scrollFrame, index)
    scrollFrame.headers = scrollFrame.headers or {}
    local h = scrollFrame.headers[index]
    if h then return h end

    h = CreateFrame("Frame", nil, scrollFrame.scrollChild)
    h:SetHeight(HEADER_HEIGHT)

    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h.text:SetPoint("LEFT", h, "LEFT", 2, 1)
    h.text:SetJustifyH("LEFT")
    h.text:SetTextColor(1, 0.82, 0.4)

    h.hint = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.hint:SetPoint("RIGHT", h, "RIGHT", -4, 1)
    h.hint:SetJustifyH("RIGHT")
    h.hint:SetTextColor(0.55, 0.57, 0.62)

    h.line = h:CreateTexture(nil, "ARTWORK")
    h.line:SetHeight(1)
    h.line:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 0, 1)
    h.line:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", 0, 1)
    h.line:SetColorTexture(1, 1, 1, 0.10)

    scrollFrame.headers[index] = h
    return h
end

function addon:PopulateScrollList(scrollFrame, entries)
    local scrollChild = scrollFrame.scrollChild
    -- Hide all old rows
    for _, row in ipairs(scrollFrame.rows) do
        row:Hide()
    end
    for _, h in ipairs(scrollFrame.headers or {}) do
        h:Hide()
    end

    if not entries or #entries == 0 then
        if not scrollFrame.emptyText then
            scrollFrame.emptyText = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontDisableLarge")
            scrollFrame.emptyText:SetPoint("CENTER", scrollChild, "CENTER", 0, 0)
        end
        scrollFrame.emptyText:SetText(L["NO_RESULTS"])
        scrollFrame.emptyText:Show()
        scrollChild:SetHeight(200)
        return
    end

    if scrollFrame.emptyText then
        scrollFrame.emptyText:Hide()
    end

    local width = scrollFrame:GetWidth()
    if not width or width <= 1 then width = FRAME_WIDTH - 60 end
    scrollChild:SetWidth(width)

    -- 逐条累加高度：标题行比装备行矮，不能再用 (i-1) * 行高。
    local y = 0
    local rowIndex, headIndex = 0, 0
    for _, entry in ipairs(entries) do
        if entry.__header then
            headIndex = headIndex + 1
            local h = GetHeaderRow(scrollFrame, headIndex)
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, y)
            h:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
            h.text:SetText(entry.label or "")
            h.hint:SetText(entry.hint or "")
            h:Show()
            y = y - HEADER_HEIGHT
        else
            rowIndex = rowIndex + 1
            if not scrollFrame.rows[rowIndex] then
                scrollFrame.rows[rowIndex] = self:CreateItemRow(scrollChild, rowIndex)
            end
            local row = scrollFrame.rows[rowIndex]
            row:ClearAllPoints()
            row:SetHeight(ITEM_ROW_HEIGHT)
            row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, y)
            row:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
            self:SetItemRowData(row, entry)
            y = y - ITEM_ROW_HEIGHT
        end
    end

    scrollChild:SetHeight(math.max(ITEM_ROW_HEIGHT, -y + 10))
end

--------------------------------------------------------------
-- Main frame init and toggle
--------------------------------------------------------------
function addon:InitUI()
    mainFrame = CreateMainFrame()
    addon.mainFrame = mainFrame

    -- 五个页签：属性 / 地下城 / 团队副本 / 关注列表 / 设置
    CreateTab(mainFrame, self.TAB_STATS,     L["TAB_STATS"])
    CreateTab(mainFrame, self.TAB_DUNGEON,   L["TAB_DUNGEON"])
    CreateTab(mainFrame, self.TAB_RAID,      L["TAB_RAID"])
    CreateTab(mainFrame, self.TAB_WATCHLIST, L["TAB_WATCHLIST"])
    CreateTab(mainFrame, self.TAB_SETTINGS,  L["TAB_SETTINGS"])

    -- Create tab content frames
    local statsFrame = CreateTabContentFrame(mainFrame, self.TAB_STATS)
    local dungeonFrame = CreateTabContentFrame(mainFrame, self.TAB_DUNGEON)
    local raidFrame = CreateTabContentFrame(mainFrame, self.TAB_RAID)
    local watchFrame = CreateTabContentFrame(mainFrame, self.TAB_WATCHLIST)
    local settingsFrame = CreateTabContentFrame(mainFrame, self.TAB_SETTINGS)

    -- Let modules build their UI
    self:BuildStatsTab(statsFrame)
    self:BuildDungeonTab(dungeonFrame)
    self:BuildRaidTab(raidFrame)
    self:BuildWatchlistTab(watchFrame)
    self:BuildSettingsTab(settingsFrame)

    -- Default tab
    self:SelectTab(self.TAB_STATS)

    -- ESC to close（重建界面时只登记一次）
    local registered = false
    for _, name in ipairs(UISpecialFrames) do
        if name == "DoctorLootMainFrame" then registered = true; break end
    end
    if not registered then tinsert(UISpecialFrames, "DoctorLootMainFrame") end

    -- Class/Spec dropdown in the header (right side)
    CreateClassSpecDropdown(mainFrame.navArea)

    -- 关闭窗口时顺手收尾：退出快捷键捕获、收起职业下拉
    mainFrame:HookScript("OnHide", function()
        if addon.CancelHotkeyCapture then addon:CancelHotkeyCapture() end
        local menu = _G["DoctorLootClassSpecMenu"]
        if menu then menu:Hide() end
        local sub = _G["DoctorLootSpecSubMenu"]
        if sub then sub:Hide() end
    end)
end

--------------------------------------------------------------
-- 切换界面语言 → 重建整个主界面
--
--   所有文案都是建界面时写进 FontString 的，与其逐个追踪、不如整体重建：
--   · 旧框架停到一个隐藏的宿主框架上（客户端不能真正销毁框架），
--     名字也交还给 Lua，避免和新一代重名；
--   · 各页签的浏览状态（当前副本 / 部位筛选…）都在模块局部变量里，
--     重建后 Refresh 会用它们还原，用户视角只是"文字变了"。
--------------------------------------------------------------
local parkHost

local function ParkFrame(f)
    if not parkHost then
        parkHost = CreateFrame("Frame")
        parkHost:Hide()
    end
    f:Hide()
    f:EnableMouse(false)
    f:SetParent(parkHost)
end

function addon:RebuildUIForLanguage()
    local activeTab = (mainFrame and mainFrame.activeTab) or self.TAB_SETTINGS
    -- 原来关着就保持关着（例如从聊天框敲 /dl en），不要突然弹窗
    local wasShown = mainFrame and mainFrame:IsShown() or false

    if mainFrame then
        ParkFrame(mainFrame)
        mainFrame = nil
        addon.mainFrame = nil
    end

    -- 上一代的下拉菜单还占着全局名，先交还
    for _, name in ipairs({ "DoctorLootClassSpecMenu", "DoctorLootSpecSubMenu" }) do
        local f = _G[name]
        if f and f ~= parkHost then
            if f.SetParent then f:SetParent(parkHost) end
            f:Hide()
            _G[name] = nil
        end
    end

    self:InitUI()

    if mainFrame then
        if wasShown then mainFrame:Show() end
        self:SelectTab(activeTab)
    end

    -- 角色面板页签是"建一次就固定"的，单独补一遍文案
    if addon.characterFrameTabButton then
        pcall(function()
            addon.characterFrameTabButton:SetText(addon.L["CHAR_FRAME_TAB"])
        end)
    end
end

function addon:ToggleMainFrame(tabIndex)
    if not mainFrame then return end
    if mainFrame:IsShown() then
        if tabIndex and mainFrame.activeTab ~= tabIndex then
            self:SelectTab(tabIndex)
        else
            mainFrame:Hide()
        end
    else
        mainFrame:Show()
        if tabIndex then
            self:SelectTab(tabIndex)
        end

        -- The Encounter Journal data is not always ready at login; retry once
        -- when the player actually opens the window.
        if not self:IsDataReady() or not self:HasJournalData() then
            local now = GetTime()
            if not self.lastLazyScan or (now - self.lastLazyScan) > 20 then
                self.lastLazyScan = now
                self:InitData(self.currentClassID, self.currentSpecID)
            end
        end
    end
end

--------------------------------------------------------------
-- Data ready callback → refresh current tab
--------------------------------------------------------------
function addon:OnDataReady()
    if mainFrame and mainFrame:IsShown() and mainFrame.activeTab then
        self:SelectTab(mainFrame.activeTab)
    end
end
--------------------------------------------------------------
-- 切换职业 / 专精
--   之前这里会重扫副本手册（几秒卡顿，还会把冒险指南带跑）。
--   现在装备池里是全职业的完整数据，筛选只在内存里做 —— 瞬间完成。
--
--   注意：这里必须重算 statsPool（属性页签的数据源）和
--   raidByInstance / raidByBoss（团队副本页签的两级目录），
--   所以统一走 ApplyClassFilter，再刷三个页签。
--------------------------------------------------------------
function addon:ReloadDataForFilter(classID, specID)
    self.currentClassID = classID
    self.currentSpecID  = specID or 0

    -- 记住选择：重登后仍然停留在上次浏览的职业/专精
    if self.db then
        self.db.filterClassID = classID
        self.db.filterSpecID  = self.currentSpecID
    end

    if self:IsPoolLoaded() or (type(self.scanLoot) == "table" and #self.scanLoot > 0) then
        -- 切换专精前先补算一次主属性：护甲/武器"读不到主属性"的可疑条目
        -- 会被排除在筛选之外（放行），算一次能显著提高专精差异的准确度。
        if self.RecomputeSpecCompatibility then
            pcall(function() self:RecomputeSpecCompatibility() end)
        end
        self:ApplyClassFilter()
    else
        -- 池子还没建好（第一次登录 / 刚更新过游戏）
        self:InitData(classID, specID)
    end

    -- 三个页签（属性 / 地下城 / 团队副本）一起跟着变
    self:RefreshAllTabs()

    -- 选了具体专精时给一句反馈：便于确认筛选真的生效
    if specID and specID ~= 0 then
        local total = #(self.allLoot or {}) + #(self.allRaid or {})
        local marked, _, _, valid = 0, 0, 0, false
        if self.SpecLootStats then marked, _, _, valid = self:SpecLootStats() end

        if valid and marked > 0 then
            print(addon.PREFIX .. string.format(
                L["FILTER_SPEC_APPLIED"], total, self.specFilterCount or 0))
        else
            -- 专精标记还没导入：先给个说明，别让人以为筛选又坏了
            print(addon.PREFIX .. L["FILTER_SPEC_NOMARK"])
            if self.StartSpecLootScan and not self.specScanRunning then
                C_Timer.After(0.5, function() addon:StartSpecLootScan() end)
            end
        end
    end
end

--------------------------------------------------------------
-- 重刷所有页签（换职业、换数据池之后调用）
--------------------------------------------------------------
function addon:RefreshAllTabs()
    if not mainFrame then return end
    if mainFrame:IsShown() and mainFrame.activeTab then
        self:SelectTab(mainFrame.activeTab)
    end
    -- 未显示的页签会在下次显示时自己刷新，这里只补一下侧栏
    if addon.RefreshWatchlistTab then pcall(function() self:RefreshWatchlistTab() end) end
end