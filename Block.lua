-- The names the player does not want to see in the finder.
--
-- Like the filters this is local arithmetic on one result: the list is built without those
-- rows, nothing is hidden afterwards. The names live in the saved table the older build
-- already kept (jcLFGDB.blocked), so a list written back then still counts and no schema
-- change is needed.

local ADDON, P = ...

local B = {}
P.Block = B

function B.Settings()
    local db = P.Settings()
    if type(db.blocked) ~= "table" then db.blocked = {} end
    for key, entry in pairs(db.blocked) do
        if type(key) ~= "string" or type(entry) ~= "table" or type(entry.n) ~= "string" then
            db.blocked[key] = nil
        end
    end
    return db
end

-- "Bob-Realm" and "Bob" are the same person to us: the client hands out both forms
-- depending on whether the listing came from another realm.
function B.Key(name)
    name = P.Plain(name)
    if type(name) ~= "string" or name == "" then return nil end
    local base = string.match(name, "^(.-)%-[^%-]*$") or name
    if base == "" then return nil end
    return string.lower(base)
end

function B.Count()
    local n = 0
    for _ in pairs(B.Settings().blocked) do n = n + 1 end
    return n
end

function B.IsBlocked(name)
    local key = B.Key(name)
    return key ~= nil and B.Settings().blocked[key] ~= nil
end

-- The name as it was when it went in, for the chat line.
function B.Shown(name)
    local key = B.Key(name)
    local entry = key and B.Settings().blocked[key]
    return entry and entry.n or nil
end

-- true when the name was new; class and level are only kept to draw a list nicely later.
function B.Block(name, class, level)
    local shown, key = P.Plain(name), B.Key(name)
    if not key then return false end
    local db = B.Settings()
    if db.blocked[key] then return false end
    db.blocked[key] = { n = shown, c = P.Plain(class), l = P.Plain(level), t = time() }
    B.PanelRefresh()
    return true
end

function B.Unblock(name)
    local key = B.Key(name)
    if not key then return false, nil end
    local db = B.Settings()
    local entry = db.blocked[key]
    if not entry then return false, nil end
    db.blocked[key] = nil
    B.PanelRefresh()
    return true, entry.n
end

function B.Clear()
    local db = B.Settings()
    local n = 0
    for key in pairs(db.blocked) do db.blocked[key] = nil; n = n + 1 end
    B.PanelRefresh()
    return n
end

