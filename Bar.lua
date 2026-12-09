-- 筛选栏：列表上方那两行按钮。
--
-- 全部落在原生留白带里（分类/活动下拉的底边 到 列表顶边 之间），列表本身不动。
-- 职责三个开关一键生效；排序走原生菜单；包含/排除职业是自己画的多选面板：
-- 点选时面板不关、不重开，原地只换勾和标题里的「已选 N」，位置一动不动。
-- （原生菜单每次重开会跟光标走，1.1.0 那个「选一次漂一次」就是它。）

local ADDON, P = ...

local B = {}
P.Bar = B

local FONT = "GameFontNormalSmall"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local GOLD = { 0.46, 0.38, 0.22 }
local H = 18
local GAP = 4        -- 同一排里两个按钮之间的横向空隙（等宽网格：80 + 4）
local ROW_GAP = 1    -- 两排之间（竖着）的空隙
local BOTTOM = 2     -- 下排底边离列表顶边多少（18px 两行要塞进 40.5，只能是 2）
local MENU_W = 150

-- 按钮皮：四张 48×48 九宫格贴图（Media\bar-*.tga），边线烤在贴图里，不再叠 1px 边线。
-- 源图 48px 是为了对齐 18px 的显示高度（缩放比 2.67）：边线 2.5px、圆角 8px，
-- 缩到 18px 约等于 1px 实心边线 + 3px 圆角。32px 那套缩到 18px 边线只剩 0.6px，会糊。
-- 九宫格 = 四角各锁 4px（对应源图 10px 的角），四条边和中间随尺寸拉伸。
-- 贴图由 插件\_工具\make-bar-skin.py 生成，改色改那个脚本的色表再跑一遍。
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local EDGE = 4         -- 九宫格四角在按钮上不拉伸的像素数
local EDGE_SRC = 10    -- 同一块角在 48px 源图里占多少像素（圆角 8 + 边线 2.5）
local SKIN_SRC = 48    -- 源图边长，换皮尺寸要跟着改
local SKIN_VER = 5     -- 皮的第几代：热载时看到版本不同就把旧贴图和旧字收掉重做，别让上一代留在按钮上
-- tex 是贴图；fill / line 是贴图还没加载出来时的退路（同色，只是没圆角），见 applyState
local LOOK = {
    normal = { tex = "bar-normal.tga", fill = { 0.173, 0.106, 0.051 }, line = { 0.478, 0.392, 0.251 }, text = { 0.839, 0.788, 0.690 } },  -- #2C1B0D / #7A6440 / #D6C9B0
    hover  = { tex = "bar-hover.tga",  fill = { 0.231, 0.145, 0.075 }, line = { 0.541, 0.416, 0.267 }, text = { 0.914, 0.871, 0.776 } },  -- #3B2513 / #8A6A44 / #E9DEC6
    on     = { tex = "bar-on.tga",     fill = { 0.541, 0.400, 0.188 }, line = { 0.941, 0.816, 0.549 }, text = { 1.000, 0.925, 0.760 } },  -- #5C4322 / #C8A96A / #FFE6B3
    down   = { tex = "bar-down.tga",   fill = { 0.094, 0.055, 0.020 }, line = { 0.549, 0.420, 0.243 }, text = { 0.839, 0.788, 0.690 } },  -- #180E05 / #8C6B3E / #D6C9B0
}
-- 九宫格九块：贴图子区 u0, v0, u1, v1，然后两组锚点（点, 相对点, x, y）
local K  = EDGE_SRC / SKIN_SRC
local K1 = 1 - K
local SLICES = {
    { 0,  0,  K,  K,  "TOPLEFT", "TOPLEFT", 0, 0, "BOTTOMRIGHT", "TOPLEFT", EDGE, -EDGE },           -- 左上
    { K,  0,  K1, K,  "TOPLEFT", "TOPLEFT", EDGE, 0, "BOTTOMRIGHT", "TOPRIGHT", -EDGE, -EDGE },      -- 上
    { K1, 0,  1,  K,  "TOPLEFT", "TOPRIGHT", -EDGE, 0, "BOTTOMRIGHT", "TOPRIGHT", 0, -EDGE },        -- 右上
    { 0,  K,  K,  K1, "TOPLEFT", "TOPLEFT", 0, -EDGE, "BOTTOMRIGHT", "BOTTOMLEFT", EDGE, EDGE },     -- 左
    { K,  K,  K1, K1, "TOPLEFT", "TOPLEFT", EDGE, -EDGE, "BOTTOMRIGHT", "BOTTOMRIGHT", -EDGE, EDGE },-- 中
    { K1, K,  1,  K1, "TOPLEFT", "TOPRIGHT", -EDGE, -EDGE, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, EDGE },  -- 右
    { 0,  K1, K,  1,  "TOPLEFT", "BOTTOMLEFT", 0, EDGE, "BOTTOMRIGHT", "BOTTOMLEFT", EDGE, 0 },      -- 左下
    { K,  K1, K1, 1,  "TOPLEFT", "BOTTOMLEFT", EDGE, EDGE, "BOTTOMRIGHT", "BOTTOMRIGHT", -EDGE, 0 }, -- 下
    { K1, K1, 1,  1,  "TOPLEFT", "BOTTOMRIGHT", -EDGE, EDGE, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, 0 },   -- 右下
}

