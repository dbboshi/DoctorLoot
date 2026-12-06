--------------------------------------------------------------
-- DoctorLoot  Settings.lua  –  设置页
--   1. 呼出 / 关闭插件的快捷键（单键或组合键，覆盖绑定，登录后自动恢复）
--   2. 重新读取并构建本角色的全部记录
--   3. ROLL 币记录管理
--   4. 关于 / 致谢
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local settingsFrame
local keyButton        -- 隐藏的按键接收按钮
local capturing = false
local captureFrame
local captureToken = 0  -- 捕获会话号，防止过期的延时回调改提示文字

-- 说明文字统一行宽：主界面宽 940，内容区左右各留 10，文字起始 x=18、
-- 右侧分隔线收到 -24，可用宽度约 878。取 820 让每段说明的换行列一致，
-- 又不顶到右边的按钮/装饰线（中英文都够用）。
local SETTINGS_TEXT_WIDTH = 820

local function SetSettingsTextWidth(fontString)
    fontString:SetWidth(SETTINGS_TEXT_WIDTH)
    if fontString.SetWordWrap then fontString:SetWordWrap(true) end
end

--------------------------------------------------------------
-- 快捷键：应用 / 保存
--------------------------------------------------------------
local BINDING_NAME = "DoctorLootToggleButton"

local function EnsureKeyButton()
    if keyButton then return keyButton end
    keyButton = CreateFrame("Button", BINDING_NAME, UIParent)
    keyButton:Hide()
    keyButton:RegisterForClicks("AnyDown")
    keyButton:SetScript("OnClick", function()
        addon:ToggleMainFrame()
    end)
    return keyButton
end

function addon:ApplyHotkey()
    local btn = EnsureKeyButton()
    if ClearOverrideBindings then
        ClearOverrideBindings(btn)
    elseif SetOverrideBinding then
        SetOverrideBinding(btn, true, nil)
    end

    local key = self.db and self.db.hotkey
    if key and key ~= "" then
        if SetOverrideBindingClick then
            SetOverrideBindingClick(btn, true, key, BINDING_NAME)
        elseif SetBindingClick then
            SetBindingClick(key, BINDING_NAME)
            if SaveBindings then
                SaveBindings(GetCurrentBindingSet and GetCurrentBindingSet() or 1)
            end
        end
    end
end

local function FormatKeyLabel(key)
    if not key or key == "" then return L["SETTINGS_HOTKEY_NONE"] end
    return (key:gsub("%-", " + "))
end

