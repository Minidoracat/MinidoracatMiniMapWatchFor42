-- 地圖錶管理員設定（Phase 4）：沙盒欄位表對照 sandbox-options.txt、「目前設定一覽」與「這次會改變」的文字（載真的 CH 翻譯）、
-- 快速方案、送出內容、伺服器端的權限拒絕／驗證與壞值／expectedRevision 衝突／手改檔也換版本／審計紀錄／推送清單、
-- 清單在閘門與 Economy 方案上的效果（第三方耗電、逐槽設定）、客戶端收清單、取得方式的數量套到分佈表、沙盒套用（單機／MP）。
-- 用法（repo 根目錄）：lua scripts/test_watch_admin.lua
local F = dofile("scripts/lib_watch_fakes.lua")
local check = F.check
F.mode = "server"

-- ===== 真的 CH 翻譯（getText 照 Translator：%1..%9 代入、%% → %）=====
local TR = {}
local function loadTr(path)
    for line in io.lines(path) do
        local k, v = line:match('^%s*"([^"]+)":%s*"(.*)",?%s*$')
        if k then
            v = v:gsub('\\n', '\n'):gsub('\\"', '"'):gsub('\\\\', '\\')
            TR[k] = v
        end
    end
end
local TDIR = F.MEDIA .. "/shared/Translate/CH/"
loadTr(TDIR .. "IG_UI.json")
loadTr(TDIR .. "Sandbox.json")
loadTr(TDIR .. "ItemName.json")
local missingKeys = {}
function getText(key, ...)
    local v = TR[key]
    if not v then
        missingKeys[#missingKeys + 1] = key
        return key
    end
    local args = { ... }
    v = v:gsub("%%%%", "\0")
    v = v:gsub("%%(%d)", function(d)
        local a = args[tonumber(d)]
        return a ~= nil and tostring(a) or ("%" .. d)
    end)
    return (v:gsub("%z", "%%"))
end
function getItemNameFromFullType(t)
    local short = t:match("%.(.+)$")
    return TR["ItemName_" .. t] or TR["ItemName_MinidoracatWatch." .. tostring(short)] or t
end

-- ===== 假檔案系統（getFileWriter 第三參數＝附加）=====
local FS = {}
local writeFails = false
function getFileReader(path)
    local text = FS[path]
    if text == nil then return nil end
    local lines = {}
    for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    local i = 0
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
function cacheFileExists(path) return FS[path] ~= nil end
function getFileWriter(path, create, append)
    if writeFails == true or writeFails == path then return nil end
    local buf = {}
    return { write = function(_, s) buf[#buf + 1] = s end,
        close = function()
            if writeFails ~= "silent" then FS[path] = (append and FS[path] or "") .. table.concat(buf) end
        end }
end
function getServerName() return "servertest" end
function getWorld() return { getWorld = function() return "Muldraugh, KY" end } end

-- 原生沙盒（單機套用：set＋toLua；MP：SandboxOptions.new 複本 set＋sendToServer）
local NATIVE = {}
local sent, toLuaCalls = nil, 0
local Options = {}
Options.__index = Options
function Options:getOptionByName(n)
    if self.values[n] == nil then return nil end
    local values = self.values
    return { getValue = function() return values[n] end }
end
function Options:set(n, v)
    if self.values[n] == nil then error("unknown SandboxOption " .. n) end
    self.values[n] = v
end
function Options:toLua()
    toLuaCalls = toLuaCalls + 1
    for n, v in pairs(self.values) do
        local short = n:match("^MinidoracatWatch%.(.+)$")
        if short then SandboxVars.MinidoracatWatch[short] = v end
    end
end
function Options:copyValuesFrom(o) for k, v in pairs(o.values) do self.values[k] = v end end
function Options:sendToServer() sent = self.values end
local live = setmetatable({ values = NATIVE }, Options)
function getSandboxOptions() return live end
SandboxOptions = { new = function() return setmetatable({ values = {} }, Options) end }
local parses = 0
IsoWorld = { parseDistributions = function() parses = parses + 1 end }

-- 角色權限（Role.hasCapability(Capability.SandboxOptions)；admin、moderator 有，gm 沒有）
Capability = { SandboxOptions = "SandboxOptions", AddItem = "AddItem" }
local function role(caps)
    return { hasCapability = function(_, c) return caps[c] == true end }
end

require "MinidoracatWatch"
local W = MinidoracatWatchCore
F.load("server/MinidoracatWatch_Admin.lua")
F.load("server/MinidoracatWatch_Loot.lua")
local Cfg, A, L = W.Config, W.Admin, W.Loot
local PlayerMeta = getmetatable(F.player("probe"))
PlayerMeta.getRole = function(self) return self.role end

-- 沙盒預設值（照 sandbox-options.txt 解析），同時放進 SandboxVars 與原生選項
local SB = SandboxVars.MinidoracatWatch
local options = {}
do
    local text = io.open(F.MEDIA .. "/../sandbox-options.txt", "rb"):read("a")
    for name, body in text:gmatch("option MinidoracatWatch%.([%w_]+)%s*(%b{})") do
        local o = { name = name, type = body:match("type%s*=%s*(%a+)"), page = body:match("page%s*=%s*([%w_]+)") }
        o.min, o.max = tonumber(body:match("min%s*=%s*([%-%d%.]+)")), tonumber(body:match("max%s*=%s*([%-%d%.]+)"))
        o.numValues = tonumber(body:match("numValues%s*=%s*(%d+)"))
        local d = body:match("default%s*=%s*([%w%.]+)")
        if o.type == "boolean" then o.default = d == "true" else o.default = tonumber(d) end
        options[name] = o
        options[#options + 1] = o
        SB[name] = o.default
        NATIVE["MinidoracatWatch." .. name] = o.default
    end
end
local function resetSandbox()
    for _, o in ipairs(options) do
        SB[o.name] = o.default
        NATIVE["MinidoracatWatch." .. o.name] = o.default
    end
end

F.mode = "client" -- 模型與視窗在客戶端
dofile(F.MEDIA .. "/client/MinidoracatWatch_AdminModel.lua")
local M = MinidoracatWatchAdminModel
F.mode = "server"

-- ===== 1. 沙盒欄位表＝sandbox-options.txt（型別、範圍、預設）=====
do
    local bad = {}
    for _, f in ipairs(M.FIELDS) do
        local o = options[f[1]]
        if not o then
            bad[#bad + 1] = f[1] .. " missing in sandbox-options.txt"
        else
            local kind = ({ boolean = "bool", integer = "int", enum = "enum" })[o.type]
            if kind ~= f[2] then bad[#bad + 1] = f[1] .. " type" end
            if f[2] == "int" and (o.min ~= f[3] or o.max ~= f[4]) then bad[#bad + 1] = f[1] .. " range" end
            if f[2] == "enum" and (f[3] ~= 1 or o.numValues ~= f[4]) then bad[#bad + 1] = f[1] .. " numValues" end
            if o.default ~= f[5] then bad[#bad + 1] = f[1] .. " default" end
        end
    end
    for _, o in ipairs(options) do
        if not M.FIELD[o.name] then bad[#bad + 1] = o.name .. " not in the admin window" end
    end
    check(#bad == 0, "admin field table matches sandbox-options.txt: " .. table.concat(bad, ", "))
    -- 順序與分頁：M.FIELDS＝檔案順序；五頁照視窗分頁（總覽＋功能／槽位與價格／電池／核心／取得方式＋殭屍掉落），每頁連續
    local function tabOf(k)
        if k:find("^Slot") then return "Slots" end
        if k:find("Weight") or k:find("^Eco") then return "Cores" end
        if k:find("^Drain") or k:find("^Charge") or k:find("Hours$") or k == "LightDrain" or k == "NeedBattery"
            or k == "DeadMode" then return "Battery" end
        if k:find("^Loot") or k:find("^Zombie") or k:find("Craft") or k == "NeedScrewdriver" or k == "AcquireGuide" then
            return "Acquire"
        end
        return "Features"
    end
    local order, pages, seq = {}, {}, {}
    for i, o in ipairs(options) do
        if not M.FIELDS[i] or M.FIELDS[i][1] ~= o.name then order[#order + 1] = i .. ":" .. o.name end
        if o.page ~= "MinidoracatWatch" .. tabOf(o.name) then pages[#pages + 1] = o.name .. "@" .. tostring(o.page) end
        if seq[#seq] ~= o.page then seq[#seq + 1] = o.page end
    end
    check(#order == 0 and #M.FIELDS == #options, "admin field table follows the sandbox file order: " .. table.concat(order, ", "))
    check(#pages == 0, "every sandbox option sits on the page of its admin tab: " .. table.concat(pages, ", "))
    check(table.concat(seq, ",") == "MinidoracatWatchFeatures,MinidoracatWatchSlots,MinidoracatWatchBattery,"
        .. "MinidoracatWatchCores,MinidoracatWatchAcquire",
        "five sandbox pages, each contiguous, in admin tab order: " .. table.concat(seq, ","))
    local wt = 0
    for _, f in ipairs(M.FIELDS) do if f[1]:find("^SlotWt%d") then wt = wt + 1 end end
    check(wt == 33 and #M.TIERS == 6 and M.TIERS[4].key == "SlotWt1" and M.TIERS[6].key == "SlotWt3",
        "carry slots: 3 x 11 sandbox fields, three more tiers after the core slot")
end

-- ===== 2. 目前設定一覽（設計稿 summaryItems）=====
-- 一覽的列是 { id, label, value }（兩欄表），比對時寫成「項目：目前」；diff 的行本來就是字串
local function str(l) return type(l) == "table" and (l.label .. "：" .. l.value) or l end
local function has(lines, s)
    for _, l in ipairs(lines) do if str(l) == s then return true end end
    return false
end
local function find(lines, pat)
    for _, l in ipairs(lines) do if str(l):find(pat, 1, true) then return str(l) end end
    return nil
end
local base = M.readBase({ rev = 1, zombieDrops = W.defaultDrops(), moduleDrains = {}, addonSlots = {} })
do
    check(base.sb.FullHours == 72 and base.sb.ChargeCar == false, "base reads the sandbox, charge fields included")
    local s = M.summary(base, false)
    check(has(s, "小地圖：戴錶就能用"), "summary: minimap rule")
    local ids, shape = {}, #s > 20
    for _, r in ipairs(s) do
        shape = shape and type(r.id) == "string" and type(r.label) == "string" and r.label ~= "" and type(r.value) == "string"
            and not ids[r.id]
        ids[r.id] = true
    end
    check(shape and ids.battery and ids.SlotExt and ids.drops and ids.guide,
        "summary rows: id, label and value each, ids unique (the window matches draft and base by id)")
    base.sb.MinimapRule = 4
    check(has(M.summary(base, false), "小地圖：看錶時才顯示") and M.ruleId(M.FEATURES[1], 4) == "look", "summary: minimap rule 4 (look)")
    base.sb.MinimapRule = 2
    check(has(s, "導航：需要定位模組") and not has(s, "方向箭頭"), "summary: module rule names the module; the arrow has no rule of its own")
    check(has(s, "照明：需要照明模組"), "summary: light rule")
    check(has(s, "擴充槽：目前沒有經濟系統，暫時改用解鎖卡"), "summary: economy tier without Economy falls back to cards")
    check(has(s, "電池：滿電約 72 小時（現實時間），離線時不耗電，暫停時不耗電"), "summary: battery line")
    check(has(s, "模組耗電：建議值，開燈時 +100%"), "summary: drains at defaults")
    check(has(s, "戰利品：7 款地圖手錶都會出現"), "summary: all seven styles in loot")
    check(has(s, "殭屍掉落：13 條規則，每隻最多 1 件") and has(s, "掉落的地圖手錶：25% 已裝 1～2 個模組"), "summary: drops, preload line")
    check(has(s, "充電：只能換電池"), "summary: charge defaults to battery swaps only")
    s = M.summary(base, true)
    check(has(s, "擴充槽：租用每 7 天 60 倖存幣，或買斷 400 倖存幣"), "summary: rent and buy with Economy")
    check(has(s, "核心槽：租用每 7 天 300 倖存幣，或買斷 2,400 倖存幣"), "summary: thousands separator")
    check(has(s, "負重槽 I：租用每 7 天 60 倖存幣，或買斷 400 倖存幣") and has(s, "負重槽 II：租用每 7 天 150 倖存幣，或買斷 1,200 倖存幣")
        and has(s, "負重槽 III：租用每 7 天 300 倖存幣，或買斷 2,400 倖存幣"), "summary: one line per carry slot with its own price")
    check(has(s, "負重核心：I／II／III 各 +1／2／3 格，三顆全裝 +6 格（+75%）"), "summary: carry cores at defaults")
    check(has(s, "節能核心：耐力消耗 -25%、恢復 +30%，沒電保留小地圖"), "summary: power-saver core at defaults")
    local k = M.copy(base)
    k.sb.WeightUnits2, k.sb.WeightUnits3, k.sb.EcoEnduranceDrain, k.sb.EcoKeepsMap = 4, 2, 0, false
    k.sb.LootWeight1, k.sb.LootPaws = true, false
    s = M.summary(k, true)
    check(has(s, "負重核心：I／II／III 各 +1／4／2 格，三顆全裝 +7 格（+87.5%）") and has(s, "節能核心：耐力恢復 +30%")
        and not find(s, "沒電保留小地圖"), "summary: tuned carry units add up (fractional %), regen only, no keep-minimap")
    check(has(s, "戰利品：6 款地圖手錶會出現"), "summary: a carry-core loot switch does not count as a watch style")
    k.sb.EcoEnduranceRegen, k.sb.EcoEnduranceDrain, k.sb.EcoKeepsMap = 0, 40, true
    check(has(M.summary(k, true), "節能核心：耐力消耗 -40%，沒電保留小地圖"), "summary: drain only, keeps the minimap")
    k.sb.EcoEnduranceDrain, k.sb.WeightEnabled = 0, false
    s = M.summary(k, true)
    check(has(s, "節能核心：只讓整支錶耗電減半，沒電保留小地圖") and has(s, "負重核心：關閉")
        and not find(s, "三顆全裝"), "summary: both endurance bonuses off; carry cores off is one line")
    k.sb.EcoKeepsMap = false
    check(has(M.summary(k, true), "節能核心：只讓整支錶耗電減半"), "summary: power-saver core with every option off")
    local d = M.copy(base)
    d.sb.SlotAdvBuy, d.sb.SlotAdvRent = false, false
    d.sb.DrainLedger, d.sb.ZombieDrops, d.sb.LootPaws = 30, false, false
    d.sb.ChargeCar, d.sb.CarHours, d.sb.ChargeHouse, d.sb.HouseHours = true, 6, false, 12
    s = M.summary(d, true)
    check(has(s, "進階槽：經濟系統，但買斷和租用都沒有開放"), "summary: economy with nothing on sale")
    check(has(s, "模組耗電：已調整 1 項，開燈時 +100%"), "summary: tuned drains counted")
    check(has(s, "殭屍掉落：關閉") and not find(s, "已裝 1～2 個模組") and has(s, "戰利品：6 款地圖手錶會出現"),
        "summary: drops off (no preload line), six styles")
    d.sb.ZombieDrops, d.sb.ZombiePreload = true, 0
    check(not find(M.summary(d, true), "已裝 1～2 個模組"), "summary: preload 0 has no line")
    d.sb.ZombiePreload = 100
    check(find(M.summary(d, true), "100% 已裝 1～2 個模組"), "summary: preload line with the chance")
    for _, k in ipairs({ "RulePoi", "RuleNav", "RuleShare", "RuleScan", "RuleZombie" }) do d.sb[k] = 4 end
    d.sb.RuleLight = 2
    check(not find(M.summary(d, true), "已裝 1～2 個模組"), "summary: every general module's feature off, nothing to preload, no line")
    d.sb.RuleLight = 1
    check(find(M.summary(d, true), "已裝 1～2 個模組"), "summary: one feature left on, preload line back")
    local savedDrops = d.drops
    d.drops = {}
    for _, r in ipairs(savedDrops) do
        if string.sub(r.item, 1, 6) ~= "watch:" then d.drops[#d.drops + 1] = r end
    end
    check(#d.drops < #savedDrops and not find(M.summary(d, true), "已裝 1～2 個模組"), "summary: no rule drops a watch, no preload line")
    d.drops = savedDrops
    for _, k in ipairs({ "RulePoi", "RuleNav", "RuleShare", "RuleScan", "RuleZombie" }) do d.sb[k] = base.sb[k] end
    d.sb.ZombiePreload = base.sb.ZombiePreload
    d.sb.ZombieDrops = false
    check(has(s, "充電：車上約 6 小時充滿"), "summary: charge line names the car hours")
    check(has(s, "沒電時：所有功能停用"), "summary: dead mode line")
    d.sb.SlotExtCard = true
    check(has(M.summary(d, true), "擴充槽：租用每 7 天 60 倖存幣，或買斷 400 倖存幣，也接受解鎖卡"),
        "summary: economy tier that also takes unlock cards")
    d.sb.SlotCoreCurrency, d.sb.SlotCoreRentDays = 2, 30
    s = M.summary(d, true)
    check(has(s, "核心槽：租用每 30 天 300 貓幣，或買斷 2,400 貓幣")
        and has(s, "擴充槽：租用每 7 天 60 倖存幣，或買斷 400 倖存幣，也接受解鎖卡"),
        "summary: each tier shows its own currency and period")
    d.sb.NeedBattery = false
    s = M.summary(d, true)
    check(has(s, "電池：不需要電池，地圖手錶不會沒電") and not find(s, "充電：") and not find(s, "沒電時："),
        "summary: no battery needed replaces the battery, drain and charge lines")
    d.sb.Enabled = false
    s = M.summary(d, true)
    check(#s == 1 and s[1].id == "system" and str(s[1]) == "地圖手錶：已停用，所有功能都和現在一樣，不需要錶",
        "summary: disabled is a single row")
end

-- ===== 3. 這次會改變什麼（原本 → 改成）=====
do
    local d = M.copy(base)
    local lines, warn, n = M.diff(base, d)
    check(#lines == 0 and n == 0 and not warn, "diff: nothing changed")
    do
        local first, second = d.drops[1], d.drops[2]
        d.drops[1], d.drops[2] = second, first
        local moved, _, count, tabs = M.diff(base, d)
        check(count == 1 and tabs[1] == "zombies" and find(moved, "#1, #2 改成 #2, #1") and M.payload(base, d, 1, "order", moved).lists.zombieDrops[1].item == second.item,
            "swapping two drops shows the old and new positions in review and sends the new order")
        d.drops[1], d.drops[2] = first, second
        local sentence = M.ruleSentence
        local calls = 0
        M.ruleSentence = function() calls = calls + 1; return "label " .. calls end
        check(select(3, M.diff(base, d)) == 0 and not M.payload(base, d, 1, "labels", {}).lists.zombieDrops,
            "changing only translated labels does not create a drop edit")
        M.ruleSentence = function() return "same label" end
        local copy = M.copy(d)
        table.insert(copy.drops, 1, first)
        check(select(3, M.diff(d, copy)) == 1, "one duplicate inserted does not move the later rules")
        copy.drops[2], copy.drops[3] = copy.drops[3], copy.drops[2]
        check(select(3, M.diff(d, copy)) > 0, "duplicate retained under identical translations")
        local r = { group = "custom", item = "battery", outfits = { "A" }, chance = 1 }
        d.drops, copy.drops = { r }, { { group = "custom", item = "battery", outfits = { "B" }, chance = 1 } }
        check(select(3, M.diff(d, copy)) > 0 and M.payload(d, copy, 1, "custom", {}).lists.zombieDrops[1].outfits[1] == "B",
            "different raw custom outfits remain distinguishable with identical labels")
        M.ruleSentence = sentence
        r.chance = 1.0004
        copy.drops[1].outfits[1] = "A"
        check(select(3, M.diff(d, copy)) > 0, "equal rounded percentages do not hide a changed probability")
        d = M.copy(base)
        table.insert(d.drops, table.remove(d.drops, 1))
        check(select(3, M.diff(base, d)) > 0, "moving the first rule to the end changes priority")
        table.insert(d.drops, 1, first)
        check(select(3, M.diff(d, base)) == 1, "removing one duplicate does not also reorder the rest")
        local abc, bca = M.copy(base), M.copy(base)
        abc.drops, bca.drops = { first, second, r }, { second, r, first }
        check(find(M.diff(abc, bca), "#1, #2, #3 改成 #3, #1, #2"), "audit maps each old rank to its new rank, not the inverse")
        bca.drops = { second, first, second, r }
        check(select(3, M.diff(abc, bca)) == 1, "inserting a later rule at the front does not reorder existing rules")
        bca.drops = { second, second, r }
        check(select(3, M.diff(abc, bca)) == 2, "editing to a duplicate only removes and adds")
        bca.drops = { r, second }
        local mixed = M.diff(abc, bca)
        check(#mixed == 2 and find(mixed, "#3 改成 #1"), "deleting and swapping only lists retained rules at their real positions")
        local many = M.copy(base)
        for i = 1, 200 do many.drops[i] = { group = "all", item = "battery", chance = i / 2 } end
        local reversed = M.copy(many)
        for i = 1, 200 do reversed.drops[i] = many.drops[201 - i] end
        local order = M.diff(many, reversed)
        local fits = #order <= A.MAX_CHANGES
        for _, line in ipairs(order) do if #line > A.MAX_TEXT then fits = false end end
        check(fits and find(order, "#200") and find(order, "#1,"), "200 reversed rules fit the audit limits")
        d = M.copy(base)
    end
    d.sb.FullHours = 48
    d.sb.RuleZombie = 4
    d.sb.LootModuleAmount = 1
    d.sb.SlotCoreRentPrice = 500
    table.remove(d.drops, 1)
    d.drops[#d.drops + 1] = { group = "custom", outfits = { "HazardSuit", "Bandit" }, item = "card:core", chance = 0.5 }
    lines, warn, n = M.diff(base, d)
    check(has(lines, "滿電可用時間（小時）：從 72 改成 48（所有地圖手錶的剩餘時間照比例改變）"), "diff: full hours with note")
    check(has(lines, "殭屍點位：從 需要偵測模組 改成 關閉這個功能（所有人都用不到）"), "diff: rule names both sides")
    check(has(lines, "戰利品：模組的數量：從 一般 改成 很少"), "diff: enum uses the sandbox option names")
    check(find(lines, "核心槽：每期租金：從 300 改成 500") ~= nil, "diff: price")
    check(has(lines, "刪除掉落規則：所有殭屍每隻有 0.2% 機率掉落ValuTech 地圖手錶")
        or find(lines, "刪除掉落規則：所有殭屍每隻有 0.2% 機率掉落") ~= nil, "diff: removed drop rule as a sentence")
    check(find(lines, "新增掉落規則：穿 HazardSuit, Bandit 的殭屍每隻有 0.5% 機率掉落") ~= nil, "diff: added custom rule")
    check(warn and lines[#lines]:find("重新同意", 1, true) ~= nil and n == #lines - 1,
        "diff: rent price change warns about re-consent (Phase 6 D3), last line, not counted")
    -- 每一行標上它在哪一頁（頁籤標記、檢查窗分組）；第三方耗電＝電池、逐項倍率＝取得方式
    d.loot[M.lootGroups()[1].rows[1].type] = 2
    d.drains.someAddon = 50
    local tabs
    lines, warn, n, tabs = M.diff(base, d)
    local tabOf = {}
    for i = 1, n do tabOf[lines[i]] = tabs[i] end
    local function tabFor(pat) local l = find(lines, pat); return l and tabOf[l] end
    check(#tabs == n and tabFor("滿電可用時間") == "battery" and tabFor("殭屍點位") == "features"
        and tabFor("模組的數量") == "acquire" and tabFor("核心槽：每期租金") == "slots" and tabFor("新增掉落規則") == "zombies"
        and tabFor("刪除掉落規則") == "zombies" and tabFor("someAddon") == "battery" and tabFor("的戰利品倍率") == "acquire",
        "diff: every line carries its tab, parallel to the lines; the warning line has none")
    local TABN, noTab = {}, {}
    for _, id in ipairs({ "overview", "features", "slots", "battery", "cores", "acquire", "zombies" }) do TABN[id] = true end
    for _, f in ipairs(M.FIELDS) do if not TABN[M.FIELD[f[1]].tab] then noTab[#noTab + 1] = f[1] end end
    check(#noTab == 0 and M.FIELD.Enabled.tab == "overview" and M.FIELD.SlotAddonAutoRenew.tab == "slots"
        and M.FIELD.ZombiePreload.tab == "zombies" and M.FIELD.CraftLevel.tab == "acquire",
        "every sandbox field has a tab: " .. table.concat(noTab, ", "))
    -- 每一級自己的幣別、天數是條款（要重新同意）；重試、提醒、自動續租不是
    local t = M.copy(base)
    t.sb.SlotAdvRetryHours, t.sb.SlotAdvReminderHours, t.sb.SlotAdvAutoRenew = 48, 0, false
    lines, warn = M.diff(base, t)
    check(has(lines, "進階槽：到期後續租重試時間（小時）：從 24 改成 48") and has(lines, "進階槽：到期前提醒（小時）：從 24 改成 0")
        and has(lines, "進階槽：允許自動續租：從 開 改成 關") and not warn,
        "diff: one tier's retry, reminder and auto-renew, no re-consent warning")
    t.sb.SlotAdvCurrency = 2
    lines, warn = M.diff(base, t)
    check(has(lines, "進階槽：幣別：從 倖存幣 改成 貓幣") and warn, "diff: a tier's currency is a term (re-consent warning)")
    t = M.copy(base)
    t.sb.SlotAddonRentDays = 30
    _, warn = M.diff(base, t)
    check(warn, "diff: the add-on default period is a term too")
    local c = M.copy(base)
    c.sb.NeedBattery, c.sb.DeadMode, c.sb.CraftLevel = false, 2, 5
    lines = M.diff(base, c)
    check(has(lines, "需要電池：從 開 改成 關") and has(lines, "沒電時：從 所有功能停用 改成 只保留小地圖")
        and has(lines, "製作需要的電工等級：從 3 改成 5"), "diff: battery switch, dead mode and craft level")
    -- 核心頁的欄位：照沙盒名稱寫「原本 → 改成」；負重槽的租金、幣別、天數也是條款，重試、提醒不是
    local w = M.copy(base)
    w.sb.WeightEnabled, w.sb.WeightUnits1, w.sb.DrainWeight3 = false, 2, 50
    w.sb.LootWeight2, w.sb.EcoKeepsMap, w.sb.EcoEnduranceDrain, w.sb.EcoEnduranceRegen = true, false, 0, 120
    lines, warn, n = M.diff(base, w)
    check(n == 7 and not warn and has(lines, "啟用負重核心：從 開 改成 關") and has(lines, "負重核心 I 的加成（格）：從 1 改成 2")
        and has(lines, "負重核心 III 耗電（%）：從 300 改成 50")
        and has(lines, "負重核心 II 出現在戰利品中：從 關 改成 開") and has(lines, "節能核心：沒電時保留小地圖：從 開 改成 關")
        and has(lines, "節能核心：耐力消耗減少（%）：從 25 改成 0") and has(lines, "節能核心：耐力恢復增加（%）：從 30 改成 120"),
        "diff: one line per changed core field, no re-consent warning")
    t = M.copy(base)
    t.sb.SlotWt1RetryHours = 48
    lines, warn = M.diff(base, t)
    check(has(lines, "負重槽 I：到期後續租重試時間（小時）：從 24 改成 48") and not warn, "diff: carry slot retry hours are not a term")
    t.sb.SlotWt2RentPrice = 200
    lines, warn = M.diff(base, t)
    check(has(lines, "負重槽 II：每期租金：從 150 改成 200") and warn, "diff: carry slot rent is a term (re-consent warning)")
    t = M.copy(base)
    t.sb.SlotWt3Currency = 2
    lines, warn = M.diff(base, t)
    check(has(lines, "負重槽 III：幣別：從 倖存幣 改成 貓幣") and warn, "diff: carry slot currency is a term")
    t = M.copy(base)
    t.sb.SlotWt3RentDays = 14
    _, warn = M.diff(base, t)
    check(warn, "diff: carry slot period is a term")
    check(#missingKeys == 0, "every admin text key exists in CH: " .. table.concat(missingKeys, ", "))
end

-- ===== 4. 快速方案 =====
do
    local d = M.copy(base)
    M.applyPreset(d, "easy")
    check(d.sb.FullHours == 168 and d.sb.MinimapRule == 2 and d.sb.RuleNav == 1 and d.sb.SlotCore == 1
        and d.sb.SlotWt1 == 1 and d.sb.SlotWt2 == 1 and d.sb.SlotWt3 == 1
        and d.sb.SlotAddon == 1 and d.sb.RuleLight == 1 and d.sb.DeadMode == 2,
        "preset easy: 7 days, minimap needs a watch, rest free, slots (carry slots too) free, minimap kept when dead")
    check(M.T("Preset_easy_desc"):find("沒電時保留小地圖", 1, true) ~= nil, "preset easy text says the minimap stays")
    M.applyPreset(d, "hard")
    check(d.sb.FullHours == 24 and d.sb.RuleNav == 3 and d.sb.SlotCore == 1 and d.sb.SlotWt2 == 1 and d.sb.DeadMode == 1,
        "preset hard: 1 day, modules, keeps slot modes, everything off when dead")
    check(not M.applyPreset(d, "nope"), "unknown preset refused")
end

-- ===== 5. 送出內容與驗證 =====
do
    local d = M.copy(base)
    d.sb.FullHours = 48
    local args = M.payload(base, d, 7, "why", { "x" })
    local nLists = 0
    for _ in pairs(args.lists) do nLists = nLists + 1 end
    check(args.expected == 7 and args.sandbox == 1 and nLists == 0, "payload: sandbox only, no list sections")
    d.drops[1].chance = 3
    args = M.payload(base, d, 7, "why", { "x" })
    check(args.lists.zombieDrops and #args.lists.zombieDrops == 13 and args.lists.zombieDrops[1].outfits == nil,
        "payload: changed drops sent in the file shape")
    check(M.problems(d) == 0, "valid draft has no problems")
    d.sb.FullHours = 0
    d.drops[2].chance = 101
    d.drops[3].group = "custom"
    check(M.problems(d) == 3, "problems: out-of-range hours, chance over 100, custom rule without outfits")
    local c = M.copy(base)
    c.sb.WeightUnits2, c.sb.WeightUnits3, c.sb.EcoEnduranceDrain, c.sb.EcoEnduranceRegen, c.sb.DrainWeight1 = -1, 9, 101, 2.5, 1001
    c.sb.LootWeight3 = "yes"
    check(M.problems(c) == 6, "problems: every out-of-range core value (units -1 and 9, drain 101, regen 2.5, 1001%, loot not bool)")
    c = M.copy(base)
    c.sb.WeightUnits2, c.sb.WeightUnits3, c.sb.EcoEnduranceDrain, c.sb.EcoEnduranceRegen = 0, 8, 100, 300
    check(M.problems(c) == 0, "problems: core values at their limits are fine")
    c.sb.WeightEnabled, c.sb.SlotWt2RentPrice = false, 999
    local ch = M.sandboxChanges(base, c)
    local got = {}
    for _, x in ipairs(ch) do got[x[1]] = x[2] end
    args = M.payload(base, c, 7, "why", { "x" })
    check(#ch == 6 and args.sandbox == 6 and got.WeightUnits3 == 8 and got.WeightUnits2 == 0 and got.EcoEnduranceDrain == 100
        and got.EcoEnduranceRegen == 300 and got.WeightEnabled == false and got.SlotWt2RentPrice == 999,
        "payload: new sandbox values counted and carried (false included)")
    check(M.parseOutfits("HazardSuit, Bandit")[2] == "Bandit" and M.parseOutfits("bad name!") == nil
        and M.parseOutfits("  ") == nil, "outfit list parsing")
end

-- ===== 6. 伺服器：權限、驗證、版本、審計、推送 =====
local admin = F.player("boss")
admin.role = role({ SandboxOptions = true })
local gm = F.player("gm1")
gm.role = role({ AddItem = true })
local plain = F.player("joe")
local auditPath = "MinidoracatWatch/servertest/admin-audit.log"
local cfgPath = "MinidoracatWatch/servertest/server-settings.json"

check(W.isSettingsAdmin(admin) and not W.isSettingsAdmin(gm) and not W.isSettingsAdmin(plain),
    "permission: SandboxOptions capability only (gm and players refused)")
F.mode = "sp"
check(W.isSettingsAdmin(plain), "permission: the single player is the admin")
F.mode = "server"

local st = A.state()
local rev0 = st.rev
check(type(rev0) == "number" and #st.zombieDrops == 13 and FS[cfgPath] ~= nil, "state: revision, default drops, file written")

local function req(lists, extra)
    local a = { expected = Cfg.revision, reason = "balance", changes = { "a: 1 to 2" }, lists = lists, sandbox = 0 }
    for k, v in pairs(extra or {}) do a[k] = v end
    return a
end
do
    local fileBefore = FS[cfgPath]
    local r = A.apply(gm, req({ moduleDrains = { weather = 10 } }))
    check(r.ok == false and r.code == "denied" and FS[cfgPath] == fileBefore and FS[auditPath] == nil,
        "denied: gm cannot change settings, file and audit untouched")
    r = A.apply(plain, req({ moduleDrains = { weather = 10 } }))
    check(r.code == "denied", "denied: a plain player")
    check(A.apply(admin, req({ moduleDrains = { weather = 10 } }, { reason = "   " })).code == "reason", "reason required")
    check(A.apply(admin, req({ bogus = {} })).code == "bad_request", "unknown list section refused")
    check(A.apply(admin, req({ moduleDrains = { weather = 10 } }, { changes = { 5 } })).code == "bad_request",
        "change lines must be text")
    check(A.apply(admin, req({}, { sandbox = 0 })).code == "bad_request", "empty request refused")
    local revBefore = Cfg.revision
    r = A.apply(admin, req({ zombieDrops = { { group = "all", item = "battery", chance = 150 } } }))
    check(r.code == "invalid" and FS[cfgPath] == fileBefore and Cfg.revision == revBefore,
        "invalid: chance 150 refused, file and revision unchanged")
    r = A.apply(admin, req({ moduleDrains = { ledger = 5 } }))
    check(r.code == "invalid" and r.problems[1]:find("built in", 1, true), "invalid: built-in module drain belongs to the sandbox")
    r = A.apply(admin, req({ moduleDrains = { weather = 2.5 } }))
    check(r.code == "invalid", "invalid: drain must be a whole number")
    r = A.apply(admin, req({ addonSlots = { ext = { mode = "free" } } }))
    check(r.code == "invalid", "invalid: built-in slot in addonSlots")
    r = A.apply(admin, req({ addonSlots = { weather = { mode = "gratis" } } }))
    check(r.code == "invalid", "invalid: unknown mode")
    r = A.apply(admin, req({ addonSlots = { weather = { mode = "econ", buyPrice = 0 } } }))
    check(r.code == "invalid", "invalid: price below 1")
    r = A.apply(admin, req({ addonSlots = { weather = { mode = "econ", card = "yes" } } }))
    check(r.code == "invalid", "invalid: card must be true or false")
    for _, c in ipairs({ { "currency", "gold" }, { "rentDays", 0 }, { "rentDays", 366 }, { "retryHours", 169 },
        { "reminderHours", -1 }, { "autoRenew", "yes" } }) do
        r = A.apply(admin, req({ addonSlots = { weather = { mode = "econ", [c[1]] = c[2] } } }))
        check(r.code == "invalid", "invalid: per-slot " .. c[1] .. " = " .. tostring(c[2]))
    end
    r = A.apply(admin, req({ moduleDrains = { weather = 10 }, zombieDrops = { { group = "army", item = "nope", chance = 1 } } }))
    check(r.code == "invalid" and Cfg.get("moduleDrains").weather == nil,
        "invalid: one bad section rejects the whole request (valid section not applied)")
    writeFails = true
    r = A.apply(admin, req({ moduleDrains = { weather = 10 } }))
    writeFails = false
    check(r.code == "write_failed" and Cfg.get("moduleDrains").weather == nil, "write failure: nothing applied")
    local submission = req({ moduleDrains = { weather = 18 } }, { reason = "settings file unavailable" })
    writeFails = cfgPath
    r = A.apply(admin, submission)
    writeFails = false
    local log = FS[auditPath]
    check(r.code == "write_failed" and r.rev == submission.expected + 1 and Cfg.get("moduleDrains").weather == nil
        and FS[cfgPath] == fileBefore and log:find("settings file unavailable", 1, true), "logged request consumes its revision even if the settings write fails")
    check(A.apply(admin, submission).code == "conflict" and FS[auditPath] == log, "retrying a logged request cannot reuse the revision")
    local missing = req({}, { sandbox = 1, reason = "silent failure" })
    writeFails = "silent"
    r = A.apply(admin, missing)
    writeFails = false
    check(r.code == "write_failed" and Cfg.revision == missing.expected and FS[auditPath] == log,
        "a silently dropped audit append cannot authorize a sandbox packet")
end

-- 成功、版本、審計、推送
do
    F.reset()
    local rev = Cfg.revision
    local r = A.apply(admin, req({ moduleDrains = { weather = 40 },
        addonSlots = { weather = { mode = "econ", buy = false, rentPrice = 90, currency = "cat", rentDays = 14 } } },
        { reason = "balance pass", sandbox = 2 }))
    check(r.ok and r.rev == rev + 1 and Cfg.revision == rev + 1, "applied: revision +1")
    check(Cfg.get("moduleDrains").weather == 40 and Cfg.get("addonSlots").weather.rentPrice == 90, "applied: values live")
    check(FS[cfgPath]:find('"moduleDrains"', 1, true) and FS[cfgPath]:find('"rentPrice": 90', 1, true)
        and FS[cfgPath]:find('"currency": "cat"', 1, true) and FS[cfgPath]:find('"rentDays": 14', 1, true)
        and not FS[cfgPath]:find("outfitSet", 1, true), "applied: written to the settings file (file shape only)")
    local audit = FS[auditPath] or ""
    check(audit:find("[REQUEST ", 1, true) and audit:find("boss (revision " .. (rev + 1) .. "): balance pass", 1, true)
        and audit:find("  - a: 1 to 2", 1, true),
        "audit: who, revision, reason and the change lines")
    local pushed = nil
    for _, c in ipairs(F.serverCmds) do if c.command == W.CMD_LISTS and c.broadcast then pushed = c.args end end
    check(pushed and pushed.moduleDrains.weather == 40 and pushed.addonSlots.weather.mode == "econ",
        "lists broadcast to every client after a change")
    -- 衝突：兩位管理員從同一個版本開始
    local admin2 = F.player("boss2")
    admin2.role = role({ SandboxOptions = true })
    local start = Cfg.revision
    local a1 = req({ moduleDrains = { weather = 50 } })
    local a2 = req({ moduleDrains = { weather = 60 } })
    check(A.apply(admin, a1).ok, "conflict: first admin applies")
    local before = FS[cfgPath]
    r = A.apply(admin2, a2)
    check(r.ok == false and r.code == "conflict" and r.rev == start + 1 and FS[cfgPath] == before
        and Cfg.get("moduleDrains").weather == 50, "conflict: second admin with the old revision is refused, no overwrite")
    -- 只改沙盒也換版本
    local sbOnly = req(nil, { sandbox = 1 })
    r = A.apply(admin2, sbOnly)
    check(r.ok and Cfg.revision == start + 2, "sandbox-only apply bumps the revision too")
    check(A.apply(admin, req(nil, { sandbox = 1, expected = start + 1 })).code == "conflict",
        "conflict: a stale sandbox-only apply is refused")
    -- 手改設定檔：下一次讀取就換版本，舊畫面送出被擋
    local mid = Cfg.revision
    FS[cfgPath] = FS[cfgPath]:gsub('"weather": 50', '"weather": 55')
    r = A.apply(admin, req({ moduleDrains = { weather = 70 } }, { expected = mid }))
    check(r.code == "conflict" and Cfg.get("moduleDrains").weather == 55, "hand-edited file: new revision, stale apply refused")
end

-- 指令（MP）：一般玩家偽造 adminSet／adminGet 被拒、回 denied；管理員拿得到 state
do
    F.reset()
    F.now = F.now + 1000
    local before = FS[cfgPath]
    A.onClientCommand(W.MODULE, W.CMD_ADMIN_SET, plain, req({ moduleDrains = { weather = 1 } }))
    A.onClientCommand(W.MODULE, W.CMD_ADMIN_GET, gm, {})
    local denied = 0
    for _, c in ipairs(F.serverCmds) do
        if c.command == W.CMD_ADMIN_RESULT and c.args.code == "denied" then denied = denied + 1 end
        check(c.command ~= W.CMD_ADMIN_STATE, "no state sent to a non-admin")
    end
    check(denied == 2 and FS[cfgPath] == before, "forged admin commands: refused with denied, file unchanged")
    F.reset()
    A.onClientCommand(W.MODULE, W.CMD_ADMIN_GET, admin, {})
    local stateCmd = F.serverCmds[1]
    check(stateCmd and stateCmd.command == W.CMD_ADMIN_STATE and stateCmd.player == admin and stateCmd.args.to == "boss"
        and stateCmd.args.rev == Cfg.revision, "admin gets the state with the current revision")
    F.reset()
    A.onClientCommand(W.MODULE, W.CMD_LISTS_REQ, plain, {})
    check(F.serverCmds[1] and F.serverCmds[1].command == W.CMD_LISTS and F.serverCmds[1].player == plain,
        "any player can ask for the lists (gates need them)")
end

-- ===== 7. 清單的效果：第三方耗電、逐槽設定（閘門與 Economy 方案）=====
do
    MinidoracatWatchAPI.registerWatchModule({ id = "weather", name = "Weather", class = "standard", drain = 15,
        item = "TestMod.Weather" })
    MinidoracatWatchAPI.registerWatchSlot({ id = "weather", name = "Weather Slot", accepts = { "standard" },
        price = { rent = 80, days = 7, buy = 600 } })
    local def = W.modules.weather
    check(W.moduleDrain(def) == 55, "moduleDrains overrides a third-party module's drain")
    local slot = W.slotById.weather
    check(W.slotModeValue(slot) == 3, "addonSlots overrides SlotAddon for that slot")
    require "MinidoracatWatch_Pay"
    F.load("server/MinidoracatWatch_Economy.lua")
    local plan = W.Econ.planValues(slot, false)
    check(plan.permanentEnabled == false and plan.rentalEnabled == true and plan.rentalPrice == 90
        and plan.permanentPrice == 600 and plan.rentalCurrency == "cat" and plan.permanentCurrency == "cat"
        and plan.rentalDays == 14 and plan.graceHours == 24 and plan.autoRenewAllowed == true,
        "Economy plan uses the per-slot settings (currency, period included), unset fields fall back to SlotAddon*")
    Cfg.save({ addonSlots = {} })
    check(W.slotModeValue(slot) == 1 and W.Econ.planValues(slot, false).rentalPrice == 80,
        "without a per-slot entry the slot follows SlotAddon again")
    -- 客戶端：收廣播、只收認得的形狀
    F.mode = "client"
    F.load("client/MinidoracatWatch_AdminUI.lua")
    local AU = MinidoracatWatchAdminUI
    AU.onLists({ moduleDrains = { weather = 33, bad = "x" }, addonSlots = { weather = { mode = "off", rentPrice = "9" },
        other = { mode = "nope" } } })
    check(W.listValue("moduleDrains").weather == 33 and W.listValue("moduleDrains").bad == nil, "client keeps valid drains")
    check(W.slotModeValue(slot) == 4 and W.listValue("addonSlots").weather.rentPrice == nil
        and W.listValue("addonSlots").other == nil, "client keeps valid slot entries only")
    AU.onLists({ moduleDrains = { weather = 33 }, addonSlots = { weather = { mode = "econ", buy = false, card = true } } })
    local we = W.listValue("addonSlots").weather
    check(we.buy == false and we.card == true and W.slotCardAlso(slot) == true,
        "client keeps false booleans and the per-slot card switch")
    check(W.moduleDrain(def) == 33, "client drain factor follows the server lists")
    -- 齒輪分類：主 MOD 太舊（< 3）就不註冊
    MinidoracatMiniMapAPI = { settingsApiVersion = 2, registerSettingsSection = function() return true end }
    AU.register()
    check(AU.registered == false, "settings category needs settingsApiVersion >= 3")
    local got = nil
    MinidoracatMiniMapAPI = { settingsApiVersion = 4, registerSettingsSection = function(id, spec) got = spec; return true end }
    AU.register()
    admin.pn, plain.pn = 0, 1
    check(AU.registered and got and got.visible(0) == false, "category hidden from a client without the permission role")
    check(got.icon == "settings" and got.group == "admin" and got.order == 12,
        "category spec carries the v5 icon/group/order (admin group, order 12)")
    local sv = admin.role
    F.players = { admin, plain }
    check(got.visible(0) == true and got.visible(1) == false, "category visible to the admin only")
    admin.role = sv
    F.mode = "server"
end

-- ===== 8. 取得方式的數量套到分佈表 =====
do
    local list = {}
    for name in pairs(L.TABLES) do list[name] = { items = { "Base.Spoon", 5 } } end
    resetSandbox()
    local sig = L.signature()
    check(sig == "1111111111000|331", "loot signature carries the three amounts (cards default to very few, carry cores off)")
    L.apply(list, sig)
    local function weight(tbl, item)
        local items = list[tbl].items
        for i = 1, #items, 2 do if items[i] == item then return items[i + 1] end end
        return nil
    end
    check(weight("ElectronicStoreMisc", "MinidoracatWatch.Module_Ledger") == 1, "normal amount keeps the base weight")
    check(math.abs(weight("ElectronicStoreMisc", W.CARD_TYPES.ext) - 0.025) < 1e-12, "cards default to very few: x0.25")
    NATIVE["MinidoracatWatch.LootModuleAmount"] = 1
    NATIVE["MinidoracatWatch.LootCardAmount"] = 4
    NATIVE["MinidoracatWatch.LootWatchAmount"] = 2
    sig = L.signature()
    L.apply(list, sig)
    check(sig == "1111111111000|214", "signature follows the native options")
    check(weight("ElectronicStoreMisc", "MinidoracatWatch.Module_Ledger") == 0.25, "very few modules: x0.25")
    check(weight("ElectronicStoreMisc", W.CARD_TYPES.ext) == 0.2, "many cards: x2")
    check(weight("StoreDisplayWatches", W.watchType("ValuTech")) == 2, "few watches: x0.5")
    check(weight("ElectronicStoreMisc", "Base.Spoon") == 5, "vanilla entries untouched")
    local n = 0
    for _, it in ipairs(list.ElectronicStoreMisc.items) do if it == "MinidoracatWatch.Module_Ledger" then n = n + 1 end end
    check(n == 1, "re-applying does not duplicate entries")
    -- 輪詢：數量變了就重排並 Parse
    ProceduralDistributions = { list = list }
    L.applied = "1111111111000|333"
    parses = 0
    L.sync(true)
    check(parses == 1 and L.applied == "1111111111000|214", "amount change reparses the distributions")
    NATIVE["MinidoracatWatch.LootModuleAmount"], NATIVE["MinidoracatWatch.LootCardAmount"] = 3, 1
    NATIVE["MinidoracatWatch.LootWatchAmount"] = 3
end

-- ===== 9. 沙盒套用：單機 set＋toLua、MP 複本＋sendToServer =====
do
    resetSandbox()
    F.mode = "sp"
    toLuaCalls = 0
    M.applySandbox({ { "FullHours", 48 }, { "DrainOffline", true } })
    check(NATIVE["MinidoracatWatch.FullHours"] == 48 and SB.FullHours == 48 and SB.DrainOffline == true and toLuaCalls == 1,
        "single player: native options set and SandboxVars refreshed (toLua)")
    F.mode = "client"
    resetSandbox()
    sent = nil
    M.applySandbox({ { "ZombieDropCap", 3 } })
    check(sent and sent["MinidoracatWatch.ZombieDropCap"] == 3 and sent["MinidoracatWatch.FullHours"] == 72
        and NATIVE["MinidoracatWatch.ZombieDropCap"] == 1, "MP: a copy with the change is sent; local options wait for the server")
    sent = nil
    M.applySandbox({})
    check(sent == nil, "nothing to send without sandbox changes")
    F.mode = "server"
end

-- ===== 10. 管理員視窗電池頁：充電時數列（真的 AU.build＋框架替身）=====
-- 時數在開關下一列、標籤起點對齊開關文字（框架 Checkbox：toggle 36＋間距 8）、欄位＋單位收在自己的半欄；
-- 開關關閉時時數欄停用，打開才可用。字寬替身：每個字 7px。
do
    F.mode = "sp"
    local FH, TEXT_X = 15, 44
    local function mw(s) return utf8.len(s) * 7 end
    function getTextManager() return { getFontHeight = function() return FH end, MeasureStringX = function(_, _, s) return mw(s) end } end
    function getCore() return { getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end } end
    function getScriptManager() return { FindItem = function() return nil end } end
    local UI = F.installUI(17)
    for _, k in ipairs({ "dialog", "dropdown", "table", "scrollPanel", "textWrap", "textFieldInvalid" }) do UI.CAPABILITIES[k] = true end
    local Widget = F.Element:derive("FakeAdminWidget")
    function Widget:setEnabled(e) self.enabled = e ~= false end
    function Widget:setChecked(v, silent)
        if v == self.checked then return end
        self.checked = v
        if not silent and self.onChange then self.onChange(self.target, v, self) end
    end
    function Widget:setSelected(id) self.selected = id end
    function Widget:setText(s) self.text = s end
    function Widget:getText() return self.text end
    function Widget:setInvalid(b) self.invalid = b end
    function Widget:contentWidth() return self.width end
    function Widget:setItems(items) self.items = items end
    function Widget:setSelectedIndex() end
    local function widget(o, w, h)
        local e = F.Element.new(Widget, o.x or 0, o.y or 0, o.width or w, o.height or h)
        for k, v in pairs(o) do if e[k] == nil then e[k] = v end end
        e.enabled = true
        return e
    end
    UI.Checkbox = { new = function(o) return widget(o, TEXT_X + mw(o.label or ""), 26) end }
    UI.TextField = { new = function(o) return widget(o, 100, 26) end }
    UI.Dropdown = { new = function(o) return widget(o, 100, 26) end, close = function() end }
    function Widget:scrollToIndex() end
    -- 頁籤的修改標記：記下每頁目前的標題
    UI.Tabs = { new = function(o)
        local t = widget(o, 400, 30)
        t.labels = {}
        function t:setItemLabel(id, label) self.labels[id] = label end
        return t
    end }
    UI.ScrollPanel = { new = function(o) return widget(o, 100, 100) end }
    UI.Table = { new = function(o) return widget(o, 100, 100) end, rowBackground = function() return false end }
    UI.Text = { wrap = function(s) return { s } end,
        fit = function(s, maxW)
            while mw(s) > maxW and utf8.len(s) > 0 do s = s:sub(1, utf8.offset(s, -1) - 1) end
            return s
        end }
    F.load("client/MinidoracatWatch_AdminUI.lua")
    local AU = MinidoracatWatchAdminUI
    check(AU.uiReady == true, "admin window: fake framework satisfies the rev 16 guard")
    local st = { rev = 1, zombieDrops = W.defaultDrops(), moduleDrains = {}, addonSlots = {} }
    local ROW = FH + 16 -- AdminUI：CH＝FH＋10、ROW＝CH＋6
    -- 時數列的文字（欄位那一列、垂直置中）：單位與標籤各兩個，依 x 排
    local function build()
        AU.state = nil
        local S = AU.build(0, F.player("admin"), st)
        local p = S.panes.battery
        local unit = getText("IGUI_MinidoracatWatch_Admin_Unit_hours")
        local labels, units = {}, {}
        for _, t in ipairs(p.texts) do
            if t.y == S.ctrl.CarHours.y + 5 then
                local list = t.text == unit and units or labels
                list[#list + 1] = t
            end
        end
        table.sort(labels, function(a, b) return a.x < b.x end)
        table.sort(units, function(a, b) return a.x < b.x end)
        return S, p, labels, units
    end
    local S, p, labels, units = build()
    local c = S.ctrl
    local half = math.floor(p.width / 2)
    check(#labels == 2 and labels[1].text == "從沒電到充滿約" and #units == 2, "charge hours row: two 'empty to full in about' labels")
    local ok = #labels == 2 and #units == 2
    for i, pair in ipairs({ { c.ChargeCar, c.CarHours, half - 8 }, { c.ChargeHouse, c.HouseHours, p.width } }) do
        local cb, tf, right = pair[1], pair[2], pair[3]
        local l, u = labels[i], units[i]
        ok = ok and l and u and tf.y == cb.y + ROW and l.x == cb.x + TEXT_X and tf.x >= l.x + mw(l.text)
            and u.x >= tf.x + tf.width and u.x + mw(u.text) <= right
    end
    check(ok and c.ChargeHouse.x == half and c.ChargeHouse.y == c.ChargeCar.y,
        "charge switches share a row; hours sit one row below, aligned to the switch text, field and unit inside the half")
    check(c.CarHours.enabled == false and c.HouseHours.enabled == false, "charging off by default: both hours fields disabled")
    c.ChargeCar:setChecked(true)
    check(c.CarHours.enabled == true and c.HouseHours.enabled == false, "vehicle charging on: its hours field enabled, building's not")
    c.ChargeHouse:setChecked(true)
    c.ChargeCar:setChecked(false)
    check(c.CarHours.enabled == false and c.HouseHours.enabled == true, "switches drive their own hours field")
    -- 開著時打了壞值（擋套用）；把開關關掉＝丟掉壞值：文字回 draft、紅框清掉、移出 S.bad，「不合法」訊息跟著清
    c.ChargeCar:setChecked(true)
    c.CarHours.onChange(nil, "abc")
    local blocked = S.bad[c.CarHours] == true and c.CarHours.invalid == true
    S.msg = MinidoracatWatchAdminModel.T("Invalid")
    c.ChargeCar:setChecked(false)
    check(blocked and S.bad[c.CarHours] == nil and c.CarHours.invalid == false
        and c.CarHours.text == tostring(S.draft.sb.CarHours) and S.msg == nil and c.CarHours.enabled == false,
        "switching charging off drops a half-typed bad value: field back to the draft, not blocking apply")
    -- 很長的標籤（德文等）：截短，欄位與單位仍收在左半欄、不壓到右欄
    local saved = TR["IGUI_MinidoracatWatch_Admin_ChargeFull"]
    TR["IGUI_MinidoracatWatch_Admin_ChargeFull"] = string.rep("Ladedauer ", 12)
    S, p, labels, units = build()
    local u = units[1]
    check(#units == 2 and u.x + mw(u.text) <= half - 8 and S.ctrl.CarHours.x + 56 <= u.x
        and mw(labels[1].text) < mw(string.rep("Ladedauer ", 12)), "long label is fitted; the left unit stays left of the right column")
    TR["IGUI_MinidoracatWatch_Admin_ChargeFull"] = saved
    -- 換行替身：依字寬硬切（不丟字）；之後的頁面（槽位、核心、檢查窗）都用這個
    UI.Text.wrap = function(s, width)
        local out, line = {}, ""
        for ch in s:gmatch(utf8.charpattern) do
            if line ~= "" and mw(line .. ch) > width then out[#out + 1], line = line, "" end
            line = line .. ch
        end
        out[#out + 1] = line
        return out
    end
    -- ===== 槽位與價格（設計稿 adminSlots）：左邊槽位清單、右邊一次只顯示選取那個槽位的表單 =====
    -- 表單：開啟方式在最上面；經濟系統的十欄（買斷｜價格｜租用｜租金｜天數｜幣別｜自動續租｜重試｜提醒｜解鎖卡）
    -- 在子 Pane，標籤靠左、控制項靠右；開啟方式不是經濟系統時整塊隱藏
    local SUFFIX = { "Buy", "BuyPrice", "Rent", "RentPrice", "RentDays", "Currency", "AutoRenew", "RetryHours",
        "ReminderHours", "Card" }
    local function slotsPage()
        AU.state = nil
        return AU.build(0, F.player("admin"), st)
    end
    local function under(e, anc)
        while e do
            if e == anc then return true end
            e = e.parent
        end
        return false
    end
    local S2 = slotsPage()
    local ids = {}
    for _, r in ipairs(S2.slotRows) do ids[#ids + 1] = r.id end
    check(table.concat(ids, ",") == "SlotExt,SlotAdv,SlotCore,SlotWt1,SlotWt2,SlotWt3,SlotAddon,addon:weather"
        and S2.slotList and S2.slotList.parent == S2.panes.slots,
        "slots: one list row per tier (carry slots included), the add-on default, then each add-on slot")
    local formOk = true
    for _, r in ipairs(S2.slotRows) do
        local f = S2.slotForms[r.id]
        formOk = formOk and f and f.pane.parent == S2.panes.slots and f.econ.parent == f.pane
            and f.pane.x > S2.slotList.x + S2.slotList.width
        if r.key then
            formOk = formOk and S2.ctrl[r.key].parent == f.pane
            local prev
            for _, sfx in ipairs(SUFFIX) do
                local c = S2.ctrl[r.key .. sfx]
                formOk = formOk and c and c.parent == f.econ and c.x + c.width == f.econ.width and (prev == nil or c.y == prev + ROW)
                prev = c and c.y
            end
        end
    end
    check(formOk, "slots: every tier's mode and ten economy fields live in its own form, controls right-aligned, one per row")
    -- 頁籤標記靠 M.FIELD[k].tab：每個有控制項的沙盒鍵，控制項都真的建在那一頁
    local away, nCtrl = {}, 0
    for _, f in ipairs(M.FIELDS) do
        local c = S2.ctrl[f[1]]
        if c then
            nCtrl = nCtrl + 1
            if not under(c, S2.panes[M.FIELD[f[1]].tab]) then away[#away + 1] = f[1] .. "@" .. M.FIELD[f[1]].tab end
        end
    end
    check(nCtrl > 80 and #away == 0, "every sandbox control sits on the tab its field is tagged with: " .. table.concat(away, ", "))
    local vis = {}
    for _, r in ipairs(S2.slotRows) do if S2.slotForms[r.id].pane:getIsVisible() ~= false then vis[#vis + 1] = r.id end end
    check(S2.slotSel == "SlotExt" and #vis == 1 and vis[1] == "SlotExt", "slots: the first slot is selected, only its form shows")
    AU.selectSlot(S2, "addon:weather")
    vis = {}
    for _, r in ipairs(S2.slotRows) do if S2.slotForms[r.id].pane:getIsVisible() ~= false then vis[#vis + 1] = r.id end end
    check(S2.slotSel == "addon:weather" and #vis == 1 and vis[1] == "addon:weather", "slots: selecting a row swaps the form")
    -- 鍵盤／手把移動反白（onHighlight，不經 onSelect）也換表單：反白的列就是編輯中的槽位
    S2.slotList.onHighlight(S2.slotList, S2.slotRows[2], 2)
    check(S2.slotSel == S2.slotRows[2].id and S2.slotForms[S2.slotRows[2].id].pane:getIsVisible() ~= false
        and S2.slotForms["addon:weather"].pane:getIsVisible() == false, "slots: moving the highlight with keys swaps the form too")
    -- 沒有自己設定的第三方槽位跟著「其他 MOD 的預設」：預設改了，它的表單照生效值重寫
    local wForm = S2.slotForms["addon:weather"]
    local wMode = wForm.pane:getChildren()
    local modeDd
    for _, c in ipairs(wMode) do if c.setSelected and c.options and c.options[1] and c.options[1].label == M.T("ModeOpt_" .. M.MODES[1]) then modeDd = c end end
    local addonMode = S2.draft.sb.SlotAddon
    S2.ctrl.SlotAddon.onChange(nil, W.MODE_VALUE.econ)
    check(S2.draft.addon.weather == nil and modeDd and modeDd.selected == W.MODE_VALUE.econ
        and wForm.econ:getIsVisible() ~= false, "slots: an add-on slot on defaults follows a changed default (mode and prices)")
    S2.ctrl.SlotAddon.onChange(nil, addonMode)
    AU.selectSlot(S2, "addon:weather")
    -- 免費開放：價格欄看不到；打到一半的壞值被丟掉（隱藏的欄位不擋套用），切回經濟系統又出現
    local ext = S2.slotForms.SlotExt
    check(ext.econ:getIsVisible() ~= false and S2.slotForms["addon:weather"].econ:getIsVisible() == false,
        "slots: economy fields show for an economy slot and hide for a free one")
    S2.ctrl.SlotExtBuyPrice.onChange(nil, "abc")
    local blocked = S2.bad[S2.ctrl.SlotExtBuyPrice] == true
    S2.ctrl.SlotExt.onChange(nil, W.MODE_VALUE.free)
    local row1 = S2.slotRows[1]
    check(blocked and ext.econ:getIsVisible() == false and S2.bad[S2.ctrl.SlotExtBuyPrice] == nil
        and S2.ctrl.SlotExtBuyPrice.invalid == false and S2.ctrl.SlotExtBuyPrice.text == tostring(S2.draft.sb.SlotExtBuyPrice),
        "slots: switching to free hides the price fields and drops a half-typed bad value")
    check(row1.dirty == true and row1.sub .. (row1.sub2 and " " .. row1.sub2 or "") == M.tierText(M.tierEntry(S2.draft, "SlotExt"), false)
        and S2.slotRows[2].dirty == false and S2.tabDirty.slots == true and S2.tabDirty.battery ~= true
        and S2.tabs.labels.slots == getText("IGUI_MinidoracatWatch_Admin_TabDirty", getText("IGUI_MinidoracatWatch_Admin_Tab_slots"))
        and S2.tabs.labels.battery == getText("IGUI_MinidoracatWatch_Admin_Tab_battery"),
        "slots: the edited row is marked with its new mode; the tab title gets the dirty mark, others not")
    S2.ctrl.SlotExt.onChange(nil, W.MODE_VALUE.econ)
    check(ext.econ:getIsVisible() ~= false and row1.dirty == false and S2.tabDirty.slots ~= true,
        "slots: back to economy shows the fields again, nothing left to apply")
    -- 第三方槽位：改幣別、天數就建立這個槽位的設定（帶上目前生效的其他欄位）
    local ach = S2.slotForms["addon:weather"].econ:getChildren()
    ach[6].onChange(nil, 2)
    ach[5].onChange(nil, "30")
    local we = S2.draft.addon.weather
    check(we and we.currency == "cat" and we.rentDays == 30 and we.mode == "free" and we.retryHours == 24
        and S2.slotRows[8].dirty == true, "add-on slot form: currency and period edits create the slot's own settings")
    local lines, warn = M.diff(S2.base, S2.draft)
    check(has(lines, "Weather Slot：幣別：從 倖存幣 改成 貓幣") and has(lines, "Weather Slot：每期天數：從 7 改成 30") and not warn,
        "diff: one line per add-on slot field; a free slot's terms need no re-consent")
    we.mode = "econ"
    _, warn = M.diff(S2.base, S2.draft)
    check(warn, "diff: an economy add-on slot's currency or period change warns about re-consent")
    local args = M.payload(S2.base, S2.draft, 1, "r", {})
    check(args.lists.addonSlots and args.lists.addonSlots.weather.currency == "cat"
        and args.lists.addonSlots.weather.rentDays == 30, "payload: the add-on slot's currency and period are sent")
    -- ===== 檢查並套用（設計稿 adminReview）：獨立視窗、全部修改依頁籤分組（捲動）、警告在捲動區外、原因必填 =====
    for i = 1, 16 do S2.draft.drops[#S2.draft.drops + 1] = { group = "army", item = "battery", chance = i } end
    AU.check(S2)
    local R = S2.review
    local all, _, n, tabs = M.diff(S2.base, S2.draft)
    local listed = all
    local body, firstY = "", {}
    if R then
        for _, t in ipairs(R.body.texts) do
            body = body .. t.text
            if t.token == "textMuted" and not firstY[t.text] then firstY[t.text] = t.y end
        end
    end
    all = R ~= nil
    for i = 1, n do all = all and body:find(M.T("Bullet", listed[i]), 1, true) ~= nil end
    check(R and n > 16 and all and R.win.inUI and S2.win:getIsVisible() == false,
        "review: more than 14 changes are all listed (no 'more' cut); the main window hides behind it")
    local ts, tz = firstY[M.T("Tab_slots")], firstY[M.T("Tab_zombies")]
    check(ts and tz and ts < tz and tabs[n] == "zombies", "review: lines grouped under their tab titles, in tab order")
    check(R and R.warn and R.warn.parent == R.win and R.warn.texts[1].token == "errorText"
        and R.warn.y + R.warn.height <= R.reason.y and not under(R.warn, R.body),
        "review: the re-consent warning sits outside the scroll area, above the reason field")
    -- 原因空白：標在原因欄、不送；送出的就是檢查窗列出的那份草稿
    local sends = {}
    local realSend = AU.send
    AU.send = function(S, reason, l) sends[#sends + 1] = { reason = reason, lines = l }; S.busy = true end
    AU.confirm(S2, "   ")
    check(S2.review == R and R.reason.invalid == true and #sends == 0, "review: a blank reason is flagged, nothing sent")
    R.reason.text = "balance"
    S2.draft.sb.FullHours = 50
    AU.confirm(S2, "balance")
    local R2 = S2.review
    check(#sends == 0 and R2 and R2 ~= R and not R.win.inUI and R2.reason.text == "balance"
        and R2.shown:find("從 72 改成 50", 1, true) ~= nil,
        "review: the draft changed under it, so it is listed again (reason kept) instead of sending an unseen draft")
    AU.back(S2)
    check(S2.review == nil and not R2.win.inUI and R2.win:getIsVisible() == false and S2.win:getIsVisible() ~= false,
        "review: back hides (hands focus back) and closes it, then shows the main window")
    AU.check(S2)
    R2 = S2.review
    check(R2 and R2.win.onEscape(R2.win) == true and S2.review == nil and not R2.win.inUI and S2.win:getIsVisible() ~= false,
        "review: Esc goes back to the main window and is consumed (the main window is hidden, so it must not reach the game)")
    AU.check(S2)
    R = S2.review
    AU.confirm(S2, "  balance ")
    AU.refresh(S2)
    check(not S2.discard:isEnabled() and not S2.apply:isEnabled(), "while sending: discard and apply are both disabled")
    AU.confirm(S2, "again")
    AU.check(S2)
    check(#sends == 1 and sends[1].reason == "balance" and table.concat(sends[1].lines, "\n") == R.shown
        and S2.review == nil and not R.win.inUI and S2.win:getIsVisible() ~= false,
        "review: confirm sends once (trimmed reason, the listed lines); repeat confirms and re-checks while busy do nothing")
    S2.busy = nil
    AU.check(S2)
    R = S2.review
    AU.close()
    check(not R.win.inUI and S2.review == nil, "closing the admin window closes the review too")
    AU.send = realSend

    -- 同一筆送件走真實 SET / RESULT 路徑，原版封包和稍後的廣播分開觀察。
    do
        local key = "MinidoracatWatch.FullHours"
        local function reply(cmd, player)
            F.mode = "server"
            A.onClientCommand(cmd.module, cmd.command, player or admin, cmd.args)
            F.mode = "client"
            return F.serverCmds[#F.serverCmds].args
        end
        local function submit(reason, close, reopen)
            F.mode, F.now = "client", F.now + 1000
            F.reset()
            resetSandbox()
            sent = nil
            AU.open(0)
            AU.onState(reply(F.clientCmds[1]))
            local s = AU.state
            s.draft.sb.FullHours = 48
            AU.check(s)
            AU.confirm(s, reason)
            local cmd = F.clientCmds[#F.clientCmds]
            if close then AU.close() end
            if reopen then AU.open(0) end
            return s, cmd
        end
        local old
        for i = 1, 3 do
            local reason = "apply-case-" .. i
            local s, cmd = submit(reason, i > 1, i == 3)
            local toast = #F.toasts
            if old then AU.onResult(old) end
            check(not sent and #F.toasts == toast, "a previous receipt cannot acknowledge a later apply")
            local r = reply(cmd)
            AU.onResult(r)
            check(r.ok and sent and sent[key] == 48 and NATIVE[key] == 72 and #F.toasts == toast,
                "sandbox sent once after acceptance; not yet confirmed by broadcast, case " .. i)
            sent = nil
            AU.onResult(r)
            check(not sent and not (i == 3 and AU.state), "duplicate result neither resends nor opens on stale settings")
            NATIVE[key] = 48
            F.fire("OnTick")
            AU.onResult(r)
            local _, records = FS[auditPath]:gsub("apply%-case%-" .. i, "")
            check(not sent and records == 1 and #F.toasts == toast + 1, "one audit and one success after readback, case " .. i)
            if i == 3 then AU.onState(reply(F.clientCmds[#F.clientCmds])) end
            check(i == 2 and not AU.state or i ~= 2 and AU.state.base.sb.FullHours == 48 and AU.state.rev == r.rev
                and not AU.state.busy, "original or reopened window uses server values; a closed window stays closed")
            old = r
            AU.close()
        end
        local s, cmd = submit("not-authorized")
        local toast, audit = #F.toasts, FS[auditPath]
        local roleBefore = admin.role
        admin.role = plain.role
        AU.onResult(reply(cmd))
        admin.role = roleBefore
        check(not sent and not s.busy and s.msg == M.T("Denied") and s.base.sb.FullHours == 72 and FS[auditPath] == audit,
            "permission revoked before SET: no packet, no audit, no success")
        AU.close()
        s, cmd = submit("rate-limited")
        local priorRole = admin.role
        admin.role = plain.role
        reply(cmd)
        local count = #F.serverCmds
        reply(cmd)
        check(#F.serverCmds == count, "repeated unauthorized SET does not elicit another packet")
        admin.role = priorRole
        local limited = reply(cmd)
        AU.onResult(limited)
        check(limited.code == "rate_limit" and not sent and not s.busy and s.msg == M.T("RateLimited") and FS[auditPath] == audit,
            "a throttled SET is not a success; show the retry notice")
        AU.close()
        s, cmd = submit("failed-audit", true)
        local rev = Cfg.revision
        writeFails = true
        local failure = reply(cmd)
        writeFails = false
        AU.onResult(failure)
        check(failure.code == "write_failed" and Cfg.revision == rev and not sent and #F.toasts == toast
            and FS[auditPath] == audit, "audit unavailable after close: no sandbox acceptance or revision advance")
        s, cmd = submit("no-broadcast")
        AU.onResult(reply(cmd))
        sent = nil
        F.now = F.now + 20000
        F.fire("OnTick")
        check(not sent and s.busy and s.base.sb.FullHours == 72 and s.msg == M.T("Unconfirmed") and #F.toasts == toast,
            "a missing native broadcast is not success and is never retried")
        AU.close()
        s, cmd = submit("late-result")
        local late = reply(cmd)
        F.now = F.now + 20000
        F.fire("OnTick")
        AU.onResult(late)
        check(not sent and s.msg == M.T("Unconfirmed") and #F.toasts == toast, "late acceptance never sends stale sandbox data")
        AU.close()
        F.mode = "sp"
        resetSandbox()
        -- 模擬單機原生選項無法套用；沒有 MP 廣播可等，關掉重開後必須能再送。
        local setter = live.set
        live.set = function(self, option, value) if option ~= key then Options.set(self, option, value) end end
        for attempt = 1, 2 do
            s = AU.build(0, admin, A.state())
            s.draft.sb.FullHours = 48
            AU.check(s)
            AU.confirm(s, "single-player mismatch")
            live.set = setter
            check(attempt == 1 and s.msg == M.T("Unconfirmed") or attempt == 2 and s.base.sb.FullHours == 48,
                "single-player readback failure does not block a fresh window, attempt " .. attempt)
            AU.close()
        end
        resetSandbox()
    end
    -- ===== 核心頁（負重核心、節能核心）：每個 MinidoracatWatchCores 選項都在這頁、三欄對齊、壞值擋套用、
    -- 負重核心關掉時加成與耗電欄停用並丟掉壞值、「＝+X%」跟著總上限、送出帶新的沙盒值 =====
    check(table.concat(AU.TABS, ",") == "overview,features,slots,battery,cores,acquire,zombies",
        "cores tab sits between battery and acquire")
    check(getText("IGUI_MinidoracatWatch_Admin_Tab_cores") == "核心", "cores tab label")
    local function coresPage()
        AU.state = nil
        local S = AU.build(0, F.player("admin"), st)
        return S, S.panes.cores, S.ctrl
    end
    local S3, cp, c3 = coresPage()
    local away, nCores = {}, 0
    for _, o in ipairs(options) do
        if o.page == "MinidoracatWatchCores" then
            nCores = nCores + 1
            if not (c3[o.name] and c3[o.name].parent == cp) then away[#away + 1] = o.name end
        end
    end
    check(nCores == 13 and #away == 0, "every cores sandbox option has its control on the cores tab: " .. table.concat(away, ", "))
    local function grid()
        local u, d, l = c3.WeightUnits1, c3.DrainWeight1, c3.LootWeight1
        local ok = d.y > u.y and l.y > d.y
            and c3.EcoKeepsMap.y > l.y and c3.EcoEnduranceDrain.y == c3.EcoKeepsMap.y + ROW
            and c3.EcoEnduranceDrain.x == u.x and c3.EcoEnduranceRegen.x == c3.WeightUnits2.x
            and c3.EcoEnduranceRegen.y == c3.EcoEnduranceDrain.y
        for i = 2, 3 do
            local ui, di, li = c3["WeightUnits" .. i], c3["DrainWeight" .. i], c3["LootWeight" .. i]
            ok = ok and ui.y == u.y and di.y == d.y and li.y == l.y and di.x == ui.x and ui.x > c3["WeightUnits" .. (i - 1)].x
                and li.x > c3["LootWeight" .. (i - 1)].x
        end
        -- 欄位＋單位收在自己那一欄（下一欄的標籤從 x＝下一格起點開始）；整頁文字不超出頁寬
        local colW = c3.LootWeight2.x - c3.LootWeight1.x
        for i = 1, 3 do
            local tf = c3["WeightUnits" .. i]
            ok = ok and tf.x + tf.width + 6 + mw(getText("IGUI_MinidoracatWatch_Admin_Unit_units")) <= i * colW
        end
        for _, t in ipairs(cp.texts) do ok = ok and t.x >= 0 and t.x + mw(t.text) <= cp.width end
        return ok
    end
    check(grid(), "cores tab: three aligned columns (I/II/III), endurance fields on the same grid, text inside")
    check(c3.WeightEnabled.checked == true and c3.LootWeight1.checked == false and c3.EcoKeepsMap.checked == true
        and c3.EcoEnduranceRegen.text == "30", "controls start at the sandbox defaults")
    -- 壞值：紅框、擋套用、draft 不變
    local bads = { { "WeightUnits1", "9" }, { "WeightUnits2", "-1" }, { "WeightUnits3", "1.5" }, { "DrainWeight1", "1001" },
        { "EcoEnduranceDrain", "101" }, { "EcoEnduranceRegen", "301" }, { "DrainWeight3", "x" } }
    local allBad = true
    for _, b in ipairs(bads) do
        local before = S3.draft.sb[b[1]]
        c3[b[1]].onChange(nil, b[2])
        allBad = allBad and S3.bad[c3[b[1]]] == true and c3[b[1]].invalid == true and S3.draft.sb[b[1]] == before
    end
    check(allBad, "cores tab: out-of-range values are marked and never reach the draft")
    AU.check(S3)
    check(S3.msg == M.T("Invalid"), "cores tab: a bad value blocks apply")
    -- 合法值（含上下限）寫進 draft
    for _, g in ipairs({ { "WeightUnits1", "0", 0 }, { "WeightUnits2", "8", 8 }, { "WeightUnits3", "3", 3 },
        { "DrainWeight1", "1000", 1000 }, { "DrainWeight3", "300", 300 }, { "EcoEnduranceDrain", "100", 100 },
        { "EcoEnduranceRegen", "300", 300 } }) do
        c3[g[1]].onChange(nil, g[2])
        allBad = allBad and S3.bad[c3[g[1]]] == nil and S3.draft.sb[g[1]] == g[3]
    end
    check(allBad, "cores tab: valid values (limits included) reach the draft")
    c3.LootWeight2:setChecked(true)
    c3.EcoKeepsMap:setChecked(false)
    check(S3.draft.sb.LootWeight2 == true and S3.draft.sb.EcoKeepsMap == false, "cores tab: switches write the draft")
    -- 負重核心關掉：六個數字欄停用、打到一半的壞值丟掉；戰利品與節能核心不受影響
    c3.WeightUnits3.onChange(nil, "99")
    c3.WeightEnabled:setChecked(false)
    local off = S3.bad[c3.WeightUnits3] == nil and c3.WeightUnits3.invalid == false and c3.WeightUnits3.text == "3"
    for _, k in ipairs({ "WeightUnits1", "WeightUnits2", "WeightUnits3", "DrainWeight1", "DrainWeight2", "DrainWeight3" }) do
        off = off and c3[k].enabled == false
    end
    check(off and c3.LootWeight1.enabled ~= false and c3.EcoEnduranceDrain.enabled == true and c3.EcoKeepsMap.enabled ~= false,
        "carry cores off: bonus and drain fields disabled, half-typed bad value dropped; loot and power-saver stay editable")
    c3.WeightEnabled:setChecked(true)
    check(c3.WeightUnits1.enabled == true and c3.DrainWeight2.enabled == true, "carry cores back on: fields enabled again")
    c3.WeightEnabled:setChecked(false)
    -- 一覽、這次會改變、送出（單機套用）都帶新的值
    local sum = M.summary(S3.draft, false)
    check(has(sum, "負重核心：關閉") and has(sum, "節能核心：耐力消耗 -100%、恢復 +300%"), "overview reflects the cores tab")
    -- 一覽是兩欄表（項目｜目前）：改過的值用強調色加點，沒改的照舊；頁籤只標有修改的那頁
    local head, edited, plainV = {}, nil, nil
    for _, t in ipairs(S3.summaryPane.texts) do
        head[t.text] = true
        if t.text == M.weightText(S3.draft) then edited = t end
        if t.text == M.summary(S3.base, false)[1].value then plainV = t end
    end
    check(head[M.T("SumL_item")] and head[M.T("SumL_now")] and edited and edited.token == "accent" and edited.dot
        and plainV and plainV.token ~= "accent" and not plainV.dot and S3.tabDirty.cores == true and S3.tabDirty.battery ~= true,
        "overview: two columns with headers; an edited value is highlighted with a dot, the rest stay plain")
    local ch = M.sandboxChanges(S3.base, S3.draft)
    local got = {}
    for _, x in ipairs(ch) do got[x[1]] = x[2] end
    local lines3 = M.diff(S3.base, S3.draft)
    check(#ch == 8 and M.payload(S3.base, S3.draft, 1, "r", {}).sandbox == 8 and got.WeightEnabled == false
        and got.WeightUnits2 == 8 and got.LootWeight2 == true and got.EcoKeepsMap == false and got.EcoEnduranceRegen == 300
        and has(lines3, "負重核心 II 的加成（格）：從 2 改成 8"), "cores tab edits become sandbox changes and diff lines")
    M.applySandbox(ch)
    check(NATIVE["MinidoracatWatch.WeightUnits2"] == 8 and SB.WeightEnabled == false and SB.EcoEnduranceRegen == 300
        and SB.LootWeight2 == true, "single player: the new core values land in the native options and SandboxVars")
    resetSandbox()
    -- 德文等長字串：標籤截短、說明換行，欄位仍在格線上、文字不超出頁寬
    local LONG = { "EcoDrain", "EcoRegen", "WeightUnits_hint", "CoreDrain_hint", "CoreLoot_hint", "Eco_hint",
        "Cores_note", "Weight_desc" }
    local savedTr = {}
    for _, k in ipairs(LONG) do
        savedTr[k] = TR["IGUI_MinidoracatWatch_Admin_" .. k]
        TR["IGUI_MinidoracatWatch_Admin_" .. k] = string.rep("Ausdauerverbrauch ", 8)
    end
    S3, cp, c3 = coresPage()
    local fx = c3.EcoEnduranceDrain.x
    local label
    for _, t in ipairs(cp.texts) do if t.x == 0 and t.y == c3.EcoEnduranceDrain.y + 5 then label = t end end
    check(grid() and label and mw(label.text) <= fx - 6 and fx == c3.WeightUnits1.x,
        "long labels are fitted and hints wrap: grid unchanged, nothing past the page edge")
    for _, k in ipairs(LONG) do TR["IGUI_MinidoracatWatch_Admin_" .. k] = savedTr[k] end
    -- ===== 取得方式頁（2026-10-15）：最上面是玩家能看到的取得方式；最下面每樣物品一列倍率，名稱｜下拉｜結果對齊，
    -- 開關關著的列停用、結果照草稿重算，改了變成差異與送出的 lootItems =====
    AU.state = nil
    local S4 = AU.build(0, F.player("admin"), st)
    local ap, c4 = S4.panes.acquire, S4.ctrl
    check(c4.AcquireGuide and c4.AcquireGuide.parent == ap and c4.AcquireGuide.y == 0 and c4.AcquireGuide.selected == 2,
        "acquire tab: the guide level dropdown sits at the top, default 'where to get'")
    local rows = S4.lootRows
    local aligned = #rows == 23
    for _, r in ipairs(rows) do
        aligned = aligned and r.dd.parent == ap and r.dd.x == rows[1].dd.x and r.res.x == rows[1].res.x
            and r.res.x >= r.dd.x + r.dd.width and r.res.x + mw(r.res.text) <= ap.width and r.dd.y > c4.NeedScrewdriver.y
    end
    check(aligned, "acquire tab: 23 item rows below the old controls, dropdowns and results in their own columns")
    local function rowOf(t) for _, r in ipairs(rows) do if r.row.type == t then return r end end end
    local ecoRow, carry = rowOf("MinidoracatWatch.Module_Eco"), rowOf("MinidoracatWatch.Module_Weight1")
    check(ecoRow.res.text == "很稀有 · 2 處" and carry.dd.enabled == false and carry.res.text == "上面的開關關著"
        and ecoRow.dd.enabled ~= false, "acquire tab: default results; a row whose loot switch is off is disabled")
    ecoRow.dd.onChange(nil, 4)
    check(S4.draft.loot["MinidoracatWatch.Module_Eco"] == 4 and ecoRow.res.text == "稀有 · 2 處",
        "acquire tab: eco x4 lands in the draft and the result turns rare")
    local ecoName = getItemNameFromFullType("MinidoracatWatch.Module_Eco")
    local lines4 = M.diff(S4.base, S4.draft)
    local p4 = M.payload(S4.base, S4.draft, 1, "r", lines4)
    check(has(lines4, "「" .. ecoName .. "」的戰利品倍率：從 一般 ×1 改成 很多 ×4") and p4.lists.lootItems
        and p4.lists.lootItems["MinidoracatWatch.Module_Eco"] == 4 and p4.sandbox == 0, "acquire tab: the change becomes a diff line and lootItems")
    ecoRow.dd.onChange(nil, 0)
    check(ecoRow.res.text == "不會出現", "acquire tab: x0 means it won't turn up")
    ecoRow.dd.onChange(nil, 1)
    check(S4.draft.loot["MinidoracatWatch.Module_Eco"] == nil and M.payload(S4.base, S4.draft, 1, "r", {}).lists.lootItems == nil,
        "acquire tab: back to x1 removes the entry, nothing to send")
    c4.LootModules:setChecked(false)
    check(ecoRow.dd.enabled == false and ecoRow.res.text == "上面的開關關著", "acquire tab: switching modules off disables their rows")
    -- ===== 總覽的快速套用（2026-10-22）：單人遊戲四個方案，「單人」排第一；標題都放得下就排一列，
    -- 最長的放不下就每列兩個，不讓按鈕截字（家族翻譯包字型的英文「Standard (recommended)」比四欄的格子寬）=====
    local function presetButtons()
        AU.state = nil
        local S5 = AU.build(0, F.player("admin"), st)
        local ids, out = {}, {}
        for _, id in ipairs(M.presets()) do ids[M.T("Preset_" .. id)] = id end
        for _, b in ipairs(S5.panes.overview:getChildren()) do
            if ids[b.title] then out[#out + 1] = { id = ids[b.title], x = b.x, y = b.y, style = b.style } end
        end
        return out, S5.panes.overview.width
    end
    local one, pw = presetButtons()
    local step = math.floor((pw - 3 * 8) / 4) + 8 -- AdminUI GAP＝8
    local oneRow = #one == 4 and one[1].id == "solo"
    for _, b in ipairs(one) do oneRow = oneRow and b.style == "normal" end
    for i, b in ipairs(one) do oneRow = oneRow and b.y == one[1].y and b.x == (i - 1) * step end
    check(oneRow, "overview: single player gets four presets, single-player first, in one row when every title fits")
    local stdKey = "IGUI_MinidoracatWatch_Admin_Preset_standard"
    local savedStd = TR[stdKey]
    TR[stdKey] = string.rep("標", math.floor(pw / 28) + 1) -- 比四欄的格子寬（替身每字 7px）
    local two = presetButtons()
    TR[stdKey] = savedStd
    local half = math.floor((pw - 8) / 2) + 8
    check(#two == 4 and two[1].x == 0 and two[2].x == half and two[3].x == 0 and two[4].x == half
        and two[1].y == two[2].y and two[3].y == two[4].y and two[3].y > two[1].y,
        "overview: a title too wide for four columns puts two presets per row")
    -- ===== 殭屍掉落頁（2026-12-05 審查）：兩列欄位對齊、長標籤截字；掉落關掉時兩個數字欄停用並丟掉壞值；
    -- 說明很長（大字級、長翻譯）把規則表壓到最小高度時，Pane 長到裝得下編輯列與按鈕（外層 ScrollPanel 才捲得到）=====
    local function zombiesPage()
        AU.state = nil
        local S6 = AU.build(0, F.player("admin"), st)
        return S6, S6.panes.zombies, S6.ctrl
    end
    local S6, zp, c6 = zombiesPage()
    check(c6.ZombiePreload and c6.ZombiePreload.parent == zp and c6.ZombiePreload.x == c6.ZombieDropCap.x
        and c6.ZombiePreload.y > c6.ZombieDropCap.y, "zombies: preload field sits below the cap field, same column")
    c6.ZombiePreload.onChange(nil, "abc")
    local blockedP = S6.bad[c6.ZombiePreload] == true
    c6.ZombieDrops:setChecked(false)
    check(blockedP and S6.bad[c6.ZombiePreload] == nil and c6.ZombiePreload.enabled == false and c6.ZombieDropCap.enabled == false
        and c6.ZombiePreload.text == tostring(S6.draft.sb.ZombiePreload),
        "zombies: drops off disables both number fields and drops a half-typed bad value")
    -- 點列＝在下方編輯這條，不改批量選取；編輯列的「加入批量修改」或空白鍵才改（2026-12-12 使用者裁定）
    local drops = S6.draft.drops
    AU.syncEditor(S6)
    local idle = S6.edPick.enabled == false
    S6.rules.onSelect(S6.rules, drops[2], 2)
    check(idle and S6.ruleIndex == 2 and next(S6.picked) == nil and S6.edPick.enabled == true and not S6.edPick.checked,
        "zombies: clicking a rule edits it without picking it; the pick switch is off until a rule is selected")
    S6.edPick:setChecked(true)
    check(S6.picked[drops[2]] == true and S6.batchApply:isEnabled(), "zombies: the editor switch adds the rule to the batch")
    check(S6.rules.onKey(S6.rules, Keyboard.KEY_SPACE, drops[3], 3) == true and S6.picked[drops[3]] == true
        and not S6.rules.onKey(S6.rules, Keyboard.KEY_A or 30, drops[4], 4) and S6.picked[drops[4]] == nil,
        "zombies: space on a list row toggles its pick, other keys do not")
    S6.rules.onKey(S6.rules, Keyboard.KEY_SPACE, drops[3], 3)
    S6.edPick:setChecked(false)
    S6.rules.onSelect(S6.rules, drops[3], 3)
    check(next(S6.picked) == nil and S6.edPick.checked == false and not S6.batchApply:isEnabled(),
        "zombies: toggling twice and switching off leaves nothing picked; selecting syncs the switch")
    local preKey, descKey = "IGUI_MinidoracatWatch_Admin_Preload", "IGUI_MinidoracatWatch_Admin_Preload_desc"
    local savedPre, savedDesc = TR[preKey], TR[descKey]
    TR[preKey] = string.rep("Preload ", 5) -- 40 字＝280px：比 200 寬、在頁寬 42% 以內
    S6, zp, c6 = zombiesPage()
    check(c6.ZombiePreload.x == mw(TR[preKey]) + 16 and c6.ZombieDropCap.x == c6.ZombiePreload.x,
        "zombies: a label wider than 200 widens both label columns instead of being cut")
    TR[preKey], TR[descKey] = string.rep("Preload ", 20), string.rep("說明", 600)
    S6, zp, c6 = zombiesPage()
    local bottom = 0
    for _, ch in pairs(zp:getChildren()) do bottom = math.max(bottom, ch:getY() + ch:getHeight()) end
    check(c6.ZombiePreload.x == c6.ZombieDropCap.x and c6.ZombiePreload.x == math.floor(zp.width * 0.42),
        "zombies: a too-long label stops at 42% of the page and the two fields stay aligned")
    check(bottom > S6.scrolls.zombies.height and zp.height >= bottom,
        "zombies: content taller than the view grows the pane, so the editor and buttons scroll into reach")
    TR[preKey], TR[descKey] = savedPre, savedDesc
    AU.state = nil
    MinidoracatUI = nil
    F.mode = "server"
end

-- ===== 11. 取得方式總覽（2026-10-15）：逐項倍率（設定檔 lootItems）與推給玩家的清單照開放程度裁切 =====
do
    F.mode = "server"
    resetSandbox()
    local ECO, LEDGER, GPS = "MinidoracatWatch.Module_Eco", "MinidoracatWatch.Module_Ledger", "MinidoracatWatch.Module_GPS"
    local rev = Cfg.revision
    local r = A.apply(admin, req({ lootItems = { [ECO] = 3 } }))
    check(r.code == "invalid" and Cfg.get("lootItems")[ECO] == nil and Cfg.revision == rev, "lootItems: a factor outside the steps is refused")
    r = A.apply(admin, req({ lootItems = { ["Base.Battery"] = 2 } }))
    check(r.code == "invalid", "lootItems: an item without loot entries is refused")
    r = A.apply(admin, req({ lootItems = { [ECO] = 4, [LEDGER] = 0, [GPS] = 1 } }))
    check(r.ok and Cfg.get("lootItems")[ECO] == 4 and Cfg.get("lootItems")[LEDGER] == 0 and Cfg.get("lootItems")[GPS] == nil
        and A.state().lootItems[ECO] == 4, "lootItems: valid factors live and reach the admin state; x1 is dropped")
    -- 分佈表：倍率乘在數量之後；0 不放進表；設定檔改了才重排
    local list = {}
    for name in pairs(L.TABLES) do list[name] = { items = { "Base.Spoon", 5 } } end
    ProceduralDistributions = { list = list }
    local function weight(tbl, item)
        local items = list[tbl].items
        for i = 1, #items, 2 do if items[i] == item then return items[i + 1] end end
        return nil
    end
    L.applied, L.appliedItems, parses = nil, nil, 0
    L.sync(true)
    check(parses == 1 and F.near(weight("ElectronicStoreMisc", ECO), 0.2) and weight("ElectronicStoreMisc", LEDGER) == nil
        and weight("CrateElectronics", LEDGER) == nil and weight("ElectronicStoreMisc", GPS) == 0.5,
        "loot tables: eco x4 (0.05 to 0.2), ledger x0 left out, others unchanged")
    L.sync(true)
    check(parses == 1, "loot tables: nothing changed, no reparse")
    A.apply(admin, req({ lootItems = { [ECO] = 10 } }))
    L.sync(true)
    check(parses == 2 and F.near(weight("ElectronicStoreMisc", ECO), 0.5) and weight("ElectronicStoreMisc", LEDGER) == 1,
        "loot tables: a settings file change reparses (eco x10, ledger back)")
    -- 推給玩家的清單（開放程度預設 2）：殭屍類型與掉落物、不帶機率與每隻上限；逐項倍率只送「不出現」的
    A.apply(admin, req({ lootItems = { [ECO] = 4, [LEDGER] = 0 } }))
    local l2 = A.lists()
    local leaked = false
    for _, d in ipairs(l2.drops) do if d.chance ~= nil or d.outfits ~= nil then leaked = true end end
    check(#l2.drops == 13 and not leaked and l2.dropCap == nil and l2.lootItems[LEDGER] == 0 and l2.lootItems[ECO] == nil
        and l2.moduleDrains ~= nil, "level 2: drop rules without chances or cap; only the items that never turn up")
    NATIVE["MinidoracatWatch.AcquireGuide"] = 3
    local l3 = A.lists()
    check(l3.drops[11].item == "mod:weight1" and l3.drops[11].chance == 0.5 and l3.dropCap == 1 and l3.lootItems[ECO] == 4,
        "level 3: chances, the per-zombie cap and every factor")
    NATIVE["MinidoracatWatch.AcquireGuide"] = 1
    local l1 = A.lists()
    check(l1.drops == nil and next(l1.lootItems) == nil and l1.dropCap == nil and l1.addonSlots ~= nil,
        "level 1: nothing about obtaining items, the other lists intact")
    NATIVE["MinidoracatWatch.AcquireGuide"] = 3
    A.apply(admin, req({ zombieDrops = { { group = "custom", outfits = { "HazardSuit" }, item = "mod:eco", chance = 1 },
        { group = "army", item = "battery", chance = 0 } } }))
    local lc = A.lists()
    check(#lc.drops == 1 and lc.drops[1].group == "custom" and lc.drops[1].outfits == nil,
        "custom outfits are never sent; rules at 0% are skipped")
    SB.ZombieDrops = false
    check(A.lists().drops == nil, "zombie drops switched off: no rules sent")
    SB.ZombieDrops = true
    -- 開放程度一改（原生沙盒、原版介面改的不會 bump 設定檔）：下一次輪詢就重送
    local function tick() F.now = F.now + A.POLL_MS + 1; F.fire("OnTickEvenPaused") end
    tick()
    F.reset()
    tick()
    local function pushed()
        for _, c in ipairs(F.serverCmds) do if c.command == W.CMD_LISTS and c.broadcast then return c.args end end
        return nil
    end
    check(pushed() == nil, "no change: no re-broadcast")
    NATIVE["MinidoracatWatch.AcquireGuide"] = 2
    tick()
    local p2 = pushed()
    check(p2 and p2.drops and p2.drops[1].chance == nil and p2.lootItems[ECO] == nil, "level lowered: re-broadcast without the odds")
    -- 單機：玩家看的那份走同一個裁切，開放程度變了下一次輪詢就跟上
    F.mode = "sp"
    check(W.guideList("drops")[1].chance == nil and W.guideList("lootItems")[ECO] == nil, "single player: the view is cut the same way")
    NATIVE["MinidoracatWatch.AcquireGuide"] = 3
    tick()
    check(W.guideList("drops")[1].chance == 1 and W.guideList("lootItems")[ECO] == 4, "single player: the view follows the level")
    F.mode = "server"
    -- 管理員模型：讀進倍率、一覽、驗證
    local b = M.readBase(A.state())
    local sum = M.summary(b, false)
    check(b.loot[ECO] == 4 and b.loot[LEDGER] == 0 and has(sum, "各物品的戰利品倍率：已調整 2 項")
        and has(sum, "玩家能看到的取得方式：取得方式與機率"), "admin model: factors read back; overview lines")
    local bad = M.copy(b)
    bad.loot[ECO] = 3
    check(M.problems(bad) == 1, "admin model: a factor outside the steps blocks apply")
    A.apply(admin, req({ lootItems = {}, zombieDrops = W.defaultDrops() }))
    resetSandbox()
end

-- ===== 12. 單人設定（2026-10-22）：單人存檔第一次載入時，還是多人預設值的項目改成單人值 =====
do
    local AUDIT = "MinidoracatWatch/sp_Muldraugh__KY/" .. A.AUDIT_FILE
    local function nat(k) return NATIVE["MinidoracatWatch." .. k] end
    local function load(isNew, seen)
        F.globalModData[W.SEEN_TABLE] = seen and {} or nil
        W.soloApplied, FS[AUDIT], toLuaCalls = nil, nil, 0
        F.fire("OnInitGlobalModData", isNew)
    end
    local bad = {}
    for _, e in ipairs(W.SOLO_PROFILE) do
        local o = options[e.key]
        if not o or o.default ~= e.mp then bad[#bad + 1] = e.key .. " mp" end
        if e.sp == e.mp or type(e.sp) ~= type(e.mp) or (o and o.type == "enum" and (e.sp < 1 or e.sp > o.numValues)) then
            bad[#bad + 1] = e.key .. " sp"
        end
    end
    check(#bad == 0 and #W.SOLO_PROFILE == 8, "solo profile: mp is the sandbox default, sp is a valid other value: "
        .. table.concat(bad, ", "))

    F.mode = "sp"
    resetSandbox()
    load(true, false)
    local all = true
    for _, e in ipairs(W.SOLO_PROFILE) do
        if nat(e.key) ~= e.sp or SB[e.key] ~= e.sp then all = false end
    end
    check(all and toLuaCalls == 1 and #W.soloApplied == 8, "new single-player world: every profile option switches, SandboxVars follows")
    check(W.minimapDecision(W.enabled(), W.minimapRule(), false, nil, false) == true and W.slotMode(W.slotById.ext) == "free"
        and W.slotMode(W.slotById.wt3) == "free" and W.lootOn("LootCards") == false,
        "after it: minimap without a watch, paid slots free, no unlock cards in loot")
    local log = FS[AUDIT] or ""
    check(log:find("] single-player (revision", 1, true) ~= nil and log:find("  - MinimapRule: 2 -> 1", 1, true) ~= nil
        and log:find("  - LootCards: true -> false", 1, true) ~= nil, "audit log names each change")

    resetSandbox()
    NATIVE["MinidoracatWatch.MinimapRule"], NATIVE["MinidoracatWatch.SlotExt"] = 3, 2
    load(true, false)
    check(nat("MinimapRule") == 3 and nat("SlotExt") == 2 and nat("SlotAdv") == 1 and nat("LootCards") == false
        and #W.soloApplied == 6, "options changed when creating the world stay as they are")
    resetSandbox()
    load(false, false)
    check(nat("MinimapRule") == 1 and W.soloApplied ~= nil, "save that never had the mod (no seen table): applies")
    resetSandbox()
    load(false, true)
    check(nat("MinimapRule") == 2 and nat("SlotExt") == 3 and W.soloApplied == nil and toLuaCalls == 0 and FS[AUDIT] == nil,
        "save that already ran the mod: untouched")
    resetSandbox()
    NATIVE["MinidoracatWatch.SoloDefaults"] = false
    load(true, false)
    check(nat("MinimapRule") == 2 and W.soloApplied == nil, "SoloDefaults off: untouched")
    resetSandbox()
    SB.Enabled = false
    load(true, false)
    check(nat("MinimapRule") == 2 and W.soloApplied == nil, "map watch disabled: untouched")
    resetSandbox()
    for _, e in ipairs(W.SOLO_PROFILE) do NATIVE["MinidoracatWatch." .. e.key] = e.sp end
    load(true, false)
    check(W.soloApplied == nil and toLuaCalls == 0 and FS[AUDIT] == nil, "nothing left to change: no toLua, no log, no notice")
    resetSandbox()
    F.mode = "server"
    load(true, false)
    check(nat("MinimapRule") == 2 and W.soloApplied == nil and FS[AUDIT] == nil, "dedicated server (Host too): untouched")

    -- 快速套用「單人」：只在單人遊戲列出、排第一個；按下去全部改成單人值，其他不動
    F.mode = "sp"
    check(#M.presets() == 4 and M.presets()[1] == "solo", "single player: four presets, solo first")
    F.mode = "client"
    check(#M.presets() == 3 and M.presets()[1] == "easy", "multiplayer client: the three presets as before")
    F.mode = "server"
    local d = M.copy(base)
    d.sb.MinimapRule, d.sb.SlotExt, d.sb.FullHours = 3, 2, 48
    check(M.applyPreset(d, "solo") and d.sb.MinimapRule == 1 and d.sb.SlotExt == 1 and d.sb.SlotWt3 == 1
        and d.sb.LootCards == false and d.sb.FullHours == 48 and d.sb.RuleNav == 3,
        "preset solo: every profile option to its single-player value, nothing else")
    check(M.T("Preset_solo_desc"):find("小地圖不需要錶", 1, true) ~= nil, "preset solo text (real CH translation)")
    resetSandbox()
end

F.finish("test_watch_admin")