local CLASSES = {
    { "WARRIOR", "战士" }, { "PALADIN", "圣骑士" }, { "HUNTER", "猎人" },
    { "ROGUE", "盗贼" }, { "PRIEST", "牧师" }, { "SHAMAN", "萨满" },
    { "MAGE", "法师" }, { "WARLOCK", "术士" }, { "DRUID", "德鲁伊" },
}
local CLASS_LABEL = {}
for _, row in ipairs(CLASSES) do CLASS_LABEL[row[1]] = row[2] end

local SORTS = {
    { "native", "默认" },
    { "level", "等级高到低" },
    { "size", "人数多到少" },
    { "newest", "最新" },
}
local SORT_LABEL = {}
for _, row in ipairs(SORTS) do SORT_LABEL[row[1]] = row[2] end
-- 按钮上只放短文案（80 宽的按钮，可用文字宽 72），方向由菜单里的完整说明表达
local SORT_SHORT = { native = "默认", level = "等级", size = "人数", newest = "最新" }

local buttons = {}
local mode = "two"

-- 小按钮的皮 -----------------------------------------------------------

local function applyState(b)
    local st
    if b.jcPushed then st = "down"
    elseif b.jcActive then st = "on"
    elseif b.jcHover then st = "hover"
    else st = "normal" end
    if b.jcState == st then return end
    b.jcState = st

    local look = LOOK[st]
    local tex = MEDIA .. look.tex
    local slices = b.jcSlices
    for i = 1, #slices do slices[i]:SetTexture(tex) end
    -- 贴图没加载出来（装包缺文件，或者新加的 .tga 还没重启游戏）就退回纯色底 + 1px 边：
    -- 至少还是九个按钮，不会变成一排悬空的字。贴图一能读就自动切回圆角。
    local flat = b.jcFlat
    local hasTex = slices[1]:GetTexture() ~= nil
    if flat then
        local f, l = look.fill, look.line
        if hasTex then
            flat.bg:Hide()
            for i = 1, #flat.lines do flat.lines[i]:Hide() end
        else
            flat.bg:SetVertexColor(f[1], f[2], f[3], 0.95)
            flat.bg:Show()
            for i = 1, #flat.lines do
                flat.lines[i]:SetVertexColor(l[1], l[2], l[3])
                flat.lines[i]:Show()
            end
        end
    end
    b.jcText:SetTextColor(look.text[1], look.text[2], look.text[3])
    b.jcText:ClearAllPoints()
    if st == "down" then
        -- 按下只把字下移 1px，按钮本身不位移，整行不会抖
        b.jcText:SetPoint("TOPLEFT", b, "TOPLEFT", 0, -1)
        b.jcText:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, -1)
    else
        b.jcText:SetAllPoints(b)
    end
end

