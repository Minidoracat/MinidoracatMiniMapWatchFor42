--[[
煙霧測試骨架：用假的 PZ 全域載入**真正的** MOD Lua，跑行為情境並斷言結果。

    lua scripts/smoke_harness.lua        （repo 根目錄執行；標準 Lua 5.x 即可）

為什麼需要（兩類 luac -p 抓不到的錯誤，皆為正式服實際事故）：
- 改函式簽章漏改呼叫點：語法完全合法，要等該路徑真的執行才炸
  （實例：hotspotKey 兩參數改三參數，刪除成功後的 log 聚合路徑必崩）
- 邏輯回歸：安全把關（範圍／阻隔／保護規則）被改壞時，「執行到並斷言」是唯一防線

限制（必須誠實面對）：這是標準 Lua，不是遊戲的 Kahlua。
- 標準 Lua 有 next/xpcall，Kahlua 沒有——本 harness **測不出**誤用，
  那由 scripts/verify_mod.py 的靜態掃描負責（發版前兩者都要跑）
- Kahlua 專屬行為（table.sort 遞迴深度、Java instance field 不暴露、rawget 呼叫形式、
  每個 table 都是 LinkedHashMap 的記憶體成本）只能靠反編譯查證與實機測試

寫情境的原則：
- 情境要「執行到會炸的路徑」——刪除後的收尾、跨 tick 的第二輪、聚合輸出，都是重災區
- 安全邊界要有**反面**斷言（範圍外／被阻隔／受保護的對象必須存活），不是只測 happy path
- 新防線寫完先「植入違規證明它會抓」再信任它——測不出來的測試等於沒有測試
]]

-- 假全域與載入工具共用 scripts/lib_watch_fakes.lua（test_watch_*.lua 也用同一份）
local F = dofile("scripts/lib_watch_fakes.lua")
local check, near = F.check, F.near

-- 主 MOD 伺服器分享 API 的替身（照 MinidoracatMiniMapServer.lua shareFilterAllows：逐收件者問每個 filter，
-- 明確 false 才不轉、拋錯放行）。要在載入 server 檔之前就在（主 MOD 依載入序先跑）。
local shareFilters = {}
MinidoracatMiniMapServerAPI = { shareApiVersion = 1, registerShareFilter = function(owner, fn)
    shareFilters[owner] = fn; return true end }