-- Every blocked name, A to Z, as { key, name, class, level, t }.
function B.List()
    local out = {}
    for key, entry in pairs(B.Settings().blocked) do
        out[#out + 1] = { key = key, name = entry.n, class = entry.c, level = entry.l, t = entry.t }
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
end

function B.AnyMember()
    local r = P.Filter and P.Filter.BlockRules and P.Filter.BlockRules()
    return type(r) == "table" and r.blockAnyMember == true
end

-- The one question the list asks for each result: leave this listing out?
-- 默认只看队长；开启「队员在黑名单也屏蔽」后，任意队员在屏蔽名单内也会隐藏该队。
function B.Hides(r)
    if type(r) ~= "table" or r.mine then return false end
    local blocked = B.Settings().blocked
    if not next(blocked) then return false end

    local lead = type(r.lead) == "table" and P.Plain(r.lead.name) or nil
    local key = B.Key(lead)
    if key and blocked[key] ~= nil then return true end

    if B.AnyMember() and not r.solo and P.Data and P.Data.Members then
        local list = P.Data.Members(r.id)
        if type(list) == "table" then
            for i = 1, #list do
                local mk = B.Key(list[i].name)
                if mk and blocked[mk] ~= nil then return true end
            end
        end
    end
    return false
end

-- 名单面板：挂在寻求组队窗口右边 ---------------------------------------
--
-- 名单会一直累计，下拉装不下，所以是窗口右侧的一块独立面板：锚在窗口右边缘，
-- 跟着窗口走、跟着窗口缩放变。名单长了用滚轮翻，每行右边一个「解除」。
-- 样式沿用自绘底板（纯色底 + 1px 金线），不另起一种视觉。

local PANEL_W = 244
local PAD = 12
local ROW_H = 34
local SCROLL_TOP = -54
local FOOT = 40
local FONT = "GameFontNormalSmall"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local GOLD = { 0.46, 0.38, 0.22 }

local clearArmed = false
local offset = 0

local function skin(frame)
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetAllPoints(frame)
    bg:SetVertexColor(0.02, 0.02, 0.03, 1)

    local edges = {
        { "TOPLEFT", "TOPRIGHT" },
        { "BOTTOMLEFT", "BOTTOMRIGHT" },
        { "TOPLEFT", "BOTTOMLEFT" },
        { "TOPRIGHT", "BOTTOMRIGHT" },
    }
    for i = 1, #edges do
        local line = frame:CreateTexture(nil, "BORDER")
        line:SetTexture(WHITE)
        line:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
        line:SetPoint(edges[i][1], frame, edges[i][1], 0, 0)
        line:SetPoint(edges[i][2], frame, edges[i][2], 0, 0)
        if i > 2 then line:SetWidth(1) else line:SetHeight(1) end
    end
end

local function smallButton(parent, text, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, height)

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
    edge:SetAlpha(0.55)
    b.jcEdge = edge

    local t = b:CreateFontString(nil, "OVERLAY", FONT)
    t:SetAllPoints(b)
    t:SetJustifyH("CENTER")
    t:SetText(text)
    t:SetTextColor(0.74, 0.58, 0.46)
    b.jcText = t

    b:SetScript("OnEnter", function(self)
        self.jcEdge:SetAlpha(1)
        self.jcText:SetTextColor(1, 0.88, 0.55)
    end)
    b:SetScript("OnLeave", function(self)
        self.jcEdge:SetAlpha(0.55)
        self.jcText:SetTextColor(0.74, 0.58, 0.46)
    end)
    return b
end

local function classInk(token)
    local c = type(token) == "string" and type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS[token]
    if type(c) == "table" then return c.r, c.g, c.b end
    return 0.92, 0.88, 0.76
end

local function subLine(entry)
    local bits = {}
    if type(entry.level) == "number" then bits[#bits + 1] = "Lv " .. entry.level end
    local names = type(LOCALIZED_CLASS_NAMES_MALE) == "table" and LOCALIZED_CLASS_NAMES_MALE or {}
    local word = type(entry.class) == "string" and (names[entry.class] or entry.class)
    if word then bits[#bits + 1] = word end
    if #bits == 0 then return "已屏蔽" end
    return table.concat(bits, "  ·  ")
end

-- 名字太长就截断：FontString 关掉换行后不会自己裁，会压到右边的「解除」上
local function clip(text, maxChars)
    text = tostring(text or "")
    local out, n, i = {}, 0, 1
    while i <= #text and n < maxChars do
        local b = string.byte(text, i)
        local len = 1
        if b >= 240 then len = 4 elseif b >= 224 then len = 3 elseif b >= 192 then len = 2 end
        out[#out + 1] = string.sub(text, i, i + len - 1)
        i = i + len
        n = n + 1
    end
    if i <= #text then out[#out + 1] = ".." end
    return table.concat(out)
end

local function clampOffset()
    local p = B.panel
    if not p then return end
    local viewH = p.scroll:GetHeight() or 0
    local contentH = p.content:GetHeight() or 0
    local maxOff = math.max(0, contentH - viewH)
    if offset < 0 then offset = 0 end
    if offset > maxOff then offset = maxOff end
    p.content:ClearAllPoints()
    p.content:SetPoint("TOPLEFT", p.scroll, "TOPLEFT", 0, offset)

    -- 细滚动条：只指示位置，不参与拖动
    if contentH > viewH + 1 and viewH > 0 then
        local trackH = viewH
        local thumbH = math.max(14, trackH * viewH / contentH)
        local frac = maxOff > 0 and offset / maxOff or 0
        p.thumb:ClearAllPoints()
        p.thumb:SetPoint("TOPRIGHT", p, "TOPRIGHT", -5, SCROLL_TOP - (trackH - thumbH) * frac)
        p.thumb:SetHeight(thumbH)
        p.thumb:Show()
    else
        p.thumb:Hide()
    end
end

local function scrollBy(delta)
    offset = offset - (delta or 0) * ROW_H * 2
    clampOffset()
end

local function makeRow(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(index - 1) * ROW_H)

    local hi = row:CreateTexture(nil, "BACKGROUND")
    hi:SetAllPoints(row)
    hi:SetColorTexture(1, 1, 1, 0.05)
    hi:Hide()
    row.jcHi = hi

    local name = row:CreateFontString(nil, "OVERLAY", FONT)
    name:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -2)
    name:SetWidth(PANEL_W - 2 * PAD - 48)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    row.jcName = name

    local sub = row:CreateFontString(nil, "OVERLAY", FONT)
    sub:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 2, 2)
    sub:SetWidth(PANEL_W - 2 * PAD - 48)
    sub:SetJustifyH("LEFT")
    sub:SetWordWrap(false)
    sub:SetTextColor(0.60, 0.57, 0.50)
    row.jcSub = sub

    local remove = smallButton(row, "解除", 34, 14)
    remove:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    remove:SetScript("OnClick", function()
        local entry = row.jcEntry
        if not entry then return end
        local done, shown = B.Unblock(entry.key or entry.name)
        if done then
            P.Say("已解除屏蔽：" .. tostring(shown))
            P.Changed()
        end
    end)
    remove:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
    row.jcRemove = remove

    row:SetScript("OnEnter", function(self) self.jcHi:Show() end)
    row:SetScript("OnLeave", function(self) self.jcHi:Hide() end)
    row:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
    row:Hide()
    return row
end

local function paintButton()
    local p = B.panel
    if not p or not p.count then return end
    p.count:SetText("共 " .. B.Count() .. " 人")
end

function B.PanelRefresh()
    local p = B.panel
    if not p then return end
    local list = B.List()
    p.rows = p.rows or {}

    p.count:SetText("共 " .. #list .. " 人")
    p.empty:SetShown(#list == 0)

    local inner = PANEL_W - 2 * PAD - 8
    for i = 1, math.max(#list, #p.rows) do
        local row, entry = p.rows[i], list[i]
        if entry then
            if not row then
                row = makeRow(p.content, i)
                p.rows[i] = row
            end
            row.jcEntry = entry
            row.jcName:SetText(clip(entry.name or entry.key, 9))
            local r, g, b = classInk(entry.class)
            row.jcName:SetTextColor(r, g, b)
            row.jcSub:SetText(subLine(entry))
            row:Show()
        elseif row then
            row.jcEntry = nil
            row:Hide()
        end
    end
    p.content:SetWidth(inner)
    p.content:SetHeight(math.max(1, #list * ROW_H))
    clampOffset()
    paintButton()
end

function B.BuildPanel()
    if B.panel then return B.panel end
    local f = _G.LFGBrowseFrame
    if type(f) ~= "table" then return nil end

    local name = "jcLFGBlockPanel" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide and value ~= _G[name]
            and string.find(key, "^jcLFGBlockPanel") then
            value:Hide()
        end
    end

    local p = _G[name] or CreateFrame("Frame", name, f)
    p:SetWidth(PANEL_W)
    p:ClearAllPoints()
    -- 贴着窗口右边缘，上下跟着窗口的高走：窗口移动、缩放都自动跟
    p:SetPoint("TOPLEFT", f, "TOPRIGHT", 8, 0)
    p:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 8, 0)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetFrameLevel((f.GetFrameLevel and f:GetFrameLevel() or 1) + 20)
    p:EnableMouse(true)
    skin(p)

    local title = p:CreateFontString(nil, "OVERLAY", FONT)
    title:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, -10)
    title:SetText("屏蔽名单")
    title:SetTextColor(0.86, 0.73, 0.42)

    local close = smallButton(p, "关闭", 34, 14)
    close:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -8)
    close:SetScript("OnClick", function() p:Hide() end)
    p.close = close

    local count = p:CreateFontString(nil, "OVERLAY", FONT)
    count:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, -30)
    count:SetText("共 0 人")
    count:SetTextColor(0.60, 0.57, 0.50)
    p.count = count

    local rule = p:CreateTexture(nil, "ARTWORK")
    rule:SetTexture(WHITE)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, -46)
    rule:SetPoint("TOPRIGHT", p, "TOPRIGHT", -PAD, -46)
    rule:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    rule:SetAlpha(0.5)

    local scroll = CreateFrame("ScrollFrame", nil, p)
    scroll:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, SCROLL_TOP)
    scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -PAD - 6, FOOT)
    scroll:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
    p.scroll = scroll

    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(PANEL_W - 2 * PAD - 8, 1)
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
    scroll:SetScrollChild(content)
    p.content = content

    local empty = p:CreateFontString(nil, "OVERLAY", FONT)
    empty:SetPoint("CENTER", scroll, "CENTER", 0, 0)
    empty:SetWidth(PANEL_W - 2 * PAD)
    empty:SetJustifyH("CENTER")
    empty:SetText("名单是空的\n列表行右边的「屏蔽」会把队长加进来")
    empty:SetTextColor(0.55, 0.52, 0.45)
    empty:Hide()
    p.empty = empty

    local thumb = p:CreateTexture(nil, "ARTWORK")
    thumb:SetTexture(WHITE)
    thumb:SetWidth(3)
    thumb:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.8)
    thumb:Hide()
    p.thumb = thumb

    local clear = smallButton(p, "清空名单", 72, 16)
    clear:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", PAD, 12)
    clear:SetScript("OnClick", function()
        if not clearArmed then
            clearArmed = true
            clear.jcText:SetText("确认清空")
            P.Say("再点一次「确认清空」，名单才会清空")
            return
        end
        clearArmed = false
        clear.jcText:SetText("清空名单")
        local n = B.Clear()
        P.Say("已清空屏蔽名单，共 " .. n .. " 个")
        P.Changed()
    end)
    p.clear = clear

    local hint = p:CreateFontString(nil, "OVERLAY", FONT)
    hint:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -PAD, 15)
    hint:SetJustifyH("RIGHT")
    hint:SetText("滚轮翻看")
    hint:SetTextColor(0.50, 0.47, 0.40)

    p:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
    p:SetScript("OnHide", function()
        clearArmed = false
        if p.clear then p.clear.jcText:SetText("清空名单") end
    end)
    -- 点名单按钮再点一次也能收
    p:SetScript("OnShow", function()
        offset = 0
        B.PanelRefresh()
    end)

    p:Hide()
    B.panel = p
    return p
