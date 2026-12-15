-- 地圖錶模組與槽位（shared）：API 驗證、getWatchModuleState 優先序真值表、getWatchModuleData、安裝／拆下伺服器驗證與模組守恆、
-- 解鎖卡（不能重複使用、帳號鍵、客戶端不能偽造）、耗電倍率（模組、節能核心、槽位失效）、onStateChanged。
-- 用法（repo 根目錄）：lua scripts/test_watch_modules.lua
local F = dofile("scripts/lib_watch_fakes.lua")
local check, near = F.check, F.near
F.mode = "server"
require "MinidoracatWatch"
local W = MinidoracatWatchCore
W.econStatus = "ABSENT"
local API = MinidoracatWatchAPI
local SB = SandboxVars.MinidoracatWatch
local H = 3600000
local MOD = function(name) return "MinidoracatWatch.Module_" .. name end

-- ===== API：版本、內建登記、驗證 =====
check(type(API) == "table" and API.watchApiVersion == 2, "MinidoracatWatchAPI.watchApiVersion = 2")
check(type(API.registerWatchModule) == "function" and type(API.registerWatchSlot) == "function"
    and type(API.getWatchModuleState) == "function" and type(API.getWatchModuleData) == "function", "四個 API 函式")
check(#W.moduleList == 13 and W.modules.ledger and W.modules.eco and W.modules.light and W.modules.weight3,
    "內建 13 個模組（含照明與三階負重核心）")
check(W.modules.mildetect.class == "advanced" and W.modules.relay.class == "core" and W.modules.gps.drain == 25,
    "內建模組的類別與耗電照設計稿")
check(W.modules.weight1.class == "weight1" and W.modules.weight2.drain == 200 and W.modules.weight3.drain == 300
    and W.modules.weight1.item == MOD("Weight1"), "負重核心：類別＝階、耗電預設 +100／200／300%")
check(#W.slotList == 9 and W.slotById.adv.accepts.advanced and not W.slotById.ext.accepts.advanced
    and W.slotById.core.accepts.core, "內建 9 個槽位，可裝類別照 ACCEPTS")
check(W.slotById.wt1.accepts.weight1 and not W.slotById.wt1.accepts.weight2 and not W.slotById.wt2.accepts.core
    and not W.slotById.core.accepts.weight3 and W.slotById.wt3.group == "weight" and W.slotById.core.group == nil,
    "負重槽一階一格、只收同一階；核心槽不收負重核心")