local function shareTarget(sender, members, x, y)
    local got = {}
    for _, m in ipairs(members) do
        local pass = true
        for _, fn in pairs(shareFilters) do
            local ok, res = pcall(fn, sender, m, x, y)
            if ok and res == false then pass = false end
        end
        if pass then got[#got + 1] = m:getUsername() end
    end
    return table.concat(got, ",")
end

-- 專用伺服器視角：載入真正的 shared 與 server 檔
F.mode = "server"
require "MinidoracatWatch"
F.load("server/MinidoracatWatch_Server.lua")
local W = MinidoracatWatchCore
local H = 3600000

local function tick(ms, step)
    local t = 0
    while t < ms do F.now = F.now + step; t = t + step; F.fire("OnTickEvenPaused") end
end
local function command(player, args)
    F.fire("OnClientCommand", W.MODULE, W.CMD_BATTERY, player, args)
end

F.print("情境一：戴錶 → 伺服器每分鐘扣電並同步")
local alice = F.player("alice", 0)
local watch = F.item(F.RIGHT)
alice.inv:AddItem(watch)
F.action(ISWearClothing, alice, watch):complete()
tick(1000, 100)
tick(10 * 60000, 500)
check(#F.synced == 10, "十分鐘同步十次（不是每 tick）")
check(near(W.charge(watch), 1 - 10 * 60000 / (72 * H), 1e-4), "扣掉十分鐘的電")

F.print("情境二：換電池（client command）→ 電量守恆、節流、反例")
local bat = F.item("Base.Battery")
bat:setCurrentUsesFloat(0.6)
alice.inv:AddItem(bat)
local old = W.charge(watch)
F.reset()
command(alice, { watchId = watch:getID(), install = true, batteryId = bat:getID() })
check(near(W.charge(watch), bat:getCurrentUsesFloat()) and bat.container == nil, "裝入：錶的電量＝電池剩餘量")
local returned = F.added[1]
local rc = returned and returned:getCurrentUsesFloat()
check(rc and rc <= old and rc > old - F.BATTERY_DELTA, "舊電池帶剩餘量還回背包（捨去到整數格）")
check(#F.synced == 1, "換電池後同步錶的 modData")
command(alice, { watchId = watch:getID(), install = false })
check(W.charge(watch) ~= nil, "250ms 內的第二個指令被節流")
F.now = F.now + 300
command(alice, { watchId = watch:getID(), install = false })
check(W.charge(watch) == nil, "節流期過後取出成功")

local mallory = F.player("mallory", 1)
local loot = F.item("Base.Battery")
alice.inv:AddItem(loot)
F.reset()
F.now = F.now + 300
command(mallory, { watchId = watch:getID(), install = true, batteryId = loot:getID() })
check(W.charge(watch) == nil and loot.container == alice.inv, "冒用別人的錶與電池：不動任何東西")
check(#F.serverCmds == 1 and F.serverCmds[1].player == mallory and F.serverCmds[1].args.reason == W.FAIL_GENERIC
    and F.serverCmds[1].args.to == "mallory", "失敗只回給送指令的人、只帶常數鍵")
F.now = F.now + 300
command(mallory, "junk")
command(alice, { watchId = "1001", install = true, batteryId = loot:getID() })
check(W.charge(watch) == nil, "非 table／字串 id 一律不處理")

F.print("情境三：換手保留電量、同時只能戴一支")
F.now = F.now + 300
command(alice, { watchId = watch:getID(), install = true, batteryId = loot:getID() })
local before = W.charge(watch)
local swap = F.action(ISClothingExtraAction, alice, watch, F.LEFT)
check(swap:complete() == true, "伺服器端換手完成")
local moved = W.wornWatch(alice)
check(moved ~= watch and moved.fullType == F.LEFT and W.charge(moved) == before, "新物品 ID 不同、電量隨 modData 過去")
local second = F.item(F.RIGHT)
alice.inv:AddItem(second)
check(F.action(ISWearClothing, alice, second):complete() == false, "伺服器 complete 擋第二支")
F.reset()
tick(60000, 500)
check(#F.synced == 1 and F.synced[1].item == moved, "扣電跟著換手後的新物品")

-- 指令經 OnClientCommand（player＝連線身分）：每個指令之間隔開節流期
local function send(player, cmd, args)
    F.now = F.now + 300
    F.fire("OnClientCommand", W.MODULE, cmd, player, args)
end
local function fails(player)
    local n = 0
    for _, c in ipairs(F.serverCmds) do
        if c.player == player and c.command == W.CMD_FAILED and W.FAIL_KEYS[c.args.reason] then n = n + 1 end
    end
    return n
end

local function acks(player)
    local n = 0
    for _, c in ipairs(F.serverCmds) do
        if c.player == player and c.command == W.CMD_MODULE and c.args.to == player:getUsername() then n = n + 1 end
    end
    return n
end
F.print("情境四：裝卸模組（client command）→ 物品進出、錶同步、功能狀態、成功才回本人（播音效）")
local SB = SandboxVars.MinidoracatWatch
local API = MinidoracatWatchAPI
local driver = F.item("Base.Screwdriver")
alice.inv:AddItem(driver)
local gps = F.item("MinidoracatWatch.Module_GPS")
alice.inv:AddItem(gps)
F.reset()
check(API.getWatchModuleState(alice, "gps") == "missing", "裝之前定位模組 missing")
send(alice, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std1", install = true, itemId = gps:getID() })
check(gps.container == nil and W.slotRecord(moved, "std1").id == "gps" and #F.synced == 1 and F.removed[1] == gps,
    "安裝：模組離開背包、紀錄進錶、同步")
check(acks(alice) == 1, "安裝成功：回本人一則確認（客戶端播裝好音效）")
check(API.getWatchModuleState(alice, "gps") == "active", "伺服器上 getWatchModuleState＝active（AutoDrive 讀這個）")
F.reset()
local c0 = W.charge(moved)
tick(60000, 500)
check(near((c0 - W.charge(moved)) * 72 * H, 60000 * 1.25, 1000) and #F.synced == 1,
    "定位模組 +25%：一分鐘扣 1.25 分鐘的電，照樣每分鐘同步一次")
F.reset()
send(alice, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std1", install = false })
local back = alice.inv:getAllTypeRecurse("MinidoracatWatch.Module_GPS")
check(back:size() == 1 and W.slotRecord(moved, "std1") == nil and F.added[1] == back:get(0), "拆下：物品回背包、送新增封包")
check(API.getWatchModuleState(alice, "gps") == "missing", "拆下後 missing")
F.reset()
send(mallory, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std1", install = true, itemId = back:get(0):getID() })
check(W.slotRecord(moved, "std1") == nil and back:get(0).container == alice.inv and fails(mallory) == 1
    and acks(mallory) == 0, "冒用別人的錶與模組：不動、失敗只回給送指令的人、沒有成功確認")
send(alice, W.CMD_MODULE, { watchId = moved:getID(), slotId = "ext", install = true, itemId = back:get(0):getID() })
check(W.slotRecord(moved, "ext") == nil and fails(alice) == 1, "擴充槽（預設經濟系統＝解鎖卡）未開啟：拒絕")
send(alice, W.CMD_MODULE, "junk")
send(alice, W.CMD_MODULE, { watchId = tostring(moved:getID()), slotId = "std1", install = true, itemId = back:get(0):getID() })
check(W.slotRecord(moved, "std1") == nil, "非 table／字串 id 一律不處理")

F.print("情境五：解鎖卡（client command）→ 伺服器紀錄、只送給本人、不能重複、客戶端偽造無效")
local card = F.item("MinidoracatWatch.UnlockCard_Ext")
alice.inv:AddItem(card)
F.reset()
send(alice, W.CMD_UNLOCKS, { to = "alice", slots = { ext = true, adv = true, core = true } })
send(alice, W.CMD_UNLOCK, { slotId = "adv", cardId = card:getID() })
check(not W.isUnlocked(alice, "ext") and not W.isUnlocked(alice, "adv") and card.container == alice.inv,
    "客戶端送 unlocks 或拿錯卡：伺服器不認、卡不被吃")
F.reset()
send(alice, W.CMD_UNLOCK, { slotId = "ext", cardId = card:getID() })
check(W.isUnlocked(alice, "ext") and card.container == nil, "擴充槽解鎖卡：開啟、卡用掉")
local pushed = F.serverCmds[1]
check(pushed and pushed.player == alice and pushed.command == W.CMD_UNLOCKS and pushed.args.slots.ext == true,
    "只把 alice 的解鎖狀態送給 alice")
local card2 = F.item("MinidoracatWatch.UnlockCard_Ext")
alice.inv:AddItem(card2)
send(alice, W.CMD_UNLOCK, { slotId = "ext", cardId = card2:getID() })
check(card2.container == alice.inv and fails(alice) == 1, "第二張卡：拒絕、不被吃")
check(not W.isUnlocked(mallory, "ext"), "mallory 沒有因此開啟")
send(alice, W.CMD_MODULE, { watchId = moved:getID(), slotId = "ext", install = true, itemId = back:get(0):getID() })
check(W.slotRecord(moved, "ext") and W.slotRecord(moved, "ext").id == "gps", "開啟後裝得上擴充槽")
F.reset()
send(alice, W.CMD_UNLOCKS_REQ, {})
check(F.serverCmds[1] and F.serverCmds[1].player == alice and F.serverCmds[1].args.slots.ext == true, "客戶端補要：回自己的那份")

F.print("情境六：槽位失效 → 模組 paused、不耗電；重登（新的 IsoPlayer）解鎖還在、登入時送解鎖狀態")
SB.SlotExt = 4
tick(1500, 500)
check(API.getWatchModuleState(alice, "gps") == "paused", "擴充槽改成不開放：paused")
check(W.drainFactor(alice, moved) == 1, "paused 的模組不耗電")
SB.SlotExt = nil
-- 重登：伺服器上是新的 IsoPlayer 物件，同帳號同 playerNum；錶在背包裡（modData 隨物品存檔）
local relog = F.player("alice", 0)
relog.inv = alice.inv
relog.worn = alice.worn
F.players = { relog, mallory }
F.reset()
tick(2000, 500)
local sent = false
for _, c in ipairs(F.serverCmds) do
    if c.player == relog and c.command == W.CMD_UNLOCKS and c.args.slots.ext == true then sent = true end
end
check(sent, "第一次看到重登的玩家：主動送解鎖狀態")
check(W.isUnlocked(relog, "ext") and API.getWatchModuleState(relog, "gps") == "active", "重登後解鎖與模組都還在")

F.print("情境七：其他 MOD 的槽位 → 那個 MOD 被移除（下次啟動沒人登記）→ 模組 paused、不耗電，照樣能拆、不能再裝")
check(API.registerWatchSlot({ id = "forecast", name = "IGUI_X_Slot", accepts = { "standard" },
    price = { rent = 80, days = 7, buy = 600 } }) == true, "第三方 MOD 登記槽位")
local comm = F.item("MinidoracatWatch.Module_Comm")
relog.inv:AddItem(comm)
send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "forecast", install = true, itemId = comm:getID() })
check(W.slotRecord(moved, "forecast") and comm.container == nil, "裝進第三方槽位")
-- 模擬下次啟動沒有那個 MOD：登記表裡沒有這個槽位（錶的 modData 隨存檔還在）
for i = #W.slotList, 1, -1 do if W.slotList[i].id == "forecast" then table.remove(W.slotList, i) end end
W.slotById.forecast = nil
W.invalidate()
check(API.getWatchModuleState(relog, "comm") == "paused" and W.drainFactor(relog, moved) == 1.25,
    "孤立槽位裡的通訊模組 paused、不耗電（只剩擴充槽的定位模組 +25%）")
local spare = F.item("MinidoracatWatch.Module_Scan")
relog.inv:AddItem(spare)
F.reset()
send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "forecast", install = false })
local backComm = relog.inv:getAllTypeRecurse("MinidoracatWatch.Module_Comm")
check(W.slotRecord(moved, "forecast") == nil and backComm:size() == 1 and F.added[1] == backComm:get(0) and #F.synced == 1,
    "孤立槽位的模組拆下：回背包、送新增封包、同步錶")
send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "forecast", install = true, itemId = spare:getID() })
check(W.slotRecord(moved, "forecast") == nil and spare.container == relog.inv and fails(relog) == 1,
    "孤立槽位不能再裝")

F.print("情境八：第三方只在 client 檔登記（專用伺服器不執行 client 檔）→ 伺服器拒絕安裝，每個名稱 log 一次")
-- 客戶端那邊看得到的槽位與模組，伺服器的登記表裡沒有
local onlyClient = F.item("Other.ClientOnlyModule")
relog.inv:AddItem(onlyClient)
F.reset()
for _ = 1, 2 do
    send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "clientonly", install = true, itemId = onlyClient:getID() })
    send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std3", install = true, itemId = onlyClient:getID() })
