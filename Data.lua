-- What this addon reads from C_LFGList: one search result, turned into the handful of
-- facts the rows and the filters need. Nothing here searches, so it is safe anywhere.
--
-- A note comes out as an opaque token ("|Kt1842|k"). The client draws it as the player's
-- words when the string reaches a FontString, but the addon can never read, compare or
-- count it: P.Plain guard keeps a secret value from being used as one.

local ADDON, P = ...

local D = {}
P.Data = D

local ROLES = { "TANK", "HEALER", "DAMAGER" }

function P.IsSecret(v)
    if type(issecretvalue) == "function" then return issecretvalue(v) == true end
    if type(canaccessvalue) == "function" then return canaccessvalue(v) == false end
    return false
end

function P.Plain(v)
    if P.IsSecret(v) then return nil end
    return v
end

local function api()
    return type(C_LFGList) == "table" and C_LFGList or nil
end

-- Everything C_LFGList[name](...) returns, or nil when it is missing or refused.
function D.Ask(name, ...)
    local L = api()
    local fn = L and L[name]
    if type(fn) ~= "function" then return nil end
    local res = { pcall(fn, ...) }
    if not res[1] then return nil end
    return unpack(res, 2)
end

-- Activities and their size -------------------------------------------

local actSize = {}

-- The activity id is only ever handed to the client, never compared or used as a key, so
-- a value the client refuses to let us read is still fine to pass along.
function D.MaxPlayers(aid)
    local plain = type(aid) == "number" and not P.IsSecret(aid)
    if plain then
        local cached = actSize[aid]
        if cached then return cached end
    end
    local a = D.Ask("GetActivityInfoTable", aid)
    local n = type(a) == "table" and (P.Plain(a.maxNumPlayers) or 0) or 0
    if n > 0 and plain then actSize[aid] = n end
    return n
end

-- A listing can carry more than one activity; the biggest one is how many can join.
function D.Size(acts)
    local size = 0
    pcall(function()
        for _, aid in ipairs(acts) do
            local n = D.MaxPlayers(aid)
            if n > size then size = n end
        end
    end)
    return size
end

function D.ActivityCount(r)
    local acts = type(r) == "table" and r.acts or nil
    if type(acts) ~= "table" then return 0 end
    local n = 0
    pcall(function()
        for _ in ipairs(acts) do n = n + 1 end
    end)
    return n
end

-- 活动元信息（规模 / 是否 PvP / 客户端 remaining 是否可信）
--
-- 客户端的 *_REMAINING 只在 5 人本上可信：10 人团本里 1 人的队会报
-- 「还缺 10 坦克 10 治疗 9 输出」，合计 29，而空位只有 9。
-- 判据用 useDungeonRoleExpectations —— 它为 true 的活动，客户端才按
-- 5 人本的角色期望来算 remaining；false 的活动 remaining 不可信。
-- 缓存照 D.MaxPlayers 的写法：活动 id 可能不可读，能读才缓存。
local actMeta = {}

-- 取这一队所在活动里规模最大的那个的元信息。
function D.ActivityMeta(acts)
    if type(acts) ~= "table" then return nil end
    local best, bestSize = nil, -1
    for _, aid in ipairs(acts) do
        local meta = D.ActivityInfo(aid)
        if meta then
            local sz = meta.maxNumPlayers or 0
            if sz > bestSize then best, bestSize = meta, sz end
        end
    end
    return best
end

function D.ActivityInfo(aid)
    local plain = type(aid) == "number" and not P.IsSecret(aid)
    if plain then
        local cached = actMeta[aid]
        if cached then return cached end
    end
    local a = D.Ask("GetActivityInfoTable", aid)
    if type(a) ~= "table" then return nil end
    local meta = {
        maxNumPlayers = P.Plain(a.maxNumPlayers) or 0,
        -- 取不到时按保守值：非 PvP、remaining 不可信（宁可自己算）
        isPvpActivity = P.Plain(a.isPvpActivity) == true,
        useDungeonRoleExpectations = P.Plain(a.useDungeonRoleExpectations) == true,
        name = P.Plain(a.fullName) or P.Plain(a.name),
    }
    if plain then actMeta[aid] = meta end
    return meta
