--------------------------------------------------------------
-- DoctorLoot  Locale/init.lua  –  本地化引擎
--
--   设计要点：
--     ① 所有模块在文件开头写的是 `local L = addon.L`，抓住的是**同一个表**。
--        所以切换语言时**只改表里的内容**（wipe + 填充），不换表本身，
--        这样历史代码里的 L["XXX"] 一行都不用改，立刻生效。
--     ② 任何语言缺键都回退到 enUS（主表），保证界面上永远不会出现 nil。
--     ③ 界面语言（这里）和客户端语言是两件事：
--        物品名 / 副本名 / 首领名由客户端提供，只跟随游戏语言。
--------------------------------------------------------------
local _, addon = ...

addon.Locales = addon.Locales or {}
addon.L = addon.L or {}          -- 唯一的活动表（模块持有它的引用）
addon.lang = addon.lang or "enUS"

local DEFAULT_LOCALE = "enUS"
local ZH_CLIENTS = { zhCN = true, zhTW = true }

-- 客户端语言 → 我们支持的两种之一
function addon.GetClientLocale()
    local ok, loc = pcall(GetLocale)
    if not ok or type(loc) ~= "string" then return DEFAULT_LOCALE end
    if ZH_CLIENTS[loc] then return "zhCN" end
    return DEFAULT_LOCALE
end

function addon.IsLanguageAvailable(code)
    return type(addon.Locales[code]) == "table"
end

--------------------------------------------------------------
-- 把某个语言的文案装进 addon.L（原地替换内容）
--------------------------------------------------------------
function addon.ApplyLocale(code)
    if not addon.IsLanguageAvailable(code) then
        code = DEFAULT_LOCALE
    end
    local dict = addon.Locales[code]
    local fallback = addon.Locales[DEFAULT_LOCALE]

    local L = addon.L
    for k in pairs(L) do L[k] = nil end
    if fallback and fallback ~= dict then
        for k, v in pairs(fallback) do L[k] = v end
    end
    for k, v in pairs(dict) do L[k] = v end

    addon.lang = code

    -- 聊天框前缀：所有 print 都用它，跟随语言
    local tag = L["PREFIX"] or "DoctorLoot"
    addon.PREFIX      = "|cff00ccff[" .. tag .. "]|r "
    addon.PREFIX_WARN = "|cffFFFF00[" .. tag .. "]|r "

    -- 名字缓存是按语言缓存的，换语言就作废
    addon.nameCache = {}
    return code
end

-- 首次加载：跟随客户端语言（存档里的选择会在 InitDB 里覆盖它）
addon.ApplyLocale(addon.GetClientLocale())
