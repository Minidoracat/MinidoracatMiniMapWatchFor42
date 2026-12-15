-- MinidoracatWatch_Client.lua：功能閘門、家族工具列按鈕、請求（換電池／裝卸模組／解鎖卡）、右鍵選單。
-- 客戶端只讀錶的 modData、送請求；扣電、裝卸與解鎖的權威在伺服器（單機在本機）。面板在 MinidoracatWatch_Panel.lua。
require "MinidoracatWatch"
require "MinidoracatWatch_Action"
require "MinidoracatWatch_DropData"
require "MinidoracatWatch_Sound"
local W = MinidoracatWatchCore
local C = {}
MinidoracatWatchClient = C -- 內部表（測試與 E2E 用），不是公開 API

-- 更新概要（框架 rev 24，WhatsNew）：玩家更新後第一次進遊戲，右上角跳一則本版重點。發布列車的 ready 用 regex
-- 讀這段：四欄寫字面字串、一欄一行；發版寫了新概要才把 since 改成本版（家族 conventions.md「遊戲內更新概要」）。
pcall(require, "MinidoracatUI/WhatsNew")
do
    local ui = MinidoracatUI and MinidoracatUI.v1
    if ui and ui.API_MAJOR == 1 and type(ui.API_REVISION) == "number" and ui.API_REVISION >= 24
            and ui.CAPABILITIES and ui.CAPABILITIES.whatsNew and ui.WhatsNew then
        ui.WhatsNew.register({
            modId = "MinidoracatMiniMapWatchFor42",
            since = "0.12.0",
            name = "IGUI_MinidoracatWatch_DockLabel",
            text = "IGUI_MinidoracatWatch_WhatsNew",
        })
    end
end

-- ===== 戴著的錶 =====
-- gateFn 與 Dock 回呼可能每幀被叫：一律讀 shared 狀態快取 W.status（期限 1 秒，不翻背包、不配置 table）。
-- 穿脫衣物會觸發 OnClothingUpdated（本機 setWornItem＝IsoGameCharacter.java:3573、伺服器同步＝
-- SyncClothingPacket.java:222-226）：讓快取立刻失效。電量每次直接讀錶的 modData，伺服器同步過來的 modData
-- 是寫進同一件物品（SyncItemModDataPacket）。
function C.watchOf(pn)
    local p = getSpecificPlayer(pn)
    return p and W.status(p).watch or nil
end

Events.OnClothingUpdated.Add(function() W.invalidate() end)

-- ===== 功能閘門 =====
-- 伺服器的小地圖設定把這項功能整個關了（主 MOD featureApiVersion 2 的 featureServerOff；目前只有 zombie、scan 會回 true）：
-- 偵測、掃描模組裝了也沒有作用，面板改寫「伺服器未開放」。主 MOD 較舊、沒有這個函式或拋錯＝當作沒關（拋錯只 log 一次）。
local serverOffErrLogged = false
function C.serverOff(feature)
    local api = MinidoracatMiniMapAPI
    if type(api) ~= "table" or type(api.featureApiVersion) ~= "number" or api.featureApiVersion < 2
            or type(api.featureServerOff) ~= "function" then
        return false
    end
    local ok, off = pcall(api.featureServerOff, feature)
    if not ok then
        if not serverOffErrLogged then
            serverOffErrLogged = true
            W.log("MinidoracatMiniMapAPI.featureServerOff failed: " .. tostring(off))
        end
        return false
    end
    return off == true
end

-- 自駕 GPS「任一即可」：AutoDrive 的 hasNavDevice（隨身充電 GPS 或所在車輛有電的 GPS）也放行 nav；
-- 規則是「關閉」時一律擋。守衛：表存在、版本 >= 1、函式存在，pcall（拋錯當沒有、只 log 一次）。
local navErrLogged = false
local function navApi()
    local api = MinidoracatAutoDriveAPI
    if type(api) ~= "table" or type(api.navDeviceApiVersion) ~= "number" or api.navDeviceApiVersion < 1
            or type(api.hasNavDevice) ~= "function" then
        return nil
    end
    return api
end
function C.navDevice(pn)
    local api = navApi()
    if not api then return false end
    local ok, has = pcall(api.hasNavDevice, pn)
    if not ok then
        if not navErrLogged then
            navErrLogged = true
            W.log("MinidoracatAutoDriveAPI.hasNavDevice failed: " .. tostring(has))
        end
        return false
    end
    return has == true
end

-- ===== 小地圖規則與「看錶時才顯示」=====
-- 生效的規則：伺服器的沙盒規則，加上玩家自己的「只在看錶時顯示小地圖」（MinidoracatWatch_Sound.lua 的 LookOnly）。
-- 玩家勾了＝自己照規則 4 玩，所以伺服器是「不需要錶」時也要戴著有電的錶（使用者 2026-11-24 裁定兩邊都能開；
-- 規則是關閉或已經是 4 時，選項沒有作用）。
function C.minimapRule()
    local rule = W.minimapRule()
    if (rule == W.RULE_FREE or rule == W.RULE_WATCH) and MinidoracatWatchSound.lookOnly then return W.RULE_LOOK end
    return rule
end

-- 正在看錶：記動作實例（MinidoracatWatch_Look.lua 的 start 寫入），每次向引擎的動作清單核對。不用布林旗標：
-- 引擎有不通知 Lua 就丟掉動作的路徑（StartAction 直接清空清單，IsoGameCharacter.java:5456-5462），旗標卡在 true
-- 就等於繞過規則。死亡、重生（換了角色物件）、被別的動作取代都自動變 false。熱路徑，不配置 table。
-- skip＝按了停止，或同一個動作被原版接回來時已經不能看（空動作）：它還在引擎清單裡，但不算在看。
C.lookAction = {} -- [pn] = 看錶動作的 Lua 表
function C.lookActive(pn)
    local a = C.lookAction[pn]
    if not a then return false end
    local p = getSpecificPlayer(pn)
    if p and not a.skip and a.character == p and a.action and p:getCharacterActions():contains(a.action) then return true end
    C.lookAction[pn] = nil
    return false
end

-- 小地圖這一項的判定：回 allowed, reasonKey, 生效的規則。looking＝當作正在看錶
function C.minimapAllowed(pn, looking)
    local enabled, rule = W.enabled(), C.minimapRule()
    local player = getSpecificPlayer(pn)
    local watch = enabled and (rule == W.RULE_WATCH or rule == W.RULE_LOOK) and player and W.status(player).watch or nil
    local ok, reason
    if watch then
        ok, reason = W.minimapDecision(enabled, rule, true, W.power(watch), W.deadKeepsMinimap(player), looking)
    else
        ok, reason = W.minimapDecision(enabled, rule, false, nil)
    end
    return ok, reason, rule