end

-- 玩法词（PlaystyleWord）已随玩法筛选一起移除：行里那个绿色小字不再渲染，也不再取值。

-- One result -----------------------------------------------------------

local cache = {}
local TTL = 2
local memberCache = {}
local memberCount = 0

-- 传 resultID 时精准失效单队基础与成员缓存；不传参时全清。
function D.Forget(id)
    if type(id) == "number" and not P.IsSecret(id) then
        cache[id] = nil
        if memberCache[id] ~= nil then
            memberCache[id] = nil
            if memberCount > 0 then memberCount = memberCount - 1 end
        end
        return
    end
    cache = {}
    memberCache = {}
    memberCount = 0
end

function D.Result(id)
    -- 聊天受限时 resultID 可能是机密值：type() 仍返回 "number"，拿它当表 key 会报错。
    -- 这个判断放在入口，所有调用点（行内按钮、一键密语、绑定键、手柄面板）一起受益。
    if type(id) ~= "number" or P.IsSecret(id) then return nil end
    local now = GetTime and GetTime() or 0
    local hit = cache[id]
    if hit and now - hit._at < TTL then return hit end

    local r = D.Ask("GetSearchResultInfo", id)
    if type(r) ~= "table" then return nil end
    local members = P.Plain(r.numMembers)
    if type(members) ~= "number" then return nil end

    local acts = r.activityIDs
    local out = {
        id = id,
        members = members,
        size = D.Size(acts),
        age = P.Plain(r.age),
        -- 密语目标：原样带「名字 空格 服务器」，不做任何拼接（GetRealmName 在本客户端是空串）
        leaderName = P.Plain(r.leaderName),
        note = P.Plain(r.comment),
        playstyle = P.Plain(r.playstyle),
        -- 新手玩家：原生「欢迎新手」标记，用来做「新手」筛选
        friendly = P.Plain(r.newPlayerFriendly) == true,
        acts = acts,
        counts = {},
    }
    if type(out.note) == "string" and out.note == "" then out.note = nil end

    local lead = D.Ask("GetSearchResultPlayerInfo", id, 1)
    local L = {}
    if type(lead) == "table" then
        L.name = P.Plain(lead.name)
        L.class = P.Plain(lead.classFilename)
        L.level = P.Plain(lead.level)
        local zone = P.Plain(lead.areaName)
        if type(zone) == "string" and zone ~= "" then L.zone = zone end
        local roles = P.Plain(lead.lfgRoles)
        if type(roles) == "table" then
            L.roles = {
                tank = P.Plain(roles.tank) == true,
                healer = P.Plain(roles.healer) == true,
                dps = P.Plain(roles.dps) == true,
            }
        end
    end
    out.lead = L
    out.solo = members <= 1

    local c = D.Ask("GetSearchResultMemberCounts", id)
    if type(c) == "table" then
        for _, role in ipairs(ROLES) do
            out.counts[role] = P.Plain(c[role])
            out.counts[role .. "_REMAINING"] = P.Plain(c[role .. "_REMAINING"])
        end
    end

    out._at = now
    cache[id] = out
    return out
end

-- 成员名单：只在「包含/排除职业」「搜索词」这类条件打开时才取，按 id 缓存
--
-- 单队最多读 MEMBER_CAP 人：40 人团本一个队就要 39 次 GetSearchResultPlayerInfo，
-- 满屏 40 人队时这是唯一一处按人数线性放大的开销。上限取 40 人团的实际规模，
-- 正常队伍读满，异常大的 numMembers 也不会把一次刷新拖长。
-- 缓存 TTL 比队伍信息长：成员变动比队伍元信息慢，改一次筛选条件不该重新拉一遍。
-- （memberCache / memberCount 声明在 D.Forget 之前，便于按队伍精准失效）
local MEMBER_TTL = 5
local MEMBER_CAP = 40
local MEMBER_KEEP = 800

