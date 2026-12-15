-- MinidoracatWatch_Panel.lua：手錶面板。資訊架構照設計稿 panel.mjs 與 2026-12 改版稿（標題列、橫幅、錶面＋槽位（每格標
-- 等級與模組名）、槽位檢視、功能清單、電量列），七款皮膚照 MinidoracatWatch_Skins.lua。元件一律用家族 UI 框架（規劃書 §0）：
-- UI.Window（標題＝錶名、icon＝錶的貼圖、內建關閉鈕、ISLayoutManager 存讀位置）、UI.Button、UI.Table（模組清單）、
-- UI.Checkbox（付費確認頁的自動續租）、UI.Icons、UI.Toast、UI.Focus（Window 自動接手鍵盤與手把）。地圖錶專用的繪製：
-- 錶面與槽位外形（media/ui/MinidoracatWatch 的貼圖）、等級／狀態膠囊、功能清單、資訊框、橫幅底、各款裝飾——框架沒有
-- 對應元件，用 theme token＋Skin＋Icons 組出來。
-- 面板只讀錶的 modData 與解鎖狀態、送請求（MinidoracatWatch_Client.lua 的 request*）；所有突變在伺服器（單機在本機）。
-- 安裝入口：選空槽後在檢視區的模組清單選一種、按「安裝模組」，或把背包裡的模組拖到槽位（ISMouseDrag.dragging，照
-- ISHotbar.lua:18-41、:631-638：放開時 onMouseUp 讀拖曳清單，背包面板在自己的 update 才清掉，ISInventoryPane.lua:1880-1956）。
-- 沒戴錶時面板縮窄，只列背包裡的地圖手錶（各一顆「戴上」）與「查看取得方式」。
-- 槽位區是一個 Focus 目標（_focusKind="button"）：方向鍵／手把方向在槽位間移動游標、Enter／A 選取（focusRect 只框游標那格）。
require "ISUI/ISUIElement"
require "ISUI/ISLayoutManager"
require "MinidoracatWatch_Client"
require "MinidoracatWatch_PayClient"
require "MinidoracatWatch_Skins"
require "MinidoracatWatch_Sound"
local W, C = MinidoracatWatchCore, MinidoracatWatchClient
local S = C.Skins

local panel -- 單例
local lastX, lastY -- 這次遊戲關掉面板時的位置（ISLayoutManager 只在存檔時寫 ini，重開沿用這個）
local LAYOUT_NAME = "MinidoracatWatchPanel"
local PAD, GAP = 14, 10
local PANEL_W, LEFT_W = 740, 290
local INSP_X = PAD + LEFT_W + 18
local INSP_MIN_H = 300
local FOOT_TEXT_MIN = 200 -- 底部電量說明至少這麼寬；按鈕排完剩不到就改成文字一列、按鈕排在下面
local SOCK, ADDON, ADDON_GAP = 56, 40, 8
-- 負重列：三格對齊錶面三欄；44px 才畫得出 I／II／III 等級標籤。wt1..wt3 固定在 W.slotList 第 7..9 格，其他 MOD 的槽位接在後面
local WEIGHT_SOCK, WEIGHT_SLOTS = 44, 3
local DIAL = 64
local SCAN_MS = 250
local MAX_ACTIONS = 8 -- 付費按鈕（最多 3 顆）＋解鎖卡＋拆下
local MOD_ROWS = 5 -- 模組清單最多同時顯示幾列（多的捲動）
local EMPTY_W, WEAR_MAX = 420, 6 -- 沒戴錶時的面板寬度、最多列幾支背包裡的錶
local BAR_W = 160 -- 電量列文字下方的電量條
local BUSY_TYPE = "ISMinidoracatWatchAction"
local FEATURES = { "minimap", "poi", "nav", "share", "scan", "zombie", "light" } -- 方向箭頭跟著導航，不另列
local function volText(v) return string.format("%d%%", v) end
local TIER_TOKEN = { std = "tierStd", ext = "tierExt", adv = "tierAdv", core = "tierCore", addon = "tierAddon",
    orphan = "tierOrphan", wt1 = "tierWeight", wt2 = "tierWeight", wt3 = "tierWeight" }
-- 模組清單由高等級排到低等級，左緣色條用和槽位外框同色的等級色。負重槽只收自己那一階，排在哪都一樣
local CLASS_ORDER = { "core", "advanced", "standard", "weight3", "weight2", "weight1" }
local CLASS_TOKEN = { standard = "tierStd", advanced = "tierAdv", core = "tierCore", weight1 = "tierWeight",
    weight2 = "tierWeight", weight3 = "tierWeight" }
-- 篩選列：全部＋由低到高的等級；只列出選取的槽位收的等級
local FILTERS = { "all", "standard", "advanced", "core" }
-- 付費按鈕的圖示（C.Pay.ui 的 id → UI.Icons key）
local PAY_ICON = { rent = "clock", renew = "clock", buy = "infinity", pay = "check", agree = "check", autoOn = "clock",
    autoOff = "pause", check = "reload", remove = "screwdriver", card = "card" }
-- 沒電畫電池：恢復方法是換電池，不是換槽位（和停用的暫停分開）
local STATUS_ICON = { active = "check", rent = "clock", paused = "pause", dead = "battery", locked = "lock", empty = "plus",
    lapsed = "clock", off = "close", Installing = "screwdriver", Removing = "screwdriver" }
local PAUSE_REASONS = { [W.REASON_PAUSED] = true, [W.REASON_DEAD] = true, [W.REASON_NO_BATTERY] = true,
    [W.REASON_LOOK] = true }
local TEX_DIR = "media/ui/MinidoracatWatch/"

-- 選用的字型／透明度參數用 ... 接（Kahlua 不補 nil，少傳的呼叫才不會錯位）
local function fontH(...)
    local f = ...
    return getTextManager():getFontHeight(f or UIFont.Small)
end
local function measure(s, ...)
    local f = ...
    return getTextManager():MeasureStringX(f or UIFont.Small, s)
end
-- 放不下就截字（UI.Text.fit，框架 rev 11 起；沒有就不截）。fit 不快取：只在 scan／文字變了時呼叫，不在每幀呼叫
local function fitTo(s, room)
    local UI = MinidoracatUI and MinidoracatUI.v1
    if measure(s) > room and UI and UI.Text and UI.Text.fit then return UI.Text.fit(s, room, UIFont.Small) end
    return s
end

