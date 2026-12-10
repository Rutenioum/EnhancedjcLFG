-- The filters: which listings are worth looking at. Pure local arithmetic on one result,
-- so a change here redraws the list without asking the server for anything.

local ADDON, P = ...

local F = {}
P.Filter = F

local ROLE_KEYS = { "wantTank", "wantHealer", "wantDps" }
local SORT_OK = { native = true, level = true, size = true, newest = true }

local function number(n, lo, hi)
    return type(n) == "number" and n >= lo and n <= hi and n == math.floor(n)
end

-- 持久屏蔽规则（存放在 db.blockRules，不随「全部清空」重置）：
--   multiAct       : 整数 2-99，活动数 >= multiAct 时屏蔽
--   maxAgeMin      : 整数 1-999，挂单时长 >= maxAgeMin 分钟时屏蔽
--   blockAnyMember : 布尔值，屏蔽名单是否检查全队成员
function F.BlockRules()
    local r = P.Settings().blockRules
    if not number(r.multiAct, 2, 99) then r.multiAct = nil end
    if not number(r.maxAgeMin, 1, 999) then r.maxAgeMin = nil end
    r.blockAnyMember = r.blockAnyMember == true or nil
    -- 清理已移除的实验字段
    r.keywords, r.keywordList = nil, nil
    return r
end

function F.RuleCount()
    local r = F.BlockRules()
    local n = 0
    if r.multiAct then n = n + 1 end
    if r.maxAgeMin then n = n + 1 end
    return n
end

-- 过滤面板内生效的条件数量（用于顶部「过滤」按钮高亮和计数）
function F.PanelActiveCount()
    local s = F.Settings()
    local r = F.BlockRules()
    local n = 0
    if s.levelMin or s.levelMax then n = n + 1 end
    if s.sizeMin or s.sizeMax then n = n + 1 end
    if s.q then n = n + 1 end
    if s.newcomer then n = n + 1 end
    if s.hasNote then n = n + 1 end
    if r.multiAct then n = n + 1 end
    if r.maxAgeMin then n = n + 1 end
    if r.blockAnyMember then n = n + 1 end
    return n
end

function F.Settings()
    local s = P.Settings().filter
    for _, key in ipairs({ "levelMin", "levelMax", "sizeMin", "sizeMax" }) do
        if not number(s[key], 1, 9999) then s[key] = nil end
    end
    for _, key in ipairs(ROLE_KEYS) do
        s[key] = s[key] == true
    end
    -- 「玩法」筛选项在 1.1.0 已移除，老存档字段清掉；「新手」「有备注」是 1.1.1 加回来的
    s.playstyles = nil
    s.newcomer = s.newcomer == true or nil
    s.hasNote = s.hasNote == true or nil
    -- 搜索词：去首尾空格，空串当没填
    if type(s.q) == "string" then
        s.q = (string.gsub(s.q, "^%s+", ""))
        s.q = (string.gsub(s.q, "%s+$", ""))
        if s.q == "" then s.q = nil end
    else
        s.q = nil
    end
    -- 1.1.0 删掉的「队长职业」「等级看任一成员」：老存档里的字段一并清掉
    s.leaderClass, s.levelAnyMember = nil, nil

    -- 职业与排序：只有「包含/排除」两套，看全队
    for _, key in ipairs({ "classes", "excludeClasses" }) do
        local set = s[key]
        if type(set) ~= "table" then
            s[key] = nil
        else
            local any = false
            for token, on in pairs(set) do
                if type(token) == "string" and on == true then any = true else set[token] = nil end
            end
            if not any then s[key] = nil end
        end
    end
    if not SORT_OK[s.sort] then s.sort = nil end
    return s
end

function F.ActiveCount()
    local s = F.Settings()
    local n = 0
    for _, key in ipairs({ "levelMin", "levelMax", "sizeMin", "sizeMax" }) do
        if s[key] then n = n + 1 end
    end
    for _, key in ipairs(ROLE_KEYS) do
        if s[key] then n = n + 1 end
    end
    if s.classes then n = n + 1 end
    if s.excludeClasses then n = n + 1 end
    if s.sort then n = n + 1 end
    if s.newcomer then n = n + 1 end
    if s.hasNote then n = n + 1 end
    if s.q then n = n + 1 end
    return n + F.RuleCount()
end