end

-- 右侧浮层一次只开一个：屏蔽名单 / 密语管理 / 过滤面板。
-- 三个面板都锚在队伍窗口右边同一位置，同时开会叠在一起（用户反馈）。
local function closeOtherPanels(except)
    if except ~= "block" then
        if B.panel and B.panel:IsShown() then B.panel:Hide() end
    end
    if except ~= "whisper" then
        local w = P.WhisperUI and P.WhisperUI.panel
        if w and w:IsShown() then w:Hide() end
    end
    if except ~= "filter" then
        if P.FilterMenu and P.FilterMenu.Hide then P.FilterMenu.Hide() end
    end
end

function B.TogglePanel()
    local p = B.BuildPanel()
    if not p then
        P.Say("先打开「寻求组队」窗口，再用屏蔽名单")
        return
    end
    if p:IsShown() then
        p:Hide()
    else
        -- 屏蔽名单 / 密语管理 / 过滤面板互斥
        closeOtherPanels("block")
        if P.Bar and P.Bar.CloseMenu then P.Bar.CloseMenu() end
        p:Show()
        B.PanelRefresh()
    end
end

-- 热载时先把上一代的名单面板收掉
for key, value in pairs(_G) do
    if type(key) == "string" and type(value) == "table" and value.Hide
        and string.find(key, "^jcLFGBlockPanel") then
        value:Hide()
    end
