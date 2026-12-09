-- 过滤面板：列表右上角「过滤」按钮下面那块。
--
-- 等级和人数不再是固定档位，改成两个能填数字的框：只认整数，等级 1-60、人数 1-40。
-- 回车应用、Esc 取消；填错不关面板、框标红、聊天给一句。只填一端就补成完整区间
-- （等级缺下限补 1、缺上限补 60；人数缺下限补 1、缺上限补 40）。

local ADDON, P = ...

local M = {}
P.FilterMenu = M

local WIDTH = 256
local FONT = "GameFontNormalSmall"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local GOLD = { 0.46, 0.38, 0.22 }
local MULTI_MIN, MULTI_MAX = 2, 99

local ORDER = {
    { key = "level", label = "队长等级", loKey = "levelMin", hiKey = "levelMax", min = 1, max = 60 },
    { key = "size", label = "队伍人数", loKey = "sizeMin", hiKey = "sizeMax", min = 1, max = 40 },
}

local function settings() return P.Filter.Settings() end
local function blockRules() return P.Filter.BlockRules() end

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
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
end

local function boxEdge(e)
    local edges = {
        { "TOPLEFT", "TOPRIGHT" },
        { "BOTTOMLEFT", "BOTTOMRIGHT" },
        { "TOPLEFT", "BOTTOMLEFT" },
        { "TOPRIGHT", "BOTTOMRIGHT" },
    }
    for i = 1, #edges do
        local line = e:CreateTexture(nil, "BORDER")
        line:SetTexture(WHITE)
        line:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.9)
        line:SetPoint(edges[i][1], e, edges[i][1], 0, 0)
        line:SetPoint(edges[i][2], e, edges[i][2], 0, 0)
        if i > 2 then line:SetWidth(1) else line:SetHeight(1) end
    end
end

local function paintBox(e, bad)
    if bad then
        e.jcBg:SetVertexColor(0.42, 0.12, 0.12, 1)
        e:SetTextColor(1, 0.55, 0.55)
    else
        e.jcBg:SetVertexColor(0.10, 0.09, 0.07, 1)
        e:SetTextColor(0.92, 0.88, 0.76)
    end
end

local function makeBox(p, f, topRightX, y)
    local e = CreateFrame("EditBox", nil, p)
    e:SetSize(34, 16)
    e:SetPoint("TOPRIGHT", p, "TOPRIGHT", topRightX, y)
    e:SetAutoFocus(false)
    e:SetMaxLetters(2)
    e:SetNumeric(true)
    e:SetFontObject(GameFontNormalSmall)
    e:SetJustifyH("CENTER")
    e:SetTextInsets(2, 2, 0, 0)

    local bg = e:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetAllPoints(e)
    e.jcBg = bg
    boxEdge(e)
    paintBox(e, false)

    e:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    e:SetScript("OnEnterPressed", function() M.Apply(f) end)
    e:SetScript("OnEscapePressed", function(self)
        M.PaintField(f)
        self:ClearFocus()
    end)
    return e
end

local function focused(e)
    if type(e.HasFocus) ~= "function" then return false end
    local ok, value = pcall(e.HasFocus, e)
    return ok and value == true
end

local function anyFocused(p)
    for _, f in ipairs(ORDER) do
        local pair = p.boxes[f.key]
        if pair and (focused(pair.lo) or focused(pair.hi)) then return true end
    end
    return false
end

local function read(box)
    local text = box:GetText() or ""
    text = string.gsub(text, "%s", "")
    if text == "" then return nil end
    local n = tonumber(text)
    if not n or n ~= math.floor(n) then return false end
    return n
end

-- 一个字段的框回到存档里的值
function M.PaintField(f)
    local p = M.panel
    if not p or not p.boxes[f.key] then return end
    local pair = p.boxes[f.key]
    local s = settings()
    local lo, hi = s[f.loKey], s[f.hiKey]
    pair.lo:SetText(lo and tostring(lo) or "")
    pair.hi:SetText(hi and tostring(hi) or "")
    paintBox(pair.lo, false)
    paintBox(pair.hi, false)
end

function M.PaintMulti()
    local p = M.panel
    if not p or not p.multiBox then return end
    local r = blockRules()
    p.multiBox:SetText(r.multiAct and tostring(r.multiAct) or "")
    paintBox(p.multiBox, false)
