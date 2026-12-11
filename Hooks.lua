-- Everything that touches the game's own list.
--
-- A row is three lines: the leader (name, level and zone), the activity with the playstyle
-- word beside it, and the note, which owns the whole last line.
--
-- Filtering happens where the list is built: while the frame's own UpdateResultList runs,
-- GetFilteredSearchResults answers with the listings that pass, so the game never binds a
-- row for one that does not. Nothing is hidden or moved afterwards, which is what the
-- scroll box needs to keep working.

local ADDON, P = ...

local H = {}
P.Hooks = H

-- 与 EnhancedjcLFG.toc 的 ## Version 手动保持一致；/jclfg 诊断 会打出来，方便玩家报错时对版本。
local VERSION = "1.5.0"

local FONT = "GameFontNormalSmall"
local WHITE = "Interface\\Buttons\\WHITE8X8"

local GOLD = { 0.46, 0.38, 0.22 }
local LEVEL_INK = "|cff4dd0e1"
local ZONE_INK = "|cffff8c42"
local DOT_INK = "|cff6f6f6f"

-- 密语行高：与 Block.lua 密语管理面板的 WROW_H 保持一致。
-- 「选择」按钮、下拉菜单的每一条，都按这个高度画，看起来才对得齐。
local WROW_H = 30

-- one column for all three lines, and one step between them
local COL = 27
local Y1, Y2, Y3 = -14, -30, -48

local ready = false
local queued = false
local applying = false

-- 关于列表帧的状态一律放这张表，**绝不往暴雪帧上写字段**（原因见上面那段根因）。
-- 弱键：帧被回收时记录一起走。
--
-- ★ 必须挂在 _G 上跨代共享，不能是本文件的 local：热载会把 local 清空，于是
--   ① `st(f).original` 丢失 → WrapBuild 把**上一代自己的闭包**当成原生再包一层，
--      旧闭包里可能还认为「受限/判不准」，于是直接 return 不建列表 —— 又变成空白列表；
--   ② `st(f).bottom` / `filterBtn` 丢失 → 每次热载新建一个无名按钮，旧的不消失，叠着显示。
local frameState = rawget(_G, "jcLFGStateOf")
if type(frameState) ~= "table" then
    frameState = setmetatable({}, { __mode = "k" })
    _G.jcLFGStateOf = frameState
end
local function st(f)
    local t = frameState[f]
    if not t then t = {}; frameState[f] = t end
    return t
end

-- ★ 根因（2026-12-06 第三次排查，两个同客户端插件的更新日志互证，不再是推测）：
--
-- 这个客户端（Forever 1.60.1）在聊天受限（ChatMessagingLockdown）时把列表字段标成机密值，
-- 而**在暴雪帧上挂脚本钩子 / 往暴雪帧上写字段，会把那条执行链弄脏**，之后暴雪自己的代码
-- 在机密值上做比较就直接被拒。同款客户端上两个插件踩的都是这一条：
--   · Wonderbar：「an insecure script hook on a Blizzard frame taints the *entire* OnShow
--     dispatch — including Blizzard's own body」，报错正是「compare a secret number value,
--     while execution tainted」；
--   · ForeverUI：「was writing its own notes onto the default player, target and nameplate
--     frames, which tainted them」，同样报 secret 比较 + tainted。
--
-- 本插件两样都占了，而且正好落在报错的那条链上：
--   1) `LFGBrowseFrame:HookScript("OnShow"/"OnHide")` —— 而列表重建会让这个窗口**闪一下 Hide**
--      （见下面 OnHide 的历史注释），于是每次构建都进我们的 Lua，构建链在 sort 之前就带菌；
--   2) 往 `LFGBrowseFrame` 上写 `jcOriginalUpdate` / `jcFilterBtn` / `jcWhisperAtBottom` 等字段。
-- 1.3.0 / 1.3.1 / 1.3.2 三条修法都只在「怎么调用暴雪函数」上打转，从没动这两样，所以同一玩家
-- 三次都炸。1.3.3 的结论：**这两样全部撤掉**，让暴雪的构建里一行 jcLFG 代码都不出现。
--
-- 剩下的只有「回答哪些 id 通过筛选」这一步，靠临时换 `GetFilteredSearchResults` 实现；
-- 换它本身就是写暴雪接口，所以在机密值环境下必须完全不换 —— 判据见下面 secretProbe。
-- 判不准（登录后还没结果、列表空）一律按受限处理：宁可不筛选，也不写。
local secretAt, secretState, secretSaid = -10, "unknown", false

-- "clean" 可以碰 / "restricted" 看到机密值或读不出 / "unknown" 没结果可探（按不许碰处理）
-- 返回 id 表；false = 这个客户端压根没有探测手段（GetSearchResults 不存在），当干净处理
local function idsOfResults()
    local api = type(C_LFGList) == "table" and C_LFGList or nil
    local fn = api and api.GetSearchResults
    if type(fn) ~= "function" then return false end
    local ok, a, b = pcall(fn)
    if not ok then return nil end
    -- 两种返回形状都接：老文档写「数量 + 表」，实测这里是「表」在前
    if type(a) == "table" then return a end
    if type(b) == "table" then return b end
    return nil
end

-- 一行结果里任何一处机密值都算受限。返回 受限=true / 干净=false / 判不准=nil（数据不齐）。
-- 只看 hasSelf 一个字段不够稳：字段缺失时 issecretvalue(nil) 是 false，会误判成干净。
local PROBE_FIELDS = { "hasSelf", "numMembers", "comment", "leaderName", "age", "playstyle" }
local function rowLooksSecret(id)
    local got, info = pcall(C_LFGList.GetSearchResultInfo, id)
    -- 读不出**不等于受限**：队伍条目每分钟都在增删，拿到的 id 可能已经失效。
    -- 把它当受限会让「判不准」变成「不建列表」，玩家看到的就是一直刷新中（12-06 下午的反馈）。
    if not got then return nil end
    if type(info) ~= "table" then return nil end
    if info.hasSelf == nil then return nil end -- 字段不齐：判不准，不赌
    for i = 1, #PROBE_FIELDS do
        local v = info[PROBE_FIELDS[i]]
        if v ~= nil and issecretvalue(v) == true then return true end
    end
    return false
end