end

-- 密语管理面板 ---------------------------------------------------------
-- 与屏蔽名单同一块右侧面板、同一套皮肤：多条密语，每条右边「编 ↑ ↓ 没」。
-- 数据与排序在 Data.lua（db.whispers），这里只管画和点。
local W = {}
P.WhisperUI = W

local WROW_H = 30
local wOffset = 0
local wEditing = nil -- 正在编辑的数组下标；nil = 添加模式

local function wClamp()
    local p = W.panel
    if not p then return end
    local viewH = p.scroll:GetHeight() or 0
    local contentH = p.content:GetHeight() or 0
    local maxOff = math.max(0, contentH - viewH)
    if wOffset < 0 then wOffset = 0 end
    if wOffset > maxOff then wOffset = maxOff end
    p.content:ClearAllPoints()
    p.content:SetPoint("TOPLEFT", p.scroll, "TOPLEFT", 0, wOffset)
    if contentH > viewH + 1 and viewH > 0 then
        local thumbH = math.max(14, viewH * viewH / contentH)
        local frac = maxOff > 0 and wOffset / maxOff or 0
        p.thumb:ClearAllPoints()
        p.thumb:SetPoint("TOPRIGHT", p, "TOPRIGHT", -5, SCROLL_TOP - (viewH - thumbH) * frac)
        p.thumb:SetHeight(thumbH)
        p.thumb:Show()
    else
        p.thumb:Hide()
    end
