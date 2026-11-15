--------------------------------------------------------------
-- DoctorLoot  LootMonitor.lua  –  Monitor loot events
--
-- 1. When the player loots a watched item → auto-remove from watchlist
-- 2. When a party member loots a watched item → auto-whisper them
--    politely to ask for a trade
--------------------------------------------------------------
local _, addon = ...
local L = addon.L

local monitorFrame = CreateFrame("Frame")

-- Anti-spam: per player+item cooldown
local lastWhisper = {}      -- { ["player|itemID"] = timestamp }
local PLAYER_COOLDOWN = 60  -- seconds

--------------------------------------------------------------
-- Extract itemID from an item link string
--------------------------------------------------------------
local function GetItemIDFromLink(link)
    if not link then return nil end
    local id = link:match("item:(%d+)")
    return id and tonumber(id) or nil
end

local function IsWatchedItem(itemID)
    return addon.db and addon.db.watchlist and itemID ~= nil and addon.db.watchlist[itemID] ~= nil
end

--------------------------------------------------------------
-- Item link extraction
--  12.x:  |cnIQ4:|Hitem:1234:...|h[Name]|h|r   (color-name escape)
--  older: |cffa335ee|Hitem:1234:...|h[Name]|h|r
--------------------------------------------------------------
local function ExtractItemLink(msg)
    if not msg then return nil end
    return msg:match("(|c%x%x%x%x%x%x%x%x|Hitem:.-|h%[.-%]|h|r)")
        or msg:match("(|cn.-:|Hitem:.-|h%[.-%]|h|r)")
        or msg:match("(|Hitem:.-|h%[.-%]|h)")
end

--------------------------------------------------------------
-- Format the whisper safely: a stray "%" in a user template used to
-- break the whole handler ("invalid option '%'").
--------------------------------------------------------------
local function ReplacePlaceholder(text, value)
    local out = {}
    local pos = 1
    while true do
        local s, e = text:find("%%s", pos, true)
        if not s then
            out[#out + 1] = text:sub(pos)
            break
        end
        out[#out + 1] = text:sub(pos, s - 1)
        out[#out + 1] = value
        pos = e + 1
    end
    return table.concat(out)
end

local function FormatWhisper(template, itemLink)
    if not template or template == "" then
        template = L["LOOT_WHISPER_MSG"]
    end
    local ok, text = pcall(string.format, template, itemLink)
    if ok and type(text) == "string" then
        return text
    end
    return ReplacePlaceholder(template, itemLink)
end

--------------------------------------------------------------
-- Handle: player received a watched item
--------------------------------------------------------------
local function OnPlayerLootedWatchedItem(itemID, itemLink)
    addon:RemoveFromWatchlist(itemID)
    local msg = string.format(L["ITEM_OBTAINED"], itemLink or itemID)
    print("|cff00ccff[大饼博士]|r " .. msg)
end

--------------------------------------------------------------
-- Handle: party member received a watched item
--------------------------------------------------------------
local function OnPartyMemberLootedWatchedItem(playerName, itemID, itemLink)
    if not playerName or playerName == "" then return end
    if addon.db and addon.db.autoWhisper == false then return end

    -- Only whisper in a 5-man party (not raid, not solo)
    if not IsInGroup() or IsInRaid() then return end

    -- Don't whisper ourselves
    local myName = UnitName("player")
    local shortName = playerName:match("^([^%-]+)")
    if shortName and myName and shortName == myName then return end

    local myRealm = GetRealmName and GetRealmName() or ""
    if myRealm and strfind(playerName, "-") and playerName == (myName .. "-" .. myRealm) then
        return
    end

    local now = GetTime()
    local cooldownKey = playerName .. "|" .. tostring(itemID)
    if lastWhisper[cooldownKey] and (now - lastWhisper[cooldownKey]) < PLAYER_COOLDOWN then
        return
    end
    lastWhisper[cooldownKey] = now

    local template = (addon.db and addon.db.whisperTemplate ~= "" and addon.db.whisperTemplate)
        or L["LOOT_WHISPER_MSG"]
    local whisperMsg = FormatWhisper(template, itemLink or ("item:" .. itemID))

    local ok = pcall(SendChatMessage, whisperMsg, "WHISPER", nil, playerName)
    if not ok then return end

    print("|cff00ccff[大饼博士]|r " .. string.format(L["WHISPER_SENT"], playerName))
end

--------------------------------------------------------------
-- CHAT_MSG_LOOT handler
--------------------------------------------------------------
local function OnChatMsgLoot(msg, sender)
    if not addon.db then return end

    local itemLink = ExtractItemLink(msg)
    if not itemLink then return end

    local itemID = GetItemIDFromLink(itemLink)
    if not itemID then return end

    local watched = IsWatchedItem(itemID)

    -- Who looted? Prefer the event's sender argument, fall back to the text.
    local looter
    if sender and sender ~= "" and not addon.IsSecret(sender) then
        looter = sender
    end

    local selfPattern = LOOT_ITEM_SELF:gsub("%%s", ".+")
    local isSelf = msg:match(selfPattern) ~= nil or (looter and looter == UnitName("player"))

    if not isSelf and not looter then
        local namePattern = LOOT_ITEM:gsub("%%s", "(.+)", 1):gsub("%%s", ".+")
        looter = msg:match(namePattern)
    end

    if addon.testMode then
        print(string.format("|cffFFFF00[Test]|r %s (ID:%d) | %s | Looter: %s",
            itemLink, itemID,
            watched and "|cff00ff00Watched|r" or "|cff888888Not watched|r",
            tostring(looter or "UNKNOWN")))
    end

    if isSelf then
        if watched then
            OnPlayerLootedWatchedItem(itemID, itemLink)
        end
    elseif looter and looter ~= "" then
        if watched or addon.testMode then
            OnPartyMemberLootedWatchedItem(looter, itemID, itemLink)
        end
    end
end

--------------------------------------------------------------
-- Init
--------------------------------------------------------------
function addon:InitLootMonitor()
    if self.lootMonitorReady then return end
    self.lootMonitorReady = true

    monitorFrame:RegisterEvent("CHAT_MSG_LOOT")
    monitorFrame:SetScript("OnEvent", function(_, event, ...)
        if event ~= "CHAT_MSG_LOOT" then return end
        local msg, sender = ...
        if msg and not addon.IsSecret(msg) then
            -- never let a parsing error break the chat frame / other addons
            pcall(OnChatMsgLoot, msg, sender)
        end
    end)
end
