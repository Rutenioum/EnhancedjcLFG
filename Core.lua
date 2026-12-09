-- Saved settings and the few things every file needs: the settings table, a chat line and
-- a way to ask the list to be looked at again.
--
-- This addon adds to the game's own group finder instead of drawing its own: the window,
-- its pages and its search all stay Blizzard's.

local ADDON, P = ...

P.ADDON = ADDON
P.NAME = "jcLFG"

-- 最近一次密语请求：SendChatMessage 的返回值恒为 nil，成败只能靠聊天事件回执。
P.whisperPending = nil

-- A hot reload runs every file again: the generation tells the previous copy's event
-- handlers and timers to stand down instead of working on frames that are gone.
P.GEN = (_G.jcLFGGen or 0) + 1
_G.jcLFGGen = P.GEN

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

function P.Settings()
    local db = _G.jcLFGDB
    if type(db) ~= "table" then
        _G.jcLFGDB = {}
        db = _G.jcLFGDB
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
    if self.gen ~= _G.jcLFGGen then return end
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

-- 给调试与支持用：外部可以直接读/调插件的命名空间（jcLFG.Bar、jcLFG.Block、jcLFG.Filter …）。
-- 只是把表挂出来，不改变游戏里的任何行为。
_G.jcLFG = P