end

local function wScroll(delta)
    wOffset = wOffset - (delta or 0) * WROW_H * 2
    wClamp()
end

local function wSetAddMode()
    wEditing = nil
    local p = W.panel
    if not p then return end
    p.editBox:SetText("")
    p.addBtn.jcText:SetText("添加")
end

local function wRefresh()
    local p = W.panel
    if not p then return end
    local list = P.Data.WhisperList()
    p.rows = p.rows or {}
    p.empty:SetShown(#list == 0)
    local inner = PANEL_W - 2 * PAD - 8
    for i = 1, math.max(#list, #p.rows) do
        local row, entry = p.rows[i], list[i]
        if entry then
            if not row then
                row = CreateFrame("Frame", nil, p.content)
                row:SetHeight(WROW_H)
                row:SetPoint("TOPLEFT", p.content, "TOPLEFT", 0, -(i - 1) * WROW_H)
                row:SetPoint("TOPRIGHT", p.content, "TOPRIGHT", 0, -(i - 1) * WROW_H)
                local hi = row:CreateTexture(nil, "BACKGROUND")
                hi:SetAllPoints(row)
                hi:SetColorTexture(1, 1, 1, 0.05)
                row.jcHi = hi
                local txt = row:CreateFontString(nil, "OVERLAY", FONT)
                -- 垂直居中：文字与右边的「改」「删」按钮在同一水平线上。
                -- 原来文字贴顶（TOPLEFT -2）、按钮贴底（BOTTOMRIGHT +1），两者错开看着不齐。
                -- 副行（使用时间）已按要求隐藏，正文独占一行，垂直居中正合适。
                txt:SetPoint("LEFT", row, "LEFT", 2, 0)
                txt:SetJustifyH("LEFT")
                txt:SetWordWrap(false)
                row.jcText = txt
                local sub = row:CreateFontString(nil, "OVERLAY", FONT)
                sub:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 2, 2)
                sub:SetJustifyH("LEFT")
                sub:SetTextColor(0.60, 0.57, 0.50)
                row.jcSub = sub
                local edit = smallButton(row, "改", 18, 13)
                edit:SetPoint("RIGHT", row, "RIGHT", -24, 0)
                edit:SetScript("OnClick", function()
                    local e = row.jcEntry
                    if not e then return end
                    wEditing = e.index
                    p.editBox:SetText(e.text)
                    p.addBtn.jcText:SetText("保存")
                    p.editBox:SetFocus()
                end)
                row.jcEditBtn = edit
                local del = smallButton(row, "删", 18, 13)
                del:SetPoint("RIGHT", row, "RIGHT", -2, 0)
                del:SetScript("OnClick", function()
                    local e = row.jcEntry
                    if not e then return end
                    if P.Data.WhisperRemove(e.index) then
                        P.Say("已删除一条密语")
                        if wEditing == e.index then wSetAddMode() end
                        wRefresh()
                    end
                end)
                row:SetScript("OnMouseWheel", function(_, d) wScroll(d) end)
                p.rows[i] = row
            end
            row.jcEntry = entry
            row.jcText:SetText(clip(entry.text, 12))
            row.jcText:SetTextColor(0.92, 0.88, 0.76)
            -- 使用时间不显示：排序仍按 used，界面上不占用一行
            row.jcSub:SetText("")
            row:Show()
        elseif row then
            row.jcEntry = nil
            row:Hide()
        end
    end
    p.content:SetWidth(inner)
    p.content:SetHeight(math.max(1, #list * WROW_H))
    wClamp()
end
W.Refresh = wRefresh

local function wBuild()
    if W.panel then return W.panel end
    local f = _G.LFGBrowseFrame
    if type(f) ~= "table" then return nil end
    local name = "jcLFGWhisperPanel" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide and value ~= _G[name]
            and string.find(key, "^jcLFGWhisperPanel") then value:Hide() end
    end
    local p = _G[name] or CreateFrame("Frame", name, f)
    p:SetWidth(PANEL_W)
    p:ClearAllPoints()
    p:SetPoint("TOPLEFT", f, "TOPRIGHT", 8, 0)
    p:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 8, 0)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetFrameLevel((f.GetFrameLevel and f:GetFrameLevel() or 1) + 20)
    p:EnableMouse(true)
    skin(p)

    local title = p:CreateFontString(nil, "OVERLAY", FONT)
    title:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, -10)
    title:SetText("密语管理")
    title:SetTextColor(0.86, 0.73, 0.42)
    local close = smallButton(p, "关闭", 34, 14)
    close:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -8)
    close:SetScript("OnClick", function() p:Hide() end)
    local hintTop = p:CreateFontString(nil, "OVERLAY", FONT)
    hintTop:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, -30)
    hintTop:SetText("右键队伍「密语」＝直接发最近用的")
    hintTop:SetTextColor(0.60, 0.57, 0.50)

    local scroll = CreateFrame("ScrollFrame", nil, p)
    scroll:SetPoint("TOPLEFT", p, "TOPLEFT", PAD, SCROLL_TOP)
    scroll:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -PAD - 6, 66)
    scroll:SetScript("OnMouseWheel", function(_, d) wScroll(d) end)
    p.scroll = scroll
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(PANEL_W - 2 * PAD - 8, 1)
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
    scroll:SetScrollChild(content)
    p.content = content
    local empty = p:CreateFontString(nil, "OVERLAY", FONT)
    empty:SetPoint("CENTER", scroll, "CENTER", 0, 0)
    empty:SetWidth(PANEL_W - 2 * PAD)
    empty:SetJustifyH("CENTER")
    empty:SetText("还没有密语\n在下面输入一条，点「添加密语」")
    empty:SetTextColor(0.55, 0.52, 0.45)
    empty:Hide()
    p.empty = empty
    local thumb = p:CreateTexture(nil, "ARTWORK")
    thumb:SetTexture(WHITE)
    thumb:SetWidth(3)
    thumb:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.8)
    thumb:Hide()
    p.thumb = thumb

    -- 底部输入框 + 添加/保存
    local box = CreateFrame("EditBox", nil, p)
    box:SetSize(PANEL_W - 2 * PAD - 2, 22)
    box:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", PAD, 30)
    box:SetAutoFocus(false)
    box:SetFontObject(FONT)
    box:SetJustifyH("LEFT")
    local bb = box:CreateTexture(nil, "BACKGROUND")
    bb:SetTexture(WHITE)
    bb:SetAllPoints(box)
    bb:SetVertexColor(0.10, 0.09, 0.07, 1)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    p.editBox = box
    local addBtn = smallButton(p, "添加", 40, 15)
    addBtn:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", PAD, 8)
    addBtn:SetScript("OnClick", function()
        local text = box:GetText() or ""
        if string.gsub(text, "%s", "") == "" then
            P.Say("密语内容不能为空")
            return
        end
        local ok, err
        if wEditing then
            ok, err = P.Data.WhisperEdit(wEditing, text)
            if ok then P.Say("密语已修改") end
        else
            ok, err = P.Data.WhisperAdd(text)
            if ok then P.Say("已添加一条密语") end
        end
        if not ok and err then P.Say(err) end
        wSetAddMode()
        wRefresh()
    end)
    p.addBtn = addBtn
    local cancel = smallButton(p, "取消", 34, 15)
    cancel:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -PAD, 8)
    cancel:SetScript("OnClick", function() wSetAddMode() end)

    p:SetScript("OnMouseWheel", function(_, d) wScroll(d) end)
    p:SetScript("OnShow", function() wOffset = 0; wSetAddMode(); wRefresh() end)
    p:Hide()
    W.panel = p
    return p
end

function W.Toggle()
    local p = wBuild()
    if not p then
        P.Say("先打开「寻求组队」窗口，再管理密语")
        return
    end
    if p:IsShown() then
        p:Hide()
    else
        -- 屏蔽名单 / 密语管理 / 过滤面板互斥
        closeOtherPanels("whisper")
        if P.Bar and P.Bar.CloseMenu then P.Bar.CloseMenu() end
        p:Show()
        wRefresh()
    end
end

for key, value in pairs(_G) do
    if type(key) == "string" and type(value) == "table" and value.Hide
        and string.find(key, "^jcLFGWhisperPanel") then value:Hide() end
end