local function memberTrim(now)
    if memberCount < MEMBER_KEEP then return end
    for id, e in pairs(memberCache) do
        if now - e._at >= MEMBER_TTL then memberCache[id] = nil end
    end
    memberCount = 0
    for _ in pairs(memberCache) do memberCount = memberCount + 1 end
    -- 全是新的说明一次来了太多队伍：宁可清空重来，也不要每次插入都全表扫一遍
    if memberCount >= MEMBER_KEEP then
        memberCache, memberCount = {}, 0
    end
end

function D.Members(id)
    if type(id) ~= "number" or P.IsSecret(id) then return nil end
    local now = GetTime and GetTime() or 0
    local hit = memberCache[id]
    if hit and now - hit._at < MEMBER_TTL then return hit.list end

    local out = {}
    local r = D.Ask("GetSearchResultInfo", id)
    local n = type(r) == "table" and P.Plain(r.numMembers) or 0
    if type(n) == "number" then
        if n > MEMBER_CAP then n = MEMBER_CAP end
        for i = 2, n do
            local m = D.Ask("GetSearchResultPlayerInfo", id, i)
            if type(m) == "table" then
                out[#out + 1] = {
                    class = P.Plain(m.classFilename),
                    level = P.Plain(m.level),
                    name = P.Plain(m.name),
                }
            end
        end
    end
    memberTrim(now)
    if not memberCache[id] then memberCount = memberCount + 1 end
    memberCache[id] = { list = out, _at = now }
    return out
end

function D.Age(seconds)
    if type(seconds) ~= "number" or seconds < 0 then return nil end
    if seconds < 60 then return "刚刚" end
    if seconds < 3600 then return math.floor(seconds / 60) .. "分前" end
    return math.floor(seconds / 3600) .. "小时前"
end

-- Am I in a group? Alone, a listing is worth showing when it still needs that role;
-- in a party, the player has the gap and is looking for solo applicants.
function D.InGroup()
    return type(IsInGroup) == "function" and IsInGroup() == true
end

-- 是否已在寻求组队列出自己：单人列出时，职责筛选同时匹配缺该职责的队伍与能当该职责的单人玩家
function D.IsListed()
    return P.Plain(D.Ask("HasActiveEntryInfo")) == true
end

-- 满编编制表。
-- 5 人本沿用 FIVE；团本按规模分档。
-- 10/20/40 三档是【预案值】：官方未公布真实编制，团本开放后按实况校正，
-- 只需改这一张表。40 人档同时兼容 40 人团本与 15 人战场（战场另有分支，不走这里）。
local FIVE = { TANK = 1, HEALER = 1, DAMAGER = 3 }
local COMPO = {
    [10] = { TANK = 2, HEALER = 2, DAMAGER = 6 },
    [20] = { TANK = 2, HEALER = 4, DAMAGER = 14 },
    [40] = { TANK = 3, HEALER = 7, DAMAGER = 30 },
}
local COMPO_TIERS = { 10, 20, 40 }

