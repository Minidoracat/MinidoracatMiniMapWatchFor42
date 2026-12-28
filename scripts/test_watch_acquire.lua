-- 地圖錶取得方式（Phase 5，伺服器／單機）：殭屍掉落的機率與上限（固定種子）、服裝分組對應原版 clothing.xml、
-- 伺服器設定檔（缺檔寫預設、壞檔保留上一份、逐條驗證、區段各自獨立）、戰利品開關（開局與改沙盒後重排、不重複、
-- 照明模組在表上、負重核心每顆一個開關且預設關、表名都在原版 ProceduralDistributions）、配方 OnTest 與 OnAddToMenu（含 Neat Crafting 的清單）、
-- 嗶嗶腕機螢幕（伺服器廣播、單機重建模型）。
-- 原版檔案（PZ_PATH，預設 D:/SteamLibrary/steamapps/common/ProjectZomboid）不在時，對照原版的檢查改用假資料並註明。
-- 用法（repo 根目錄）：lua scripts/test_watch_acquire.lua
local F = dofile("scripts/lib_watch_fakes.lua")
local check = F.check
F.mode = "server"
local PZ = os.getenv("PZ_PATH") or "D:/SteamLibrary/steamapps/common/ProjectZomboid"
local function readFile(p)
    local fh = io.open(p, "rb")
    if not fh then return nil end
    local s = fh:read("a")
    fh:close()
    return s
end

local disk = F.files()
local FS, unreadable = disk.files, disk.unreadable
function getServerName() return "servertest" end
function getWorld() return { getWorld = function() return "Muldraugh, KY" end } end

-- 原生沙盒（getSandboxOptions():getOptionByName(name):getValue()）
local NATIVE = {}
function getSandboxOptions()
    return { getOptionByName = function(_, n)
        if NATIVE[n] == nil then return nil end
        return { getValue = function() return NATIVE[n] end }
    end }
end
local parses = 0
IsoWorld = { parseDistributions = function() parses = parses + 1 end }
local seq = 0
function ZombRand(n) seq = seq + 1; return (seq * 7919) % n end

require "MinidoracatWatch"
local W = MinidoracatWatchCore
local SB = SandboxVars.MinidoracatWatch
F.load("server/MinidoracatWatch_Drops.lua")
local D, Cfg = W.Drops, W.Config
local function logged(pat)
    for _, l in ipairs(F.logs) do if l:find(pat, 1, true) then return true end end
    return false
end

-- 固定種子的線性同餘亂數（[0,1)），結果與 Lua 版本無關
local function lcg(seed)
    local s = seed
    return function()
        s = (s * 1103515245 + 12345) % 2147483648
        return s / 2147483648
    end
end

