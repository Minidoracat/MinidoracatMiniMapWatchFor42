-- MinidoracatWatch_AdminUI.lua（client）：管理員設定視窗（Phase 4）與齒輪設定的「地圖錶管理」分類，以及伺服器清單的同步。
-- 版面照設計稿 admin.mjs：總覽、功能、槽位與價格、電池、核心、取得方式、殭屍掉落七個分類＋快速方案＋「檢查並套用」
-- （另開檢查窗 S.review，列出全部修改並填原因；2026-12 介面改版 temp/uiux-1212）。有改過還沒套用的頁籤名稱後面加「·」。
-- 控制項一律用 UI 框架（規劃書 §0）：UI.Window／Tabs／Checkbox／Dropdown／TextField／Button／Table／ScrollPanel／Toast；
-- 框架缺席或版本不足時分類照樣出現，按「開啟地圖錶設定」只提示，不退回原版外觀。
-- 資料與文字在 MinidoracatWatch_AdminModel.lua；伺服器端（權限、版本、設定檔、審計）在 server/MinidoracatWatch_Admin.lua。
require "ISUI/ISUIElement"
require "MinidoracatWatch"
require "MinidoracatWatch_AdminModel"
local W = MinidoracatWatchCore
local M = MinidoracatWatchAdminModel
local T = M.T
local AU = {}
MinidoracatWatchAdminUI = AU -- 內部表（測試與 E2E 用），不是公開 API

-- ===== 伺服器清單的同步（MP 客戶端；不需要 UI 框架）=====
-- 伺服器每次變更廣播一次；客戶端第一個 tick 補要一次（伺服器送的時候客戶端可能還在載入）。只收認得的形狀。
local function bool(v) if type(v) == "boolean" then return v end return nil end -- false 也要留（`and v or nil` 會丟掉）
function AU.onLists(args)
    local drains, slots = {}, {}
    for id, v in pairs(type(args.moduleDrains) == "table" and args.moduleDrains or {}) do
        if type(id) == "string" and type(v) == "number" then drains[id] = v end
    end
    for id, e in pairs(type(args.addonSlots) == "table" and args.addonSlots or {}) do
        if type(id) == "string" and type(e) == "table" and W.MODE_VALUE[e.mode] then
            slots[id] = {
                mode = e.mode,
                buy = bool(e.buy),
                buyPrice = type(e.buyPrice) == "number" and e.buyPrice or nil,
                rent = bool(e.rent),
                rentPrice = type(e.rentPrice) == "number" and e.rentPrice or nil,
                card = bool(e.card),
            }
        end
    end
    -- 玩家看的取得方式（伺服器已照開放程度裁切；沒送的欄位就是 nil：開放程度 1 沒有殭屍規則、2 沒有機率與每隻上限）
    local loot, drops = {}, {}
    for t, f in pairs(type(args.lootItems) == "table" and args.lootItems or {}) do
        if type(t) == "string" and type(f) == "number" then loot[t] = f end
    end
    for _, r in ipairs(type(args.drops) == "table" and args.drops or {}) do
        if type(r) == "table" and type(r.group) == "string" and type(r.item) == "string" then
            drops[#drops + 1] = { group = r.group, item = r.item, chance = type(r.chance) == "number" and r.chance or nil }
        end
    end
    W.clientLists.moduleDrains, W.clientLists.addonSlots = drains, slots
    W.clientLists.lootItems, W.clientLists.drops = loot, type(args.drops) == "table" and drops or nil
    W.clientLists.dropCap = type(args.dropCap) == "number" and args.dropCap or nil
    W.invalidate()
end

local function askLists()
    if not isClient() then return Events.OnTick.Remove(askLists) end
    local p = getSpecificPlayer(0)
    if not p then return end
    Events.OnTick.Remove(askLists)
    sendClientCommand(p, W.MODULE, W.CMD_LISTS_REQ, {})
end
Events.OnTick.Add(askLists)

-- 本機玩家（分割畫面依 to 找）
local function localPlayer(name)
    for pn = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(pn)
        if p and p:getUsername() == name then return p, pn end
    end
    return nil
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= W.MODULE or type(args) ~= "table" then return end
    if command == W.CMD_LISTS then return AU.onLists(args) end
    if command == W.CMD_ADMIN_STATE then return AU.onState(args) end
    if command == W.CMD_ADMIN_RESULT and AU.onResult then return AU.onResult(args) end
end)

-- ===== 齒輪設定的分類（主 MOD settingsApiVersion >= 3 的 visible(pn)）=====
-- v2 以下會忽略 visible、所有人都看得到（主 MOD docs/addon-api.md 3.12）：不足就不註冊、log 一次。
-- icon／group／order 是 settingsApiVersion 5 的欄位（設定視窗「管理員」群組的圖標與排序），舊版主 MOD 忽略。
AU.SECTION = {
    label = "IGUI_MinidoracatWatch_Admin_Section",
    icon = "settings", group = "admin", order = 12,
    actions = { { label = "IGUI_MinidoracatWatch_Admin_Open", tooltip = "IGUI_MinidoracatWatch_Admin_Open_tooltip",
        run = function(pn) AU.open(pn) end } },
    visible = function(pn) return W.isSettingsAdmin(getSpecificPlayer(pn)) end,
}
AU.registered = false
function AU.register()
    local api = MinidoracatMiniMapAPI
    if type(api) == "table" and type(api.settingsApiVersion) == "number" and api.settingsApiVersion >= 3
            and type(api.registerSettingsSection) == "function" then
        local ok, res = pcall(api.registerSettingsSection, W.MOD_ID, AU.SECTION)
        AU.registered = ok and res == true
    end
    if not AU.registered then
        W.log("MinidoracatMiniMapAPI.settingsApiVersion >= 3 not found: no admin settings category in the minimap settings")
    end
end
Events.OnGameStart.Add(AU.register)

local function notify(player, text)
    if player and HaloTextHelper then HaloTextHelper.addBadText(player, text) end
end

-- Economy 客戶端 facade 的上架入口（API_MAJOR 1、rev 4＋CAPABILITIES.shopAdd；Economy docs/entitlements-api.md
-- 「到商店上架」；late bind、不 require）：回 facade 或 nil, 原因鍵
function AU.shopApi()
    local EC = MinidoracatEconomy
    local CL = type(EC) == "table" and type(EC.v1) == "table" and EC.v1.Client or nil
    if type(CL) ~= "table" then return nil, "ShopNoEcon" end
    local caps = CL.CAPABILITIES
    if CL.API_MAJOR == 1 and type(CL.API_REVISION) == "number" and CL.API_REVISION >= 4 and type(caps) == "table"
            and caps.shopAdd == true and type(CL.openAdminShop) == "function" then
        return CL
    end
    return nil, "ShopOldEcon"
end

