-- MinidoracatWatch_AdminUI.lua（client）：管理員設定視窗（Phase 4）與齒輪設定的「地圖錶管理」分類，以及伺服器清單的同步。
-- 版面照設計稿 admin.mjs：總覽、功能、槽位與價格、電池、核心、取得方式、殭屍掉落七個分類＋快速方案＋「檢查並套用」。
-- 控制項一律用 UI 框架（規劃書 §0）：UI.Window／Tabs／Checkbox／Dropdown／TextField／Button／Dialog／Table／Toast；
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
        AU.state.win:setVisible(true)
        AU.state.win:bringToTop()
        return
    end
    if isClient() then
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
    if AU.state and AU.state.player == player and AU.state.reloading then
        AU.state.reloading = false
        return AU.reload(args)
    end
    local pn = AU.pending[args.to]
    if pn == nil then return end
    AU.pending[args.to] = nil
    if AU.uiReady and not (AU.state and AU.state.win) then AU.build(pn, player, args) end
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

-- 不透明底的預設 theme（框架預設 surface 半透明，後面的視窗會透出來疊在設定標籤上）；確認框也用這個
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
local Pane = ISUIElement:derive("MinidoracatWatchAdminPane")
function Pane:render()
    for i = 1, #self.texts do
        local t = self.texts[i]
        local c = COL[t.token] or COL.text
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
        markBad(S, tf, false)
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
        end, id == "standard" and "primary" or "normal", cw)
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
-- 兩張表、列相同（內建六級 M.TIERS＋其他 MOD 的預設＋每個第三方槽位）：上表是開啟方式與價格，下表「續租與提醒」是每個槽位
-- 自己的幣別、每期天數、重試、提醒、自動續租。
local function buildSlots(S, p)
    local w = p.width
    local y = para(p, T("Slots_desc"), 0, 0, w) + 2
    S.noEconY = y
    if W.econStatus ~= "READY" then y = para(p, T("NoEcon_hint"), 0, y, w, "errorText") + 2 end
    -- 欄：槽位｜開啟方式｜買斷｜買斷價格｜租用｜每期租金｜也接受解鎖卡｜（第三方：用預設）
    local cx = { 0, 170, 350, 396, 502, 548, 656, 730 }
    local heads = { "Col_slot", "Col_mode", "Col_buy", "Col_buyPrice", "Col_rent", "Col_rentPrice", "Col_card" }
    for i, k in ipairs(heads) do text(p, T(k), cx[i], y, "textMuted") end
    y = y + FH + 6
    local modeOpts = {}
    for i, m in ipairs(M.MODES) do modeOpts[i] = { id = i, label = T("ModeOpt_" .. m) } end
    local price, priceMsg = intParser(1, 1000000000), rangeText(1, 1000000000)
    local function sbRow(name, key)
        text(p, name, cx[1], y + (CH - FH) / 2, "text")
        dropdown(S, p, cx[2], y, 170, modeOpts, function() return S.draft.sb[key] end, function(v) S.draft.sb[key] = v end)
        sbCheck(S, p, cx[3], y, key .. "Buy", "", 40)
        sbField(S, p, cx[4], y, 96, key .. "BuyPrice")
        sbCheck(S, p, cx[5], y, key .. "Rent", "", 40)
        sbField(S, p, cx[6], y, 96, key .. "RentPrice")
        sbCheck(S, p, cx[7], y, key .. "Card", "", 40)
        y = y + ROW
    end
    for _, t in ipairs(M.TIERS) do sbRow(getText("IGUI_MinidoracatWatch_Slot_" .. t.id), t.key) end
    sbRow(T("AddonDefault"), "SlotAddon")
    -- 第三方槽位逐槽設定（兩張表共用）：改任何一欄就建立這個槽位的設定（存設定檔）；「用預設」刪掉它
    local addon = M.addonSlots()
    local function entry(id)
        if not S.draft.addon[id] then S.draft.addon[id] = M.copyEntry(M.slotEntry(S.draft, id)) end
        return S.draft.addon[id]
    end
    local function cur(id, f) return M.slotEntry(S.draft, id)[f] end
    for _, slot in ipairs(addon) do
        local id = slot.id
        text(p, M.slotName(slot), cx[1], y + (CH - FH) / 2, "text")
        dropdown(S, p, cx[2], y, 170, modeOpts, function() return W.MODE_VALUE[cur(id, "mode")] end,
            function(v) entry(id).mode = M.MODES[v] end)
        check(S, p, cx[3], y, "", function() return cur(id, "buy") end, function(v) entry(id).buy = v end, 40)
        field(S, p, cx[4], y, 96, function() return cur(id, "buyPrice") end, function(v) entry(id).buyPrice = v end, price,
            priceMsg)
        check(S, p, cx[5], y, "", function() return cur(id, "rent") end, function(v) entry(id).rent = v end, 40)
        field(S, p, cx[6], y, 96, function() return cur(id, "rentPrice") end, function(v) entry(id).rentPrice = v end, price,
            priceMsg)
        check(S, p, cx[7], y, "", function() return cur(id, "card") end, function(v) entry(id).card = v end, 40)
        button(p, cx[8], y, T("UseDefault"), function()
            S.draft.addon[id] = nil
            AU.syncAll(S)
            changed(S)
        end, "ghost", w - cx[8])
        y = y + ROW
    end
    -- 續租與提醒。欄：槽位｜幣別｜每期天數｜到期後重試（小時）｜到期前提醒（小時）｜允許自動續租；
    -- 欄名在自己的欄寬內換行（德文等長字串），列從最低的欄名下面開始
    y = y + 4
    text(p, T("Renewal"), 0, y, "text")
    y = para(p, T("Renewal_desc"), 0, y + FH + 4, w) + 4
    local rx = { 0, 170, 340, 450, 590, 730 }
    local top = y
    for i, k in ipairs({ "Col_slot", "Col_currency", "Col_rentDays", "Col_retryHours", "Col_reminderHours", "Col_autoRenew" }) do
        y = math.max(y, para(p, T(k), rx[i], top, (rx[i + 1] or w) - rx[i] - GAP, "textMuted"))
    end
    y = y + 4
    local function renewRow(name, key)
        text(p, name, rx[1], y + (CH - FH) / 2, "text")
        sbDropdown(S, p, rx[2], y, 150, key .. "Currency")
        sbField(S, p, rx[3], y, 80, key .. "RentDays")
        sbField(S, p, rx[4], y, 80, key .. "RetryHours")
        sbField(S, p, rx[5], y, 80, key .. "ReminderHours")
        sbCheck(S, p, rx[6], y, key .. "AutoRenew", "", 40)
        y = y + ROW
    end
    for _, t in ipairs(M.TIERS) do renewRow(getText("IGUI_MinidoracatWatch_Slot_" .. t.id), t.key) end
    renewRow(T("AddonDefault"), "SlotAddon")
    local curOpts = enumOptions("SlotAddonCurrency")
    for _, slot in ipairs(addon) do
        local id = slot.id
        text(p, M.slotName(slot), rx[1], y + (CH - FH) / 2, "text")
        dropdown(S, p, rx[2], y, 150, curOpts, function() return W.CURRENCY_VALUE[cur(id, "currency")] end,
            function(v) entry(id).currency = W.CURRENCIES[v] end)
        for i, f in ipairs({ { "rentDays", "SlotAddonRentDays" }, { "retryHours", "SlotAddonRetryHours" },
            { "reminderHours", "SlotAddonReminderHours" } }) do
            local spec = M.FIELD[f[2]]
            field(S, p, rx[2 + i], y, 80, function() return cur(id, f[1]) end, function(v) entry(id)[f[1]] = v end,
                intParser(spec.min, spec.max), rangeText(spec.min, spec.max))
        end
        check(S, p, rx[6], y, "", function() return cur(id, "autoRenew") end, function(v) entry(id).autoRenew = v end, 40)
        y = y + ROW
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
    S.shopBtn = button(p, w - bw, y, T("ShopBtn"), function() AU.openShop(S) end, "normal", bw)
    S.shopBtn:setEnabled(why == nil)
    if why then dy = para(p, T(why), 0, dy, w - bw - GAP, "errorText") end
    buildLootItems(S, p, math.max(dy, y + CH) + GAP * 2)