local function dress(b, width, text)
    b:SetSize(width, H)
    if b.jcSkin ~= SKIN_VER then
        -- 上一代留下的底、边、字、贴图先收掉，再按这一代重做
        if b.jcSlices then for i = 1, #b.jcSlices do b.jcSlices[i]:Hide() end b.jcSlices = nil end
        if b.jcBg then b.jcBg:Hide() end
        if b.jcEdge then b.jcEdge:Hide() end
        if b.jcText then b.jcText:Hide() end
        if b.jcFlat then
            b.jcFlat.bg:Hide()
            for i = 1, #b.jcFlat.lines do b.jcFlat.lines[i]:Hide() end
        end

        -- 九块贴图拼出圆角底：四角 4px 不拉伸，四条边和中间随尺寸拉伸，边线在贴图里
        local slices = {}
        for i = 1, #SLICES do
            local s = SLICES[i]
            local t = b:CreateTexture(nil, "BACKGROUND", nil, 1)
            -- SetTexCoord 要的是 (left, right, top, bottom)；表里存的是 (u0, v0, u1, v1)，这里必须换位，
            -- 否则每块都取错区：右端头会取到中间那条（看着是一块亮斑），角上退化成单像素。
            t:SetTexCoord(s[1], s[3], s[2], s[4])
            t:SetPoint(s[5], b, s[6], s[7], s[8])
            t:SetPoint(s[9], b, s[10], s[11], s[12])
            slices[i] = t
        end
        b.jcSlices = slices

        -- 退路：纯色底 + 四条 1px 边（只在贴图读不到时显示）
        local bg = b:CreateTexture(nil, "BACKGROUND", nil, 0)
        bg:SetTexture(WHITE)
        bg:SetAllPoints(b)
        bg:Hide()
        local lines = {}
        local edges = {
            { "TOPLEFT", "TOPRIGHT", false },
            { "BOTTOMLEFT", "BOTTOMRIGHT", false },
            { "TOPLEFT", "BOTTOMLEFT", true },
            { "TOPRIGHT", "BOTTOMRIGHT", true },
        }
        for i = 1, 4 do
            local line = b:CreateTexture(nil, "BORDER")
            line:SetTexture(WHITE)
            line:SetPoint(edges[i][1], b, edges[i][1], 0, 0)
            line:SetPoint(edges[i][2], b, edges[i][2], 0, 0)
            if edges[i][3] then line:SetWidth(1) else line:SetHeight(1) end
            line:Hide()
            lines[i] = line
        end
        b.jcFlat = { bg = bg, lines = lines }

        local t = b:CreateFontString(nil, "OVERLAY", FONT)
        t:SetJustifyH("CENTER")
        t:SetJustifyV("MIDDLE")
        b.jcText = t
        b.jcSkin, b.jcState = SKIN_VER, nil
    end
    b.jcText:SetText(text)
    applyState(b)
end

local function setActive(b, on)
    b.jcActive = on
    applyState(b)
end