-- 按人数就近取档：先找「不小于本队规模」的最小一档，都不到就取最大一档。
--
-- 客户端活动表里除了 10/20/40，还有 15 人（安其拉废墟 1615）和 25 人（安其拉神殿 1614）。
-- 这两档没有预案值，以前用 COMPO[size] 精确匹配会落到「1 坦克 1 治疗、其余全输出」，
-- 等于没修（1 治疗对团本明显不合理）。取上一档再按空位封顶，比那个回退接近真实编制。
local function compoFor(size)
    for i = 1, #COMPO_TIERS do
        local tier = COMPO_TIERS[i]
        if size <= tier then return COMPO[tier] end
    end
    return COMPO[COMPO_TIERS[#COMPO_TIERS]]
end

-- How many of each role a listing has and still wants.
--
-- The client's "remaining" counts are only trustworthy on five man dungeons: on a ten man
-- a group of one reports nine tanks and ten healers left, which is twenty nine for nine
-- empty slots. So the shape of the group decides instead, and the shape comes from the
-- activity's own size. A battleground has no tanks or healers at all - everybody is damage.
function D.Slots(r)
    local counts = type(r.counts) == "table" and r.counts or {}
    local members = P.Plain(r.members) or 0
    local size = P.Plain(r.size) or 0

    local have, open = {}, {}
    for _, role in ipairs(ROLES) do
        have[role] = P.Plain(counts[role]) or 0
        open[role] = P.Plain(counts[role .. "_REMAINING"]) or 0
    end

    local room = size > 0 and math.max(0, size - members) or 0
    if room <= 0 then
        return have, { TANK = 0, HEALER = 0, DAMAGER = 0 }
    end

    -- PvP（战场）：没有坦克治疗，全员输出。只报输出，位置数与实际空位对齐。
    local meta = D.ActivityMeta(r.acts)
    if meta and meta.isPvpActivity then
        local dmg = open.DAMAGER
        if type(dmg) ~= "number" or dmg <= 0 then dmg = room end
        return have, { TANK = 0, HEALER = 0, DAMAGER = math.min(dmg, room) }
    end

    -- 编制表：5 人本用 FIVE，其余按规模就近取档；取不到就用「缺什么补什么」。
    local shape = size == 5 and FIVE or (size > 5 and compoFor(size) or nil)
    if not shape then
        shape = { TANK = 1, HEALER = 1, DAMAGER = room }
    end

    -- 5 人本且客户端 remaining 可信时，直接用客户端报的（实测 157 支全对）。
    -- 不可信或非 5 人：一律自己按编制算。
    local remTrusted = meta and meta.useDungeonRoleExpectations == true and size == 5
    if remTrusted then
        local wanted = open.TANK + open.HEALER + open.DAMAGER
        if wanted > 0 and wanted <= room then
            return have, open
        end
    end

    -- 自己算：按编制减去现有，坦克 → 治疗 → 输出 顺序分配剩余位置，
    -- 剩下的位置全部算输出（输出是唯一能随便填的位置）。
    local need, left = {}, room
    for _, role in ipairs(ROLES) do
        local want = math.max(0, (shape[role] or 0) - have[role])
        need[role] = math.min(want, left)
        left = left - need[role]
    end
    if left > 0 then need.DAMAGER = need.DAMAGER + left end
    return have, need
end

-- 密语 ---------------------------------------------------------------
-- 目标名一律原样用 GetSearchResultInfo 的 leaderName（实测是「名字 空格 服务器」）。
-- 不拼服务器后缀：GetRealmName() 在这客户端返回空串。

local ROLE_CN = { TANK = "坦克", HEALER = "治疗", DAMAGER = "输出" }
local WHISPER_DEFAULT = "你好，看到你在找[activity]，我[level]级[class]，请问还有位置吗？"

local function classLabel(token)
    if P.Bar and type(P.Bar.ClassLabel) == "function" then return P.Bar.ClassLabel(token) end
    return type(token) == "string" and token or ""
end

-- 从活动 id 拿显示名；拿不到就留空，不拿原生行的文字（那可能是被客户端替换过的 secret 串）。
function D.ActivityName(r)
    local acts = type(r) == "table" and r.acts or nil
    if type(acts) ~= "table" then return "" end
    for _, aid in ipairs(acts) do
        local a = D.Ask("GetActivityInfoTable", aid)
        if type(a) == "table" then
            local n = P.Plain(a.fullName) or P.Plain(a.name)
            if type(n) == "string" and n ~= "" then return n end
        end
    end
    return ""
end

-- [role] 取这一队还缺的职责，方便对方一眼看懂你能补什么。
function D.NeededRoles(r)
    local _, open = D.Slots(r)
    local out = {}
    for _, role in ipairs(ROLES) do
        if (P.Plain(open[role]) or 0) > 0 then out[#out + 1] = ROLE_CN[role] end
    end
    return table.concat(out, "/")
end

-- 多条密语模板 ---------------------------------------------------------
-- db.whispers 是有序数组：每项 { text = 模板, used = 最近一次使用的 epoch }。
-- 旧版只有一条 db.whisperMsg，首次读到时迁进去，老存档不丢。
-- 「按最后使用排序」在读取时按 used 排，不动数组本身，编辑/删除按数组下标走。
local function normWhispers()
    local db = P.Settings()
    if type(db.whispers) ~= "table" then db.whispers = {} end
    local n = #db.whispers
    if n == 0 and type(db.whisperMsg) == "string" and db.whisperMsg ~= "" then
        db.whispers[1] = { text = db.whisperMsg, used = 0 }
        n = 1
    end
    for i = n, 1, -1 do
        local e = db.whispers[i]
        if type(e) ~= "table" or type(e.text) ~= "string" or e.text == "" then
            table.remove(db.whispers, i)
        elseif type(e.used) ~= "number" then
            e.used = 0
        end
    end
    return db
end

-- 按 used 降序返回 { { index, text, used }, ... }；used 相同按数组原顺序，稳定。
function D.WhisperList()
    local db = normWhispers()
    local out = {}
    for i, e in ipairs(db.whispers) do
        out[#out + 1] = { index = i, text = e.text, used = e.used or 0 }
    end
    table.sort(out, function(a, b)
        if a.used ~= b.used then return a.used > b.used end
        return a.index < b.index
    end)
    return out
end

function D.WhisperCount() return #normWhispers().whispers end

-- 最近使用的那条模板文本；没有则回退旧字段，再没有返回 nil
function D.WhisperLast()
    local list = D.WhisperList()
    if list[1] then return list[1].text end
    local db = P.Settings()
    if type(db.whisperMsg) == "string" and db.whisperMsg ~= "" then return db.whisperMsg end
    return nil
end

function D.WhisperAdd(text)
    text = tostring(text or "")
    if string.gsub(text, "%s", "") == "" then return false, "密语内容不能为空" end
    local db = normWhispers()
    db.whispers[#db.whispers + 1] = { text = text, used = 0 }
    db.whisperMsg = text
    return true
end

function D.WhisperEdit(index, text)
    text = tostring(text or "")
    if string.gsub(text, "%s", "") == "" then return false, "密语内容不能为空" end
    local db = normWhispers()
    if type(index) ~= "number" or not db.whispers[index] then return false, "找不到这条密语" end
    local old = db.whispers[index].text
    db.whispers[index].text = text
    if db.whisperMsg == old then db.whisperMsg = text end
    return true
end

function D.WhisperRemove(index)
    local db = normWhispers()
    if type(index) ~= "number" or not db.whispers[index] then return false end
    table.remove(db.whispers, index)
    if #db.whispers > 0 then db.whisperMsg = db.whispers[1].text else db.whisperMsg = "" end
    return true
end

-- 上/下移：只换数组位置，用于验证排序也能手动调；最终交付版不 expose 给玩家
function D.WhisperMove(index, delta)
    local db = normWhispers()
    local j = index + delta
    if type(index) ~= "number" or not db.whispers[index] or not db.whispers[j] then return false end
    db.whispers[index], db.whispers[j] = db.whispers[j], db.whispers[index]
    return true
end

-- 用了一条：更新 used 为当前时间，并把 whisperMsg 指向它（下次默认带这条）
function D.WhisperUse(text)
    if type(text) ~= "string" or text == "" then return end
    local db = normWhispers()
    for _, e in ipairs(db.whispers) do
        if e.text == text then e.used = time() end
    end
    db.whisperMsg = text
end

local function playerLevelText()
    if type(UnitLevel) == "function" then
        local ok, lv = pcall(UnitLevel, "player")
        if ok and type(lv) == "number" and lv > 0 then return tostring(lv) end
    end
    return ""
end

local function playerClassText()
    if type(UnitClass) == "function" then
        local ok, loc, token = pcall(UnitClass, "player")
        if ok then
            if type(token) == "string" and token ~= "" then
                local label = classLabel(token)
                if label ~= "" then return label end
            end
            if type(loc) == "string" and loc ~= "" then return loc end
        end
    end
    return ""
end

-- 渲染一条模板：把 [activity]/[level]/[class]/[role] 换成实际信息。
-- 方括号在 Lua 模式里是字符集，必须转义；[level]/[class] 取玩家自身，与默认文案一致。
local function render(tpl, r)
    local vars = {
        { "%[activity%]", D.ActivityName(r) },
        { "%[level%]", playerLevelText() },
        { "%[class%]", playerClassText() },
        { "%[role%]", D.NeededRoles(r) },
    }
    local msg = tpl
    for _, v in ipairs(vars) do
        msg = string.gsub(msg, v[1], function() return v[2] end)
    end
    return msg
end
D.RenderWhisper = render

-- 返回 target, message, isDefault。可选 template 覆盖默认（右键快发/下拉选中时用）。
function D.PrepareWhisper(id, template)
    local r = D.Result(id)
    if type(r) ~= "table" then return nil end
    local target = r.leaderName
    if type(target) ~= "string" or target == "" then return nil end

    local tpl = template
    local isDefault = false
    if type(tpl) ~= "string" or string.gsub(tpl, "%s", "") == "" then
        tpl = D.WhisperLast() or ""
        if string.gsub(tpl, "%s", "") == "" then
            tpl = WHISPER_DEFAULT
            isDefault = true
        end
    end
    return target, render(tpl, r), isDefault
end

-- 按字节截断，且不切在 UTF-8 字符中间（聊天接口按字节算长度）。
local function clipBytes(msg, limit)
    if string.len(msg) <= limit then return msg end
    local s = string.sub(msg, 1, limit)
    while string.len(s) > 0 do
        local b = string.byte(s, string.len(s))
        if b < 128 or b >= 192 then break end
        s = string.sub(s, 1, string.len(s) - 1)
    end
    return s
end

function D.SendWhisper(target, msg)
    if type(target) ~= "string" or target == "" then return false, "这一行没有队长名" end
    if type(msg) ~= "string" or msg == "" then return false, "密语内容为空" end

    -- 多行框的换行换成空格，控制字符与竖线去掉/转义，免得被当成图标或链接解析。
    msg = string.gsub(msg, "[\r\n]+", " ")
    msg = string.gsub(msg, "[%z\1-\8\11-\31\127]", "")
    msg = string.gsub(msg, "|", "||")
    msg = clipBytes(msg, 255)

    local send = (type(C_ChatInfo) == "table" and type(C_ChatInfo.SendChatMessage) == "function")
        and C_ChatInfo.SendChatMessage or SendChatMessage
    if type(send) ~= "function" then return false, "没有可用的密语发送接口" end

    local ok, err = pcall(send, msg, "WHISPER", nil, target)
    if not ok then return false, tostring(err) end

    -- 返回值恒 nil，这里只表示「调用没抛错」；真正成败由 Core.lua 的两个聊天事件回报。
    P.whisperPending = { target = target, msg = msg, at = GetTime and GetTime() or 0 }
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        local gen = P.GEN
        C_Timer.After(10, function()
            if gen ~= _G.EnhancedjcLFGGen then return end
            local p = P.whisperPending
            if p and p.msg == msg and p.target == target then
                P.whisperPending = nil
                P.Say("密语发出后没收到回执，请到聊天框确认是否送达")
            end
        end)
    end
    return true
end