end

-- ===== 分類：殭屍掉落 =====
local RuleCell = ISUIElement:derive("MinidoracatWatchAdminRuleCell")
function RuleCell:onBind() self.label = M.ruleSentence(self.entry) end
function RuleCell:render()
    local lit = UI.Table.rowBackground(self)
    local S = self.list.S
    local box = FH
    local by = math.floor((self.height - box) / 2)
    local picked = S and S.picked[self.entry]
    if picked then self:drawRect(6, by, box, box, 1, COL.accent.r, COL.accent.g, COL.accent.b) end
    self:drawRectBorder(6, by, box, box, 1, COL.textMuted.r, COL.textMuted.g, COL.textMuted.b)
    if picked and UI.Icons and UI.Icons.draw then UI.Icons.draw(self, "check", 6, by, box, COL.onAccent or COL.text) end
    local c = lit and COL.text or COL.textMuted
    self:drawText(self.label or "", 12 + box, (self.height - FH) / 2, c.r, c.g, c.b, 1, FONT)
end
AU.PICK_W = FH + 14 -- 列首勾選框的點擊範圍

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
    S.batchApply = button(p, bx + 202, y, T("BatchApply"), function() AU.batch(S, false) end, "normal", 150)
    S.batchDel = button(p, bx + 358, y, T("BatchDel"), function() AU.batch(S, true) end, "danger", w - bx - 358)
    y = y + ROW
    -- 已選幾條／沒選時的提示用整頁寬放在批量列下一行：夾在勾選框與右邊控制項之間只剩約 250px，英文、德文的提示都會壓到控制項
    S.pickText = text(p, "", 0, y, "textMuted")
    y = y + FH + 6
    -- 規則清單（UI.Table＝VirtualList）：點列首方框＝勾選，點其他地方＝在下方編輯這條
    local editorH = ROW * 2 + FH + 12
    local listH = math.max(ROW * 3, p.height - y - editorH)
    S.rules = UI.Table.new({ x = 0, y = y, width = w, height = listH, rowHeight = FH + 10, cell = RuleCell, theme = THEME,
        onSelect = function(list, item, index)
            if list:getMouseX() < AU.PICK_W then
                S.picked[item] = not S.picked[item] or nil
                AU.refreshRules(S)
            else
                AU.selectRule(S, index)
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
    end, "danger", 84)
    y = y + ROW
    S.edOutfits = UI.TextField.new({ x = 0, y = y, width = 360, height = CH, theme = THEME, placeholder = T("Outfits_ph"),
        onChange = function(_, s)
            local r = cur()
            if not (r and r.group == "custom") then return end
            local list = M.parseOutfits(s)
            markBad(S, S.edOutfits, list == nil, T("Outfits_bad"))
            if list then r.outfits = list end
            AU.refreshRules(S)
        end })
    p:addChild(S.edOutfits)
    S.edHint = text(p, "", 0, y + (CH - FH) / 2, "textMuted")
    button(p, w - 300, y, T("RuleAdd"), function() AU.addRule(S) end, "normal", 140, "plus")
    button(p, w - 154, y, T("RuleReset"), function()
        S.draft.drops = M.copyDrops(W.defaultDrops())
        S.picked, S.ruleIndex = {}, nil
        AU.refreshRules(S)
        AU.syncEditor(S)
    end, "normal", 154)
end

-- 新增一條（所有殭屍、隨機一款地圖錶、1%），選取它在下方編輯
function AU.addRule(S)
    S.draft.drops[#S.draft.drops + 1] = { group = "all", item = "watch:any", chance = 1 }
    AU.refreshRules(S)
    AU.selectRule(S, #S.draft.drops)
    S.rules:scrollToIndex(#S.draft.drops)
end

-- 規則清單、勾選數、空清單提示（清單變了就呼叫）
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
    for _, c in ipairs({ S.edGroup, S.edChance, S.edItem, S.edDel }) do c:setEnabled(r ~= nil) end
    markBad(S, S.edChance, false)
    markBad(S, S.edOutfits, false)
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
    if UI.Text and UI.Text.fit then S.edHint.text = UI.Text.fit(S.edHint.text, S.rules.width - 320, FONT) end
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
        markBad(S, tf, false)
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
    -- 各物品的戰利品倍率：上面的開關關著就停用；結果照草稿（數量 × 倍率）重算
    local ap = S.panes.acquire
    for _, r in ipairs(ap and S.lootRows or {}) do
        r.dd:setEnabled(S.draft.sb[r.row.switch] == true)
        local s = M.lootResultText(S.draft, r.row)
        r.res.text = UI.Text.fit and UI.Text.fit(s, ap.width - r.res.x, FONT) or s
    end
    local p = S.summaryPane
    local keep = {}
    for _, t in ipairs(p.texts) do if not t.summary then keep[#keep + 1] = t end end
    p.texts = keep
    local y = S.summaryTop
    for _, line in ipairs(M.summary(S.draft, W.econStatus == "READY")) do
        for _, l in ipairs(wrap(T("Bullet", line), p.width)) do
            text(p, l, 0, y, "textMuted").summary = true
            y = y + FH + 2
        end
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
    local _, _, n = M.diff(S.base, S.draft)
    S.dirty = n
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
    S.discard:setEnabled(n > 0)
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
    if UI.Dialog and S.dialog then UI.Dialog.close(S.dialog, false) end
    S.win:removeFromUIManager()
end

local function watchIcon()
    local item = getScriptManager():FindItem(W.watchType("ValuTech"))
    return item and item:getNormalTexture() or nil
end

function AU.build(pn, player, st)
    local sw, sh = getCore():getScreenWidth(), getCore():getScreenHeight()
    local w, h = math.min(WIN_W, sw - 40), math.min(WIN_H, sh - 40)
    local S = { pn = pn, player = player, binds = {}, bad = {}, picked = {}, panes = {}, ctrl = {} }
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
    local econ = W.econStatus == "READY" and T("EconOn") or T("EconOff")
    local head = newPane(S, S.tabs:getRight() + GAP, top, w - S.tabs:getRight() - GAP - PAD, S.tabs.height)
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
    S.apply = button(foot, w - PAD - 170, 8, T("Apply"), function() AU.check(S) end, "primary", 170)
    S.discard = button(foot, w - PAD - 170 - GAP - 120, 8, T("Discard"), function()
        S.draft = M.copy(S.base)
        S.msg = nil
        AU.syncAll(S)
    end, "normal", 120)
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
-- 先擋不合法欄位與沒修改；再列出「這次會改變」（原本 → 改成，含改價要玩家重新同意的警告），要求填原因。
AU.MAX_LINES = 14
function AU.check(S, err)
    local nbad = 0
    for _ in pairs(S.bad) do nbad = nbad + 1 end
    if nbad > 0 or M.problems(S.draft) > 0 then
        S.msg = T("Invalid")
        return changed(S)
    end
    local lines, warn, n = M.diff(S.base, S.draft)
    if n == 0 then
        S.msg = T("NoChanges")
        return changed(S)
    end
    local shown = {}
    if err then shown[#shown + 1] = err end
    shown[#shown + 1] = T("WillChange")
    for i = 1, math.min(n, AU.MAX_LINES) do shown[#shown + 1] = T("Bullet", lines[i]) end
    if n > AU.MAX_LINES then shown[#shown + 1] = T("More", tostring(n - AU.MAX_LINES)) end
    if warn then shown[#shown + 1] = lines[n + 1] end -- 要玩家重新同意的提醒不能被「還有 N 項」截掉
    S.dialog = UI.Dialog.show({ title = T("ApplyTitle"), text = table.concat(shown, "\n"), width = 560, theme = THEME,
        confirmText = T("Confirm"), cancelText = T("Back"), input = { placeholder = T("Reason_ph") },
        onResult = function(ok, reason)
            S.dialog = nil
            if not ok then return end
            reason = string.gsub(tostring(reason or ""), "^%s+", "")
            reason = string.gsub(reason, "%s+$", "")
            if reason == "" then return AU.check(S, T("NeedReason")) end
            AU.send(S, reason, lines)
        end })
end

function AU.send(S, reason, lines)
    local args = M.payload(S.base, S.draft, S.rev, reason, lines)
    S.sent = { draft = M.copy(S.draft), sandbox = M.sandboxChanges(S.base, S.draft) }
    S.busy, S.msg = true, T("Sending")
    changed(S)
    if isClient() then
        sendClientCommand(S.player, W.MODULE, W.CMD_ADMIN_SET, args)
    else
        local res = W.Admin.apply(S.player, args)
        res.to = S.player:getUsername()
        AU.onResult(res)
    end
end

-- 伺服器回覆：成功＝送沙盒（MP sendToServer／單機 set＋toLua），以送出的那份當新的 base；衝突＝重讀；其他＝顯示原因
function AU.onResult(args)
    local S = AU.state
    if not S or type(args.to) ~= "string" or localPlayer(args.to) ~= S.player then
        -- 沒開視窗（例如開窗請求被拒）：提示本人
        local p = type(args.to) == "string" and localPlayer(args.to)
        if p and args.code == "denied" then notify(p, T("Denied")) end
        return
    end
    S.busy = false
    if args.ok == true then
        M.applySandbox(S.sent and S.sent.sandbox or {})
        S.base = S.sent and S.sent.draft or M.copy(S.draft)
        S.rev = args.rev
        S.msg = T("Applied", tostring(args.rev))
        if UI.Toast and CAPS.toast then UI.Toast.show({ title = T("Title"), message = S.msg }) end
    elseif args.code == "conflict" then
        S.msg = T("Conflict")
        if isClient() then
            S.reloading = true
            sendClientCommand(S.player, W.MODULE, W.CMD_ADMIN_GET, {})
        else
            AU.reload(W.Admin.state())
        end
    elseif args.code == "denied" then
        S.msg = T("Denied")
    elseif args.code == "write_failed" then
        S.msg = T("WriteFailed")
    elseif args.code == "reason" then
        S.msg = T("NeedReason")
    else
        local first = type(args.problems) == "table" and args.problems[1]
        S.msg = T("Rejected", type(first) == "string" and first or tostring(args.code))
    end
    S.sent = nil
    changed(S)
end