-- 悬停/按下只换贴图和字色，尺寸不动；悬停说明仍然走原生 Tooltip
local function onEnter(b)
    b.jcHover = true
    applyState(b)
    local spec = b.jcSpec
    local t = spec and spec.tip
    if not t then return end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if t[1] then GameTooltip:AddLine(t[1], 1, 0.88, 0.55) end
    if t[2] then GameTooltip:AddLine(t[2], 0.84, 0.82, 0.78, true) end
    if spec.key == "filter" then
        local r = P.Filter and P.Filter.BlockRules and P.Filter.BlockRules()
        if r and r.multiAct then
            GameTooltip:AddLine("多项活动屏蔽：≥ " .. r.multiAct .. " 项", 0.90, 0.78, 0.50)
        end
        if r and r.maxAgeMin then
            GameTooltip:AddLine("超时屏蔽：≥ " .. r.maxAgeMin .. " 分钟", 0.90, 0.78, 0.50)
        end
        if r and r.blockAnyMember then
            GameTooltip:AddLine("屏蔽名单：含黑名单队员", 0.90, 0.78, 0.50)
        end
        local activeRules = {}
        if P.Filter and P.Filter.StatRules then
            for _, rule in ipairs(P.Filter.StatRules()) do
                if rule[3] then activeRules[#activeRules + 1] = rule end
            end
        end
        if #activeRules > 0 then
            local stats, reason
            if P.Hooks and P.Hooks.DropStats then
                stats, reason = P.Hooks.DropStats()
            end
            if not stats then
                if reason == "safe" then
                    GameTooltip:AddLine("兼容模式已开，当前过滤未生效", 0.86, 0.62, 0.42)
                elseif reason == "restricted" then
                    GameTooltip:AddLine("账号处于聊天限制，当前过滤已让路原生", 0.86, 0.62, 0.42)
                end
            else
                GameTooltip:AddLine("当前已屏蔽 " .. (stats.total or 0) .. " 支队伍", 0.45, 0.88, 0.55)
                for _, rule in ipairs(activeRules) do
                    GameTooltip:AddLine(rule[2] .. "：命中 " .. (stats[rule[1]] or 0) .. " 支队伍", 0.84, 0.82, 0.78)
                end
                if #activeRules >= 2 then
                    GameTooltip:AddLine("同一队伍可命中多条规则，总数按队伍去重。", 0.65, 0.63, 0.58, true)
                end
            end
        end
    end
    GameTooltip:Show()
end

local function onLeave(b)
    b.jcHover, b.jcPushed = false, false
    GameTooltip:Hide()
    applyState(b)
end

local function onDown(b)
    b.jcPushed = true
    applyState(b)
end

local function onUp(b)
    b.jcPushed = false
    applyState(b)
end

local function button(f, key)
    local name = "jcLFGBar" .. key
    local b = _G[name]
    if not b then
        b = CreateFrame("Button", name, f)
    end
    buttons[key] = b
    return b
end

local function openMenu(owner, build)
    local ok, err = pcall(MenuUtil.CreateContextMenu, owner, build)
    if not ok then P.Say("菜单打不开：" .. tostring(err)) end
end

-- 密语模板要把 classFilename 翻成中文职业名；Data.lua 在 Bar.lua 之前加载，
-- 所以在这里导出，调用发生在运行时，不存在加载顺序问题。
function B.ClassLabel(token)
    return CLASS_LABEL[token] or (type(token) == "string" and token or "")
end

local function classesLabel(set)
    local n = 0
    for _ in pairs(set or {}) do n = n + 1 end
    return n
end

-- 多选面板：自己画，勾在行首，标题带「已选 N」 ---------------------------

local menu, menuCatcher, menuField, menuOwner
local menuRows = {}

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

-- 菜单外点一下就收：一层全屏的透明帧，位于面板下面、其余东西上面。
local function catcher()
    if menuCatcher then return menuCatcher end
    local name = "jcLFGMenuCatcher" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide
            and value ~= _G[name] and string.find(key, "^jcLFGMenuCatcher") then
            value:Hide()
        end
    end
    local c = _G[name] or CreateFrame("Frame", name, UIParent)
    c:SetAllPoints(UIParent)
    c:SetFrameStrata("FULLSCREEN_DIALOG")
    c:SetFrameLevel(40)
    c:EnableMouse(true)
    c:SetScript("OnMouseDown", function() B.CloseMenu() end)
    c:Hide()
    menuCatcher = c
    return c
end

local function menuRow(p, y)
    local b = CreateFrame("Button", nil, p)
    b:SetHeight(16)
    b:SetPoint("TOPLEFT", p, "TOPLEFT", 8, y)
    b:SetPoint("TOPRIGHT", p, "TOPRIGHT", -8, y)

    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD")
    hl:SetAllPoints(b)

    -- 字体里没有 ✓，勾是贴图（和过滤面板用同一画法）
    local mark = b:CreateTexture(nil, "ARTWORK")
    mark:SetTexture(WHITE)
    mark:SetSize(7, 7)
    mark:SetPoint("LEFT", b, "LEFT", 3, 0)
    mark:SetVertexColor(0.88, 0.74, 0.36)
    mark:Hide()
    b.jcMark = mark

    local label = b:CreateFontString(nil, "OVERLAY", FONT)
    label:SetPoint("LEFT", b, "LEFT", 15, 0)
    label:SetJustifyH("LEFT")
    b.jcLabel = label
    return b
end

local function buildMenu()
    if menu then return menu end
    local name = "jcLFGClassMenu" .. tostring(P.GEN)
    for key, value in pairs(_G) do
        if type(key) == "string" and type(value) == "table" and value.Hide
            and value ~= _G[name] and string.find(key, "^jcLFGClassMenu") then
            value:Hide()
        end
    end
    local p = _G[name] or CreateFrame("Frame", name, UIParent)
    p:SetWidth(MENU_W)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetFrameLevel(41)
    p:EnableMouse(true)
    skin(p)

    local title = p:CreateFontString(nil, "OVERLAY", FONT)
    title:SetPoint("TOPLEFT", p, "TOPLEFT", 10, -8)
    title:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, -8)
    title:SetJustifyH("LEFT")
    title:SetTextColor(0.86, 0.73, 0.42)
    p.jcTitle = title

    local y = -28
    menuRows = {}
    for _, row in ipairs(CLASSES) do
        local token = row[1]
        local b = menuRow(p, y)
        b.jcLabel:SetText(row[2])
        b:SetScript("OnClick", function() B.ToggleClass(menuField, token) end)
        menuRows[token] = b
        y = y - 16
    end

    y = y - 2
    local divider = p:CreateTexture(nil, "ARTWORK")
    divider:SetTexture(WHITE)
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", p, "TOPLEFT", 10, y)
    divider:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, y)
    divider:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    divider:SetAlpha(0.5)

    y = y - 4
    local clear = menuRow(p, y)
    clear.jcLabel:SetText("清空这一类")
    clear.jcLabel:SetTextColor(0.86, 0.54, 0.42)
    clear:SetScript("OnClick", function() B.ClearClass(menuField) end)

    y = y - 16
    local done = menuRow(p, y)
    done.jcLabel:SetText("完成")
    done.jcLabel:SetTextColor(0.80, 0.76, 0.62)
    done:SetScript("OnClick", function() B.CloseMenu() end)

    p:SetHeight(-y + 22)
    p:SetScript("OnHide", function()
        if menuCatcher then menuCatcher:Hide() end
    end)
    table.insert(UISpecialFrames, name)
    menu = p
    return p