-- 上架清單：七款地圖錶（左手款，和戰利品、掉落同一個物品）、內建模組（含照明）、電池；解鎖卡不列（付費槽位有自己的流程）
function AU.shopItems()
    local out = {}
    for _, st in ipairs(W.STYLES) do out[#out + 1] = W.watchType(st) end
    for _, def in ipairs(W.moduleList) do
        if W.BUILTIN[def.id] then out[#out + 1] = def.item end
    end
    out[#out + 1] = W.BATTERY_TYPE
    return out
end

function AU.openShop(S)
    local CL = AU.shopApi()
    if not CL then return end
    local ok, res, err = pcall(CL.openAdminShop, W.MOD_ID, AU.shopItems())
    if ok and res == true then return end
    W.log("Economy openAdminShop failed: " .. tostring(ok and err or res))
    notify(S and S.player or getSpecificPlayer(0), T(ok and err == "forbidden" and "ShopForbidden" or "ShopFailed"))
end

-- ===== UI 框架 =====
-- 需要 rev 16（ScrollPanel、Text.wrap、TextField:setInvalid）＋window／controls／dialog／dropdown／table；Toast 選用。
-- widget 檔不保證排在本檔之前，自己 pcall require。
if not (MinidoracatUI and MinidoracatUI.v1) then pcall(require, "MinidoracatUI/V1") end
pcall(require, "MinidoracatUI/VirtualList")
pcall(require, "MinidoracatUI/TextWrap")
pcall(require, "MinidoracatUI/Widgets/Controls")
pcall(require, "MinidoracatUI/Widgets/Window")
pcall(require, "MinidoracatUI/Widgets/Dropdown")
pcall(require, "MinidoracatUI/Widgets/Table")
pcall(require, "MinidoracatUI/Widgets/ScrollPanel")
pcall(require, "MinidoracatUI/Widgets/Toast")
local UI = MinidoracatUI and MinidoracatUI.v1
local CAPS = UI and UI.CAPABILITIES
AU.UI_REV = 16
AU.uiReady = UI ~= nil and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= AU.UI_REV
    and type(CAPS) == "table" and CAPS.window == true and CAPS.controls == true and CAPS.dialog == true
    and CAPS.dropdown == true and CAPS.table == true and CAPS.scrollPanel == true and CAPS.textWrap == true
    and CAPS.textFieldInvalid == true and UI.ScrollPanel ~= nil and type(UI.Text.wrap) == "function"

AU.state = nil -- 開著的視窗：{ pn, player, win, base, draft, rev, … }
AU.pending = {} -- MP：[帳號] = playerNum（等 adminState）
local sending, sequence = nil, 0 -- 送件的生命週期包含原版沙盒回傳，不依附視窗。

function AU.open(pn)
    local player = getSpecificPlayer(pn or 0)
    if not player then return end
    if not AU.uiReady then
        W.log("admin settings window needs MinidoracatUIFor42 API rev 16 (window, controls, dialog, dropdown, table, "
            .. "scrollPanel, textWrap, textFieldInvalid)")
        return notify(player, T("UiMissing"))
    end
    if not W.isSettingsAdmin(player) then return notify(player, T("Denied")) end
    if AU.state and AU.state.win then
        local win = AU.state.review and AU.state.review.win or AU.state.win -- 檢查窗開著時主視窗是藏起來的
        win:setVisible(true)
        win:bringToTop()
        return
    end
    if isClient() then
        if sending then
            sending.reopen = pn or 0
            return
        end
        AU.pending[player:getUsername()] = pn or 0
        sendClientCommand(player, W.MODULE, W.CMD_ADMIN_GET, {})
    else
        AU.build(pn or 0, player, W.Admin.state())
    end
end

function AU.onState(args)
    if type(args.to) ~= "string" then return end
    local player = localPlayer(args.to)
    if not player then return end
    if type(args.econ) == "string" then W.econStatus = args.econ end
    if AU.state and AU.state.player == player and AU.state.reloading then
        AU.state.reloading = false
        return AU.reload(args)
    end
    local pn = AU.pending[args.to]
    if pn == nil then return end
    AU.pending[args.to] = nil
    if AU.uiReady and not sending and not AU.state then AU.build(pn, player, args) end
end

-- 頁尾的「不合法」「沒有修改」是上次按套用的結果：欄位改好、有了修改就不再成立，每次 refresh 重算
function AU.liveMsg(S)
    local msg = S.msg
    if msg == T("Invalid") then
        for _ in pairs(S.bad) do return msg end -- Kahlua 沒有 next()
        if M.problems(S.draft) == 0 then return nil end
    end
    if msg == T("NoChanges") and select(3, M.diff(S.base, S.draft)) > 0 then return nil end
    return msg
end

-- ============================================================
-- 視窗
-- ============================================================
if not AU.uiReady then return end

-- 不透明底的預設 theme（框架預設 surface 半透明，後面的視窗會透出來疊在設定標籤上）；檢查窗也用這個
require "MinidoracatWatch_Skins"
local THEME = MinidoracatWatchClient.Skins.defaultTheme(UI)
local COL = THEME.colors
local FONT = UIFont.Small
local FH = getTextManager():getFontHeight(FONT)
local CH = FH + 10 -- 控制項高
local ROW = CH + 6
local PAD = 14
local GAP = 8
local WIN_W, WIN_H = 880, 680
local FOOT_H = CH + 16
AU.TABS = { "overview", "features", "slots", "battery", "cores", "acquire", "zombies" }

local function measure(s) return getTextManager():MeasureStringX(FONT, s) end

local function wrap(text, width) return UI.Text.wrap(text, width, FONT) end -- 快取的唯讀表：只讀不改

-- ===== 分頁內容：自繪元件（ISUIElement 基底、不畫底），畫自己的文字列；放在 UI.ScrollPanel 裡捲動 =====
-- 文字列帶 dot＝在它左邊 10px 畫一個同色小點（一覽裡改過還沒套用的值）
local DOT = UI.Skin and UI.Skin.dot
local Pane = ISUIElement:derive("MinidoracatWatchAdminPane")
function Pane:render()
    for i = 1, #self.texts do
        local t = self.texts[i]
        local c = COL[t.token] or COL.text
        if t.dot and DOT then DOT(self, t.x - 10, t.y + math.floor((FH - 6) / 2), 6, c, nil, nil) end
        self:drawText(t.text, t.x, t.y, c.r, c.g, c.b, c.a, FONT)
    end
end
-- 內容高度＝最低的文字列與子元件底緣（ScrollPanel 依可見子元件的底緣量捲動範圍）
local function fitPane(p)
    local h = 0
    for _, t in ipairs(p.texts) do h = math.max(h, t.y + FH + 2) end
    for _, c in pairs(p:getChildren()) do h = math.max(h, c:getY() + c:getHeight()) end
    p:setHeight(h)
end
local function newPane(S, x, y, w, h)
    local p = ISUIElement.new(Pane, x, y, w, h)
    p:initialise()
    p.texts, p.S = {}, S
    return p
end
local function text(p, s, x, y, token)
    local t = { text = s, x = x, y = y, token = token or "text" }
    p.texts[#p.texts + 1] = t
    return t
end
-- 換行文字，回下一行的 y
local function para(p, s, x, y, width, token)
    for _, line in ipairs(wrap(s, width)) do
        text(p, line, x, y, token or "textMuted")
        y = y + FH + 2
    end
    return y
end

-- ===== 控制項綁定：每個控制項登記一個 sync，重新載入或套用方案時照 draft 寫回（不觸發回呼）=====
local function changed(S) AU.refresh(S) end

local function check(S, p, x, y, label, get, set, width)
    local cb = UI.Checkbox.new({ x = x, y = y, width = width, label = label, checked = get(), theme = THEME,
        onChange = function(_, v) set(v); changed(S) end })
    p:addChild(cb)
    S.binds[#S.binds + 1] = function() cb:setChecked(get() == true, true) end
    return cb
end
-- sb* 的控制項依沙盒鍵記在 S.ctrl（E2E 直接操作同一個控制項）
local function sbCheck(S, p, x, y, key, label, width)
    local c = check(S, p, x, y, label or M.sbLabel(key), function() return S.draft.sb[key] end,
        function(v) S.draft.sb[key] = v end, width)
    S.ctrl[key] = c
    return c
end

local function dropdown(S, p, x, y, w, options, get, set)
    local dd = UI.Dropdown.new({ x = x, y = y, width = w, height = CH, options = options, selected = get(), theme = THEME,
        maxRows = 10, onChange = function(_, id) set(id); changed(S) end })
    p:addChild(dd)
    S.binds[#S.binds + 1] = function() dd:setSelected(get(), true) end
    return dd
end
local function enumOptions(key, labels)
    local f, out = M.FIELD[key], {}
    for v = f.min, f.max do
        out[#out + 1] = { id = v, label = labels and labels[v] or getText("Sandbox_MinidoracatWatch_" .. key .. "_option" .. v) }
    end
    return out
end
local function sbDropdown(S, p, x, y, w, key, labels)
    local c = dropdown(S, p, x, y, w, enumOptions(key, labels), function() return S.draft.sb[key] end,
        function(v) S.draft.sb[key] = v end)
    S.ctrl[key] = c
    return c
end

-- 不合法的欄位：記進 S.bad（擋住套用）＋框架的錯誤狀態（紅框＋警示圖示，訊息是滑鼠提示與焦點說明）
local function markBad(S, tf, bad, msg)
    S.bad[tf] = bad or nil
    tf:setInvalid(bad == true, bad and msg or nil)
end
-- 數字欄：文字合法就寫進 draft，不合法 markBad；parse(text) → 值或 nil；msg＝不合法時的說明
local function field(S, p, x, y, w, get, set, parse, msg)
    local tf
    tf = UI.TextField.new({ x = x, y = y, width = w, height = CH, text = tostring(get()), theme = THEME,
        onChange = function(_, s)
            local v = parse(s)
            markBad(S, tf, v == nil, msg)
            if v ~= nil then set(v) end
            changed(S)
        end })
    p:addChild(tf)
    S.binds[#S.binds + 1] = function()
        markBad(S, tf, false, nil)
        tf:setText(tostring(get()))
    end
    return tf
end
local function rangeText(min, max) return T("Range", M.num(min), M.num(max)) end
local function intParser(min, max)
    return function(s)
        local v = tonumber(s)
        if v and v == math.floor(v) and v >= min and v <= max then return v end
        return nil
    end
end
local function sbField(S, p, x, y, w, key)
    local f = M.FIELD[key]
    local c = field(S, p, x, y, w, function() return S.draft.sb[key] end, function(v) S.draft.sb[key] = v end,
        intParser(f.min, f.max), rangeText(f.min, f.max))
    S.ctrl[key] = c
    return c
end

local function button(p, x, y, title, onClick, style, width, icon)
    local b = UI.Button.new({ x = x, y = y, width = width, height = CH, title = title, style = style, icon = icon,
        theme = THEME, onClick = onClick })
    p:addChild(b)
    return b
end

-- 標籤＋控制項同一列：標籤在左（寬 lw），回控制項的 x
local function labeled(p, s, x, y, lw)
    text(p, UI.Text and UI.Text.fit and UI.Text.fit(s, lw - 6, FONT) or s, x, y + (CH - FH) / 2, "text")
    return x + lw
end

-- ===== 分類：總覽 =====
local function buildOverview(S, p)
    local w = p.width
    local y = 0
    sbCheck(S, p, 0, y, "Enabled", T("Enable"))
    y = para(p, T("Enable_desc"), 0, y + CH + 2, w) + GAP
    text(p, T("Presets"), 0, y, "text")
    y = para(p, T("Presets_desc"), 0, y + FH + 4, w) + 4
    local presets = M.presets() -- 單人遊戲多一個「單人」，排第一個
    -- 一列排得下就排一列；有標題放不下就每列兩個，免得按鈕截字（家族翻譯包字型的英文「Standard (recommended)」
    -- 約 199px，四欄每格只剩約 183px）。20＝框架按鈕左右內距（UI 框架 Controls.lua PAD_X）
    local cols = #presets
    local cw = math.floor((w - (cols - 1) * GAP) / cols)
    for _, id in ipairs(presets) do
        if cols > 2 and measure(T("Preset_" .. id)) + 20 > cw then
            cols = 2
            cw = math.floor((w - GAP) / 2)
        end
    end
    local rowY, maxY = y, y
    for i, id in ipairs(presets) do
        local col = (i - 1) % cols
        if col == 0 and i > 1 then rowY = maxY + GAP end
        local x = col * (cw + GAP)
        button(p, x, rowY, T("Preset_" .. id), function()
            M.applyPreset(S.draft, id)
            AU.syncAll(S)
            S.msg = T("PresetApplied", T("Preset_" .. id))
            changed(S)
        end, "normal", cw, nil) -- 起點一樣重：不把「標準」畫成主要按鈕（和頁尾「檢查並套用」搶）
        maxY = math.max(maxY, para(p, T("Preset_" .. id .. "_desc"), x, rowY + CH + 4, cw))
    end
    y = maxY + GAP
    text(p, T("Summary"), 0, y, "text")
    S.summaryTop, S.summaryPane = y + FH + 4, p
end

-- ===== 分類：功能 =====
local function buildFeatures(S, p)
    local w = p.width
    local y = para(p, T("Features_desc"), 0, 0, w) + 4
    local cw = math.floor((w - GAP * 2) / 2)
    for i, f in ipairs(M.FEATURES) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x = col * (cw + GAP * 2)
        local labels = {}
        for v = 1, #f.values do labels[v] = M.ruleText(f, v) end
        local dx = labeled(p, M.featureName(f.id), x, y + row * ROW, 120)
        sbDropdown(S, p, dx, y + row * ROW, cw - 120, f.key, labels)
    end
    y = y + math.ceil(#M.FEATURES / 2) * ROW + 4
    y = para(p, T("ScanNote"), 0, y, w) + GAP
    text(p, T("Ranges"), 0, y, "text")
    y = y + FH + 6
    local keys = { "ScanRadius", "DetectRadius", "MilDetectRadius", "CommRange", "LongCommRange", "LightRadius" }
    for i, k in ipairs(keys) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x = col * (cw + GAP * 2)
        local dx = labeled(p, M.sbLabel(k), x, y + row * ROW, cw - 110)
        sbField(S, p, dx, y + row * ROW, 100, k)
    end
    y = y + 3 * ROW + 2
    para(p, T("Ranges_desc"), 0, y, w)
end

-- ===== 分類：槽位與價格 =====
-- 左邊 AU.SLOT_W 寬的槽位清單（內建六級 M.TIERS＋其他 MOD 的預設＋每個第三方槽位；兩行：名稱與目前的開啟方式，改過還沒
-- 套用的畫點），右邊一次編輯一個槽位（AU.selectSlot）：開啟方式在最上面；經濟系統才用得到的欄位（買斷、租用、幣別、續租、
-- 解鎖卡）在下面的子區塊 form.econ，開啟方式不是「經濟系統」時整塊隱藏（AU.refresh，同時丟掉裡面打到一半的壞值）。
AU.SLOT_W = 300
local SLOT_ROW = FH * 3 + 14 -- 名稱＋最多兩行開啟方式（拉丁語系的租買價格一行放不下）
local SlotCell = ISUIElement:derive("MinidoracatWatchAdminSlotCell")
function SlotCell:render()
    local e = self.entry
    if not e then return end
    UI.Table.rowBackground(self)
    local sel = self.list:isSelected(self.index)
    if sel then self:drawRect(0, 0, 2, self.height, 1, COL.accent.r, COL.accent.g, COL.accent.b) end
    local c, m = sel and COL.accent or COL.text, COL.textMuted
    self:drawText(e.name, 12, 5, c.r, c.g, c.b, 1, FONT)
    self:drawText(e.sub or "", 12, 7 + FH, m.r, m.g, m.b, 1, FONT)
    if e.sub2 then self:drawText(e.sub2, 12, 9 + FH * 2, m.r, m.g, m.b, 1, FONT) end
    if e.dirty and DOT then DOT(self, self.width - 16, 5 + math.floor((FH - 6) / 2), 6, COL.accent, nil, nil) end
end

-- 經濟系統的欄位，照設計稿 adminSlots 的順序：{ 設定欄位（W.SLOT_CFG_KEYS）, 沙盒鍵後綴, 控制項 }
local ECON_ROWS = { { "buy", "Buy", "check" }, { "buyPrice", "BuyPrice", "field" }, { "rent", "Rent", "check" },
    { "rentPrice", "RentPrice", "field" }, { "rentDays", "RentDays", "field" }, { "currency", "Currency", "dropdown" },
    { "autoRenew", "AutoRenew", "check" }, { "retryHours", "RetryHours", "field" },
    { "reminderHours", "ReminderHours", "field" }, { "card", "Card", "check" } }
local CTRL_W = { check = 40, field = 96, dropdown = 220 }

local function buildSlots(S, p)
    local w = p.width
    local y = para(p, T("Slots_desc"), 0, 0, w) + 2
    if W.econStatus ~= "READY" then
        local hint = W.econAbsent() and T("NoEcon_hint") or getText("IGUI_MinidoracatWatch_PayPaused")
        y = para(p, hint, 0, y, w, "errorText") + 2
    end
    y = y + 4
    local fit = UI.Text and UI.Text.fit
    local fx = AU.SLOT_W + GAP * 2
    local fw = w - fx
    local modeOpts = {}
    for i, m in ipairs(M.MODES) do modeOpts[i] = { id = i, label = T("ModeOpt_" .. m) } end
    local price, priceMsg = intParser(1, 1000000000), rangeText(1, 1000000000)
    local curOpts = enumOptions("SlotAddonCurrency")
    -- 第三方槽位：改任何一欄就建立這個槽位的設定（存設定檔）；「用預設」刪掉它
    local function entry(id)
        if not S.draft.addon[id] then S.draft.addon[id] = M.copyEntry(M.slotEntry(S.draft, id)) end
        return S.draft.addon[id]
    end
    local function cur(id, f) return M.slotEntry(S.draft, id)[f] end
    -- 表單一列：標籤在左、控制項靠右；回控制項的 x
    local function at(pane, ry, col, kind)
        local cw = CTRL_W[kind]
        text(pane, fit and fit(T("Col_" .. col), fw - cw - GAP, FONT) or T("Col_" .. col), 0, ry + (CH - FH) / 2, "text")
        return fw - cw
    end
    S.slotRows, S.slotForms = {}, {}
    -- key＝內建槽位（含其他 MOD 的預設）的沙盒鍵；slot＝第三方槽位
    local function form(id, name, key, slot)
        local f = { fields = {} }
        local b0 = #S.binds
        local fp = newPane(S, fx, y, fw, 0)
        p:addChild(fp)
        local fy = 0
        if slot then
            local bw = measure(T("UseDefault")) + 30
            button(fp, fw - bw, 0, T("UseDefault"), function()
                S.draft.addon[slot.id] = nil
                AU.syncAll(S)
                changed(S)
            end, "ghost", bw, nil)
            fy = ROW
        end
        local mx = at(fp, fy, "mode", "dropdown")
        if key then
            S.ctrl[key] = dropdown(S, fp, mx, fy, CTRL_W.dropdown, modeOpts, function() return S.draft.sb[key] end,
                function(v) S.draft.sb[key] = v end)
        else
            dropdown(S, fp, mx, fy, CTRL_W.dropdown, modeOpts, function() return W.MODE_VALUE[cur(slot.id, "mode")] end,
                function(v) entry(slot.id).mode = M.MODES[v] end)
        end
        local ep = newPane(S, 0, fy + ROW, fw, 0)
        fp:addChild(ep)
        local ey = 0
        for _, r in ipairs(ECON_ROWS) do
            local name_, kind = r[1], r[3]
            local x = at(ep, ey, name_, kind)
            if key then
                local k = key .. r[2]
                if kind == "check" then sbCheck(S, ep, x, ey, k, "", CTRL_W.check)
                elseif kind == "dropdown" then sbDropdown(S, ep, x, ey, CTRL_W.dropdown, k)
                else
                    f.fields[#f.fields + 1] = { tf = sbField(S, ep, x, ey, CTRL_W.field, k), get = function() return S.draft.sb[k] end }
                end
            else
                local id = slot.id
                local get = function() return cur(id, name_) end
                if kind == "check" then
                    check(S, ep, x, ey, "", get, function(v) entry(id)[name_] = v end, CTRL_W.check)
                elseif kind == "dropdown" then
                    dropdown(S, ep, x, ey, CTRL_W.dropdown, curOpts, function() return W.CURRENCY_VALUE[cur(id, "currency")] end,
                        function(v) entry(id).currency = W.CURRENCIES[v] end)
                else
                    local parse, msg = price, priceMsg
                    if name_ ~= "buyPrice" and name_ ~= "rentPrice" then
                        local spec = M.FIELD["SlotAddon" .. r[2]]
                        parse, msg = intParser(spec.min, spec.max), rangeText(spec.min, spec.max)
                    end
                    local tf = field(S, ep, x, ey, CTRL_W.field, get, function(v) entry(id)[name_] = v end, parse, msg)
                    f.fields[#f.fields + 1] = { tf = tf, get = get }
                end
            end
            ey = ey + ROW
        end
        fitPane(ep)
        fitPane(fp)
        f.pane, f.econ = fp, ep
        -- 第三方槽位沒有自己的設定時跟著「其他 MOD 的預設」：預設一改就照生效值重寫這張表單（refreshSlots）
        if slot then
            f.binds = {}
            for i = b0 + 1, #S.binds do f.binds[#f.binds + 1] = S.binds[i] end
        end
        S.slotForms[id] = f
        S.slotRows[#S.slotRows + 1] = { id = id, key = key, slot = slot,
            name = fit and fit(name, AU.SLOT_W - 40, FONT) or name, sub = "", dirty = false }
    end
    for _, t in ipairs(M.TIERS) do form(t.key, getText("IGUI_MinidoracatWatch_Slot_" .. t.id), t.key, nil) end
    form("SlotAddon", T("AddonDefault"), "SlotAddon", nil)
    for _, slot in ipairs(M.addonSlots()) do form("addon:" .. slot.id, M.slotName(slot), nil, slot) end
    local listH = math.max(SLOT_ROW * 3, math.min(#S.slotRows * SLOT_ROW, p.height - y))
    -- 點列與鍵盤／手把移到哪一列都換右邊的表單：反白的列一定是正在編輯的槽位
    local function pick(_, item) if item then AU.selectSlot(S, item.id) end end
    S.slotList = UI.Table.new({ x = 0, y = y, width = AU.SLOT_W, height = listH, rowHeight = SLOT_ROW, cell = SlotCell,
        theme = THEME, onSelect = pick, onHighlight = pick })
    p:addChild(S.slotList)
    S.slotList:setItems(S.slotRows)
    AU.selectSlot(S, S.slotRows[1].id)
end

-- 右邊只顯示這個槽位的表單（id＝S.slotRows 的 id：沙盒鍵，或 "addon:"..第三方槽位 id）
function AU.selectSlot(S, id)
    for i, r in ipairs(S.slotRows) do
        local on = r.id == id
        S.slotForms[r.id].pane:setVisible(on)
        if on then
            S.slotSel = id
            S.slotList:setSelectedIndex(i)
        end
    end
end

local function entryChanged(x, y)
    for _, k in ipairs(W.SLOT_CFG_KEYS) do
        if x[k] ~= y[k] then return true end
    end
    return false
end
-- 槽位清單的第二行與點、右邊表單的經濟系統區塊（開啟方式不是經濟系統就隱藏，丟掉裡面的壞值：隱藏的欄位不擋套用）
local function refreshSlots(S)
    local econReady = W.econStatus == "READY"
    for _, r in ipairs(S.slotRows) do
        local x, e
        if r.slot then
            local id = r.slot.id
            x, e = M.slotEntry(S.base, id), M.slotEntry(S.draft, id)
            r.dirty = entryChanged(x, e) or (S.base.addon[id] == nil) ~= (S.draft.addon[id] == nil)
        else
            x, e = M.tierEntry(S.base, r.key), M.tierEntry(S.draft, r.key)
            r.dirty = entryChanged(x, e)
        end
        -- 開啟方式換成兩行，還放不下就截第二行
        local lines = wrap(M.tierText(e, econReady), AU.SLOT_W - 40)
        r.sub, r.sub2 = lines[1] or "", lines[2]
        if lines[3] and UI.Text.fit then r.sub2 = UI.Text.fit(lines[2] .. " " .. lines[3], AU.SLOT_W - 40, FONT) end
        local f = S.slotForms[r.id]
        if f.binds and S.draft.addon[r.slot.id] == nil then
            local typing = false -- 打到一半的壞值留著（打對一個字就會建立這個槽位自己的設定）
            for _, fd in ipairs(f.fields) do if S.bad[fd.tf] then typing = true end end
            if not typing then for _, b in ipairs(f.binds) do b() end end
        end
        local econ = e.mode == "econ"
        if not econ then
            for _, fd in ipairs(f.fields) do
                if S.bad[fd.tf] then
                    markBad(S, fd.tf, false, nil)
                    fd.tf:setText(tostring(fd.get()))
                end
            end
        end
        f.econ:setVisible(econ)
    end
end

-- ===== 分類：電池 =====
local function buildBattery(S, p)
    local w = p.width
    local half = math.floor(w / 2)
    -- 需要電池（關閉＝永遠不會沒電）｜沒電時（所有功能停用／只保留小地圖）
    sbCheck(S, p, 0, 0, "NeedBattery")
    local dx = labeled(p, M.sbLabel("DeadMode"), half, 0, 120)
    sbDropdown(S, p, dx, 0, w - dx, "DeadMode")
    local y = para(p, T("NeedBattery_desc"), 0, CH + 4, w) + 4
    dx = labeled(p, M.sbLabel("FullHours"), 0, y, 260)
    sbField(S, p, dx, y, 90, "FullHours")
    text(p, T("Unit_hours"), dx + 98, y + (CH - FH) / 2, "textMuted")
    y = para(p, T("FullHours_desc"), 0, y + CH + 4, w) + 2
    sbCheck(S, p, 0, y, "DrainOffline")
    sbCheck(S, p, math.floor(w / 2), y, "DrainPaused")
    y = y + ROW + 2
    -- 充電：兩個開關同一列；下一列各自對齊開關文字寫「從沒電到充滿約 [N] 小時」，開關關閉時時數欄停用（AU.refresh）。
    -- 車上＝引擎發動時；不扣車輛電瓶，文案不寫「從電瓶」。
    -- 開關文字的起點＝自動寬度扣掉文字寬（框架 Checkbox 的 toggle＋間距），不寫死框架常數
    local unit, full = T("Unit_hours"), T("ChargeFull")
    local uw = measure(unit)
    local function hoursRow(key, hoursKey, x, right)
        local cb = sbCheck(S, p, x, y, key)
        local lx = x + cb:getWidth() - measure(M.sbLabel(key))
        -- 標籤寬依字寬、最多到「欄位＋單位」剛好收在欄內（德文等長字串由 labeled 截短，不壓到右欄）
        local fx = labeled(p, full, lx, y + ROW, math.min(measure(full) + GAP, right - lx - 62 - uw))
        sbField(S, p, fx, y + ROW, 56, hoursKey)
        text(p, unit, fx + 62, y + ROW + (CH - FH) / 2, "textMuted")
    end
    hoursRow("ChargeCar", "CarHours", 0, half - GAP)
    hoursRow("ChargeHouse", "HouseHours", half, w)
    y = para(p, T("Charge_desc"), 0, y + ROW * 2, w) + 4
    text(p, T("Drains"), 0, y, "text")
    y = para(p, T("Drains_desc"), 0, y + FH + 4, w) + 4
    local cw = math.floor((w - GAP * 4) / 3)
    local function cell(i, top, label, get, set)
        local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
        local x = col * (cw + GAP * 2)
        local fx = labeled(p, label, x, top + row * ROW, cw - 96)
        text(p, "+", fx - 10, top + row * ROW + (CH - FH) / 2, "textMuted")
        field(S, p, fx, top + row * ROW, 64, get, set, intParser(0, 1000), rangeText(0, 1000))
        text(p, "%", fx + 70, top + row * ROW + (CH - FH) / 2, "textMuted")
    end
    for i, d in ipairs(M.DRAINS) do
        cell(i, y, M.moduleName(d[1]), function() return S.draft.sb[d[2]] end, function(v) S.draft.sb[d[2]] = v end)
    end
    cell(#M.DRAINS + 1, y, T("DrainLight"), function() return S.draft.sb.LightDrain end,
        function(v) S.draft.sb.LightDrain = v end)
    y = y + math.ceil((#M.DRAINS + 1) / 3) * ROW + 2
    text(p, T("DrainsAddon"), 0, y, "text")
    y = y + FH + 6
    local mods = M.addonModules()
    if #mods == 0 then
        text(p, T("DrainsNone"), 0, y, "textMuted")
        y = y + FH + 6
    else
        for i, def in ipairs(mods) do -- 全部列出：分頁在 ScrollPanel 裡捲動
            cell(i, y, M.moduleName(def.id), function() return M.addonDrain(S.draft, def) end,
                function(v) S.draft.drains[def.id] = v end)
        end
        y = y + math.ceil(#mods / 3) * ROW
    end
    button(p, 0, y, T("DrainReset"), function()
        for _, d in ipairs(M.DRAINS) do S.draft.sb[d[2]] = M.FIELD[d[2]].default end
        S.draft.sb.LightDrain = M.FIELD.LightDrain.default
        S.draft.drains = {}
        AU.syncAll(S)
        changed(S)
    end)
    y = y + ROW + 4
    text(p, T("Calc"), 0, y, "text")
    S.calcTop, S.calcPane = y + FH + 4, p
end

-- ===== 分類：核心（負重核心、節能核心；2026-10-14）=====
-- 三欄格線同電池頁的耗電格（標籤寬 cw-96、欄位 64、單位在欄位右邊）。負重核心的開關關掉時加成與耗電欄停用（AU.refresh），
-- 總上限後面的「＝+X%」也在 refresh 照 draft 重算。槽位的開法與價格在「槽位與價格」頁，上架在「取得方式」頁。
local TIER_LABELS = { "I", "II", "III" }
local function buildCores(S, p)
    local w = p.width
    local cw = math.floor((w - GAP * 4) / 3)
    local unit = T("Unit_units")
    -- 小標＋同一列的說明（說明在剩下的寬度內換行），回下一列的 y
    local function heading(y, title, hint)
        text(p, title, 0, y, "text")
        local hx = measure(title) + GAP
        return math.max(y + FH, para(p, hint, hx, y, w - hx)) + 4
    end
    -- 一格：標籤｜欄位｜單位；回欄位的 x
    local function cell(i, y, label, key, u, plus)
        local x = (i - 1) * (cw + GAP * 2)
        local fx = labeled(p, label, x, y, cw - 96)
        if plus then text(p, "+", fx - 10, y + (CH - FH) / 2, "textMuted") end
        sbField(S, p, fx, y, 64, key)
        text(p, u, fx + 70, y + (CH - FH) / 2, "textMuted")
        return fx
    end
    sbCheck(S, p, 0, 0, "WeightEnabled")
    local y = para(p, T("Weight_desc"), 0, CH + 4, w) + 4
    y = heading(y, T("WeightUnits"), T("WeightUnits_hint", M.weightPct(1)))
    for i = 1, 3 do cell(i, y, TIER_LABELS[i], "WeightUnits" .. i, unit) end
    y = heading(y + ROW + 4, T("CoreDrain"), T("CoreDrain_hint"))
    for i = 1, 3 do cell(i, y, TIER_LABELS[i], "DrainWeight" .. i, "%", true) end
    y = heading(y + ROW + 4, T("CoreLoot"), T("CoreLoot_hint"))
    for i = 1, 3 do sbCheck(S, p, (i - 1) * (cw + GAP * 2), y, "LootWeight" .. i, TIER_LABELS[i], cw) end
    y = heading(y + ROW + GAP, M.moduleName("eco"), T("Eco_hint"))
    sbCheck(S, p, 0, y, "EcoKeepsMap", T("EcoKeepsMap"))
    y = y + ROW
    cell(1, y, T("EcoDrain"), "EcoEnduranceDrain", "%")
    cell(2, y, T("EcoRegen"), "EcoEnduranceRegen", "%")
    para(p, T("Cores_note"), 0, y + ROW + GAP, w)
end

-- ===== 分類：取得方式 =====
-- 各物品的戰利品倍率（設定檔 lootItems）：一列一樣，名稱｜倍率下拉｜結果（最常見的地點有多稀有、幾個地點）。
-- 欄位照實際字寬排（pitfalls.md：寫死 x 時德文會疊字）；開關與結果在 AU.refresh 照草稿重算
local function buildLootItems(S, p, y)
    local w = p.width
    text(p, T("LootItems"), 0, y, "text")
    y = para(p, T("LootItems_desc"), 0, y + FH + 4, w) + 4
    local groups = M.lootGroups()
    local nameW, ddW = 0, 0
    for _, g in ipairs(groups) do
        for _, row in ipairs(g.rows) do nameW = math.max(nameW, measure(getItemNameFromFullType(row.type))) end
    end
    for _, o in ipairs(M.stepOptions()) do ddW = math.max(ddW, measure(o.label)) end
    nameW = math.min(nameW + 12, math.floor(w * 0.4))
    ddW = ddW + 40 -- 下拉的左右留白與箭頭
    local resX = nameW + ddW + GAP * 2
    S.lootRows = {}
    for _, g in ipairs(groups) do
        text(p, getText("IGUI_MinidoracatWatch_Guide_Group_" .. g.key), 0, y + 4, "textMuted")
        y = y + FH + 8
        for _, row in ipairs(g.rows) do
            local t = row.type
            local name = getItemNameFromFullType(t)
            text(p, UI.Text.fit and UI.Text.fit(name, nameW - 6, FONT) or name, 0, y + (CH - FH) / 2, "text")
            local dd = dropdown(S, p, nameW + GAP, y, ddW, M.stepOptions(), function() return S.draft.loot[t] or 1 end,
                function(v) S.draft.loot[t] = v ~= 1 and v or nil end)
            local res = text(p, "", resX, y + (CH - FH) / 2, "textMuted")
            S.lootRows[#S.lootRows + 1] = { row = row, dd = dd, res = res }
            y = y + ROW
        end
    end
    return y
end

local function buildAcquire(S, p)
    local w = p.width
    -- 玩家能看到的取得方式（沙盒 AcquireGuide）：放最上面，下面的開關與倍率都會改變玩家看到的內容
    local gl = M.sbLabel("AcquireGuide")
    local gx = labeled(p, gl, 0, 0, math.min(math.max(measure(gl) + 16, 160), math.floor(w / 2)))
    sbDropdown(S, p, gx, 0, 220, "AcquireGuide")
    local y = para(p, T("Guide_desc"), 0, ROW + 2, w) + GAP
    text(p, T("LootStyles"), 0, y, "text")
    y = para(p, T("LootStyles_desc"), 0, y + FH + 4, w) + 4
    local cw = math.floor(w / 4)
    for i, st in ipairs(M.LOOT_STYLES) do
        local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
        sbCheck(S, p, col * cw, y + row * ROW, "Loot" .. st, getItemNameFromFullType(W.watchType(st)), cw - 8)
    end
    y = y + 2 * ROW
    local amount = {}
    for v = 1, 4 do amount[v] = T("Amount_" .. v) end
    local dx = labeled(p, T("LootWatchAmount"), 0, y, 260)
    sbDropdown(S, p, dx, y, 140, "LootWatchAmount", amount)
    y = y + ROW + 4
    local function row(key, label, desc, amountKey)
        sbCheck(S, p, 0, y, key, label)
        if amountKey then
            local ax = labeled(p, T("Amount"), w - 230, y, 80)
            sbDropdown(S, p, ax, y, 140, amountKey, amount)
        end
        y = para(p, desc, 0, y + CH + 2, w - 240) + GAP
    end
    row("LootModules", T("LootModules"), T("LootModules_desc"), "LootModuleAmount")
    row("LootCards", T("LootCards"), T("LootCards_desc"), "LootCardAmount")
    -- 製作需要的電學等級（0–10；配方執行期改 SkillRequired，shared/MinidoracatWatch_Recipe.lua）
    local lx = labeled(p, M.sbLabel("CraftLevel"), w - 230, y, 150)
    sbField(S, p, lx, y, 50, "CraftLevel")
    row("AllowCraft", T("Craft"), T("Craft_desc"))
    row("NeedScrewdriver", T("Tool"), T("Tool_desc"))
    -- 到經濟中心上架（設計稿 adm-shop）：Economy 開商店頁、每個還沒上架的物品一筆草稿，價格由管理員填、按套用才寫 catalog
    local bw = math.max(150, measure(T("ShopBtn")) + 30)
    text(p, T("Shop"), 0, y, "text")
    local dy = para(p, T("Shop_desc"), 0, y + FH + 4, w - bw - GAP)
    local _, why = AU.shopApi()
    S.shopBtn = button(p, w - bw, y, T("ShopBtn"), function() AU.openShop(S) end, "normal", bw, nil)
    S.shopBtn:setEnabled(why == nil)
    if why then dy = para(p, T(why), 0, dy, w - bw - GAP, "errorText") end
    buildLootItems(S, p, math.max(dy, y + CH) + GAP * 2)
end

-- ===== 分類：殭屍掉落 =====
-- 加入批量修改的列（S.picked）畫左緣 accent 條＋勾；點列只選來編輯，勾選用編輯列的開關或空白鍵（AU.togglePick）
local RuleCell = ISUIElement:derive("MinidoracatWatchAdminRuleCell")
function RuleCell:onBind() self.label = M.ruleSentence(self.entry) end
function RuleCell:render()
    local lit = UI.Table.rowBackground(self)
    local S = self.list.S
    local box = FH
    if S and S.picked[self.entry] then
        self:drawRect(0, 0, 3, self.height, 1, COL.accent.r, COL.accent.g, COL.accent.b)
        if UI.Icons and UI.Icons.draw then UI.Icons.draw(self, "check", 6, math.floor((self.height - box) / 2), box, COL.accent) end
    end
    local c = lit and COL.text or COL.textMuted
    self:drawText(self.label or "", 12 + box, (self.height - FH) / 2, c.r, c.g, c.b, 1, FONT)
end

local function buildZombies(S, p)
    local w = p.width
    sbCheck(S, p, 0, 0, "ZombieDrops", T("DropsOn"))
    local y = para(p, T("DropsOn_desc"), 0, CH + 2, w) + 4
    -- 兩列標籤同寬（欄位對齊）：照較長的字寬、最多頁寬 42%，再長才截字（寫死 200 時英文、德文的預裝標籤被截）
    local lw = math.min(math.max(200, measure(T("DropCap")) + 16, measure(T("Preload")) + 16), math.floor(w * 0.42))
    local dx = labeled(p, T("DropCap"), 0, y, lw)
    sbField(S, p, dx, y, 60, "ZombieDropCap")
    -- 單位與說明依實際字寬往右排、說明在頁寬內換行：寫死 dx+68／dx+110 時德文的單位壓到說明、說明超出視窗
    local unit = T("Unit_items")
    text(p, unit, dx + 68, y + (CH - FH) / 2, "textMuted")
    local hx = dx + 68 + measure(unit) + 12
    y = math.max(y + ROW + 2, para(p, T("DropCap_desc"), hx, y + (CH - FH) / 2, w - hx) + 4)
    -- 掉落的地圖手錶預裝模組（2026-12-05）：同上一列的排法，單位是 %
    local px = labeled(p, T("Preload"), 0, y, lw)
    sbField(S, p, px, y, 60, "ZombiePreload")
    text(p, "%", px + 68, y + (CH - FH) / 2, "textMuted")
    local phx = px + 68 + measure("%") + 12
    y = math.max(y + ROW + 2, para(p, T("Preload_desc"), phx, y + (CH - FH) / 2, w - phx, "textMuted") + 4)
    text(p, T("Rules"), 0, y, "text")
    y = y + FH + 6
    -- 批量列：全選｜機率設為／乘以｜數值｜套用｜刪除選取（已選幾條放在下一行）
    S.pickAll = UI.Checkbox.new({ x = 0, y = y, label = T("PickAll"), theme = THEME, onChange = function(_, v)
        S.picked = {}
        if v then for _, r in ipairs(S.draft.drops) do S.picked[r] = true end end
        AU.refreshRules(S)
    end })
    p:addChild(S.pickAll)
    local bx = w - 470
    S.batchOp = UI.Dropdown.new({ x = bx, y = y, width = 120, height = CH, theme = THEME, selected = "set",
        options = { { id = "set", label = T("BatchSet") }, { id = "mul", label = T("BatchMul") } } })
    p:addChild(S.batchOp)
    S.batchValue = UI.TextField.new({ x = bx + 126, y = y, width = 70, height = CH, text = "2", theme = THEME })
    p:addChild(S.batchValue)
    S.batchApply = button(p, bx + 202, y, T("BatchApply"), function() AU.batch(S, false) end, "normal", 150, nil)
    S.batchDel = button(p, bx + 358, y, T("BatchDel"), function() AU.batch(S, true) end, "danger", w - bx - 358, nil)
    y = y + ROW
    -- 已選幾條／沒選時的提示用整頁寬放在批量列下一行：夾在勾選框與右邊控制項之間只剩約 250px，英文、德文的提示都會壓到控制項
    S.pickText = text(p, "", 0, y, "textMuted")
    y = y + FH + 6
    -- 規則清單（UI.Table＝VirtualList）：點列＝在下方編輯這條；焦點在清單上時空白鍵切換這條加不加入批量修改
    local editorH = ROW * 2 + FH + 12
    local listH = math.max(ROW * 3, p.height - y - editorH)
    S.rules = UI.Table.new({ x = 0, y = y, width = w, height = listH, rowHeight = FH + 10, cell = RuleCell, theme = THEME,
        onSelect = function(_, _, index) AU.selectRule(S, index) end,
        onKey = function(_, key, item)
            if key == Keyboard.KEY_SPACE and item then
                AU.togglePick(S, item)
                return true
            end
        end })
    S.rules.S = S
    p:addChild(S.rules)
    S.emptyText = text(p, "", 12, y + 8, "textMuted")
    y = y + listH + 6
    -- 編輯列：殭屍類型｜（自訂服裝）｜每隻有｜機率｜% 機率掉落｜掉落物｜刪除
    local function cur() return S.draft.drops[S.ruleIndex or 0] end
    S.edGroup = UI.Dropdown.new({ x = 0, y = y, width = 180, height = CH, theme = THEME, options = M.groupOptions(),
        maxRows = 10, onChange = function(_, id)
            local r = cur()
            if not r then return end
            r.group = id
            if id == "custom" then r.outfits = r.outfits or M.parseOutfits(S.edOutfits:getText()) else r.outfits = nil end
            AU.refreshRules(S)
            AU.syncEditor(S)
        end })
    p:addChild(S.edGroup)
    local ex = 186
    text(p, T("Every"), ex, y + (CH - FH) / 2, "text")
    ex = ex + measure(T("Every")) + 6
    S.edChance = UI.TextField.new({ x = ex, y = y, width = 64, height = CH, theme = THEME, onChange = function(_, s)
        local r, v = cur(), tonumber(s)
        if not r then return end
        markBad(S, S.edChance, not (v and M.validChance(v)), rangeText(0, 100))
        if not S.bad[S.edChance] then r.chance = v end
        AU.refreshRules(S)
    end })
    p:addChild(S.edChance)
    ex = ex + 70
    text(p, T("ChanceDrop"), ex, y + (CH - FH) / 2, "text")
    ex = ex + measure(T("ChanceDrop")) + 6
    S.edItem = UI.Dropdown.new({ x = ex, y = y, width = w - ex - 90, height = CH, theme = THEME, options = M.itemOptions(),
        maxRows = 12, onChange = function(_, id)
            local r = cur()
            if not r then return end
            r.item = id
            AU.refreshRules(S)
        end })
    p:addChild(S.edItem)
    S.edDel = button(p, w - 84, y, T("RuleDel"), function()
        if S.ruleIndex then
            S.picked[S.draft.drops[S.ruleIndex]] = nil
            table.remove(S.draft.drops, S.ruleIndex)
            S.ruleIndex = nil
            AU.refreshRules(S)
            AU.syncEditor(S)
        end
    end, "danger", 84, nil)
    y = y + ROW
    -- 第二列：加入批量修改｜自訂服裝欄或服裝說明｜新增｜還原預設
    S.edPick = UI.Checkbox.new({ x = 0, y = y, label = T("PickThis"), theme = THEME, onChange = function(_, v)
        local r = cur()
        if not r then return end
        S.picked[r] = v or nil
        AU.refreshRules(S)
    end })
    p:addChild(S.edPick)
    local ox = S.edPick:getWidth() + GAP * 2
    S.edHintW = w - 300 - GAP - ox
    S.edOutfits = UI.TextField.new({ x = ox, y = y, width = math.min(360, S.edHintW), height = CH, theme = THEME,
        placeholder = T("Outfits_ph"),
        onChange = function(_, s)
            local r = cur()
            if not (r and r.group == "custom") then return end
            local list = M.parseOutfits(s)
            markBad(S, S.edOutfits, list == nil, T("Outfits_bad"))
            if list then r.outfits = list end
            AU.refreshRules(S)
        end })
    p:addChild(S.edOutfits)
    S.edHint = text(p, "", ox, y + (CH - FH) / 2, "textMuted")
    button(p, w - 300, y, T("RuleAdd"), function() AU.addRule(S) end, "normal", 140, "plus")
    button(p, w - 154, y, T("RuleReset"), function()
        S.draft.drops = M.copyDrops(W.defaultDrops())
        S.picked, S.ruleIndex = {}, nil
        AU.refreshRules(S)
        AU.syncEditor(S)
    end, "normal", 154, nil)
end

-- 新增一條（所有殭屍、隨機一款地圖錶、1%），選取它在下方編輯
function AU.addRule(S)
    S.draft.drops[#S.draft.drops + 1] = { group = "all", item = "watch:any", chance = 1 }
    AU.refreshRules(S)
    AU.selectRule(S, #S.draft.drops)
    S.rules:scrollToIndex(#S.draft.drops)
end

-- 這條規則加入／移出批量修改
function AU.togglePick(S, r)
    S.picked[r] = not S.picked[r] or nil
    AU.refreshRules(S)
end

-- 規則清單、勾選數、空清單提示、編輯列的「加入批量修改」（清單或勾選變了就呼叫）
function AU.refreshRules(S)
    local drops = S.draft.drops
    local keep = {}
    for _, r in ipairs(drops) do if S.picked[r] then keep[r] = true end end
    S.picked = keep
    local n = 0
    for _ in pairs(keep) do n = n + 1 end
    S.rules:setItems(drops)
    local pick = n == 0 and T("PickNone") or T("PickN", tostring(n))
    S.pickText.text = UI.Text and UI.Text.fit and UI.Text.fit(pick, S.rules.width, FONT) or pick
    S.pickAll:setChecked(n > 0 and n == #drops, true)
    S.batchApply:setEnabled(n > 0)
    S.batchDel:setEnabled(n > 0)
    S.emptyText.text = #drops == 0 and T("RulesEmpty") or ""
    local r = drops[S.ruleIndex or 0]
    S.edPick:setChecked(r ~= nil and keep[r] == true, true)
    changed(S)
end

function AU.selectRule(S, index)
    S.ruleIndex = index
    S.rules:setSelectedIndex(index)
    AU.syncEditor(S)
end

-- 編輯列照目前選的規則（沒有選＝停用）；自訂服裝欄只在「自訂服裝」時出現，其他類型顯示包含哪些服裝
function AU.syncEditor(S)
    local r = S.draft.drops[S.ruleIndex or 0]
    if not r then S.ruleIndex = nil end
    for _, c in ipairs({ S.edGroup, S.edChance, S.edItem, S.edDel, S.edPick }) do c:setEnabled(r ~= nil) end
    S.edPick:setChecked(r ~= nil and S.picked[r] == true, true)
    markBad(S, S.edChance, false, nil)
    markBad(S, S.edOutfits, false, nil)
    if r then
        S.edGroup:setSelected(r.group, true)
        S.edItem:setSelected(r.item, true)
        S.edChance:setText(M.chanceText(r.chance))
    end
    local custom = r ~= nil and r.group == "custom"
    S.edOutfits:setVisible(custom)
    if custom then S.edOutfits:setText(type(r.outfits) == "table" and table.concat(r.outfits, ", ") or "") end
    local outfits = r and W.DROP_GROUPS[r.group]
    if not r then
        S.edHint.text = T("EditHint")
    else
        S.edHint.text = (not custom and outfits and #outfits > 0) and T("GroupOutfits", table.concat(outfits, ", ")) or ""
    end
    if UI.Text and UI.Text.fit then S.edHint.text = UI.Text.fit(S.edHint.text, S.edHintW, FONT) end
end

-- 批量：機率設為／乘以（夾在 0..100），或刪除選取
function AU.batch(S, delete)
    local out = {}
    local v = tonumber(S.batchValue:getText())
    if not delete and not (v and v == v and v >= 0) then
        S.msg = T("BatchBad")
        return changed(S)
    end
    for _, r in ipairs(S.draft.drops) do
        if S.picked[r] then
            if not delete then
                local c = S.batchOp:getSelected() == "mul" and r.chance * v or v
                r.chance = math.floor(math.max(0, math.min(100, c)) * 1000 + 0.5) / 1000
                out[#out + 1] = r
            end
        else
            out[#out + 1] = r
        end
    end
    S.draft.drops = out
    if delete then S.picked, S.ruleIndex = {}, nil end
    AU.refreshRules(S)
    AU.syncEditor(S)
end

-- ===== 頁首／頁尾 =====
local Footer = ISUIElement:derive("MinidoracatWatchAdminFooter")
Footer.render = Pane.render

-- 開關關掉：相依的數字欄沒有作用、停用；打到一半的壞值丟掉（文字回 draft、清紅框、移出 S.bad），停用的欄位不擋套用
local function gate(S, key, on)
    local tf = S.ctrl[key]
    if not on and S.bad[tf] then
        markBad(S, tf, false, nil)
        tf:setText(tostring(S.draft.sb[key]))
    end
    tf:setEnabled(on)
end
local WEIGHT_FIELDS = { "WeightUnits1", "WeightUnits2", "WeightUnits3", "DrainWeight1", "DrainWeight2", "DrainWeight3" }
-- 動態文字（總覽一覽、續航試算、頁尾修改數與訊息）；每次修改後重算
function AU.refresh(S)
    if not S.footer then return end
    -- 先於 liveMsg：丟掉壞值後「不合法」訊息跟著清
    gate(S, "CarHours", S.draft.sb.ChargeCar == true)
    gate(S, "HouseHours", S.draft.sb.ChargeHouse == true)
    for _, k in ipairs(WEIGHT_FIELDS) do gate(S, k, S.draft.sb.WeightEnabled == true) end
    gate(S, "ZombieDropCap", S.draft.sb.ZombieDrops == true)
    gate(S, "ZombiePreload", S.draft.sb.ZombieDrops == true)
    refreshSlots(S)
    -- 各物品的戰利品倍率：上面的開關關著就停用；結果照草稿（數量 × 倍率）重算
    local ap = S.panes.acquire
    for _, r in ipairs(ap and S.lootRows or {}) do
        r.dd:setEnabled(S.draft.sb[r.row.switch] == true)
        local s = M.lootResultText(S.draft, r.row)
        r.res.text = UI.Text.fit and UI.Text.fit(s, ap.width - r.res.x, FONT) or s
    end
    -- 一覽兩欄表：項目｜目前（換行）；和伺服器現況（base）同 id 不同值＝改過還沒套用：accent＋點
    local p = S.summaryPane
    local keep = {}
    for _, t in ipairs(p.texts) do if not t.summary then keep[#keep + 1] = t end end
    p.texts = keep
    local econReady = W.econStatus == "READY"
    local rows, was = M.summary(S.draft, econReady), {}
    for _, r in ipairs(M.summary(S.base, econReady)) do was[r.id] = r.value end
    local lw = 0
    for _, r in ipairs(rows) do lw = math.max(lw, measure(r.label)) end
    lw = math.min(lw + 12, math.floor(p.width * 0.4))
    local vx = lw + 14 -- 點畫在值的左邊 10px
    local y = S.summaryTop
    text(p, T("SumL_item"), 0, y, "textMuted").summary = true
    text(p, T("SumL_now"), vx, y, "textMuted").summary = true
    y = y + FH + 6
    for _, r in ipairs(rows) do
        local edited = was[r.id] ~= r.value
        text(p, UI.Text.fit and UI.Text.fit(r.label, lw, FONT) or r.label, 0, y, "text").summary = true
        for i, l in ipairs(wrap(r.value, p.width - vx)) do
            local t = text(p, l, vx, y, edited and "accent" or "textMuted")
            t.summary, t.dot = true, edited and i == 1
            y = y + FH + 2
        end
        y = y + 2
    end
    local c = S.calcPane
    keep = {}
    for _, t in ipairs(c.texts) do if not t.calc then keep[#keep + 1] = t end end
    c.texts = keep
    local half = math.floor(c.width / 2)
    local rows = { { "Calc_base", {}, false }, { "Calc_three", M.SAMPLE_THREE, false }, { "Calc_full", M.SAMPLE_FULL, false },
        { "Calc_lit", M.SAMPLE_FULL, true } }
    for i, r in ipairs(rows) do
        local x, yy = ((i - 1) % 2) * half, S.calcTop + math.floor((i - 1) / 2) * (FH + 4)
        local s = M.validInt("FullHours", S.draft.sb.FullHours) and M.hoursText(M.runtime(S.draft, r[2], r[3])) or "-"
        text(c, T("Sum_Line", T(r[1]), s), x, yy, "textMuted").calc = true
    end
    fitPane(p) -- 一覽行數會變：捲動範圍跟著
    fitPane(c)
    local _, _, n, tabs = M.diff(S.base, S.draft)
    S.dirty = n
    -- 頁籤：有改過還沒套用的頁名稱後面加標記（AU.build 已照全部加標記的寬度留好右邊狀態字的位置）
    local dirty = S.tabDirty
    for _, id in ipairs(AU.TABS) do dirty[id] = false end
    for i = 1, n do dirty[tabs[i]] = true end
    if S.tabs.setItemLabel then
        for _, id in ipairs(AU.TABS) do
            local name = T("Tab_" .. id)
            S.tabs:setItemLabel(id, dirty[id] and T("TabDirty", name) or name)
        end
    end
    S.dirtyText.text = n == 0 and T("Clean") or T("Dirty", tostring(n))
    S.msg = AU.liveMsg(S)
    -- 頁尾訊息最多兩行（頁尾高 CH+16 放得下兩行字），寬度到變更數（dirtyText）為止：寫死 width-420 時長訊息會壓到
    -- 中間的「Unverändert」，衝突、被拒的原因在英文、德文一行也放不下。第二行取原字串剩下的部分（不補空格，中日文不會多空白）
    local msgW = S.dirtyText.x - S.msgText.x - GAP
    local lines = S.msg and wrap(S.msg, msgW) or {}
    local rest = lines[2] and S.msg:sub(#lines[1] + 1):gsub("^%s+", "") or nil
    S.msgText.text = lines[1] or ""
    S.msgText2.text = rest and (UI.Text and UI.Text.fit and UI.Text.fit(rest, msgW, FONT) or rest) or ""
    S.msgText.y = rest and (FOOT_H - FH * 2 - 2) / 2 or (FOOT_H - FH) / 2
    S.msgText2.y = S.msgText.y + FH + 2
    S.discard:setEnabled(n > 0 and not S.busy) -- 送出中放棄會把草稿退回舊的 base，伺服器回覆後反而多出反向的修改
    S.apply:setEnabled(n > 0 and not S.busy)
end

function AU.syncAll(S)
    for _, f in ipairs(S.binds) do f() end
    S.picked, S.ruleIndex = {}, nil
    AU.refreshRules(S)
    AU.syncEditor(S)
end

-- 伺服器的最新狀態（開窗、衝突後重讀、套用後）：base＝伺服器，draft＝base 的複本
function AU.reload(st)
    local S = AU.state
    if not S then return end
    AU.back(S) -- 檢查窗列的是舊草稿：收掉，回主視窗看新狀態
    S.base = M.readBase(st)
    S.draft = M.copy(S.base)
    S.rev = st.rev
    S.bad = {}
    AU.syncAll(S)
end

function AU.showTab(S, id)
    UI.Dropdown.close(S.win)
    for k, sp in pairs(S.scrolls) do sp:setVisible(k == id) end
    S.tab = id
    S.tabs:setSelected(id, true) -- 程式切換（E2E）也要讓頁籤跟上
end

function AU.close()
    local S = AU.state
    AU.state = nil
    if not S then return end
    UI.Dropdown.close(S.win)
    if S.review then
        S.review.win:setVisible(false) -- setVisible(false) 才會交回手把與鍵盤焦點（框架 Window:setVisible）
        S.review.win:removeFromUIManager()
        S.review = nil
    end
    S.win:setVisible(false)
    S.win:removeFromUIManager()
end

local function watchIcon()
    local item = getScriptManager():FindItem(W.watchType("ValuTech"))
    return item and item:getNormalTexture() or nil
end

function AU.build(pn, player, st)
    local sw, sh = getCore():getScreenWidth(), getCore():getScreenHeight()
    local w, h = math.min(WIN_W, sw - 40), math.min(WIN_H, sh - 40)
    local S = { pn = pn, player = player, binds = {}, bad = {}, picked = {}, panes = {}, ctrl = {}, tabDirty = {} }
    AU.state = S
    local win = UI.Window.new({ x = math.floor((sw - w) / 2), y = math.floor((sh - h) / 2), width = w, height = h,
        title = T("Title"), icon = watchIcon(), theme = THEME, onClose = function() AU.close() end })
    S.win = win
    win:addToUIManager()
    local top = win:contentTop() + 8
    local items = {}
    for i, id in ipairs(AU.TABS) do items[i] = { id = id, label = T("Tab_" .. id) } end
    S.tabs = UI.Tabs.new({ x = PAD, y = top, items = items, selected = "overview", theme = THEME,
        onSelect = function(_, id) AU.showTab(S, id) end })
    win:addChild(S.tabs)
    -- 右邊狀態字的位置照「每頁都加了修改標記」時的頁籤寬（標記出現時頁籤變寬，不壓到狀態字）
    local tabsRight = S.tabs:getRight()
    if S.tabs.setItemLabel then
        for _, id in ipairs(AU.TABS) do S.tabs:setItemLabel(id, T("TabDirty", T("Tab_" .. id))) end
        tabsRight = S.tabs:getRight()
        for _, id in ipairs(AU.TABS) do S.tabs:setItemLabel(id, T("Tab_" .. id)) end
    end
    local econ = W.econStatus == "READY" and T("EconOn") or (W.econAbsent() and T("EconOff") or T("EconPaused"))
    local head = newPane(S, tabsRight + GAP, top, w - tabsRight - GAP - PAD, S.tabs.height)
    -- 七個分頁在德文等語言下剩給狀態的寬度不多：截短，不壓到頁籤
    if UI.Text and UI.Text.fit then econ = UI.Text.fit(econ, head.width, FONT) end
    text(head, econ, head.width - measure(econ), (S.tabs.height - FH) / 2, W.econStatus == "READY" and "accent" or "textMuted")
    win:addChild(head)
    local py = top + S.tabs.height + 12
    local ph = h - py - FOOT_H - 6
    -- 先建頁尾（refresh 要用到），再建分類
    local foot = ISUIElement.new(Footer, 0, h - FOOT_H, w, FOOT_H)
    foot:initialise()
    foot.texts, foot.S = {}, S
    win:addChild(foot)
    S.footer = foot
    S.msgText = text(foot, "", PAD, (FOOT_H - FH) / 2, "accent")
    S.msgText2 = text(foot, "", PAD, 0, "accent")
    S.apply = button(foot, w - PAD - 170, 8, T("Apply"), function() AU.check(S) end, "primary", 170, nil)
    S.discard = button(foot, w - PAD - 170 - GAP - 120, 8, T("Discard"), function()
        S.draft = M.copy(S.base)
        S.msg = nil
        AU.syncAll(S)
    end, "normal", 120, nil)
    S.dirtyText = text(foot, "", S.discard:getX() - 150, (FOOT_H - FH) / 2, "textMuted")
    local builders = { overview = buildOverview, features = buildFeatures, slots = buildSlots, battery = buildBattery,
        cores = buildCores, acquire = buildAcquire, zombies = buildZombies }
    S.base = M.readBase(st)
    S.draft = M.copy(S.base)
    S.rev = st.rev
    -- 每個分類是一個 UI.ScrollPanel（rev 16）裡的 Pane：內容比視窗高就捲動。殭屍掉落的規則表自己會捲（VirtualList），
    -- 高度撐滿可視高度；字大或視窗矮時規則表夾在最小高度，下面的編輯列與按鈕超出可視高度，也靠外層捲動。
    S.scrolls = {}
    for _, id in ipairs(AU.TABS) do
        local sp = UI.ScrollPanel.new({ x = PAD, y = py, width = w - PAD * 2, height = ph, theme = THEME })
        win:addChild(sp)
        local p = newPane(S, 0, 0, sp:contentWidth(), ph)
        sp:addChild(p)
        S.scrolls[id], S.panes[id] = sp, p
        builders[id](S, p)
        fitPane(p)
    end
    AU.showTab(S, "overview")
    AU.syncAll(S)
    return S
end

-- ===== 檢查並套用 =====
-- 先擋不合法欄位與沒修改；再開檢查窗 S.review（主視窗藏起來）：依頁籤分組列出全部修改（捲動）、改價要玩家重新同意的
-- 警告（在捲動區外，不會被捲走）、原因欄。送出的就是檢查窗列出的那份草稿（AU.confirm 比對），送出前不能再改。
local REVIEW_W, REVIEW_H = 620, 560
local function trim(s)
    s = string.gsub(tostring(s or ""), "^%s+", "")
    return (string.gsub(s, "%s+$", ""))
end
function AU.check(S)
    if S.busy then return end
    local reason = S.review and S.review.reason:getText() -- 重列時（草稿在檢查窗開著時變了）保留已填的原因
    AU.back(S)
    local nbad = 0
    for _ in pairs(S.bad) do nbad = nbad + 1 end
    if nbad > 0 or M.problems(S.draft) > 0 then
        S.msg = T("Invalid")
        return changed(S)
    end
    local lines, warn, n, tabs = M.diff(S.base, S.draft)
    if n == 0 then
        S.msg = T("NoChanges")
        return changed(S)
    end
    UI.Dropdown.close(S.win)
    local sw, sh = getCore():getScreenWidth(), getCore():getScreenHeight()
    local w, h = math.min(REVIEW_W, sw - 40), math.min(REVIEW_H, sh - 40)
    local win = UI.Window.new({ x = math.floor((sw - w) / 2), y = math.floor((sh - h) / 2), width = w, height = h,
        title = T("ApplyTitle"), theme = THEME, onClose = function() AU.back(S) end })
    local R = { win = win, shown = table.concat(lines, "\n"), drops = M.copyDrops(S.draft.drops) }
    S.review = R
    local top = win:contentTop() + 8
    local iw = w - PAD * 2
    local head = newPane(S, PAD, top, iw, FH)
    text(head, T("WillChange"), 0, 0, "text")
    local count = T("Dirty", tostring(n))
    text(head, count, iw - measure(count), 0, "textMuted")
    win:addChild(head)
    -- 由下往上：按鈕｜原因｜警告；剩下的高度給修改清單
    local by = h - PAD - CH
    R.confirm = button(win, w - PAD - 150, by, T("Confirm"), function() AU.confirm(S, R.reason:getText()) end, "primary", 150, nil)
    local backW = math.max(130, measure(T("Back")) + 32) -- 德文「Zurück zum Bearbeiten」放不進 130
    R.back = button(win, w - PAD - 150 - GAP - backW, by, T("Back"), function() AU.back(S) end, "normal", backW, nil)
    local fy = by - GAP - CH
    R.reason = UI.TextField.new({ x = PAD, y = fy, width = iw, height = CH, theme = THEME, text = reason or "",
        placeholder = T("Reason_ph"), onChange = function() R.reason:setInvalid(false) end })
    -- 和原本的確認框一樣：原因欄按 Enter＝套用變更、Esc＝返回修改（主視窗藏著，Esc 不能漏給遊戲）
    if R.reason._entry then R.reason._entry.onCommandEntered = function() AU.confirm(S, R.reason:getText()) end end
    win.onEscape = function() AU.back(S) return true end
    win:addChild(R.reason)
    local ly = fy - GAP
    if warn then
        local warnPane = newPane(S, PAD, 0, iw, 0)
        para(warnPane, lines[n + 1], 0, 0, iw, "errorText")
        fitPane(warnPane)
        ly = ly - warnPane:getHeight()
        warnPane:setY(ly)
        win:addChild(warnPane)
        R.warn = warnPane
        ly = ly - GAP
    end
    local sy = top + FH + GAP
    local sp = UI.ScrollPanel.new({ x = PAD, y = sy, width = iw, height = math.max(ROW, ly - sy), theme = THEME })
    win:addChild(sp)
    local body = newPane(S, 0, 0, sp:contentWidth(), 0)
    sp:addChild(body)
    local y = 0
    for _, id in ipairs(AU.TABS) do -- 依頁籤順序分組
        local first = true
        for i = 1, n do
            if tabs[i] == id then
                if first then
                    text(body, T("Tab_" .. id), 0, y, "textMuted")
                    y, first = y + FH + 4, false
                end
                y = para(body, T("Bullet", lines[i]), 8, y, body.width - 8, "text")
            end
        end
        if not first then y = y + 6 end
    end
    fitPane(body)
    R.body = body
    S.win:setVisible(false) -- 先藏主視窗（交回焦點），檢查窗再接手
    win:addToUIManager()
end

-- 收掉檢查窗、回主視窗（返回修改、視窗的 X、重讀伺服器狀態）
function AU.back(S)
    local R = S.review
    if not R then return end
    S.review = nil
    R.win:setVisible(false)
    R.win:removeFromUIManager()
    if AU.state == S then
        S.win:setVisible(true)
        S.win:bringToTop()
    end
end

-- 檢查窗的「套用變更」：原因空白就標在原因欄、不送；草稿和檢查窗列出的不同就重列、不送
function AU.confirm(S, reason)
    local R = S.review
    if not R or S.busy then return end
    reason = trim(reason)
    if reason == "" then
        R.reason:setInvalid(true, T("NeedReason"))
        return
    end
    local lines = M.diff(S.base, S.draft)
    if not M.dropsEqual(R.drops, S.draft.drops) or table.concat(lines, "\n") ~= R.shown then return AU.check(S) end
    AU.back(S)
    AU.send(S, reason, lines)
end

local function resultText(args)
    if args.ok == true then return T("Applied", tostring(args.rev)) end
    if args.code == "conflict" then return T("Conflict") end
    if args.code == "denied" then return T("Denied") end
    if args.code == "write_failed" then return T("WriteFailed") end
    if args.code == "reason" then return T("NeedReason") end
    if args.code == "rate_limit" then return T("RateLimited") end
    if args.code == "unconfirmed" then return T("Unconfirmed") end
    local first = type(args.problems) == "table" and args.problems[1]
    return T("Rejected", type(first) == "string" and first or tostring(args.code))
end

local function expired(job)
    local elapsed = getTimestampMs() - job.started
    return elapsed < 0 or elapsed >= 15000
end

local pollResult
local function finish(args)
    local job, S = sending, AU.state
    sending = nil
    Events.OnTick.Remove(pollResult)
    if localPlayer(job.name) ~= job.player then
        if job.reopen then AU.open(job.reopen) end
        return
    end
    local msg = resultText(args)
    if S and S.request == job.id then
        S.request, S.busy, S.msg = nil, args.code == "unconfirmed", msg
        if args.ok == true then
            S.base, S.rev = job.draft, args.rev
        elseif args.code == "conflict" then
            if isClient() then
                S.reloading = true
                sendClientCommand(S.player, W.MODULE, W.CMD_ADMIN_GET, {})
            else
                AU.reload(W.Admin.state())
            end
        end
        changed(S)
    end
    if args.ok == true and UI.Toast and CAPS.toast then
        UI.Toast.show({ title = T("Title"), message = msg })
    elseif not S and not args.ok then
        notify(job.player, msg)
    end
    if job.reopen then AU.open(job.reopen) end
end

-- adminResult 只能確認清單與版本。MP 必須等伺服器廣播後再從原生選項讀回；逾時不重送。
pollResult = function()
    local job = sending
    if not job then return end
    if localPlayer(job.name) ~= job.player then return finish({ code = "unconfirmed" }) end
    if job.result then
        local synced = true
        for _, c in ipairs(job.sandbox) do
            if M.current(c[1]) ~= c[2] then synced = false; break end
        end
        if synced then return finish(job.result) end
    end
    if not isClient() or expired(job) then finish({ code = "unconfirmed" }) end
end

function AU.send(S, reason, lines)
    if sending or S ~= AU.state then return end
    local args = M.payload(S.base, S.draft, S.rev, reason, lines)
    sequence = sequence + 1
    args.request, S.request = sequence, sequence
    sending = { id = sequence, name = S.player:getUsername(), player = S.player, expected = S.rev,
        draft = M.copy(S.draft), sandbox = M.sandboxChanges(S.base, S.draft), started = getTimestampMs() }
    S.busy, S.msg = true, T("Sending")
    changed(S)
    if isClient() then
        Events.OnTick.Add(pollResult)
        sendClientCommand(S.player, W.MODULE, W.CMD_ADMIN_SET, args)
    else
        local res = W.Admin.apply(S.player, args)
        res.to, res.request = sending.name, sequence
        AU.onResult(res)
    end
end

function AU.onResult(args)
    local job = sending
    if type(args.to) ~= "string" then return end
    if args.request == nil and args.code == "denied" then
        AU.pending[args.to] = nil
        return notify(localPlayer(args.to), T("Denied"))
    end
    if not job or job.result or args.request ~= job.id or args.to ~= job.name or localPlayer(args.to) ~= job.player then return end
    if args.ok ~= true then return finish(args) end
    if expired(job) then return finish({ code = "unconfirmed" }) end
    if args.rev ~= job.expected + 1 then return finish({ code = "unconfirmed" }) end
    job.result, job.started = args, getTimestampMs()
    M.applySandbox(job.sandbox)
    pollResult()
end