-- The three role switches, read against the player's own situation.
--
-- Alone (unlisted): only show groups that still need that role.
-- In a party: only show solo applicants who can play that role.
-- Alone & listed: show both groups that need that role and solo players who can play it.
local function soloMatch(r, wantTank, wantHealer, wantDps)
    local roles = type(r.lead) == "table" and r.lead.roles or nil
    if type(roles) ~= "table" then return false end
    if wantTank and roles.tank then return true end
    if wantHealer and roles.healer then return true end
    if wantDps and roles.dps then return true end
    return false
end

local function groupMatch(r, wantTank, wantHealer, wantDps)
    local _, open = P.Data.Slots(r)
    if wantTank and (open.TANK or 0) > 0 then return true end
    if wantHealer and (open.HEALER or 0) > 0 then return true end
    if wantDps and (open.DAMAGER or 0) > 0 then return true end
    return false
end

local function rolePass(r, s, inGroup, listed)
    local wantTank, wantHealer, wantDps = s.wantTank, s.wantHealer, s.wantDps
    if not (wantTank or wantHealer or wantDps) then return true end

    if inGroup then
        if not r.solo then return false end
        return soloMatch(r, wantTank, wantHealer, wantDps)
    end

    if listed then
        if r.solo then return soloMatch(r, wantTank, wantHealer, wantDps) end
        return groupMatch(r, wantTank, wantHealer, wantDps)
    end

    if r.solo then return false end
    return groupMatch(r, wantTank, wantHealer, wantDps)
end

-- true when the listing is to be dropped.
function F.Verdict(r, hits)
    if type(r) ~= "table" then return nil end

    local rejected = false
    local function reject(key)
        rejected = true
        if hits then hits[key] = true end
        return not hits
    end

    -- 常规调用首次命中即返回；统计调用收集全部规则。
    local rules = F.BlockRules()
    if rules.multiAct and P.Data.ActivityCount(r) >= rules.multiAct then
        if reject("multiAct") then return "mismatch" end
    end
    if rules.maxAgeMin then
        local age = P.Plain(r.age)
        if type(age) == "number" and age >= rules.maxAgeMin * 60 then
            if reject("maxAgeMin") then return "mismatch" end
        end
    end

    local lead = type(r.lead) == "table" and r.lead or {}

    local s = F.Settings()
    if (not rolePass(r, s, P.Data.InGroup(), P.Data.IsListed())) and reject("role") then return "mismatch" end

    -- 新手玩家 / 有备注
    if (s.newcomer and r.friendly ~= true) and reject("newcomer") then return "mismatch" end
    if (s.hasNote and type(r.note) ~= "string") and reject("hasNote") then return "mismatch" end

    local level = P.Plain(lead.level)
    local haveRange = (s.levelMin ~= nil or s.levelMax ~= nil)
    if haveRange then
        -- 等级只看队长：队长职业按钮已删，包含职业看的是全队，两件事不混
        if type(level) == "number" then
            if (s.levelMin and level < s.levelMin) and reject("level") then return "mismatch" end
            if (s.levelMax and level > s.levelMax) and reject("level") then return "mismatch" end
        end
    end

    local members = P.Plain(r.members)
    if type(members) == "number" then
        if (s.sizeMin and members < s.sizeMin) and reject("size") then return "mismatch" end
        if (s.sizeMax and members > s.sizeMax) and reject("size") then return "mismatch" end
    end

    -- 搜索词：队长名 + 成员名 + 地区名 + 等级数字（大小写不敏感，按子串）
    --
    -- 成员查询复用 Data.Members 缓存；统计时即使前面的规则命中也继续判断。
    if s.q then
        local needle = string.lower(s.q)
        local function hit(text)
            if type(text) ~= "string" or text == "" then return false end
            return string.find(string.lower(text), needle, 1, true) ~= nil
        end
        local found = hit(lead.name) or hit(lead.zone)
        if not found then
            local lv = P.Plain(lead.level)
            if type(lv) == "number" and string.find(tostring(lv), needle, 1, true) then found = true end
        end
        if not found then
            local list = P.Data.Members and P.Data.Members(r.id) or nil
            if type(list) == "table" then
                for i = 1, #list do
                    if hit(list[i].name) then found = true break end
                end
            end
        end
        if (not found) and reject("q") then return "mismatch" end
    end

    -- 职业：包含/排除都看全队（队长也算在队里）
    if s.classes or s.excludeClasses then
        local found = {}
        local lc = P.Plain(lead.class)
        if type(lc) == "string" and lc ~= "" then found[lc] = true end
        if not r.solo then
            local list = P.Data.Members and P.Data.Members(r.id) or {}
            for i = 1, #list do
                local c = P.Plain(list[i].class)
                if type(c) == "string" and c ~= "" then found[c] = true end
            end
        end
        if s.classes then
            if r.solo then
                local hit = false
                for token in pairs(s.classes) do if found[token] then hit = true break end end
                if (not hit) and reject("classes") then return "mismatch" end
            else
                for token in pairs(s.classes) do
                    if not found[token] then
                        if reject("classes") then return "mismatch" end
                        break
                    end
                end
            end
        end
        if s.excludeClasses then
            for token in pairs(s.excludeClasses) do
                if found[token] then
                    if reject("excludeClasses") then return "mismatch" end
                    break
                end
            end
        end
    end

    return rejected and "mismatch" or nil