end
local slotLogs, itemLogs = 0, 0
for _, l in ipairs(F.logs) do
    if l:find("slot clientonly is not registered on the server", 1, true) then slotLogs = slotLogs + 1 end
    if l:find("module item Other.ClientOnlyModule is not registered on the server", 1, true) then itemLogs = itemLogs + 1 end
end
check(onlyClient.container == relog.inv and W.slotRecord(moved, "clientonly") == nil and W.slotRecord(moved, "std3") == nil
    and fails(relog) == 4, "伺服器沒登記的槽位與模組：拒絕、物品不動")
check(slotLogs == 1 and itemLogs == 1, "每個沒登記的名稱只 log 一次（提示要放 shared）")
F.reset()
send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std3", install = true, itemId = F.item("Base.Battery"):getID() })
local battery = F.item("Base.Battery")
relog.inv:AddItem(battery)
send(relog, W.CMD_MODULE, { watchId = moved:getID(), slotId = "std3", install = true, itemId = battery:getID() })
check(#F.logs == 0, "原版物品不是模組，不記 log")

F.print("情境九：陣營分享的通訊距離（主 MOD 逐收件者呼叫 filter）→ 範圍內收得到、超出收不到、裝長距後收得到、拆模組後收不到")
check(MinidoracatWatchCore.shareFilterActive == true and shareFilters[W.MOD_ID] ~= nil, "server 檔向主 MOD 註冊分享過濾")
SB.SlotAdv = 1
local function member(name, x, modules)
    local p = F.player(name, 0)
    local w = F.item(F.RIGHT)
    p.inv:AddItem(w)
    F.action(ISWearClothing, p, w):complete()
    p.inv:AddItem(F.item("Base.Screwdriver"))
    for slotId, t in pairs(modules) do
        local m = F.item("MinidoracatWatch.Module_" .. t)
        p.inv:AddItem(m)
        send(p, W.CMD_MODULE, { watchId = w:getID(), slotId = slotId, install = true, itemId = m:getID() })
    end
    p.x, p.y = x, 0
    return p, w
end
local sender = member("sender", 0, { std1 = "Comm" })
local nearP = member("near", 1500, { std1 = "Comm" })
local farP = member("far", 2500, { std1 = "Comm" })
local noComm = member("nocomm", 10, { std1 = "GPS" })
local team = { nearP, farP, noComm }
tick(1500, 500)
check(shareTarget(sender, team, 1, 2) == "near", "通訊 2000 格：1500 格的收得到、2500 格與沒有通訊模組的收不到")
local long = F.item("MinidoracatWatch.Module_LongComm")
farP.inv:AddItem(long)
send(farP, W.CMD_MODULE, { watchId = W.wornWatch(farP):getID(), slotId = "adv", install = true, itemId = long:getID() })
check(shareTarget(sender, team, 1, 2) == "near,far", "收件者裝長距通訊（8000）：2500 格也收得到（取兩人中較大者）")
send(nearP, W.CMD_MODULE, { watchId = W.wornWatch(nearP):getID(), slotId = "std1", install = false })
check(shareTarget(sender, team, 1, 2) == "far", "收件者拆掉通訊模組：馬上收不到")
W.setCharge(W.wornWatch(sender), 0)
check(shareTarget(sender, team, 1, 2) == "", "分享者的錶沒電：誰都收不到")
SB.SlotAdv = nil

F.print("情境：照明模組（Phase 8）→ 伺服器開燈、偽造指令被拒、沒電自動熄燈")
local lia = F.player("lia", 0)
local lw = F.item(F.LEFT)
lia.inv:AddItem(lw)
F.action(ISWearClothing, lia, lw):complete()
lia.inv:AddItem(F.item("Base.Screwdriver"))
tick(1000, 500)
F.reset()
send(lia, W.CMD_LIGHT, { on = true })
check(W.lightItem(lia) == nil and fails(lia) == 1, "沒裝照明模組：伺服器拒絕開燈並回報")
send(lia, W.CMD_LIGHT, { on = "true" })
check(W.lightItem(lia) == nil and fails(lia) == 2, "on 不是布林：拒絕")
local lm = F.item("MinidoracatWatch.Module_Light")
lia.inv:AddItem(lm)
send(lia, W.CMD_MODULE, { watchId = lw:getID(), slotId = "std1", install = true, itemId = lm:getID() })
F.reset()
send(lia, W.CMD_LIGHT, { on = true })
local emitter = W.lightItem(lia)
check(emitter and emitter:isActivated() and lia:getAttachedItem(W.LIGHT_LOC) == emitter and F.added[1] == emitter,
    "開燈：主背包一個啟動中的光源、掛上、送給擁有者")
check(near(W.drainFactor(lia, lw), 2), "開燈：耗電 2 倍")
W.setCharge(lw, 0)
F.reset()
tick(1500, 500)
check(W.lightItem(lia) == nil and lia:getAttachedItem(W.LIGHT_LOC) == nil and F.removed[1] == emitter,
    "沒電：一秒內自動熄燈、刪除光源")

F.print("情境十：取得方式 → 第一次翻找殭屍屍體時依預設規則放物品（缺檔寫預設）；嗶嗶腕機切螢幕經伺服器廣播")
local files = {}
function getFileReader(path)
    local text = files[path]
    if not text then return nil end
    local done = false
    return { readLine = function() if done then return nil end; done = true; return text end, close = function() end }
end
function cacheFileExists(path) return files[path] ~= nil end
function getFileWriter(path)
    local buf = {}
    return { write = function(_, s) buf[#buf + 1] = s end, close = function() files[path] = table.concat(buf):gsub("\n", " ") end }
end
function getServerName() return "servertest" end
function ZombRand() return 0 end -- 每一擲都中：上限決定掉幾件
F.load("server/MinidoracatWatch_Config.lua")
F.load("server/MinidoracatWatch_Drops.lua")
local corpse = F.container()
corpse._class = "ItemContainer"
F.fire("OnFillContainer", "Zombie", "Cook_Spiffos", corpse)
check(files["MinidoracatWatch/servertest/server-settings.json"] ~= nil, "設定檔不存在：寫一份預設")
check(#corpse.items == 1 and corpse.items[1].fullType == "MinidoracatWatch.MapWatch_ValuTech_Left",
    "Spiffo 廚師屍體：上限 1，照規則順序先中「所有殭屍 ValuTech」")
local bag = F.container()
bag._class = "ItemContainer"
F.fire("OnFillContainer", "Zombie Bag", "Cook_Spiffos", bag)
check(#bag.items == 0, "殭屍身上的袋子（Zombie Bag）：不放")
local carol = F.player("carol", 0)
carol.onlineId = 9
local bb = F.item("MinidoracatWatch.MapWatch_BB3000_Left")
carol.inv:AddItem(bb)
F.action(ISWearClothing, carol, bb):complete()
tick(1000, 500)
F.reset()
F.now = F.now + 1000
F.fire("OnClientCommand", W.MODULE, W.CMD_SCREEN, carol, { watchId = bb:getID(), choice = 1 })
local cast = F.serverCmds[#F.serverCmds]
check(cast and cast.broadcast and cast.command == W.CMD_SCREEN and cast.args.pid == 9 and cast.args.choice == 1
    and bb:getVisual():getTextureChoice() == 1, "切螢幕：伺服器改外觀並廣播給所有連線")
F.reset()
F.now = F.now + 1000
F.fire("OnClientCommand", W.MODULE, W.CMD_SCREEN, carol, { watchId = watch:getID(), choice = 1 })
check(F.serverCmds[1] and F.serverCmds[1].command == W.CMD_FAILED, "別人的錶／不是嗶嗶腕機：拒絕並回報")

F.print("情境十一：Economy 付費槽位（Phase 6）→ 開服註冊並推方案；沒付款裝不進去、租用後裝得進去；"
    .. "到期立刻停用（不等 Economy 通知）並推給本人；自動續租扣到款的通知一到就恢復")
local ents, plans, listener = {}, {}, nil
local econSrc = {
    registerProduct = function() return { ok = true } end,
    setPlan = function(pid, v) plans[pid] = v; return { ok = true, updated = true, changed = {} } end,
    getEntitlement = function(_, pid) return { ok = true, entitlement = ents[pid] or { permanent = 0, rentals = {} } } end,
    onEntitlementChanged = function(fn) listener = fn; return { ok = true } end,
}
MinidoracatEconomy = { CURRENCIES = { survivor = {} }, v1 = { API_MAJOR = 1, API_REVISION = 4,
    CAPABILITIES = { entitlements = true, rentals = true, setPlan = true, freeze = true },
    registerSource = function() return econSrc end } }
F.load("shared/MinidoracatWatch_Pay.lua")
F.load("server/MinidoracatWatch_Economy.lua")
F.fire("OnServerStarted")
check(W.econStatus == "READY" and plans.watch_ext and plans.watch_ext.rentalPrice == 60 and plans.watch_ext.rentalEnabled,
    "開服：READY、擴充槽（經濟系統）方案推給 Economy")
local dave = F.player("dave", 0)
local dw = F.item(F.LEFT)
dave.inv:AddItem(dw)
F.action(ISWearClothing, dave, dw):complete()
dave.inv:AddItem(F.item("Base.Screwdriver"))
local scanMod = F.item("MinidoracatWatch.Module_Scan")
dave.inv:AddItem(scanMod)
F.reset()
send(dave, W.CMD_MODULE, { watchId = dw:getID(), slotId = "ext", install = true, itemId = scanMod:getID() })
check(W.slotRecord(dw, "ext") == nil and fails(dave) == 1, "沒付款：擴充槽拒絕安裝")
ents.watch_ext = { permanent = 0, rentals = { { id = "o1", state = "active", paidUntil = F.now + 20000 } } }
listener("dave", "watch_ext", { ok = true, entitlement = ents.watch_ext })
send(dave, W.CMD_MODULE, { watchId = dw:getID(), slotId = "ext", install = true, itemId = scanMod:getID() })
check(W.slotRecord(dw, "ext") and W.slotRecord(dw, "ext").id == "scan" and API.getWatchModuleState(dave, "scan") == "active",
    "租用後：裝得進去、掃描模組 active")
F.reset()
tick(25000, 500)
local gone = false
for _, c in ipairs(F.serverCmds) do
    if c.player == dave and c.command == W.CMD_PAY and c.args.slots.ext == nil then gone = true end
end
check(API.getWatchModuleState(dave, "scan") == "paused" and gone, "到期：Economy 還沒通知也立刻 paused，並推給本人")
ents.watch_ext = { permanent = 0, rentals = { { id = "o1", state = "active", paidUntil = F.now + 7 * 24 * H } } }
listener("dave", "watch_ext", { ok = true, entitlement = ents.watch_ext })
tick(1000, 500)
check(API.getWatchModuleState(dave, "scan") == "active", "自動續租扣到款的通知：恢復 active")
MinidoracatEconomy = nil

F.print("情境十二：充電 → 發動的車上充電並推給本人、熄火停充；有電的室內充電不碰發電機；預設不開放；取出的電池不超過裝入時的電量")
local gail = F.player("gail", 0)
local gw = F.item(F.LEFT)
gail.inv:AddItem(gw)
F.action(ISWearClothing, gail, gw):complete()
W.setCharge(gw, 0.5)
gail.vehicle = F.vehicle(true)
tick(2000, 500)
local gc = W.charge(gw)
tick(60000, 500)
check(W.charge(gw) < gc, "預設不開放：發動的車上照樣扣電")
SandboxVars.MinidoracatWatch.ChargeCar = true
F.reset()
tick(1000, 500)
gc = W.charge(gw)
tick(60000, 500)
local pushed
for _, c in ipairs(F.serverCmds) do if c.command == W.CMD_CHARGE then pushed = c end end
check(near(W.charge(gw) - gc, 60000 / (6 * H), 1e-6) and pushed and pushed.player == gail and pushed.args.kind == "car",
    "車上：一分鐘充 1/360、推 kind=car 給本人")
check(W.chargeState(gail) == "car", "伺服器的 chargeState＝car")
gail.vehicle.running = false
tick(2000, 500)
gc = W.charge(gw)
tick(60000, 500)
check(W.charge(gw) < gc and W.chargeState(gail) == nil, "熄火：停充、恢復扣電")
gail.vehicle = nil
local fuel = { fuel = 3 }
gail.square = F.square({}, fuel, false)
SandboxVars.MinidoracatWatch.ChargeHouse = true
tick(2000, 500)
gc = W.charge(gw)
tick(60000, 500)
check(near(W.charge(gw) - gc, 60000 / (12 * H), 1e-6) and fuel.fuel == 3, "發電機供電的室內：12 小時速率、燃料不變")
local capped, charged = gw:getModData()[W.CAP_KEY], W.charge(gw)
F.reset()
command(gail, { watchId = gw:getID(), install = false })
local outBat = F.added[1]
check(capped and capped < charged and W.charge(gw) == nil and outBat
    and outBat:getCurrentUses() * F.BATTERY_DELTA <= capped + 1e-12,
    "取出電池：不超過第一次充電前的電量（充進錶的電不跟著電池走）")
SandboxVars.MinidoracatWatch.ChargeCar, SandboxVars.MinidoracatWatch.ChargeHouse = nil, nil

F.print("情境十三：管理員設定（Phase 4）→ 管理員讀到設定、改第三方模組耗電並寫檔、廣播清單；一般玩家偽造指令被拒；舊版本被擋")
local files = {}
function getFileReader(path)
    local text = files[path]
    if text == nil then return nil end
    local i, lines = 0, {}
    for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
function cacheFileExists(path) return files[path] ~= nil end
function getFileWriter(path, create, append)
    local buf = {}
    return { write = function(_, s) buf[#buf + 1] = s end,
        close = function() files[path] = ((append and files[path]) or "") .. table.concat(buf) end }
end
function getServerName() return "smoke" end
Capability = { SandboxOptions = "SandboxOptions" }
F.load("server/MinidoracatWatch_Admin.lua")
local boss, eve = F.player("boss"), F.player("eve")
getmetatable(boss).getRole = function(self) return self.role end
boss.role = { hasCapability = function(_, c) return c == Capability.SandboxOptions end }
local function adminCmd(player, cmd, args)
    F.reset()
    F.now = F.now + 1000
    F.fire("OnClientCommand", W.MODULE, cmd, player, args)
    return F.serverCmds
end
local out = adminCmd(boss, W.CMD_ADMIN_GET, {})
local st = out[1] and out[1].args
check(out[1] and out[1].command == W.CMD_ADMIN_STATE and #st.zombieDrops == 13, "管理員讀到設定與預設掉落規則")
local args = { expected = st.rev, reason = "smoke", changes = { "weather +40%" }, lists = { moduleDrains = { weather = 40 } } }
out = adminCmd(eve, W.CMD_ADMIN_SET, args)
check(out[1].args.code == "denied" and W.Config.get("moduleDrains").weather == nil, "一般玩家偽造 adminSet：拒絕、設定不變")
out = adminCmd(boss, W.CMD_ADMIN_SET, args)
local listed = false
for _, c in ipairs(out) do
    if c.command == W.CMD_LISTS and c.broadcast and c.args.moduleDrains.weather == 40 then listed = true end
end
check(out[#out].args.ok == true and W.Config.get("moduleDrains").weather == 40 and listed,
    "管理員套用：寫進設定檔並廣播清單")
out = adminCmd(boss, W.CMD_ADMIN_SET, args)
check(out[1].args.code == "conflict", "同一個舊版本再送一次：衝突，不覆蓋")

F.print("情境十四：負重核心與節能核心（2026-10-14）→ 負重核心只進自己的負重槽；伺服器每秒提高負重基數並推給本人、沒電回到原值；節能核心退回耐力消耗")
local SBW = SandboxVars.MinidoracatWatch
SBW.SlotWt2, SBW.SlotCore = 1, 1
local kim = F.player("kim", 0)
local kw = F.item(F.RIGHT)
kim.inv:AddItem(kw)
F.action(ISWearClothing, kim, kw):complete()
kim.inv:AddItem(F.item("Base.Screwdriver"))
local core2 = F.item("MinidoracatWatch.Module_Weight2")
kim.inv:AddItem(core2)
tick(2000, 500)
F.reset()
send(kim, W.CMD_MODULE, { watchId = kw:getID(), slotId = "core", install = true, itemId = core2:getID() })
check(W.slotRecord(kw, "core") == nil and core2.container == kim.inv and fails(kim) == 1, "負重核心送進核心槽：拒絕、物品不動")
send(kim, W.CMD_MODULE, { watchId = kw:getID(), slotId = "wt2", install = true, itemId = core2:getID() })
check(W.slotRecord(kw, "wt2") and W.slotRecord(kw, "wt2").id == "weight2" and core2.container == nil, "負重核心 II 裝進負重槽 II")
F.reset()
tick(2000, 500)
check(kim:getMaxWeightBase() == 10 and #F.damages == 1 and F.damages[1] == kim, "伺服器：負重基數 8→10（+2 格），推給本人一次")
W.setCharge(kw, 0)
tick(2000, 500)
check(kim:getMaxWeightBase() == 8, "沒電：基數回到原值")
W.setCharge(kw, 1)
local eco = F.item("MinidoracatWatch.Module_Eco")
kim.inv:AddItem(eco)
send(kim, W.CMD_MODULE, { watchId = kw:getID(), slotId = "core", install = true, itemId = eco:getID() })
tick(2000, 500)
check(kim:getMaxWeightBase() == 10, "換電池：加成回來")
local kst = kim:getStats()
local spent = kst:get(CharacterStat.ENDURANCE) - 0.2
kst:set(CharacterStat.ENDURANCE, spent)
tick(1000, 500)
check(near(kst:get(CharacterStat.ENDURANCE), spent + 0.05), "節能核心：伺服器退回 25% 的耐力消耗")
SBW.SlotWt2, SBW.SlotCore = nil, nil

F.print("情境十五：取得方式總覽（2026-10-15）→ 管理員改逐項倍率：寫檔、廣播；推給玩家的清單照開放程度裁切"
    .. "（2 沒有機率、3 才有、1 沒有殭屍規則）；開放程度一改，下一次輪詢就重送")
F.load("server/MinidoracatWatch_Loot.lua")
local SBG = SandboxVars.MinidoracatWatch
local ECO = "MinidoracatWatch.Module_Eco"
local function listsOf(cmds)
    for _, c in ipairs(cmds) do if c.command == W.CMD_LISTS and c.broadcast then return c.args end end
    return nil
end
local gst = adminCmd(boss, W.CMD_ADMIN_GET, {})[1].args
out = adminCmd(boss, W.CMD_ADMIN_SET, { expected = gst.rev, reason = "smoke", changes = { "eco x4" },
    lists = { lootItems = { [ECO] = 4 } } })
local l2 = listsOf(out)
local leaked = false
for _, d in ipairs(l2 and l2.drops or {}) do if d.chance ~= nil then leaked = true end end
check(out[#out].args.ok == true and W.Config.get("lootItems")[ECO] == 4 and l2 and #l2.drops > 0 and not leaked
    and l2.lootItems[ECO] == nil and l2.dropCap == nil, "開放程度 2（預設）：寫檔並廣播；清單有殭屍類型，沒有機率、倍率與每隻上限")
out = adminCmd(eve, W.CMD_LISTS_REQ, {})
check(out[1] and out[1].player == eve and out[1].args.drops[1].chance == nil, "一般玩家補要清單：一樣沒有機率")
SBG.AcquireGuide = 3
F.reset()
tick(2500, 500)
local l3 = listsOf(F.serverCmds)
check(l3 and l3.drops[1].chance ~= nil and l3.lootItems[ECO] == 4 and l3.dropCap == 1,
    "改成 3：下一次輪詢就重送，這次帶機率、倍率與每隻上限")
SBG.AcquireGuide = 1
F.reset()
tick(2500, 500)
local l1 = listsOf(F.serverCmds)
check(l1 and l1.drops == nil and next(l1.lootItems) == nil, "改成 1：重送，殭屍規則與倍率都不送")
SBG.AcquireGuide = nil
adminCmd(boss, W.CMD_ADMIN_SET, { expected = W.Config.revision, reason = "smoke", changes = { "reset" }, lists = { lootItems = {} } })

F.print("情境十六：單人設定（2026-10-22）→ 單人新存檔第一次載入時，還是多人預設值的項目改成單人值："
    .. "沒戴錶也能開小地圖、擴充槽與負重槽免費開放、不掉解鎖卡；專用伺服器與玩過地圖手錶的存檔不動")
local SBS = SandboxVars.MinidoracatWatch
local savedSolo = {}
for _, e in ipairs(W.SOLO_PROFILE) do savedSolo[e.key] = SBS[e.key]; SBS[e.key] = e.mp end
-- 原生沙盒替身：值就是 SandboxVars（單機 set＋toLua 之後兩邊相同）；單機的設定資料夾要存檔名
getSandboxOptions = function()
    return {
        getOptionByName = function(_, n)
            local k = n:match("^MinidoracatWatch%.(.+)$")
            if k == nil or SBS[k] == nil then return nil end
            return { getValue = function() return SBS[k] end }
        end,
        set = function(_, n, v) SBS[n:match("^MinidoracatWatch%.(.+)$")] = v end,
        toLua = function() end,
    }
end
getWorld = getWorld or function() return { getWorld = function() return "smoke" end } end
F.fire("OnInitGlobalModData", true)
check(W.minimapRule() == W.RULE_WATCH and W.soloApplied == nil, "專用伺服器（自架 Host 也是）：新世界照樣不改")
F.mode = "sp"
F.fire("OnInitGlobalModData", true)
local solo = F.player("solo", 0)
check(W.minimapDecision(W.enabled(), W.minimapRule(), false, nil, false) == true and W.slotValid(solo, W.slotById.ext)
    and W.slotValid(solo, W.slotById.wt1) and not W.lootOn("LootCards") and W.soloApplied ~= nil,
    "單人新存檔：沒戴錶也能開小地圖，擴充槽、負重槽免費開放，不掉解鎖卡")
W.soloApplied = nil
SBS.MinimapRule = 2 -- 玩家之後自己改回「戴錶才能用」
ModData.getOrCreate(W.SEEN_TABLE)
F.fire("OnInitGlobalModData", false)
check(W.minimapRule() == W.RULE_WATCH and W.soloApplied == nil, "重新載入（玩過地圖手錶的存檔）：不再套用，玩家改的留著")
F.mode = "server"
getSandboxOptions = nil
for _, e in ipairs(W.SOLO_PROFILE) do SBS[e.key] = savedSolo[e.key] end

F.print("情境十七：拆解地圖手錶與預裝模組（2026-12-05，issue #1）→ 殭屍掉的錶預裝的模組能拆下；"
    .. "拆解配方的 OnCreate 把錶上的模組與電池退回，模組總數守恆")
F.load("shared/MinidoracatWatch_Recipe.lua")
local dw = corpse.items[1]
local pre = W.slotRecord(dw, "std1")
check(pre and pre.id == "ledger" and W.slotRecord(dw, "std2") == nil,
    "情境十的屍體：錶已預裝一個模組（每一擲都中：裝 1 個、名錄進標準槽 1）")
local dz = F.player("dz", 0)
dz.inv:AddItem(dw)
dz.inv:AddItem(F.item("Base.Screwdriver"))
local gpsMod = dz.inv:AddItem(F.item("MinidoracatWatch.Module_GPS"))
check(W.applyModuleChange(dz, dw:getID(), "std2", true, gpsMod:getID()) == true, "再自己裝一個定位模組")
W.setCharge(dw, 0.5)
dz.inv:DoRemoveItem(dw) -- 引擎先把錶移出容器才呼叫 OnCreate（CraftRecipeData.java:785）
MinidoracatWatch_Recipe.onDismantle({ getAllConsumedItems = function() return F.javaList({ dw }) end }, dz)
local function has(t) return dz.inv:getAllTypeRecurse(t):size() end
local batt = dz.inv:getAllTypeRecurse(W.BATTERY_TYPE)
check(has("MinidoracatWatch.Module_Ledger") == 1 and has("MinidoracatWatch.Module_GPS") == 1 and batt:size() == 1
    and batt:get(0):getCurrentUses() == W.batteryUses(0.5, F.BATTERY_DELTA, 142) and W.slotsOf(dw) == nil,
    "拆解：預裝的與自己裝的模組都退回、半格電退一顆同電量的電池、錶上沒有紀錄")

F.print()
if F.failures > 0 then
    F.print(F.failures .. " 項失敗")
    os.exit(1)
end
F.print("全部通過（" .. F.count .. " 項）")