--------------------------------------------------------------
-- 快捷键捕获
--------------------------------------------------------------
-- 单键或组合键都接受：
--   D / F5 / 1 / 小键盘键 …… 直接可用
--   CTRL-SHIFT-D / ALT-F1 …… 也支持
-- 只按修饰键不算（等真正的主键）
local function BuildKeyString(key)
    if not key or key == "" then return nil end

    if key == "LCTRL" or key == "RCTRL" or key == "LALT" or key == "RALT"
        or key == "LSHIFT" or key == "RSHIFT" or key == "UNKNOWN" then
        return nil
    end

    local mods = {}
    if IsControlKeyDown() then mods[#mods + 1] = "CTRL" end
    if IsAltKeyDown() then mods[#mods + 1] = "ALT" end
    if IsShiftKeyDown() then mods[#mods + 1] = "SHIFT" end

    if #mods == 0 then
        return key
    end
    return table.concat(mods, "-") .. "-" .. key
end

local function StopCapture()
    capturing = false
    captureToken = captureToken + 1
    if captureFrame then captureFrame:Hide() end
    if settingsFrame and settingsFrame.RefreshHotkey then settingsFrame.RefreshHotkey() end
end

-- 主界面关闭时由 UI.lua 调用
function addon:CancelHotkeyCapture()
    if capturing then
        StopCapture()
    elseif captureFrame and captureFrame:IsShown() then
        captureFrame:Hide()
    end
end

local function EnsureCaptureFrame()
    if captureFrame then return captureFrame end

    captureFrame = CreateFrame("Frame", "DoctorLootKeyCapture", UIParent)
    captureFrame:SetAllPoints(UIParent)
    captureFrame:EnableKeyboard(true)
    captureFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    captureFrame:Hide()

    captureFrame.hint = captureFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    captureFrame.hint:SetPoint("CENTER", 0, 60)
    captureFrame.hint:SetText(L["SETTINGS_HOTKEY_PRESS"])
    captureFrame.hint:SetTextColor(1, 0.82, 0)

    -- 半透明遮罩，明确"现在在等按键"
    captureFrame.shade = captureFrame:CreateTexture(nil, "BACKGROUND")
    captureFrame.shade:SetAllPoints()
    captureFrame.shade:SetColorTexture(0, 0, 0, 0.45)

    captureFrame:SetScript("OnKeyDown", function(self, key)
        if not capturing then return end

        if key == "ESCAPE" then
            StopCapture()
            return
        end

        local str = BuildKeyString(key)
        if not str then return end

        addon.db.hotkey = str
        addon:ApplyHotkey()
        StopCapture()
        print(addon.PREFIX .. string.format(L["SETTINGS_HOTKEY_SAVED"], FormatKeyLabel(str)))
    end)

    return captureFrame
end

local function StartCapture()
    local cf = EnsureCaptureFrame()
    capturing = true
    captureToken = captureToken + 1
    cf.hint:SetText(L["SETTINGS_HOTKEY_PRESS"])
    cf:Show()
    pcall(cf.SetPropagateKeyboardInput, cf, false)
end

--------------------------------------------------------------
-- 重建 / 刷新装备数据
--   装备数据在一个游戏版本内是静态的：抓一次存进存档，之后每次登录直接用。
--   这里做的是"强制重新抓一遍"，用于手动同步新版本的数据。
--------------------------------------------------------------
function addon:RebuildAllRecords()
    if not self.db then return end

    -- ROLL 币记录是真实历史，任何重建都保留
    self.raidDataBuilt = false
    self.raidLoadedFromPool = false

    if self.RebuildPool then
        self:RebuildPool("settings")
    else
        self.db.lootCache = {}
        self.db.raidCache = {}
        self:InitData(self.currentClassID, self.currentSpecID)
        if self.EnsureRaidData then self:EnsureRaidData(true) end
    end

    if self.RefreshRollBadges then self:RefreshRollBadges() end

    -- 专精标记也强制重扫一次：用户点"刷新"通常就是因为数据看着不对，
    --   而专精标记正是"换专精列表不变"的唯一数据来源。
    --   延后几秒，让装备池的全量扫描先启动（两者会互相排队）。
    if self.StartSpecLootScan then
        C_Timer.After(3, function()
            if addon.StartSpecLootScan then addon:StartSpecLootScan(true) end
        end)
    end

    local tries = 0
    local function Report()
        tries = tries + 1
        local dungeonCount = #(addon.allLoot or {})
        local raidCount = #(addon.raidLoot or {})
        local rollCount = addon.CountRollRecords and addon:CountRollRecords() or 0

        if (dungeonCount == 0 or raidCount == 0) and tries < 30 then
            C_Timer.After(0.5, Report)
            return
        end

        print(addon.PREFIX ..
            string.format(L["RESCAN_DONE"], dungeonCount, raidCount) ..
            (rollCount > 0 and (L["CLAUSE_SEP"] .. string.format(L["ROLL_RECORD_COUNT"], rollCount)) or ""))

        if addon.RefreshSettingsTab then addon:RefreshSettingsTab() end
    end
    C_Timer.After(1, Report)
end

--------------------------------------------------------------
-- 建界面
--------------------------------------------------------------
function addon:BuildSettingsTab(parent)
    settingsFrame = parent

    local title = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", parent, "TOPLEFT", 18, -16)
    title:SetText(L["TAB_SETTINGS"])
    title:SetTextColor(addon.UI_COLORS.textGold[1], addon.UI_COLORS.textGold[2], addon.UI_COLORS.textGold[3])

    local titleLine = parent:CreateTexture(nil, "ARTWORK")
    titleLine:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    titleLine:SetPoint("RIGHT", parent, "RIGHT", -24, 0)
    titleLine:SetHeight(1)
    titleLine:SetColorTexture(1, 1, 1, 0.08)

    ------------------------------------------------------------
    -- ① 快捷键
    ------------------------------------------------------------
    local hotkeyHeader = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hotkeyHeader:SetPoint("TOPLEFT", titleLine, "BOTTOMLEFT", 0, -16)
    hotkeyHeader:SetText(L["SETTINGS_HOTKEY"])

    local hotkeyDesc = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hotkeyDesc:SetPoint("TOPLEFT", hotkeyHeader, "BOTTOMLEFT", 0, -6)
    SetSettingsTextWidth(hotkeyDesc)
    hotkeyDesc:SetJustifyH("LEFT")
    hotkeyDesc:SetText(L["SETTINGS_HOTKEY_DESC"])
    hotkeyDesc:SetTextColor(0.66, 0.66, 0.70)

    local valueBox = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    valueBox:SetSize(200, 26)
    valueBox:SetPoint("TOPLEFT", hotkeyDesc, "BOTTOMLEFT", 0, -12)
    valueBox:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    valueBox:SetBackdropColor(0.04, 0.045, 0.055, 0.95)
    valueBox:SetBackdropBorderColor(addon.UI_COLORS.gold[1], addon.UI_COLORS.gold[2], addon.UI_COLORS.gold[3], 0.35)

    valueBox.text = valueBox:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    valueBox.text:SetPoint("CENTER")
    settingsFrame.hotkeyValue = valueBox.text

    local setBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    setBtn:SetSize(150, 26)
    setBtn:SetPoint("LEFT", valueBox, "RIGHT", 10, 0)
    setBtn:SetText(L["SETTINGS_HOTKEY_BTN"])
    setBtn:SetScript("OnClick", function()
        StartCapture()
    end)

    local clearBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    clearBtn:SetSize(120, 26)
    clearBtn:SetPoint("LEFT", setBtn, "RIGHT", 10, 0)
    clearBtn:SetText(L["SETTINGS_HOTKEY_CLEAR"])
    clearBtn:SetScript("OnClick", function()
        if addon.db then addon.db.hotkey = nil end
        addon:ApplyHotkey()
        if settingsFrame.RefreshHotkey then settingsFrame.RefreshHotkey() end
        print(addon.PREFIX .. L["SETTINGS_HOTKEY_CLEARED"])
    end)

    settingsFrame.RefreshHotkey = function()
        if settingsFrame.hotkeyValue then
            settingsFrame.hotkeyValue:SetText(FormatKeyLabel(addon.db and addon.db.hotkey))
        end
    end
    settingsFrame.RefreshHotkey()

    ------------------------------------------------------------
    -- ② 重新构建记录
    ------------------------------------------------------------
    local divider = parent:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("TOPLEFT", valueBox, "BOTTOMLEFT", 0, -24)
    divider:SetPoint("RIGHT", parent, "RIGHT", -24, 0)
    divider:SetHeight(1)
    divider:SetColorTexture(1, 1, 1, 0.08)

    local rebuildHeader = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rebuildHeader:SetPoint("TOPLEFT", divider, "BOTTOMLEFT", 0, -16)
    rebuildHeader:SetText(L["SETTINGS_REBUILD"])

    local rebuildDesc = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    rebuildDesc:SetPoint("TOPLEFT", rebuildHeader, "BOTTOMLEFT", 0, -6)
    SetSettingsTextWidth(rebuildDesc)
    rebuildDesc:SetJustifyH("LEFT")
    rebuildDesc:SetText(L["SETTINGS_REBUILD_DESC"])
    rebuildDesc:SetTextColor(0.66, 0.66, 0.70)

    local rebuildBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    rebuildBtn:SetSize(150, 26)
    rebuildBtn:SetPoint("TOPLEFT", rebuildDesc, "BOTTOMLEFT", 0, -12)
    rebuildBtn:SetText(L["SETTINGS_REBUILD_BTN"])

    -- 当前数据版本（游戏小版本 + 抓取时间 + 件数）
    local statusText = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statusText:SetPoint("LEFT", rebuildBtn, "RIGHT", 12, 0)
    statusText:SetTextColor(0.6, 0.6, 0.62)
    settingsFrame.statusText = statusText

    local poolInfo = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    poolInfo:SetPoint("TOPLEFT", statusText, "BOTTOMLEFT", 0, -1)
    poolInfo:SetTextColor(0.56, 0.60, 0.66)
    settingsFrame.poolInfoText = poolInfo

    rebuildBtn:SetScript("OnClick", function()
        statusText:SetText("|cffffff00" .. L["SETTINGS_REBUILD_RUNNING"] .. "|r")
        addon:RebuildAllRecords()
    end)

    -- ROLL 币记录管理
    local clearRollBtn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    clearRollBtn:SetSize(150, 26)
    clearRollBtn:SetPoint("TOPLEFT", rebuildBtn, "BOTTOMLEFT", 0, -12)
    clearRollBtn:SetText(L["ROLL_CLEAR_BTN"])
    clearRollBtn:SetScript("OnClick", function()
        if addon.ClearRollHistory then addon:ClearRollHistory() end
    end)

    local rollHint = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    rollHint:SetPoint("LEFT", clearRollBtn, "RIGHT", 12, 0)
    rollHint:SetText(L["ROLL_CLEAR_DESC"])
    rollHint:SetTextColor(0.55, 0.55, 0.58)
    settingsFrame.rollHint = rollHint

    -- 已拥有标记开关（KeystoneLoot 风格的对勾）
    local ownedCB = CreateFrame("CheckButton", addon.UIName("DoctorLootShowOwnedCB"),
        parent, "UICheckButtonTemplate")
    ownedCB:SetSize(24, 24)
    ownedCB:SetPoint("TOPLEFT", clearRollBtn, "BOTTOMLEFT", 0, -6)
    local ownedLabel = _G[ownedCB:GetName() .. "Text"]
    if ownedLabel then
        ownedLabel:SetText(L["SETTINGS_SHOW_OWNED"])
        ownedLabel:SetTextColor(0.8, 0.8, 0.84)
    end
    if addon.db and addon.db.showOwned ~= false then
        ownedCB:SetChecked(true)
    end
    ownedCB:SetScript("OnClick", function(self)
        if addon.db then addon.db.showOwned = self:GetChecked() and true or false end
        if addon.RefreshRollBadges then addon:RefreshRollBadges() end
    end)

    ------------------------------------------------------------
    -- ③ 角色信息 / 关于
    ------------------------------------------------------------
    local info = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    info:SetPoint("TOPLEFT", ownedCB, "BOTTOMLEFT", 2, -8)
    info:SetTextColor(0.6, 0.6, 0.62)
    settingsFrame.infoText = info

    -- 底部致谢（贴底，不随上面内容移动）
    local creditsBox = CreateFrame("Frame", nil, parent)
    creditsBox:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 18, 16)
    creditsBox:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -18, 16)
    creditsBox:SetHeight(52)

    local creditsLine = creditsBox:CreateTexture(nil, "ARTWORK")
    creditsLine:SetPoint("TOPLEFT", 0, 0)
    creditsLine:SetPoint("TOPRIGHT", 0, 0)
    creditsLine:SetHeight(1)
    creditsLine:SetColorTexture(addon.UI_COLORS.gold[1], addon.UI_COLORS.gold[2], addon.UI_COLORS.gold[3], 0.22)

    local thanks = creditsBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    thanks:SetPoint("TOPLEFT", creditsLine, "BOTTOMLEFT", 0, -8)
    thanks:SetText(L["SETTINGS_CREDITS_THANKS"])
    thanks:SetTextColor(0.62, 0.62, 0.66)

    local author = creditsBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    author:SetPoint("TOPLEFT", thanks, "BOTTOMLEFT", 0, -4)
    author:SetText(string.format(L["SETTINGS_CREDITS_AUTHOR"], addon.version or "?"))
    author:SetTextColor(0.55, 0.62, 0.75)
end

function addon:RefreshSettingsTab()
    if not settingsFrame then return end
    if settingsFrame.RefreshHotkey then settingsFrame.RefreshHotkey() end

    if settingsFrame.infoText then
        local name = UnitName("player") or "?"
        local localizedClass = select(1, UnitClass("player")) or "?"
        settingsFrame.infoText:SetText(string.format(L["SETTINGS_INFO"], name, tostring(localizedClass)))
    end

    if settingsFrame.statusText and addon.CountRollRecords then
        settingsFrame.statusText:SetText(string.format(L["ROLL_RECORD_COUNT"], addon:CountRollRecords()))
    end

    if settingsFrame.poolInfoText then
        local summary = addon.PoolSummary and addon:PoolSummary() or "?"
        settingsFrame.poolInfoText:SetText(string.format(L["SETTINGS_DATA_VERSION"], summary))
    end
end

--------------------------------------------------------------
-- 初始化：登录后恢复快捷键
--------------------------------------------------------------
function addon:InitSettings()
    EnsureKeyButton()
    EnsureCaptureFrame()
    self:ApplyHotkey()
end
