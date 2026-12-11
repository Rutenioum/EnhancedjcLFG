-- /jclfg: the whole control surface. Adding here instead of a window of our own keeps the
-- game's finder looking like the game's finder.

local ADDON, P = ...

local function trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function range(text)
    local lo, hi = string.match(text or "", "^(%d+)%s*%-%s*(%d+)$")
    if lo then return tonumber(lo), tonumber(hi) end
    local one = string.match(text or "", "^(%d+)$")
    if one then return tonumber(one), tonumber(one) end
    return nil
end

local function syncUI()
    P.Changed()
    if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
    if P.FilterMenu and P.FilterMenu.Refresh then P.FilterMenu.Refresh() end
end

local function status()
    local s = P.Filter.Settings()
    local r = P.Filter.BlockRules()
    local parts = {}
    if s.levelMin or s.levelMax then
        parts[#parts + 1] = "等级 " .. tostring(s.levelMin or 1) .. "-" .. tostring(s.levelMax or 60)
    end
    if s.sizeMin or s.sizeMax then
        parts[#parts + 1] = "人数 " .. tostring(s.sizeMin or 1) .. "-" .. tostring(s.sizeMax or 40)
    end
    local inGroup = P.Data.InGroup()
    local listed = (not inGroup) and P.Data.IsListed()
    local tail = inGroup and "能当" or (listed and "需要/能当" or "需要")
    if s.wantTank then parts[#parts + 1] = tail .. "坦克" end
    if s.wantHealer then parts[#parts + 1] = tail .. "治疗" end
    if s.wantDps then parts[#parts + 1] = tail .. "输出" end
    if s.q then parts[#parts + 1] = "搜索:" .. s.q end
    if s.newcomer then parts[#parts + 1] = "新手" end
    if s.hasNote then parts[#parts + 1] = "有备注" end
    local text = #parts > 0 and table.concat(parts, " · ") or "没有过滤条件"
    local stateText = inGroup and "当前有队伍，找队友" or (listed and "当前已列出自己，同时显示队伍和玩家" or "当前没队伍，找工作")
    P.Say(stateText .. "　过滤：" .. text)

    local rules = {}
    if r.multiAct then rules[#rules + 1] = "多项活动 ≥ " .. r.multiAct .. " 项" end
    if r.maxAgeMin then rules[#rules + 1] = "超时 ≥ " .. r.maxAgeMin .. " 分钟" end
    if r.blockAnyMember then rules[#rules + 1] = "队员在黑名单也屏蔽" end
    if #rules > 0 then
        P.Say("屏蔽规则：" .. table.concat(rules, " ｜ "))
    end
end

local function help()
    P.Say("等级 10-60 ｜ 人数 3-5 ｜ 多项活动 4 ｜ 超时 30 ｜ 全队屏蔽 ｜ 坦克 ｜ 治疗 ｜ 输出 ｜ 重置")
    P.Say("屏蔽 名字 ｜ 解除 名字 ｜ 名单 ｜ 清空屏蔽 ｜ 诊断 ｜ 兼容")
    P.Say("列表右上角「坦克 治疗 输出」三个开关随你有没有队伍改变含义；右边「过滤」点开是其余条件。")
end

-- 屏蔽：按键与命令走同一个入口 -----------------------------------------

-- The row's result, or nil when the row is gone (a rebuild between hover and press).
local function rowResult(row)
    local id = type(row) == "table" and row.resultID or nil
    if type(id) ~= "number" then return nil end
    return P.Data.Result(id)
end

-- One press: block the leader of the row the player is pointing at, or take them off the
-- list again when they are already on it.
function P.ToggleBlockRow()
    local row = P.Hooks and P.Hooks.CurrentRow and P.Hooks.CurrentRow()
    if not row then
        P.Say("没找到当前行：把鼠标停在一行队伍上再按 " .. (P.BLOCK_KEY or "") )
        return
    end
    local r = rowResult(row)
    local name = type(r) == "table" and type(r.lead) == "table" and r.lead.name or nil
    if type(name) ~= "string" or name == "" then
        P.Say("这一行没有队长名，跳过")
        return
    end
    if P.Block.IsBlocked(name) then
        local done, shown = P.Block.Unblock(name)
        if done then
            P.Say("已解除屏蔽：" .. tostring(shown))
            P.Changed()
        else
            P.Say("解除失败：" .. name)
        end
    else
        if P.Block.Block(name, r.lead.class, r.lead.level) then
            P.Say("已屏蔽：" .. name .. "（要放回来，在过滤面板底部「屏蔽名单」里点解除）")
            P.Changed()
        else
            P.Say("已经在名单里：" .. name)
        end
    end
end

-- What Bindings.xml calls: a binding can only reach a global.
function _G.jcLFG_BlockRow()
    if P.ToggleBlockRow then P.ToggleBlockRow() end
end

_G.BINDING_HEADER_JCLFG = "jcLFG"
_G.BINDING_NAME_JCLFG_BLOCK_ROW = "屏蔽 / 解除当前队伍的队长"

local function blockCommands(head, rest)
    if head == "屏蔽" or head == "block" then
        if rest == "" then P.Say("写法：/jclfg 屏蔽 名字"); return true end
        if P.Block.Block(rest) then
            P.Say("已屏蔽：" .. rest)
            P.Changed()
        else
            P.Say("已经在名单里，或者名字不可用：" .. rest)
        end
        return true
    end
    if head == "解除" or head == "unblock" then
        if rest == "" then P.Say("写法：/jclfg 解除 名字"); return true end
        local done, shown = P.Block.Unblock(rest)
        if done then
            P.Say("已解除屏蔽：" .. tostring(shown))
            P.Changed()
        else
            P.Say("名单里没有：" .. rest)
        end
        return true
    end
    if head == "名单" or head == "名单列表" or head == "list" then
        local who = P.Block.List()
        if #who == 0 then
            P.Say("屏蔽名单是空的")
        else
            local names = {}
            for i = 1, #who do names[#names + 1] = who[i].name end
            P.Say("屏蔽名单（" .. #who .. "）：" .. table.concat(names, "、"))
        end
        return true
    end
    if head == "清空屏蔽" or head == "clearblock" then
        local n = P.Block.Clear()
        P.Say("已清空屏蔽名单，共 " .. n .. " 个")
        if n > 0 then P.Changed() end
        return true
    end
    return false
end

local function handle(msg)
    local text = trim(msg)
    if text == "" then status() return end

    local head, rest = string.match(text, "^(%S+)%s*(.*)$")
    head = string.lower(head or "")

    if blockCommands(head, rest) then return end

    if head == "等级" or head == "level" then
        local s = P.Filter.Settings()
        if rest == "" then
            P.Say(s.levelMin and ("等级 " .. s.levelMin .. "-" .. s.levelMax) or "没设等级")
            return
        end
        if rest == "清" or rest == "clear" then
            s.levelMin, s.levelMax = nil, nil
            P.Say("等级条件已清除"); syncUI(); return
        end
        local lo, hi = range(rest)
        if not lo or lo < 1 or hi > 60 or lo > hi then P.Say("写法：/jclfg 等级 10-60"); return end
        s.levelMin, s.levelMax = lo, hi
        P.Say("等级 " .. lo .. "-" .. hi); syncUI(); return
    end

    if head == "人数" or head == "size" then
        local s = P.Filter.Settings()
        if rest == "清" or rest == "clear" then
            s.sizeMin, s.sizeMax = nil, nil
            P.Say("人数条件已清除"); syncUI(); return
        end
        local lo, hi = range(rest)
        if not lo or lo < 1 or hi > 40 or lo > hi then P.Say("写法：/jclfg 人数 3-5"); return end
        s.sizeMin, s.sizeMax = lo, hi
        P.Say("人数 " .. lo .. "-" .. hi); syncUI(); return
    end

    if head == "多项活动" or head == "多活动" or head == "multi" then
        local r = P.Filter.BlockRules()
        if rest == "" then
            P.Say(r.multiAct and ("多项活动屏蔽：活动数 ≥ " .. r.multiAct .. " 项") or "没设多项活动屏蔽")
            return
        end
        if rest == "清" or rest == "clear" then
            r.multiAct = nil
            P.Say("多项活动屏蔽已清除"); syncUI(); return
        end
        local n = tonumber(rest)
        if not n or n ~= math.floor(n) or n < 2 or n > 99 then
            P.Say("写法：/jclfg 多项活动 4（填 2-99 的整数，或 /jclfg 多项活动 清）"); return
        end
        r.multiAct = n
        P.Say("已开启多项活动屏蔽：活动数 ≥ " .. n .. " 项"); syncUI(); return
    end

    if head == "超时" or head == "age" then
        local r = P.Filter.BlockRules()
        if rest == "" then
            P.Say(r.maxAgeMin and ("超时屏蔽：挂单 ≥ " .. r.maxAgeMin .. " 分钟") or "没设超时屏蔽")
            return
        end
        if rest == "清" or rest == "clear" then
            r.maxAgeMin = nil
            P.Say("超时屏蔽已清除"); syncUI(); return
        end
        local n = tonumber(rest)
        if not n or n ~= math.floor(n) or n < 1 or n > 999 then
            P.Say("写法：/jclfg 超时 30（填 1-999 的整数分钟，或 /jclfg 超时 清）"); return
        end
        r.maxAgeMin = n
        P.Say("已开启超时屏蔽：挂单 ≥ " .. n .. " 分钟"); syncUI(); return
    end

    if head == "全队屏蔽" or head == "blockany" then
        local r = P.Filter.BlockRules()
        if r.blockAnyMember == true then r.blockAnyMember = nil else r.blockAnyMember = true end
        P.Say(r.blockAnyMember and "已开启：队员在黑名单也屏蔽" or "已关闭：屏蔽名单仅看队长")
        syncUI()
        return
    end

    local toggles = {
        ["坦"] = "wantTank", ["坦克"] = "wantTank", ["tank"] = "wantTank",
        ["疗"] = "wantHealer", ["治疗"] = "wantHealer", ["healer"] = "wantHealer",
        ["攻"] = "wantDps", ["输出"] = "wantDps", ["dps"] = "wantDps",
    }
    local key = toggles[head]
    if key then
        local s = P.Filter.Settings()
        s[key] = not s[key]
        P.Say((s[key] and "已打开：" or "已关闭：") .. head)
        syncUI()
        return
    end

    if head == "兼容" or head == "safe" then
        local db = P.Settings()
        db.safeMode = not db.safeMode
        if P.Bar and P.Bar.Refresh then P.Bar.Refresh() end
        if db.safeMode then
            P.Say("兼容模式已开：不再改写暴雪列表，筛选与行内装饰全部关闭（只保留按钮和面板）")
            P.Say("要恢复：/jclfg 兼容，或 /reload 后再说")
        else
            P.Say("兼容模式已关：筛选恢复（重新打开一次面板生效）")
        end
        return
    end

    if head == "诊断" or head == "diag" then
        local i = P.Hooks and P.Hooks.ProbeInfo and P.Hooks.ProbeInfo() or nil
        if type(i) ~= "table" then
            P.Say("先打开「寻求组队」窗口，再跑 /jclfg 诊断")
            return
        end
        local word = ({ clean = "干净（过滤生效）", restricted = "受限（已让路给原生）",
            unknown = "判不准（还没搜索结果，按让路处理）" })[i.secret] or i.secret
        P.Say("v" .. tostring(i.version) .. " ｜ 探测：" .. word)
        P.Say("结果 " .. i.results .. " 条 ｜ 机密值接口：" .. (i.canSecret and "有" or "无")
            .. " ｜ 槽位已包装：" .. (i.wrapped and "是" or "否")
            .. " ｜ 观察点已挂：" .. (i.hooked and "是" or "否")
            .. " ｜ 兼容模式：" .. (i.safe and "开" or "关"))
        return
    end

    if head == "重置" or head == "reset" then
        P.Filter.Reset()
        P.Say("过滤条件已重置"); return
    end

    help()
end

SLASH_JCLFG1 = "/jclfg"
SLASH_JCLFG2 = "/jcl"
SLASH_JCLFG3 = "/ejclfg"
SlashCmdList.JCLFG = handle

-- 默认按键 -------------------------------------------------------------
--
-- CTRL-SHIFT-B：B 是背包，单独按和 SHIFT-B 都被游戏占了，CTRL/ALT 组合在 1.60.1 上没被占用
-- （进游戏用 GetBindingAction 逐个查过）。只在玩家自己没绑这个键时写一次，之后就是玩家的。

P.BLOCK_KEY = "CTRL-SHIFT-B"

local function setUpDefaultKey()
    if type(SetBinding) ~= "function" or type(GetBindingAction) ~= "function" then return end
    local ok, current = pcall(GetBindingAction, P.BLOCK_KEY)
    if not ok or current ~= "" then return end
    if not pcall(SetBinding, P.BLOCK_KEY, "JCLFG_BLOCK_ROW") then return end
    if type(SaveBindings) == "function" and type(GetCurrentBindingSet) == "function" then
        pcall(SaveBindings, GetCurrentBindingSet())
    end
    P.Say("「屏蔽当前队伍」已绑定 " .. P.BLOCK_KEY .. "（键位设置里可改）")
end

P.On("PLAYER_LOGIN", setUpDefaultKey)