-- force = 跳过 1 秒缓存。写槽位是不可逆动作，代价可以接受。
local function secretProbe(force)
    if type(issecretvalue) ~= "function" then return "clean" end
    local now = GetTime and GetTime() or 0
    if not force and now - secretAt < 1 then return secretState end
    secretAt = now

    local state = "unknown"
    local ok = pcall(function()
        local ids = idsOfResults()
        if ids == false then state = "clean" return end   -- 没有探测手段：不受机密值约束
        if type(ids) ~= "table" or #ids == 0 then return end
        -- 取首尾两条都看：一条不足以代表整个账号的状态
        if issecretvalue(ids[1]) then state = "restricted" return end
        local first = rowLooksSecret(ids[1])
        if first == nil then return end
        if first then state = "restricted" return end
        if #ids > 1 then
            if issecretvalue(ids[#ids]) then state = "restricted" return end
            if rowLooksSecret(ids[#ids]) == true then state = "restricted" return end
        end
        state = "clean"
    end)
    -- 探测本身炸了也不当受限：那是「不知道」，交给构建那一步决定（那里会真的建列表，
    -- 万一是机密值，错误会被兜住并在这里锁成 restricted）。
    if not ok then state = "unknown" end

    secretState = state
    if state == "restricted" and not secretSaid then
        secretSaid = true
        P.Say("账号处于聊天限制状态，筛选与排序已交给原生列表（重新打开面板即可看到列表）")
    end
    return state
end

-- 「这一轮不许碰暴雪」= 没拿到 clean
local function mustYield(force) return secretProbe(force) ~= "clean" end

-- 兼容模式（/jclfg 兼容）：玩家自己关掉筛选，插件从此不写暴雪槽位、不装饰行。
-- 这一版的三次修法都靠「判据」，而判据在本机复现不了；给玩家一个不用配合调试的退路。
local function safeMode()
    local ok, db = pcall(P.Settings)
    return ok and type(db) == "table" and db.safeMode == true
end

local function browse()
    local f = _G.LFGBrowseFrame
    if type(f) == "table" then return f end
    return nil
end

local function holderOf(f)
    local sb = f and f.ScrollBox
    if type(sb) ~= "table" then return nil end
    local kids = { sb:GetChildren() }
    for i = 1, #kids do
        local k = kids[i]
        if type(k) == "table" and k.GetNumChildren and k:GetNumChildren() > 0 then return k end
    end
    return kids[2]
end

local function collectRows(holder)
    local rows = {}
    if not holder then return rows end
    local kids = { holder:GetChildren() }
    for i = 1, #kids do
        local row = kids[i]
        if type(row) == "table" and row.GetPoint and row:GetPoint(1) then rows[#rows + 1] = row end
    end
    return rows
end

-- Which row the player means when the key is pressed: the one under the pointer, then the
-- frame that holds the mouse, then the last row the pointer entered. Rows are reused, so the
-- answer is worked out fresh every time instead of remembered per row.
function H.NoteHover(row)
    if type(row) == "table" and type(row.resultID) == "number" then P.lastRow = row end
end

function H.CurrentRow()
    local f = browse()
    if f then
        local rows = collectRows(holderOf(f))
        for i = 1, #rows do
            local row = rows[i]
            if type(row.resultID) == "number" and type(row.IsMouseOver) == "function" then
                local ok, over = pcall(row.IsMouseOver, row)
                if ok and over == true then return row end
            end
        end
    end
    local focus = type(GetMouseFocus) == "function" and GetMouseFocus() or nil
    if type(focus) == "table" and type(focus.resultID) == "number" then return focus end
    local last = P.lastRow
    if type(last) == "table" and type(last.resultID) == "number" then
        local ok, shown = pcall(function() return last:IsShown() end)
        if ok and shown == true then return last end
    end
    return nil
end

-- The lines of a row, found once ---------------------------------------

-- 同一行里的文字允许有几像素高低差：字号不同的 FontString 顶边不一定齐
local LINE_SLACK = 4

local function byLeft(a, b)
    local la, lb = a:GetLeft(), b:GetLeft()
    if type(la) ~= "number" then return false end
    if type(lb) ~= "number" then return true end
    return la < lb
end

-- 把行里的文字按「离行顶多远」聚成若干行 —— 只在拿不到具名字段时才走这条路。
--
-- 原来是按固定像素带猜（6–24 第一行、24–42 第二行、42–64 第三行），只在 5 人本的
-- RoleEnumerate 行上成立。10/20/40 人团走的是 RoleCount 行，行距不一样（实测有
-- 14,30,47 和 13,13,29 两种），固定带会把第二行认成第一行、把等级文字当成活动名。
-- 聚类只看「哪几个字落在同一条水平线上」，与行距无关，两种行都认。
local function linesByGeometry(row, out)
    local regs = { row:GetRegions() }
    local top = row:GetTop()

    local cand = {}
    if type(top) == "number" then
        for i = 1, #regs do
            local r = regs[i]
            if type(r) == "table" and r.GetObjectType and r:GetObjectType() == "FontString"
                and r ~= row.jcNote and r ~= row.jcLead then
                local y = r:GetTop()
                if type(y) == "number" then
                    local down = top - y
                    -- 行高 72，第三行底边不超过 64：再往下就不是这一行里的字
                    if down >= 0 and down <= 64 then
                        cand[#cand + 1] = { r = r, down = down }
                    end
                end
            end
        end
    end
    table.sort(cand, function(a, b)
        if a.down ~= b.down then return a.down < b.down end
        return byLeft(a.r, b.r)
    end)

    local groups = {}
    for i = 1, #cand do
        local c = cand[i]
        local g = groups[#groups]
        if g and math.abs(c.down - g.down) <= LINE_SLACK then
            g.items[#g.items + 1] = c.r
        else
            groups[#groups + 1] = { down = c.down, items = { c.r } }
        end
    end

    -- 每行按左边缘排：第一行最左是名字，紧挨着的是原生等级字
    local g1, g2, g3 = groups[1], groups[2], groups[3]
    if g1 then
        table.sort(g1.items, byLeft)
        out.name, out.level = g1.items[1], g1.items[2]
    end
    if g2 then
        table.sort(g2.items, byLeft)
        out.act = g2.items[1]
    end
    if g3 then
        table.sort(g3.items, byLeft)
        out.style = g3.items[1]
    end
    return out
end

-- 首选：原生行模板把每段文字都挂在具名字段上（XML 的 parentKey），直接引用，不猜位置。
--
--   row.Name                  队长名
--   row.Level                 原生等级字（随后被我们隐藏，改成「等级 · 地区」）
--   row.ActivityName          活动名（第二行）
--   row.PlaystyleLabel        玩法词（第三行，只有 Nested 模板有）
--   row.DataDisplay.Comment   队伍备注（第三行）
--
-- 实测（build 71139，用模板建探针行导出）：LFGBrowseSearchEntryTemplate 与
-- LFGBrowseNestedSearchEntryTemplate 都带这套键；LFGBrowseSearchEntryGroupingTemplate
-- 只有 CategoryLabel，那是分组标题行，本来就不装饰。
local function linesNamed(row, out)
    if type(row.Name) ~= "table" then return false end
    local dd = row.DataDisplay
    out.name = row.Name
    out.level = row.Level
    out.act = row.ActivityName
    out.style = row.PlaystyleLabel
    out.comment = type(dd) == "table" and dd.Comment or nil
    return true
end

local function lines(row)
    -- 缓存挂在行对象上，行跨热载复用：只认本代的缓存，否则热载后仍走上一代的取法
    -- （踩过：换成具名字段后，旧缓存让改动静默不生效）
    local cache = row.jcLines
    if cache and cache.gen == P.GEN and cache.name then return cache end
    local out = {}
    out.name, out.level, out.act, out.style, out.comment = nil, nil, nil, nil, nil
    if not linesNamed(row, out) then linesByGeometry(row, out) end
    out.gen = P.GEN

    -- 玩法词（原生第三行那个绿字）整段不再显示：它正是 1.0.0「玩法词与职责图标在窄行时挤压」
    -- 那条瑕疵的根，而且和我们在第三行写的备注叠在一起。清空并收起，行里第三行只留我们的备注。
    -- 原生备注（DataDisplay.Comment）不在这里清 —— 只有我们真画了备注才让它让位，
    -- 万一某天 comment 变成读不到的密值，也不会把玩家的备注一起抹掉。
    if out.style then
        pcall(out.style.SetText, out.style, "")
        pcall(out.style.Hide, out.style)
    end
    row.jcLines = out
    return out
end

-- Where the first line's text may start: after the name and after anything the game draws on
-- that line beside it, so nothing overlaps them.
--
-- 用模板的具名字段直接量。实测第一行从左到右是：
--   [PartyIcon] 名字 [DiscordIcon] 等级 [ClassIcon] [新手叶子]
-- 只算「还显示着」的那些 —— 隐藏的控件仍保留坐标，算进去会在名字和标签之间留一大段空白。
local LEAD_AFTER = { "Name", "DiscordIcon", "Level", "ClassIcon", "NewPlayerFriendlyIcon", "PartyIcon" }

local function leadStart(row, L)
    local left = row:GetLeft()
    if type(left) ~= "number" then return 0 end
    local right = 0

    local function edge(f)
        if type(f) ~= "table" or type(f.GetRight) ~= "function" then return end
        local ok, r = pcall(f.GetRight, f)
        if ok and type(r) == "number" then
            local e = r - left
            if e > right then right = e end
        end
    end

    local named = false
    for i = 1, #LEAD_AFTER do
        local f = row[LEAD_AFTER[i]]
        if type(f) == "table" then
            named = true
            local ok, shown = pcall(function() return f:IsShown() end)
            -- 拿不准是否显示时按「显示」算：宁可让出位置，也不要把字压在图标上
            if not ok or shown ~= false then edge(f) end
        end
    end
    if named then return right + 6 end

    -- 兜底：模板变体没有具名字段时，按贴图尺寸找徽标（1.2 的写法）
    if L.name then edge(L.name) end
    local regs = { row:GetRegions() }
    for i = 1, #regs do
        local r = regs[i]
        if type(r) == "table" and r.GetObjectType and r:GetObjectType() == "Texture" then
            local ok, shown = pcall(function() return r:IsShown() end)
            local w, h, l = r:GetWidth(), r:GetHeight(), r:GetLeft()
            if ok and shown and type(w) == "number" and type(h) == "number" and type(l) == "number"
                and h >= 12 and h <= 26 and w >= 10 and w <= 26 then
                local e = l - left + w
                if e > right then right = e end
            end
        end
    end
    return right + 6
end

-- Row extras -----------------------------------------------------------

local function leadBox(row)
    local fs = row.jcLead
    if fs then return fs end
    fs = row:CreateFontString(nil, "OVERLAY", FONT)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    row.jcLead = fs
    return fs
end

local function noteBox(row)
    local fs = row.jcNote
    if fs then return fs end
    fs = row:CreateFontString(nil, "OVERLAY", FONT)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:SetTextColor(1, 1, 1)
    row.jcNote = fs
    return fs
end

-- Shared button skin helper --------------------------------------------

local function framed(b, size)
    b:SetSize(size[1], size[2])

    -- A hot reload hands back the button from the previous copy: the textures are added
    -- only once, so a reused button still needs them.
    if not b.jcBg then
        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetTexture(WHITE)
        bg:SetAllPoints(b)
        bg:SetVertexColor(0.16, 0.14, 0.10, 0.95)
        b.jcBg = bg

        local edge = b:CreateTexture(nil, "BORDER")
        edge:SetTexture(WHITE)
        edge:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
        edge:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
        edge:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
        edge:SetAlpha(0.7)
        b.jcEdge = edge
    end

    local t = b.jcText
    if not t then
        t = b:CreateFontString(nil, "OVERLAY", FONT)
        t:SetAllPoints(b)
        t:SetJustifyH("CENTER")
        t:SetJustifyV("MIDDLE")
        b.jcText = t
    end
    return t
end

-- Row decoration -------------------------------------------------------

-- 行内按钮与让位常量：必须定义在 decorate 之前。decorate 和 run 都要用。
-- 两个按钮各 38×17，以行右中点（RIGHT）下偏 3px 对称居中（原生高亮底框中心比 row 略偏下），
-- 间距 4px；同时为第一行和第三行备注自动让出右侧宽度，避免文字压到按钮。
local BLOCK_BTN = { w = 38, h = 17, right = 4, font = 12 }
local WHISPER_BTN = { w = 38, h = 17, right = 4, font = 12 }
local BTN_CENTER_Y = -3
local BTN_HALF_GAP = 2
local ROW_BTN_ROOM = BLOCK_BTN.w + BLOCK_BTN.right + 6
local LEAD_RIGHT_ROOM = WHISPER_BTN.w + WHISPER_BTN.right + 6

local function decorate(row, r)
    local L = lines(row)
    local lead = leadBox(row)
    local level = r.lead and r.lead.level
    local zone = r.lead and r.lead.zone
    local width = row:GetWidth() or 0

    if L.name and (type(level) == "number" or zone) then
        -- the game's own level text goes: the level is written again beside the name
        if L.level and type(level) == "number" then L.level:Hide() end
        local start = leadStart(row, L)
        local parts = {}
        if type(level) == "number" then parts[#parts + 1] = LEVEL_INK .. level .. "|r" end
        if zone then parts[#parts + 1] = ZONE_INK .. zone .. "|r" end
        lead:ClearAllPoints()
        lead:SetPoint("TOPLEFT", row, "TOPLEFT", start, Y1)
        lead:SetWidth(math.max(40, width - start - 12 - LEAD_RIGHT_ROOM))
        lead:SetText(table.concat(parts, "  " .. DOT_INK .. "·|r  "))
        lead:Show()
    else
        lead:Hide()
        if L.level then L.level:Show() end
    end
    -- 玩法词不再搬位置：玩法筛选已移除，它留在原生原位，窄行时和职责图标挤压的瑕疵也一并消失
end

-- The row's own "屏蔽" button -------------------------------------------
--
-- It is a child of the row, made once per row object (rows are reused and outlive a reload),
-- and run() switches it off in its clean-up pass before each redraw. It sits at the right end
-- of the third line, which belongs to us, and the note's width keeps room for it: nothing the
-- game draws there is covered.

local function blockButton(row)
    local b = row.jcBlockBtn
    if not b then
        b = CreateFrame("Button", nil, row)
        row.jcBlockBtn = b
        local t = framed(b, { BLOCK_BTN.w, BLOCK_BTN.h })
        t:SetText("屏蔽")
        t:SetTextColor(0.74, 0.58, 0.46)
        b.jcEdge:SetAlpha(0.55)

        b:SetScript("OnEnter", function(self)
            self.jcText:SetTextColor(1, 0.88, 0.55)
            self.jcEdge:SetAlpha(1)
            -- 侧锚：上锚会盖住行内容
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("屏蔽这一队", 1, 0.88, 0.55)
            GameTooltip:AddLine("把这个队长加进屏蔽名单，他的队伍不再出现。", 0.84, 0.82, 0.78, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.jcText:SetTextColor(0.74, 0.58, 0.46)
            self.jcEdge:SetAlpha(0.55)
            GameTooltip:Hide()
        end)
        -- One press: the leader of whatever listing this row holds right now. The row is
        -- reused, so the id is read here and not remembered.
        b:SetScript("OnClick", function(self)
            local row = self:GetParent()
            local id = type(row) == "table" and row.resultID or nil
            if type(id) ~= "number" then return end
            local r = P.Data.Result(id)
            local name = type(r) == "table" and type(r.lead) == "table" and r.lead.name or nil
            if type(name) ~= "string" or name == "" then
                P.Say("这一行没有队长名，跳过")
                return
            end
            if P.Block.IsBlocked(name) then
                local done, shown = P.Block.Unblock(name)
                if done then P.Say("已解除屏蔽：" .. tostring(shown)) end
            elseif P.Block.Block(name, r.lead.class, r.lead.level) then
                P.Say("已屏蔽：" .. name .. "（/jclfg 名单 查看）")
            else
                P.Say("已经在名单里：" .. name)
                return
            end
            -- A blocked listing only leaves the list when it is built again; redrawing alone
            -- does nothing.
            P.Changed()
        end)
    end
    -- 尺寸和字号每轮都重设一次：这个按钮是挂在行上的，行跨热载复用，只创建时设一次的话
    -- 改小以后老按钮还是旧尺寸（踩过）。
    b:SetSize(BLOCK_BTN.w, BLOCK_BTN.h)
    do
        local t = b.jcText
        local path = t:GetFont()
        if path then t:SetFont(path, BLOCK_BTN.font, "") end
        t:SetJustifyH("CENTER")
        t:SetJustifyV("MIDDLE")
    end
    b.jcText:SetText("屏蔽")
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", row, "RIGHT", -BLOCK_BTN.right, BTN_CENTER_Y - BTN_HALF_GAP)
    b:Show()
    return b
end

-- The row's own "密语" button -----------------------------------------
-- 与「屏蔽」同一套画法，贴在它左边。点击只打开确认框，不直接发送。

local function whisperButton(row)
    local b = row.jcWhisperBtn
    if not b then
        b = CreateFrame("Button", nil, row)
        row.jcWhisperBtn = b
        local t = framed(b, { WHISPER_BTN.w, WHISPER_BTN.h })
        t:SetText("密语")
        t:SetTextColor(0.90, 0.78, 0.50)
        b.jcEdge:SetAlpha(0.55)
    end
    -- 脚本与点击注册每次都重设：热载后行对象是复用的，一次性的守卫会把旧闭包
    -- （弹旧代确认框）留在按钮上，和新入口叠成两个框；同时确保右键快发正常响应。
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnEnter", function(self)
            self.jcText:SetTextColor(1, 0.88, 0.55)
            self.jcEdge:SetAlpha(1)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("给这一队队长发密语", 1, 0.88, 0.55)
            GameTooltip:AddLine("左键：弹出填好的内容让你确认，不会一点就发出去。", 0.84, 0.82, 0.78, true)
            GameTooltip:AddLine("右键：直接发最近用的一条密语（可先在左键框里选）。", 0.84, 0.82, 0.78, true)
            GameTooltip:AddLine("密语在「过滤 → 密语管理」里增删。", 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.jcText:SetTextColor(0.90, 0.78, 0.50)
            self.jcEdge:SetAlpha(0.55)
            GameTooltip:Hide()
        end)
        -- 行对象是复用的，id 在点击这一刻现取，不记住「这是哪一队」
        b:SetScript("OnClick", function(self, button)
            local parent = self:GetParent()
            local id = type(parent) == "table" and parent.resultID or nil
            if type(id) ~= "number" then return end
            if button == "RightButton" then
                -- 右键：不弹框，直接发当前选中的那条（或最近用的一条）
                H.QuickWhisper(id)
                return
            end
            local target, msg, isDefault = P.Data.PrepareWhisper(id)
            if not target then
                P.Say("这一行拿不到队长名，未发送")
                return
            end
            H.ShowWhisperConfirm(target, msg, isDefault, id)
        end)
    -- 热载会复用行对象，尺寸/字号/位置每轮都重设
    b:SetSize(WHISPER_BTN.w, WHISPER_BTN.h)
    do
        local t = b.jcText
        local path = t:GetFont()
        if path then t:SetFont(path, WHISPER_BTN.font, "") end
        t:SetJustifyH("CENTER")
        t:SetJustifyV("MIDDLE")
    end
    b.jcText:SetText("密语")
    b:ClearAllPoints()
    b:SetPoint("BOTTOMRIGHT", row, "RIGHT", -WHISPER_BTN.right, BTN_CENTER_Y + BTN_HALF_GAP)
    b:Show()
    return b
end

-- 确认框：内容先填好摆在玩家面前，点「发送」才真的发出去 ----------------

local function buildWhisperDialog()
    local name = "jcLFGWhisperConfirm" .. tostring(P.GEN)
    local dlg = _G[name]
    if dlg then
        -- 复用的框可能来自上一段代码（热载前建的），
        -- 补一次尺寸，确保输入框高度与「选择」按钮的定位始终成立。
        if dlg.jcEdit then dlg.jcEdit:SetHeight(56) end
        -- 可见底框也重设一次：它锚确认框，尺寸固定，不随 EditBox 高度变。
        if dlg.jcEditBg then
            dlg.jcEditBg:ClearAllPoints()
            dlg.jcEditBg:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12, -72)
            dlg.jcEditBg:SetSize(356, 56)
        end
        if dlg.jcPick then
            dlg.jcPick:ClearAllPoints()
            dlg.jcPick:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12 + 356 + 4, -85)
        end
        return dlg
    end

    -- 上一代热载留下的确认框收掉，别叠在当前框上
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide
            and value ~= _G[name] and string.find(key, "^jcLFGWhisperConfirm") then
            value:Hide()
        end
    end

    dlg = CreateFrame("Frame", name, UIParent)
    -- 提示文字最长会排到三行；留够高度并把输入框下移，避免文字被输入框盖住。
    dlg:SetSize(438, 190)
    dlg:SetFrameStrata("FULLSCREEN_DIALOG")
    dlg:SetFrameLevel(42)
    dlg:EnableMouse(true)

    local bg = dlg:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetAllPoints(dlg)
    bg:SetVertexColor(0.02, 0.02, 0.03, 1)
    local edges = {
        { "TOPLEFT", "TOPRIGHT" },
        { "BOTTOMLEFT", "BOTTOMRIGHT" },
        { "TOPLEFT", "BOTTOMLEFT" },
        { "TOPRIGHT", "BOTTOMRIGHT" },
    }
    for i = 1, #edges do
        local line = dlg:CreateTexture(nil, "BORDER")
        line:SetTexture(WHITE)
        line:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
        line:SetPoint(edges[i][1], dlg, edges[i][1], 0, 0)
        line:SetPoint(edges[i][2], dlg, edges[i][2], 0, 0)
        if i > 2 then line:SetWidth(1) else line:SetHeight(1) end
    end

    local title = dlg:CreateFontString(nil, "OVERLAY", FONT)
    title:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12, -8)
    title:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -12, -8)
    title:SetJustifyH("LEFT")
    title:SetTextColor(0.86, 0.73, 0.42)
    dlg.jcTitle = title

    local notice = dlg:CreateFontString(nil, "OVERLAY", FONT)
    notice:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12, -28)
    notice:SetWidth(356)
    notice:SetJustifyH("LEFT")
    notice:SetWordWrap(true)
    notice:SetTextColor(0.84, 0.80, 0.70)
    dlg.jcNotice = notice

    local edit = CreateFrame("EditBox", nil, dlg)
    edit:SetSize(356, 56)
    -- EditBox 的 SetSize 不改它自己的高度：建出来是 23.2px，要显式 SetHeight。
    -- 高度不定的话，下面的「选择」按钮就没法稳定对齐（实测能差 16px）。
    edit:SetHeight(56)
    -- 往下挪到 -72：输入框固定 56 高后，贴 -80 会和上面的提示文字重叠 37.6px。
    -- 提示文字两行高 30.4，锚在 -28，底边在 -58.4；这里留 13.6px 间隙。
    edit:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12, -72)
    edit:SetAutoFocus(false)
    edit:SetMultiLine(true)
    edit:SetMaxLetters(200)
    edit:SetFontObject(GameFontNormalSmall)
    edit:SetJustifyH("LEFT")
    edit:SetTextInsets(4, 4, 4, 4)
    -- 输入框的**可见底框**锚确认框，不锚 EditBox 自身。
    -- EditBox 的实际高度会变（曾经实测只有 23.2px），背景跟着它走时
    -- 「选择」按钮就会看着错位。底框固定在确认框上，视觉高度永远 56。
    local eb = edit:CreateTexture(nil, "BACKGROUND")
    eb:SetTexture(WHITE)
    eb:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12, -72)
    eb:SetSize(356, 56)
    eb:SetVertexColor(0.10, 0.09, 0.07, 1)
    dlg.jcEdit = edit
    dlg.jcEditBg = eb

    -- 输入框右侧的下拉：点开列出保存的密语，按最后使用排序
    local pick = CreateFrame("Button", nil, dlg)
    -- 行高与密语管理面板里每条密语一致（Block.lua 的 WROW_H = 30）。
    -- 之前这里 30、菜单行 22，三处不一样，看着就对不齐。
    framed(pick, { 44, WROW_H })
    -- 位置锚【确认框】而不是输入框：
    --   多行 EditBox 的实际高度会随内容变，锚它会跟着漂；
    --   而且一个 frame 设两个锚点时，LEFT 的 Y 偏移会把 BOTTOM 拉平。
    -- 输入框在确认框里的位置是固定的（TOPLEFT 12,-72，高 56），
    -- 它的中心 = dlg 顶 - 72 - 28 = dlg 顶 - 100；按钮高 30，
    -- 按钮【顶边】要落在 dlg 顶 - 100 + 15 = dlg 顶 - 85，
    -- 这样按钮中心才与输入框中心重合（顶边比中心高半个按钮高）。
    pick:SetPoint("TOPLEFT", dlg, "TOPLEFT", 12 + 356 + 4, -85)
    pick.jcText:SetText("选择")
    pick.jcText:SetTextColor(0.90, 0.78, 0.50)
    dlg.jcPick = pick

    local menu = CreateFrame("Frame", name .. "Pick", dlg)
    menu:SetSize(300, 20)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetFrameLevel(45)
    menu:EnableMouse(true)
    local mbg = menu:CreateTexture(nil, "BACKGROUND")
    mbg:SetTexture(WHITE)
    mbg:SetAllPoints(menu)
    mbg:SetVertexColor(0.03, 0.03, 0.04, 1)
    local medge = menu:CreateTexture(nil, "BORDER")
    medge:SetTexture(WHITE)
    medge:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    medge:SetPoint("TOPLEFT", menu, "TOPLEFT", 0, 0)
    medge:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", 0, 0)
    medge:SetAlpha(0.6)
    menu.rows = {}
    menu:Hide()
    dlg.jcPickMenu = menu

    pick:SetScript("OnClick", function()
        if menu:IsShown() then menu:Hide() return end
        local list = P.Data.WhisperList()
        if #list == 0 then
            P.Say("还没有保存的密语，先在「过滤 → 密语管理」里加一条")
            return
        end
        for i = 1, #list do
            local row = menu.rows[i]
            if not row then
                row = CreateFrame("Button", nil, menu)
                row:SetHeight(WROW_H)
                local hi = row:CreateTexture(nil, "BACKGROUND")
                hi:SetAllPoints(row)
                hi:SetColorTexture(1, 1, 1, 0.06)
                row.jcHi = hi
                local t = row:CreateFontString(nil, "OVERLAY", FONT)
                t:SetPoint("LEFT", row, "LEFT", 6, 0)
                t:SetJustifyH("LEFT")
                t:SetWordWrap(false)
                t:SetTextColor(0.90, 0.86, 0.74)
                row.jcText = t
                row:SetScript("OnEnter", function(self) self.jcHi:Show() end)
                row:SetScript("OnLeave", function(self) self.jcHi:Hide() end)
                menu.rows[i] = row
            end
            row:SetPoint("TOPLEFT", menu, "TOPLEFT", 0, -(i - 1) * WROW_H)
            row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", 0, -(i - 1) * WROW_H)
            local entry = list[i]
            row.jcText:SetText(i .. ". " .. entry.text)
            row.jcText:SetTextColor(0.90, 0.86, 0.74)
            row.jcText:SetWidth(290)
            row:SetScript("OnClick", function()
                local r = P.Data.Result(dlg.jcResultID)
                local msg = r and P.Data.RenderWhisper(entry.text, r) or entry.text
                dlg.jcEdit:SetText(msg)
                dlg.jcSelected = entry.text -- 记住模板原文，右键快发用它
                H.jcQuickTemplate = entry.text
                P.Data.WhisperUse(entry.text)
                menu:Hide()
            end)
            row:Show()
        end
        for i = #list + 1, #menu.rows do menu.rows[i]:Hide() end
        menu:SetHeight(#list * WROW_H + 2)
        menu:ClearAllPoints()
        menu:SetPoint("TOPRIGHT", pick, "BOTTOMRIGHT", 0, -2)
        menu:Show()
    end)

    local send = CreateFrame("Button", nil, dlg)
    framed(send, { 70, 16 })
    send:SetPoint("BOTTOMLEFT", dlg, "BOTTOMLEFT", 12, 10)
    -- 手柄适配要拿这两个按钮做焦点落点（Gamepad.lua），存个句柄
    dlg.jcSend = send
    send.jcText:SetText("发送")
    send.jcText:SetTextColor(0.90, 0.78, 0.50)
    send:SetScript("OnClick", function()
        local text = dlg.jcEdit:GetText() or ""
        local ok, err = P.Data.SendWhisper(dlg.jcTarget, text)
        if ok then
            -- 用选中的模板原文记账；没选过就从编辑框内容里找匹配的模板
            P.Data.WhisperUse(dlg.jcSelected or text)
        else
            P.Say("密语没发出去：" .. tostring(err))
        end
        dlg:Hide()
    end)

    local cancel = CreateFrame("Button", nil, dlg)
    framed(cancel, { 70, 16 })
    cancel:SetPoint("BOTTOMRIGHT", dlg, "BOTTOMRIGHT", -12, 10)
    dlg.jcCancel = cancel
    cancel.jcText:SetText("取消")
    cancel.jcText:SetTextColor(0.80, 0.76, 0.62)
    cancel:SetScript("OnClick", function() dlg:Hide() end)

    local listed = false
    for i = 1, #UISpecialFrames do
        if UISpecialFrames[i] == name then listed = true break end
    end
    if not listed then table.insert(UISpecialFrames, name) end
    _G[name] = dlg
    return dlg
end

function H.ShowWhisperConfirm(target, msg, isDefault, resultID)
    if type(target) ~= "string" or target == "" or type(msg) ~= "string" or msg == "" then
        P.Say("密语内容或目标名为空，未发送")
        return
    end
    local dlg = buildWhisperDialog()
    -- 热载会换代（GEN 变化），旧代确认框可能还留在屏幕上；任何入口打开前
    -- 都把其它代的确认框收掉，保证屏幕上永远只有这一个框、内容不会停在旧目标。
    local dlgName = "jcLFGWhisperConfirm" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and string.find(key, "^jcLFGWhisperConfirm%d+$")
            and value ~= dlg and type(value) == "table" and type(value.Hide) == "function" then
            value:Hide()
        end
    end
    dlg.jcTarget = target
    dlg.jcResultID = resultID
    dlg.jcSelected = nil
    dlg.jcTitle:SetText("发送密语给 " .. target)
    dlg.jcNotice:SetText(isDefault
        and "注意：你还没设置密语模板，下面是默认内容（在「过滤 → 密语管理」可改）。\n密语对方可见，确认后再发。"
        or "密语对方可见；发送前可以改下面的内容，确认后再发。")
    dlg.jcEdit:SetText(msg)
    if dlg.jcPickMenu then dlg.jcPickMenu:Hide() end
    dlg:ClearAllPoints()
    dlg:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    dlg:Show()
end

-- 右键快发：用当前选中的模板原文，没选过就用最近用的一条；渲染后直接发，不弹框
function H.QuickWhisper(id)
    local target, msg = P.Data.PrepareWhisper(id, H.jcQuickTemplate or nil)
    if not target or not msg then
        P.Say("这一行拿不到队长名或密语内容，未发送")
        return
    end
    local ok, err = P.Data.SendWhisper(target, msg)
    if not ok then
        P.Say("密语没发出去：" .. tostring(err))
        return
    end
    P.Data.WhisperUse(H.jcQuickTemplate or P.Data.WhisperLast())
    P.Say("已直接发出密语给 " .. target)
end

local function run(f)
    local holder = holderOf(f)
    local rows = collectRows(holder)

    -- rows keep their children across a reload: anything an older build put on them is
    -- switched off here, including on rows that are currently unpositioned
    if holder then
        local kids = { holder:GetChildren() }
        for i = 1, #kids do
            local row = kids[i]
            if row.jcInfo then row.jcInfo:Hide() end
            if row.jcBlock then row.jcBlock:Hide() end
            if row.jcBlockBtn then row.jcBlockBtn:Hide() end
            if row.jcWhisperBtn then row.jcWhisperBtn:Hide() end
            local regs = { row:GetRegions() }
            for j = 1, #regs do
                local g = regs[j]
                if type(g) == "table" and g.GetText and g:IsShown() and g ~= row.jcNote then
                    local ok, text = pcall(function() return g:GetText() end)
                    if ok and type(text) == "string" and not P.IsSecret(text)
                        and string.find(text, "|cff9d9d9d%d", 1) and string.find(text, "·") then
                        g:Hide()
                    end
                end
            end
        end
    end

    for i = 1, #rows do
        local row = rows[i]
        local id = row.resultID
        -- 聊天受限时 resultID 也可能是机密值：type() 仍返回 "number"，后面拿它当表 key 会报错。
        -- 这种行一律不碰（本来就让路给原生），别在皮肤这一层再炸一次。
        local usable = type(id) == "number" and not P.IsSecret(id)
        if usable and row.HookScript and not row.jcHover then
            -- one hook per row object; rows outlive a reload, so the flag does too
            row.jcHover = true
            row:HookScript("OnEnter", function(self) H.NoteHover(self) end)
        end
        if usable then
            if not row:IsShown() then row:Show() end
            local r = P.Data.Result(id)
            local note = noteBox(row)
            -- 原生每次刷新都会把玩法词重新显示出来，这里每轮再收一次（只收不搬）
            local L = row.jcLines
            if L and L.style and L.style:IsShown() then L.style:Hide() end
            if r then
                decorate(row, r)
                blockButton(row)
                whisperButton(row)
                if type(r.note) == "string" then
                    note:ClearAllPoints()
                    note:SetPoint("TOPLEFT", row, "TOPLEFT", COL, Y3)
                    -- 两个行内按钮都要让位；SetWordWrap(false) + 限宽 = 裁切，不会画到按钮上
                    note:SetWidth(math.max(60, (row:GetWidth() or 0) - COL - 12 - ROW_BTN_ROOM))
                    note:SetText(r.note)
                    note:Show()
                    -- 原生备注让位：同一段文字，我们这条占满整行（不让位就会重影）
                    if L and L.comment and L.comment:IsShown() then L.comment:Hide() end
                else
                    note:SetText("")
                    note:Hide()
                end
                row:SetAlpha(1)
            else
                note:SetText("")
                note:Hide()
                if row.jcBlockBtn then row.jcBlockBtn:Hide() end
                if row.jcWhisperBtn then row.jcWhisperBtn:Hide() end
            end
        end
    end
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
end

function H.Apply()
    if applying then return end
    local f = browse()
    if not f or not f:IsShown() then return end
    -- 上次判不准（还没结果）：这次现场再看一眼 —— 玩家搜过一次之后 UI 要立刻出现，
    -- 不能等下一个 LFG 事件（那时可能一个事件都不来了）。
    if secretState == "unknown" then mustYield(true) end
    -- 判不准（或玩家开了兼容模式）就当受限：包装、重建、行内装饰三样一样都不做。
    if safeMode() or mustYield() then
        if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
        return
    end
    -- 槽位是原生（或上一轮让路交还的）才重新包装；已经是本代闭包就什么都不做。
    -- 带代际判断：热载后槽位里是上一代的闭包，必须重包，否则旧代码会一直跑。
    if f.UpdateResultList ~= st(f).wrapped or st(f).wrapGen ~= P.GEN then
        H.WrapBuild(f)
        H.Rebuild()
    end
    applying = true
    local ok, err = pcall(run, f)
    applying = false
    if not ok then P.Say(tostring(err)) end
end

function H.Schedule()
    if queued then return end
    queued = true
    if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then
        queued = false
        return
    end
    C_Timer.After(0, function()
        queued = false
        H.Apply()
    end)
end

local function selectedResultID(f)
    local sb = type(f) == "table" and f.selectionBehavior or nil
    if type(sb) ~= "table" or type(sb.GetFirstSelectedElementData) ~= "function" then return nil end
    local ok, node = pcall(sb.GetFirstSelectedElementData, sb)
    if not ok or type(node) ~= "table" then return nil end
    local data = (type(node.GetData) == "function") and node:GetData() or node.data
    local id = type(data) == "table" and data.resultID or nil
    if type(id) == "number" and not P.IsSecret(id) then return id end
    return nil
end

local function restoreSelectedID(f, id)
    if type(id) ~= "number" or type(f) ~= "table" then return end
    if selectedResultID(f) == id then return end
    local sb = f.selectionBehavior
    if type(sb) ~= "table" or type(sb.SelectElementDataByPredicate) ~= "function" then return end
    pcall(sb.SelectElementDataByPredicate, sb, function(node)
        if type(node) ~= "table" then return false end
        local data = (type(node.GetData) == "function") and node:GetData() or node.data
        return type(data) == "table" and data.resultID == id
    end)
end

-- The list is filtered while the game builds it, so a changed condition only shows once
-- the build runs again. This is the game's own refresh, without asking the server.
function H.Rebuild()
    local f = browse()
    if not f or applying or type(f.UpdateResultList) ~= "function" then return end
    -- 受限才跳过重建；判不准照样让原生建（否则列表空白、一直「刷新中」）。
    local state = secretProbe(true)
    if safeMode() or state == "restricted" then
        if st(f).original then f.UpdateResultList = st(f).original end
        st(f).wrapped = nil
        return
    end
    local sel = (state == "clean") and selectedResultID(f) or nil
    pcall(f.UpdateResultList, f)
    if sel then
        local stats = st(f).dropStats
        local dropped = type(stats) == "table" and type(stats.seen) == "table" and stats.seen[sel] == true
        if not dropped then restoreSelectedID(f, sel) end
    end
    H.Schedule()
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0.08, function() H.Apply() end)
    end
end

-- The filter itself ----------------------------------------------------

-- While the frame builds its list it asks the game for the results; answering with the
-- ones that pass is the only filtering that leaves the scroll box untouched, because the
-- game never binds a row for a listing that is not in the list.
-- 构建路径里的观察点只有这一个，而且只在确认干净之后才挂（受限账号里连 post-hook 都不挂）。
local infoHooked = false
local function ensureHooks(f)
    if not infoHooked and type(C_LFGList) == "table" and type(C_LFGList.GetSearchResultInfo) == "function" then
        infoHooked = true
        hooksecurefunc(C_LFGList, "GetSearchResultInfo", function()
            if applying then return end
            H.Schedule()
        end)
    end
end

-- 面板开合：**不再往暴雪帧挂 OnShow/OnHide** —— 那正是报错的成因（见文件头根因①）。
-- 改成插件自己的 0.5 秒观察：只读 IsShown()，不往暴雪帧写任何东西，也不可能进构建。
-- 顺带把原来那句「重建会闪一下 Hide，别在这时收面板」的顾虑一并消掉：
-- 这里看的是「真的关上了」，闪一下不会被当成关闭（下一拍又开了）。
local watched = setmetatable({}, { __mode = "k" })
local function watchFrame(f)
    if watched[f] then return end
    watched[f] = true
    if type(C_Timer) ~= "table" or type(C_Timer.NewTicker) ~= "function" then return end
    local was = f:IsShown()
    local gen = P.GEN
    C_Timer.NewTicker(0.5, function()
        -- 热载后上一代的观察者自动退休（否则每热载一次就多一个，还会跑旧代码）
        if gen ~= _G.EnhancedjcLFGGen then return end
        if not f.IsShown then return end
        local now = f:IsShown()
        if now == was then return end
        was = now
        if now then
            H.Schedule()
            return
        end
        if P.Bar and P.Bar.CloseMenu then P.Bar.CloseMenu() end
        if P.FilterMenu and P.FilterMenu.Hide then P.FilterMenu.Hide() end
        if P.Block and type(P.Block.panel) == "table" and P.Block.panel:IsShown() then P.Block.panel:Hide() end
        local w = P.WhisperUI and P.WhisperUI.panel
        if w and w:IsShown() then w:Hide() end
    end)
end

local function sortTrackValue(sort, r)
    if type(r) ~= "table" then return nil end
    if sort == "level" then
        local v = type(r.lead) == "table" and P.Plain(r.lead.level) or nil
        return type(v) == "number" and v or nil
    elseif sort == "size" then
        local v = P.Plain(r.members)
        return type(v) == "number" and v or nil
    elseif sort == "newest" then
        local age = P.Plain(r.age)
        if type(age) ~= "number" then return nil end
        return (GetTime and GetTime() or 0) - age
    end
    return nil
end

local function sortValueChanged(sort, oldVal, newVal)
    if oldVal == nil and newVal == nil then return false end
    if oldVal == nil or newVal == nil then return true end
    if sort == "newest" then
        return math.abs(newVal - oldVal) > 3
    end
    return newVal ~= oldVal
end

function H.WrapBuild(f)
    local original = st(f).original or f.UpdateResultList
    if type(original) ~= "function" then return end
    -- 兼容模式：一律不碰暴雪槽位（玩家自己在 /jclfg 兼容 里开的）
    if safeMode() then
        if type(st(f).original) == "function" and f.UpdateResultList ~= st(f).original then
            f.UpdateResultList = st(f).original
        end
        st(f).wrapped = nil
        return
    end
    -- 受限（或判不准）：连包装都不做，frame 上一个字段都不写（写即 taint，之后暴雪自己读它也算带菌）。
    -- 若上一轮热载在槽位上留的是我们的旧闭包，顺手把原生还回去，别让旧代码继续被调。
    if mustYield(true) then
        if type(st(f).original) == "function" and f.UpdateResultList ~= st(f).original then
            f.UpdateResultList = st(f).original
        end
        st(f).wrapped = nil
        return
    end
    st(f).original = original
    local wrapped = function(self, ...)
        -- 交还的两种情形必须分开处理（2026-12-06 下午的反馈就是混在一起才出的）：
        --   restricted：看得到机密值 —— 一次都不调（调了必炸，见 secretProbe 注释）；
        --   unknown   ：只是没探到（列表还没结果 / 读不出）—— **照样让原生把列表建出来**。
        -- 以前两种都直接 return，等于「不构建」：列表空白、一直「刷新中」，玩家只能 reload。
        -- 建列表永远比不建好：0~1 条时根本没有比较，机密值也不会被碰。
        local state = secretProbe(true)
        if safeMode() or state == "restricted" then
            f.UpdateResultList = original
            st(f).wrapped = nil
            if safeMode() then return end
            return
        end
        if state ~= "clean" then return original(self, ...) end
        if applying then return original(self, ...) end
        if P.Filter.ActiveCount() == 0 and P.Block.Count() == 0 then
            st(self).dropped = 0
            st(self).dropStats = P.Filter.NewStats()
            return original(self, ...)
        end

        local api = C_LFGList
        local real = api.GetFilteredSearchResults
        if type(real) ~= "function" then return original(self, ...) end

        local stats = P.Filter.NewStats()
        api.GetFilteredSearchResults = function(...)
            local ok, count, ids = pcall(real, ...)
            if not ok or type(ids) ~= "table" then return count, ids end
            local kept = {}
            for i = 1, #ids do
                local r = P.Data.Result(ids[i])
                if not (r and P.Filter.CountResult(stats, r)) then
                    kept[#kept + 1] = ids[i]
                end
            end
            -- 排序：原生顺序之外，按等级/人数/发布时间重排（只动我们交出去的这份表）
            local sort = P.Filter.Settings().sort
            if sort and sort ~= "native" then
                stats.sortMode = sort
                stats.sortKeys = {}
                for i = 1, #kept do
                    local id = kept[i]
                    if type(id) == "number" and not P.IsSecret(id) then
                        local r = P.Data.Result(id)
                        stats.sortKeys[id] = sortTrackValue(sort, r)
                    end
                end
            else
                stats.sortMode = nil
                stats.sortKeys = nil
            end
            if sort and sort ~= "native" and #kept > 1 then
                local rows = {}
                for i = 1, #kept do
                    local r = P.Data.Result(kept[i])
                    local v
                    if sort == "level" then
                        v = r and type(r.lead) == "table" and P.Plain(r.lead.level)
                    elseif sort == "size" then
                        v = r and P.Plain(r.members)
                    elseif sort == "newest" then
                        v = r and P.Plain(r.age)
                    end
                    if type(v) ~= "number" then v = nil end
                    rows[i] = { id = kept[i], key = v, i = i }
                end
                table.sort(rows, function(a, b)
                    if sort == "newest" then
                        -- age 越小越新
                        if a.key == b.key then return a.i < b.i end
                        if a.key == nil then return false end
                        if b.key == nil then return true end
                        return a.key < b.key
                    end
                    -- 等级/人数：大的在前
                    if a.key == b.key then return a.i < b.i end
                    if a.key == nil then return false end
                    if b.key == nil then return true end
                    return a.key > b.key
                end)
                local out = {}
                for i = 1, #rows do out[i] = rows[i].id end
                kept = out
            end
            return #kept, kept
        end

        applying = true
        local ok, err = pcall(original, self, ...)
        api.GetFilteredSearchResults = real
        applying = false
        st(self).dropStats = ok and stats or P.Filter.NewStats()
        st(self).dropped = st(self).dropStats.total
        if not ok then
            -- 兜底：探测也可能漏判。只要错误是机密值/taint 这一类，就当场让路、本轮不再重抛 ——
            -- 把错误窗口甩给玩家比少刷一次列表更糟。其他错误照旧抛，不能被这条盖住。
            if type(err) == "string"
                and (string.find(err, "secret", 1, true) or string.find(err, "tainted", 1, true)) then
                -- 锁成受限：下一次探测直接返回 restricted，别每轮都撞一次再吞一次
                secretState, secretAt = "restricted", (GetTime and GetTime() or 0)
                f.UpdateResultList = original
                st(f).wrapped = nil
                return
            end
            error(err, 0)
        end
        H.Schedule()
    end
    f.UpdateResultList = wrapped
    st(f).wrapped = wrapped
    st(f).wrapGen = P.GEN
    ensureHooks(f)
end

-- Hooks ----------------------------------------------------------------

function H.Install()
    local f = browse()
    if not f then return false end
    -- hook 注册只能做一次（重复 hooksecurefunc 会让列表重建跑多遍），
    -- 但按钮皮肤/脚本的重建必须每次都做：热载后按钮对象是复用的，
    -- 上面留下的旧代闭包（比如只认旧皮肤结构的那份）不会自动更新，
    -- 外观就会停在上一版的样子。
    local firstInstall = not ready
    ready = true

    if firstInstall then
    H.WrapBuild(f)
    -- 面板开合改由插件自己的 ticker 观察（不往暴雪帧挂脚本，见 watchFrame 的注释）。
    -- 这一句与机密值无关，任何账号都要跑。
    watchFrame(f)

    -- 1.3.3：GetSearchResultInfo 的 post-hook 在 H.WrapBuild → ensureHooks 里，
    -- 只在「确认干净」之后挂；OnShow/OnHide 已经整个撤掉，换成 watchFrame。

    -- anything left hidden by an older build goes back
    -- 受限（或判不准）时连这一下都不做：Show() 也是往暴雪的行里写，让路就让干净。
    if not mustYield() then
        local rows = collectRows(holderOf(f))
        for i = 1, #rows do if not rows[i]:IsShown() then rows[i]:Show() end end
    end

    -- the top bar: three switches, then the filter button
    -- the top bar: two rows in the native gap above the list (P.Bar decides; falls back to one row)
    if P.Bar and P.Bar.Build then P.Bar.Build(f) end

    local function onListingOrGroupChange()
        local frame = browse()
        if not frame or not frame:IsShown() or safeMode() then return end
        local s = P.Filter and P.Filter.Settings and P.Filter.Settings()
        if s and (s.wantTank or s.wantHealer or s.wantDps) then
            H.Rebuild()
        end
    end

    local rebuildQueued = false
    local function scheduleRebuild()
        if rebuildQueued then return end
        local frame = browse()
        if not frame or not frame:IsShown() or safeMode() then return end
        if P.Filter.ActiveCount() == 0 and P.Block.Count() == 0 then return end
        rebuildQueued = true
        if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then
            rebuildQueued = false
            H.Rebuild()
            return
        end
        local gen = P.GEN
        C_Timer.After(0.15, function()
            rebuildQueued = false
            if gen ~= _G.EnhancedjcLFGGen then return end
            local cur = browse()
            if not cur or not cur:IsShown() or safeMode() then return end
            if P.Filter.ActiveCount() == 0 and P.Block.Count() == 0 then return end
            H.Rebuild()
        end)
    end

    local function handleResultUpdate(frame, id)
        if type(id) ~= "number" or P.IsSecret(id) then return false end
        local stats = st(frame).dropStats
        if type(stats) ~= "table" or type(stats.seen) ~= "table" then return false end
        if stats.seen[id] == nil then return false end

        local r = P.Data.Result(id)
        local visChanged = P.Filter.UpdateStat(stats, id, r)
        st(frame).dropped = stats.total
        if visChanged then return true end

        -- 仍可见且启用了自定义排序时，检查当前排序字段是否发生变化
        if r and stats.seen[id] == false then
            local sort = P.Filter.Settings().sort
            if sort and sort ~= "native" then
                if stats.sortMode ~= sort or type(stats.sortKeys) ~= "table" then
                    return true
                end
                local newVal = sortTrackValue(sort, r)
                local oldVal = stats.sortKeys[id]
                if sortValueChanged(sort, oldVal, newVal) then
                    stats.sortKeys[id] = newVal
                    return true
                end
            end
        end
        return false
    end

    for _, event in ipairs({ "LFG_LIST_SEARCH_RESULTS_RECEIVED", "LFG_LIST_SEARCH_RESULT_UPDATED",
        "LFG_LIST_ACTIVE_ENTRY_UPDATE", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD" }) do
        P.On(event, function(_, arg1)
            if event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
                P.Data.Forget(arg1)
                H.Schedule()
                local frame = browse()
                if frame and frame:IsShown() and not safeMode() and not mustYield()
                    and (P.Filter.ActiveCount() > 0 or P.Block.Count() > 0)
                    and handleResultUpdate(frame, arg1) then
                    scheduleRebuild()
                end
            else
                P.Data.Forget()
                H.Schedule()
                if event == "LFG_LIST_ACTIVE_ENTRY_UPDATE" or event == "GROUP_ROSTER_UPDATE" then
                    onListingOrGroupChange()
                end
            end
        end)
    end
    end -- firstInstall

    -- 左下「发送信息」旁边的「一键密语」：功能同行内密语按钮（左键弹确认）
    -- 原生皮肤完整时照搬三段纹理，被美化插件剥皮时自动回退自绘底框；
    -- 整段包在 pcall 中，避免任何极端外观修改影响插件核心事件与筛选功能。
    local anchor = _G.LFGBrowseFrameSendMessageButton
    if type(anchor) == "table" then
        pcall(function()
            local nb = st(f).bottom
            if not nb then
                nb = CreateFrame("Button", nil, f)
                st(f).bottom = nb
            end
            nb:SetSize(anchor:GetSize())
            local NATIVE_SKIN_VERSION = 7
            local skinKey = NATIVE_SKIN_VERSION .. ":" .. tostring(P.GEN)
            if nb.jcSkinKey ~= skinKey then
                -- 旧版自绘皮肤（framed）留下的纹理收掉，别和原生的叠在一起
                if nb.jcBg then nb.jcBg:Hide() end
                if nb.jcEdge then nb.jcEdge:Hide() end
                -- 上一代容器整体隐藏（不清对象，只是不再显示）
                if nb.jcSkin then nb.jcSkin:Hide() end
                -- 清掉更早几代直接挂在按钮上的旧 FontString。
                for _, r in ipairs({ nb:GetRegions() }) do
                    if r:GetObjectType() == "FontString" then
                        r:Hide()
                        r:SetParent(nil)
                    end
                end
                -- 新容器：贴图与文字都归它管
                local skin = CreateFrame("Frame", nil, nb)
                skin:SetSize(anchor:GetSize())
                skin:SetPoint("CENTER", nb, "CENTER", 0, 0)
                skin:EnableMouse(false)
                skin:SetFrameStrata("HIGH")
                skin:SetFrameLevel((nb:GetFrameLevel() or 1) + 5)
                nb.jcSkin = skin

                -- 原样搬运原生按钮的三段 BACKGROUND（左/中/右），缺失或无贴图则返回 nil。
                local function copySeg(src)
                    if type(src) ~= "table" or type(src.GetTexture) ~= "function" then return nil end
                    local tex = src:GetTexture()
                    if tex == nil then return nil end
                    local t = skin:CreateTexture(nil, "BACKGROUND")
                    t:SetTexture(tex)
                    if type(src.GetTexCoord) == "function" then
                        local okC, l, tt, r2, b, x1, x2, y1, y2 = pcall(src.GetTexCoord, src)
                        if okC and type(l) == "number" then
                            t:SetTexCoord(l, tt, r2, b, x1, x2, y1, y2)
                        end
                    end
                    if type(src.GetSize) == "function" then
                        local okS, w, h = pcall(src.GetSize, src)
                        if okS and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
                            t:SetSize(w, h)
                        end
                    end
                    return t
                end
                local L = copySeg(anchor.Left)
                local M = copySeg(anchor.Middle)
                local R = copySeg(anchor.Right)
                if L and M and R then
                    L:SetPoint("TOPLEFT", skin, "TOPLEFT", 0, 0)
                    L:SetPoint("BOTTOMLEFT", skin, "BOTTOMLEFT", 0, 0)
                    R:SetPoint("TOPRIGHT", skin, "TOPRIGHT", 0, 0)
                    R:SetPoint("BOTTOMRIGHT", skin, "BOTTOMRIGHT", 0, 0)
                    M:SetPoint("TOPLEFT", L, "TOPRIGHT", 0, 0)
                    M:SetPoint("BOTTOMRIGHT", R, "BOTTOMLEFT", 0, 0)
                    nb.jcNativeSegs = { L, M, R }
                else
                    if L then L:Hide() end
                    if M then M:Hide() end
                    if R then R:Hide() end
                    nb.jcNativeSegs = nil
                end
                nb.jcSkinTextures = nb.jcNativeSegs

                -- 轻量自绘回退底框（默认隐藏；当原生按钮被美化插件剥皮时自动显示）
                local fbBg = skin:CreateTexture(nil, "BACKGROUND")
                fbBg:SetTexture(WHITE)
                fbBg:SetAllPoints(skin)
                fbBg:Hide()
                local function makeEdge(p1, r1, p2, r2, w, h)
                    local line = skin:CreateTexture(nil, "BORDER")
                    line:SetTexture(WHITE)
                    line:SetPoint(p1, skin, r1, 0, 0)
                    line:SetPoint(p2, skin, r2, 0, 0)
                    if w then line:SetWidth(w) end
                    if h then line:SetHeight(h) end
                    line:Hide()
                    return line
                end
                nb.jcFallback = {
                    bg = fbBg,
                    lines = {
                        makeEdge("TOPLEFT", "TOPLEFT", "TOPRIGHT", "TOPRIGHT", nil, 1),
                        makeEdge("BOTTOMLEFT", "BOTTOMLEFT", "BOTTOMRIGHT", "BOTTOMRIGHT", nil, 1),
                        makeEdge("TOPLEFT", "TOPLEFT", "BOTTOMLEFT", "BOTTOMLEFT", 1, nil),
                        makeEdge("TOPRIGHT", "TOPRIGHT", "BOTTOMRIGHT", "BOTTOMRIGHT", 1, nil),
                    },
                }

                -- 高亮纹理：贴图 -> Atlas -> 轻量纯色三级回退，绝不传 nil 给 SetHighlightTexture
                local hl = type(anchor.GetHighlightTexture) == "function" and anchor:GetHighlightTexture() or nil
                local hlDone = false
                local hlTex = hl and type(hl.GetTexture) == "function" and hl:GetTexture() or nil
                if hlTex ~= nil then
                    local ok = pcall(nb.SetHighlightTexture, nb, hlTex)
                    if ok then
                        local ht = nb:GetHighlightTexture()
                        if ht and type(hl.GetTexCoord) == "function" then
                            local okC, l, tt, r2, b, x1, x2, y1, y2 = pcall(hl.GetTexCoord, hl)
                            if okC and type(l) == "number" then
                                pcall(ht.SetTexCoord, ht, l, tt, r2, b, x1, x2, y1, y2)
                            end
                        end
                        hlDone = true
                    end
                end
                if not hlDone and hl and type(hl.GetAtlas) == "function" then
                    local okA, atlas = pcall(hl.GetAtlas, hl)
                    if okA and type(atlas) == "string" and atlas ~= "" then
                        pcall(nb.SetHighlightTexture, nb, WHITE, "ADD")
                        local ht = nb:GetHighlightTexture()
                        if ht and type(ht.SetAtlas) == "function" and pcall(ht.SetAtlas, ht, atlas) then
                            hlDone = true
                        end
                    end
                end
                if not hlDone then
                    pcall(nb.SetHighlightTexture, nb, WHITE, "ADD")
                    local ht = nb:GetHighlightTexture()
                    if ht then
                        ht:SetAllPoints(nb)
                        ht:SetVertexColor(1, 0.92, 0.72, 0.18)
                    end
                end

                -- 文字也在容器里，继承当前客户端字体
                local t = skin:CreateFontString(nil, "ARTWORK", "GameFontNormal")
                t:SetPoint("CENTER", skin, "CENTER", 0, 0)
                t:SetText("一键密语")
                local fontPath = t:GetFont()
                if fontPath then
                    t:SetFont(fontPath, 15, "")
                else
                    t:SetFont("Fonts\\ARKai_T.ttf", 15, "")
                end
                nb.jcText = t
                nb.jcNativeTextObj = t
                nb.jcSkinKey = skinKey
            end
            nb:ClearAllPoints()
            nb:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
            -- 启用状态与皮肤呈现跟随原生「发送信息」（0.15 秒节流，避免每帧冗余查询）：
            -- 原生三段贴图存在且可见时照搬，被换肤插件剥皮或隐藏时自动切换自绘底框。
            local syncAcc = 0.15
            nb:SetScript("OnUpdate", function(self, elapsed)
                syncAcc = syncAcc + (elapsed or 0)
                if syncAcc < 0.15 then return end
                syncAcc = 0
                local want = false
                if type(anchor.IsEnabled) == "function" then
                    local ok, en = pcall(anchor.IsEnabled, anchor)
                    want = ok and en == true
                end
                if want then self:Enable() else self:Disable() end

                local leftObj = anchor.Left
                local src = type(leftObj) == "table" and type(leftObj.GetTexture) == "function" and leftObj:GetTexture() or nil
                local leftShown = type(leftObj) == "table" and (type(leftObj.IsShown) ~= "function" or leftObj:IsShown() ~= false)
                local useNative = (src ~= nil) and leftShown and type(self.jcNativeSegs) == "table"

                if useNative then
                    for _, r in ipairs(self.jcNativeSegs) do
                        if r then
                            r:Show()
                            if r:GetTexture() ~= src then r:SetTexture(src) end
                            r:SetVertexColor(1, 1, 1)
                        end
                    end
                    local fb = self.jcFallback
                    if fb then
                        fb.bg:Hide()
                        for _, line in ipairs(fb.lines) do line:Hide() end
                    end
                else
                    if type(self.jcNativeSegs) == "table" then
                        for _, r in ipairs(self.jcNativeSegs) do
                            if r then r:Hide() end
                        end
                    end
                    local fb = self.jcFallback
                    if fb then
                        if want then
                            fb.bg:SetVertexColor(0.38, 0.08, 0.08, 0.92)
                            for _, line in ipairs(fb.lines) do
                                line:SetVertexColor(0.62, 0.50, 0.28, 0.90)
                                line:Show()
                            end
                        else
                            fb.bg:SetVertexColor(0.16, 0.16, 0.16, 0.90)
                            for _, line in ipairs(fb.lines) do
                                line:SetVertexColor(0.35, 0.35, 0.35, 0.80)
                                line:Show()
                            end
                        end
                        fb.bg:Show()
                    end
                end

                -- 文字跟着原生走：启用金色、禁用灰色
                local txt = self.jcText
                if txt then
                    if want then
                        txt:SetTextColor(1, 0.82, 0)
                    else
                        txt:SetTextColor(0.5, 0.5, 0.5)
                    end
                end
            end)
            -- 脚本与点击注册每次安装都重设：热载换代后按钮对象是复用的，且需同时响应左右键
            nb:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            nb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:AddLine("一键密语", 1, 0.88, 0.55)
                GameTooltip:AddLine("左键：给当前选中的那一队队长发密语，先弹确认。", 0.84, 0.82, 0.78, true)
                GameTooltip:AddLine("右键：直接发最近用的一条密语，不弹确认。", 0.84, 0.82, 0.78, true)
                GameTooltip:Show()
            end)
            nb:SetScript("OnLeave", function(self) GameTooltip:Hide() end)
            nb:SetScript("OnClick", function(self, button)
                local frame = browse()
                local sb = frame and frame.selectionBehavior
                local node = sb and type(sb.GetFirstSelectedElementData) == "function"
                    and sb:GetFirstSelectedElementData() or nil
                local data = node and (type(node.GetData) == "function" and node:GetData() or node.data) or nil
                local id = type(data) == "table" and data.resultID or nil
                if type(id) ~= "number" then
                    P.Say("先点选一行队伍，再点「一键密语」")
                    return
                end
                if button == "RightButton" then
                    H.QuickWhisper(id)
                    return
                end
                local target, msg, isDefault = P.Data.PrepareWhisper(id)
                if not target then
                    P.Say("这一行拿不到队长名，未发送")
                    return
                end
                H.ShowWhisperConfirm(target, msg, isDefault, id)
            end)
            nb:Show()
        end)
    end
    return true
end

P.On("ADDON_LOADED", function(_, name)
    if name == "Blizzard_GroupFinder_VanillaStyle" then
        P.Hooks.Install()
        P.Hooks.Schedule()
    end
end)

P.On("PLAYER_LOGIN", function()
    if P.Hooks.Install() then P.Hooks.Schedule() end
end)

function H.DropStats()
    local gp = P.Gamepad and P.Gamepad.DropStats and P.Gamepad.DropStats()
    if gp then return gp, nil end
    if safeMode() then return nil, "safe" end
    local state = secretProbe()
    if state == "restricted" then return nil, "restricted" end
    local f = browse()
    if not f or state ~= "clean" then return P.Filter.NewStats(), nil end
    return st(f).dropStats or P.Filter.NewStats(), nil
end

function H.DroppedCount()
    local stats = H.DropStats()
    return stats and stats.total or 0
end

-- 诊断：把「这一版凭什么判断能不能碰」摊开，玩家下次报错时能直接看出是哪一种状态。
-- /jclfg 诊断 会把它打出来。
function H.ProbeInfo()
    local ids = idsOfResults()
    local f = browse()
    return {
        version = VERSION,
        secret = secretProbe(true),
        results = (type(ids) == "table") and #ids or -1,
        canSecret = type(issecretvalue) == "function",
        wrapped = (f ~= nil) and (f.UpdateResultList == st(f).wrapped) or false,
        hooked = infoHooked,
        safe = safeMode(),
        said = secretSaid,
    }
end

-- The finder's addon is loaded on demand by the game when the player opens the window, so
-- asking for it here would run its own setup from our code: it is only ever waited for.
H.Install()
