-- Saved settings and the few things every file needs: the settings table, a chat line and
-- a way to ask the list to be looked at again.
--
-- This addon adds to the game's own group finder instead of drawing its own: the window,
-- its pages and its search all stay Blizzard's.

local ADDON, P = ...

P.ADDON = ADDON
P.NAME = "EnhancedjcLFG"

-- 最近一次密语请求：SendChatMessage 的返回值恒为 nil，成败只能靠聊天事件回执。
P.whisperPending = nil

-- A hot reload runs every file again: the generation tells the previous copy's event
-- handlers and timers to stand down instead of working on frames that are gone.
P.GEN = (_G.EnhancedjcLFGGen or 0) + 1
_G.EnhancedjcLFGGen = P.GEN

P.C = {
    accent = "|cffc8a96a",
    dim    = "|cff8a8a8a",
    good   = "|cff5fbf7f",
    warn   = "|cffe0a45c",
}

-- The block list keeps its shape between versions; the filters were rewritten for the
-- native window, so a copy written by the old addon has its filter reset once and its
-- names kept.
local SCHEMA = 1
local USE_LEGACY_DB = (ADDON == "jcLFG")
local DB_KEY = USE_LEGACY_DB and "jcLFGDB" or "EnhancedjcLFGDB"
local migrateReport = nil

local function deepCopy(val, seen)
    if type(val) ~= "table" then return val end
    seen = seen or {}
    if seen[val] then return seen[val] end
    local out = {}
    seen[val] = out
    for k, v in pairs(val) do
        out[deepCopy(k, seen)] = deepCopy(v, seen)
    end
    return out
end

local function hasUserData(db)
    if type(db) ~= "table" then return false end
    if db.migratedFromLegacy == true then return true end
    if type(db.blocked) == "table" and next(db.blocked) ~= nil then return true end
    if type(db.whispers) == "table" and #db.whispers > 0 then return true end
    if type(db.whisperMsg) == "string" and db.whisperMsg ~= "" then return true end
    if type(db.blockRules) == "table" and next(db.blockRules) ~= nil then return true end
    if type(db.filter) == "table" and next(db.filter) ~= nil then return true end
    if db.safeMode == true then return true end
    return false
end

local function tryMigrateLegacy()
    if USE_LEGACY_DB then return _G[DB_KEY] end
    local cur = _G[DB_KEY]
    if hasUserData(cur) then return cur end
    local legacy = _G.jcLFGDB
    if not hasUserData(legacy) then return cur end

    local copy = deepCopy(legacy)
    copy.migratedFromLegacy = true
    _G[DB_KEY] = copy

    local bCount = 0
    if type(copy.blocked) == "table" then
        for _ in pairs(copy.blocked) do bCount = bCount + 1 end
    end
    local wCount = type(copy.whispers) == "table" and #copy.whispers or 0
    if wCount == 0 and type(copy.whisperMsg) == "string" and copy.whisperMsg ~= "" then
        wCount = 1
    end
    migrateReport = { blocked = bCount, whispers = wCount }
    return copy
end

function P.Settings()
    local db = tryMigrateLegacy()
    if type(db) ~= "table" then
        _G[DB_KEY] = {}
        db = _G[DB_KEY]
    end
    if tonumber(db.version) ~= SCHEMA then
        db.version = SCHEMA
        db.filter = {}
    end
    if type(db.blocked) ~= "table" then db.blocked = {} end
    for key, entry in pairs(db.blocked) do
        if type(key) ~= "string" or type(entry) ~= "table" or type(entry.n) ~= "string" then
            db.blocked[key] = nil
        end
    end
    if type(db.filter) ~= "table" then db.filter = {} end
    if type(db.blockRules) ~= "table" then db.blockRules = {} end
    if type(db.whisperMsg) ~= "string" then db.whisperMsg = "" end
    -- 兼容模式：true 时插件不碰暴雪列表（筛选与行内装饰全关），出问题时玩家自己开
    if type(db.safeMode) ~= "boolean" then db.safeMode = false end
    return db
end

function P.Say(text)
    if not text then return end
    local frame = DEFAULT_CHAT_FRAME
    if frame then
        frame:AddMessage((P.C.accent) .. P.NAME .. "|r: " .. tostring(text))
    end