end

function B.MenuRefresh()
    if not menu or not menu:IsShown() or not menuField then return end
    local s = P.Filter.Settings()
    local set = s[menuField] or {}
    menu.jcTitle:SetText(((menuField == "classes") and "包含职业" or "排除职业") .. " · 已选 " .. classesLabel(set))
    for token, row in pairs(menuRows) do
        if set[token] then row.jcMark:Show() else row.jcMark:Hide() end
    end
end

function B.CloseMenu()
    if menu then menu:Hide() end
    if menuCatcher then menuCatcher:Hide() end
end

function B.OpenMenu(field, owner)
    local p = buildMenu()
    if p:IsShown() and menuOwner == owner then
        B.CloseMenu()
        return
    end
    menuField, menuOwner = field, owner
    if P.FilterMenu and P.FilterMenu.Hide then P.FilterMenu.Hide() end
    if P.Block and P.Block.panel then P.Block.panel:Hide() end
    p:ClearAllPoints()
    -- 锚在按钮上：位置只跟按钮走，和光标无关
    p:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -5)
    p:Show()
    B.MenuRefresh()
end

function B.ToggleClass(field, token)
    local s = P.Filter.Settings()
    local set = s[field]
    if type(set) ~= "table" then set = {} end
    local otherKey = (field == "classes") and "excludeClasses" or "classes"
    if set[token] then
        set[token] = nil
    else
        set[token] = true
        local oset = s[otherKey]
        if type(oset) == "table" then
            oset[token] = nil
            if not next(oset) then s[otherKey] = nil end
        end
    end
    s[field] = next(set) and set or nil
    P.Changed()
    B.Refresh()
    B.MenuRefresh()
end

function B.ClearClass(field)
    local s = P.Filter.Settings()
    s[field] = nil
    P.Changed()
    B.Refresh()
    B.MenuRefresh()
end

-- 排序：单选，点完就收，用原生菜单
-- 注意：这个客户端的 MenuUtil.CreateRadio 会崩（Blizzard_Menu/MenuTemplates.lua:358 调 nil），
-- 所以这里用 CreateButton + 文字标记，选中的那条前面打「·」。
local function openSort(owner)
    openMenu(owner, function(_, root)
        local s = P.Filter.Settings()
        root:CreateTitle("排序（当前：" .. SORT_LABEL[s.sort or "native"] .. "）")
        for _, row in ipairs(SORTS) do
            local cur = ((s.sort or "native") == row[1])
            root:CreateButton((cur and "· " or "   ") .. row[2], function()
                local t = P.Filter.Settings()
                t.sort = (row[1] == "native") and nil or row[1]
                P.Changed()
                B.Refresh()
            end)
        end
    end)