end

function M.PaintKeywords()
    local p = M.panel
    if not p or not p.kwBox then return end
    local r = blockRules()
    p.kwBox:SetText(r.keywords or "")
    p.kwBox.jcHint:SetShown((r.keywords or "") == "")
end

function M.Paint()
    local p = M.panel
    if not p then return end
    local s = settings()

    -- 搜索框：没聚焦时跟着存档回填（聚焦时别抢玩家正在打的字）
    if p.search and not focused(p.search) then
        p.search:SetText(s.q or "")
        p.search.jcHint:SetShown((s.q or "") == "")
    end

    -- 持久屏蔽框：没聚焦时回填
    if p.multiBox and not focused(p.multiBox) then M.PaintMulti() end
    if p.kwBox and not focused(p.kwBox) then M.PaintKeywords() end

    -- 开关的勾与字色
    for key, b in pairs(p.toggles or {}) do
        local on = (s[key] == true)
        if on then
            b.jcMark:Show()
            b.jcText:SetTextColor(1, 0.90, 0.62)
        else
            b.jcMark:Hide()
            b.jcText:SetTextColor(0.84, 0.80, 0.70)
        end
    end

    -- 名单入口带人数
    if p.blockBtn then
        local n = (P.Block and P.Block.Count) and P.Block.Count() or 0
        p.blockBtn.jcText:SetText("屏蔽名单（" .. n .. "）")
    end

    if anyFocused(p) then return end
    for _, f in ipairs(ORDER) do M.PaintField(f) end
end

function M.ClearFocus()
    local p = M.panel
    if not p then return end
    if p.search then p.search:ClearFocus() end
    if p.multiBox then p.multiBox:ClearFocus() end
    if p.kwBox then p.kwBox:ClearFocus() end
    for _, f in ipairs(ORDER) do
        local pair = p.boxes[f.key]
        if pair then
            pair.lo:ClearFocus()
            pair.hi:ClearFocus()
        end
    end
end

function M.ApplyMulti(silent)
    local p = M.panel
    if not p or not p.multiBox then return end
    local n = read(p.multiBox)
    if n == false or (n and (n < MULTI_MIN or n > MULTI_MAX)) then
        if not silent then
            P.Say("多活动屏蔽只能填 " .. MULTI_MIN .. "-" .. MULTI_MAX .. " 的整数（留空不限）")
        end
        paintBox(p.multiBox, true)
        return
    end
    local r = blockRules()
    local changed = (r.multiAct ~= n)
    r.multiAct = n
    M.PaintMulti()
    if changed then
        P.Changed()
        if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
    end
end

-- 回车：校验、补齐、应用。填错就不关面板，框标红，聊天说一句。
function M.Apply(f)
    local p = M.panel
    if not p then return end
    local pair = p.boxes[f.key]
    local lo, hi = read(pair.lo), read(pair.hi)
    local bad = false

    if lo == false or hi == false then
        bad = true
    elseif lo and (lo < f.min or lo > f.max) then
        bad = true
    elseif hi and (hi < f.min or hi > f.max) then
        bad = true
    elseif lo and hi and lo > hi then
        bad = true
        P.Say(f.label .. "的下限不能大于上限")
    end
    if bad then
        if not (lo and hi and lo > hi) then
            P.Say(f.label .. "只能填 " .. f.min .. "-" .. f.max .. " 的整数")
        end
        paintBox(pair.lo, true)
        paintBox(pair.hi, true)
        return
    end

    local s = settings()
    if not lo and not hi then
        s[f.loKey], s[f.hiKey] = nil, nil
    else
        -- 只填一端：缺的那端补成区间边界，按完整区间显示
        s[f.loKey] = lo or f.min
        s[f.hiKey] = hi or f.max
    end
    M.PaintField(f)
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
    M.ClearFocus()
end

local function actionButton(p, text, onClick)
    local b = CreateFrame("Button", nil, p)
    b:SetHeight(14)
    b:SetPoint("TOPLEFT", p, "TOPLEFT", 12, 0)
    b:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, 0)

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
    t:SetTextColor(0.86, 0.54, 0.42)
    b.jcText = t

    b:SetScript("OnEnter", function(self)
        self.jcEdge:SetAlpha(1)
        self.jcText:SetTextColor(1, 0.7, 0.55)
    end)
    b:SetScript("OnLeave", function(self)
        self.jcEdge:SetAlpha(0.55)
        self.jcText:SetTextColor(0.86, 0.54, 0.42)
    end)
    b:SetScript("OnClick", onClick)
    return b