end

-- 看錶模式的狀態（看錶動作、快捷鍵、面板按鈕、右鍵選單共用）：nil＝不是這個模式；true＝看了就有畫面；
-- false, reasonKey＝看了也沒有（沒戴錶、沒電）。閘門沒註冊成功（主 MOD 太舊，C.registerGate）也是 nil：
-- 小地圖其實一直開著，不能再教玩家「看錶才有」
function C.lookState(pn)
    if not C.gateActive or not W.enabled() or C.minimapRule() ~= W.RULE_LOOK then return nil end
    local ok, reason = C.minimapAllowed(pn, true)
    return ok, reason
end

-- 沒電（或沒電池）時小地圖實際會怎樣（面板橫幅與沒電 Toast 共用）：照生效的規則（含玩家的 LookOnly）與保留小地圖。
-- free＝不需要錶或閘門沒註冊（主 MOD 太舊），小地圖不受影響；off＝規則關閉，本來就沒有；signal＝規則 2 視窗留著畫
-- 「無訊號」；keep＝規則 2 但保留；look／lookKeep＝規則 4 看錶也沒有／看錶時照常（W.minimapDecision、C.gate）
function C.deadMapKey(player)
    local rule = C.minimapRule()
    if not C.gateActive or not W.enabled() or rule == W.RULE_FREE then return "free" end
    if rule == W.RULE_OFF then return "off" end
    local keep = W.deadKeepsMinimap(player)
    if rule == W.RULE_LOOK then return keep and "lookKeep" or "look" end
    return keep and "keep" or "signal"
end
function C.deadMapText(player) return getText("IGUI_MinidoracatWatch_DeadMap_" .. C.deadMapKey(player)) end

function C.gate(pn, feature, surface)
    if feature == "arrow" then feature = "nav" end -- 畫面外的目標箭頭跟著導航（沒有自己的模組，2026-10-09 使用者裁定）
    local player = getSpecificPlayer(pn)
    if feature == "minimap" then
        local ok, reason, rule = C.minimapAllowed(pn, C.lookActive(pn))
        if ok or rule ~= W.RULE_LOOK then return ok, reason end
        -- 看錶模式被擋（沒在看、沒錶、沒電）：第 4 個回傳值請主 MOD 連視窗一起收起來。主 MOD 還不認得這個值時
        -- 只取前三個（MinidoracatMiniMap_FeatureGate.lua:92），照舊保留視窗畫「無訊號」。
        return false, reason, nil, "hide"
    end
    local ok, reason, dist = W.featureDecision(player, feature, surface)
    if not ok and feature == "nav" and reason ~= W.REASON_FEATURE_OFF then
        if C.navDevice(pn) then return true end
        -- 裝了 AutoDrive（有 GPS 導航儀可用）：缺定位模組時說明兩者任一即可
        if reason == "IGUI_MinidoracatWatch_Reason_Need_gps" and navApi() then
            reason = "IGUI_MinidoracatWatch_Reason_Need_gpsOrDevice"
        end
    end
    return ok, reason, dist
end

-- 守衛先於註冊：主 MOD 太舊（沒有 featureApiVersion 1）就不設閘＝小地圖照舊開放，log 一次並提示管理員，
-- 不讓伺服器以為鎖了其實沒鎖。註冊放 OnGameStart：所有 MOD 的 client 檔都已載入。
-- MP 另查主 MOD 的伺服器分享過濾 API（伺服器會自己 log；主 MOD 的 server 檔在客戶端也會載入，GameLoadingState.java:148
-- 早於 OnGameStart＝IngameState.java:766，兩端是同一版主 MOD）：太舊＝通訊距離沒生效，也提示管理員。
C.gateActive = false
local notices = {}
local function adminNotice()
    Events.OnTick.Remove(adminNotice)
    local player = getSpecificPlayer(0)
    -- isAdmin() 只在 MP 客戶端為真（LuaManager.java:9032-9038）；單機玩家就是自己的管理員
    if W.enabled() and player and HaloTextHelper and (not isClient() or isAdmin()) then
        for _, key in ipairs(notices) do HaloTextHelper.addBadText(player, getText(key)) end
    end
    notices = {}
end