end

-- 每轮列表独立持有统计；同一队伍、同一规则各计一次。
function F.CountResult(stats, r)
    if type(r) ~= "table" then return false end
    local id = r.id
    if id ~= nil and stats.seen[id] ~= nil then return stats.seen[id] end
    local hits = {}
    local drop = F.Verdict(r, hits) ~= nil
    if P.Block.Hides(r) then hits.blocked = true; drop = true end
    for key in pairs(hits) do stats[key] = (stats[key] or 0) + 1 end
    if drop then stats.total = stats.total + 1 end
    if id ~= nil then
        stats.seen[id] = drop
        stats.hits[id] = hits
    end
    return drop
end

-- 单队更新时增量刷新统计（与列表可见性重建解耦）；返回该队可见性是否发生变化。
function F.UpdateStat(stats, id, r)
    if type(stats) ~= "table" or type(stats.seen) ~= "table" or id == nil then return false end
    local oldDrop = stats.seen[id]
    if oldDrop == nil then return false end

    if oldDrop and stats.total > 0 then
        stats.total = stats.total - 1
    end
    local oldHits = type(stats.hits) == "table" and stats.hits[id] or nil
    if type(oldHits) == "table" then
        for key in pairs(oldHits) do
            local cur = stats[key] or 0
            if cur > 0 then stats[key] = cur - 1 end
        end
    end

    if type(r) ~= "table" then
        stats.seen[id] = nil
        if type(stats.hits) == "table" then stats.hits[id] = nil end
        return oldDrop == false
    end

    local hits = {}
    local drop = F.Verdict(r, hits) ~= nil
    if P.Block.Hides(r) then hits.blocked = true; drop = true end
    for key in pairs(hits) do stats[key] = (stats[key] or 0) + 1 end
    if drop then stats.total = stats.total + 1 end
    stats.seen[id] = drop
    if type(stats.hits) == "table" then stats.hits[id] = hits end
    return drop ~= oldDrop
end

function F.NewStats()
    return { total = 0, seen = {}, hits = {} }
end

function F.StatRules()
    local s, r = F.Settings(), F.BlockRules()
    return {
        { "multiAct", "多项活动", r.multiAct },
        { "maxAgeMin", "超时", r.maxAgeMin },
        { "blocked", "屏蔽名单", P.Block.Count() > 0 or r.blockAnyMember },
        { "role", "职责", s.wantTank or s.wantHealer or s.wantDps },
        { "level", "队长等级", s.levelMin or s.levelMax },
        { "size", "队伍人数", s.sizeMin or s.sizeMax },
        { "q", "搜索", s.q },
        { "newcomer", "新手", s.newcomer },
        { "hasNote", "有备注", s.hasNote },
        { "classes", "包含职业", s.classes },
        { "excludeClasses", "排除职业", s.excludeClasses },
    }
end

function F.Reset()
    local db = P.Settings()
    db.filter = {}
    -- 先清空搜索框再失焦，避免 OnEditFocusLost 把旧搜索词写回配置
    if P.FilterMenu and P.FilterMenu.OnReset then
        P.FilterMenu.OnReset()
    else
        if P.FilterMenu and P.FilterMenu.ClearFocus then P.FilterMenu.ClearFocus() end
        if P.FilterMenu and P.FilterMenu.Paint then P.FilterMenu.Paint() end
    end
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
    if P.Bar and P.Bar.MenuRefresh then P.Bar.MenuRefresh() end
end
