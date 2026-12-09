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

local function trim(s)
    s = string.gsub(s, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    return s
end

-- 持久屏蔽规则（存放在 db.blockRules，不随「全部清空」重置）：
--   multiAct : 整数 2-99，活动数 >= multiAct 时屏蔽
--   keywords : 队伍备注关键字屏蔽表达式（&/+ 同时满足，or 任一满足，- 排除）
function F.BlockRules()
    local r = P.Settings().blockRules
    if not number(r.multiAct, 2, 99) then r.multiAct = nil end
    if type(r.keywords) == "string" then
        r.keywords = trim(r.keywords)
        if r.keywords == "" then r.keywords = nil end
    else
        r.keywords = nil
    end
    return r
end

-- 关键字表达式解析器 ---------------------------------------------------
-- 语法：& 或 + 表示同时满足，or 表示任一满足（忽略大小写），- 表示排除。
-- 优先级：& / + / -（组内同时满足）高于 or（满足任意一组即命中）。

local kwCacheExpr, kwCacheClauses = nil, nil

local function isAsciiWord(byte)
    if not byte then return false end
    return (byte >= 48 and byte <= 57)     -- 0-9
        or (byte >= 65 and byte <= 90)     -- A-Z
        or (byte >= 97 and byte <= 122)    -- a-z
        or byte == 95                      -- _
end

-- 按独立运算符 or 切分：前后紧邻 ASCII 字母/数字的不拆（避免拆坏 warrior/normal/order）
local function splitOr(expr)
    local out = {}
    local len = #expr
    local start, i = 1, 1
    while i <= len - 1 do
        if string.sub(expr, i, i + 1) == "or" then
            local prev = i > 1 and string.byte(expr, i - 1) or nil
            local nextB = (i + 2 <= len) and string.byte(expr, i + 2) or nil
            if not isAsciiWord(prev) and not isAsciiWord(nextB) then
                out[#out + 1] = string.sub(expr, start, i - 1)
                start = i + 2
                i = start
            else
                i = i + 1
            end
        else
            i = i + 1
        end
    end
    out[#out + 1] = string.sub(expr, start)
    return out
end

-- 在单个 &/+ 分段内部识别排除前缀 -（允许「G团 -纯G」「点菜-黑上」「-任务」，不拆「1-3」「a-b」）
local function parsePiece(piece, must, mustNot)
    piece = trim(piece)
    if piece == "" then return end
    local len = #piece
    local segStart, i = 1, 1
    local parts = {}

    while i <= len do
        if string.byte(piece, i) == 45 then -- '-'
            local prev = i > 1 and string.byte(piece, i - 1) or nil
            local nextB = i < len and string.byte(piece, i + 1) or nil
            local isNegOp = false
            if i == segStart then
                isNegOp = true
            elseif prev == 32 or prev == 9 then -- 前面是空白
                isNegOp = true
            elseif not (isAsciiWord(prev) and isAsciiWord(nextB)) then
                -- 非纯英数连词（如中文后直接跟 -词）也按排除处理
                isNegOp = true
            end
            if isNegOp and i > segStart then
                parts[#parts + 1] = string.sub(piece, segStart, i - 1)
                segStart = i
            end
        end
        i = i + 1
    end
    parts[#parts + 1] = string.sub(piece, segStart)

    for _, seg in ipairs(parts) do
        seg = trim(seg)
        if seg ~= "" then
            if string.byte(seg, 1) == 45 then
                local term = trim(string.sub(seg, 2))
                if term ~= "" then mustNot[#mustNot + 1] = term end
            else
                must[#must + 1] = seg
            end
        end
    end
end

function F.CompileKeywords(expr)
    if type(expr) ~= "string" then return nil end
    if expr == kwCacheExpr then return kwCacheClauses end

    -- 兼容常见全角符号与空白
    local norm = expr
    norm = string.gsub(norm, "　", " ")
    norm = string.gsub(norm, "＋", "+")
    norm = string.gsub(norm, "＆", "&")
    norm = string.gsub(norm, "－", "-")
    norm = string.lower(trim(norm))

    local clauses = {}
    if norm ~= "" then
        for _, rawClause in ipairs(splitOr(norm)) do
            local must, mustNot = {}, {}
            local c = trim(rawClause)
            if c ~= "" then
                -- 按 & 或 + 切分同时满足的条件
                local start, len = 1, #c
                for i = 1, len + 1 do
                    local b = i <= len and string.byte(c, i) or nil
                    if b == nil or b == 38 or b == 43 then -- EOF / '&' / '+'
                        parsePiece(string.sub(c, start, i - 1), must, mustNot)
                        start = i + 1
                    end
                end
            end
            if #must > 0 or #mustNot > 0 then
                clauses[#clauses + 1] = { must = must, mustNot = mustNot }
            end
        end
    end

    kwCacheExpr = expr
    kwCacheClauses = (#clauses > 0) and clauses or nil
    return kwCacheClauses
end

-- 判断文本是否命中关键字规则（空文本或未展开的 |K...|k 令牌不误判）
function F.MatchKeywords(text, expr)
    if type(text) ~= "string" or text == "" then return false end
    if string.find(text, "|K", 1, true) then return false end
    local clauses = F.CompileKeywords(expr)
    if not clauses then return false end

    local hay = string.lower(text)
    for i = 1, #clauses do
        local c = clauses[i]
        local ok = true
        for j = 1, #c.must do
            if not string.find(hay, c.must[j], 1, true) then ok = false break end
        end
        if ok then
            for j = 1, #c.mustNot do
                if string.find(hay, c.mustNot[j], 1, true) then ok = false break end
            end
        end
        if ok then return true end
    end
    return false
end

function F.RuleCount()
    local r = F.BlockRules()
    local n = 0
    if r.multiAct then n = n + 1 end
    if r.keywords then n = n + 1 end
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
    if r.keywords then n = n + 1 end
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
function F.Verdict(r)
    if type(r) ~= "table" then return nil end

    -- 持久屏蔽规则优先判定：零额外 API 开销，先把广告队拦掉
    local rules = F.BlockRules()
    if rules.multiAct and P.Data.ActivityCount(r) >= rules.multiAct then
        return "mismatch"
    end
    if rules.keywords and F.MatchKeywords(r.note, rules.keywords) then
        return "mismatch"
    end

    local lead = type(r.lead) == "table" and r.lead or {}

    local s = F.Settings()
    if not rolePass(r, s, P.Data.InGroup(), P.Data.IsListed()) then return "mismatch" end

    -- 新手玩家 / 有备注
    if s.newcomer and r.friendly ~= true then return "mismatch" end
    if s.hasNote and type(r.note) ~= "string" then return "mismatch" end

    local level = P.Plain(lead.level)
    local haveRange = (s.levelMin ~= nil or s.levelMax ~= nil)
    if haveRange then
        -- 等级只看队长：队长职业按钮已删，包含职业看的是全队，两件事不混
        if type(level) == "number" then
            if s.levelMin and level < s.levelMin then return "mismatch" end
            if s.levelMax and level > s.levelMax then return "mismatch" end
        end
    end

    local members = P.Plain(r.members)
    if type(members) == "number" then
        if s.sizeMin and members < s.sizeMin then return "mismatch" end
        if s.sizeMax and members > s.sizeMax then return "mismatch" end
    end

    -- 搜索词：队长名 + 成员名 + 地区名 + 等级数字（大小写不敏感，按子串）
    --
    -- 放在等级/人数之后：这一段没命中就要拉全队成员（40 人队 39 次查询），
    -- 而上面几条都是白读的。条件之间是「与」，顺序不影响结果，只影响谁先被筛掉。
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
        if not found then return "mismatch" end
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
                if not hit then return "mismatch" end
            else
                for token in pairs(s.classes) do
                    if not found[token] then return "mismatch" end
                end
            end
        end
        if s.excludeClasses then
            for token in pairs(s.excludeClasses) do
                if found[token] then return "mismatch" end
            end
        end
    end

    return nil
end

function F.Reset()
    local db = P.Settings()
    db.filter = {}
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
    -- 面板开着的时候，框里的数字和多选面板的勾要跟着回到空
    if P.FilterMenu and P.FilterMenu.ClearFocus then P.FilterMenu.ClearFocus() end
    if P.FilterMenu and P.FilterMenu.Paint then P.FilterMenu.Paint() end
    if P.Bar and P.Bar.MenuRefresh then P.Bar.MenuRefresh() end
end