function C.registerGate()
    local API = MinidoracatMiniMapAPI
    if type(API) == "table" and type(API.featureApiVersion) == "number" and API.featureApiVersion >= 1
            and type(API.registerFeatureGate) == "function" then
        local ok, res = pcall(API.registerFeatureGate, W.MOD_ID, C.gate)
        C.gateActive = ok and res == true
    end
    if not C.gateActive then
        W.log("MinidoracatMiniMapAPI.featureApiVersion >= 1 not found: the minimap stays open without a watch")
        notices[#notices + 1] = "IGUI_MinidoracatWatch_ApiMissing"
    end
    if isClient() and not W.shareApi() and W.featureRule("share") ~= W.RULE_FREE then
        notices[#notices + 1] = "IGUI_MinidoracatWatch_ShareApiMissing"
    end
    if #notices > 0 then Events.OnTick.Add(adminNotice) end -- halo 要等玩家在場：第一個 tick 再提示
end
Events.OnGameStart.Add(C.registerGate)

-- 單人設定（server/MinidoracatWatch_Admin.lua 的 A.applySolo，2026-10-22）：這次載入真的改了值，進遊戲後跳一次 Toast
-- （停 10 秒），只列真的改了的那幾類。只有單機會改（同一個 Lua 狀態），所以直接讀 W.soloApplied（改了的沙盒鍵）
C.SOLO_PARTS = { { "MinimapRule", "Minimap" }, { "Slot", "Slots" }, { "LootCards", "Cards" } }
function C.soloText(keys)
    local parts = {}
    for _, p in ipairs(C.SOLO_PARTS) do
        for _, k in ipairs(keys) do
            if k:sub(1, #p[1]) == p[1] then
                parts[#parts + 1] = getText("IGUI_MinidoracatWatch_Solo_" .. p[2])
                break
            end
        end
    end
    return getText("IGUI_MinidoracatWatch_Solo_Body", table.concat(parts, getText("IGUI_MinidoracatWatch_ListSep")))
end
local function soloNotice()
    local player = getSpecificPlayer(0)
    if not player then return end -- 玩家還沒在場：下一個 tick 再試
    Events.OnTick.Remove(soloNotice)
    local keys = W.soloApplied
    W.soloApplied = nil
    if keys then C.toast(player, C.soloText(keys), getText("IGUI_MinidoracatWatch_Solo_Title"), 10000) end
end
function C.soloStart()
    if W.soloApplied then Events.OnTick.Add(soloNotice) end
end
Events.OnGameStart.Add(C.soloStart)

-- ===== 文字 =====
-- 這支錶目前的滿電續航（小時）：滿電小時數 ÷ 耗電倍率（模組、節能核心）
function C.fullRuntime(player, watch)
    if not player or not watch then return W.fullHours() end
    return W.fullHours() / W.drainFactor(player, watch)
end

function C.timeText(charge, hours)
    local d, h = W.timeLeft(charge, hours)
    if d == 0 and h == 0 then return getText("IGUI_MinidoracatWatch_TimeUnderHour") end
    if d == 0 then return getText("IGUI_MinidoracatWatch_TimeHours", tostring(h)) end
    if h == 0 then return getText("IGUI_MinidoracatWatch_TimeDays", tostring(d)) end
    return getText("IGUI_MinidoracatWatch_TimeDaysHours", tostring(d), tostring(h))
end

function C.percent(charge) return math.ceil(charge * 100) end

function C.statusText(watch, player)
    if not watch then return getText("IGUI_MinidoracatWatch_Status_NoWatch") end
    if not W.needBattery() then return getText("IGUI_MinidoracatWatch_Status_NoBatteryNeeded") end
    local c = W.charge(watch)
    if c == nil then return getText("IGUI_MinidoracatWatch_Status_NoBattery") end
    if c <= 0 then return getText("IGUI_MinidoracatWatch_Status_Dead") end
    local hours = C.fullRuntime(player, watch)
    local d, h = W.timeLeft(c, hours)
    if d == 0 and h == 0 then return getText("IGUI_MinidoracatWatch_Status_ChargeUnderHour", tostring(C.percent(c))) end
    return getText("IGUI_MinidoracatWatch_Status_Charge", tostring(C.percent(c)), C.timeText(c, hours))
end

-- ===== 家族 UI 框架 =====
-- 面板、Dock、通知都用框架元件（規劃書 §0）：API rev 14（Window、Button 的 Texture 圖示與 setIcon、battery 等圖示、
-- onAccent／titleText token）＋controls＋window。不足＝回 nil：面板開不了（提示一次）、沒有 Dock、通知退回 HaloText。
function C.ui()
    local UI = MinidoracatUI and MinidoracatUI.v1
    local caps = UI and UI.CAPABILITIES
    if UI and UI.API_MAJOR == 1 and type(UI.API_REVISION) == "number" and UI.API_REVISION >= 14 and caps
            and caps.controls == true and caps.window == true and UI.Window and UI.Button and UI.Icons then
        return UI
    end
    return nil
end

-- 面板、付款與重要事件的通知：右上角 Toast（面板開著時避開面板，見 Panel 的 Toast.setAvoid）；框架缺席退回角色頭上的字。
-- holdMs＝停留時間（nil＝框架預設 3 秒）。負重相關的傳 8000：要讀完恢復方法，訊息也長（併進沒電那則時拉丁語系要 5 行，
-- MP 的翻譯包字型更寬要 7 行），所以給到 8 行；其他照舊 3 行（2026-10-14 PTBR 實機：3 行截掉恢復方法、6 行截掉最後半句）。
-- 標題：框架 rev 19 起放不下會自己換成兩行（CAPABILITIES.toastTitleWrap）。更舊的框架只畫一行、不截字（Toast.lua：寬 300、
-- 左右各留 8），拉丁語系帶槽位或模組名的標題常常畫出框外（同日 PTBR 實機：翻譯包字型下「Núcleos de Capacidade de Carga
-- pausados」超出 30px）：沒有這個旗標時，放不下就把標題併進訊息開頭、多給兩行
local TOAST_TEXT_W = 284
function C.toast(player, text, title, holdMs)
    local UI = C.ui()
    if UI and UI.CAPABILITIES.toast and UI.Toast then
        local lines = holdMs and 8 or 3
        if title and not UI.CAPABILITIES.toastTitleWrap
                and getTextManager():MeasureStringX(UIFont.NewSmall, title) > TOAST_TEXT_W then
            text, title, lines = getText("IGUI_MinidoracatWatch_ToastFold", title, text), nil, lines + 2
        end
        UI.Toast.show({ title = title, message = text, maxLines = lines, holdMs = holdMs })
    elseif player and HaloTextHelper then
        HaloTextHelper.addBadText(player, title and (title .. " " .. text) or text)
    end
end

-- ===== 請求 =====
-- 背包樹裡電量最高的電池（ItemContainer.getAllTypeRecurse(String)＝ItemContainer.java:1948；
-- 全名比對 :1197-1201）。只在使用者操作與面板 update 時呼叫，不在閘門熱路徑。
function C.bestBattery(player)
    local list = player:getInventory():getAllTypeRecurse(W.BATTERY_TYPE)
    local best, bestC = nil, -1
    for i = 0, list:size() - 1 do
        local b = list:get(i)
        local c = b:getCurrentUsesFloat()
        if c > bestC then best, bestC = b, c end
    end
    return best
end

-- 換電池與裝卸模組都是計時動作（MinidoracatWatch_Action.lua）：完成時才送純量指令或在單機直接套用。
function C.requestBattery(player, watch, install)
    if not player or not watch then return end
    local battery = nil
    if install then
        battery = C.bestBattery(player)
        if not battery then return end
    end
    ISTimedActionQueue.add(ISMinidoracatWatchAction:new(player, "battery", watch, nil, battery, install))
end

-- item＝要裝進 slotId 的模組；nil＝拆下 slotId 那格的模組（孤立槽位也能拆：錶上有紀錄就排動作，伺服器再驗）
function C.requestModule(player, watch, slotId, item)
    if not player or not watch then return end
    if not (W.slotById[slotId] or (item == nil and W.slotRecord(watch, slotId))) then return end
    if W.needScrewdriver() and not W.hasScrewdriver(player) then
        W.notify(player, W.FAIL_SCREWDRIVER)
        return
    end
    ISTimedActionQueue.add(ISMinidoracatWatchAction:new(player, "module", watch, slotId, item, item ~= nil))
end

function C.cards(player, slot)
    local t = W.cardType(slot)
    if not t then return nil end
    return player:getInventory():getAllTypeRecurse(t)
end

-- 解鎖卡不經計時動作（不需要工具、沒有物品移進錶裡）：MP 送純量、單機直接套用
function C.requestUnlock(player, slotId)
    if isClient() and player and player:getPlayerNum() ~= 0 then return W.notify(player, W.FAIL_UNLOCK_ACCOUNT) end
    local slot = player and W.slotById[slotId]
    local list = slot and C.cards(player, slot)
    if not list or list:size() == 0 then
        -- 確認框開著時卡離開了背包：說一聲，不然按確定像是什麼都沒發生
        if slot then W.notify(player, W.FAIL_UNLOCK) end
        return
    end
    local cardId = list:get(0):getID()
    if isClient() then
        sendClientCommand(player, W.MODULE, W.CMD_UNLOCK, { slotId = slotId, cardId = cardId })
        return
    end
    local ok, reason = W.applyUnlock(player, slotId, cardId)
    if not ok then W.notify(player, reason) end
end

-- 解鎖卡用掉就拿不回來：面板與右鍵選單都先問一次（框架 rev 7 的 Dialog）。按確認才 C.requestUnlock：那時重新找卡，
-- 伺服器照舊驗證。框架沒有 Dialog 就照舊直接用。danger 只在框架 rev 31（dialogFit）起給：那版起手把的預設焦點在取消，
-- 連按 A 不會直接用掉卡；更舊的框架只會把確認鈕變紅
function C.confirmUnlock(player, slotId)
    if isClient() and player and player:getPlayerNum() ~= 0 then return W.notify(player, W.FAIL_UNLOCK_ACCOUNT) end
    local slot = player and W.slotById[slotId]
    local list = slot and C.cards(player, slot)
    if not list or list:size() == 0 then return end
    local UI = C.ui()
    if not (UI and UI.CAPABILITIES.dialog and UI.Dialog) then return C.requestUnlock(player, slotId) end
    UI.Dialog.show({ title = getText("IGUI_MinidoracatWatch_UseCard"), theme = C.Skins and C.Skins.defaultTheme(UI) or nil,
        text = getText("IGUI_MinidoracatWatch_Unlock_Confirm", C.cardName(slot), C.slotName(slot)),
        confirmText = getText("IGUI_MinidoracatWatch_UseCard"), cancelText = getText("IGUI_MinidoracatWatch_PayBtnCancel"),
        danger = UI.CAPABILITIES.dialogFit or nil,
        onResult = function(ok) if ok then C.requestUnlock(player, slotId) end end })
end

-- 「戴上」（面板沒戴錶時的清單）：走原版雙擊穿戴那條路（ISInventoryPaneContextMenu.lua:2861-2868，先搬進主背包再排
-- ISWearClothing），W.guardWearAction 照常攔
function C.wearWatch(player, item)
    -- 面板的錶清單每 250ms 才重掃：按下時錶已不在身上（丟到地上、放進別的容器）就不動作，免得 wearItem 把它搬回來
    if not (player and item and W.isWatch(item) and player:getInventory():containsRecursive(item)) then return end
    ISInventoryPaneContextMenu.wearItem(item, player:getPlayerNum())
end

-- 嗶嗶腕機的螢幕顏色（純外觀，不經計時動作）：MP 送純量、單機直接套用；外觀由伺服器／單機的 W.showScreen 套
function C.requestScreen(player, watch)
    if not player or not W.hasScreen(watch) then return end
    local choice = 1 - W.screenOf(watch)
    if isClient() then
        sendClientCommand(player, W.MODULE, W.CMD_SCREEN, { watchId = watch:getID(), choice = choice })
        return
    end
    local ok, reason = W.applyScreen(player, watch:getID(), choice)
    if not ok then W.notify(player, reason) end
end

function C.screenLabel(watch)
    return getText(W.screenOf(watch) == 1 and "IGUI_MinidoracatWatch_ScreenGreen" or "IGUI_MinidoracatWatch_ScreenAmber")
end

-- 伺服器廣播的螢幕顏色（沒有 to：所有連線都收）。pid 找不到＝那位玩家還沒載入，之後的 ConnectedPacket 會帶伺服器的外觀。
-- 遠端玩家畫的是 remotePlayerItemVisuals（IsoPlayer.java:7684-7689），本機玩家畫 WornItems 的 visual：兩邊都改，
-- 有改才 resetModelNextFrame。
function C.onScreen(args)
    local choice = args.choice
    if not W.isFiniteInt(args.pid) or (choice ~= 0 and choice ~= 1) then return end
    local p = getPlayerByOnlineID(args.pid) -- LuaManager.java:3940-3945
    if not p then return end
    local changed = false
    local worn = p:getWornItems()
    for i = 0, (worn and worn:size() or 0) - 1 do
        local it = worn:get(i):getItem()
        if W.hasScreen(it) and W.setChoice(it:getVisual(), choice) then changed = true end
    end
    local vis = p:getItemVisuals()
    for i = 0, (vis and vis:size() or 0) - 1 do
        local v = vis:get(i)
        if W.SCREEN_TYPES[v:getItemType()] and W.setChoice(v, choice) then changed = true end
    end
    if changed then p:resetModelNextFrame() end
end

-- 伺服器回報：失敗只認白名單內的鍵；解鎖狀態只收「槽位 id＝true」。依 to 找本機玩家（分割畫面共用連線）
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= W.MODULE or type(args) ~= "table" then return end
    if command == W.CMD_SCREEN then return C.onScreen(args) end
    if type(args.to) ~= "string" then return end
    if command == W.CMD_FAILED then
        if not W.FAIL_KEYS[args.reason] then return end
        for pn = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(pn)
            if p and p:getUsername() == args.to then W.notify(p, args.reason) end
        end
    elseif command == W.CMD_UNLOCKS and type(args.slots) == "table" then
        local slots = {}
        for k, v in pairs(args.slots) do
            if type(k) == "string" and v == true then slots[k] = true end
        end
        if args.revoked == true then
            -- 改名後就算又改回來，也不能再命中先前名稱的卡片或付費快取。
            W.clientUnlocks, W.clientPay = {}, {}
            if C.Pay then C.Pay.views, C.Pay.sheet = {}, nil end
        end
        W.clientUnlocks[args.to] = slots
        if C.Pay and C.Pay.sheet and slots[C.Pay.sheet.slot.id] then C.Pay.sheet = nil end
        W.invalidate()
    elseif command == W.CMD_MODULE then
        -- 伺服器確認裝卸成功（MinidoracatWatch_Server.lua）：只播音效
        for pn = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(pn)
            if p and p:getUsername() == args.to then
                local watch = W.isFiniteInt(args.watchId) and p:getInventory():getItemWithIDRecursiv(args.watchId) or nil
                MinidoracatWatchSound.moduleDone(p, args.install == true, watch)
            end
        end
    end
end)

-- ===== 每秒：戴兩支提示、onStateChanged（客戶端與單機）、MP 補要一次解鎖狀態 =====
-- 伺服器第一次看到玩家時會主動送解鎖狀態（MinidoracatWatch.lua visit）；客戶端在自己第一個 tick 再要一次，
-- 補上「伺服器送的時候客戶端還在載入」的空檔。
local POLL_MS = 1000
local lastPoll = nil
local warnedTwo, asked = {}, {}
function C.poll()
    local now = getTimestampMs()
    if lastPoll and now >= lastPoll and now - lastPoll < POLL_MS then return end
    lastPoll = now
    for pn = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(pn)
        if p and not p:isDead() then
            if isClient() and not asked[pn] then
                asked[pn] = true
                sendClientCommand(p, W.MODULE, W.CMD_UNLOCKS_REQ, {})
            end
            if W.status(p).count > 1 then
                if not warnedTwo[pn] then
                    warnedTwo[pn] = true
                    if HaloTextHelper then HaloTextHelper.addBadText(p, getText("IGUI_MinidoracatWatch_TwoWorn")) end
                end
            else
                warnedTwo[pn] = nil
            end
            if not isServer() then W.pollStateCallbacks(p, pn) end
        end
    end
end
Events.OnTick.Add(C.poll)
Events.OnCreatePlayer.Add(function() W.clearStatus() end) -- 重生是新的 IsoPlayer：舊的快取不留

-- ===== 家族工具列（Dock，UI 框架 API rev 13；退路的電池圖示要 rev 14 的 Icons battery）=====
-- 回呼可能每幀被叫：不建 table。框架缺席、版本不足或登記失敗＝沒有工具列按鈕，面板仍可從錶的右鍵選單開啟；
-- 玩家在「選項 → MODS」關掉 ShowButton 也一樣（快取與套用在 MinidoracatWatch_Sound.lua）。
-- 圖示畫法在 MinidoracatWatch_Panel.lua（C.drawDockBattery：原色殼＋電量，缺圖退回 C.drawBattery）、配色是預設 theme
-- （MinidoracatWatch_Skins.lua）：呼叫時才取。不用 spec 的 icon 欄位：那是靜態圖，畫不出電量。
local DOCK_SPEC = {
    id = "minimapwatch",
    order = 12,
    label = function() return getText("IGUI_MinidoracatWatch_DockLabel") end,
    drawIcon = function(btn, x, y, size)
        C.drawDockBattery(btn, x, y, size, C.watchOf(0), C.Skins.defaultTheme(C.ui()))
    end,
    getStatus = function() return C.statusText(C.watchOf(0), getSpecificPlayer(0)) end,
    getState = function()
        local w = C.watchOf(0)
        if not w then return nil end
        local c = W.power(w)
        if c == nil or c <= W.LOW_CHARGE then return "warn" end
        return nil
    end,
    getBadge = function()
        local w = C.watchOf(0)
        if not w then return 0 end
        local c = W.power(w)
        if c == nil or c <= 0 then return -1 end
        return 0
    end,
    isActive = function() return C.isPanelOpen() end,
    isAvailable = function() return MinidoracatWatchSound.showButton and W.enabled() end,
    onClick = function() C.togglePanel(0) end,
}

do
    local ui = C.ui()
    C.docked = false
    if ui and ui.CAPABILITIES.dock == true and ui.Dock then
        local ok, res = pcall(ui.Dock.register, DOCK_SPEC)
        C.docked = ok and res == true
    end
    if not C.docked then W.log("family Dock unavailable: open the watch panel from the watch context menu") end
end

-- ===== 裝備欄 MOD：地圖手錶留在手的格子 =====
-- NeatUI Equipment（Workshop 3790656296）與 EquipmentUI（3780682550；Inventory Tetris 附帶的同名版 EQUIPMENT_UI 同一個
-- 檔案路徑與形狀）依部位決定格子：格子定義檔 return 一張清單，面板建立時照它建「部位 → 格子」（NEQ_Body.lua:185-201、
-- BodySlotDisplay.lua:269-291），清單沒有的部位排到「其他」區（NEQ_Body.lua:356-369、BodySlotDisplay.lua:347-361）。
-- 地圖手錶的兩組部位接在同一格的原版手腕後面：清單前面的部位決定格子顯示哪一件，和原版錶同一層。在 OnGameBoot 補：
-- 每次載入 Lua 之後都會觸發，這時面板還沒建（GameWindow.java:670、Core.java:3949-3962、IngameState.java:1070-1077）；
-- require 拿到的是它們面板 require 過的同一張表（LuaManager.java:1349-1350）。不能在載入時 require：會先跑它們的
-- 檔案，它們接其他 MOD 部位的那段就落空。MOD id 兩種寫法都認（有時帶反斜線，NEQ_InventoryTetris.lua:50-63）。
C.EQUIP_SLOT_MODS = {
    { ids = { "NeatUI_Equipment" }, defs = "NeatEquipment/Definitions/NEQ_SlotDefs" },
    { ids = { "EquipmentUI_B42", "EQUIPMENT_UI" }, defs = "EquipmentUI/Definitions/EquipmentSlotDefinitions" },
}
local function has(list, v)
    for i = 1, #list do if list[i] == v then return true end end
    return false
end
function C.equipSlots()
    local L, mods = W.LOC, getActivatedMods()
    local ours = { [ItemBodyLocation.LEFT_WRIST] = { L.LEFT, L.LEFT_COVERED },
        [ItemBodyLocation.RIGHT_WRIST] = { L.RIGHT, L.RIGHT_COVERED } }
    for _, m in ipairs(C.EQUIP_SLOT_MODS) do
        local id
        for _, v in ipairs(m.ids) do id = id or ((mods:contains(v) or mods:contains("\\" .. v)) and v) end
        local defs = id and require(m.defs)
        local added = 0
        for _, d in ipairs(type(defs) == "table" and defs or {}) do
            local locs = type(d) == "table" and d.bodyLocations
            for i = type(locs) == "table" and #locs or 0, 1, -1 do
                local at = i + 1
                for _, loc in ipairs(ours[locs[i]] or {}) do
                    if not has(locs, loc) then table.insert(locs, at, loc); at, added = at + 1, added + 1 end
                end
            end
        end
        if added > 0 then W.log(id .. ": map watch slots added next to the wrists (" .. added .. ")") end
    end
end
Events.OnGameBoot.Add(C.equipSlots)

-- ===== 右鍵選單 =====
-- OnFillInventoryObjectContextMenu(playerNum, context, items)：items 是物品或 { items = {...} } 疊
-- （ISInventoryPaneContextMenu.lua:128-137、:935）。子選單照原版 ISContextMenu:getNew／addSubMenu。
function C.slotName(slot) return getText(slot.name) end
-- 這個槽位要用的解鎖卡物品名（其他 MOD 的槽位用擴充槽解鎖卡，不是「槽位名＋解鎖卡」）；getItemNameFromFullType＝LuaManager.java:8603-8608
function C.cardName(slot)
    local t = W.cardType(slot)
    return t and getItemNameFromFullType(t) or ""
end
function C.moduleName(id)
    local def = W.modules[id]
    return def and getText(def.name) or id
end

-- ===== 模組文字（面板、物品停留說明、取得方式共用）=====
function C.className(c) return getText("IGUI_MinidoracatWatch_Class_" .. c) end
-- 耗電照伺服器現在的設定：不需要電池＝整支錶不耗電；作用被關掉（功能規則關閉、負重核心整個關閉，W.moduleOff）＝
-- 這個模組不計耗電（W.drainFactor 同一套）
function C.drainText(def)
    if not W.needBattery() then return getText("IGUI_MinidoracatWatch_DrainNoBattery") end
    if W.moduleOff(def) then return getText("IGUI_MinidoracatWatch_DrainNone") end
    if def.id == "eco" then return getText("IGUI_MinidoracatWatch_DrainHalf") end
    if def.id == "light" then return getText("IGUI_MinidoracatWatch_DrainLight", tostring(W.lightDrain())) end
    local d = W.moduleDrain(def)
    if d <= 0 then return getText("IGUI_MinidoracatWatch_DrainNone") end
    return getText("IGUI_MinidoracatWatch_DrainPlus", tostring(d))
end
-- 「類別：…」：負重核心寫「負重核心」（階級另一列），其他照等級
function C.classLine(def)
    if W.WEIGHT_CLASSES[def.class] then return getText("IGUI_MinidoracatWatch_KV_ClassWeight") end
    return getText("IGUI_MinidoracatWatch_KV_Class", C.className(def.class))
end

-- 內建模組在這台伺服器的處境（說明、物品停留說明共用）：回 state, feature。沒有對應功能（節能核心）或系統關閉：nil。
-- "off"＝功能規則關閉（沒有作用、不耗電，W.drainFactor）；"serverOff"＝主 MOD 的小地圖設定沒開放（裝了也看不到）；
-- "free"＝不需要錶或戴錶就能用（W.featureDecision 不看模組，裝了沒有作用、照樣耗電）；"module"＝需要模組
function C.moduleRule(id)
    local b = W.BUILTIN[id]
    local f = b and b.feature
    if not f or not W.enabled() then return nil, f end
    local rule = W.featureRule(f)
    if rule == W.RULE_OFF then return "off", f end
    if C.serverOff(f) then return "serverOff", f end
    if rule ~= W.RULE_MODULE then return "free", f end
    return "module", f
end

-- 模組在「需要模組」規則下能到多遠（格，沙盒值；和閘門、伺服器 W.shareAllowed 讀同一份）：
-- "share", 分享距離（中繼核心＝W.RANGE_UNLIMITED）｜"radius", 半徑（掃描、偵測、軍規偵測、照明）｜nil
function C.moduleReach(id)
    if id == "relay" then return "share", W.RANGE_UNLIMITED end
    local k = W.SHARE_RANGE[id]
    if k then return "share", math.floor(W.radius(k[1], k[2])) end
    if W.MODULE_RADIUS[id] then return "radius", math.floor(W.moduleRadius(id)) end
    if id == "light" then return "radius", W.lightRadius() end
    return nil
end

-- 模組說明（面板檢視區與模組按鈕提示共用；nil＝沒有說明）。第三方模組＝登記時的 desc 翻譯鍵，沒給就 nil。
-- 內建模組：基本說明接上這台伺服器的範圍或處境（句間空白依語言不同，所以前面的說明也當 %1 交給翻譯）。
-- 照明的半徑本來就在基本說明裡。面板檢視區每幀都畫：同一個模組 250ms 內沿用同一份文字
local RULE_NOTE = { off = "IGUI_MinidoracatWatch_ModuleRuleOff", serverOff = "IGUI_MinidoracatWatch_ModuleServerOff",
    free = "IGUI_MinidoracatWatch_ModuleNotNeeded" }
local function describe(id)
    if not W.BUILTIN[id] then
        local def = W.modules[id]
        return def and def.desc and getText(def.desc) or nil
    end
    local s = id == "light" and getText("IGUI_MinidoracatWatch_ModuleDesc_light", tostring(W.lightRadius()))
        or getText("IGUI_MinidoracatWatch_ModuleDesc_" .. id)
    local state, f = C.moduleRule(id)
    local note = state and RULE_NOTE[state]
    if note then return getText(note, s, getText("IGUI_MinidoracatWatch_Feature_" .. f)) end
    if state ~= "module" or id == "light" then return s end
    local kind, n = C.moduleReach(id)
    if n == W.RANGE_UNLIMITED then return getText("IGUI_MinidoracatWatch_ShareRangeUnlimited", s) end
    if kind == "share" then return getText("IGUI_MinidoracatWatch_ShareRange", s, tostring(n)) end
    if kind == "radius" then return getText("IGUI_MinidoracatWatch_ModuleRange", s, tostring(n)) end
    return s
end
local DESC_MS = 250
local descCache = {}
function C.moduleDesc(id)
    local now = getTimestampMs()
    local hit = descCache[id]
    if hit and now >= hit.at and now - hit.at < DESC_MS then return hit.s end
    local s = describe(id)
    if hit then hit.at, hit.s = now, s else descCache[id] = { at = now, s = s } end
    return s
end

-- ===== 核心（負重核心、節能核心）的數字：面板、物品停留說明、Toast 共用，數字一律照這台伺服器現在的沙盒 =====
C.ROMAN = { "I", "II", "III" }

-- 「+N 格（+X%）」：一格＝原版負重基數的 W.WEIGHT_UNIT_PCT%
function C.unitsText(units)
    local pct = units * W.WEIGHT_UNIT_PCT
    local p = pct == math.floor(pct) and tostring(math.floor(pct)) or string.format("%.1f", pct)
    return getText("IGUI_MinidoracatWatch_WeightUnits", tostring(units), p)
end

-- 這支錶的負重加成（格）：有效負重槽裡的核心加總；系統或負重核心關閉、沒電＝0。和 W.weightBonus 同一套，
-- 但看指定的錶（面板可以開背包裡那支）。客戶端的 getMaxWeightBase 不同步，不拿它算
function C.watchWeight(player, watch)
    if not (watch and W.enabled() and W.weightEnabled()) then return 0 end
    local c = W.power(watch)
    if not (c and c > 0) then return 0 end
    local units = 0
    for _, slot in ipairs(W.slotList) do
        local rec = slot.group == "weight" and W.slotRecord(watch, slot.id)
        local def = rec and W.modules[rec.id]
        local tier = def and W.WEIGHT_CLASSES[def.class]
        if tier and W.slotValid(player, slot) then units = units + W.weightUnits(tier) end
    end
    return units
end

-- 節能核心的附加效果（句子陣列）：耐力一行（設 0 的那一項不寫，兩項都 0 整行不寫）；沒電時保留小地圖只在用得到時寫
-- （沙盒 EcoKeepsMap 開著、DeadMode 不是本來就保留、小地圖規則要戴錶〔含看錶時才顯示〕、會沒電＝需要電池）
function C.ecoLines()
    local out = {}
    local d, r = W.ecoEnduranceDrain(), W.ecoEnduranceRegen()
    if d > 0 or r > 0 then
        local parts = {}
        if d > 0 then parts[#parts + 1] = getText("IGUI_MinidoracatWatch_EcoEnduranceDrain", tostring(d)) end
        if r > 0 then parts[#parts + 1] = getText("IGUI_MinidoracatWatch_EcoEnduranceRegen", tostring(r)) end
        out[1] = getText("IGUI_MinidoracatWatch_EcoEndurance", table.concat(parts, getText("IGUI_MinidoracatWatch_ListSep")))
    end
    local rule = C.minimapRule()
    if W.sandbox("EcoKeepsMap", true) ~= false and not W.deadKeepsMinimap()
        and (rule == W.RULE_WATCH or rule == W.RULE_LOOK) and W.needBattery() then
        out[#out + 1] = getText("IGUI_MinidoracatWatch_EcoKeepsMap")
    end
    return out
end

-- ===== 取得方式（「取得方式」視窗與面板「需要 X 模組」的說明共用；2026-10-15 使用者裁定）=====
-- 內容照開放程度（W.guideLevel）：1 不開放＝nil；2 寫在哪裡找得到、哪些殭屍會帶、能不能製作；3 再加容器的稀有度與殭屍每隻的機率。
-- 殭屍掉落規則與逐項倍率只來自伺服器裁切過的清單（W.guideList），伺服器沒送的欄位這裡也沒有。
-- 容器只寫稀有度（W.lootTier）、不寫百分比：原版還有「其他」稀有度、擲骰次數與殭屍密度加成，一個數字會誤導。
local GENERAL = {}
for _, id in ipairs(W.GENERAL_MODULES) do GENERAL[id] = true end
local STYLE_TYPES = {}
for _, s in ipairs(W.STYLES) do STYLE_TYPES[W.watchType(s)] = true end

-- 一條殭屍規則掉到這樣物品的比例：指定這樣物品＝1；隨機一般模組＝1/6；隨機一款錶＝1/7；其他＝0（同伺服器 D.resolve 的挑法）
function C.dropShare(id, fullType)
    if id == "mod:any" then
        local def = W.moduleByItem[fullType]
        return (def and GENERAL[def.id]) and 1 / #W.GENERAL_MODULES or 0
    end
    if id == "watch:any" then return STYLE_TYPES[fullType] and 1 / #W.STYLE_IDS or 0 end
    return W.dropItemType(id) == fullType and 1 or 0
end

-- 回 { level, loot = { { place, tier? } … }, vanilla?, drops = { { group, pct?, random } … }, dropCap?, preload?, craft = 電學等級 | false }；
-- 開放程度 1 或系統關閉回 nil。place 是翻譯好的地點名（同名的表合成一筆、留最常見的）
function C.acquireInfo(fullType)
    local level = W.guideLevel()
    if level == W.GUIDE_OFF or not W.enabled() then return nil end
    local rates = level == W.GUIDE_RATES
    local info, best = { level = level, loot = {}, drops = {}, craft = false, vanilla = fullType == W.BATTERY_TYPE }, {}
    for _, e in ipairs(W.lootEntries()) do
        local f = e[2] == fullType and W.lootFactor(e) or 0
        for i = 1, (f > 0 and #e[3] or 0), 2 do
            local place = getText("IGUI_MinidoracatWatch_LootPlace_" .. e[3][i])
            if not best[place] then info.loot[#info.loot + 1] = place end
            best[place] = math.max(best[place] or 0, e[3][i + 1] * f)
        end
    end
    for i, place in ipairs(info.loot) do
        info.loot[i] = { place = place, tier = rates and W.lootTier(best[place]) or nil }
    end
    local dropsWatch = false -- 有規則會掉地圖手錶（預裝那句要用）
    for _, r in ipairs(W.guideList("drops") or {}) do
        dropsWatch = dropsWatch or string.sub(tostring(r.item), 1, 6) == "watch:"
        local share = C.dropShare(r.item, fullType)
        if share > 0 then
            info.drops[#info.drops + 1] = { group = r.group, random = share < 1,
                pct = (rates and type(r.chance) == "number") and r.chance * share or nil }
        end
    end
    if rates and #info.drops > 0 then info.dropCap = W.guideList("dropCap") end
    -- 殭屍掉的地圖手錶可能已裝好這個模組（2026-12-05）：只寫會預裝的一般模組（同 W.preloadPool），而且有規則會掉錶。
    -- 開放程度 3 帶 %（W.preloadChance）
    local def = W.moduleByItem[fullType]
    if dropsWatch and def and GENERAL[def.id] and not W.moduleOff(def) then
        local chance = W.preloadChance()
        if chance > 0 then info.preload = rates and chance or true end
    end
    local R = MinidoracatWatch_Recipe -- Recipe 是 shared 檔，遊戲裡一定比本檔先載入
    if R and R.RECIPES[fullType] and R.canCraft() then info.craft = R.level() end
    return info
end

-- 殭屍類型（玩家看的寫法）：自訂服裝寫「穿特定服裝的殭屍」，不列服裝名
function C.groupName(id)
    if id == "custom" then return getText("IGUI_MinidoracatWatch_Guide_GroupCustom") end
    return getText("IGUI_MinidoracatWatch_Admin_Group_" .. tostring(id))
end

-- 每隻的機率（%）：0.1 以上取兩位、更小取三位，整數不帶小數
function C.pctText(p)
    local digits = p >= 0.1 and 100 or 1000
    local r = math.floor(p * digits + 0.5) / digits
    if r <= 0 then return "<0.001" end
    if r == math.floor(r) then return tostring(math.floor(r)) end
    return tostring(r)
end

-- 缺模組時的取得方式（面板功能清單「需要 X 模組」的滑過說明）：回句子陣列，或 nil（不開放，或哪裡都拿不到）。
-- 只寫地點、殭屍類型與製作，機率留給「取得方式」視窗
function C.acquireLines(id)
    local def = W.modules[id]
    local info = def and W.BUILTIN[id] and C.acquireInfo(def.item)
    if not info then return nil end
    local sep, out = getText("IGUI_MinidoracatWatch_ListSep"), {}
    if #info.loot > 0 then
        local places = {}
        for i, l in ipairs(info.loot) do places[i] = l.place end
        out[#out + 1] = getText("IGUI_MinidoracatWatch_Acquire_Loot", table.concat(places, sep))
    end
    if #info.drops > 0 then
        local groups, seen = {}, {}
        for _, d in ipairs(info.drops) do
            local g = C.groupName(d.group)
            if not seen[g] then
                seen[g] = true
                groups[#groups + 1] = g
            end
        end
        out[#out + 1] = getText("IGUI_MinidoracatWatch_Acquire_Zombie", table.concat(groups, sep))
    end
    if info.preload then
        out[#out + 1] = getText("IGUI_MinidoracatWatch_Guide_Preload")
    end
    if info.craft then
        out[#out + 1] = info.craft > 0 and getText("IGUI_MinidoracatWatch_Acquire_Craft", tostring(info.craft))
            or getText("IGUI_MinidoracatWatch_Acquire_CraftAny")
    end
    if #out == 0 then return nil end
    return out
end

-- 身上的地圖錶：戴著的那支排第一
function C.watchesOn(player)
    local out = {}
    local worn = W.status(player).watch
    if worn then out[1] = worn end
    for t in pairs(W.WATCH_TYPES) do
        local list = player:getInventory():getAllTypeRecurse(t)
        for i = 0, list:size() - 1 do
            local w = list:get(i)
            if w ~= worn then out[#out + 1] = w end
        end
    end
    return out
end

-- 這個模組能裝進這支錶的哪些槽位：有效、空著、類別相符
function C.installTargets(player, watch, def)
    local out = {}
    local slots = W.slotsOf(watch)
    for _, slot in ipairs(W.slotList) do
        if slot.accepts[def.class] and not (slots and slots[slot.id] ~= nil) and W.slotValid(player, slot) then
            out[#out + 1] = slot
        end
    end
    return out
end

local function subMenu(context, text)
    local opt = context:addOption(text)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    return sub, opt
end

local function onOpen(watch, pn) C.openPanel(pn, watch) end
local function onScreen(watch, pn) C.requestScreen(getSpecificPlayer(pn), watch) end
local function onBattery(watch, pn, install) C.requestBattery(getSpecificPlayer(pn), watch, install) end
local function onModule(watch, pn, slotId, item) C.requestModule(getSpecificPlayer(pn), watch, slotId, item) end
local function onUnlock(slotId, pn) C.confirmUnlock(getSpecificPlayer(pn), slotId) end

local function watchMenu(context, player, pn, item)
    context:addOption(getText("IGUI_MinidoracatWatch_Open"), item, onOpen, pn)
    local hasBattery = W.charge(item) ~= nil
    if C.bestBattery(player) then
        context:addOption(getText(hasBattery and "IGUI_MinidoracatWatch_ReplaceBattery"
            or "IGUI_MinidoracatWatch_InsertBattery"), item, onBattery, pn, true)
    end
    if hasBattery then
        context:addOption(getText("IGUI_MinidoracatWatch_RemoveBattery"), item, onBattery, pn, false)
    end
    if W.hasScreen(item) then context:addOption(C.screenLabel(item), item, onScreen, pn) end
    local sub = nil
    local function addRemove(slot)
        local rec = W.slotRecord(item, slot.id)
        if rec then
            sub = sub or subMenu(context, getText("IGUI_MinidoracatWatch_RemoveModule"))
            sub:addOption(getText("IGUI_MinidoracatWatch_SlotAndModule", C.slotName(slot), C.moduleName(rec.id)),
                item, onModule, pn, slot.id, nil)
        end
    end
    for _, slot in ipairs(W.slotList) do addRemove(slot) end
    for _, slot in ipairs(W.orphanSlots(item)) do addRemove(slot) end
end

local function moduleMenu(context, player, pn, item, def)
    local any = false
    local sub, opt = subMenu(context, getText("IGUI_MinidoracatWatch_InstallToWatch"))
    for _, w in ipairs(C.watchesOn(player)) do
        for _, slot in ipairs(C.installTargets(player, w, def)) do
            any = true
            sub:addOption(getText("IGUI_MinidoracatWatch_WatchAndSlot", w:getDisplayName(), C.slotName(slot)),
                w, onModule, pn, slot.id, item)
        end
    end
    if not any then
        opt.notAvailable = true
        opt.subOption = nil
    end
end

local function cardMenu(context, player, pn, item)
    if isClient() and player and player:getPlayerNum() ~= 0 then return end
    local any = false
    local sub, opt = subMenu(context, getText("IGUI_MinidoracatWatch_UseCard"))
    for _, slot in ipairs(W.slotList) do
        if W.cardType(slot) == item:getFullType() and W.acceptsCard(slot) and not W.slotValid(player, slot) then
            any = true
            sub:addOption(getText("IGUI_MinidoracatWatch_OpenSlot", C.slotName(slot)), slot.id, onUnlock, pn)
        end
    end
    if not any then
        opt.notAvailable = true
        opt.subOption = nil
    end
end

local CARD_TYPES = {}
for _, t in pairs(W.CARD_TYPES) do CARD_TYPES[t] = true end

Events.OnFillInventoryObjectContextMenu.Add(function(pn, context, items)
    if not W.enabled() then return end
    local player = getSpecificPlayer(pn)
    if not player then return end
    local inv = player:getInventory()
    for _, v in ipairs(items) do
        local item = v
        if not instanceof(v, "InventoryItem") then item = v.items and v.items[1] end
        if item and inv:getItemWithIDRecursiv(item:getID()) == item then
            local t = item:getFullType()
            if W.isWatch(item) then return watchMenu(context, player, pn, item) end
            local def = W.moduleByItem[t]
            if def then return moduleMenu(context, player, pn, item, def) end
            if CARD_TYPES[t] then return cardMenu(context, player, pn, item) end
        end
    end
end)