-- ===== 預設規則與服裝分組 =====
local defaults = D.defaults()
check(#defaults == 13, "預設 13 條規則")
local parsed = D.parse(defaults)
check(parsed and #parsed == 13, "預設規則通過驗證")
local seen = {}
for _, r in ipairs(defaults) do seen[r.group .. ">" .. r.item] = r.chance end
check(seen["all>watch:valutech"] == 0.2 and seen["survivalist>watch:crt"] == 3 and seen["worker>mod:any"] == 2
    and seen["army>mod:mildetect"] == 1 and seen["spiffo>watch:spiffo"] == 5, "預設規則照設計稿 DEFAULT_DROPS")
local w1, w2, w3 = seen["army>mod:weight1"], seen["army>mod:weight2"], seen["army>mod:weight3"]
check(w1 and w2 and w3 and w3 > 0 and w1 > w2 and w2 > w3 and w1 < seen["army>mod:mildetect"],
    "負重核心 I／II／III 預設從軍人掉：階越高越稀有，都比軍規偵測模組少見")
check(#D.GROUPS.survivalist == 15 and D.groupsOf["Survivalist03_Late"].survivalist, "生存狂含 02–05 與 _Mid／_Late（15 種）")
local xml = readFile(PZ .. "/media/clothing/clothing.xml")
if xml then
    local names = {}
    for n in xml:gmatch("<m_Name>([^<]+)</m_Name>") do names[n] = true end
    local missing = {}
    for g, list in pairs(D.GROUPS) do
        for _, o in ipairs(list) do if not names[o] then missing[#missing + 1] = g .. ":" .. o end end
    end
    check(#missing == 0, "每個分組的服裝名都在原版 clothing.xml（缺：" .. table.concat(missing, ",") .. "）")
else
    F.print("  (原版 clothing.xml 不在 " .. PZ .. "：跳過服裝名對照)")
end

-- ===== 規則比對 =====
local function rule(g, item, chance, outfits)
    return D.parse({ { group = g, item = item, chance = chance, outfits = outfits } })[1]
end
check(D.matches(rule("army", "watch:ranger", 1), "ArmyCamoDesert"), "軍人：ArmyCamoDesert")
check(not D.matches(rule("army", "watch:ranger", 1), "Police"), "軍人：Police 不算")
check(D.matches(rule("all", "battery", 1), nil) and D.matches(rule("all", "battery", 1), "Tourist"), "所有殭屍：含沒有服裝名的")
check(not D.matches(rule("police", "mod:comm", 1), nil), "沒有服裝名：只有「所有殭屍」")
local custom = rule("custom", "card:ext", 1, { "HazardSuit", "Bandit" })
check(D.matches(custom, "Bandit") and not D.matches(custom, "Police"), "自訂服裝：只比對自己的清單")

-- ===== 掉落機率（固定種子，10 萬隻）=====
local function rate(outfit, rules, cap, n, seed)
    local rand, items, zombies = lcg(seed), 0, 0
    for _ = 1, n do
        local got = #D.roll(outfit, rules, cap, rand)
        items = items + got
        if got > 0 then zombies = zombies + 1 end
    end
    return items / n, zombies / n
end
local N = 100000
local single = { rule("army", "watch:ranger", 2) }
local r1 = rate("ArmyCamoGreen", single, 1, N, 42)
check(math.abs(r1 - 0.02) < 0.0015, string.format("單條 2%%：實得 %.4f", r1))
check(rate("Police", single, 1, N, 42) == 0, "不符合分組：0")
check(rate("ArmyCamoGreen", { rule("army", "watch:ranger", 0) }, 5, 1000, 1) == 0, "機率 0：永遠不掉")
check(rate("ArmyCamoGreen", { rule("army", "watch:ranger", 100) }, 1, 1000, 1) == 1, "機率 100：每隻都掉")
-- 預設規則下的軍人（全部 0.2% + 遊騎兵 2% + 軍規偵測 1% + 負重核心 0.5／0.2／0.05%）：上限 1 時依序擲、掉到就停
local items1, z1 = rate("ArmyCamoGreen", parsed, 1, N, 7)
local expect1 = 1 - (1 - 0.002) * (1 - 0.02) * (1 - 0.01) * (1 - 0.005) * (1 - 0.002) * (1 - 0.0005)
check(math.abs(z1 - expect1) < 0.002 and items1 == z1, string.format("上限 1：每隻最多 1 件（%.4f，期望 %.4f）", z1, expect1))
local items5 = rate("ArmyCamoGreen", parsed, 5, N, 7)
check(math.abs(items5 - 0.0395) < 0.002, string.format("上限 5：各規則獨立擲（平均 %.4f 件，期望 0.0395）", items5))
-- 上限：三條 100% 的規則
local three = D.parse({ { group = "all", item = "battery", chance = 100 }, { group = "all", item = "card:adv", chance = 100 },
    { group = "all", item = "watch:paws", chance = 100 } })
check(#D.roll("X", three, 1, lcg(1)) == 1 and #D.roll("X", three, 3, lcg(1)) == 3 and #D.roll("X", three, 5, lcg(1)) == 3,
    "上限 1／3／5 對三條 100% 規則：1／3／3 件")
local got = D.roll("X", three, 3, lcg(1))
check(got[1] == "Base.Battery" and got[2] == "MinidoracatWatch.UnlockCard_Adv" and got[3] == "MinidoracatWatch.MapWatch_Paws_Left",
    "照規則順序；電池、進階卡、錶都是左手款")
-- any：隨機款式與隨機一般模組都落在範圍內，且每種都出現過
local styles, mods = {}, {}
local rnd = lcg(99)
for _ = 1, 2000 do
    local t = D.resolve("watch:any", rnd)
    styles[t] = true
    local m = D.resolve("mod:any", rnd)
    mods[m] = true
end
local nS, nM, okM = 0, 0, true
for t in pairs(styles) do nS = nS + 1; if not W.WATCH_TYPES[t] then okM = false end end
for m in pairs(mods) do
    nM = nM + 1
    local def = W.moduleByItem[m]
    if not def or def.class ~= "standard" then okM = false end
end
check(nS == 7 and nM == 6 and okM and mods["MinidoracatWatch.Module_Light"], "watch:any 七款都出現、mod:any 出六種一般模組（含照明）")
check(D.resolve("watch:crt", rnd) == "MinidoracatWatch.MapWatch_BB3000_Left" and D.resolve("card:core", rnd) == W.CARD_TYPES.core,
    "crt＝嗶嗶腕機左手款；card:core＝核心卡")

-- ===== 驗證：每條規則 =====
local function rejects(raw, label)
    local v, errs = D.parse(raw)
    check(v == nil and errs and #errs > 0, label .. "（" .. (errs and errs[1] or "沒被擋") .. "）")
end
rejects({ group = "all", item = "battery", chance = 1 }, "不是清單")
rejects({ { group = "zombies", item = "battery", chance = 1 } }, "未知分組")
check(D.parse({ { group = "all", item = "mod:light", chance = 1 } }) ~= nil, "照明模組是內建模組：可以當掉落物")
rejects({ { group = "all", item = "watch:pipboy", chance = 1 } }, "未知錶款")
rejects({ { group = "all", item = "battery", chance = 101 } }, "機率超過 100")
rejects({ { group = "all", item = "battery", chance = -1 } }, "機率小於 0")
rejects({ { group = "all", item = "battery", chance = "5" } }, "機率是字串")
rejects({ { group = "all", item = "battery", chance = 0 / 0 } }, "機率 NaN")
rejects({ { group = "custom", item = "battery", chance = 1 } }, "自訂服裝沒有 outfits")
rejects({ { group = "custom", item = "battery", chance = 1, outfits = { "Bad Name" } } }, "服裝名有空白")
rejects({ { group = "army", item = "battery", chance = 1, outfits = { "Police" } } }, "非自訂分組帶 outfits")
rejects({ { group = "all", item = "battery", chance = 1, weight = 2 } }, "未知欄位")
rejects({ { group = "all", item = "battery", chance = 1 }, "x" }, "清單裡有不是物件的")
local many = {}
for i = 1, D.MAX_RULES + 1 do many[i] = { group = "all", item = "battery", chance = 1 } end
rejects(many, "超過規則上限")
check(D.parse({}) and #D.parse({}) == 0, "空清單合法（等於不掉落）")

-- ===== 伺服器設定檔 =====
local PATH = "MinidoracatWatch/servertest/server-settings.json"
check(Cfg.path() == PATH, "dedicated：兩版共用相對路徑 MinidoracatWatch/伺服器名/server-settings.json")
F.mode = "sp"
check(Cfg.path() == "MinidoracatWatch/sp_Muldraugh__KY/server-settings.json", "單機：sp_存檔名（非英數換底線）")
F.mode = "server"
F.reset()
Cfg.poll()
check(FS[PATH] ~= nil and logged("server settings written with defaults"), "缺檔：寫一份預設並 log")
local doc = Cfg.decode(FS[PATH])
check(doc and doc.version == 1 and #doc.zombieDrops == 13 and doc.zombieDrops[5].item == "watch:crt", "寫出的檔解得回來、13 條")
check(FS[PATH]:find('"group": "all"', 1, true) and FS[PATH]:find("\n  \"zombieDrops\": [", 1, true), "縮排輸出、鍵照 group 開頭")
local reparsed = D.parse(doc.zombieDrops)
check(reparsed and reparsed[1].chance == 0.2 and reparsed[13].chance == 0.05, "寫出的規則再驗證也通過（0.2、0.05 不失真）")
-- 管理員改檔：10 秒內套用
local function setFile(text)
    FS[PATH] = text
    F.now = F.now + Cfg.POLL_MS
    F.reset()
    Cfg.tick()
end
setFile('{ "version": 1, "zombieDrops": [ { "group": "custom", "outfits": ["HazardSuit"], "item": "mod:any", "chance": 50 } ] }')
local cur = Cfg.get("zombieDrops")
check(#cur == 1 and cur[1].outfitSet.HazardSuit and logged("server settings loaded"), "改檔：下一次輪詢套用新規則")
setFile("{ not json")
check(Cfg.get("zombieDrops") == cur and logged("not a JSON object"), "壞 JSON：保留上一份有效規則並 log")
F.now = F.now + Cfg.POLL_MS
F.reset()
Cfg.tick()
check(#F.logs == 0, "同一份壞內容不重複 log")
setFile('[1, 2]')
check(Cfg.get("zombieDrops") == cur, "最外層是陣列：保留上一份")
setFile('{ "zombieDrops": [ { "group": "all", "item": "battery", "chance": 1 }, { "group": "army", "item": "nope", "chance": 1 } ] }')
check(Cfg.get("zombieDrops") == cur and logged("rule 2: unknown item nope") and logged("keeping the previous zombieDrops"),
    "有一條不合法：整個區段保留上一份，log 指出第幾條")
setFile('\239\187\191{ "version": 1, "zombieDrops": [ { "group": "all", "item": "battery", "chance": 5 } ], "futureThing": 1 }')
cur = Cfg.get("zombieDrops")
check(#cur == 1 and cur[1].item == "battery" and logged("unknown key futureThing"), "BOM 可讀；未知的鍵只 log、不影響掉落規則")
setFile('{ "version": 1 }')
check(#Cfg.get("zombieDrops") == 13, "缺區段：用預設值")
unreadable[PATH] = true
setFile(FS[PATH])
check(#Cfg.get("zombieDrops") == 13 and logged("unreadable"), "讀不到：保留目前設定並 log")
unreadable[PATH] = nil
-- 可擴充：再登記一個區段（Phase 4 第三方模組耗電會這樣加），兩個區段各自驗證
Cfg.section("testDrain", {
    default = function() return { a = 10 } end,
    parse = function(raw)
        if type(raw) ~= "table" or type(raw.a) ~= "number" then return nil, { "a must be a number" } end
        return { a = raw.a }
    end,
})
setFile('{ "zombieDrops": [ { "group": "all", "item": "battery", "chance": 7 } ], "testDrain": { "a": "x" } }')
check(Cfg.get("zombieDrops")[1].chance == 7 and Cfg.get("testDrain").a == 10 and logged("testDrain: a must be a number"),
    "新區段壞掉：只有它保留上一份，掉落規則照常套用")
FS[PATH], FS[PATH .. ".state.txt"] = nil, nil
disk.writeFails = true
F.now = F.now + Cfg.POLL_MS
F.reset()
Cfg.tick()
check(logged("could not be written") and Cfg.get("zombieDrops")[1].chance == 7, "寫不進去：log、沿用記憶體裡的設定")
disk.writeFails = false

-- ===== OnFillContainer =====
FS[PATH] = '{ "zombieDrops": [ { "group": "survivalist", "item": "watch:crt", "chance": 100 }, { "group": "all", "item": "battery", "chance": 100 } ] }'
F.now = F.now + Cfg.POLL_MS
Cfg.tick()
local function fill(room, outfit, c)
    c = c or F.container()
    c._class = "ItemContainer"
    F.fire("OnFillContainer", room, outfit, c)
    return c
end
local c = fill("Zombie", "Survivalist02_Mid")
check(#c.items == 1 and c.items[1].fullType == "MinidoracatWatch.MapWatch_BB3000_Left", "生存狂屍體：上限 1，只放嗶嗶腕機")
check(c.items[1]:getVisual():getTextureChoice() == 0, "掉落的嗶嗶腕機外觀設成綠色（生成時是隨機）")
SB.ZombieDropCap = 3
c = fill("Zombie", "Survivalist02_Mid")
check(#c.items == 2, "上限 3：兩條都掉")
SB.ZombieDropCap = 9
check(D.cap() == 5, "上限超過 5：夾到 5")
SB.ZombieDropCap = nil
check(#fill("Zombie Bag", "Survivalist").items == 0, "不是 Zombie（殭屍的袋子）：不處理")
check(#fill("bedroom", "Survivalist").items == 0, "一般容器：不處理")
F.fire("OnFillContainer", "Zombie", "Survivalist", { items = {} })
check(true, "第三參數不是 ItemContainer：不出錯")
SB.ZombieDrops = false
check(#fill("Zombie", "Survivalist").items == 0, "沙盒關閉殭屍掉落：不放")
SB.ZombieDrops = nil
SB.Enabled = false
check(#fill("Zombie", "Survivalist").items == 0, "地圖錶系統關閉：不放")
SB.Enabled = true

-- ===== 預裝模組（2026-12-05 issue #1）：ZombiePreload% 的錶已裝 1～2 個一般模組，不重複、只進 std1／std2 =====
check(W.preloadChance() == 25, "預裝：預設 25%")
SB.ZombiePreload = 150
local hi = W.preloadChance()
SB.ZombiePreload = -3
check(hi == 100 and W.preloadChance() == 0, "預裝：超出範圍夾到 0..100")
SB.ZombiePreload = nil
NATIVE["MinidoracatWatch.ZombiePreload"] = 0 -- 單機在原版沙盒視窗改成 0：SandboxVars 還是預設
check(W.preloadChance() == 0, "預裝：原生沙盒值優先（原版沙盒視窗改了就生效）")
NATIVE["MinidoracatWatch.ZombiePreload"] = nil
local pool = W.preloadPool()
check(table.concat(pool, ",") == table.concat(W.GENERAL_MODULES, ","), "預裝池：預設六個一般模組")
SB.RuleLight = 2
local noLight = W.preloadPool()
check(W.moduleOff(W.modules.light) and #noLight == 5 and not table.concat(noLight, ","):find("light", 1, true),
    "照明功能關閉：照明模組不預裝")
SB.RuleLight = nil
check(D.preload(0, pool, lcg(1)) == nil and D.preload(100, {}, lcg(1)) == nil, "0% 或池是空的：不預裝")
do
    local rand, ones, shape, seen, M = lcg(5), 0, true, {}, 20000
    for _ = 1, M do
        local s = D.preload(100, pool, rand)
        local n = 0
        for k, rec in pairs(s or {}) do
            n = n + 1
            local def = W.modules[rec.id]
            shape = shape and (k == "std1" or k == "std2") and def ~= nil and rec.item == def.item and rec.md == nil
            seen[rec.id] = true
        end
        shape = shape and s ~= nil and s.std1 ~= nil and not (s.std2 and s.std2.id == s.std1.id) and n >= 1 and n <= 2
        if n == 1 then ones = ones + 1 end
    end
    local every = true
    for _, id in ipairs(pool) do every = every and seen[id] == true end
    check(shape and every, "100%：每支都裝 1～2 個、不重複、只進 std1／std2、紀錄是 { id, item }；池裡每個都抽得到")
    check(math.abs(ones / M - 0.5) < 0.02, string.format("裝 1 個與 2 個各半（1 個 %.3f）", ones / M))
    local hit, r2 = 0, lcg(9)
    for _ = 1, 40000 do if D.preload(25, pool, r2) then hit = hit + 1 end end
    check(math.abs(hit / 40000 - 0.25) < 0.01, string.format("25%%：實得 %.4f", hit / 40000))
    local one = D.preload(100, { "light" }, lcg(1))
    check(one.std1.id == "light" and one.std2 == nil, "池只剩一個：最多裝 1 個")
end
SB.ZombiePreload = 100
c = fill("Zombie", "Survivalist02_Mid")
local pw = c.items[1]
check(W.isWatch(pw) and W.slotRecord(pw, "std1") ~= nil, "屍體上的錶：預裝寫進錶的 modData")
do
    local pp = F.player("pre", 0)
    pp.inv:AddItem(pw)
    pp.inv:AddItem(F.item("Base.Screwdriver"))
    local id = W.slotRecord(pw, "std1").item
    check(W.applyModuleChange(pp, pw:getID(), "std1", false) == true and pp.inv:getAllTypeRecurse(id):size() == 1,
        "預裝的模組和自己裝的一樣能拆下")
end
SB.ZombiePreload = 0
c = fill("Zombie", "Survivalist02_Mid")
check(W.slotsOf(c.items[1]) == nil, "0%：不預裝")
SB.ZombiePreload = nil

-- ===== 戰利品分佈 =====
local vanilla = readFile(PZ .. "/media/lua/server/Items/ProceduralDistributions.lua")
if vanilla then
    -- 原版檔引用 ClutterTables 等其他全域：沒有的一律給一個可無限索引的假表
    local dummy = setmetatable({}, {})
    getmetatable(dummy).__index = function() return dummy end
    local env = setmetatable({}, { __index = function(_, k) return _G[k] or dummy end })
    assert(load(vanilla, "ProceduralDistributions", "t", env))()
    ProceduralDistributions = env.ProceduralDistributions
else
    F.print("  (原版 ProceduralDistributions.lua 不在：用假表)")
end
F.load("server/MinidoracatWatch_Loot.lua")
local Lt = W.Loot
if not vanilla then
    ProceduralDistributions = { list = {} }
    for name in pairs(Lt.TABLES) do ProceduralDistributions.list[name] = { rolls = 1, items = { "Base.Apple", 1 } } end
end
local list = ProceduralDistributions.list
local missingT = {}
for name in pairs(Lt.TABLES) do if not (list[name] and list[name].items) then missingT[#missingT + 1] = name end end
check(#missingT == 0, "分佈表名都在原版 ProceduralDistributions（缺：" .. table.concat(missingT, ",") .. "）")
local function count(name, item)
    local n, items = 0, list[name].items
    for i = 1, #items, 2 do if items[i] == item then n = n + 1 end end
    return n
end
local function ours()
    local n = 0
    for name in pairs(Lt.TABLES) do
        local items = list[name].items
        for i = 1, #items, 2 do if type(items[i]) == "string" and items[i]:find("^MinidoracatWatch%.") then n = n + 1 end end
    end
    return n
end
-- 負重核心（LootWeight1..3）預設關：不算在「預設」的筆數裡
local WEIGHTS = { "MinidoracatWatch.Module_Weight1", "MinidoracatWatch.Module_Weight2", "MinidoracatWatch.Module_Weight3" }
local total = 0
for _, e in ipairs(Lt.ENTRIES) do
    if not e[1]:find("^LootWeight") then total = total + #e[3] / 2 end
end
local function weightsAnywhere()
    local n = 0
    for name in pairs(Lt.TABLES) do
        for _, w in ipairs(WEIGHTS) do n = n + count(name, w) end
    end
    return n
end
local function weightOf(name, item)
    local items = list[name].items
    for i = 1, #items, 2 do if items[i] == item then return items[i + 1] end end
    return nil
end
-- 負重核心的非軍事地點（2026-11-08 使用者裁定；警察局不算）：每顆在這六張表各一筆、權重都是 w
local CIVIL = { "ElectronicStoreMisc", "CrateElectronics", "SurvivalGear", "GymWeights", "SportStorageWeights",
    "CrateFitnessWeights" }
local PER = 1 + #CIVIL -- 每顆核心的筆數：軍事一張＋非軍事六張
local function civil(item, w)
    for _, name in ipairs(CIVIL) do
        if count(name, item) ~= 1 or math.abs(weightOf(name, item) - w) > 1e-12 then return false end
    end
    return true
end
local before = #list.ElectronicStoreMisc.items
F.reset()
Lt.tick()
check(ours() == 0 and parses == 0, "還沒 merge：輪詢不動分佈表")
F.fire("OnPostDistributionMerge")
check(ours() == total and parses == 0 and logged("loot tables prepared"), "開局 merge：加入預設開的 " .. total .. " 筆、不自己 Parse")
check(weightsAnywhere() == 0 and logged("switches 1111111111000|"), "負重核心三顆預設關：哪張表都沒有、簽章後三位是 0")
check(count("JewelryWrist", W.watchType("Luthex")) == 1 and count("ArmyBunkerStorage", W.watchType("BB3000")) == 1
    and count("GiftStoreToys", W.watchType("Paws")) == 1, "盧瑟斯在珠寶店、嗶嗶腕機在地堡、貓爪在禮品店")
check(count("ElectronicStoreMisc", "MinidoracatWatch.Module_Light") == 1 and count("CrateElectronics", "MinidoracatWatch.Module_Light") == 1
    and count("SurvivalGear", "MinidoracatWatch.Module_Light") == 1, "照明模組（常見）在電器行、電子零件箱、生存裝備櫃")
local wantStyles = {}
for _, e in ipairs(Lt.ENTRIES) do if W.WATCH_TYPES[e[2]] then wantStyles[e[2]] = true end end
local nStyles = 0
for _ in pairs(wantStyles) do nStyles = nStyles + 1 end
check(nStyles == 7, "七款錶都有分佈")
-- 改沙盒（原生選項）：下一次輪詢重排並 Parse；簽章沒變不再 Parse
NATIVE["MinidoracatWatch.LootBB3000"] = false
F.now = F.now + Lt.POLL_MS
F.reset()
Lt.tick()
check(parses == 1 and count("ArmyBunkerStorage", W.watchType("BB3000")) == 0 and count("SurvivalGear", W.watchType("BB3000")) == 0
    and count("SurvivalGear", "MinidoracatWatch.Module_Light") == 1, "關掉嗶嗶腕機：從所有表移除、其他照舊、Parse 一次")
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(parses == 1, "沒變：不再 Parse")
NATIVE["MinidoracatWatch.LootBB3000"] = true
for _ = 1, 3 do F.now = F.now + Lt.POLL_MS; Lt.tick() end
check(parses == 2 and count("ArmyBunkerStorage", W.watchType("BB3000")) == 1 and ours() == total, "打開回來：每筆只有一份（不重複）")
-- 負重核心：每顆一個開關，開哪顆只加那顆、加在對的表、機率乘「模組的數量」；關掉移除；反覆切換不重複
NATIVE["MinidoracatWatch.LootWeight2"] = true
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(parses == 3 and count("ArmyBunkerStorage", WEIGHTS[2]) == 1 and weightOf("ArmyBunkerStorage", WEIGHTS[2]) == 0.03
    and civil(WEIGHTS[2], 0.01) and count("PoliceLockers", WEIGHTS[2]) == 0
    and weightsAnywhere() == PER and ours() == total + PER,
    "開負重核心 II：軍事地堡 0.03、六張非軍事表各 0.01、警察局沒有；I 與 III 照樣沒有、Parse")
NATIVE["MinidoracatWatch.LootWeight1"], NATIVE["MinidoracatWatch.LootWeight3"] = true, true
NATIVE["MinidoracatWatch.LootModuleAmount"] = 1
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(count("ArmyStorageElectronics", WEIGHTS[1]) == 1 and count("ArmyBunkerStorage", WEIGHTS[3]) == 1
    and math.abs(weightOf("ArmyStorageElectronics", WEIGHTS[1]) - 0.0125) < 1e-12
    and math.abs(weightOf("ArmyBunkerStorage", WEIGHTS[3]) - 0.0025) < 1e-12
    and math.abs(weightOf("ArmyBunkerStorage", WEIGHTS[2]) - 0.0075) < 1e-12
    and civil(WEIGHTS[1], 0.005) and civil(WEIGHTS[3], 0.00125)
    and weightOf("StoreDisplayWatches", W.watchType("ValuTech")) == 4 and weightsAnywhere() == 3 * PER,
    "三顆全開＋模組數量「很少」：軍事表與非軍事表（I 0.02、III 0.005）都乘 0.25，錶的數量不受影響")
NATIVE["MinidoracatWatch.LootModules"] = false
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(weightsAnywhere() == 3 * PER and count("ArmyStorageElectronics", "MinidoracatWatch.Module_Relay") == 0,
    "關掉一般的「模組」開關：負重核心照自己的開關留著")
NATIVE["MinidoracatWatch.LootModules"], NATIVE["MinidoracatWatch.LootModuleAmount"] = nil, nil
for _ = 1, 3 do
    NATIVE["MinidoracatWatch.LootWeight2"] = false
    F.now = F.now + Lt.POLL_MS
    Lt.tick()
    NATIVE["MinidoracatWatch.LootWeight2"] = true
    F.now = F.now + Lt.POLL_MS
    Lt.tick()
end
check(count("ArmyBunkerStorage", WEIGHTS[2]) == 1 and civil(WEIGHTS[2], 0.01) and weightsAnywhere() == 3 * PER
    and ours() == total + 3 * PER, "負重核心 II 反覆開關三次：每張表每筆只有一份")
NATIVE["MinidoracatWatch.LootWeight1"], NATIVE["MinidoracatWatch.LootWeight2"], NATIVE["MinidoracatWatch.LootWeight3"] =
    false, false, false
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(weightsAnywhere() == 0 and ours() == total, "三顆關回去：從所有表移除、其他照舊")
NATIVE["MinidoracatWatch.LootWeight1"], NATIVE["MinidoracatWatch.LootWeight2"], NATIVE["MinidoracatWatch.LootWeight3"] =
    nil, nil, nil
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(weightsAnywhere() == 0, "原生選項拿不到負重核心開關：退回 SandboxVars，沒設＝預設關（不是預設開）")
SB.LootWeight3 = true
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(count("ArmyBunkerStorage", WEIGHTS[3]) == 1 and civil(WEIGHTS[3], 0.005) and weightsAnywhere() == PER,
    "原生拿不到、SandboxVars 開負重核心 III：照 SandboxVars 加")
SB.LootWeight3 = nil
NATIVE["MinidoracatWatch.LootModules"], NATIVE["MinidoracatWatch.LootCards"] = false, false
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(count("ElectronicStoreMisc", "MinidoracatWatch.Module_GPS") == 0 and count("ElectronicStoreMisc", W.CARD_TYPES.ext) == 0
    and count("ElectronicStoreMisc", W.watchType("ValuTech")) == 1, "關掉模組與解鎖卡：錶照舊")
NATIVE["MinidoracatWatch.Enabled"] = false
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(ours() == 0, "地圖錶系統關閉：本 MOD 的物品全部移除")
check(#list.ElectronicStoreMisc.items == before, "原版的筆數不變（只動本 MOD 的物品）")
NATIVE = {}
F.now = F.now + Lt.POLL_MS
Lt.tick()
check(ours() == total and weightsAnywhere() == 0, "原生選項拿不到：退回 SandboxVars（預設全開，負重核心預設關）")
-- 玩家看的取得方式（「取得方式」視窗、面板說明；C.acquireInfo）照物品在表上的地點寫：每張表都要有地點名稱（錶款與解鎖卡也是，
-- 2026-10-15 起視窗列出全部 24 樣），不然畫面上出現翻譯鍵。各語言鍵集一致由 verify 擋，這裡只對照英文
do
    local keys = {}
    for line in io.lines(F.MEDIA .. "/shared/Translate/EN/IG_UI.json") do
        local k = line:match('^%s*"(IGUI_[%w_]+)"%s*:')
        if k then keys[k] = true end
    end
    local missing = {}
    for name in pairs(Lt.TABLES) do
        local k = "IGUI_MinidoracatWatch_LootPlace_" .. name
        if not keys[k] then missing[#missing + 1] = k end
    end
    check(#missing == 0, "每張分佈表都有地點名稱（缺：" .. table.concat(missing, ",") .. "）")
end

-- ===== 配方 OnTest 與 OnAddToMenu =====
check(MinidoracatWatch_Recipe == nil, "配方 OnTest 在 shared 檔，尚未載入")
F.load("shared/MinidoracatWatch_Recipe.lua")
check(MinidoracatWatch_Recipe.canCraft() == true and MinidoracatWatch_recipeShown() == true, "預設可以製作、列在合成清單")
SB.AllowCraft = false
check(MinidoracatWatch_Recipe.canCraft() == false and MinidoracatWatch_recipeShown() == false, "沙盒關閉製作：不能做、不列在合成清單")
SB.AllowCraft = nil
SB.Enabled = false
check(MinidoracatWatch_Recipe.canCraft() == false and MinidoracatWatch_recipeShown() == false, "地圖錶系統關閉：不能做、不列在合成清單")
SB.Enabled = true
-- Neat Crafting 自己畫清單、不問 OnAddToMenu：遊戲開始時包 NC_FilterBar:shouldIncludeRecipe，只替地圖錶的配方代問
do
    local answer = true   -- Neat Crafting 自己的篩選（只看能做、已知等）怎麼回答
    NC_FilterBar = { shouldIncludeRecipe = function() return answer end }
    F.fire("OnGameStart")
    local NC = NC_FilterBar
    local function fake(hook) return { getOnAddToMenu = function() return hook end } end
    local ours, plain, other = fake("MinidoracatWatch_recipeShown"), fake(nil), fake("OtherMod_recipeShown")
    local dis = fake("MinidoracatWatch_dismantleShown")
    check(NC:shouldIncludeRecipe(ours) == true and NC:shouldIncludeRecipe(plain) == true, "Neat Crafting：預設照它自己的篩選列出")
    SB.AllowCraft = false
    check(NC:shouldIncludeRecipe(ours) == false and NC:shouldIncludeRecipe(plain) == true and NC:shouldIncludeRecipe(other) == true
        and NC:shouldIncludeRecipe(dis) == true, "Neat Crafting：沙盒關閉製作，只有地圖錶的製作配方不列（拆解照列）")
    SB.AllowCraft = nil
    SB.Enabled = false
    check(NC:shouldIncludeRecipe(ours) == false and NC:shouldIncludeRecipe(dis) == false, "Neat Crafting：地圖錶系統關閉，地圖錶的配方不列")
    SB.Enabled = true
    answer = false
    check(NC:shouldIncludeRecipe(ours) == false and NC:shouldIncludeRecipe(plain) == false, "Neat Crafting 自己的篩選說不列：照樣不列")
    NC_FilterBar = nil
end
-- 拆解（2026-12-05 issue #1）：OnTest 對每個候選物品問一次；裝著拆不下來的模組（類型沒登記）的錶不收
do
    local R = MinidoracatWatch_Recipe
    local w, sd = F.item(F.LEFT), F.item("Base.Screwdriver")
    check(R.canDismantle(w) and R.canDismantle(sd) and MinidoracatWatch_dismantleShown(), "拆解：預設錶與螺絲起子都可以、列在合成清單")
    local mod = F.item("MinidoracatWatch.Module_Comm")
    check(R.canDismantle(mod), "拆解：一般模組可以")
    SB.AllowCraft = false
    check(R.canDismantle(w) and R.canDismantle(mod) and MinidoracatWatch_dismantleShown(), "沙盒關閉製作：拆解照樣可以（同原版拆解）")
    SB.AllowCraft = nil
    w:getModData()[W.SLOTS_KEY] = { std1 = { id = "ledger", item = "MinidoracatWatch.Module_Ledger" } }
    check(R.canDismantle(w), "裝著已登記的模組：可以")
    w:getModData()[W.SLOTS_KEY].std2 = { id = "gone", item = "OtherMod.Gone" }
    check(not R.canDismantle(w) and R.canDismantle(sd), "裝著類型沒登記的模組：這支錶不收（螺絲起子照樣）")
    w:getModData()[W.SLOTS_KEY].std2 = nil
    F.missingTypes["MinidoracatWatch.Module_Ledger"] = true
    check(not R.canDismantle(w), "模組登記還在、物品腳本不在（提供物品的 MOD 被移除）：這支錶不收")
    F.missingTypes["MinidoracatWatch.Module_Ledger"] = nil
    local savedScript = F.scripts["MinidoracatWatch.Module_Ledger"]
    F.scripts["MinidoracatWatch.Module_Ledger"] = F.scriptItem("Base.Module_Ledger") -- 引擎退到 Base 的同名物品
    check(not R.canDismantle(w), "物品模組不在、找物品退到 Base 的同名物品：這支錶不收")
    F.scripts["MinidoracatWatch.Module_Ledger"] = savedScript
    SB.Enabled = false
    check(not R.canDismantle(F.item(F.RIGHT)) and not R.canDismantle(mod) and not MinidoracatWatch_dismantleShown(),
        "地圖錶系統關閉：錶與模組都不能拆、不列")
    SB.Enabled = true
    -- OnCreate：錶已被移出容器，從消耗清單拿
    local dp, w2 = F.player("dis", 0), F.item(F.RIGHT)
    w2:getModData()[W.SLOTS_KEY] = { std1 = { id = "light", item = "MinidoracatWatch.Module_Light" } }
    R.onDismantle({ getAllConsumedItems = function() return F.javaList({ F.item("Base.ElectronicsScrap"), w2 }) end }, dp)
    check(dp.inv:getAllTypeRecurse("MinidoracatWatch.Module_Light"):size() == 1 and dp.inv:getAllTypeRecurse(W.BATTERY_TYPE):size() == 1
        and #dp.inv.items == 2 and W.slotsOf(w2) == nil, "OnCreate：消耗清單裡的錶退模組與電池，其他物品不理")
end
-- 電學等級（CraftLevel）：執行期改配方的 SkillRequired（clearRequiredSkills＋addRequiredSkill），變了才改
do
    local R = MinidoracatWatch_Recipe
    local recipes, calls = {}, 0
    local function recipe()
        local r = { skills = { { "Electricity", 3 } } }
        function r:clearRequiredSkills() calls = calls + 1; self.skills = {} end
        function r:addRequiredSkill(perk, lv) self.skills[#self.skills + 1] = { perk, lv } end
        return r
    end
    local nRecipes = 0
    for _, n in pairs(R.RECIPES) do recipes[n], nRecipes = recipe(), nRecipes + 1 end
    local savedSM, savedPerks = getScriptManager, Perks
    getScriptManager = function() return F.scriptManager({ getCraftRecipe = function(_, n) return recipes[n] end }) end
    Perks = { Electricity = "Electricity" }
    local function poll() F.now = F.now + R.POLL_MS; F.fire("OnTickEvenPaused") end
    poll()
    local all3 = true
    for _, r in pairs(recipes) do all3 = all3 and #r.skills == 1 and r.skills[1][2] == 3 end
    check(nRecipes == 4 and all3 and R.applied == 3, "預設電學 3：四條配方（三個模組＋ValuTech 錶）都套上")
    SB.CraftLevel = 7
    poll()
    local c = recipes.CraftMinidoracatWatchLight
    check(c.skills[1][1] == "Electricity" and c.skills[1][2] == 7 and #c.skills == 1, "沙盒改成 7：需求換成電學 7")
    local before = calls
    poll()
    check(calls == before, "等級沒變：不重套")
    SB.CraftLevel = 0
    poll()
    check(#c.skills == 0, "0＝不需要技能")
    SB.CraftLevel = 99
    check(R.level() == 10, "超出範圍夾到 10")
    SB.CraftLevel = nil
    poll()
    getScriptManager, Perks = savedSM, savedPerks
end
-- 別的配方不把地圖手錶當材料（2026-11-23，原版「拆解電子產品」用 tags[base:digital] 收料）：只因為 tag 才收的
-- 地圖手錶從清單拿掉。配方照物件走訪（短名只查得到 Base 模組的）；指名的、只有地圖手錶帶那個 tag 的、沒有 tag 的不動
do
    local R = MinidoracatWatch_Recipe
    local function input(tags, list, written)
        local set = { isEmpty = function() return not tags end, iterator = function()
            local i = 0
            return { hasNext = function() return i < #tags end, next = function() i = i + 1; return tags[i] end }
        end }
        return { getItemTags = function() return set end,
            getPossibleInputItems = function() return list end, getItems = function() return F.javaList(written or {}) end }
    end
    local function recipe(name, ...)
        local inputs = { ... }
        return { getName = function() return name end, getInputs = function() return F.javaList(inputs) end }
    end
    local VT = W.watchType("ValuTech")
    local valu, vanilla = F.scriptItem(VT), F.scriptItem("Base.WristWatch_Left_DigitalBlack")
    local watches = {}
    for t in pairs(W.WATCH_TYPES) do
        watches[#watches + 1] = F.scriptItem(t)
        F.scriptItem(t).tags = { digital = true, hasmetal = true, watchonly = true }
    end
    local function withWatches(first)
        local items = { first }
        for _, s in ipairs(watches) do if s ~= first then items[#items + 1] = s end end
        return F.mutableList(items)
    end
    -- 引擎每格每個物品、每命中一個 tag 登記一筆短名（InputScript.java:875、896）：指名又被 tag 展開到的登記兩筆
    local function register()
        for _, s in ipairs(watches) do
            s.usedIn = F.mutableList({ "DismantleElectronics", "DismantleElectronics", "Recycle", "OnlyWatches", "BuildRadio",
                "TwoTags", "TwoTags" })
        end
        valu.usedIn = F.mutableList({ "DismantleElectronics", "DismantleElectronics", "DismantleElectronics", "Recycle", "Recycle",
            "OnlyWatches", "BuildRadio", "NamedOnly", "TwoTags", "TwoTags" })
    end
    local function count(list, v)
        local n = 0
        for i = 0, list:size() - 1 do if list:get(i) == v then n = n + 1 end end
        return n
    end
    local base, other, mixed, two = withWatches(vanilla), withWatches(vanilla), withWatches(valu), withWatches(vanilla)
    mixed._items[#mixed._items + 1] = vanilla
    local only, named, build = F.mutableList({ table.unpack(watches) }), F.mutableList({ valu }), withWatches(vanilla)
    local tools = F.mutableList({ F.scriptItem("Base.Screwdriver") })
    local scans = 0
    local crafts = F.javaList({
        recipe("DismantleElectronics", input(false, tools), input({ "camera", "digital" }, base)), -- 原版那條（Base）；錶沒有 camera
        recipe("DismantleElectronics", input({ "digital" }, other)),                     -- 別的模組、同一個短名
        recipe("DismantleElectronics", input(false, F.mutableList({ valu }), { VT })),   -- 再一個同短名的，指名 ValuTech
        recipe("Recycle", input({ "digital" }, mixed, { "ValuShort" })),                 -- 同一格指名 ValuTech（短名）又用 tag
        recipe("OnlyWatches", input({ "watchonly" }, only)),                             -- 那個 tag 只有地圖手錶帶
        recipe("NamedOnly", input(false, named, { VT })),
        recipe("TwoTags", input({ "digital", "hasmetal" }, two)),                        -- 同一格兩個 tag 都命中
        recipe("Unrelated", input({ "digital" }, F.mutableList({ vanilla }))),
    })
    local savedSM = getScriptManager
    getScriptManager = function()
        return F.scriptManager({ getAllCraftRecipes = function() scans = scans + 1; return crafts end,
            getAllBuildableRecipes = function() return F.javaList({ recipe("BuildRadio", input({ "digital" }, build)) }) end,
            getItem = function(_, t) return F.scriptItem(t == "ValuShort" and VT or t) end }) -- 腳本寫短名，引擎解析成同一個物品
    end
    register()
    R.usedSum = nil
    F.now = F.now + R.POLL_MS
    F.fire("OnTickEvenPaused") -- 第一次由輪詢做
    check(#watches == 14 and base:size() == 1 and base:contains(vanilla), "輪詢：原版拆解那格的 14 個地圖手錶都拿掉，原版電子錶留著")
    check(other:size() == 1 and other:contains(vanilla), "別的模組裡同短名的配方也處理（不靠短名查配方）")
    check(mixed:size() == 2 and mixed:contains(valu) and mixed:contains(vanilla), "同一格指名的那款錶留著，只因為 tag 才收的拿掉")
    check(only:size() == 14, "只有地圖手錶帶那個 tag 的輸入不動（不留下空清單）")
    check(named:size() == 1 and named:contains(valu), "沒有 tag、指名收地圖手錶的輸入不動")
    check(build:size() == 1 and build:contains(vanilla), "建造配方也處理")
    local used, paws = valu:getUsedInRecipes(), F.scriptItem(W.watchType("Paws")):getUsedInRecipes()
    check(two:size() == 1 and not used:contains("TwoTags") and not paws:contains("TwoTags"),
        "同一格命中兩個 tag：清單拿掉一次、登記的兩筆都拿掉")
    check(count(used, "DismantleElectronics") == 1 and not used:contains("BuildRadio") and used:size() == 5
        and paws:size() == 1 and paws:contains("OnlyWatches"),
        "錶登記的配方：只拿掉命中的 tag 那幾筆；指名的（同短名那條、Recycle 兩筆、NamedOnly）與沒動的（OnlyWatches）留著")
    local before = scans
    check(R.protectWatches() == 0 and scans == before, "登記筆數沒變：不再走訪配方")
    -- 腳本重新載入：清單重新展開、名字重新登記 → 筆數變了，再做一次
    base._items[#base._items + 1] = valu
    valu.usedIn._items[#valu.usedIn._items + 1] = "DismantleElectronics"
    check(R.protectWatches() == 1 and scans == before + 1 and base:size() == 1 and count(used, "DismantleElectronics") == 1,
        "清單重新展開（登記筆數變了）：再拿掉一次")
    -- 原本只有地圖手錶的那格，其中一支後來被換成別的物品（件數、錶的登記筆數都沒變）：也要重看
    only._items[1] = vanilla
    check(R.protectWatches() == 13 and only:size() == 1 and only:contains(vanilla), "沒動的那格後來混進別的物品：地圖手錶拿掉")
    for t in pairs(W.WATCH_TYPES) do F.scriptItem(t).usedIn, F.scriptItem(t).tags = nil, nil end
    R.usedSum, R.kept = nil, {}
    getScriptManager = savedSM
end
-- 配方腳本（2026-11-23 加做錶）：R.RECIPES 的鍵＝那條配方的產出物；做錶只收原版三款電子錶與整顆滿電電池
do
    local R = MinidoracatWatch_Recipe
    local f = assert(io.open(F.MEDIA .. "/../scripts/MinidoracatWatch_recipes.txt", "rb"))
    local text = f:read("a"):gsub("/%*.-%*/", "")
    f:close()
    local scripts, twice = {}, false
    for name, body in text:gmatch("craftRecipe%s+([%w_]+)%s*(%b{})") do
        twice = twice or scripts[name] ~= nil
        scripts[name] = { body = body, inputs = body:match("inputs%s*(%b{})") or "", outputs = body:match("outputs%s*(%b{})") or "" }
    end
    local n, matched, nScripts = 0, true, 0
    for out, name in pairs(R.RECIPES) do
        n = n + 1
        matched = matched and scripts[name] ~= nil and scripts[name].outputs:match("item%s+1%s+([%w_.]+)") == out
    end
    for _ in pairs(scripts) do nScripts = nScripts + 1 end
    -- 腳本多一條沒登記的配方（例：別款錶）會讓合成選單列出它、卻不受沙盒開關與等級管
    check(n == 4 and matched and not twice and nScripts == n + 1 + 6, "R.RECIPES 四筆：每筆的鍵就是那條配方的產出物，腳本裡另外只有拆解七條（錶一、一般模組六）")
    check(R.RECIPES[W.watchType("ValuTech")] == "CraftMinidoracatWatchValuTech" and R.RECIPES[W.watchType("Paws")] == nil,
        "七款錶只有 ValuTech 有配方")
    local inputs = (scripts.CraftMinidoracatWatchValuTech or { inputs = "" }).inputs
    local watchLine, batLine = "", ""
    for line in inputs:gmatch("[^\r\n]+") do
        if line:find("WristWatch", 1, true) then watchLine = line end
        if line:find("Base.Battery", 1, true) then batLine = line end
    end
    local ids = {}
    for id in (watchLine:match("%[(Base%.WristWatch[^%]]*)%]") or ""):gmatch("[^;]+") do ids[#ids + 1] = id end
    table.sort(ids)
    check(table.concat(ids, ";") == "Base.WristWatch_Left_DigitalBlack;Base.WristWatch_Left_DigitalDress;Base.WristWatch_Left_DigitalRed;"
        .. "Base.WristWatch_Right_DigitalBlack;Base.WristWatch_Right_DigitalDress;Base.WristWatch_Right_DigitalRed",
        "做錶：只列原版三款電子錶的左右手六個物品")
    -- tags[base:digital] 會把七款地圖手錶（連同裝著的模組）也當材料
    check(not inputs:find("base:digital", 1, true) and not inputs:find("MinidoracatWatch.", 1, true),
        "做錶：錶那格不用 tag 收料，材料裡沒有本 MOD 的物品")
    check(watchLine:find("mode:destroy", 1, true) and watchLine:find("IsNotWorn", 1, true) and watchLine:find("ItemCount", 1, true)
        and not inputs:find("AllowFavorite", 1, true), "做錶：戴著的、收藏的不收")
    -- 不要求滿電：快沒電的電池做一支錶再取出就變滿電
    check(batLine:find("mode:destroy", 1, true) and batLine:find("IsFull", 1, true) and batLine:find("ItemCount", 1, true),
        "做錶：整顆滿電電池用掉（成品視為滿電，電量守恆）")
    -- 拆解（2026-12-05 issue #1）：不在 R.RECIPES（不受允許製作與電學等級管）；錶那格指名 14 支、不用 tag
    local dis = scripts.DismantleMinidoracatWatch or { inputs = "", outputs = "" }
    local disWatch = ""
    for line in dis.inputs:gmatch("[^\r\n]+") do
        if line:find("MapWatch_", 1, true) then disWatch = line end
    end
    local nIds, onlyWatches, inR = 0, true, false
    for id in (disWatch:match("%[([^%]]*)%]") or ""):gmatch("[^;]+") do
        nIds = nIds + 1
        onlyWatches = onlyWatches and W.WATCH_TYPES[id] == true
    end
    for _, name in pairs(R.RECIPES) do inR = inR or name == "DismantleMinidoracatWatch" end
    check(scripts.DismantleMinidoracatWatch ~= nil and not inR and nIds == 14 and onlyWatches, "拆解：14 支地圖手錶都列、不在 R.RECIPES")
    check(not dis.inputs:find("tags%[[^%]]*digital") and disWatch:find("mode:destroy", 1, true) and disWatch:find("IsNotWorn", 1, true)
        and disWatch:find("ItemCount", 1, true) and not dis.inputs:find("AllowFavorite", 1, true), "拆解：錶那格不用 tag；戴著的、收藏的不收")
    -- 綁錯或沒綁 OnCreate：引擎只印 warn、錶照樣消耗，模組與電池消失（CraftRecipeData.java:420-432）
    local function hook(k) return dis.body and dis.body:match("[\r\n]%s*" .. k .. "%s*=%s*([%w_.]+)") end
    check(hook("OnTest") == "MinidoracatWatch_Recipe.canDismantle" and hook("OnCreate") == "MinidoracatWatch_Recipe.onDismantle"
        and hook("OnAddToMenu") == "MinidoracatWatch_dismantleShown", "拆解：OnTest／OnCreate／OnAddToMenu 綁到拆解自己的函式")
    local scrapOut = tonumber(dis.outputs:match("item%s+(%d+)%s+Base%.ElectronicsScrap"))
    local scrapIn = tonumber(inputs:match("item%s+(%d+)%s+%[Base%.ElectronicsScrap%]"))
    check(scrapOut == 2 and scrapIn ~= nil and scrapOut < scrapIn, "拆解：回 2 個零件，少於做 ValuTech 用的")
    -- 拆解一般模組（2026-12-29 issue #2）：六種各一條、只收那一種；產出少於製作時的材料（做了再拆一定賠）
    local craftOf = { Ledger = "CraftMinidoracatWatchLedger", Comm = "CraftMinidoracatWatchComm", Light = "CraftMinidoracatWatchLight" }
    for _, m in ipairs({ "Ledger", "GPS", "Comm", "Scan", "Detect", "Light" }) do
        local name, item = "DismantleMinidoracatWatch" .. m, "MinidoracatWatch.Module_" .. m
        local r = scripts[name] or { body = "", inputs = "", outputs = "" }
        local part = m == "Comm" and "Base.RadioReceiver" or "Base.ElectronicsScrap"
        local ins, outs = {}, 0
        for l in r.inputs:gmatch("item%s[^\r\n]+") do ins[#ins + 1] = l end
        for _ in r.outputs:gmatch("item%s") do outs = outs + 1 end
        -- 整行比對：材料格多寫一個 tag 或別的物品（引擎會合併）、少一個 flag 都要抓到
        check(W.moduleByItem[item] ~= nil and #ins == 2 and ins[1] == "item 1 tags[base:screwdriver] mode:keep flags[NoBrokenItems],"
            and ins[2] == "item 1 [" .. item .. "] mode:destroy flags[IsNotWorn;ItemCount],",
            name .. "：螺絲起子留著，只收 1 個這種模組；拿在手上的、收藏的不收")
        check(outs == 1 and r.outputs:match("item%s+1%s+([%w_.]+)") == part, name .. "：只拆出 1 個 " .. part)
        -- inputs 以前的設定（工時、標籤、經驗、OnTest、OnAddToMenu…）和拆錶同一份，只少 OnCreate
        local function head(b) return (b:match("^(.-)inputs") or ""):gsub("%s*OnCreate[^\r\n]*", ""):gsub("%s+", " ") end
        check(#head(r.body) > 100 and head(r.body) == head(dis.body or "") and not r.body:find("OnCreate", 1, true),
            name .. "：工時、標籤、經驗與條件同拆錶，沒有 OnCreate")
        if craftOf[m] then
            local used, kinds = 0, 0
            for l in scripts[craftOf[m]].inputs:gmatch("item%s[^\r\n]+") do
                if not l:find("mode:keep", 1, true) then
                    kinds = kinds + 1
                    if l:find("[" .. part .. "]", 1, true) then used = tonumber(l:match("^item%s+(%d+)")) end
                end
            end
            check(used >= 1 and kinds >= 2, name .. "：製作時用掉的比拆出來的多")
        end
    end
end

-- ===== 嗶嗶腕機的螢幕：伺服器 =====
local BB = "MinidoracatWatch.MapWatch_BB3000_Left"
local p = F.player("bob", 0)
p.onlineId = 3
local bb = F.item(BB)
bb:getVisual():setTextureChoice(1) -- 生成時隨機到琥珀
p.inv:AddItem(bb)
F.wear(p, bb)
F.reset()
W.visitAll(F.now, false)
local function screens()
    local out = {}
    for _, cmd in ipairs(F.serverCmds) do if cmd.command == W.CMD_SCREEN then out[#out + 1] = cmd end end
    return out
end
local s1 = screens()
check(#s1 == 1 and s1[1].broadcast and s1[1].args.pid == 3 and s1[1].args.choice == 0 and bb:getVisual():getTextureChoice() == 0,
    "戴上：伺服器的外觀改回綠色並廣播給所有連線")
F.reset()
W.visitAll(F.now, false)
check(#screens() == 0, "沒變：不再廣播")
check(W.applyScreen(p, bb:getID(), 1) == true and bb:getModData()[W.SCREEN_KEY] == 1, "切換：寫進錶的 modData")
s1 = screens()
check(#s1 == 1 and s1[1].args.choice == 1 and #F.synced == 1 and bb:getVisual():getTextureChoice() == 1, "切換：同步 modData、廣播琥珀")
local vt = F.item(F.LEFT)
p.inv:AddItem(vt)
local floor = F.item(BB)
for _, bad in ipairs({ { vt:getID(), 0, "其他款" }, { bb:getID(), 2, "choice 2" }, { bb:getID(), "1", "choice 字串" },
        { bb:getID() + 0.5, 1, "id 不是整數" }, { floor:getID(), 1, "不在自己背包" } }) do
    check(W.applyScreen(p, bad[1], bad[2]) == false, "拒絕：" .. bad[3])
end
F.unwear(p, bb)
W.visitAll(F.now, false)
F.reset()
F.wear(p, bb)
W.visitAll(F.now, false)
s1 = screens()
check(#s1 == 1 and s1[1].args.choice == 1, "拿下再戴：再廣播一次（琥珀）")
F.mode = "client"
check(W.applyScreen(p, bb:getID(), 0) == false, "MP 客戶端不能直接改（要送指令）")
-- 單機：直接改外觀、重建模型，不送封包
F.mode = "sp"
F.players = { p }
p.resets = 0
F.reset()
check(W.applyScreen(p, bb:getID(), 0) == true and bb:getVisual():getTextureChoice() == 0 and p.resets == 1 and #screens() == 0,
    "單機：改外觀＋resetModelNextFrame、不廣播")

F.finish("test_watch_acquire")