end

-- 标题行右端的小按钮，给密语模板用；样式和上面的 actionButton 一致
local function miniButton(p, text, onClick, width)
    local b = CreateFrame("Button", nil, p)
    b:SetSize(width, 14)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetAllPoints(b)
    bg:SetVertexColor(0.16, 0.14, 0.10, 0.95)
    local edge = b:CreateTexture(nil, "BORDER")
    edge:SetTexture(WHITE)
    edge:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    edge:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    edge:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    edge:SetAlpha(0.55)
    local t = b:CreateFontString(nil, "OVERLAY", FONT)
    t:SetAllPoints(b)
    t:SetJustifyH("CENTER")
    t:SetText(text)
    t:SetTextColor(0.90, 0.78, 0.50)
    b.jcText = t
    b:SetScript("OnEnter", function() edge:SetAlpha(1) t:SetTextColor(1, 0.88, 0.55) end)
    b:SetScript("OnLeave", function() edge:SetAlpha(0.55) t:SetTextColor(0.90, 0.78, 0.50) end)
    b:SetScript("OnClick", onClick)
    return b
end

-- 一行开关（新手 / 有备注）：文字 + 生效时的金色小方块，和按钮栏同一套观感
local function toggleRow(p, y, text)
    local b = CreateFrame("Button", nil, p)
    b:SetHeight(16)
    b:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    b:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y)

    local mark = b:CreateTexture(nil, "ARTWORK")
    mark:SetTexture(WHITE)
    mark:SetSize(7, 7)
    mark:SetPoint("LEFT", b, "LEFT", 1, 0)
    mark:SetVertexColor(0.88, 0.74, 0.36)
    mark:Hide()
    b.jcMark = mark

    local t = b:CreateFontString(nil, "OVERLAY", FONT)
    t:SetPoint("LEFT", b, "LEFT", 12, 0)
    t:SetJustifyH("LEFT")
    t:SetText(text)
    t:SetTextColor(0.84, 0.80, 0.70)
    b.jcText = t
    return b
end

-- 文本输入框工厂：空时显示提示，聚焦时收起
local function makeTextBox(p, y, hintText, maxLetters, height)
    local e = CreateFrame("EditBox", nil, p)
    e:SetSize(WIDTH - 24, height or 16)
    e:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    e:SetAutoFocus(false)
    e:SetMaxLetters(maxLetters or 24)
    e:SetFontObject(GameFontNormalSmall)
    e:SetJustifyH("LEFT")
    e:SetTextInsets(4, 4, 0, 0)

    local bg = e:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture(WHITE)
    bg:SetAllPoints(e)
    bg:SetVertexColor(0.10, 0.09, 0.07, 1)
    e.jcBg = bg
    boxEdge(e)

    -- 提示文字必须挂在编辑框自己身上：挂在面板上是父帧的 region，会被子帧（EditBox）盖住
    local hint = e:CreateFontString(nil, "OVERLAY", FONT)
    hint:SetPoint("LEFT", e, "LEFT", 5, 0)
    hint:SetText(hintText)
    hint:SetTextColor(0.48, 0.45, 0.38)
    e.jcHint = hint
    return e
end

local function makeDivider(p, y)
    local rule = p:CreateTexture(nil, "ARTWORK")
    rule:SetTexture(WHITE)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    rule:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y)
    rule:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    rule:SetAlpha(0.5)
    return rule
end

-- 输入停顿再筛：每次改动只记一个代数，0.35 秒后只有最新那一次真的重建列表
local searchGen = 0
local kwGen = 0

local function applySearch(p)
    local e = p.search
    if not e then return end
    local text = e:GetText() or ""
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    local s = settings()
    local want = (text ~= "") and text or nil
    if s.q == want then return end
    s.q = want
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
end

local function applyKeywords(p)
    local e = p.kwBox
    if not e then return end
    local text = e:GetText() or ""
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    local r = blockRules()
    local want = (text ~= "") and text or nil
    if r.keywords == want then return end
    r.keywords = want
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
end