end

-- 文案 ----------------------------------------------------------------

local function refreshLabels()
    local s = P.Filter.Settings()
    local short = (mode == "one")

    local b = buttons.classes
    if b then
        -- 不带空格：80 宽按钮可用文字宽 72，「包含 10 项」实测 73.6 会超，改成「包含10项」是 64.0
        b.jcText:SetText(s.classes and ("包含" .. classesLabel(s.classes) .. "项") or (short and "包含" or "包含职业"))
        setActive(b, s.classes ~= nil)
    end
    b = buttons.excludeClasses
    if b then
        b.jcText:SetText(s.excludeClasses and ("排除" .. classesLabel(s.excludeClasses) .. "项") or (short and "排除" or "排除职业"))
        setActive(b, s.excludeClasses ~= nil)
    end
    b = buttons.sort
    if b then
        -- 存档里若留着已不存在的排序值，旧的 nil 拼接会中断整段设置；
        -- 先归一再显示，并显式 Show，防止热载后上一代把字藏掉留下空白按钮。
        local sort = (type(s.sort) == "string" and SORT_LABEL[s.sort]) and s.sort or nil
        b.jcText:SetText(sort and ("排序·" .. (SORT_SHORT[sort] or SORT_LABEL[sort])) or "排序")
        b.jcText:Show()
        setActive(b, sort ~= nil)
    end
    b = buttons.block
    if b then
        local n = P.Block.Count()
        b.jcText:SetText(n > 0 and ("名单 " .. n) or (short and "名单" or "屏蔽名单"))
        setActive(b, n > 0)
    end
    b = buttons.clear
    if b then
        b.jcText:SetText(short and "清空" or "全部清空")
        setActive(b, false)
    end
    for _, spec in ipairs({ { "wantTank", "坦克" }, { "wantHealer", "治疗" }, { "wantDps", "输出" } }) do
        local chip = buttons[spec[1]]
        if chip then setActive(chip, s[spec[1]] == true) end
    end
    if buttons.filter then
        local cnt = P.Filter.PanelActiveCount and P.Filter.PanelActiveCount() or 0
        buttons.filter.jcText:SetText(cnt > 0 and ("过滤·" .. cnt) or "过滤")
        setActive(buttons.filter, cnt > 0)
    end
end

function B.Refresh()
    local f = _G.LFGBrowseFrame
    if type(f) ~= "table" then return end
    refreshLabels()
end

-- 清空过滤：只清筛选条件，屏蔽名单不动
function B.ClearFilter()
    P.Filter.Reset()
    B.Refresh()
    B.MenuRefresh()
    if P.FilterMenu and P.FilterMenu.Refresh then P.FilterMenu.Refresh() end
end

-- 搭出来 --------------------------------------------------------------

local function freeSpace(f)
    local sb = f.ScrollBox
    if not sb then return 0 end
    local top = sb:GetTop()
    if type(top) ~= "number" then return 0 end
    local lowest
    for _, key in ipairs({ "CategoryDropdown", "ActivityDropdown", "RefreshButton", "OptionsButton" }) do
        local c = f[key]
        local bottom = c and c.GetBottom and c:GetBottom()
        if type(bottom) == "number" and (lowest == nil or bottom < lowest) then lowest = bottom end
    end
    if lowest == nil then return 0 end
    -- 原生最低控件的底边 到 列表顶边 之间还剩多少
    return lowest - top
end

