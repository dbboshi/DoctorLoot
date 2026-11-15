--------------------------------------------------------------
-- DoctorLoot  MinimapButton.lua  –  小地图按钮
--
--   1) 优先注册到 LibDBIcon-1.0（大部分 UI/小地图插件自带）。
--      HidingBar 等"按钮收纳"插件会自动把 LibDBIcon 按钮收进按钮堆。
--   2) 没有该库时自建一个标准小地图按钮（挂在 Minimap 上、可拖动），
--      收纳插件扫描小地图子按钮时同样能收到。
--   3) 同时通过 TOC 的 AddonCompartmentFunc 注册进暴雪自带的"插件收纳"面板。
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local ICON = addon.LOGO_TEXTURE
local BUTTON_NAME = "DoctorLoot"

--------------------------------------------------------------
-- 暴雪自带"插件收纳"面板的回调（TOC 中声明，必须是全局函数）
--------------------------------------------------------------
function DoctorLoot_OnCompartmentClick(addonName, mouseButton)
    if mouseButton == "RightButton" then
        addon:ToggleMainFrame(addon.TAB_WATCHLIST)
    else
        addon:ToggleMainFrame()
    end
end

function DoctorLoot_OnCompartmentEnter(addonName, menuButtonFrame)
    local anchor = menuButtonFrame or UIParent
    GameTooltip:SetOwner(anchor, "ANCHOR_LEFT")
    GameTooltip:SetText(L["ADDON_NAME"], 1, 1, 1)
    GameTooltip:AddLine(L["MINIMAP_TOOLTIP"], 0.8, 0.8, 0.8)
    GameTooltip:Show()
end

function DoctorLoot_OnCompartmentLeave()
    GameTooltip:Hide()
end

--------------------------------------------------------------
-- 工具提示
--------------------------------------------------------------
local function AttachTooltip(frame, anchor)
    local function ShowTip()
        GameTooltip:SetOwner(anchor or frame, "ANCHOR_LEFT")
        GameTooltip:SetText(L["ADDON_NAME"], 1, 1, 1)
        GameTooltip:AddLine(L["MINIMAP_TOOLTIP"], 0.85, 0.85, 0.85)
        GameTooltip:AddLine(L["MINIMAP_HIDE_HINT"], 0.5, 0.5, 0.5)
        GameTooltip:Show()
    end
    frame:SetScript("OnEnter", ShowTip)
    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

--------------------------------------------------------------
-- 自建小地图按钮（LibDBIcon 缺失时）
--------------------------------------------------------------
local function CreateFallbackButton()
    local btn = CreateFrame("Button", "DoctorLootMinimapButton", Minimap)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")

    btn.icon = btn:CreateTexture(nil, "BACKGROUND")
    btn.icon:SetSize(20, 20)
    btn.icon:SetPoint("CENTER", 0, 0)
    btn.icon:SetTexture(ICON)
    btn.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)

    btn.border = btn:CreateTexture(nil, "OVERLAY")
    btn.border:SetSize(54, 54)
    btn.border:SetPoint("TOPLEFT", btn, "TOPLEFT", -11, 11)
    btn.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    btn.highlight = btn:CreateTexture(nil, "HIGHLIGHT")
    btn.highlight:SetAllPoints(btn.icon)
    btn.highlight:SetColorTexture(1, 1, 1, 0.25)

    local function UpdatePosition()
        local pos = (addon.db and addon.db.minimap and addon.db.minimap.minimapPos) or 220
        local angle = math.rad(pos % 360)
        local radius = 80
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
    end
    btn.UpdatePosition = UpdatePosition

    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local px, py = GetCursorPosition()
            px, py = px / scale, py / scale
            local angle = math.deg(math.atan2(py - my, px - mx))
            if addon.db and addon.db.minimap then
                addon.db.minimap.minimapPos = angle
            end
            UpdatePosition()
        end)
    end)
    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    btn:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            addon:ToggleMainFrame(addon.TAB_WATCHLIST)
        else
            addon:ToggleMainFrame()
        end
    end)

    AttachTooltip(btn, btn)

    UpdatePosition()
    return btn
end

--------------------------------------------------------------
-- 初始化
--------------------------------------------------------------
function addon:InitMinimapButton()
    if self.minimapInit then return end
    self.minimapInit = true

    if not (self.db and self.db.minimap) then
        self.db = self.db or {}
        self.db.minimap = { hide = false }
    end

    local ldbLib   = LibStub and LibStub("LibDataBroker-1.1", true)
    local iconLib  = LibStub and LibStub("LibDBIcon-1.0", true)

    if ldbLib and iconLib then
        local dataObject = ldbLib:NewDataObject(BUTTON_NAME, {
            type = "launcher",
            icon = ICON,
            OnClick = function(_, button)
                if button == "RightButton" then
                    addon:ToggleMainFrame(addon.TAB_WATCHLIST)
                else
                    addon:ToggleMainFrame()
                end
            end,
            OnTooltipShow = function(tt)
                tt:AddLine(L["ADDON_NAME"], 1, 1, 1)
                tt:AddLine(L["MINIMAP_TOOLTIP"], 0.85, 0.85, 0.85)
                tt:AddLine(L["MINIMAP_HIDE_HINT"], 0.5, 0.5, 0.5)
            end,
        })
        pcall(iconLib.Register, iconLib, BUTTON_NAME, dataObject, self.db.minimap)
        self.ldbIcon = iconLib
        self.minimapButton = nil
        return
    end

    local btn = CreateFallbackButton()
    self.minimapButton = btn
    if self.db.minimap.hide then btn:Hide() end
end

--------------------------------------------------------------
-- 显示/隐藏（/dl icon）
--------------------------------------------------------------
function addon:ToggleMinimapButton()
    local db = self.db and self.db.minimap
    if not db then return end
    db.hide = not db.hide

    if self.ldbIcon then
        if db.hide then
            pcall(self.ldbIcon.Hide, self.ldbIcon, BUTTON_NAME)
        else
            pcall(self.ldbIcon.Show, self.ldbIcon, BUTTON_NAME)
        end
    elseif self.minimapButton then
        if db.hide then self.minimapButton:Hide() else self.minimapButton:Show() end
    end

    print("|cff00ccff[大饼博士]|r " .. (db.hide and L["MINIMAP_HIDDEN"] or L["MINIMAP_SHOWN"]))
end