-- ===== 文字換行（依實際字寬；CJK 沒有空格也能斷）=====
-- 框架 rev 16 起有 UI.Text.wrap（CAPABILITIES.textWrap）：用中日韓碼位範圍判斷能不能逐字斷、有行首行尾禁則，
-- 結果依 (字型, 寬度, 文字) 快取；有就用它。2026-10-10 俄文實機：下面這份退路只看是不是 ASCII，「участки」被拆成
-- 「участк／и」（家族 pitfalls「逐字斷行要看中日韓碼位範圍」）。
-- ponytail: 退路只給 rev 14／15 的框架，照舊只看 ASCII（非 ASCII 的拉丁、西里爾字會從單字中間斷）；要修就照框架 TextWrap 解碼碼位。
-- 退路：Kahlua 的字串是 Java String，sub／#／byte 以字元計，結果依 (寬度, 文字) 快取。斷點落在兩個 ASCII 字元中間
-- （英文單字、數字）才退回前一個空格；其他字兩字之間直接斷。
local wrapCache, wrapCount = {}, 0
local function wrap(text, width)
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.CAPABILITIES and UI.CAPABILITIES.textWrap == true and UI.Text and UI.Text.wrap then
        return UI.Text.wrap(text, width, UIFont.Small)
    end
    local byW = wrapCache[width]
    local hit = byW and byW[text]
    if hit then return hit end
    if wrapCount > 200 then wrapCache, wrapCount = {}, 0 end
    local tm, f = getTextManager(), UIFont.Small
    local lines, n, start = {}, #text, 1
    while start <= n do
        if tm:MeasureStringX(f, text:sub(start, n)) <= width then
            lines[#lines + 1] = text:sub(start, n)
            break
        end
        local lo, hi = start, n
        while lo < hi do
            local mid = math.floor((lo + hi + 1) / 2)
            if tm:MeasureStringX(f, text:sub(start, mid)) <= width then lo = mid else hi = mid - 1 end
        end
        local stop = lo
        local a, b = text:byte(stop), text:byte(stop + 1)
        if a and b and a < 128 and b < 128 and a ~= 32 and b ~= 32 then
            for k = stop, start + 1, -1 do
                if text:sub(k, k) == " " then stop = k; break end
            end
        end
        lines[#lines + 1] = text:sub(start, stop)
        start = stop + 1
        while text:sub(start, start) == " " do start = start + 1 end
    end
    wrapCache[width] = wrapCache[width] or {}
    wrapCache[width][text] = lines
    wrapCount = wrapCount + 1
    return lines
end

-- ===== 槽位與模組的文字 =====
local className, drainText, classLine = C.className, C.drainText, C.classLine -- MinidoracatWatch_Client.lua
local function acceptsText(slot)
    local parts = {}
    for i, c in ipairs(slot.acceptsList) do parts[i] = className(c) end
    return table.concat(parts, getText("IGUI_MinidoracatWatch_ListSep"))
end

-- 核心的說明列（物品停留說明用，C.coreLines）：{ { 文字, 樣式 }... }，樣式 false＝一般、true＝警示、"dim"＝次要；
-- 不是核心回 nil。負重核心：類別、階級、加成（照沙盒；負重核心關閉時改寫伺服器已關閉）、耗電；節能核心：類別、耗電、
-- 耐力與保留小地圖（C.ecoLines）。最後一列寫要什麼條件才有作用
local function coreLines(def)
    local tier = W.WEIGHT_CLASSES[def.class]
    if not tier and def.id ~= "eco" then return nil end
    local out = { { classLine(def), false } }
    if tier then
        out[2] = { getText("IGUI_MinidoracatWatch_KV_Tier", C.ROMAN[tier]), false }
        if W.moduleOff(def) then
            out[3] = { getText("IGUI_MinidoracatWatch_Tip_FeatureOff", getText("IGUI_MinidoracatWatch_WeightCores")), true }
        else
            out[3] = { getText("IGUI_MinidoracatWatch_KV_Bonus", C.unitsText(W.weightUnits(tier))), false }
        end
    end
    out[#out + 1] = { getText("IGUI_MinidoracatWatch_KV_Drain", drainText(def)), false }
    if not tier then
        for _, s in ipairs(C.ecoLines()) do out[#out + 1] = { s, false } end
    end
    out[#out + 1] = { getText(tier and "IGUI_MinidoracatWatch_WeightNeeds" or "IGUI_MinidoracatWatch_EcoNeeds"), "dim" }
    return out
end
C.coreLines = coreLines -- 物品停留說明（_Hud.lua）同一份文字

-- 原版按鈕提示是 ISRichTextPanel，只在空格斷行，所以中日文先用 wrap 斷好再以 <LINE> 接起來；
-- 不能用 \n：ISButton 看到 \n 就把行寬放到 1000、不再換行（ISButton.lua:326-330）
local TIP_W = 300 -- ISButton 給提示的行寬（ISButton.lua:329）

-- 功能清單「需要 X 模組」按鈕的滑過說明：去哪裡找、哪些殭屍會帶、能不能製作（C.acquireLines），每句各自斷成 TIP_W 再以 <LINE>
-- 接起來；「取得方式」視窗開得了時多一句「按一下看完整的取得方式」。X＝W.PROVIDERS 的第一個（缺模組的提示也寫這個；
-- 導航的「定位模組或 GPS 導航儀」也算）。回 說明（沒有＝nil）, X 的模組 id（不是缺模組＝nil）
local NEED = "IGUI_MinidoracatWatch_Reason_Need_"
local function acquireTip(feature, reason)
    local providers = W.PROVIDERS[feature]
    if not (providers and reason and string.sub(reason, 1, #NEED) == NEED) then return nil, nil end
    local id = providers[1]
    local lines = C.acquireLines(id) or {}
    local G = MinidoracatWatchGuide
    if G and G.available() then lines[#lines + 1] = getText("IGUI_MinidoracatWatch_Acquire_More") end
    if #lines == 0 then return nil, id end
    local parts = {}
    for _, s in ipairs(lines) do
        for _, l in ipairs(wrap(s, TIP_W)) do parts[#parts + 1] = l end
    end
    return table.concat(parts, " <LINE> "), id
end

-- 槽位狀態：empty／locked（未開啟）／lapsed（經濟系統的租約到期、槽位空著）／off（不開放）／active／paused（槽位失效）／
-- dead（錶沒電或沒電池）
function C.slotStatus(player, watch, slot)
    local rec = W.slotRecord(watch, slot.id)
    local valid = W.slotValid(player, slot)
    if not rec then
        if valid then return "empty", nil end
        if W.slotMode(slot) == "off" then return "off", nil end
        return C.Pay.lapsed(player, slot) and "lapsed" or "locked", nil
    end
    local c = W.power(watch)
    if c == nil or c <= 0 then return "dead", rec end
    if not valid or not W.modules[rec.id] then return "paused", rec end
    return "active", rec
end

-- 拖到槽位上能不能裝：只看槽位有沒有效、空不空、類別合不合（設計稿 dropCheck）
function C.dropCheck(player, watch, slot, def)
    local st, rec = C.slotStatus(player, watch, slot)
    local name = C.slotName(slot)
    if st == "locked" then return false, getText("IGUI_MinidoracatWatch_Drop_Locked", name) end
    if st == "lapsed" then return false, getText("IGUI_MinidoracatWatch_Drop_Lapsed", name) end
    if st == "off" then
        if W.slotModeValue(slot) == 3 then return false, getText("IGUI_MinidoracatWatch_PayPaused") end
        return false, getText("IGUI_MinidoracatWatch_Drop_Off", name)
    end
    if rec then return false, getText("IGUI_MinidoracatWatch_Drop_Full", name, C.moduleName(rec.id)) end
    if not slot.accepts[def.class] then
        return false, getText("IGUI_MinidoracatWatch_Drop_Class", C.moduleName(def.id), className(def.class), name,
            acceptsText(slot))
    end
    return true, nil
end

-- 模組圖示：物品腳本的貼圖與色調（Item.getNormalTexture＝Item.java:525、getR/G/B＝:3230）
local iconCache = {}
local function moduleIcon(fullType)
    local e = iconCache[fullType]
    if e == nil then
        local s = getScriptManager():FindItem(fullType) -- ScriptManager.java:1414
        e = s and { tex = s:getNormalTexture(), r = s:getR(), g = s:getG(), b = s:getB() } or false
        iconCache[fullType] = e
    end
    return e or nil
end

-- 槽位外形貼圖（scripts/gen_watch_ui_textures.py 產生；缺圖＝false，只少外形、不出錯）
local texCache = {}
local function shapeTex(name)
    local t = texCache[name]
    if t == nil then
        local ok, tex = pcall(getTexture, TEX_DIR .. name .. ".png")
        t = ok and tex or false
        texCache[name] = t
    end
    return t or nil
end

-- 正在拖的物品裡第一個模組（ISInventoryPane.getActualItems＝ISInventoryPane.lua:912）
local function draggedModule()
    if not ISMouseDrag or not ISMouseDrag.dragging then return nil, nil end
    for _, it in ipairs(ISInventoryPane.getActualItems(ISMouseDrag.dragging)) do
        local def = W.moduleByItem[it:getFullType()]
        if def then return it, def end
    end
    return nil, nil
end

-- ===== 繪製小工具（顏色一律是 theme token 解出來的 {r,g,b,a}）=====
local function text(el, s, x, y, c, ...)
    local f = ...
    el:drawText(s, x, y, c.r, c.g, c.b, c.a or 1, f or UIFont.Small)
end
local function para(el, s, x, y, width, c)
    local fh = fontH()
    for _, line in ipairs(wrap(s, width)) do
        text(el, line, x, y, c)
        y = y + fh
    end
    return y
end
local function rect(el, x, y, w, h, c, ...)
    local a = ...
    el:drawRect(x, y, w, h, (a or 1) * (c.a or 1), c.r, c.g, c.b)
end
local function tint(el, tex, x, y, w, h, c, a)
    if tex then el:drawTextureScaled(tex, x, y, w, h, (a or 1) * (c.a or 1), c.r, c.g, c.b) end
end
local function shapeOf(UI, theme, part)
    if UI.Skin.shapeOf then return UI.Skin.shapeOf(theme, part) end
    return part == "title" and "roundTop" or nil
end

-- 電池圖示（標題列；工具列缺圖時的退路，見 C.drawDockBattery；不配置 table）：Icons battery 外框＋內框填電量（32px 座標 x 6..23、y 12..20）；
-- 不需要電池時畫滿格（W.power）
function C.drawBattery(el, x, y, size, watch, theme)
    local UI, colors = C.ui(), theme.colors
    local c = watch and W.power(watch)
    UI.Icons.draw(el, "battery", x, y, size, colors.text, watch and 1 or 0.4)
    local k = size / 32
    local ix, iy, iw, ih = x + math.floor(6 * k), y + math.floor(12 * k), math.floor(17 * k), math.max(1, math.floor(8 * k))
    if c and c > 0 then
        rect(el, ix, iy, math.max(1, math.floor(iw * c)), ih, c <= W.LOW_CHARGE and colors.warnStrong or colors.accent)
    elseif watch then
        rect(el, ix, iy, iw, ih, colors.errorText, 0.5)
    end
end

-- 工具列（Dock）的電池：原色金屬殼 dock_battery_shell.png（不染色）＋正中央透明窗口填電量（64px 座標 x 14..48、y 25..38 含頭尾，
-- 取整往窗口內縮）；電量寬度、顏色與沒電樣式同 C.drawBattery。貼圖第一次用到才讀並快取在 C.dockShellTex
-- （nil＝還沒讀、false＝讀不到）；讀不到就一直退回 C.drawBattery。不配置 table。
function C.drawDockBattery(el, x, y, size, watch, theme)
    local tex = C.dockShellTex
    if tex == nil then
        local ok, t = pcall(getTexture, TEX_DIR .. "dock_battery_shell.png")
        tex = ok and t or false
        C.dockShellTex = tex
    end
    if not tex then return C.drawBattery(el, x, y, size, watch, theme) end
    local colors = theme.colors
    local c = watch and W.power(watch)
    el:drawTextureScaled(tex, x, y, size, size, watch and 1 or 0.4, 1, 1, 1)
    local k = size / 64
    local ix, iy = x + math.ceil(14 * k), y + math.ceil(25 * k)
    local iw, ih = x + math.floor(49 * k) - ix, math.max(1, y + math.floor(39 * k) - iy)
    if c and c > 0 then
        rect(el, ix, iy, math.max(1, math.floor(iw * c)), ih, c <= W.LOW_CHARGE and colors.warnStrong or colors.accent)
    elseif watch then
        rect(el, ix, iy, iw, ih, colors.errorText, 0.5)
    end
end

-- ===== 槽位區（Focus 目標＋拖放）=====
local Sockets = ISUIElement:derive("MinidoracatWatchSockets")

-- 槽位外框（i＝所屬面板 slots() 的索引；Sockets 的元素座標）：內建 6 格依皮膚版面；錶面下方先是負重列（自己的標題、
-- 三格對齊錶面三欄），再下面是其他 MOD 的槽位一列一列排（「其他 MOD」標題）。方向鍵照座標找格子（move），兩列自動加入。
-- 所屬面板一律用 self.parent（addChild 設的，ISUIElement.lua:1476），不用模組的單例 panel：關面板只是排進下一幀才移除
-- （UIManager.java:119-123、:497-501），關掉的那一幀引擎照樣呼叫它的 update（UIElement.java:1661-1676），單例那時已是 nil。
local RING = {}
for i, deg in ipairs({ -150, -90, -30, 30, 90, 150 }) do
    RING[i] = { math.cos(deg * math.pi / 180), math.sin(deg * math.pi / 180) }
end
local HEX = { { 1, 0 }, { 3, 0 }, { 5, 0 }, { 2, 1 }, { 4, 1 }, { 6, 1 } }
-- 每格下方（環狀版面上半圈在上方）：等級標籤（字高＋2）＋模組名（字高），各隔 1px；列距、環狀圓心、錶面高度都由它推導，
-- 字型放大時跟著長
local function labelH() return fontH() * 2 + 4 end
local FACE_TOP, RING_R, ROW_S = 78, 104, 44 -- 3×2／交錯版面第一列的頂、環狀半徑、一排六格的格子大小
local function rowPitch() return SOCK + labelH() + 8 end
-- 環狀圓心：頂端那格上方的名稱要留在槽位區裡（RING_R 沒加大：左欄 290px 放不下更大的圈，標籤朝外畫就不壓錶面）
local function ringCY() return RING_R + SOCK / 2 + labelH() + 6 end

function Sockets:faceH()
    local L = self.layout
    if L == "ring" then return ringCY() + RING_R + SOCK / 2 + labelH() + 8 end
    if L == "row" then return 80 + ROW_S + labelH() + fontH() + 8 end -- 名稱奇偶格交錯成兩行
    return FACE_TOP + rowPitch() + SOCK + labelH() + 6
end
-- 標籤最寬：一排六格（row）的格距只有 LEFT_W/6≈48px，減 2 免得相鄰兩個疊在一起（2026-10-14 PTBR 實機：翻譯包字型下
-- 「Avan」「Núcleo」疊住；中文在 2x 字級也會）；其他版面不限
function Sockets:tagRoom(i) return (i <= 6 and self.layout == "row") and math.floor(LEFT_W / 6) - 2 or nil end
-- 名稱最寬：同一行相鄰兩格的格距減 4（一排六格隔一格才同一行）
function Sockets:nameRoom()
    if self.layout == "row" then return 2 * math.floor(LEFT_W / 6) - 4 end
    if self.layout == "hex" then return math.floor(2 * LEFT_W / 7) - 4 end
    return math.floor(LEFT_W / 3) - 4
end
-- 負重列：標題列（分隔線＋「負重核心」與這支錶的總加成）在錶面底下，格子下面還有等級標籤。
-- 標題和總加成一行放不下（weightWrap，scan 判斷）時總加成換到第二行
function Sockets:weightTop() return self:faceH() + fontH() * (self.parent.weightWrap and 2 or 1) + 10 end
function Sockets:addonHead() return self:weightTop() + WEIGHT_SOCK + fontH() + 2 + 8 end

function Sockets:socketRect(i)
    local L = self.layout
    if i > 6 then
        local slot = self.parent:slots()[i]
        if slot and slot.group == "weight" then
            local col = tonumber(slot.tier:sub(3)) -- wt1..wt3 → 1..3
            return math.floor((col - 0.5) * LEFT_W / 3 - WEIGHT_SOCK / 2), self:weightTop(), WEIGHT_SOCK
        end
        local j = i - 7 - WEIGHT_SLOTS
        local per = math.floor((LEFT_W + ADDON_GAP) / (ADDON + ADDON_GAP))
        local col, row = j % per, math.floor(j / per)
        return col * (ADDON + ADDON_GAP), self:addonHead() + fontH() + 6 + row * (ADDON + ADDON_GAP + 4), ADDON
    end
    if L == "ring" then
        local cx, cy = LEFT_W / 2, ringCY()
        return math.floor(cx + RING[i][1] * RING_R - SOCK / 2), math.floor(cy + RING[i][2] * RING_R - SOCK / 2), SOCK
    elseif L == "hex" then
        local colW = LEFT_W / 7
        return math.floor(HEX[i][1] * colW - SOCK / 2 + colW / 2), FACE_TOP + HEX[i][2] * rowPitch(), SOCK
    elseif L == "row" then
        return math.floor((i - 0.5) * LEFT_W / 6 - ROW_S / 2), 80, ROW_S
    end
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    return math.floor((col + 0.5) * LEFT_W / 3 - SOCK / 2), FACE_TOP + row * rowPitch(), SOCK
end

function Sockets:socketAt(x, y)
    for i = 1, #self.parent:slots() do
        local sx, sy, s = self:socketRect(i)
        if x >= sx and x < sx + s and y >= sy and y < sy + s then return i end
    end
    return nil
end

function Sockets:areaH()
    local list = self.parent:slots()
    local n = #list
    if n <= 6 then return self:faceH() end
    local _, y, s = self:socketRect(n)
    -- 負重格底下還有等級標籤（字高＋2），留白和 addonHead 一樣；字型放大時才包得住
    if list[n].group == "weight" then return y + s + fontH() + 2 + 8 end
    return y + s + 20
end

function Sockets:drawSocket(i, player, watch, colors, drop)
    local p = self.parent
    local slot = p:slots()[i]
    local x, y, s = self:socketRect(i)
    local k = s / SOCK
    local st, rec = C.slotStatus(player, watch, slot)
    local closed = st == "locked" or st == "off" or st == "lapsed"
    local tier = colors[TIER_TOKEN[slot.tier]] or colors.tierStd
    local a = drop == false and 0.35 or 1
    local tex = p.tex
    if i == p.sel or drop == true then
        local pulse = drop == true and (0.55 + 0.45 * math.abs(math.sin(getTimestampMs() / 250))) or 1
        tint(self, tex.sel, x, y, s, s, colors.ring, pulse * a)
    end
    if tex.deco and colors.sticker then tint(self, tex.deco, x, y, s, s, colors.sticker, a) end
    tint(self, tex.ring, x, y, s, s, tier, (closed and 0.45 or 1) * a)
    tint(self, tex.fill, x, y, s, s, closed and colors.socketLocked or colors.socket, a)
    local UI = C.ui()
    -- 四角的鉚釘（遊騎兵）／寶石爪（盧瑟斯）：設計稿座標 12／44、直徑 3.2／6.4（56px 槽）
    local dotC = p.skin == "ranger" and colors.rivet or (p.skin == "luthex" and colors.ring)
    if dotC then
        local at, d = p.skin == "ranger" and 12 or 12.1, p.skin == "ranger" and 3.2 or 6.4
        local ds = math.max(2, math.floor(d * k))
        for cx = 0, 1 do
            for cy = 0, 1 do
                UI.Skin.dot(self, x + math.floor((cx == 0 and at or SOCK - at) * k - ds / 2),
                    y + math.floor((cy == 0 and at or SOCK - at) * k - ds / 2), ds, dotC)
            end
        end
    end
    local icon = rec and moduleIcon(rec.item)
    local g = math.floor(22 * k)
    local gx, gy = x + math.floor((s - g) / 2), y + math.floor((s - g) / 2)
    if icon and icon.tex then
        local is = math.floor(s * 0.55)
        self:drawTextureScaled(icon.tex, x + (s - is) / 2, y + (s - is) / 2, is, is, (st == "active" and 1 or 0.45) * a,
            icon.r, icon.g, icon.b)
    elseif closed then
        UI.Icons.draw(self, st == "lapsed" and "clock" or "lock", gx, gy, g, colors.textMuted, a)
    elseif st == "empty" then
        UI.Icons.draw(self, "plus", gx, gy, g, colors.glyph, a)
    end
    -- 狀態徽章（右下角）：停用＝暫停、沒電＝電池（恢復方法是換電池，不是換槽位）
    if st == "paused" or st == "dead" then
        local b = math.floor(20 * k)
        UI.Skin.dot(self, x + s - b + 1, y + s - b + 1, b, colors.surface, colors.textMuted)
        UI.Icons.draw(self, STATUS_ICON[st], x + s - b + 1 + math.floor(b / 5), y + s - b + 1 + math.floor(b / 5),
            b - 2 * math.floor(b / 5), colors.textMuted)
    end
    -- 計時動作中：底部進度條
    local busy = p:busyAction(player, watch, slot)
    if busy then
        local delta = busy.action and busy:getJobDelta() or 0.5
        rect(self, x + 8 * k, y + s - 9 * k, math.max(1, (s - 16 * k) * delta), math.max(2, 4 * k), colors.accent)
    end
    -- 等級標籤與名稱（scan 備好的文字與寬度，見 M:socketTexts）：錶面 6 格都有；負重列只有標籤（名稱就是那一階的負重核心）；
    -- 其他 MOD 的小格不畫。環狀版面上半圈三格畫在格子上方（名稱在最上面），不壓中間的錶面；一排六格的名稱奇偶格交錯成兩行
    local tag = p.sockTag[i]
    if not tag or s < 44 then return end
    local fh = fontH()
    local tr, lw = self:tagRoom(i), p.sockTagW[i]
    local tw = tr and math.min(lw + 12, tr) or lw + 12
    local up = i <= 3 and self.layout == "ring"
    local tx, ty = x + math.floor((s - tw) / 2), up and y - fh - 3 or y + s + 1
    p.theme:fill(self, tx, ty, tw, fh + 2, tier, "pill")
    text(self, tag, tx + math.floor((tw - lw) / 2), ty + 1, colors.tagText)
    local name = i <= 6 and p.sockName[i]
    if not name then return end
    local nw = p.sockNameW[i]
    local ny = up and ty - fh - 1 or ty + fh + 3
    if self.layout == "row" and i % 2 == 0 then ny = ny + fh end
    local nx = math.max(0, math.min(LEFT_W - nw, x + math.floor((s - nw) / 2)))
    text(self, name, nx, ny, p.sockLive[i] and colors.text or colors.textMuted)
end

function Sockets:prerender()
    local p = self.parent
    local player, watch = p:target()
    if not (player and watch) then return end
    local colors = p.theme.colors
    local UI = C.ui()
    -- 錶面：圓底（槽位的圓形貼圖，圓在 56 格裡的直徑是 40）＋錶的物品圖示（環狀版面在正中央，其他版面在槽位上方）
    local cx, cy = LEFT_W / 2, self.layout == "ring" and ringCY() or 36
    local face = self.layout == "ring" and 120 or 70
    local disc = shapeTex("sock_circle_fill")
    local outer, inner = (face + 3) * 56 / 40, face * 56 / 40
    tint(self, disc, cx - outer / 2, cy - outer / 2, outer, outer, colors.border)
    tint(self, disc, cx - inner / 2, cy - inner / 2, inner, inner, colors.well)
    local tex = p.faceTex or watch:getTex() -- InventoryItem.java:678
    if tex then self:drawTextureScaled(tex, cx - DIAL / 2, cy - DIAL / 2, DIAL, DIAL, 1, 1, 1, 1) end
    local item, def = draggedModule()
    local over = item and self:isMouseOver() and self:socketAt(self:getMouseX(), self:getMouseY())
    local why
    local list = p:slots()
    for i = 1, #list do
        local drop = nil
        if item then
            local ok, reason = C.dropCheck(player, watch, list[i], def)
            drop = ok
            if i == over then why = reason end
        end
        self:drawSocket(i, player, watch, colors, drop)
    end
    -- 負重列的標題：分隔線＋「負重核心」，右邊是這支錶的總加成（scan 每 250ms 算好）；其他 MOD 的槽位另起一段
    local y = self:faceH() + 4
    rect(self, 0, y, LEFT_W, 1, colors.border)
    text(self, getText("IGUI_MinidoracatWatch_WeightCores"), 0, y + 4, colors.text)
    local sum = p.weightText
    if sum then text(self, sum, LEFT_W - measure(sum), y + 4 + (p.weightWrap and fontH() or 0), colors.textMuted) end
    if #list > 6 + WEIGHT_SLOTS then
        y = self:addonHead()
        rect(self, 0, y, LEFT_W, 1, colors.border)
        text(self, getText("IGUI_MinidoracatWatch_OtherMods"), 0, y + 4, colors.textMuted)
    end
    -- 拖曳中滑過不能裝的槽位：原因寫在錶面底部（放開時另以 Toast 提示）
    if why then
        local lines = wrap(why, LEFT_W - 16)
        local h = #lines * fontH() + 10
        local y = self:faceH() - h
        p.theme:fill(self, 0, y, LEFT_W, h, "warnSurface", shapeOf(UI, p.theme, "control"))
        para(self, why, 8, y + 5, LEFT_W - 16, colors.warnText)
    end
end

function Sockets:onMouseDown(x, y)
    local i = self:socketAt(x, y)
    if i then self.parent:select(i) end
    return true
end

function Sockets:onMouseUp(x, y)
    local item, def = draggedModule()
    if not item then return true end
    local i = self:socketAt(x, y)
    local p = self.parent
    local player, w = p:target()
    if i and player and w then
        p:select(i)
        p:dropOn(player, w, p:slots()[i], item, def)
    end
    return true
end

-- Focus：游標框目前那格；方向鍵往該方向最近的一格（主軸距離＋2×側向偏移最小）；Enter／Space／A 選取
function Sockets:focusRect()
    local x, y, s = self:socketRect(self.cur or self.parent.sel)
    return x, y, s, s
end

local DIRS -- 方向鍵 → { dx, dy }（Keyboard 常數在遊戲裡才有，第一次用到才建）
function Sockets:move(dx, dy)
    local cur = self.cur or self.parent.sel
    local x0, y0, s0 = self:socketRect(cur)
    x0, y0 = x0 + s0 / 2, y0 + s0 / 2
    local best, bestScore = nil, 1e9
    for i = 1, #self.parent:slots() do
        if i ~= cur then
            local x, y, s = self:socketRect(i)
            local ddx, ddy = x + s / 2 - x0, y + s / 2 - y0
            local main, side = ddx * dx + ddy * dy, math.abs(ddx * dy) + math.abs(ddy * dx)
            if main > 4 and main + 2 * side < bestScore then best, bestScore = i, main + 2 * side end
        end
    end
    if not best then return false end
    self.cur = best
    self.parent:refreshFocusLabel()
    return true
end

function Sockets:onFocusKey(key)
    if not DIRS then
        DIRS = { [Keyboard.KEY_LEFT] = { -1, 0 }, [Keyboard.KEY_RIGHT] = { 1, 0 }, [Keyboard.KEY_UP] = { 0, -1 },
            [Keyboard.KEY_DOWN] = { 0, 1 } }
    end
    local d = DIRS[key]
    if d then return self:move(d[1], d[2]) end
    if key == Keyboard.KEY_RETURN or key == Keyboard.KEY_NUMPADENTER or key == Keyboard.KEY_SPACE then
        self:forceClick()
        return true
    end
    return false
end

function Sockets:forceClick() self.parent:select(self.cur or self.parent.sel) end

-- 焦點說明（UI 框架 rev 16 每幀讀 focusLabel()）：游標那格的名稱與狀態，scan 每 250ms 與換格時重算，這裡只回快取
function Sockets:focusLabel() return self.liveLabel end

-- ===== 模組清單的一列（UI.Table 的 cell；框架 bindCell 設 entry＝模組定義、onBind 時算文字）=====
-- 列底（選取／滑過，UI.Table.rowBackground）、左緣 3px 等級色條、模組圖示、名稱、右側耗電。放不下時名稱優先：
-- 先截耗電（英文節能核心的耗電比名稱還長），名稱至少保留半列；列寬變了才重截（每幀只比數字）
local ModCell = ISUIElement:derive("MinidoracatWatchModCell")
function ModCell:onBind()
    local def = self.entry
    self.name = C.moduleName(def.id)
    self.nameW = measure(self.name)
    self.drain = getText("IGUI_MinidoracatWatch_KV_Drain", drainText(def))
    self.drainW = measure(self.drain)
    self.icon = moduleIcon(def.item)
    self.fitW = nil
end
function ModCell:render()
    local def = self.entry
    if not (def and self.name) then return end
    local UI = C.ui()
    UI.Table.rowBackground(self)
    local colors, h = self.theme.colors, self.height
    -- 選中那列（安裝鈕裝的就是它）加選取外框：框架的選取底是半透明疊色，在 ValuTech 的淺色液晶上幾乎看不出來
    if self.list and self.index and self.list:isSelected(self.index) then
        self.theme:border(self, 0, 0, self.width, h, "ring", "rect")
    end
    local bar = colors[CLASS_TOKEN[def.class]]
    if bar then rect(self, 0, 3, 3, h - 6, bar) end
    local is = h - 8
    local ic = self.icon
    if ic and ic.tex then self:drawTextureScaled(ic.tex, 10, 4, is, is, 1, ic.r, ic.g, ic.b) end
    local tx = 10 + is + 6
    local avail = self.width - tx - 16
    if self.fitW ~= avail then
        local nameRoom = math.max(avail - self.drainW, math.min(self.nameW, math.floor(avail / 2)))
        self.fitW, self.shown, self.drainShown = avail, fitTo(self.name, nameRoom), fitTo(self.drain, avail - nameRoom)
        self.drainShownW = measure(self.drainShown)
    end
    local ty = math.floor((h - fontH()) / 2)
    text(self, self.shown, tx, ty, colors.text)
    text(self, self.drainShown, self.width - 8 - self.drainShownW, ty, colors.textMuted)
end

-- ===== 面板（UI.Window 子類別；類別在第一次開面板時才建：框架可能比本檔晚載入）=====
local M = {}
local Panel

-- 面板對象：從右鍵選單開的那支（還在玩家身上時），否則是戴著的那支
function M:target()
    local player = getSpecificPlayer(self.playerNum)
    if not player then return nil, nil end
    local w = self.watchItem
    if w and player:getInventory():getItemWithIDRecursiv(w:getID()) ~= w then
        w = nil
        self.watchItem = nil
    end
    return player, w or C.watchOf(self.playerNum)
end

-- 面板上的槽位：登記的槽位，後面接這支錶的孤立槽位（提供槽位的 MOD 被移除、模組還在錶上；只能拆）。
-- 清單在 scan（250ms）重建，繪製與點擊只讀。
function M:slots() return self.slotView or W.slotList end

function M:selectedSlot()
    local list = self:slots()
    return list[self.sel] or list[1]
end

function M:select(i)
    if i ~= self.sel then self.modFilter = nil end -- 換槽位就回到「全部」
    self.sel = i
    self.sockets.cur = i
    self.scanAt = nil
    self:refreshFocusLabel()
end

function M:refreshFocusLabel()
    local player, w = self:target()
    local slot = self:slots()[self.sockets.cur or self.sel]
    if not (slot and player and w) then return end
    local st = C.slotStatus(player, w, slot)
    local label = getText("IGUI_MinidoracatWatch_SlotAndModule", C.slotName(slot), getText("IGUI_MinidoracatWatch_St_" .. st))
    local s, UI = self.sockets, C.ui()
    s._focusLabel, s.liveLabel = label, label
    -- 框架 rev 14／15 不讀 focusLabel()，聚焦那一刻記下的 label 之後不更新：退回每幀讀的 tooltip（Focus.lua captionOf）
    s.tooltip = not (UI.API_REVISION >= 16 and UI.CAPABILITIES.focusLabel == true) and label or nil
end

-- 正在對這支錶的這個槽位跑的計時動作（佇列第一個；ISTimedActionQueue.getTimedActionQueue）
function M:busyAction(player, watch, slot)
    local q = ISTimedActionQueue.getTimedActionQueue(player)
    local a = q and q.queue and q.queue[1]
    if a and a.Type == BUSY_TYPE and a.kind == "module" and a.watch == watch and a.slotId == slot.id then return a end
    return nil
end

function M:build()
    local UI = C.ui()
    local function button(title, icon, style, fn, insp)
        local b = UI.Button.new({ x = 0, y = 0, title = title, icon = icon, style = style, theme = insp and self.inspTheme or self.theme,
            target = self, onClick = fn })
        b._watchInsp = insp
        b:setVisible(false)
        self:addChild(b)
        return b
    end
    self.sockets = Sockets:new(PAD, 0, LEFT_W, 10)
    self.sockets._focusKind = "button"
    self.sockets:initialise()
    self:addChild(self.sockets)
    self.btnBanner = button("", "battery", "normal", M.onInsert, nil)
    -- 模組篩選列（收兩種以上等級的槽位才出現）：chip 的 active＝目前的篩選
    self.filterBtns = {}
    for i, f in ipairs(FILTERS) do
        local b = button(f == "all" and getText("IGUI_MinidoracatWatch_Filter_All") or className(f), nil, "chip", M.onFilter, true)
        b.internal = f
        self.filterBtns[i] = b
    end
    self.filterRow = {} -- placeList 每幀重填這一格要顯示的篩選鈕，不另配置
    self.kvCells = {} -- drawInspector 每幀重填的資訊格文字
    self.ecoLines = {} -- 節能核心的附加效果（scan 換成 C.ecoLines 的結果）；第一次 scan 前檢視區照樣能畫
    -- 槽位格下的文字（M:socketTexts 每次 scan 重填，drawSocket 每幀只讀）
    self.sockTag, self.sockTagW, self.sockName, self.sockNameW, self.sockLive = {}, {}, {}, {}, {}
    self.modItems = {} -- 空槽的模組清單（模組定義；buildActions 每次 scan 換新）
    -- 檢視區的動作按鈕池：付費按鈕、解鎖卡、拆下模組（標題、圖示、樣式由 scan 的 actions 決定）
    self.actBtns = {}
    for i = 1, MAX_ACTIONS do self.actBtns[i] = button("", nil, "normal", M.onAction, true) end
    -- 空槽的安裝區：模組清單（applySkin 建）下面的「安裝模組」，裝清單選中的那種
    self.btnInstall = button(getText("IGUI_MinidoracatWatch_InstallModule"), "screwdriver", "primary", M.onInstall, true)
    self.boundText = getText("IGUI_MinidoracatWatch_PayAccountBound")
    self.btnInsert = button(getText("IGUI_MinidoracatWatch_InsertBattery"), "battery", "normal", M.onInsert, nil)
    self.btnRemove = button(getText("IGUI_MinidoracatWatch_RemoveBattery"), "eject", "normal", M.onRemove, nil)
    self.btnScreen = button(getText("IGUI_MinidoracatWatch_ScreenAmber"), nil, "normal", M.onScreen, nil)
    -- 照明模組的開關（MinidoracatWatch_LightClient.lua）：戴著的錶裝了照明模組才出現；chip（§3.7：active＝燈開著）
    self.btnLight = button(getText("IGUI_MinidoracatWatch_LightOn"), "lightbulb", "chip", M.onLight, nil)
    -- 看錶（MinidoracatWatch_Look.lua）：小地圖規則是「看錶時才顯示」、檢視的是戴著的那支才出現；active＝正在看
    self.btnLook = button(getText("IGUI_MinidoracatWatch_Look_Start"), "clock", "chip", M.onLook, nil)
    self.footBtns = { self.btnLook, self.btnLight, self.btnScreen, self.btnRemove, self.btnInsert } -- 由右而左
    self.footRow = {} -- arrange 換列時重填（由左到右，順序和單列時相同），不另配置
    self.spareText = getText("IGUI_MinidoracatWatch_Foot_NoSpare") -- 背包沒電池時寫在「裝入電池」左邊
    -- 功能清單缺模組的項目（取得方式視窗開得了時）：按鈕，滑過寫去哪裡找、按下開視窗選到那個模組；arrange 依 feats 決定哪幾顆出現
    self.featBtns = {}
    for i = 1, #FEATURES do self.featBtns[i] = button("", "close", "normal", M.onFeature, nil) end
    -- 沒戴錶：背包裡的地圖手錶各一顆「戴上」（b.item＝那支錶，arrange 填）
    self.wearBtns = {}
    for i = 1, WEAR_MAX do self.wearBtns[i] = button(getText("IGUI_MinidoracatWatch_Empty_Wear"), nil, "normal", M.onWear, nil) end
    self.emptyTitle = getText("IGUI_MinidoracatWatch_Status_NoWatch")
    self.emptyHint = getText("IGUI_MinidoracatWatch_Empty_Hint")
    self.bagText = getText("IGUI_MinidoracatWatch_Empty_Bag")
    -- 「取得方式」視窗（MinidoracatWatch_Guide.lua）：戴錶時排在功能清單最後；沒戴錶時是最下面的主要按鈕「查看取得方式」。
    -- 鍵盤與手把照框架焦點按得到
    self.guideText, self.guideOpenText = getText("IGUI_MinidoracatWatch_Guide_Button"), getText("IGUI_MinidoracatWatch_Guide_Open")
    self.btnGuide = button(self.guideText, "document", "normal", M.onGuide, nil)
    -- 標題列的調整鈕：展開／收起音效音量列（框架 rev 17 SliderRow 才有音量列，沒有就不建這顆）
    if UI.CAPABILITIES.sliderRow and UI.SliderRow then
        self.btnTune = button("", "sliders", "ghost", M.onTune, nil)
        if self.btnTune.setTooltip then self.btnTune:setTooltip(getText("IGUI_MinidoracatWatch_Sound_Volume")) end
    end
end

-- 皮膚：依錶款（嗶嗶腕機另看螢幕色）換 theme、版面與槽位外形；所有框架元件一起換
function M:applySkin(key)
    local UI = C.ui()
    local spec = S.spec(key)
    self.skinKey, self.skin = key, key == "crt-amber" and "crt" or key
    self.theme, self.inspTheme, self.footTheme = S.themes(UI, key)
    self.shape, self.mono = spec.shape, spec.mono == true
    -- 錶面與標題列的錶圖示：物品圖示固定是綠螢幕，琥珀螢幕用另一張（build_watch_art.py 產生；缺圖＝nil，退回物品圖示）
    self.faceTex = key == "crt-amber" and getTexture("media/textures/Item_MinidoracatWatch_BB3000_Amber.png") or nil
    self.tex = { sel = shapeTex("sock_" .. spec.shape .. "_sel"), ring = shapeTex("sock_" .. spec.shape .. "_ring"),
        fill = shapeTex("sock_" .. spec.shape .. "_fill"), deco = spec.shape == "circle" and shapeTex("sock_circle_deco") or nil }
    self.sockets.layout = spec.layout
    for _, b in ipairs(self.actBtns) do b.theme = self.inspTheme end
    for _, b in ipairs(self.filterBtns) do b.theme = self.inspTheme end
    for _, b in ipairs(self.footBtns) do b.theme = self.footTheme end
    for _, b in ipairs(self.featBtns) do b.theme = self.theme end
    for _, b in ipairs(self.wearBtns) do b.theme = self.theme end
    self.btnBanner.theme = self.theme
    self.btnGuide.theme = self.theme
    self.btnInstall.theme = self.inspTheme
    if self.btnTune then self.btnTune.theme = self.theme end
    self.scanAt = nil -- 槽位名的寬度上限跟著版面，馬上重算
    -- 模組清單（UI.Table；cell 在建構時取 theme，換皮膚就重建）。點列、鍵盤／手把移到哪一列都算選中
    if self.modList then self:removeChild(self.modList) end
    local function pick(list, def, index)
        if not def then return end
        self.pickId, self.pickDesc = def.id, C.moduleDesc(def.id)
        list:setSelectedIndex(index)
    end
    self.modList = UI.Table.new({ x = INSP_X, y = 0, width = PANEL_W - INSP_X - PAD, height = fontH() + 10,
        rowHeight = fontH() + 10, cell = ModCell, theme = self.inspTheme, onSelect = pick, onHighlight = pick })
    self.modList:setVisible(false)
    self:addChild(self.modList)
    self.pickAt = nil -- 新清單從頂端開始：下次 scan 捲到選中那列
    -- 付費確認頁的「到期自動續租」（新租約、伺服器允許自動續租時才出現；勾選狀態照 C.Pay 的確認頁）。
    -- 開關顏色在建構時取，換皮膚就重建
    if self.autoCheck then self:removeChild(self.autoCheck) end
    self.autoCheck = UI.Checkbox.new({ x = 0, y = 0, label = getText("IGUI_MinidoracatWatch_PaySheetAutoLabel"),
        theme = self.inspTheme, target = self, onChange = M.onSheetAuto })
    self.autoCheck:setVisible(false)
    self:addChild(self.autoCheck)
    -- 音效音量列（使用者 2026-10-09 裁定：面板也能調，和齒輪「地圖錶」分類、ESC 選項存同一份 ModOptions）：平常收起，
    -- 按標題列的調整鈕才展開（2026-12 改版）。框架 rev 17 才有 SliderRow（CAPABILITIES.sliderRow），不足就不放；
    -- 滑桿的填色與圓鈕在建構時取色，換皮膚就重建。
    -- 用主 theme：放在面板本體（surface），不放電量列（ValuTech 銀色電量列上 text 是淺字）
    if self.volRow then self:removeChild(self.volRow) end
    self.volRow = nil
    if UI.CAPABILITIES.sliderRow and UI.SliderRow then
        -- 固定用戴錶的面板寬：音量列只在戴錶時出現，沒戴錶（窄面板）時建的也要能用
        self.volRow = UI.SliderRow.new({ x = PAD, y = 0, width = PANEL_W - 2 * PAD, min = 0, max = 100, step = 5,
            label = getText("IGUI_MinidoracatWatch_Sound_Volume"), tooltip = getText("IGUI_MinidoracatWatch_Sound_Volume_tooltip"),
            value = MinidoracatWatchSound.volume(), format = volText, theme = self.theme, target = self, onChange = M.onVolume })
        self:addChild(self.volRow)
    end
end

-- 角色現在的負重上限：引擎同步來的 getMaxWeight（客戶端的 maxWeightBase 不同步，不拿它算）；負重列標題與檢視區共用
local function maxWeightText(player)
    local mw = player:getMaxWeight()
    return mw == math.floor(mw) and tostring(math.floor(mw)) or string.format("%.1f", mw)
end

-- 背包與錶的掃描（解鎖卡、電池、孤立槽位、付費檢視、動作按鈕、功能清單）每 250ms 一次，不在每幀翻背包
function M:scan(player, watch, slot)
    local now = getTimestampMs()
    if self.scanAt and now >= self.scanAt and now - self.scanAt < SCAN_MS and self.scanSlot == slot
        and self.scanWatch == watch then return end
    self.scanAt, self.scanSlot, self.scanWatch = now, slot, watch
    local orphans = watch and W.orphanSlots(watch)
    if orphans and #orphans > 0 then
        local view = {}
        for i, s in ipairs(W.slotList) do view[i] = s end
        for _, s in ipairs(orphans) do view[#view + 1] = s end
        self.slotView = view
    else
        self.slotView = W.slotList
    end
    local list = C.cards(player, slot)
    self.cardCount = list and list:size() or 0
    self.hasBattery = C.bestBattery(player) ~= nil
    self.payUi = C.Pay.ui(player, watch, slot)
    self.actions = self:buildActions(player, watch, slot)
    -- 模組清單：還原上次選的那種（這次不在清單裡就選第一列）
    local items, at = self.modItems, 1
    for i, def in ipairs(items) do if def.id == self.pickId then at = i end end
    self.modList:setItems(items)
    if items[at] then
        self.modList:setSelectedIndex(at)
        self.pickId = items[at].id
        self.pickDesc = C.moduleDesc(self.pickId)
    end
    -- 選中那列的位置變了（換篩選、換槽、清單變動）：排好清單後捲到它，安裝鈕裝的一定是看得到的那列
    if at ~= self.pickAt then self.pickAt, self.pickScroll = at, true end
    self:socketTexts(player, watch)
    -- 沒戴錶：背包裡的地圖手錶與電量（最多 WEAR_MAX 支），名稱放不下就截
    self.bagWatches, self.bagNames, self.bagNotes = nil, nil, nil
    if not watch then
        local list, names, notes = {}, {}, {}
        local room0 = EMPTY_W - 2 * PAD - 36 - self.wearBtns[1].width - 24
        for i, it in ipairs(C.watchesOn(player)) do
            if i > WEAR_MAX then break end
            local c = W.charge(it)
            local note = W.needBattery() and (c and getText("IGUI_MinidoracatWatch_Empty_Charge", tostring(C.percent(c)))
                or getText("IGUI_MinidoracatWatch_Empty_NoBattery")) or ""
            list[i], notes[i] = it, note
            names[i] = fitTo(it:getDisplayName(), room0 - (note ~= "" and measure(note) + 8 or 0))
        end
        self.bagWatches, self.bagNames, self.bagNotes = list, names, notes
    end
    local G = MinidoracatWatchGuide
    self.guideOk = G ~= nil and G.available() -- 「取得方式」按鈕與功能清單的缺件按鈕：先於 buildFeatures
    self.feats = self:buildFeatures()
    -- 負重列標題右邊（與檢視區「這支錶合計」）：這支錶的總加成；沒電寫「+0 格（沒電）」。戴著、有電時再接角色現在的
    -- 負重上限，看得出核心實際加了多少。背包裡那支不接（上限不含它的加成）；沒電不接（西葡德文在翻譯包字型下會超過左欄）
    local c = watch and W.power(watch)
    self.weightUnits = C.watchWeight(player, watch)
    self.weightText = nil
    if watch then
        if c and c > 0 then
            local units = getText("IGUI_MinidoracatWatch_WeightUnitsShort", tostring(self.weightUnits))
            self.weightText = watch == C.watchOf(self.playerNum)
                and getText("IGUI_MinidoracatWatch_WeightRowMax", units, maxWeightText(player)) or units
        else
            self.weightText = getText("IGUI_MinidoracatWatch_WeightRowDead")
        end
    end
    -- 一行放不下就把總加成換到第二行（ES、PTBR 的「負重核心」很長）。用最寬的情況判斷（三顆全裝接三位數上限、或沒電），
    -- 數字變了版面不跳
    local most = getText("IGUI_MinidoracatWatch_WeightUnitsShort",
        tostring(W.weightUnits(1) + W.weightUnits(2) + W.weightUnits(3)))
    local widest = math.max(measure(getText("IGUI_MinidoracatWatch_WeightRowMax", most, "999")),
        measure(getText("IGUI_MinidoracatWatch_WeightRowDead")))
    self.weightWrap = measure(getText("IGUI_MinidoracatWatch_WeightCores")) + 8 + widest > LEFT_W
    self.ecoLines = C.ecoLines() -- 檢視區每幀畫，這裡先算好
    self:refreshFocusLabel()
end

-- 槽位格下的等級標籤與名稱（drawSocket 每幀只讀）：名稱是裝著的模組，沒裝寫狀態（空槽、未開啟、不開放、租約到期）；
-- 正常運作的用一般字色、其他用次要字色。寬度上限照版面（Sockets:tagRoom／nameRoom），放不下截字
function M:socketTexts(player, watch)
    local sk = self.sockets
    local room = sk:nameRoom()
    for i, slot in ipairs(self:slots()) do
        if i > 6 + WEIGHT_SLOTS then break end
        local tag, tr = getText("IGUI_MinidoracatWatch_Tag_" .. slot.tier), sk:tagRoom(i)
        if tr then tag = fitTo(tag, tr - 4) end
        self.sockTag[i], self.sockTagW[i] = tag, measure(tag)
        if i <= 6 and watch then
            local st, rec = C.slotStatus(player, watch, slot)
            local name = rec and (W.modules[rec.id] and C.moduleName(rec.id) or rec.item)
                or getText("IGUI_MinidoracatWatch_St_" .. st)
            name = fitTo(name, room)
            self.sockName[i], self.sockNameW[i], self.sockLive[i] = name, measure(name), st == "active"
        end
    end
end

-- 檢視區的動作按鈕：{ id, 標題, 可按, 樣式, 圖示 }。空槽（含付費畫面的「安裝」）不出按鈕，改開安裝區：
-- self.listOn＝要排模組清單、self.modItems＝清單（照篩選）、self.noModule＝背包沒有這格收的模組
function M:buildActions(player, watch, slot)
    local out = {}
    self.noModule, self.filterCounts, self.listOn, self.modItems = false, nil, false, {}
    if not watch or self:busyAction(player, watch, slot) then return out end
    local function add(id, title, enabled, style, icon)
        out[#out + 1] = { id = id, title = title, enabled = enabled, style = style or "normal", icon = icon }
    end
    local function modules()
        local inv = player:getInventory()
        -- 依等級分組：這個槽位收的等級裡、背包有的模組。選中的篩選這次沒有模組就回到「全部」
        local byClass, total, kinds = {}, 0, 0
        for _, c in ipairs(CLASS_ORDER) do
            if slot.accepts[c] then
                local list = {}
                for _, def in ipairs(W.moduleList) do
                    if def.class == c and inv:getAllTypeRecurse(def.item):size() > 0 then list[#list + 1] = def end
                end
                byClass[c], total, kinds = list, total + #list, kinds + 1
            end
        end
        local f = self.modFilter
        if f and not (byClass[f] and #byClass[f] > 0) then f, self.modFilter = nil, nil end
        local items = self.modItems
        for _, c in ipairs(CLASS_ORDER) do
            if byClass[c] and (f == nil or f == c) then
                for _, def in ipairs(byClass[c]) do items[#items + 1] = def end
            end
        end
        self.noModule, self.listOn = total == 0, true
        -- 收兩種以上等級、背包裡也有模組：顯示篩選列（placeList 依每個等級有沒有模組決定能不能按）
        self.filterCounts = (kinds > 1 and total > 0) and byClass or nil
    end
    local st = C.slotStatus(player, watch, slot)
    local ui = self.payUi
    if ui and not ui.keep then
        for _, b in ipairs(ui.buttons) do
            if b[1] == "install" then modules() else add(b[1], b[2], b[3], b[4], PAY_ICON[b[1]]) end
        end
    elseif st == "empty" then
        modules()
    elseif st == "locked" then
        add("card", getText("IGUI_MinidoracatWatch_UseSlotCard", C.cardName(slot)), self.cardCount > 0, "primary", "card")
    elseif st ~= "off" then
        add("remove", getText("IGUI_MinidoracatWatch_RemoveModule"), true, "normal", "screwdriver")
    end
    return out
end

-- 功能清單：{ 標籤, 說明, title＝標籤＋說明, 圖示, tip＝缺模組時的取得方式, need＝缺的模組 id（按下打開取得方式視窗）}
-- （可用＝勾、停用＝暫停、缺模組／沒開放＝叉）
-- 伺服器的小地圖設定把這項功能整個關了（C.serverOff）時一律寫「伺服器未開放」：裝了模組也沒有作用，讓玩家與管理員知道要去開
function M:buildFeatures()
    local out = {}
    for _, f in ipairs(FEATURES) do
        local ok, reason = C.gate(self.playerNum, f, "mini")
        if C.serverOff(f) then ok, reason = false, "IGUI_MinidoracatWatch_Reason_ServerOff" end
        local icon = ok and "check" or (PAUSE_REASONS[reason] and "pause" or "close")
        local label, note = getText("IGUI_MinidoracatWatch_Feature_" .. f), (not ok and reason) and getText(reason) or nil
        local w = 10 + 16 + 5 + measure(label) + (note and 6 + measure(note) or 0) + 10
        local tip, need = nil, nil
        if not ok and self.guideOk then tip, need = acquireTip(f, reason) end -- 只有缺件按鈕用得到（視窗開不了就沒有按鈕）
        out[#out + 1] = { label = label, note = note, title = note and (label .. "  " .. note) or label, icon = icon, ok = ok,
            w = w, tip = tip, need = need }
    end
    return out
end

-- 標題列下的橫幅：{ 文字, 底色 token, 字色 token, 框 token, 圖示, 電池按鈕樣式（nil＝不放按鈕）}
function M:banner(player, watch)
    if watch ~= C.watchOf(self.playerNum) then
        return getText("IGUI_MinidoracatWatch_Banner_NotWorn"), "warnSurface", "warnText", "warnLine", "warning", nil
    end
    local c = W.power(watch)
    if c == nil or c <= 0 then
        -- 小地圖會怎樣照生效的規則寫（C.deadMapText：不需要錶、關閉、無訊號、保留、看錶…），不一律寫「無訊號」
        local key = c == nil and "IGUI_MinidoracatWatch_Banner_NoBattery" or "IGUI_MinidoracatWatch_Banner_Dead"
        return getText(key, C.deadMapText(player)), "errorSurface", "errorText", "errorLine", "battery", "primary"
    end
    if c <= W.LOW_CHARGE then
        return getText("IGUI_MinidoracatWatch_Banner_Low", tostring(C.percent(c)), C.timeText(c, C.fullRuntime(player, watch))),
            "warnSurface", "warnText", "warnLine", "warning", "normal"
    end
    -- 經濟系統的租約到期、自動續租還在重試（設計稿 banner grace）
    local retry = C.Pay.bannerText(player, watch)
    if retry then return retry, "warnSurface", "warnText", "warnLine", "clock", nil end
    return nil
end

-- 底部電量列的文字（充電中另加「約多久充滿」，MinidoracatWatch.lua 的 W.chargeState／W.chargeHoursToFull）
function M:composeFoot(player, watch)
    local c = watch and W.charge(watch)
    if not watch then return getText("IGUI_MinidoracatWatch_Status_NoWatch") end
    if not W.needBattery() then return getText("IGUI_MinidoracatWatch_Foot_NoBatteryNeeded") end
    if c == nil then return getText("IGUI_MinidoracatWatch_Foot_NoBattery") end
    if c <= 0 then return getText("IGUI_MinidoracatWatch_Foot_Dead") end
    local hours = C.fullRuntime(player, watch)
    local d, h = W.timeLeft(c, hours)
    local s
    if d == 0 and h == 0 then
        s = getText("IGUI_MinidoracatWatch_Foot_ChargeUnderHour", tostring(C.percent(c)))
    else
        s = getText("IGUI_MinidoracatWatch_Foot_Charge", tostring(C.percent(c)), C.timeText(c, hours))
    end
    if W.lightLit(player, watch) then s = getText("IGUI_MinidoracatWatch_Foot_LightOn", s) end
    local where = W.chargeState(player)
    local toFull = where and W.chargeHoursToFull(player, watch)
    if toFull then
        s = getText(where == "car" and "IGUI_MinidoracatWatch_Foot_ChargingCar" or "IGUI_MinidoracatWatch_Foot_ChargingHouse",
            s, C.timeText(1, toFull))
    end
    return s
end

-- 由左到右排一列按鈕、放不下換行；最後一列底緣貼在 bottom，多的列往上長。回第一列的 y。
-- 底列按鈕佔的寬度用出現過的最大寬度（footW，arrange 記的）：標題換了，列數與後面按鈕的位置不跟著跳
local function flow(btns, n, left, right, bottom, gap)
    local rowH, rows, x = 0, 1, left
    for i = 1, n do
        local b = btns[i]
        rowH = math.max(rowH, b.height)
        local bw = b.footW or b.width
        if i > 1 and x + bw > right then rows, x = rows + 1, left end
        x = x + bw + gap
    end
    local y = bottom - rows * rowH - (rows - 1) * 6
    local top = y
    x = left
    for i = 1, n do
        local b = btns[i]
        local bw = b.footW or b.width
        if i > 1 and x + bw > right then x, y = left, y + rowH + 6 end
        b:setX(x)
        b:setY(y)
        b:setVisible(true)
        x = x + bw + gap
    end
    return top
end

-- 動作按鈕（付費、解鎖卡、拆下）貼檢視區底緣。self.actTop＝整塊的頂（檢視區文字要在它之上）
function M:placeActions(n, y, width)
    self.actTop = flow(self.actBtns, n, INSP_X, width - PAD, y + self.bodyH, 8)
end

-- 空槽的安裝區，由上而下接在檢視區說明後面（self.listY，drawInspector 上一幀記的）：篩選列（收兩種以上等級、背包也有
-- 模組才有）、模組清單（最多 MOD_ROWS 列，多的捲動）、選中模組的說明（drawInspector 在 self.modDescY 畫）、「安裝模組」。
-- self.listBottom＝整塊的底緣（nil＝這一格沒有安裝區）
function M:placeList(on, width)
    local list, ib = self.modList, self.btnInstall
    on = on and self.listY ~= nil
    list:setVisible(on)
    ib:setVisible(on)
    local counts = on and self.filterCounts or nil
    local row, k = self.filterRow, 0
    for _, b in ipairs(self.filterBtns) do
        local f = b.internal
        if counts and (f == "all" or counts[f]) then
            k = k + 1
            row[k] = b
            b:setEnabled(f == "all" or #counts[f] > 0)
            b:setActive((self.modFilter or "all") == f)
        else
            b:setVisible(false)
        end
    end
    self.listBottom = nil
    if not on then return end
    local right, y = width - PAD, self.listY
    if k > 0 then
        local h = -flow(row, k, INSP_X, right, 0, 6)
        flow(row, k, INSP_X, right, y + h, 6)
        y = y + h + 8
    end
    local lw, lh = right - INSP_X, math.min(#self.modItems, MOD_ROWS) * list.rowHeight
    list:setX(INSP_X)
    list:setY(y)
    if list.width ~= lw or list.height ~= lh then list:resize(lw, lh) end
    if self.pickScroll and list.scrollToIndex then
        self.pickScroll = nil
        list:scrollToIndex(list:getSelectedIndex())
    end
    y = y + lh + 6
    self.modDescY = y
    if self.pickDesc then y = y + #wrap(self.pickDesc, lw) * fontH() + 6 end
    ib:setX(INSP_X)
    ib:setY(y)
    self.listBottom = y + ib.height
end

local function hideAll(btns) for _, b in ipairs(btns) do b:setVisible(false) end end

function M:update()
    C.ui().Window.update(self)
    local player, w = self:target()
    -- 沒戴錶：面板縮窄成只列背包裡的錶；戴上後回原寬
    local want = w and PANEL_W or EMPTY_W
    if self.width ~= want then self:setWidth(want) end
    local key = S.keyOf(w)
    if key ~= self.skinKey then self:applySkin(key) end
    local slot = self:selectedSlot()
    if player then self:scan(player, w, slot) end
    if w then
        self:setTitle(w:getDisplayName())
        self.icon = self.faceTex or w:getTex()
    else
        self:setTitle(getText("IGUI_MinidoracatWatch_DockLabel"))
        self.icon = nil
    end
    self:arrange(player, w)
end

-- 沒戴錶（設計稿 empty）：圖示＋「沒有戴地圖手錶」＋說明；背包裡有地圖手錶就列出來（電量、「戴上」）；分隔線下是主要按鈕
-- 「查看取得方式」。槽位、檢視區、功能列、音量列與電量列都不放
function M:arrangeEmpty(player, th, fh, width)
    self.sockets:setVisible(false)
    self.btnBanner:setVisible(false)
    hideAll(self.actBtns)
    hideAll(self.filterBtns)
    hideAll(self.featBtns)
    hideAll(self.footBtns)
    self.modList:setVisible(false)
    self.btnInstall:setVisible(false)
    self.autoCheck:setVisible(false)
    if self.volRow then self.volRow:setVisible(false) end
    self.bannerMsg, self.footY = nil, nil
    local y = th + GAP
    self.emptyY = y
    self.emptyHintW = width - 2 * PAD - 52
    y = y + math.max(40, fontH(UIFont.Medium) + 2 + #wrap(self.emptyHint, self.emptyHintW) * fh) + GAP
    local rows, wb = self.bagWatches, self.wearBtns
    local n = rows and math.min(#rows, WEAR_MAX) or 0
    self.bagY = nil
    if n > 0 then
        self.bagY = y
        y = y + fh + 6
        local rh = math.max(fh + 12, wb[1].height + 8)
        self.bagRowH = rh
        for i = 1, n do
            local b = wb[i]
            b.item = rows[i]
            b:setX(width - PAD - 8 - b.width)
            b:setY(y + (i - 1) * rh + math.floor((rh - b.height) / 2))
            b:setVisible(true)
        end
        y = y + n * rh + GAP
    end
    for i = n + 1, WEAR_MAX do wb[i]:setVisible(false) end
    local gb = self.btnGuide
    local guide = player ~= nil and self.guideOk == true
    gb:setVisible(guide)
    self.emptyLineY = nil
    if guide then
        gb:setTitle(self.guideOpenText)
        gb:setStyle("primary")
        self.emptyLineY = y
        gb:setX(PAD)
        gb:setY(y + 9)
        y = y + 9 + gb.height + GAP
    end
    local h = y + 4
    if h ~= self.height then self:setHeight(h) end
end

-- 版面：橫幅、槽位區、檢視區（動作按鈕、安裝區）、功能清單、音量列、電量列依內容排位；視窗高度跟著內容
function M:arrange(player, w)
    local th, fh, width = self:contentTop(), fontH(), self.width
    -- 標題列的調整鈕（關閉鈕左邊）：active＝音量列展開中
    local tune = self.btnTune
    if tune then
        tune:setVisible(player ~= nil and w ~= nil)
        -- 框架只有 chip 樣式畫得出 active：展開時換 chip（按下外觀），收起回 ghost
        tune:setStyle(self.volOpen == true and "chip" or "ghost")
        tune:setActive(self.volOpen == true)
        tune:setX(width - th - 4 - tune.width)
        tune:setY(math.max(0, math.floor((th - tune.height) / 2)))
    end
    if not (player and w) then return self:arrangeEmpty(player, th, fh, width) end
    hideAll(self.wearBtns)
    self.bagY, self.emptyLineY = nil, nil
    local y = th + GAP
    -- 橫幅
    local msg, _, _, _, _, bstyle = self:banner(player, w)
    local bb = self.btnBanner
    local showBtn = msg ~= nil and bstyle ~= nil and self.hasBattery == true
    bb:setVisible(showBtn)
    self.bannerY, self.bannerH, self.bannerMsg = y, 0, msg
    if msg then
        local c = W.charge(w)
        bb:setTitle(getText(c ~= nil and "IGUI_MinidoracatWatch_ReplaceBattery" or "IGUI_MinidoracatWatch_InsertBattery"))
        bb:setStyle(bstyle or "normal")
        self.bannerTextW = width - 2 * PAD - 44 - (showBtn and bb.width + 10 or 0)
        local h = math.max(bb.height + 12, #wrap(msg, self.bannerTextW) * fh + 16)
        self.bannerH = h
        bb:setX(width - PAD - 10 - bb.width)
        bb:setY(y + math.floor((h - bb.height) / 2))
        y = y + h + GAP
    end
    -- 槽位區與檢視區
    self.bodyY = y
    local sk = self.sockets
    sk:setY(y)
    sk:setVisible(true)
    local leftH = sk:areaH()
    if sk.height ~= leftH then sk:setHeight(leftH) end
    self.bodyH = math.max(leftH, INSP_MIN_H)
    local acts = self.actions or {}
    local n = math.min(#acts, MAX_ACTIONS)
    local inspW = width - INSP_X - PAD
    for i = 1, n do
        local b, a = self.actBtns[i], acts[i]
        b:setTitle(a.title)
        b:setIcon(a.icon)
        b:setStyle(a.style)
        b:setEnabled(a.enabled)
        b.internal = a.id
        if b.width > inspW then b:setWidth(inspW) end
    end
    for i = n + 1, MAX_ACTIONS do self.actBtns[i]:setVisible(false) end
    self:placeActions(n, y, width)
    self:placeList(self.listOn == true and not self.noModule, width)
    -- 付費確認頁的「到期自動續租」：排在 drawInspector 上一幀留的位置（self.sheetCheckY）
    local sheet = self.payUi and self.payUi.sheet
    local auto = sheet and sheet.auto
    local ac = self.autoCheck
    ac:setVisible(auto ~= nil and self.sheetCheckY ~= nil)
    if auto and self.sheetCheckY then
        ac:setChecked(auto.on, true)
        ac:setEnabled(auto.enabled)
        ac:setX(INSP_X)
        ac:setY(self.sheetCheckY)
    end
    -- 檢視區的文字與安裝區（上一幀量到的底緣）壓到按鈕時，檢視區往下長、按鈕跟著往下
    local over = math.max(self.textBottom or 0, self.listBottom or 0) + 6 - self.actTop
    if over > 0 then
        self.bodyH = self.bodyH + over
        self:placeActions(n, y, width)
    end
    y = y + self.bodyH + GAP
    -- 功能清單：可用、停用、伺服器未開放的自畫膠囊；缺模組而取得方式視窗開得了的是按鈕（滑過寫去哪裡找、按下開視窗）。
    -- 放不下換行；「取得方式」按鈕排在最後，放不下就換行
    self.featY = y
    local x, rows, k = PAD, 1, 0
    local rowH = fh + 12
    for i, f in ipairs(self.feats or {}) do
        local b = nil
        if f.need and self.guideOk then
            k = k + 1
            b = self.featBtns[k]
            b:setTitle(f.title)
            if b._tip ~= f.tip and b.setTooltip then b._tip = f.tip; b:setTooltip(f.tip) end
            b.internal = f.need
            f.w = b.width
        end
        f.btn = b
        if i > 1 and x + f.w > width - PAD then x, rows = PAD, rows + 1 end
        f.x, f.y = x, y + (rows - 1) * rowH
        if b then
            b:setX(x)
            b:setY(f.y + math.floor((fh + 8 - b.height) / 2))
            b:setVisible(true)
        end
        x = x + f.w + 6
    end
    for i = k + 1, #self.featBtns do self.featBtns[i]:setVisible(false) end
    local gb = self.btnGuide
    gb:setVisible(self.guideOk == true)
    if self.guideOk then
        gb:setTitle(self.guideText)
        gb:setStyle("normal")
        local row = rows
        if x > PAD and x + gb.width > width - PAD then x, row = PAD, row + 1 end
        gb:setX(x)
        gb:setY(y + (row - 1) * rowH + math.floor((fh + 8 - gb.height) / 2))
        rows = row
    end
    y = y + rows * rowH + GAP
    -- 音效音量列（調整鈕展開時）：電量列上方；每幀對齊目前設定（齒輪、ESC 改的也跟上；值沒變時 setValue 不動作）
    local vol = self.volRow
    if vol then
        vol:setVisible(self.volOpen == true)
        if self.volOpen then
            vol:setValue(MinidoracatWatchSound.volume(), true)
            vol:setY(y)
            y = y + vol.height + GAP
        end
    end
    -- 底部電量列：右側按鈕（由右而左），左側文字換行、下面一條電量條；背包沒電池時「裝入電池」停用，左邊寫一句
    local c = W.charge(w)
    self.btnInsert:setTitle(getText(c ~= nil and "IGUI_MinidoracatWatch_ReplaceBattery" or "IGUI_MinidoracatWatch_InsertBattery"))
    local spare = self.hasBattery == true
    self.btnInsert:setEnabled(spare)
    local p = W.power(w)
    self.btnInsert:setStyle((p == nil or p <= 0) and "primary" or "normal")
    self.btnRemove:setEnabled(c ~= nil)
    local screen = W.hasScreen(w)
    if screen then self.btnScreen:setTitle(C.screenLabel(w)) end
    local e = w == C.watchOf(self.playerNum) and W.status(player)
    local hasLight = e and W.modState(e, "light") ~= nil
    if hasLight then
        local on = W.lightOn(player)
        self.btnLight:setTitle(getText(on and "IGUI_MinidoracatWatch_LightOff" or "IGUI_MinidoracatWatch_LightOn"))
        self.btnLight:setActive(on == true)
        self.btnLight:setEnabled(on or W.lightAllowed(player) == true)
    end
    local L = MinidoracatWatchLook
    local look = nil
    if e and L then look = C.lookState(self.playerNum) end
    if look ~= nil then
        local queued = L.index(player) ~= -1
        self.btnLook:setTitle(getText(queued and "IGUI_MinidoracatWatch_Look_Stop" or "IGUI_MinidoracatWatch_Look_Start"))
        self.btnLook:setActive(C.lookActive(self.playerNum))
        self.btnLook:setEnabled(queued or look == true)
    end
    local show = { look ~= nil, hasLight == true, screen == true, true, true }
    local right, maxH, widest = width - PAD, 0, 0
    for i, b in ipairs(self.footBtns) do
        b:setVisible(show[i])
        if show[i] then
            right = right - b.width
            b:setX(right)
            right = right - 8
            maxH = math.max(maxH, b.height)
            -- 換不換列用按鈕出現過的最大寬度算：標題會換（開始⇄停止看錶、開燈⇄關燈），照當下寬度算的話一按版面就來回跳
            -- shortcut: 第一次換成較寬的標題時可能換列一次，之後固定；要連這一次都不跳得先量兩種標題
            b.footW = math.max(b.footW or 0, b.width)
            widest = widest + b.footW + 8
        end
    end
    self.footText = self:composeFoot(player, w)
    self.footBar = W.needBattery() and c or nil -- 電量條（沒有電池＝nil，不畫）
    local barH = self.footBar and 8 or 0
    -- 「背包裡沒有電池」：不需要電池的伺服器不寫（同一列已寫「不需要電池」）
    local spareNote = not spare and W.needBattery()
    local noteW = spareNote and measure(self.spareText) + 8 or 0
    self.footTextW = right - PAD - 4 - noteW
    self.spareX = nil
    local footH
    if width - 2 * PAD - 4 - widest - noteW >= FOOT_TEXT_MIN then
        local textH = #wrap(self.footText, self.footTextW) * fh
        footH = math.max(maxH + 16, textH + barH + 16)
        for _, b in ipairs(self.footBtns) do b:setY(y + math.floor((footH - b.height) / 2)) end
        self.footTextY = y + math.floor((footH - textH - barH) / 2)
        if spareNote then self.spareX, self.spareY = right + 8 - noteW, y + math.floor((footH - fh) / 2) end
    else
        -- shortcut: 按鈕換到文字下面時不寫「背包裡沒有電池」（停用的按鈕還在），要寫得另排一列；字寬的語言或大字級才會走到
        -- 按鈕多到文字放不下（嗶嗶腕機的螢幕鈕＋照明＋看錶，字寬的語言或大字級）：文字自己一列，按鈕排到下面、再放不下換列
        local row, k = self.footRow, 0
        for i = #self.footBtns, 1, -1 do
            if show[i] then
                k = k + 1
                row[k] = self.footBtns[i]
            end
        end
        self.footTextW = width - 2 * PAD
        local textH = #wrap(self.footText, self.footTextW) * fh + barH
        footH = 8 + textH + 8 - flow(row, k, PAD, width - PAD, 0, 8) + 8
        flow(row, k, PAD, width - PAD, y + footH - 8, 8)
        self.footTextY = y + 8
    end
    self.footY, self.footH = y, footH
    local h = y + footH
    if h ~= self.height then self:setHeight(h) end
end

-- ===== 繪製 =====
function M:drawHeader(UI, colors, w)
    local th = self:contentTop()
    -- 標題列右側按鈕（調整鈕、關閉鈕）左邊的位置：電量膠囊與遊騎兵右上的釘都靠它排
    local tune, right = self.btnTune, self.width - th - 6
    if tune and tune:getIsVisible() then right = tune.x - 6 end
    rect(self, 0, th - (self.skin == "crt" and 2 or 1), self.width, self.skin == "crt" and 2 or 1, colors.headLine)
    if self.skin == "spiffo" then
        for x = 0, self.width - 1, 32 do
            rect(self, x, th, math.min(16, self.width - x), 6, colors.stripeA)
            rect(self, x + 16, th, math.max(0, math.min(16, self.width - x - 16)), 6, colors.stripeB)
        end
    elseif self.skin == "ranger" then
        UI.Skin.dot(self, 5, 5, 5, colors.rivet)
    end
    -- 電量膠囊（關閉鈕左邊）：低電量＝警示色、沒電＝錯誤色；嗶嗶腕機的數字用等寬字
    local c = w and W.charge(w)
    if c == nil or not W.needBattery() then -- 不需要電池：不顯示電量
        -- 遊騎兵右上的釘只在沒有膠囊時畫：有膠囊時會露半顆在膠囊的圓角外
        if self.skin == "ranger" then UI.Skin.dot(self, right - 4, 5, 5, colors.rivet) end
        return
    end
    local f = self.mono and UIFont.Code or UIFont.Small
    local pct = C.percent(c) .. "%"
    local pw = 6 + 20 + 4 + measure(pct, f) + 8
    local px, ph = right - pw, th - 8
    local bg, fg = colors.battSurface or colors.well, colors.battText or colors.text
    if c <= 0 then bg, fg = colors.errorSurface, colors.errorText
    elseif c <= W.LOW_CHARGE then bg, fg = colors.warnSurface, colors.warnText end
    self.theme:fill(self, px, 4, pw, ph, bg, "pill")
    C.drawBattery(self, px + 6, 4 + math.floor((ph - 20) / 2), 20, w, self.theme)
    text(self, pct, px + 30, 4 + math.floor((ph - fontH(f)) / 2), fg, f)
end

function M:drawBanner(UI, colors, player, w)
    local msg, bg, fg, line, icon = self:banner(player, w)
    -- 只畫 arrange 排好的那一則：狀態在 update 與 prerender 之間變了（伺服器推送剛到）就等下一次 update，
    -- 不拿還沒算過（第一次是 nil）的寬度與高度去畫
    if not msg or msg ~= self.bannerMsg then return end
    local x, y, bw, h = PAD, self.bannerY, self.width - 2 * PAD, self.bannerH
    local shape = shapeOf(UI, self.theme, "control")
    self.theme:fill(self, x, y, bw, h, bg, shape)
    self.theme:border(self, x, y, bw, h, line, shape)
    UI.Icons.draw(self, icon, x + 12, y + math.floor((h - 18) / 2), 18, colors[fg])
    local lines = wrap(msg, self.bannerTextW)
    para(self, msg, x + 38, y + math.floor((h - #lines * fontH()) / 2), self.bannerTextW, colors[fg])
end

-- 膠囊：底色 token、圖示、文字（＋說明）。回寬度
local function chip(el, theme, x, y, h, bgTok, fgTok, icon, label, outline)
    local colors = theme.colors
    local w = 8 + (icon and 18 or 0) + measure(label) + 8
    if outline then theme:border(el, x, y, w, h, "border", "pill") else theme:fill(el, x, y, w, h, bgTok, "pill") end
    local tx = x + 8
    if icon then
        C.ui().Icons.draw(el, icon, tx, y + math.floor((h - 14) / 2), 14, colors[fgTok])
        tx = tx + 18
    end
    text(el, label, tx, y + math.floor((h - fontH()) / 2), colors[fgTok])
    return w
end

-- 資訊格（類別、耗電、槽位）：well 底＋換行文字。回下一格的 x
local function kvBox(el, theme, x, y, w, h, s, shape)
    theme:fill(el, x, y, w, h, "well", shape)
    para(el, s, x + 6, y + 5, w - 12, theme.colors.text)
    return x + w + 6
end

-- 資訊框：底色＋圖示＋換行文字。回下一個 y
local function box(el, theme, x, y, width, s, icon, kind)
    local UI, colors = C.ui(), theme.colors
    local lines = wrap(s, width - 40)
    local h = #lines * fontH() + 16
    local bg, fg = "well", "text"
    if kind == "warn" then bg, fg = "warnSurface", "warnText" end
    local shape = shapeOf(UI, theme, "control")
    if kind == "paused" then theme:border(el, x, y, width, h, "border", shape) else theme:fill(el, x, y, width, h, bg, shape) end
    UI.Icons.draw(el, icon, x + 10, y + 9, 18, colors[fg])
    para(el, s, x + 34, y + 8, width - 40, colors[fg])
    return y + h + 8
end

function M:drawInspector(UI, player, watch, slot)
    local theme = self.inspTheme
    local colors = theme.colors
    local x, y, width = INSP_X, self.bodyY, self.width - INSP_X - PAD
    -- 有按鈕的分支畫完時記下文字底緣（textBottom）、安裝區與自動續租勾選的位置，arrange 下一幀據此排位、讓檢視區長高
    self.textBottom, self.listY, self.sheetCheckY = nil, nil, nil
    if self.skin == "valutech" then
        -- 液晶檢視區（styles.mjs:325）：綠灰底＋2px 內框
        theme:fill(self, x - 10, y - 6, width + 20, self.bodyH + 12, "surface", shapeOf(UI, theme, "control"))
        for i = 0, 1 do self:drawRectBorder(x - 10 + i, y - 6 + i, width + 20 - 2 * i, self.bodyH + 12 - 2 * i, 1,
            colors.border.r, colors.border.g, colors.border.b) end
    end
    local fh = fontH()
    local st, rec = C.slotStatus(player, watch, slot)
    local name = C.slotName(slot)
    local busy = self:busyAction(player, watch, slot)
    local ui = self.payUi
    local stKey = busy and (busy.install and "Installing" or "Removing") or (ui and ui.chip) or st
    -- 等級膠囊＋狀態膠囊
    local tier = TIER_TOKEN[slot.tier] or "tierStd"
    local cx = x + chip(self, theme, x, y, fh + 6, tier, "tagText", nil, getText("IGUI_MinidoracatWatch_Tag_" .. slot.tier)) + 6
    local muted = st == "paused" or st == "dead" or st == "locked" or st == "empty" or st == "off"
    chip(self, theme, cx, y, fh + 6, (stKey == "lapsed") and "warnSurface" or "well",
        stKey == "lapsed" and "warnText" or (muted and "textMuted" or "text"), STATUS_ICON[stKey], getText("IGUI_MinidoracatWatch_St_" .. stKey))
    y = y + fh + 14
    local mh = fontH(UIFont.Medium)
    if busy then
        local mod = busy.install and C.moduleName(W.moduleByItem[busy.item:getFullType()].id) or C.moduleName(rec and rec.id or "")
        para(self, getText(busy.install and "IGUI_MinidoracatWatch_BusyInstall" or "IGUI_MinidoracatWatch_BusyRemove",
            mod, name), x, y, width, colors.text)
        return
    end
    if ui and ui.sheet then return self:drawSheet(UI, theme, x, y, width, ui) end
    local function payLines(yy)
        for _, l in ipairs(ui.lines) do yy = para(self, l[1], x, yy, width, colors[l[2]] or colors.text) + 4 end
        return yy
    end
    local cardNote = W.slotMode(slot) == "card" and st ~= "locked"
    if not rec then
        text(self, getText("IGUI_MinidoracatWatch_SlotTitle_" .. st, name), x, y, colors.text, UIFont.Medium)
        y = y + mh + 6
        if st == "off" then
            if ui then self.textBottom = payLines(y); return end
            para(self, getText("IGUI_MinidoracatWatch_Desc_Off", name), x, y, width, colors.text)
            return
        end
        y = para(self, getText("IGUI_MinidoracatWatch_Desc_Accepts", acceptsText(slot)), x, y, width, colors.text) + 4
        if slot.tier == "core" then y = para(self, getText("IGUI_MinidoracatWatch_Desc_Core"), x, y, width, colors.text) + 4 end
        if slot.tier == "addon" then y = para(self, getText("IGUI_MinidoracatWatch_Desc_Addon"), x, y, width, colors.text) + 4 end
        if ui and not ui.keep then
            y = payLines(y)
        elseif st == "locked" then
            y = box(self, theme, x, y, width, getText("IGUI_MinidoracatWatch_Desc_Card", C.cardName(slot), name), "card")
            local note = self.cardCount > 0 and getText("IGUI_MinidoracatWatch_CardCount", tostring(self.cardCount))
                or getText("IGUI_MinidoracatWatch_CardNone", C.cardName(slot))
            y = para(self, note, x, y, width, colors.textMuted) + 4
            if ui then y = payLines(y) end
            self.textBottom = y
            return
        else
            -- 伺服器不要求螺絲起子（W.needScrewdriver）就不提
            local key = W.needScrewdriver() and "IGUI_MinidoracatWatch_Desc_EmptyTool" or "IGUI_MinidoracatWatch_Desc_Empty"
            y = para(self, getText(key), x, y, width, colors.textMuted) + 4
            if ui then y = payLines(y) end
        end
        if self.noModule then
            y = para(self, getText("IGUI_MinidoracatWatch_NoModuleToInstall"), x, y, width, colors.textMuted)
        elseif self.listOn then
            -- 安裝區（placeList 排）：清單下面畫選中模組的說明
            self.listY = y + 4
            if self.pickDesc and self.modDescY and self.modList:getIsVisible() then
                para(self, self.pickDesc, x, self.modDescY, width, colors.text)
            end
        end
        self.textBottom = y
        return
    end
    local def = W.modules[rec.id]
    text(self, def and C.moduleName(def.id) or rec.item, x, y, colors.text, UIFont.Medium)
    y = y + mh + 6
    local desc = def and C.moduleDesc(def.id)
    if desc then y = para(self, desc, x, y, width, colors.text) + 6 end
    -- 節能核心：耐力與保留小地圖（照沙盒，和物品停留說明同一份 C.ecoLines；scan 每 250ms 算好，這裡每幀只讀）
    if def and def.id == "eco" then
        for _, s in ipairs(self.ecoLines) do y = para(self, s, x, y, width, colors.text) + 4 end
        y = y + 2
    end
    -- 資訊格，每列三格：一般模組＝類別／耗電／槽位（未知模組只有槽位）；負重核心兩列＝階級／加成／耗電、
    -- 槽位狀態（租用剩多久）／這支錶合計，下面再寫這個角色現在的負重上限
    local kw = math.floor((width - 12) / 3)
    local tier = def and W.WEIGHT_CLASSES[def.class]
    local cells, n = self.kvCells, 0 -- 每幀重填同一個表（build 建的），不建 closure
    if tier then
        local v = C.Pay.canView(player, slot) and C.Pay.view(slot) or nil
        local word = (v and v.rental and not v.perm and st == "active") and getText("IGUI_MinidoracatWatch_RentLeft",
            C.Pay.leftText(v.left)) or getText("IGUI_MinidoracatWatch_St_" .. st)
        cells[1] = getText("IGUI_MinidoracatWatch_KV_Tier", C.ROMAN[tier])
        cells[2] = getText("IGUI_MinidoracatWatch_KV_Bonus", C.unitsText(W.moduleOff(def) and 0 or W.weightUnits(tier)))
        cells[3] = getText("IGUI_MinidoracatWatch_KV_Drain", drainText(def))
        cells[4] = getText("IGUI_MinidoracatWatch_KV_Slot", word)
        cells[5] = getText("IGUI_MinidoracatWatch_KV_WatchTotal", getText("IGUI_MinidoracatWatch_WeightUnitsShort",
            tostring(self.weightUnits or 0)))
        n = 5
    else
        if def then
            cells[1] = classLine(def)
            cells[2] = getText("IGUI_MinidoracatWatch_KV_Drain", drainText(def))
            n = 2
        end
        n = n + 1
        cells[n] = getText("IGUI_MinidoracatWatch_KV_Slot", name)
    end
    local shape = shapeOf(UI, theme, "control")
    for r = 1, n, 3 do
        local kh = 0
        for i = r, math.min(n, r + 2) do kh = math.max(kh, #wrap(cells[i], kw - 12) * fh + 10) end
        local kx = x
        for i = r, math.min(n, r + 2) do kx = kvBox(self, theme, kx, y, kw, kh, cells[i], shape) end
        y = y + kh + 6
    end
    y = y + 2
    -- 角色現在的負重上限（maxWeightText）
    if tier then
        y = para(self, getText("IGUI_MinidoracatWatch_WeightNow", maxWeightText(player)), x, y, width, colors.textMuted) + 6
    end
    if slot.orphan then
        y = box(self, theme, x, y, width, getText("IGUI_MinidoracatWatch_Desc_Orphan"), "warning", "warn")
    elseif st == "dead" then
        y = box(self, theme, x, y, width, getText("IGUI_MinidoracatWatch_Desc_Dead"), STATUS_ICON.dead, "paused")
    elseif st == "paused" and not (ui and not ui.keep) then
        y = box(self, theme, x, y, width, getText("IGUI_MinidoracatWatch_Desc_Paused", name), "pause", "paused")
    end
    if ui then y = payLines(y) end
    if cardNote then y = box(self, theme, x, y, width, getText("IGUI_MinidoracatWatch_Desc_CardOpened"), "card") end
    self.textBottom = y
end

-- 付費確認頁（C.Pay.ui 的 ui.sheet，設計稿 payA）：標題、金額框（金額、餘額、不足時還差多少）、價格剛變更、綁帳號說明、
-- 「到期自動續租」勾選（arrange 依 self.sheetCheckY 擺）與條款、處理中與錯誤訊息（ui.lines）；付款與取消照一般動作按鈕排在底緣
function M:drawSheet(UI, theme, x, y, width, ui)
    local colors, s, fh = theme.colors, ui.sheet, fontH()
    text(self, s.title, x, y, colors.text, UIFont.Medium)
    y = y + fontH(UIFont.Medium) + 8
    if s.amount then
        local iw = width - 20
        local h = (#wrap(s.amount, iw) + #wrap(s.balance, iw) + (s.short and #wrap(s.short, iw) or 0)) * fh + 16
        theme:border(self, x, y, width, h, "border", shapeOf(UI, theme, "control"))
        local yy = para(self, s.amount, x + 10, y + 8, iw, colors.text)
        yy = para(self, s.balance, x + 10, yy, iw, colors.textMuted)
        if s.short then para(self, s.short, x + 10, yy, iw, colors.errorText) end
        y = y + h + 8
    end
    if s.notice then y = para(self, s.notice, x, y, width, colors.warnText) + 4 end
    if s.amount then y = para(self, self.boundText, x, y, width, colors.textMuted) + 6 end
    if s.auto then
        self.sheetCheckY = y
        y = y + self.autoCheck.height + 4
    end
    if s.terms then y = para(self, s.terms, x, y, width, colors.textMuted) + 4 end
    for _, l in ipairs(ui.lines) do y = para(self, l[1], x, y, width, colors[l[2]] or colors.text) + 4 end
    self.textBottom = y
end

-- 功能清單的膠囊（缺模組而做成按鈕的那幾項由框架畫）
function M:drawFeatures(colors)
    local h = fontH() + 8
    for _, f in ipairs(self.feats or {}) do
        if f.x and not f.btn then chip(self, self.theme, f.x, f.y, h, "well", f.ok and "text" or "textMuted", f.icon, f.title, not f.ok) end
    end
end

-- 沒戴錶的畫面（版面在 arrangeEmpty）：圖示、標題、說明；背包裡的錶（圖示、名稱、電量）；「查看取得方式」上方的分隔線
function M:drawEmpty(UI, colors)
    local x, y, fh = PAD, self.emptyY or 40, fontH()
    self.theme:fill(self, x, y, 40, 40, "well", shapeOf(UI, self.theme, "control"))
    UI.Icons.draw(self, "watch", x + 10, y + 10, 20, colors.text)
    text(self, self.emptyTitle, x + 52, y, colors.text, UIFont.Medium)
    para(self, self.emptyHint, x + 52, y + fontH(UIFont.Medium) + 2, self.emptyHintW or 300, colors.textMuted)
    local rows = self.bagY and self.bagWatches
    if rows then
        text(self, self.bagText, x, self.bagY, colors.textMuted)
        local ry, rh = self.bagY + fh + 6, self.bagRowH
        local n = math.min(#rows, WEAR_MAX)
        self.theme:fill(self, x, ry, self.width - 2 * PAD, rh * n, "well", shapeOf(UI, self.theme, "control"))
        for i = 1, n do
            local tex = rows[i]:getTex()
            if tex then self:drawTextureScaled(tex, x + 8, ry + math.floor((rh - 20) / 2), 20, 20, 1, 1, 1, 1) end
            local ty = ry + math.floor((rh - fh) / 2)
            local name, note = self.bagNames[i], self.bagNotes[i]
            text(self, name, x + 36, ty, colors.text)
            if note ~= "" then text(self, note, x + 36 + measure(name) + 8, ty, colors.textMuted) end
            ry = ry + rh
        end
    end
    if self.emptyLineY then rect(self, x, self.emptyLineY, self.width - 2 * PAD, 1, colors.border) end
end

function M:drawFooter(UI, colors)
    local y, h, r = self.footY, self.footH, 24
    local foot = colors.footSurface or colors.surfaceTitle
    -- 底色往上多畫 r 再用 surface 蓋回：下緣跟著視窗圓角、上緣是直的
    self.theme:fill(self, 0, y - r, self.width, h + r, foot, shapeOf(UI, self.theme, "panel"))
    rect(self, 0, y - r, self.width, r, colors.surface)
    rect(self, 0, y, self.width, self.skin == "crt" and 2 or 1, self.skin == "crt" and colors.headLine or colors.border)
    if self.skin == "ranger" then
        UI.Skin.dot(self, 5, y + 5, 5, colors.rivet)
        UI.Skin.dot(self, self.width - 10, y + 5, 5, colors.rivet)
    end
    local by = para(self, self.footText, PAD, self.footTextY, self.footTextW, colors.titleText) + 4
    local c = self.footBar
    if c then
        rect(self, PAD, by, BAR_W, 4, colors.titleMuted, 0.35)
        if c > 0 then
            rect(self, PAD, by, math.max(1, math.floor(BAR_W * c)), 4,
                c <= W.LOW_CHARGE and (colors.warnStrong or colors.titleText) or colors.titleText)
        end
    end
    if self.spareX then text(self, self.spareText, self.spareX, self.spareY, colors.titleMuted, nil) end
end

local SCAN_LINE = { r = 0, g = 0, b = 0, a = 0.2 }

function M:prerender()
    C.ui().Window.prerender(self)
    local UI = C.ui()
    local colors = self.theme.colors
    local player, w = self:target()
    -- 這一幀 arrange 排的是沒戴錶的版面（footY＝nil），或 update 之後才拿下錶：畫沒戴錶的畫面
    if not (player and w and self.footY) then
        self:drawHeader(UI, colors, nil)
        self:drawEmpty(UI, colors)
        return
    end
    self:drawFooter(UI, colors)
    self:drawHeader(UI, colors, w)
    if self.skin == "crt" then
        -- 掃描線（styles.mjs:340）：畫在內容底下
        for y = self.bodyY, self.bodyY + self.bodyH, 3 do rect(self, PAD, y, self.width - 2 * PAD, 1, SCAN_LINE) end
    end
    self:drawBanner(UI, colors, player, w)
    self:drawInspector(UI, player, w, self:selectedSlot())
    self:drawFeatures(colors)
end

function M:render()
    C.ui().Window.render(self)
    local colors = self.theme.colors
    if self.skin == "nexus" then
        -- 角括號外框（styles.mjs:296-298）
        local a, n, wd, ht = colors.ring, 18, self.width, self.height
        rect(self, -4, -4, n, 2, a); rect(self, -4, -4, 2, n, a)
        rect(self, wd + 4 - n, ht + 2, n, 2, a); rect(self, wd + 2, ht + 4 - n, 2, n, a)
    elseif self.skin == "luthex" then
        local g = colors.gold
        self:drawRectBorder(3, 3, self.width - 6, self.height - 6, 1, g.r, g.g, g.b)
    end
end

-- ===== 拖放與按鈕 =====
function M:dropOn(player, watch, slot, item, def)
    local ok, why = C.dropCheck(player, watch, slot, def)
    if not ok then
        C.toast(player, why)
        return false
    end
    C.requestModule(player, watch, slot.id, item)
    return true
end

function M:onAction(b)
    local id = b and b.internal
    local player, w = self:target()
    if not (player and id) then return end
    local slot = self:selectedSlot()
    if id == "remove" then
        C.requestModule(player, w, slot.id, nil)
    elseif id == "card" then
        C.confirmUnlock(player, slot.id) -- 確認框（解鎖卡用掉就不能退）
    else
        C.Pay.press(id, player, slot)
    end
    self.scanAt = nil -- 下一幀重算檢視區
end

function M:onFilter(b)
    self.modFilter = b.internal ~= "all" and b.internal or nil
    self.scanAt = nil -- 下一幀依新的篩選重排模組清單
end

-- 「安裝模組」：裝清單選中的那種（背包裡第一個）
function M:onInstall()
    local player, w = self:target()
    local def = self.pickId and W.modules[self.pickId]
    if not (player and w and def) then return end
    local list = player:getInventory():getAllTypeRecurse(def.item)
    if list:size() > 0 then C.requestModule(player, w, self:selectedSlot().id, list:get(0)) end
    self.scanAt = nil
end

-- 付費確認頁的「到期自動續租」勾選：切換 C.Pay 確認頁的狀態（arrange 每幀照它對齊勾選）
function M:onSheetAuto()
    local player = self:target()
    if player then C.Pay.press("sheetAuto", player, self:selectedSlot()) end
    self.scanAt = nil
end

-- 「取得方式」按鈕：開視窗（選上次看的那樣，第一次是第一款錶）
function M:onGuide()
    local G = MinidoracatWatchGuide
    if G then G.open(self.playerNum, nil) end
end

-- 功能清單「需要 X 模組」的按鈕：開取得方式視窗、選到那個模組
function M:onFeature(b)
    local G, def = MinidoracatWatchGuide, W.modules[b.internal]
    if G and def then G.open(self.playerNum, def.item) end -- G.open 自己查開放程度與框架
end

-- 沒戴錶時的「戴上」：走原版穿戴（C.wearWatch）
function M:onWear(b)
    C.wearWatch(self:target(), b.item)
    self.scanAt = nil
end

-- 標題列的調整鈕：展開／收起音量列
function M:onTune() self.volOpen = not self.volOpen end

-- 音效音量列的 onChange（拖曳、點擊、滾輪、方向鍵）：寫進 ModOptions、存檔並排試聽（MinidoracatWatch_Sound.lua）
function M:onVolume(value) MinidoracatWatchSound.setVolume(value) end

function M:onInsert()
    local player, w = self:target()
    C.requestBattery(player, w, true)
end

function M:onRemove()
    local player, w = self:target()
    C.requestBattery(player, w, false)
end

function M:onScreen()
    local player, w = self:target()
    C.requestScreen(player, w)
end

function M:onLight()
    local player = self:target()
    C.toggleLight(player)
end

function M:onLook()
    local player = self:target()
    if player and MinidoracatWatchLook then MinidoracatWatchLook.toggle(player) end
end

-- ===== 開關 =====
local warned = false
local function toastAvoid()
    if not (panel and panel:getIsVisible()) then return nil end
    return panel:getAbsoluteX(), panel:getAbsoluteY(), panel.width, panel.height
end

function C.closePanel()
    local p = panel
    if not p then return end
    panel = nil
    lastX, lastY = p:getX(), p:getY()
    p:setVisible(false) -- Window：放掉手把焦點與焦點框
    p:removeFromUIManager()
end

function C.openPanel(pn, watchItem)
    C.closePanel()
    local UI = C.ui()
    if not (UI and UI.CAPABILITIES.table and UI.Table) then -- 模組清單要 UI.Table（rev 11 起，rev 14 一定有）
        if not warned then
            warned = true
            W.log("MinidoracatUI API rev 14 (controls + window + table) not found: the watch panel is unavailable")
        end
        C.toast(getSpecificPlayer(pn), getText("IGUI_MinidoracatWatch_UiTooOld"))
        return
    end
    if not Panel then
        Panel = UI.Window:derive("MinidoracatWatchPanel")
        for k, v in pairs(M) do Panel[k] = v end
        Panel.__index = Panel
        if UI.CAPABILITIES.toastAvoid and UI.Toast and UI.Toast.setAvoid then UI.Toast.setAvoid(LAYOUT_NAME, toastAvoid) end
    end
    local o = UI.Window.new({ x = math.floor((getCore():getScreenWidth() - PANEL_W) / 2), y = 120, width = PANEL_W,
        height = 560, title = "", closable = true, onClose = function() C.closePanel() end })
    setmetatable(o, Panel)
    o.playerNum = pn
    o.watchItem = watchItem
    o.sel = 1
    o.cardCount = 0
    o:build()
    o:applySkin(S.keyOf(watchItem or C.watchOf(pn)))
    o:select(1)
    ISLayoutManager.RegisterWindow(LAYOUT_NAME, UI.Window, o)
    if lastX then
        o:setX(lastX)
        o:setY(lastY)
    end
    panel = o
    o:update()
    o:addToUIManager()
end

function C.togglePanel(pn)
    if panel then C.closePanel() else C.openPanel(pn, nil) end
end

function C.isPanelOpen() return panel ~= nil end
function C.panel() return panel end
C.wrapText = wrap -- 測試用