-- 等宽网格（审美定稿 W87）：所有按钮 80×18、列间距 4、整组贴右，右边缘固定在 x=452。
-- 于是四列的右边缘必然落在 200 / 284 / 368 / 452，两排形成四条笔直纵列：
--   上排  全部清空 120-200 ｜ 包含职业 204-284 ｜ 排除职业 288-368 ｜ 排序 372-452
--   下排  坦克     120-200 ｜ 治疗     204-284 ｜ 输出     288-368 ｜ 过滤 372-452
-- 左边空出来的 97px 什么都不放。按钮宽度固定，文字变了也不会挤动别人。
-- 文字可用宽度 = 80 - 2×4 = 72，所有状态都要满足（见 refreshLabels 的短文案）。
local BW = 80
-- 顺序是「从右往左数」：layoutRight 把首项贴在 452，后面一路往左。
-- 所以第一项 = 第 4 列（372-452），最后一项 = 第 1 列（120-200）。
local ROW1 = {
    -- 第 4 列 372-452
    { key = "sort", width = BW, name = "排序", tip = { "排序", "默认保持原生顺序；其余按等级/人数/发布时间重排。" } },
    -- 第 3 列 288-368
    { key = "excludeClasses", width = BW, name = "排除职业", tip = { "排除职业", "队里有这些职业就不显示。可多选，面板不关。" } },
    -- 第 2 列 204-284
    { key = "classes", width = BW, name = "包含职业", tip = { "包含职业", "队里要凑齐这些职业才显示。可多选，面板不关。" } },
    -- 第 1 列 120-200（坦克按钮正上方）
    { key = "clear", width = BW, name = "全部清空", tip = { "全部清空", "清空临时过滤条件（职责、职业、排序、等级、人数、搜索等）；屏蔽规则与屏蔽名单不动。" } },
}
local ROW2 = {
    { key = "filter", width = BW, name = "过滤", tip = { "过滤", "等级、人数、多项活动/超时屏蔽、搜索、密语管理、屏蔽名单都在这里。" } },
    { key = "wantDps", width = BW, name = "输出", tip = { "输出", "只看还缺输出的队伍；有队伍时只看能打输出的人；单人列出自己时两者都显示。" } },
    { key = "wantHealer", width = BW, name = "治疗", tip = { "治疗", "只看还缺治疗的队伍；有队伍时只看能当治疗的人；单人列出自己时两者都显示。" } },
    { key = "wantTank", width = BW, name = "坦克", tip = { "坦克", "只看还缺坦克的队伍；有队伍时只看能当坦克的人；单人列出自己时两者都显示。" } },
}
-- 一行放不下两行时退回单行（短文案）
local ROW2_SHORT = {
    { key = "classes", width = 52, name = "包含" },
    { key = "excludeClasses", width = 52, name = "排除" },
    { key = "sort", width = 52, name = "排序" },
    { key = "wantTank", width = 40, name = "坦克" },
    { key = "wantHealer", width = 40, name = "治疗" },
    { key = "wantDps", width = 40, name = "输出" },
    { key = "filter", width = 52, name = "过滤" },
    { key = "clear", width = 40, name = "清空" },
}

local function onClick(b, spec)
    b:SetScript("OnClick", function(self)
        local key = spec.key
        if key == "wantTank" or key == "wantHealer" or key == "wantDps" then
            local s = P.Filter.Settings()
            s[key] = not s[key] or nil
            P.Changed()
            refreshLabels()
            return
        end
        if key == "filter" then
            if P.FilterMenu and P.FilterMenu.Toggle then P.FilterMenu.Toggle(self) end
            return
        end
        if key == "block" then
            if P.Block and P.Block.TogglePanel then P.Block.TogglePanel() end
            return
        end
        if key == "clear" then
            B.ClearFilter()
            return
        end
        if key == "sort" then
            openSort(self)
            return
        end
        if key == "classes" or key == "excludeClasses" then
            B.OpenMenu(key, self)
            return
        end
    end)
end

local function prep(f, spec)
    local b = button(f, spec.key)
    b.jcSpec = spec
    -- 按钮挂在 LFGBrowseFrame 上，而原生列表那几层子帧在 MEDIUM 的 400/500 层，
    -- 光调 frame level 抬不过去（会被列表背景整片盖住，看起来像按钮消失了）。
    -- 升到 HIGH 层：压过 MEDIUM 500，又低于菜单/面板用的 FULLSCREEN_DIALOG。
    b:SetFrameStrata("HIGH")
    b:SetFrameLevel(20)
    b:ClearAllPoints()
    dress(b, spec.width, spec.name)
    onClick(b, spec)
    b:SetScript("OnEnter", onEnter)
    b:SetScript("OnLeave", onLeave)
    b:SetScript("OnMouseDown", onDown)
    b:SetScript("OnMouseUp", onUp)
    b:Show()
    return b
end