end

-- Anything that changes what the list shows calls this: the list is filtered while it is
-- built, so the build has to run again for a new condition to take effect.
function P.Changed()
    if P.Hooks and P.Hooks.Rebuild then P.Hooks.Rebuild() end
end

-- Events ---------------------------------------------------------------

local bus = CreateFrame("Frame")
bus.gen = P.GEN
local handlers = {}

bus:SetScript("OnEvent", function(self, event, ...)
    if self.gen ~= _G.EnhancedjcLFGGen then return end
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(list[i], event, ...)
        if not ok then P.Say(tostring(err)) end
    end
end)

function P.On(event, fn)
    if type(event) ~= "string" or type(fn) ~= "function" then return end
    if not handlers[event] then
        handlers[event] = {}
        pcall(bus.RegisterEvent, bus, event)
    end
    table.insert(handlers[event], fn)
end

-- 密语回执 -------------------------------------------------------------
-- 发送接口返回值恒 nil，只有下面两个事件能说明结果。只回应我们自己那一次请求，
-- 玩家手动在聊天框发的密语不会被误报。
P.On("CHAT_MSG_WHISPER_INFORM", function(_, msg, sender)
    local p = P.whisperPending
    if not p then return end
    local mine = (type(msg) == "string" and msg == p.msg)
        or (type(sender) == "string" and sender == p.target)
    if not mine then return end
    P.whisperPending = nil
    P.Say("密语已发出给 " .. p.target .. "（聊天框有回执）")
end)

P.On("CHAT_MSG_SYSTEM", function(_, text)
    local p = P.whisperPending
    if not p or type(text) ~= "string" then return end
    if string.find(text, "未找到", 1, true) or string.find(text, "找不到", 1, true)
        or string.find(text, "离线", 1, true) then
        P.whisperPending = nil
        P.Say("密语发送失败：" .. text)
    end
end)

-- 存档加载完成时立刻执行一次迁移校验；登录就绪后输出迁移回执与原版共存警告
local function isLegacyAddonLoaded()
    if ADDON == "jcLFG" then return false end
    if type(C_AddOns) == "table" and type(C_AddOns.IsAddOnLoaded) == "function" then
        local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, "jcLFG")
        return ok and loaded == true
    end
    if type(IsAddOnLoaded) == "function" then
        local ok, loaded = pcall(IsAddOnLoaded, "jcLFG")
        return ok and loaded == true
    end
    return false
end

P.On("ADDON_LOADED", function(_, name)
    if name == ADDON then
        P.Settings()
    end
end)

P.On("PLAYER_LOGIN", function()
    P.Settings()
    if USE_LEGACY_DB then
        P.Say(P.C.warn .. "当前正从旧目录 jcLFG 加载（已兼容保存至 jcLFGDB），建议改放至 Interface\\AddOns\\EnhancedjcLFG 以免被整合插件覆盖。|r")
    elseif migrateReport then
        P.Say(P.C.good .. "已自动迁移原版 jcLFG 配置|r（屏蔽名单 "
            .. migrateReport.blocked .. " 人，密语模板 " .. migrateReport.whispers .. " 条）")
        migrateReport = nil
    end
end)

-- 双插件共存检测独立挂帧，不经过事件总线与任何共享代际检查，确保后加载原版时仍必触发提醒
local conflictFrame = CreateFrame("Frame")
conflictFrame:RegisterEvent("PLAYER_LOGIN")
conflictFrame:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    if P.GEN ~= _G.EnhancedjcLFGGen then return end
    if isLegacyAddonLoaded() then
        P.Say(P.C.warn .. "检测到原版 jcLFG 同时启用，请在插件列表中取消勾选原版 jcLFG 后 /reload，避免界面重叠与冲突！|r")
    end
end)

-- 给调试与支持用：外部可以直接读/调插件的命名空间（jcLFG.Bar、jcLFG.Block、jcLFG.Filter …）。
-- 只是把表挂出来，不改变游戏里的任何行为。
_G.jcLFG = P
_G.EnhancedjcLFG = P