local function rejects(fn, def, label)
    F.reset()
    local ok = fn(def)
    check(ok == false and #F.logs == 1, "拒收並 log 一次：" .. label)
end
local good = { id = "weather", name = "IGUI_X_Weather", class = "standard", drain = 15, item = "MyWeather.WeatherModule" }
local function with(k, v)
    local t = {}
    for kk, vv in pairs(good) do t[kk] = vv end
    t[k] = v
    return t
end
rejects(API.registerWatchModule, nil, "def 不是 table")
rejects(API.registerWatchModule, with("id", ""), "空 id")
rejects(API.registerWatchModule, with("id", "bad id"), "id 有空白")
rejects(API.registerWatchModule, with("id", 5), "id 不是字串")
rejects(API.registerWatchModule, with("id", "gps"), "id 和內建重複")
rejects(API.registerWatchModule, with("name", ""), "空 name")
rejects(API.registerWatchModule, with("class", "legendary"), "未知 class")
rejects(API.registerWatchModule, with("class", "weight1"), "第三方不能用負重核心的類別")
rejects(API.registerWatchModule, with("drain", 0 / 0), "drain 是 NaN")
rejects(API.registerWatchModule, with("drain", -1), "drain 是負數")
rejects(API.registerWatchModule, with("drain", 1 / 0), "drain 是無限大")
rejects(API.registerWatchModule, with("drain", "15"), "drain 是字串")
rejects(API.registerWatchModule, with("item", "NoModule"), "item 沒有 module 前綴")
rejects(API.registerWatchModule, with("item", MOD("GPS")), "item 已被其他模組使用")
rejects(API.registerWatchModule, with("onStateChanged", "yes"), "onStateChanged 不是函式")
rejects(API.registerWatchModule, with("desc", 5), "desc 不是字串")
rejects(API.registerWatchModule, with("desc", ""), "空 desc")
check(W.modules.weather == nil and #W.moduleList == 13, "拒收的 def 沒有留下任何登記")
local calls = {}
local def = with("onStateChanged", function(p, s, old) calls[#calls + 1] = { s = s, old = old } end)
def.desc = "IGUI_X_WeatherDesc"
check(API.registerWatchModule(def) == true and W.modules.weather.desc == "IGUI_X_WeatherDesc", "合法的第三方模組登記成功（帶 desc）")
def.drain = 999
check(W.modules.weather.drain == 15, "登記時複製欄位，呼叫端之後改 def 不影響")
rejects(API.registerWatchModule, with("item", "MyWeather.Other"), "重複 id（第二次登記）")

local slotGood = { id = "forecast", name = "IGUI_X_Slot", accepts = { "standard" }, price = { rent = 80, days = 7, buy = 600 } }
local function slotWith(k, v)
    local t = {}
    for kk, vv in pairs(slotGood) do t[kk] = vv end
    t[k] = v
    return t
end
rejects(API.registerWatchSlot, slotWith("id", "ext"), "槽位 id 和內建重複")
rejects(API.registerWatchSlot, slotWith("accepts", {}), "accepts 空的")
rejects(API.registerWatchSlot, slotWith("accepts", { "standard", "mythic" }), "accepts 有未知類別")
rejects(API.registerWatchSlot, slotWith("accepts", { "weight2" }), "第三方槽位不能收負重核心")
rejects(API.registerWatchSlot, slotWith("accepts", "standard"), "accepts 不是陣列")
rejects(API.registerWatchSlot, slotWith("price", nil), "沒有 price")
rejects(API.registerWatchSlot, slotWith("price", { rent = -1, days = 7, buy = 0 }), "price 負數")
rejects(API.registerWatchSlot, slotWith("price", { rent = 1, days = 0, buy = 0 }), "price 天數 0")
rejects(API.registerWatchSlot, slotWith("name", nil), "槽位沒有 name")
check(API.registerWatchSlot(slotGood) == true and W.slotById.forecast.tier == "addon"
    and W.slotList[10] == W.slotById.forecast, "第三方槽位登記在內建之後")
rejects(API.registerWatchSlot, slotGood, "重複的槽位 id")
for i = 1, 5 do API.registerWatchSlot(slotWith("id", "extra" .. i)) end
rejects(API.registerWatchSlot, slotWith("id", "extra6"), "超過 6 個第三方槽位")
-- 後面的測試只要一個第三方槽位：移除多出來的（登記表是內部資料，測試直接整理）
for i = #W.slotList, 11, -1 do W.slotById[W.slotList[i].id] = nil; W.slotList[i] = nil end

-- ===== 共用場景 =====
F.reset()
local alice = F.player("alice", 0)
local function give(p, t) local it = F.item(t); p.inv:AddItem(it); return it end
local watch = give(alice, F.RIGHT)
F.wear(alice, watch)
local screwdriver = give(alice, "Base.Screwdriver")
local function install(p, w, slotId, item) return W.applyModuleChange(p, w:getID(), slotId, true, item:getID()) end
local function remove(p, w, slotId) return W.applyModuleChange(p, w:getID(), slotId, false) end

-- ===== 安裝／拆下：happy path、modData 往返 =====
local ledger = give(alice, MOD("Ledger"))
ledger:getModData().serial = "C-1"
ledger:getModData().nested = { a = 1, b = { "x" } }
F.reset()
check(install(alice, watch, "std1", ledger) == true, "安裝名錄到標準槽 1")
check(ledger.container == nil and F.removed[1] == ledger, "模組物品離開背包並送移除封包")
local rec = W.slotRecord(watch, "std1")
check(rec and rec.id == "ledger" and rec.item == MOD("Ledger") and rec.md.serial == "C-1" and rec.md.nested.b[1] == "x",
    "紀錄進錶的 modData（含模組物品 modData 的複本）")
check(#F.synced == 1 and F.synced[1].item == watch, "同步錶的 modData")
F.reset()
check(remove(alice, watch, "std1") == true, "拆下")
local back = alice.inv:getAllTypeRecurse(MOD("Ledger"))
check(back:size() == 1 and back:get(0) ~= ledger and back:get(0):getModData().serial == "C-1"
    and back:get(0):getModData().nested.a == 1, "拆下：以同類型建回物品，modData 還原")
check(W.slotRecord(watch, "std1") == nil and F.added[1] == back:get(0) and #F.synced == 1, "槽位清空、送新增封包、同步錶")
ledger = back:get(0)

-- ===== 反例：每一條都不得動到任何東西，總數守恆 =====
local bob = F.player("bob", 1)
local bobWatch = give(bob, F.LEFT)
local bobModule = give(bob, MOD("Ledger"))
give(bob, "Base.Screwdriver")
local gps = give(alice, MOD("GPS"))
local mil = give(alice, MOD("MilDetect"))
local relay = give(alice, MOD("Relay"))
local battery = give(alice, "Base.Battery")
install(alice, watch, "std2", gps)

-- 世界上所有模組（背包裡的物品＋所有錶上的紀錄）
local function moduleCount()
    local n = 0
    local function walk(c)
        for _, it in ipairs(c.items) do
            if W.moduleByItem[it.fullType] then n = n + 1 end
            if W.isWatch(it) and W.slotsOf(it) then
                for _ in pairs(W.slotsOf(it)) do n = n + 1 end
            end
            if it.bag then walk(it.bag) end
        end
    end
    for _, p in ipairs(F.players) do walk(p.inv) end
    return n
end
local function snapshot()
    local s = {}
    for _, p in ipairs(F.players) do
        for _, it in ipairs(p.inv.items) do s[#s + 1] = tostring(it.id) end
    end
    for _, w in ipairs({ watch, bobWatch }) do
        for k, v in pairs(W.slotsOf(w) or {}) do s[#s + 1] = w.id .. ":" .. k .. "=" .. v.id end
    end
    table.sort(s)
    return table.concat(s, ",")
end
local total = moduleCount()
local function untouched(label, expectReason, ...)
    F.reset()
    local before = snapshot()
    local ok, reason = W.applyModuleChange(...)
    check(ok == false and snapshot() == before and moduleCount() == total and #F.synced == 0 and #F.added == 0
        and #F.removed == 0 and (expectReason == nil or reason == expectReason), label .. "（reason=" .. tostring(reason) .. "）")
end
local wid = watch:getID()
untouched("別人的錶", W.FAIL_MODULE, alice, bobWatch:getID(), "std3", true, ledger:getID())
untouched("別人的模組", W.FAIL_MODULE, alice, wid, "std3", true, bobModule:getID())
untouched("地上的模組（不在任何人背包）", W.FAIL_MODULE, alice, wid, "std3", true, F.item(MOD("Scan")):getID())
untouched("拿電池當模組", W.FAIL_MODULE, alice, wid, "std3", true, battery:getID())
untouched("拿錶當模組", W.FAIL_MODULE, alice, wid, "std3", true, wid)
untouched("watchId 指向模組", W.FAIL_MODULE, alice, ledger:getID(), "std3", true, ledger:getID())
untouched("未知槽位", W.FAIL_MODULE, alice, wid, "std9", true, ledger:getID())
untouched("槽位 id 不是字串", W.FAIL_MODULE, alice, wid, 1, true, ledger:getID())
untouched("非整數 watchId", W.FAIL_MODULE, alice, wid + 0.5, "std3", true, ledger:getID())
untouched("非整數 itemId", W.FAIL_MODULE, alice, wid, "std3", true, ledger:getID() + 0.25)
untouched("NaN id", W.FAIL_MODULE, alice, 0 / 0, "std3", true, ledger:getID())
untouched("無限大 id", W.FAIL_MODULE, alice, wid, "std3", true, 1 / 0)
untouched("字串 id", W.FAIL_MODULE, alice, tostring(wid), "std3", true, ledger:getID())
untouched("install 不是布林", W.FAIL_MODULE, alice, wid, "std3", "yes", ledger:getID())
untouched("槽位已滿", W.FAIL_SLOT_FULL, alice, wid, "std2", true, ledger:getID())
untouched("進階模組裝標準槽", W.FAIL_CLASS, alice, wid, "std3", true, mil:getID())
untouched("核心模組裝標準槽", W.FAIL_CLASS, alice, wid, "std3", true, relay:getID())
untouched("拆空槽", W.FAIL_SLOT_EMPTY, alice, wid, "std3", false)
SB.SlotExt = 2
untouched("解鎖卡模式、沒用卡：擴充槽無效", W.FAIL_SLOT_INVALID, alice, wid, "ext", true, ledger:getID())
SB.SlotExt = 4
untouched("不開放的擴充槽", W.FAIL_SLOT_INVALID, alice, wid, "ext", true, ledger:getID())
SB.SlotExt = 3
untouched("經濟系統（Phase 6 前當解鎖卡）、沒用卡", W.FAIL_SLOT_INVALID, alice, wid, "ext", true, ledger:getID())
SB.SlotCore = 1
alice.inv:DoRemoveItem(screwdriver)
untouched("沒有螺絲起子", W.FAIL_SCREWDRIVER, alice, wid, "std3", true, ledger:getID())
untouched("沒有螺絲起子也不能拆", W.FAIL_SCREWDRIVER, alice, wid, "std2", false)
local broken = give(alice, "Base.Screwdriver")
broken.broken = true
untouched("壞掉的螺絲起子不算", W.FAIL_SCREWDRIVER, alice, wid, "std3", true, ledger:getID())
alice.inv:DoRemoveItem(broken)
local bag = F.bag(alice.inv)
bag:AddItem(screwdriver)
check(install(alice, watch, "core", relay) == true, "袋子裡的螺絲起子也算；核心模組裝核心槽（核心槽免費時）")
check(remove(alice, watch, "core") == true, "核心槽拆下")
relay = alice.inv:getAllTypeRecurse(MOD("Relay")):get(0)
SB.SlotCore = 3
SB.NeedScrewdriver = false
bag:DoRemoveItem(screwdriver)
check(install(alice, watch, "std3", ledger) == true, "沙盒關掉螺絲起子：不需要工具")
check(remove(alice, watch, "std3") == true, "沙盒關掉螺絲起子：拆下也不需要")
ledger = alice.inv:getAllTypeRecurse(MOD("Ledger")):get(0)
SB.NeedScrewdriver = true
alice.inv:AddItem(screwdriver)
alice.dead = true
untouched("死掉的玩家", W.FAIL_MODULE, alice, wid, "std3", true, ledger:getID())
alice.dead = nil
untouched("沒有玩家", W.FAIL_MODULE, nil, wid, "std3", true, ledger:getID())
F.mode = "client"
untouched("MP 客戶端不能直接改", W.FAIL_MODULE, alice, wid, "std3", true, ledger:getID())
F.mode = "server"
-- 錶上的紀錄被改成別的物品類型：拆不出那個物品（只建回已登記的模組類型）
watch:getModData()[W.SLOTS_KEY].std3 = { id = "ledger", item = "Base.Katana" }
total = moduleCount()
untouched("紀錄被改成其他物品：拆不出來", W.FAIL_MODULE, alice, wid, "std3", false)
check(alice.inv:getAllTypeRecurse("Base.Katana"):size() == 0, "沒有憑空變出物品")
watch:getModData()[W.SLOTS_KEY].std3 = nil
total = moduleCount()
-- 提供模組的 MOD 被移除（物品類型不存在）：拆不下來，模組留在錶上、不被吃掉
F.missingTypes[MOD("GPS")] = true
untouched("模組物品類型不存在：留在錶上", W.FAIL_MODULE, alice, wid, "std2", false)
check(W.slotRecord(watch, "std2") ~= nil, "紀錄還在")
F.missingTypes[MOD("GPS")] = nil
-- 物品模組整個不在時，引擎找物品退到 Base 的同名物品（ScriptManager.java:1384-1395）：類型對不上就不拆，模組留在錶上
local realInstance = instanceItem
instanceItem = function(t) return t == MOD("GPS") and F.item("Base.GPS") or realInstance(t) end
untouched("建出來的類型和紀錄不同（退到 Base 的同名物品）：留在錶上", W.FAIL_MODULE, alice, wid, "std2", false)
check(alice.inv:getAllTypeRecurse("Base.GPS"):size() == 0, "沒有給出替代物品")
instanceItem = realInstance

-- 隨機序列：合法與不合法的指令混著跑，模組總數永遠守恆
math.randomseed(42)
local items = { ledger, mil, relay }
local slots = { "std1", "std2", "std3", "ext", "adv", "core", "forecast", "bogus" }
local conserved, applied = true, 0
for _ = 1, 400 do
    local inst = math.random() < 0.5
    local it = alice.inv:getAllTypeRecurse(MOD(({ "Ledger", "MilDetect", "Relay", "GPS" })[math.random(4)])):get(0)
        or items[math.random(#items)]
    SB.SlotAdv = math.random(4)
    if W.applyModuleChange(alice, wid, slots[math.random(#slots)], inst, it:getID()) then applied = applied + 1 end
    if moduleCount() ~= total then conserved = false end
end
SB.SlotAdv = 3
check(conserved and applied >= 40, "400 次隨機安裝／拆下（成功 " .. applied .. " 次）：模組總數守恆（" .. total .. "）")

-- ===== 解鎖卡 =====
F.reset()
SB.SlotExt = 2
local card = give(alice, "MinidoracatWatch.UnlockCard_Ext")
local cardAdv = give(alice, "MinidoracatWatch.UnlockCard_Adv")
local ext = W.slotById.ext
check(W.slotValid(alice, ext) == false, "解鎖卡模式：沒用卡前擴充槽無效")
local r1, r2 = W.applyUnlock(alice, "ext", cardAdv:getID())
check(r1 == false and cardAdv.container == alice.inv, "卡種不對：拒絕、卡不被吃")
r1 = W.applyUnlock(alice, "ext", give(bob, "MinidoracatWatch.UnlockCard_Ext"):getID())
check(r1 == false, "別人的卡：拒絕")
F.reset()
check(W.applyUnlock(alice, "ext", card:getID()) == true, "用擴充槽解鎖卡")
check(card.container == nil and F.removed[1] == card, "卡用掉（移除封包）")
check(W.slotValid(alice, ext) == true, "擴充槽有效")
check(F.globalModData[W.UNLOCK_TABLE].alice and F.globalModData[W.UNLOCK_TABLE].alice.n.ext == true,
    "紀錄在伺服器全域 ModData，鍵＝登入名、多人鍵 n")
local push = F.serverCmds[1]
check(push and push.player == alice and push.command == W.CMD_UNLOCKS and push.args.to == "alice"
    and push.args.slots.ext == true, "變更時把自己的解鎖狀態送給客戶端")
local card2 = give(alice, "MinidoracatWatch.UnlockCard_Ext")
r1, r2 = W.applyUnlock(alice, "ext", card2:getID())
check(r1 == false and r2 == W.FAIL_UNLOCKED and card2.container == alice.inv, "已開啟：第二張卡被拒、不被吃（不能重複使用）")
SB.SlotExt = 1
check(W.applyUnlock(alice, "forecast", card2:getID()) == false and card2.container == alice.inv, "免費槽位：不收卡")
SB.SlotExt = 4
check(W.slotValid(alice, ext) == false and W.applyUnlock(alice, "ext", card2:getID()) == false,
    "不開放：已解鎖也無效、不收卡")
SB.SlotExt = 2
check(W.applyUnlock(alice, "std1", card2:getID()) == false, "標準槽不用卡")
check(W.applyUnlock(alice, "nope", card2:getID()) == false, "未知槽位")
check(W.applyUnlock(alice, "adv", card2:getID() + 0.5) == false, "非整數 cardId")
SB.SlotAddon = 2
check(W.applyUnlock(alice, "forecast", card2:getID()) == true, "其他 MOD 的槽位用擴充槽解鎖卡")
SB.SlotAddon = 1
-- 多人名額只認主玩家的原登入名。
local alice1 = F.player("alice", 1)
alice1.inv:AddItem(F.item("MinidoracatWatch.UnlockCard_Adv"))
check(W.slotValid(alice1, ext) == false and W.account(alice1) == nil, "分割畫面第 2 位玩家取名 alice：讀不到 alice 的名額")
local r3, r4 = W.applyUnlock(alice1, "adv", alice1.inv:getAllTypeRecurse("MinidoracatWatch.UnlockCard_Adv"):get(0):getID())
check(r3 == false and r4 == W.FAIL_UNLOCK_ACCOUNT and alice1.inv:getAllTypeRecurse("MinidoracatWatch.UnlockCard_Adv"):size() == 1,
    "身分無法驗證：不能用卡、卡不被吃")
F.reset()
W.pushUnlocks(alice1)
check(F.serverCmds[1] and next(F.serverCmds[1].args.slots) == nil, "身分無法驗證：推播空表")
check(W.account(F.player("", 0)) == nil, "空名字：無法驗證")
do
    check(not W.account(F.player(" \t ", 0)), "空白登入名無效")
    local animal = F.player("alice", 0)
    animal._class = "IsoAnimal"
    check(not W.account(animal), "動物不能當玩家帳號")
    local first = F.player("Alice", 0)
    check(W.account(first) == "Alice" and not W.slotValid(first, ext), "大小寫不同不是同帳號")
    first.name = "alice"
    local unused = give(first, "MinidoracatWatch.UnlockCard_Adv")
    check(not W.slotValid(first, ext) and not W.applyUnlock(first, "adv", unused:getID()) and unused.container == first.inv,
        "同一玩家物件改名：不讀取新名額也不收卡")
    first.name = "Alice"
    check(not W.account(first), "改回原名也需新物件")
    first.dead = true
    W.pruneStateCallbacks({})
    check(not W.account(first), "死亡但仍已登記的物件跨過耗電清理後仍拒絕")
    local id = first.onlineId
    first.onlineId = -1
    local back = F.player("alice", 0)
    back.onlineId = id
    check(W.slotValid(back, ext), "新物件沿用同座位與 online ID：只看這次登入名")
    check(W.account(F.player(" Alice ", 0)) == " Alice ", "非空白原名不裁切")
    check(W.seenKey(alice1) == "alice|1", "多人副座位保留獨立的離線耗電時鐘")
end
do
    local players = F.players
    F.players = {}
    local real, entering = F.player("Bob", 0), F.player("Bob", 0)
    real.onlineId, entering.onlineId = 1, 1
    F.globalModData[W.UNLOCK_TABLE].Bob = { n = { ext = true } }
    local w = give(entering, F.RIGHT)
    F.wear(entering, w)
    w:getModData()[W.KEY] = 1
    w:getModData()[W.SLOTS_KEY] = { ext = { id = "gps", item = MOD("GPS"), md = {} } }
    check(W.slotValid(real, ext) and API.getWatchModuleState(entering, "gps") ~= "active"
        and not W.account(entering), "真 Bob 可用，建角中的同名同 ID 物件不能取得名額")
    entering.name, entering.onlineId = "alice", 2
    check(W.account(entering) == "alice" and API.getWatchModuleState(entering, "gps") == "active",
        "正式登記後採用原登入名，同一 tick 清除暫時物件快取")
    entering.name = "Bob"
    check(API.getWatchModuleState(entering, "gps") ~= "active", "已登記後再改名即使同一 tick 也不沿用快取")
    F.players = players
end
F.mode = "sp"
check(W.account(alice1) == W.seenKey(alice1), "單機：帳號＝帳號|本機座位（分割畫面各自一份）")
local single = give(alice1, "MinidoracatWatch.UnlockCard_Ext")
check(W.applyUnlock(alice1, "ext", single:getID()) and W.isUnlocked(alice1, "ext"), "單機副座位可開卡")
F.mode = "server"
local sameLabel = F.player("alice|1", 0)
check(not W.isUnlocked(sameLabel, "ext"), "多人同名鍵不讀 sp")
local multiplayer = give(sameLabel, "MinidoracatWatch.UnlockCard_Adv")
check(W.applyUnlock(sameLabel, "adv", multiplayer:getID()), "同名鍵可另存多人卡")
F.mode = "sp"
check(not W.isUnlocked(alice1, "adv") and W.isUnlocked(alice1, "ext"), "單機仍只讀 sp")
F.mode = "server"
-- 換戴別支錶也能用
local watch2 = give(alice, F.LEFT)
ledger = give(alice, MOD("Ledger"))
check(install(alice, watch2, "ext", ledger) == true, "換一支錶：擴充槽一樣有效（綁帳號，不綁錶）")
remove(alice, watch2, "ext")
ledger = alice.inv:getAllTypeRecurse(MOD("Ledger")):get(0)
-- 客戶端不能偽造：玩家 modData 被整表覆蓋不影響；MP 客戶端不能直接改；客戶端送的 unlocks 指令伺服器不認
alice.md = { MinidoracatWatchUnlocks = { adv = true } }
check(W.slotValid(alice, W.slotById.adv) == false, "玩家 modData 寫什麼都不算")
F.mode = "client"
check(W.applyUnlock(alice, "adv", give(alice, "MinidoracatWatch.UnlockCard_Adv"):getID()) == false, "MP 客戶端不能直接解鎖")
W.clientUnlocks.alice = { adv = true }
check(W.slotValid(alice, W.slotById.adv) == true, "MP 客戶端只看伺服器送來的那份（顯示用）")
W.clientUnlocks.alice = nil
F.mode = "server"
check(F.globalModData[W.UNLOCK_TABLE].alice.n.adv == nil, "伺服器紀錄沒有被客戶端改到")
-- 經濟系統也接受解鎖卡（Slot<級>Card）：付費或用卡都行；卡開過＝永久有效；沒開這個選項時經濟系統不收卡
W.econStatus = "READY"
local savedPay, savedCfg = W.payValid, W.addonSlotCfg
W.payValid = function() return false end -- 付費這半邊在 test_watch_economy.lua
local savedEcon = W.Econ
W.Econ = { canUseCard = function() return true end }
SB.SlotCore = 3
local core = W.slotById.core
local coreCard = give(alice, "MinidoracatWatch.UnlockCard_Core")
check(W.acceptsCard(core) == false and W.applyUnlock(alice, "core", coreCard:getID()) == false
    and coreCard.container == alice.inv, "經濟系統（預設不收卡）：拒絕、卡不被吃")
SB.SlotCoreCard = true
check(W.acceptsCard(core) == true and W.slotValid(alice, core) == false, "也接受解鎖卡：沒付費也沒用卡前無效")
check(W.applyUnlock(alice, "core", coreCard:getID()) == true and coreCard.container == nil, "也接受解鎖卡：用卡開啟")
check(W.slotValid(alice, core) == true, "用卡開過：經濟系統槽位有效（不看付費）")
SB.SlotCoreCard = nil
check(W.slotValid(alice, core) == true, "關閉收新卡不取消原有永久名額")
SB.SlotCoreCard = true
local paidCard = give(alice, "MinidoracatWatch.UnlockCard_Core")
local r5, r6 = W.applyUnlock(alice, "core", paidCard:getID())
check(r5 == false and r6 == W.FAIL_UNLOCKED and paidCard.container == alice.inv, "已經開著：不再吃卡")
W.addonSlotCfg = (function(orig) return function(id) if id == "forecast" then return { mode = "econ", card = false } end
    return orig(id) end end)(W.addonSlotCfg)
SB.SlotAddonCard = true
check(W.slotCardAlso(W.slotById.forecast) == false, "第三方槽位：逐槽設定的 card 優先於 SlotAddonCard")
SB.SlotAddonCard, SB.SlotCoreCard, SB.SlotCore, W.econStatus = nil, nil, nil, "ABSENT"
W.payValid, W.addonSlotCfg = savedPay, savedCfg
W.Econ = savedEcon

-- ===== 耗電倍率 =====
local w3 = give(alice, F.RIGHT)
check(W.drainFactor(alice, w3) == 1, "沒有模組＝1")
install(alice, w3, "std1", ledger)
install(alice, w3, "std2", alice.inv:getAllTypeRecurse(MOD("GPS")):get(0) or give(alice, MOD("GPS")))
check(near(W.drainFactor(alice, w3), 1.35), "名錄 10% ＋ 定位 25%＝1.35")
SB.DrainGPS = 40
check(near(W.drainFactor(alice, w3), 1.5), "沙盒調整內建模組耗電")
SB.DrainGPS = nil
SB.SlotCore = 1
install(alice, w3, "core", give(alice, MOD("Eco")))
check(near(W.drainFactor(alice, w3), 1.35 / 2), "節能核心：整支錶減半")
SB.SlotCore = 4
check(near(W.drainFactor(alice, w3), 1.35), "核心槽失效：節能核心停用（paused），不再減半")
SB.SlotCore = 1
SB.RuleNav = 4
check(near(W.drainFactor(alice, w3), 1.10 / 2), "功能被關閉（disabled）的模組不耗電")
SB.RuleNav = nil
SB.SlotExt = 1
install(alice, w3, "ext", give(alice, MOD("Scan")))
check(near(W.drainFactor(alice, w3), 1.60 / 2), "擴充槽的掃描模組 +25%")
SB.SlotExt = 4
check(near(W.drainFactor(alice, w3), 1.35 / 2), "擴充槽改成不開放：模組不耗電")
SB.SlotExt = 1
SB.SlotAddon = 1
API.registerWatchModule({ id = "radar", name = "IGUI_X", class = "standard", drain = 30, item = "Other.Radar" })
install(alice, w3, "forecast", give(alice, "Other.Radar"))
check(near(W.drainFactor(alice, w3), 1.90 / 2), "第三方模組用它自己的建議耗電")
-- 伺服器扣電整合：一分鐘、倍率 0.95
F.players = { alice }
alice.worn = {}
F.wear(alice, w3)
W.setCharge(w3, 1)
local function run(ms, step)
    local t = 0
    while t < ms do F.now = F.now + step; t = t + step; W.onTick() end
end
W.onTick()
run(60000, 100)
local per = 1 / (72 * H)
check(near((1 - W.charge(w3)) / per, 60000 * 0.95, 1200), "伺服器扣電套用模組倍率（"
    .. math.floor((1 - W.charge(w3)) / per) .. " ms 當量）")

-- ===== 提供槽位的 MOD 被移除（孤立槽位）：槽位與權益凍結、模組停用不耗電、隨時能拆 =====
-- 登記表是內部資料：測試直接拿掉／放回，模擬 MOD 移除與裝回
local function dropSlot(id)
    for i = #W.slotList, 1, -1 do if W.slotList[i].id == id then table.remove(W.slotList, i) end end
    local s = W.slotById[id]
    W.slotById[id] = nil
    W.invalidate()
    return s
end
local function reregister(s)
    W.slotList[#W.slotList + 1] = s
    W.slotById[s.id] = s
    W.invalidate()
end
check(API.getWatchModuleState(alice, "radar") == "active", "孤立前：第三方槽位裡的模組 active")
local forecast = dropSlot("forecast")
local orphans = W.orphanSlots and W.orphanSlots(w3) or {}
check(#orphans == 1 and orphans[1].id == "forecast" and orphans[1].orphan == true, "錶上列得出孤立槽位")
check(orphans[1] and W.slotValid(alice, orphans[1]) == false, "孤立槽位一律無效（就算原本是免費或已解鎖）")
check(API.getWatchModuleState(alice, "radar") == "paused", "孤立槽位裡的模組 paused")
check(near(W.drainFactor(alice, w3), 1.60 / 2), "孤立槽位裡的模組不耗電")
local spareRadar = give(alice, "Other.Radar")
local okI = W.applyModuleChange(alice, w3:getID(), "forecast", true, spareRadar:getID())
check(okI == false and spareRadar.container == alice.inv, "不能裝進孤立槽位")
local okBad, rBad = W.applyModuleChange(alice, w3:getID(), "bad id!", false)
check(okBad == false and rBad == W.FAIL_MODULE, "格式不對的槽位 id 一律拒絕")
local okNone, rNone = W.applyModuleChange(alice, w3:getID(), "ghost", false)
check(okNone == false and rNone == W.FAIL_SLOT_EMPTY, "錶上沒有紀錄的未知槽位：拆不出東西")
w3:getModData()[W.SLOTS_KEY].forecast.md = { tag = "R1" }
local radarsBefore = alice.inv:getAllTypeRecurse("Other.Radar"):size()
F.reset()
check(remove(alice, w3, "forecast") == true, "孤立槽位裡的模組可以拆下")
local radars = alice.inv:getAllTypeRecurse("Other.Radar")
check(radars:size() == radarsBefore + 1 and W.slotRecord(w3, "forecast") == nil and #F.synced == 1,
    "拆下：物品回背包、紀錄清掉、同步錶")
local restored = false
for i = 0, radars:size() - 1 do
    local it = radars:get(i)
    if it:hasModData() and it:getModData().tag == "R1" then restored = true end
end
check(restored, "拆下的物品還原 modData")
check(#(W.orphanSlots and W.orphanSlots(w3) or { 0 }) == 0, "拆空之後不再列出")
reregister(forecast)
SB.SlotAddon = 2
check(W.slotValid(alice, forecast), "MOD 裝回：解鎖卡開啟的權益還在（凍結保留）")
check(install(alice, w3, "forecast", radars:get(0)) == true, "MOD 裝回：可以再裝")
dropSlot("forecast")
local radarDef = W.modules.radar
W.modules.radar, W.moduleByItem["Other.Radar"] = nil, nil
W.invalidate()
check(#(W.orphanSlots and W.orphanSlots(w3) or { 0 }) == 0, "模組類型也沒登記：不列出")
local okU = remove(alice, w3, "forecast")
check(okU == false and W.slotRecord(w3, "forecast") ~= nil, "模組類型也沒登記：拆不下來、紀錄留在錶上")
W.modules.radar, W.moduleByItem["Other.Radar"] = radarDef, radarDef
reregister(forecast)
check(API.getWatchModuleState(alice, "radar") == "active", "兩個 MOD 都裝回：恢復運作")
SB.SlotAddon = 1

-- ===== getWatchModuleState 優先序真值表 =====
-- 欄位：Enabled、RulePoi（1 免／2 錶／3 模組／4 關）、戴錶、電量（nil＝沒電池）、名錄在擴充槽、擴充槽有效 → 預期
local st = F.player("tess", 5)
local tw = give(st, F.RIGHT)
give(st, "Base.Screwdriver")
local tc = give(st, MOD("Ledger"))
SB.SlotExt = 1
W.applyModuleChange(st, tw:getID(), "ext", true, tc:getID())
local rows = {
    { false, 4, true, 0.5, true, true, "notRequired" },
    { false, 3, false, 0.5, false, true, "notRequired" },
    { true, 4, true, 0.5, true, true, "disabled" },
    { true, 4, false, 0.5, false, true, "disabled" },
    { true, 3, true, 0.5, true, true, "active" },
    { true, 1, true, 0.5, true, true, "active" },
    { true, 2, true, 0.5, true, true, "active" },
    { true, 1, false, 0.5, false, true, "notRequired" },
    { true, 2, true, 0.5, false, true, "notRequired" },
    { true, 2, true, 0, false, true, "unpowered" },
    { true, 2, false, 0.5, false, true, "missing" },
    { true, 3, true, nil, true, true, "unpowered" },
    { true, 3, true, 0, true, true, "unpowered" },
    { true, 3, true, 0, true, false, "unpowered" },
    { true, 3, true, 0.5, true, false, "paused" },
    { true, 2, true, 0.5, true, false, "notRequired" },
    { true, 3, true, 0.5, false, true, "missing" },
    { true, 3, false, 0.5, true, true, "missing" },
}
local allRows = true
local stash = nil -- 「沒裝」列：紀錄先拿出錶外（放進錶上任何別的鍵都會變成孤立槽位）
for i, r in ipairs(rows) do
    SB.Enabled, SB.RulePoi = r[1], r[2]
    st.worn = {}
    if r[3] then F.wear(st, tw) end
    W.setCharge(tw, r[4] == nil and W.NO_BATTERY or r[4])
    local slotsT = tw:getModData()[W.SLOTS_KEY]
    if r[5] then slotsT.ext = slotsT.ext or stash; stash = nil
    else stash = slotsT.ext or stash; slotsT.ext = nil end
    SB.SlotExt = r[6] and 1 or 4
    W.invalidate()
    local got = API.getWatchModuleState(st, "ledger")
    if got ~= r[7] then
        allRows = false
        check(false, "真值表第 " .. i .. " 列：預期 " .. r[7] .. "，得到 " .. tostring(got))
    end
end
check(allRows, "getWatchModuleState 真值表 " .. #rows .. " 列")
-- 需要電池關閉：沒電、沒電池都不算 unpowered（W.power＝1）
SB.NeedBattery, SB.RulePoi, SB.SlotExt = false, 3, 1
st.worn = {}
F.wear(st, tw)
local slotsT = tw:getModData()[W.SLOTS_KEY]
slotsT.ext = slotsT.ext or stash
W.setCharge(tw, W.NO_BATTERY)
W.invalidate()
check(API.getWatchModuleState(st, "ledger") == "active", "不需要電池：沒裝電池的錶模組照樣 active")
W.setCharge(tw, 0)
W.invalidate()
check(select(1, W.featureDecision(st, "poi")) == true, "不需要電池：沒電也放行功能")
SB.NeedBattery = nil
W.invalidate()
check(API.getWatchModuleState(st, "ledger") == "unpowered", "需要電池（預設）：沒電＝unpowered")
st.worn = {}
W.invalidate()
SB.Enabled, SB.RulePoi, SB.SlotExt = true, nil, 1
check(API.getWatchModuleState(st, "nope") == "missing" and API.getWatchModuleState(nil, "ledger") == "missing",
    "未登記的 id、沒有玩家＝missing")
check(API.getWatchModuleState(st, "radar") == "missing", "第三方模組沒裝＝missing")
SB.Enabled = false
check(API.getWatchModuleState(st, "radar") == "notRequired", "地圖錶系統關閉＝notRequired")
SB.Enabled = true

-- ===== getWatchModuleData（v2）：戴著的錶上模組的 modData；同 id 兩份時優先有效槽位，否則第一份 =====
local mo = F.player("mona", 6)
local mw = give(mo, F.RIGHT)
give(mo, "Base.Screwdriver")
F.wear(mo, mw)
SB.SlotExt, SB.SlotAdv = 1, 1
local rExt, rAdv = give(mo, "Other.Radar"), give(mo, "Other.Radar")
rExt:getModData().serial = "EXT"
rAdv:getModData().serial = "ADV"
check(install(mo, mw, "ext", rExt) == true and install(mo, mw, "adv", rAdv) == true, "（mona：擴充槽、進階槽各裝一個雷達）")
SB.SlotExt = 4 -- 擴充槽在進階槽前面：第一份是 paused 的那份
W.invalidate()
local md = API.getWatchModuleData(mo, "radar")
check(md and md.serial == "ADV" and md == W.slotRecord(mw, "adv").md, "同 id 兩份：回有效槽位那份（錶上紀錄本身）")
SB.SlotAdv = 4
W.invalidate()
md = API.getWatchModuleData(mo, "radar")
check(md and md.serial == "EXT", "兩份都 paused：回第一份")
SB.SlotExt, SB.SlotAdv = 1, 1
W.invalidate()
check(API.getWatchModuleData(mo, "ledger") == nil and API.getWatchModuleData(mo, "nope") == nil
    and API.getWatchModuleData(mo, 5) == nil and API.getWatchModuleData(nil, "radar") == nil,
    "沒裝、未登記的 id、id 不是字串、沒有玩家＝nil")
collectgarbage("collect")
collectgarbage("stop")
local kbD = collectgarbage("count")
for _ = 1, 20000 do API.getWatchModuleData(mo, "radar") end
local grewD = collectgarbage("count") - kbD
collectgarbage("restart")
check(grewD < 1, "getWatchModuleData 20000 次：不配置（" .. string.format("%.2f", grewD) .. " KB）")
mo.worn = {}
W.invalidate()
check(API.getWatchModuleData(mo, "radar") == nil, "沒戴錶＝nil")
SB.SlotAdv = 3

-- 快取：同一秒內連續查詢不翻穿戴清單、不配置
st.worn = {}
F.wear(st, tw)
W.setCharge(tw, 0.5)
W.invalidate()
API.getWatchModuleState(st, "ledger")
local scans = 0
local realWorn = st.getWornItems
st.getWornItems = function(self) scans = scans + 1; return realWorn(self) end
collectgarbage("collect")
collectgarbage("stop")
local kb = collectgarbage("count")
for _ = 1, 20000 do API.getWatchModuleState(st, "ledger") end
local grew = collectgarbage("count") - kb
collectgarbage("restart")
check(scans == 0 and grew < 1, "getWatchModuleState 20000 次：不翻穿戴清單、不配置（" .. string.format("%.2f", grew) .. " KB）")
st.getWornItems = nil

-- ===== onStateChanged（伺服器在扣電迴圈每秒比對）=====
calls = {}
F.players = { st }
local wmod = give(st, "MyWeather.WeatherModule")
run(2000, 500)
check(#calls == 1 and calls[1].s == "missing" and calls[1].old == nil, "第一次看到玩家：通知目前狀態")
run(3000, 500)
check(#calls == 1, "狀態沒變不再呼叫")
W.applyModuleChange(st, tw:getID(), "std1", true, wmod:getID())
run(1500, 500)
check(#calls == 2 and calls[2].s == "active" and calls[2].old == "missing", "裝上後通知 active")
W.modules.weather.onStateChanged = function() error("boom") end
W.applyModuleChange(st, tw:getID(), "std1", false)
F.reset()
run(1500, 500)
W.applyModuleChange(st, tw:getID(), "std1", true, st.inv:getAllTypeRecurse("MyWeather.WeatherModule"):get(0):getID())
run(1500, 500)
local errLogs = 0
for _, l in ipairs(F.logs) do if l:find("onStateChanged", 1, true) then errLogs = errLogs + 1 end end
check(errLogs == 1, "callback 拋錯：只 log 一次、不中斷扣電")

-- ===== 負重槽與負重核心（2026-10-14）：一階一格、只收同一階；解鎖卡照階級；耗電照階、節能減半、整個關閉時不耗電 =====
 F.mode = "server"
 F.reset()
 F.players = {} -- 前一段只留下 onlineId 1 的玩家，不能和新場景共用登記表。
 local wp = F.player("wendy", 0) -- 座位 0：解鎖卡要能驗證帳號（W.account）
local ww = give(wp, F.RIGHT)
F.wear(wp, ww)
give(wp, "Base.Screwdriver")
local wc1, wc2, wc3 = give(wp, MOD("Weight1")), give(wp, MOD("Weight2")), give(wp, MOD("Weight3"))
local wEco = give(wp, MOD("Eco"))
check(W.slotMode(W.slotById.wt1) == "card" and W.BUILTIN.weight2.drainKey == "DrainWeight2" and W.BUILTIN.weight2.feature == nil,
    "預設：負重槽是經濟系統（沒有 Economy 時用解鎖卡）；耗電鍵 DrainWeight1..3、不對應小地圖功能")
SB.SlotWt1, SB.SlotWt2, SB.SlotWt3, SB.SlotCore = 1, 1, 1, 1
local okW, whyW = install(wp, ww, "wt1", wc2)
check(okW == false and whyW == W.FAIL_CLASS and wc2.container == wp.inv, "負重槽 I 不收負重核心 II、物品不動")
okW, whyW = install(wp, ww, "core", wc1)
check(okW == false and whyW == W.FAIL_CLASS, "核心槽不收負重核心")
okW, whyW = install(wp, ww, "wt3", wEco)
check(okW == false and whyW == W.FAIL_CLASS, "負重槽不收節能核心")
check(install(wp, ww, "wt1", wc1) and install(wp, ww, "wt2", wc2) and install(wp, ww, "wt3", wc3),
    "三階各自裝進自己的負重槽")
check(near(W.drainFactor(wp, ww), 7) and API.getWatchModuleState(wp, "weight2") == "active", "耗電 +100＋200＋300%＝7 倍；active")
SB.DrainWeight3 = 0
check(near(W.drainFactor(wp, ww), 4), "沙盒調整負重核心耗電（DrainWeight3＝0）")
SB.DrainWeight3 = nil
install(wp, ww, "core", wEco)
check(near(W.drainFactor(wp, ww), 3.5), "節能核心：負重核心的耗電也減半")
SB.WeightEnabled = false
check(near(W.drainFactor(wp, ww), 0.5) and API.getWatchModuleState(wp, "weight2") == "disabled"
    and API.getWatchModuleState(wp, "eco") == "active", "負重核心整個關閉：不耗電、狀態 disabled，其他模組不受影響")
SB.WeightEnabled = nil
SB.SlotWt2 = 4
W.invalidate()
check(near(W.drainFactor(wp, ww), 2.5) and API.getWatchModuleState(wp, "weight2") == "paused",
    "負重槽 II 不開放：那一顆 paused、不耗電")
check(W.cardType(W.slotById.wt1) == "MinidoracatWatch.UnlockCard_Ext"
    and W.cardType(W.slotById.wt2) == "MinidoracatWatch.UnlockCard_Adv"
    and W.cardType(W.slotById.wt3) == "MinidoracatWatch.UnlockCard_Core", "負重槽 I／II／III 照階級用擴充、進階、核心槽卡")
SB.SlotWt2 = 2
local wrongCard = give(wp, "MinidoracatWatch.UnlockCard_Ext")
check(W.applyUnlock(wp, "wt2", wrongCard:getID()) == false and wrongCard.container == wp.inv, "負重槽 II 不收擴充槽卡、卡不被吃")
check(W.applyUnlock(wp, "wt2", give(wp, "MinidoracatWatch.UnlockCard_Adv"):getID()) == true
    and W.slotValid(wp, W.slotById.wt2) and API.getWatchModuleState(wp, "weight2") == "active", "負重槽 II 用進階槽卡開啟")
SB.SlotWt1, SB.SlotWt2, SB.SlotWt3, SB.SlotCore = nil, nil, nil, nil

-- ===== 拆解地圖手錶（W.salvage，2026-12-05 issue #1）：配方 OnCreate 時錶已被引擎消耗，模組與電池退給玩家 =====
F.mode = "server"
F.reset()
local sp = F.player("sal", 0)
local function salvaged(charge, cap)
    local w = F.item(F.LEFT) -- 已被移出容器：不在任何背包
    if charge then W.setCharge(w, charge) end
    if cap then w:getModData()[W.CAP_KEY] = cap end
    return w
end
local sw = salvaged(0.5, 0.3) -- 裝入時 0.3、後來充到 0.5：退的電池不超過裝入時
sw:getModData()[W.SLOTS_KEY] = { std1 = { id = "ledger", item = MOD("Ledger"), md = { serial = "S-1" } },
    std2 = { id = "gps", item = MOD("GPS") },
    gone = { id = "comm", item = MOD("Comm") } } -- 孤立槽位（提供槽位的 MOD 被移除）裡的模組照樣退
W.salvage(sp, sw)
local function count(t) return sp.inv:getAllTypeRecurse(t):size() end
local led = sp.inv:getAllTypeRecurse(MOD("Ledger"))
check(led:size() == 1 and led:get(0):getModData().serial == "S-1" and count(MOD("GPS")) == 1 and count(MOD("Comm")) == 1,
    "拆解：三個模組（含孤立槽位裡的）都建回背包，modData 還原")
local bats = sp.inv:getAllTypeRecurse(W.BATTERY_TYPE)
check(bats:size() == 1 and bats:get(0):getCurrentUses() == W.batteryUses(0.3, F.BATTERY_DELTA, 142),
    "電池照裝入時的電量退、整數格（擋用錶充電池）")
check(#F.added == 4 and W.slotsOf(sw) == nil and sw:getModData()[W.CAP_KEY] == nil and W.charge(sw) == nil,
    "伺服器每件送新增封包；錶上的模組、電池紀錄清掉")
local n0 = #sp.inv.items
W.salvage(sp, sw)
check(#sp.inv.items == n0, "同一支錶再呼叫一次：不會多給")
W.salvage(sp, salvaged())
check(#sp.inv.items == n0 + 1 and sp.inv.items[#sp.inv.items]:getCurrentUses() == 142, "出廠的錶（沒有電量紀錄＝滿電）：退一顆滿電電池")
W.salvage(sp, salvaged(W.NO_BATTERY))
check(#sp.inv.items == n0 + 1, "沒電池、沒模組：什麼都不給")
local odd = salvaged(W.NO_BATTERY)
odd:getModData()[W.SLOTS_KEY] = { std1 = { id = "ledger", item = "Base.Katana" } }
W.salvage(sp, odd)
check(#sp.inv.items == n0 + 1 and count("Base.Katana") == 0, "紀錄被改成其他物品：不憑空變出物品")
F.mode = "client"
local cw = salvaged(0.5)
cw:getModData()[W.SLOTS_KEY] = { std1 = { id = "ledger", item = MOD("Ledger") } }
W.salvage(sp, cw)
check(#sp.inv.items == n0 + 1 and W.slotRecord(cw, "std1") ~= nil, "MP 客戶端：不動")
F.mode = "server"
W.salvage(sp, F.item("Base.WristWatch_Left_DigitalBlack"))
check(#sp.inv.items == n0 + 1, "不是地圖手錶：不動")

F.finish("test_watch_modules")
