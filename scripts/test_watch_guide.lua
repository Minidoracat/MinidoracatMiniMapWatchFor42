-- 地圖錶「取得方式」視窗的右欄版面（G.layout，2026-12-12 改版）：模組摘要（類別、耗電、作用）只在模組出現、
-- 「這台伺服器公開到哪」的說明排在摘要下方、第一個小標之前，列的值（機率、隨機標記）緊接在名稱後面、放不下才換行，
-- 標題圖示。入口、開放程度與框架守衛在 test_watch_client.lua 的「取得方式視窗」段。
-- 用法（repo 根目錄）：lua scripts/test_watch_guide.lua
local F = dofile("scripts/lib_watch_fakes.lua")
local check = F.check
F.mode = "client"

function getCore() return { getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end } end
function getTextManager()
    return { MeasureStringX = function(_, _, s) return #s * 7 end, getFontHeight = function() return 16 end }
end
function getScriptManager()
    return { FindItem = function(_, t) return F.scriptItem(t, { getNormalTexture = function() return "tex" end }) end }
end

local UI = F.installUI(17)
for _, k in ipairs({ "navList", "scrollPanel", "textWrap" }) do UI.CAPABILITIES[k] = true end
-- 換行替身：超過寬度就在 width/7 個字元處切（同 MeasureStringX 的 7px／字元）
UI.Text = { wrap = function(s, width)
    local n, out = math.max(1, math.floor(width / 7)), {}
    for i = 1, #s, n do out[#out + 1] = s:sub(i, i + n - 1) end
    return out
end }
local Widget = F.Element:derive("FakeGuideWidget")
function Widget:contentWidth() return self.width - 12 end
function Widget:scrollTo(el) self.scrolledTo = el end
function Widget:setYScroll(v) self.yscroll = v end
function Widget:setSelected(id) self.selected = id end
local function widget(o)
    local e = F.Element.new(Widget, o.x or 0, o.y or 0, o.width or 100, o.height or 100)
    for k, v in pairs(o) do if e[k] == nil then e[k] = v end end
    return e
end
UI.ScrollPanel, UI.NavList = { new = widget }, { new = widget }

require "MinidoracatWatch"
local W = MinidoracatWatchCore
local SB = SandboxVars.MinidoracatWatch
F.player("alice", 0)
require "MinidoracatWatch_Client"
F.load("client/MinidoracatWatch_Guide.lua")
local G = MinidoracatWatchGuide
local MOD = function(name) return "MinidoracatWatch.Module_" .. name end
local INDENT, WIDTH = 20, 2000

local function layout(t)
    local ops = G.layout(t, WIDTH)
    local texts = {}
    for _, o in ipairs(ops) do texts[#texts + 1] = o.text end
    return ops, texts
end
-- 第一個含 s 的文字 op 的位置與 op
local function find(ops, s)
    for i, o in ipairs(ops) do
        if o.text and o.text:find(s, 1, true) then return i, o end
    end
    return nil
end
local K = "IGUI_MinidoracatWatch_"

check(G.available(), "框架 rev 17＋NavList、開放程度 2：視窗開得了")

-- ===== 模組摘要：模組有類別、耗電、作用三行，排在名稱之後 =====
local ops = layout(MOD("Comm"))
local iName = find(ops, "item:" .. MOD("Comm"))
local iClass, oClass = find(ops, K .. "KV_Class|")
local iDrain, oDrain = find(ops, K .. "KV_Drain|")
local iDesc = find(ops, K .. "ModuleDesc_comm")
check(iName and iClass and iDrain and iDesc and iName < iClass and iClass < iDrain and iDrain < iDesc,
    "模組：名稱下方依序是類別、耗電、作用")
check(oClass and oDrain and oClass.text == K .. "KV_Class|" .. K .. "Class_standard" and oDrain.text:find(K .. "DrainPlus|", 1, true),
    "類別寫等級、耗電照這台伺服器的設定（C.drainText）")
local _, oWeight = find(layout(MOD("Weight1")), K .. "KV_ClassWeight")
check(oWeight ~= nil, "負重核心：類別寫「負重核心」")
SB.NeedBattery = false
local _, oNoBat = find(layout(MOD("Comm")), K .. "KV_Drain|")
check(oNoBat and oNoBat.text == K .. "KV_Drain|" .. K .. "DrainNoBattery", "不需要電池：耗電寫不耗電")
SB.NeedBattery = nil
for _, t in ipairs({ W.watchType("ValuTech"), W.CARD_TYPES.ext, W.BATTERY_TYPE }) do
    local o = layout(t)
    check(not find(o, K .. "KV_Class") and not find(o, K .. "KV_Drain") and not find(o, K .. "ModuleDesc_"),
        "不是模組（" .. t .. "）：沒有類別、耗電、作用")
end

-- ===== 公開程度的說明排在摘要下方、第一個小標（容器）之前 =====
local iNote = find(ops, K .. "Guide_NoteMethods")
local iLoot = find(ops, K .. "Guide_Loot")
check(iNote and iLoot and iDesc and iDesc < iNote and iNote < iLoot, "開放程度 2：「不公開機率」在作用之後、容器小標之前")
local oWatch = layout(W.watchType("Paws"))
local iWName, iWNote, iWLoot = find(oWatch, "item:"), find(oWatch, K .. "Guide_NoteMethods"), find(oWatch, K .. "Guide_Loot")
check(iWName and iWNote and iWLoot and iWName < iWNote and iWNote < iWLoot, "錶：說明直接接在名稱下方、容器小標之前")
check(oWatch[#oWatch].text ~= K .. "Guide_NoteMethods", "說明不再排在最後")

SB.AcquireGuide = 3
W.clientLists.drops, W.clientLists.dropCap = { { group = "police", item = "mod:comm", chance = 2 },
    { group = "worker", item = "mod:any", chance = 2 } }, 1
ops = layout(MOD("Comm"))
local iCap, iTier, iRLoot = find(ops, K .. "Guide_NoteCap|1"), find(ops, K .. "Guide_NoteTier"), find(ops, K .. "Guide_Loot")
local iRDesc = find(ops, K .. "ModuleDesc_comm")
check(iCap and iTier and iRDesc and iRLoot and iRDesc < iCap and iCap < iTier and iTier < iRLoot,
    "開放程度 3：每隻上限、稀有度說明都在容器小標之前")

-- ===== 列的值緊接名稱：x＝縮排＋名稱寬＋10，同一列；放不下就換行縮排 =====
local function valueAfter(name, value)
    local _, n = find(ops, name)
    local _, v = find(ops, value)
    return n and v and v.y == n.y and v.x == INDENT + #name * 7 + 10
end
check(valueAfter(K .. "Admin_Group_police", K .. "Guide_Pct|2"), "殭屍的機率緊接在類型名稱後面")
check(valueAfter(K .. "Admin_Group_worker", K .. "Guide_PctRandom|0.33"), "隨機標記緊接在類型名稱後面，不靠右")
local _, tierOp = find(ops, K .. "Tier_")
local _, place = find(ops, K .. "LootPlace_")
check(tierOp and place and tierOp.y == place.y and tierOp.x == INDENT + #place.text * 7 + 10, "容器的稀有度緊接在地點後面")
-- 名稱長到值放不下：值另起一列、縮排兩層
W.clientLists.drops = { { group = string.rep("g", 50), item = "mod:comm", chance = 2 } }
ops = G.layout(MOD("Comm"), 300)
local _, gName = find(ops, K .. "Admin_Group_ggg")
local _, gVal = find(ops, K .. "Guide_Pct|2")
check(gName and gVal and gVal.y > gName.y and gVal.x == INDENT * 2, "放不下：值換到下一列、縮排兩層")

SB.AcquireGuide, W.clientLists.drops, W.clientLists.dropCap = nil, nil, nil

-- ===== 視窗標題圖示 =====
G.open(0, MOD("Comm"))
check(G.win and G.win.icon == "document" and G.current == MOD("Comm"), "標題圖示是文件（document），選到指定的物品")
G.close()

F.finish("test_watch_guide")