function M.Build()
    if M.panel then return M.panel end
    -- 热载会再来一遍：面板按代取名，上一代只隐藏（帧不能销毁，重名会被拒）
    local name = "jcLFGFilterPanel" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide and value ~= _G[name]
            and string.find(key, "^jcLFGFilterPanel") then
            value:Hide()
        end
    end
    local p = _G[name] or CreateFrame("Frame", name, UIParent)
    p:SetWidth(WIDTH)
    p:SetFrameLevel(30)
    p:EnableMouse(true)
    skin(p)
    p:Hide()

    p.boxes = {}

    local title = p:CreateFontString(nil, "OVERLAY", FONT)
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -8)
    title:SetText("过滤")
    title:SetTextColor(0.86, 0.73, 0.42)

    local y = -30
    for _, f in ipairs(ORDER) do
        local label = p:CreateFontString(nil, "OVERLAY", FONT)
        label:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
        label:SetText(f.label)
        label:SetTextColor(0.92, 0.88, 0.76)

        local hint = p:CreateFontString(nil, "OVERLAY", FONT)
        hint:SetPoint("TOPLEFT", p, "TOPLEFT", 82, y)
        hint:SetText(f.min .. "-" .. f.max)
        hint:SetTextColor(0.55, 0.52, 0.45)

        local hi = makeBox(p, f, -12, y - 1)
        local lo = makeBox(p, f, -62, y - 1)

        local dash = p:CreateFontString(nil, "OVERLAY", FONT)
        dash:SetPoint("TOPRIGHT", p, "TOPRIGHT", -48, y - 2)
        dash:SetWidth(16)
        dash:SetText("-")
        dash:SetJustifyH("CENTER")
        dash:SetTextColor(0.66, 0.62, 0.53)

        p.boxes[f.key] = { lo = lo, hi = hi }
        y = y - 24
    end

    -- 分隔线：上面是数字区间，下面是搜索 / 开关
    y = y - 4
    makeDivider(p, y)

    y = y - 10
    p.search = makeTextBox(p, y, "名称、地区或等级", 24, 16)
    p.search:SetScript("OnTextChanged", function(self, userInput)
        self.jcHint:SetShown((self:GetText() or "") == "")
        if userInput == false then return end
        searchGen = searchGen + 1
        local gen = searchGen
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(0.35, function()
                if gen ~= searchGen then return end
                applySearch(p)
            end)
        else
            applySearch(p)
        end
    end)
    p.search:SetScript("OnEditFocusGained", function(self) self:HighlightText() self.jcHint:Hide() end)
    p.search:SetScript("OnEditFocusLost", function(self)
        searchGen = searchGen + 1
        applySearch(p)
        self.jcHint:SetShown((self:GetText() or "") == "")
    end)
    p.search:SetScript("OnEnterPressed", function(self)
        searchGen = searchGen + 1
        applySearch(p)
        self:ClearFocus()
    end)
    p.search:SetScript("OnEscapePressed", function(self)
        searchGen = searchGen + 1
        local s = settings()
        self:SetText(s.q or "")
        self:ClearFocus()
    end)

    y = y - 24
    p.toggles = {}
    for _, spec in ipairs({ { "newcomer", "新手玩家" }, { "hasNote", "有备注的队伍" } }) do
        local b = toggleRow(p, y, spec[2])
        p.toggles[spec[1]] = b
        b:SetScript("OnClick", function()
            local st = settings()
            -- 不能用 `st[k] = (st[k] == true) and nil or true`：Lua 里 true and nil 得 nil，
            -- 再 nil or true 又得 true，整个表达式恒为 true，第二次点等于没点（开关关不掉）。
            if st[spec[1]] == true then st[spec[1]] = nil else st[spec[1]] = true end
            P.Changed()
            if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
            M.Paint()
        end)
        b:SetScript("OnEnter", function(self) self.jcText:SetTextColor(1, 0.88, 0.60) end)
        b:SetScript("OnLeave", function() M.Paint() end)
        y = y - 18
    end

    -- 分隔线：持久防广告屏蔽区（点击「清空全部过滤」时不重置）
    y = y - 4
    makeDivider(p, y)

    y = y - 8
    local secTitle = p:CreateFontString(nil, "OVERLAY", FONT)
    secTitle:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    secTitle:SetText("防广告屏蔽")
    secTitle:SetTextColor(0.86, 0.73, 0.42)

    local secTag = p:CreateFontString(nil, "OVERLAY", FONT)
    secTag:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y)
    secTag:SetText("清空过滤不重置")
    secTag:SetTextColor(0.55, 0.52, 0.45)

    -- 多活动屏蔽：选择活动数 >= N 时自动屏蔽
    y = y - 18
    local mLabel = p:CreateFontString(nil, "OVERLAY", FONT)
    mLabel:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    mLabel:SetText("多活动屏蔽")
    mLabel:SetTextColor(0.92, 0.88, 0.76)

    local mUnit = p:CreateFontString(nil, "OVERLAY", FONT)
    mUnit:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y - 1)
    mUnit:SetText("项")
    mUnit:SetTextColor(0.74, 0.70, 0.60)

    local mBox = CreateFrame("EditBox", nil, p)
    mBox:SetSize(34, 16)
    mBox:SetPoint("TOPRIGHT", p, "TOPRIGHT", -28, y - 1)
    mBox:SetAutoFocus(false)
    mBox:SetMaxLetters(2)
    mBox:SetNumeric(true)
    mBox:SetFontObject(GameFontNormalSmall)
    mBox:SetJustifyH("CENTER")
    mBox:SetTextInsets(2, 2, 0, 0)
    local mBg = mBox:CreateTexture(nil, "BACKGROUND")
    mBg:SetTexture(WHITE)
    mBg:SetAllPoints(mBox)
    mBox.jcBg = mBg
    boxEdge(mBox)
    paintBox(mBox, false)
    mBox:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    mBox:SetScript("OnEnterPressed", function(self)
        M.ApplyMulti()
        self:ClearFocus()
    end)
    mBox:SetScript("OnEditFocusLost", function() M.ApplyMulti(true) end)
    mBox:SetScript("OnEscapePressed", function(self)
        M.PaintMulti()
        self:ClearFocus()
    end)
    mBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("多活动队伍屏蔽", 1, 0.88, 0.55)
        GameTooltip:AddLine("填写数字 N（2-99），勾选 N 项及以上活动的队伍将被自动屏蔽。", 0.84, 0.82, 0.78, true)
        GameTooltip:AddLine("例：填 4 即屏蔽选了 4 个或更多活动的广告队；留空不限制。", 0.72, 0.70, 0.64, true)
        GameTooltip:Show()
    end)
    mBox:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.multiBox = mBox

    local mGe = p:CreateFontString(nil, "OVERLAY", FONT)
    mGe:SetPoint("TOPRIGHT", p, "TOPRIGHT", -66, y - 1)
    mGe:SetText("活动数 ≥")
    mGe:SetTextColor(0.66, 0.62, 0.53)

    -- 队伍描述关键字屏蔽
    y = y - 24
    p.kwBox = makeTextBox(p, y, "描述关键字屏蔽（如：全需 or 点菜）", 160, 18)
    p.kwBox:SetScript("OnTextChanged", function(self, userInput)
        self.jcHint:SetShown((self:GetText() or "") == "")
        if userInput == false then return end
        kwGen = kwGen + 1
        local gen = kwGen
        if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            C_Timer.After(0.35, function()
                if gen ~= kwGen then return end
                applyKeywords(p)
            end)
        else
            applyKeywords(p)
        end
    end)
    p.kwBox:SetScript("OnEditFocusGained", function(self) self:HighlightText() self.jcHint:Hide() end)
    p.kwBox:SetScript("OnEditFocusLost", function(self)
        kwGen = kwGen + 1
        applyKeywords(p)
        self.jcHint:SetShown((self:GetText() or "") == "")
    end)
    p.kwBox:SetScript("OnEnterPressed", function(self)
        kwGen = kwGen + 1
        applyKeywords(p)
        self:ClearFocus()
    end)
    p.kwBox:SetScript("OnEscapePressed", function(self)
        kwGen = kwGen + 1
        M.PaintKeywords()
        self:ClearFocus()
    end)
    p.kwBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("队伍描述关键字屏蔽", 1, 0.88, 0.55)
        GameTooltip:AddLine("& 或 + ：同时满足（例：黑下+点菜）", 0.84, 0.82, 0.78, true)
        GameTooltip:AddLine("or ：任一满足（例：全需 or 点菜 or G团）", 0.84, 0.82, 0.78, true)
        GameTooltip:AddLine("- ：排除（例：G团 -纯G，含G团且不含纯G）", 0.84, 0.82, 0.78, true)
        GameTooltip:AddLine("组合示例：全需 or 黑下+点菜 or G团 -纯G", 0.72, 0.88, 0.72, true)
        GameTooltip:AddLine("留空不启用；点击「清空过滤」不会清除此项。", 0.65, 0.63, 0.58, true)
        GameTooltip:Show()
    end)
    p.kwBox:SetScript("OnLeave", function() GameTooltip:Hide() end)

    y = y - 22
    local kwNote = p:CreateFontString(nil, "OVERLAY", FONT)
    kwNote:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y)
    kwNote:SetWidth(WIDTH - 24)
    kwNote:SetJustifyH("LEFT")
    kwNote:SetWordWrap(true)
    kwNote:SetText("规则：&/+ 同时满足，or 任一满足，- 排除\n例：全需 or 黑下+点菜 or G团 -纯G")
    kwNote:SetTextColor(0.55, 0.52, 0.45)

    -- 密语管理 / 屏蔽名单
    y = y - 34
    makeDivider(p, y)

    y = y - 4
    local wBtn = actionButton(p, "密语管理", function()
        if P.WhisperUI and P.WhisperUI.Toggle then P.WhisperUI.Toggle() end
        M.Hide()
    end)
    wBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y - 4)
    wBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y - 4)
    wBtn.jcText:SetTextColor(0.90, 0.78, 0.50)
    p.whisperBtn = wBtn
    y = y - 4 - 14 - 4

    local blockBtn = actionButton(p, "屏蔽名单（0）", function()
        if P.Block and P.Block.TogglePanel then P.Block.TogglePanel() end
        M.Hide()
    end)
    blockBtn:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y - 4)
    blockBtn:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y - 4)
    p.blockBtn = blockBtn
    y = y - 4 - 14 - 4

    local note = p:CreateFontString(nil, "OVERLAY", FONT)
    note:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y - 2)
    note:SetWidth(WIDTH - 24)
    note:SetJustifyH("LEFT")
    note:SetWordWrap(true)
    note:SetText("空＝不限；区间只填一端自动补全。\n回车应用，Esc 取消。")
    note:SetTextColor(0.55, 0.52, 0.45)

    local clear = actionButton(p, "清空全部过滤", function()
        P.Filter.Reset()
        M.Paint()
        if P.Bar and P.Bar.MenuRefresh then P.Bar.MenuRefresh() end
    end)
    clear:SetPoint("TOPLEFT", p, "TOPLEFT", 12, y - 34)
    clear:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, y - 34)

    p:SetHeight(-y + 58)
    p:SetScript("OnHide", function()
        searchGen = searchGen + 1
        kwGen = kwGen + 1
        applySearch(p)
        applyKeywords(p)
        M.ApplyMulti(true)
        M.ClearFocus()
    end)

    local listed = false
    for i = 1, #UISpecialFrames do
        if UISpecialFrames[i] == name then listed = true break end
    end
    if not listed then table.insert(UISpecialFrames, name) end
    M.panel = p
    return p
end

function M.Refresh()
    if not M.panel or not M.panel:IsShown() then return end
    M.Paint()
end

function M.Hide()
    if M.panel then M.panel:Hide() end
end

function M.Toggle(anchor)
    local p = M.Build()
    if p:IsShown() then
        p:Hide()
        return
    end
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetFrameLevel(30)
    -- 右侧浮层互斥：屏蔽名单 / 密语管理 / 过滤面板一次只开一个
    if P.Block and P.Block.panel then P.Block.panel:Hide() end
    local w = P.WhisperUI and P.WhisperUI.panel
    if w and w:IsShown() then w:Hide() end
    if P.Bar and P.Bar.CloseMenu then P.Bar.CloseMenu() end
    p:ClearAllPoints()
    -- 「过滤」按钮已经挪到下排左边，面板改成往右下开（原来贴按钮右缘会跑到屏幕外面去）
    p:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
    p:Show()
    M.Paint()
end

-- 热载时先把上一代的面板收掉，别留在屏幕上
for key, value in pairs(_G) do
    if type(key) == "string" and type(value) == "table" and value.Hide
        and string.find(key, "^jcLFGFilterPanel") then
        value:Hide()
    end
end