-- 从右往左排，首项贴 anchorFrame 的右上角（右对齐到列表右边缘）
-- 贴右等宽网格：水平以窗口自身为准（右边缘固定），垂直以列表顶边为准。
-- 水平不能跟着 ScrollBox 走：列表条数少到不出滚动条时它会宽 16px（452→468），按钮就横移了。
-- 窗口右边缘是 474，偏移 -22 得到目标右边缘 452。
local BAR_RIGHT_FROM_FRAME = -22

local function layoutGrid(f, list, yFrame, ay)
    local prev
    for _, spec in ipairs(list) do
        local b = prep(f, spec)
        if prev then
            b:SetPoint("RIGHT", prev, "LEFT", -(spec.gap or GAP), 0)
        else
            b:SetPoint("RIGHT", f, "RIGHT", BAR_RIGHT_FROM_FRAME, 0)
        end
        b:SetPoint("BOTTOM", yFrame, "TOP", 0, ay)
        prev = b
    end
    return prev
end

local function layoutRight(f, list, anchorFrame, ax, ay)
    local prev
    for _, spec in ipairs(list) do
        local b = prep(f, spec)
        local gap = spec.gap or GAP
        if prev then
            b:SetPoint("BOTTOMRIGHT", prev, "BOTTOMLEFT", -gap, 0)
        else
            b:SetPoint("BOTTOMRIGHT", anchorFrame, "TOPRIGHT", ax, ay)
        end
        prev = b
    end
    return prev
end

-- 从左往右排：首项贴 frame 的左上角（y 向上为正），后面按 gap 依次右排
local function layoutLeftAt(f, list, frame, ax, ay)
    local prev
    for _, spec in ipairs(list) do
        local b = prep(f, spec)
        local gap = spec.gap or GAP
        if prev then
            b:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", gap, 0)
        else
            b:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", ax, ay)
        end
        prev = b
    end
    return prev
end

-- 从左往右排，首项贴 anchor 的左下角（下排左组跟「包含职业」同一条起点线）
local function layoutLeft(f, list, anchor)
    local prev
    for _, spec in ipairs(list) do
        local b = prep(f, spec)
        local gap = spec.gap or GAP
        if prev then
            b:SetPoint("TOPLEFT", prev, "TOPRIGHT", gap, 0)
        else
            b:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -ROW_GAP)
        end
        prev = b
    end
    return prev
end

-- 上一代留下的具名按钮（等级、人数、队长职业这些已删的）先全部收掉，本轮用到的再显示
local function hideOldButtons()
    for key, value in pairs(_G) do
        if type(key) == "string" and string.find(key, "^jcLFGBar") and type(value) == "table"
            and value.Hide then
            value:Hide()
        end
    end
end

function B.Build(f)
    if not f or not f.ScrollBox then return end
    local space = freeSpace(f)
    -- 两行要 BOTTOM + H + ROW_GAP + H = 4 + 14 + 3 + 14 = 35
    local needed = BOTTOM + H + ROW_GAP + H
    mode = (space >= needed) and "two" or "one"

    B.CloseMenu()
    buttons = {}
    hideOldButtons()
    -- 热载前那一代是无名按钮，收不掉名字就按“有 jcText 且不是本轮按钮”隐藏
    local kids = { f:GetChildren() }
    for i = 1, #kids do
        local c = kids[i]
        if type(c) == "table" and c.jcText and c.GetName and c:GetName() == nil then
            c:Hide()
        end
    end

    if mode == "two" then
        layoutGrid(f, ROW1, f.ScrollBox, BOTTOM + H + ROW_GAP)
        layoutGrid(f, ROW2, f.ScrollBox, BOTTOM)
    else
        layoutGrid(f, ROW2_SHORT, f.ScrollBox, BOTTOM)
    end
    refreshLabels()
    P.Bar.Mode = mode
    P.Bar.Space = space
    P.Bar.Needed = needed
end

-- 热载时先把上一代的多选面板和外点拦截层收掉，别留在屏幕上挡路
for key, value in pairs(_G) do
    if type(key) == "string" and type(value) == "table" and value.Hide
        and (string.find(key, "^jcLFGClassMenu") or string.find(key, "^jcLFGMenuCatcher")) then
        value:Hide()
    end
end
