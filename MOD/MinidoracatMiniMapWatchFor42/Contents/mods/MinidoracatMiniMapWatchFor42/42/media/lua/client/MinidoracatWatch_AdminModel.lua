-- MinidoracatWatch_AdminModel.lua（client）：管理員設定視窗的資料與文字（Phase 4）。純函式為主，離線測試直接呼叫；
-- 視窗在 MinidoracatWatch_AdminUI.lua，伺服器端在 server/MinidoracatWatch_Admin.lua。
-- 狀態（base／draft）＝{ sb = { 沙盒鍵 = 值 }, drops = { 掉落規則… }, drains = { 第三方模組 id = % }, addon = { 第三方槽位 id = 設定 },
-- loot = { 物品完整類型 = 逐項倍率（沒寫＝×1） } }。
-- 「目前設定一覽」與「這次會改變什麼」都由同一份狀態算出（設計稿 admin.mjs summaryItems 的做法）。
-- 本檔只能寫 ASCII 字串字面值（verify 第 16 項）：所有文字都經翻譯鍵 IGUI_MinidoracatWatch_Admin_*。
require "MinidoracatWatch"
require "MinidoracatWatch_DropData"
local W = MinidoracatWatchCore
local M = {}
MinidoracatWatchAdminModel = M -- 內部表（測試與 E2E 用），不是公開 API

local function T(key, ...) return getText("IGUI_MinidoracatWatch_Admin_" .. key, ...) end
M.T = T

-- ===== 沙盒欄位（順序＝sandbox-options.txt：五頁照視窗分頁與畫面順序；test_watch_admin.lua 逐項對照型別、範圍、預設、順序）=====
local B, I, E = "bool", "int", "enum"
M.FIELDS = {
    -- features
    { "Enabled", B, nil, nil, true }, { "SoloDefaults", B, nil, nil, true }, { "MinimapRule", E, 1, 4, 2 },
    { "RulePoi", E, 1, 4, 3 }, { "RuleNav", E, 1, 4, 3 }, { "RuleShare", E, 1, 4, 3 }, { "RuleScan", E, 1, 4, 3 },
    { "RuleZombie", E, 1, 4, 3 }, { "RuleLight", E, 1, 2, 1 }, { "ScanRadius", I, 1, 1000, 60 },
    { "DetectRadius", I, 1, 1000, 40 }, { "MilDetectRadius", I, 1, 1000, 80 }, { "CommRange", I, 1, 50000, 2000 },
    { "LongCommRange", I, 1, 50000, 8000 }, { "LightRadius", I, 1, 20, 4 },
    -- slots（每級：開啟方式、買斷、租用、也收解鎖卡，再來是這一級自己的幣別、每期天數、重試、提醒、自動續租）
    { "SlotExt", E, 1, 4, 3 }, { "SlotExtBuy", B, nil, nil, true }, { "SlotExtBuyPrice", I, 1, 1000000000, 400 },
    { "SlotExtRent", B, nil, nil, true }, { "SlotExtRentPrice", I, 1, 1000000000, 60 },
    { "SlotExtCard", B, nil, nil, false }, { "SlotExtCurrency", E, 1, 2, 1 }, { "SlotExtRentDays", I, 1, 365, 7 },
    { "SlotExtRetryHours", I, 0, 168, 24 }, { "SlotExtReminderHours", I, 0, 168, 24 },
    { "SlotExtAutoRenew", B, nil, nil, true }, { "SlotAdv", E, 1, 4, 3 }, { "SlotAdvBuy", B, nil, nil, true },
    { "SlotAdvBuyPrice", I, 1, 1000000000, 1200 }, { "SlotAdvRent", B, nil, nil, true },
    { "SlotAdvRentPrice", I, 1, 1000000000, 150 }, { "SlotAdvCard", B, nil, nil, false },
    { "SlotAdvCurrency", E, 1, 2, 1 }, { "SlotAdvRentDays", I, 1, 365, 7 }, { "SlotAdvRetryHours", I, 0, 168, 24 },
    { "SlotAdvReminderHours", I, 0, 168, 24 }, { "SlotAdvAutoRenew", B, nil, nil, true }, { "SlotCore", E, 1, 4, 3 },
    { "SlotCoreBuy", B, nil, nil, true }, { "SlotCoreBuyPrice", I, 1, 1000000000, 2400 },
    { "SlotCoreRent", B, nil, nil, true }, { "SlotCoreRentPrice", I, 1, 1000000000, 300 },
    { "SlotCoreCard", B, nil, nil, false }, { "SlotCoreCurrency", E, 1, 2, 1 }, { "SlotCoreRentDays", I, 1, 365, 7 },
    { "SlotCoreRetryHours", I, 0, 168, 24 }, { "SlotCoreReminderHours", I, 0, 168, 24 },
    { "SlotCoreAutoRenew", B, nil, nil, true },
    { "SlotWt1", E, 1, 4, 3 }, { "SlotWt1Buy", B, nil, nil, true }, { "SlotWt1BuyPrice", I, 1, 1000000000, 400 },
    { "SlotWt1Rent", B, nil, nil, true }, { "SlotWt1RentPrice", I, 1, 1000000000, 60 },
    { "SlotWt1Card", B, nil, nil, false }, { "SlotWt1Currency", E, 1, 2, 1 }, { "SlotWt1RentDays", I, 1, 365, 7 },
    { "SlotWt1RetryHours", I, 0, 168, 24 }, { "SlotWt1ReminderHours", I, 0, 168, 24 },
    { "SlotWt1AutoRenew", B, nil, nil, true },
    { "SlotWt2", E, 1, 4, 3 }, { "SlotWt2Buy", B, nil, nil, true }, { "SlotWt2BuyPrice", I, 1, 1000000000, 1200 },
    { "SlotWt2Rent", B, nil, nil, true }, { "SlotWt2RentPrice", I, 1, 1000000000, 150 },
    { "SlotWt2Card", B, nil, nil, false }, { "SlotWt2Currency", E, 1, 2, 1 }, { "SlotWt2RentDays", I, 1, 365, 7 },
    { "SlotWt2RetryHours", I, 0, 168, 24 }, { "SlotWt2ReminderHours", I, 0, 168, 24 },
    { "SlotWt2AutoRenew", B, nil, nil, true },
    { "SlotWt3", E, 1, 4, 3 }, { "SlotWt3Buy", B, nil, nil, true }, { "SlotWt3BuyPrice", I, 1, 1000000000, 2400 },
    { "SlotWt3Rent", B, nil, nil, true }, { "SlotWt3RentPrice", I, 1, 1000000000, 300 },
    { "SlotWt3Card", B, nil, nil, false }, { "SlotWt3Currency", E, 1, 2, 1 }, { "SlotWt3RentDays", I, 1, 365, 7 },
    { "SlotWt3RetryHours", I, 0, 168, 24 }, { "SlotWt3ReminderHours", I, 0, 168, 24 },
    { "SlotWt3AutoRenew", B, nil, nil, true },
    { "SlotAddon", E, 1, 4, 1 }, { "SlotAddonBuy", B, nil, nil, true },
    { "SlotAddonBuyPrice", I, 1, 1000000000, 600 }, { "SlotAddonRent", B, nil, nil, true },
    { "SlotAddonRentPrice", I, 1, 1000000000, 80 }, { "SlotAddonCard", B, nil, nil, false },
    { "SlotAddonCurrency", E, 1, 2, 1 }, { "SlotAddonRentDays", I, 1, 365, 7 }, { "SlotAddonRetryHours", I, 0, 168, 24 },
    { "SlotAddonReminderHours", I, 0, 168, 24 }, { "SlotAddonAutoRenew", B, nil, nil, true },
    -- battery
    { "NeedBattery", B, nil, nil, true }, { "DeadMode", E, 1, 2, 1 }, { "FullHours", I, 1, 720, 72 },
    { "DrainOffline", B, nil, nil, false }, { "DrainPaused", B, nil, nil, false },
    { "ChargeCar", B, nil, nil, false }, { "CarHours", I, 1, 168, 6 }, { "ChargeHouse", B, nil, nil, false },
    { "HouseHours", I, 1, 168, 12 }, { "DrainLedger", I, 0, 1000, 10 },
    { "DrainGPS", I, 0, 1000, 25 }, { "DrainComm", I, 0, 1000, 25 }, { "DrainScan", I, 0, 1000, 25 },
    { "DrainDetect", I, 0, 1000, 50 }, { "DrainMilDetect", I, 0, 1000, 50 }, { "DrainLongComm", I, 0, 1000, 25 },
    { "DrainRelay", I, 0, 1000, 25 }, { "LightDrain", I, 0, 1000, 100 },
    -- cores（負重核心、節能核心）
    { "WeightEnabled", B, nil, nil, true }, { "WeightUnits1", I, 0, 8, 1 }, { "WeightUnits2", I, 0, 8, 2 },
    { "WeightUnits3", I, 0, 8, 3 }, { "DrainWeight1", I, 0, 1000, 100 },
    { "DrainWeight2", I, 0, 1000, 200 }, { "DrainWeight3", I, 0, 1000, 300 }, { "LootWeight1", B, nil, nil, false },
    { "LootWeight2", B, nil, nil, false }, { "LootWeight3", B, nil, nil, false }, { "EcoKeepsMap", B, nil, nil, true },
    { "EcoEnduranceDrain", I, 0, 100, 25 }, { "EcoEnduranceRegen", I, 0, 300, 30 },
    -- acquire（第一個是玩家能看到的取得方式，放在「取得方式」頁最上面）
    { "AcquireGuide", E, 1, 3, 2 },
    { "LootValuTech", B, nil, nil, true }, { "LootPaws", B, nil, nil, true }, { "LootNexus", B, nil, nil, true },
    { "LootSpiffo", B, nil, nil, true }, { "LootRanger", B, nil, nil, true }, { "LootLuthex", B, nil, nil, true },
    { "LootBB3000", B, nil, nil, true }, { "LootWatchAmount", E, 1, 4, 3 }, { "LootModules", B, nil, nil, true },
    { "LootModuleAmount", E, 1, 4, 3 }, { "LootCards", B, nil, nil, true }, { "LootCardAmount", E, 1, 4, 1 },
    { "AllowCraft", B, nil, nil, true }, { "CraftLevel", I, 0, 10, 3 }, { "NeedScrewdriver", B, nil, nil, true },
    { "ZombieDrops", B, nil, nil, true }, { "ZombieDropCap", I, 1, 5, 1 }, { "ZombiePreload", I, 0, 100, 25 },
}
-- tab＝這個欄位的控制項在視窗的哪一頁（頁籤的「未套用」標記、檢查窗的分組）：每頁從起點鍵開始、照 FIELDS 順序連續
local TAB_START = { Enabled = "overview", MinimapRule = "features", SlotExt = "slots", NeedBattery = "battery",
    WeightEnabled = "cores", AcquireGuide = "acquire", ZombieDrops = "zombies" }
M.FIELD = {}
local tab
for _, f in ipairs(M.FIELDS) do
    tab = TAB_START[f[1]] or tab
    M.FIELD[f[1]] = { key = f[1], kind = f[2], min = f[3], max = f[4], default = f[5], tab = tab }
end

-- 功能規則（設計稿 FEATURE_RULES）：沙盒值 → free／watch／module／off
M.FEATURES = {
    { id = "minimap", key = "MinimapRule", values = { "free", "watch", "off", "look" } },
    { id = "poi", key = "RulePoi" }, { id = "nav", key = "RuleNav" },
    { id = "share", key = "RuleShare" }, { id = "scan", key = "RuleScan" }, { id = "zombie", key = "RuleZombie" },
    { id = "light", key = "RuleLight", values = { "module", "off" } },
}
local RULE4 = { "free", "watch", "module", "off" }
for _, f in ipairs(M.FEATURES) do f.values = f.values or RULE4 end

-- 付費槽位（內建六種＋其他 MOD 的預設）：沙盒鍵前綴
M.TIERS = { { id = "ext", key = "SlotExt" }, { id = "adv", key = "SlotAdv" }, { id = "core", key = "SlotCore" },
    { id = "wt1", key = "SlotWt1" }, { id = "wt2", key = "SlotWt2" }, { id = "wt3", key = "SlotWt3" } }
M.MODES = { "free", "card", "econ", "off" } -- 沙盒值 1..4
-- 內建模組的耗電鍵（面板順序）；照明另外是 LightDrain（開燈時）
M.DRAINS = { { "ledger", "DrainLedger" }, { "gps", "DrainGPS" }, { "comm", "DrainComm" },
    { "scan", "DrainScan" }, { "detect", "DrainDetect" }, { "mildetect", "DrainMilDetect" },
    { "longcomm", "DrainLongComm" }, { "relay", "DrainRelay" } }
M.LOOT_STYLES = { "ValuTech", "Paws", "Nexus", "Spiffo", "Ranger", "Luthex", "BB3000" } -- 沙盒 Loot<款>
M.PRESETS = { "easy", "standard", "hard" }
-- 「單人」（W.SOLO_PROFILE）只在單人遊戲列出，排第一個（2026-10-22 使用者裁定）；開視窗時才判斷：
-- 主選單時 isClient() 也是 false，載入檔案時算不準
local WITH_SOLO = { "solo", "easy", "standard", "hard" }
function M.presets()
    if not isClient() and not isServer() then return WITH_SOLO end
    return M.PRESETS
end

-- ===== 讀目前的值 =====
-- 原生沙盒值優先（單機的原版沙盒介面只 set 原生選項、不更新 SandboxVars，SandboxOptions.java:572-582）
function M.current(key)
    local f = M.FIELD[key]
    local opts = getSandboxOptions and getSandboxOptions()
    local o = opts and opts:getOptionByName("MinidoracatWatch." .. key)
    local v
    if o then
        v = o:getValue()
    else
        v = W.sandbox(key, nil)
        if v == nil then v = f.default end
    end
    if f.kind == B then return v == true end
    v = tonumber(v)
    if not v then return f.default end
    return v
end

local function copyDrops(list)
    local out = {}
    for i, r in ipairs(list or {}) do
        local outfits = nil
        if type(r.outfits) == "table" then
            outfits = {}
            for j, o in ipairs(r.outfits) do outfits[j] = o end
        end
        out[i] = { group = r.group, item = r.item, chance = r.chance, outfits = outfits }
    end
    return out
end
M.copyDrops = copyDrops

-- st＝伺服器的 adminState（或單機 W.Admin.state()）：rev、zombieDrops、moduleDrains、addonSlots、lootItems
function M.readBase(st)
    local s = { sb = {}, drops = copyDrops(st and st.zombieDrops), drains = {}, addon = {}, loot = {} }
    for _, f in ipairs(M.FIELDS) do s.sb[f[1]] = M.current(f[1]) end
    for id, v in pairs(st and st.moduleDrains or {}) do
        if type(id) == "string" and type(v) == "number" then s.drains[id] = v end
    end
    for id, e in pairs(st and st.addonSlots or {}) do
        if type(id) == "string" and type(e) == "table" and W.MODE_VALUE[e.mode] then s.addon[id] = M.copyEntry(e) end
    end
    for t, f in pairs(st and st.lootItems or {}) do
        if type(t) == "string" and W.LOOT_STEP_SET[f] and f ~= 1 then s.loot[t] = f end
    end
    return s
end

-- 第三方槽位的一筆逐槽設定（設定檔欄位；沒寫的欄位是 nil）
function M.copyEntry(e)
    local out = {}
    for _, k in ipairs(W.SLOT_CFG_KEYS) do out[k] = e[k] end
    return out
end

function M.copy(s)
    local out = { sb = {}, drops = copyDrops(s.drops), drains = {}, addon = {}, loot = {} }
    for k, v in pairs(s.sb) do out.sb[k] = v end
    for k, v in pairs(s.drains) do out.drains[k] = v end
    for k, e in pairs(s.addon) do out.addon[k] = M.copyEntry(e) end
    for k, v in pairs(s.loot) do out.loot[k] = v end
    return out
end

-- 第三方模組／槽位（這次啟動登記的；設定檔裡沒登記的 id 照樣保存、送出，只是畫面上不列）
function M.addonModules()
    local out = {}
    for _, m in ipairs(W.moduleList) do
        if not W.BUILTIN[m.id] then out[#out + 1] = m end
    end
    return out
end
function M.addonSlots()
    local out = {}
    for _, s in ipairs(W.slotList) do
        if s.tier == "addon" then out[#out + 1] = s end
    end
    return out
end
-- 第三方槽位實際生效的設定（逐槽設定有寫的欄位，其餘照 SlotAddon*）
function M.slotEntry(s, id)
    local out, e = M.tierEntry(s, "SlotAddon"), s.addon[id] or {}
    for _, k in ipairs(W.SLOT_CFG_KEYS) do
        if e[k] ~= nil then out[k] = e[k] end
    end
    return out
end
function M.addonDrain(s, def)
    local v = s.drains[def.id]
    if type(v) == "number" then return v end
    return def.drain
end

-- ===== 文字 =====
-- 千分位（2,400）
function M.num(n)
    local s = tostring(math.floor(n))
    local out = s
    while true do
        local nx, k = string.gsub(out, "^(-?%d+)(%d%d%d)", "%1,%2")
        out = nx
        if k == 0 then break end
    end
    return out
end

function M.moduleName(id)
    local def = W.modules[id]
    return def and getText(def.name) or id
end
function M.featureName(id) return getText("IGUI_MinidoracatWatch_Feature_" .. id) end
function M.sbLabel(key) return getText("Sandbox_MinidoracatWatch_" .. key) end

function M.ruleId(feature, value) return feature.values[value] end
function M.ruleText(feature, value)
    local r = feature.values[value]
    if r == "module" then return T("Rule_module", M.moduleName(W.PROVIDERS[feature.id][1])) end
    return T("Rule_" .. tostring(r))
end

-- 幣別名（Economy 的幣別 id）：四級的幣別選項文字相同，借擴充槽那一組
function M.currencyName(id)
    return getText("Sandbox_MinidoracatWatch_SlotExtCurrency_option" .. tostring(W.CURRENCY_VALUE[id] or 1))
end

-- 一個付費槽位的開啟方式（白話）；e＝M.tierEntry／M.slotEntry（幣別、天數是這個槽位自己的）
function M.tierText(e, econReady)
    if e.mode ~= "econ" then return T("Mode_" .. e.mode) end
    if not econReady then return W.econAbsent() and T("Mode_noEcon") or T("EconPaused") end
    local cur, days = M.currencyName(e.currency), tostring(e.rentDays)
    local txt
    if e.rent and e.buy then txt = T("Mode_rentBuy", days, M.num(e.rentPrice), cur, M.num(e.buyPrice))
    elseif e.rent then txt = T("Mode_rent", days, M.num(e.rentPrice), cur)
    elseif e.buy then txt = T("Mode_buy", M.num(e.buyPrice), cur)
    else txt = T("Mode_none") end
    if e.card then txt = T("Mode_cardAlso", txt) end
    return txt
end
-- 內建一級（沙盒鍵前綴 key）的設定，欄位同設定檔 addonSlots 的一筆（W.SLOT_CFG_KEYS）
function M.tierEntry(s, key)
    local sb = s.sb
    return { mode = M.MODES[sb[key]] or "free", buy = sb[key .. "Buy"], buyPrice = sb[key .. "BuyPrice"],
        rent = sb[key .. "Rent"], rentPrice = sb[key .. "RentPrice"], card = sb[key .. "Card"],
        currency = W.CURRENCIES[sb[key .. "Currency"]] or "survivor", rentDays = sb[key .. "RentDays"],
        retryHours = sb[key .. "RetryHours"], reminderHours = sb[key .. "ReminderHours"], autoRenew = sb[key .. "AutoRenew"] }
end
function M.slotName(slot) return getText(slot.name) end

-- 掉落規則寫成一句話（設計稿 ruleSentence）：「[殭屍類型]每隻有 [機率]% 機率掉落[掉落物]」
function M.groupName(id) return T("Group_" .. tostring(id)) end
function M.itemName(id)
    if id == "watch:any" then return T("Item_watchAny") end
    if id == "mod:any" then return T("Item_modAny") end
    if id == "battery" then return getItemNameFromFullType(W.BATTERY_TYPE) end
    local kind, rest = string.match(tostring(id), "^(%a+):([%w_]+)$")
    if kind == "watch" and W.STYLE_BY_ID[rest] then return getItemNameFromFullType(W.watchType(W.STYLE_BY_ID[rest])) end
    if kind == "mod" then return M.moduleName(rest) end
    if kind == "card" and W.CARD_TYPES[rest] then return getItemNameFromFullType(W.CARD_TYPES[rest]) end
    return tostring(id)
end
function M.outfitsText(r)
    if type(r.outfits) ~= "table" or #r.outfits == 0 then return T("Rule_noOutfit") end
    return table.concat(r.outfits, ", ")
end
function M.chanceText(c)
    if c == math.floor(c) then return tostring(math.floor(c)) end
    return tostring(math.floor(c * 1000 + 0.5) / 1000)
end
function M.ruleSentence(r)
    local who = r.group == "custom" and T("Rule_custom", M.outfitsText(r)) or M.groupName(r.group)
    return T("Rule_sentence", who, M.chanceText(r.chance), M.itemName(r.item))
end
-- 下拉選單：殭屍類型、掉落物（設計稿 DROP_ITEMS 的順序；模組照登記順序，含第三方）
function M.groupOptions()
    local out = {}
    for i, id in ipairs(W.DROP_GROUP_IDS) do out[i] = { id = id, label = M.groupName(id) } end
    return out
end
function M.itemOptions()
    local out = { { id = "watch:any", label = M.itemName("watch:any") } }
    for _, s in ipairs(W.STYLE_IDS) do out[#out + 1] = { id = "watch:" .. s, label = M.itemName("watch:" .. s) } end
    out[#out + 1] = { id = "mod:any", label = M.itemName("mod:any") }
    for _, m in ipairs(W.moduleList) do out[#out + 1] = { id = "mod:" .. m.id, label = M.moduleName(m.id) } end
    for _, t in ipairs(W.CARD_TIERS) do out[#out + 1] = { id = "card:" .. t, label = M.itemName("card:" .. t) } end
    out[#out + 1] = { id = "battery", label = M.itemName("battery") }
    return out
end

-- ===== 各物品的戰利品倍率（設定檔 lootItems；2026-10-15）=====
-- 一列一樣有分佈的物品，照 W.lootEntries() 的順序分四組；switch＝那一列的戰利品開關（沙盒鍵）
M.LOOT_GROUPS = { "watch", "module", "weight", "card" }
function M.lootGroups()
    local byKey = {}
    for _, k in ipairs(M.LOOT_GROUPS) do byKey[k] = {} end
    for _, e in ipairs(W.lootEntries()) do
        local k = (e[1] == "LootModules" and "module") or (e[1] == "LootCards" and "card")
            or (string.sub(e[1], 1, 10) == "LootWeight" and "weight") or "watch"
        local rows = byKey[k]
        rows[#rows + 1] = { type = e[2], switch = e[1], places = e[3] }
    end
    local out = {}
    for i, k in ipairs(M.LOOT_GROUPS) do out[i] = { key = k, rows = byKey[k] } end
    return out
end
-- 倍率的選項文字：W.LOOT_STEPS 的第 i 個＝Step_i（不出現、很少 ×0.25 … 非常多 ×10）
function M.stepText(v)
    for i, x in ipairs(W.LOOT_STEPS) do
        if x == v then return T("Step_" .. i) end
    end
    return tostring(v)
end
function M.stepOptions()
    local out = {}
    for i, v in ipairs(W.LOOT_STEPS) do out[i] = { id = v, label = T("Step_" .. i) } end
    return out
end
-- 一列在草稿下的結果（和玩家看到的稀有度同一套 W.lootTier）：回 稀有度, 地點數；不出現回 nil, 原因鍵
-- （LootRowOff＝上面那個戰利品開關關著、LootRowZero＝倍率設成不出現）
function M.lootResult(s, row)
    if s.sb[row.switch] ~= true then return nil, "LootRowOff" end
    local f = (W.LOOT_FACTORS[s.sb[W.LOOT_AMOUNT_OF[row.switch] or "LootWatchAmount"]] or 1) * (s.loot[row.type] or 1)
    if f <= 0 then return nil, "LootRowZero" end
    local best, n, seen = 0, 0, {}
    for i = 1, #row.places, 2 do
        local p = getText("IGUI_MinidoracatWatch_LootPlace_" .. row.places[i])
        if not seen[p] then
            seen[p] = true
            n = n + 1
        end
        best = math.max(best, row.places[i + 1] * f)
    end
    return W.lootTier(best), n
end
function M.lootResultText(s, row)
    local tier, n = M.lootResult(s, row)
    if not tier then return T(n) end
    return T("LootRes", getText("IGUI_MinidoracatWatch_Tier_" .. tier), tostring(n))
end
function M.lootTuned(s)
    local n = 0
    for _ in pairs(s.loot) do n = n + 1 end
    return n
end

-- 續航試算（設計稿 runtimeHours／fmtH）：滿電小時 ÷（1＋Σ耗電%÷100，開燈再加照明%），節能核心 ×2
M.SAMPLE_THREE = { "ledger", "gps", "scan" }
M.SAMPLE_FULL = { "ledger", "gps", "light", "scan", "mildetect", "relay" }
function M.drainOf(s, id)
    for _, d in ipairs(M.DRAINS) do
        if d[1] == id then return s.sb[d[2]] or 0 end
    end
    return 0
end
function M.runtime(s, mods, lit)
    local pct, eco = 0, false
    for _, id in ipairs(mods) do
        pct = pct + M.drainOf(s, id)
        if id == "eco" then eco = true end
    end
    if lit then pct = pct + (s.sb.LightDrain or 0) end
    return s.sb.FullHours / (1 + pct / 100) * (eco and 2 or 1)
end
function M.hoursText(h)
    local n = math.floor(h + 0.5)
    if n < 48 then return T("Hours", tostring(n)) end
    local d, r = math.floor(n / 24), n % 24
    if r == 0 then return T("Days", tostring(d)) end
    return T("DaysHours", tostring(d), tostring(r))
end

-- 負重上限加成的百分比（格數 × 12.5；格數說明與一覽共用）
function M.weightPct(units) return M.chanceText(units * W.WEIGHT_UNIT_PCT) end
-- 一覽「目前」欄：負重核心（每階格數與三顆全裝的總加成）；節能核心（耐力加成，設 0 的那項不寫；沒電保留小地圖）
function M.weightText(s)
    local sb = s.sb
    if not sb.WeightEnabled then return T("SumV_off") end
    local all = sb.WeightUnits1 + sb.WeightUnits2 + sb.WeightUnits3
    return T("SumV_weight", tostring(sb.WeightUnits1), tostring(sb.WeightUnits2), tostring(sb.WeightUnits3),
        tostring(all), M.weightPct(all))
end
function M.ecoText(s)
    local d, r = s.sb.EcoEnduranceDrain, s.sb.EcoEnduranceRegen
    local what
    if d > 0 and r > 0 then what = T("Eco_both", tostring(d), tostring(r))
    elseif d > 0 then what = T("Eco_drain", tostring(d))
    elseif r > 0 then what = T("Eco_regen", tostring(r))
    else what = T("Eco_none") end
    if s.sb.EcoKeepsMap then return T("SumV_ecoMap", what) end
    return what
end

-- 草稿下預裝會不會發生：有機率大於 0 的掉錶規則，而且預裝池（W.preloadPool：功能關閉的模組不裝）還有模組。
-- 同玩家看的取得方式 C.acquireInfo 的條件；那邊不比機率，是因為 W.guideList 的規則已經濾掉機率 0 的（A.lists）
function M.preloadAny(s)
    local drops = false
    for _, r in ipairs(s.drops) do
        drops = drops or (string.sub(tostring(r.item), 1, 6) == "watch:" and type(r.chance) == "number" and r.chance > 0)
    end
    if not drops then return false end
    for _, id in ipairs(W.GENERAL_MODULES) do
        local b, on = W.BUILTIN[id], true
        for _, f in ipairs(M.FEATURES) do
            if b and f.id == b.feature then on = f.values[s.sb[f.key]] ~= "off" end
        end
        if on then return true end
    end
    return false
end

-- ===== 目前設定一覽（設計稿 summaryItems）=====
-- 兩欄表的列：{ id, label（項目）, value（目前） }；id 不變（視窗拿草稿與 base 的同 id 比對，標出改過還沒套用的值）。
-- econReady＝伺服器的 Economy 整合是 READY（W.econStatus）。
local function row(out, id, label, value) out[#out + 1] = { id = id, label = label, value = value } end
function M.summary(s, econReady)
    if not s.sb.Enabled then
        return { { id = "system", label = T("SumL_system"), value = T("SumV_disabled") } }
    end
    local out = {}
    for _, f in ipairs(M.FEATURES) do row(out, f.key, M.featureName(f.id), M.ruleText(f, s.sb[f.key])) end
    for _, t in ipairs(M.TIERS) do
        row(out, t.key, getText("IGUI_MinidoracatWatch_Slot_" .. t.id), M.tierText(M.tierEntry(s, t.key), econReady))
    end
    for _, slot in ipairs(M.addonSlots()) do
        row(out, "slot:" .. slot.id, M.slotName(slot), M.tierText(M.slotEntry(s, slot.id), econReady))
    end
    local battery = T("Tab_battery")
    if not s.sb.NeedBattery then
        row(out, "battery", battery, T("SumV_noBattery")) -- 不扣電：耗電與充電都用不到
    else
        row(out, "battery", battery, T("SumV_battery", tostring(s.sb.FullHours),
            T(s.sb.DrainOffline and "Sum_OfflineOn" or "Sum_OfflineOff"), T(s.sb.DrainPaused and "Sum_PauseOn" or "Sum_PauseOff")))
        row(out, "dead", T("SumL_dead"), M.valueText("DeadMode", s.sb.DeadMode))
        local tuned = 0
        for _, d in ipairs(M.DRAINS) do
            if s.sb[d[2]] ~= M.FIELD[d[2]].default then tuned = tuned + 1 end
        end
        for _, m in ipairs(M.addonModules()) do
            if M.addonDrain(s, m) ~= m.drain then tuned = tuned + 1 end
        end
        if s.sb.LightDrain ~= M.FIELD.LightDrain.default then tuned = tuned + 1 end
        row(out, "drains", T("Drains"), T("SumV_drains",
            tuned > 0 and T("Sum_DrainsTuned", tostring(tuned)) or T("Sum_DrainsDefault"), tostring(s.sb.LightDrain)))
        -- 充電（設計稿 summaryItems 的 charge）
        local car, house = s.sb.ChargeCar, s.sb.ChargeHouse
        local how
        if car and house then how = T("Charge_both", tostring(s.sb.CarHours), tostring(s.sb.HouseHours))
        elseif car then how = T("Charge_car", tostring(s.sb.CarHours))
        elseif house then how = T("Charge_house", tostring(s.sb.HouseHours))
        else how = T("Charge_none") end
        row(out, "charge", T("SumL_charge"), how)
    end
    local styles = 0
    for _, st in ipairs(M.LOOT_STYLES) do
        if s.sb["Loot" .. st] then styles = styles + 1 end
    end
    local loot
    if styles == #M.LOOT_STYLES then loot = T("SumV_lootAll", tostring(styles))
    elseif styles > 0 then loot = T("SumV_lootSome", tostring(styles))
    else loot = T("SumV_lootNone") end
    row(out, "loot", T("SumL_loot"), loot)
    local tuned = M.lootTuned(s)
    row(out, "lootItems", T("LootItems"), tuned > 0 and T("Sum_DrainsTuned", tostring(tuned)) or T("Sum_DrainsDefault"))
    row(out, "weight", getText("IGUI_MinidoracatWatch_WeightCores"), M.weightText(s))
    row(out, "eco", M.moduleName("eco"), M.ecoText(s))
    if s.sb.ZombieDrops then
        row(out, "drops", T("Tab_zombies"), T("SumV_drops", tostring(#s.drops), tostring(s.sb.ZombieDropCap)))
        if s.sb.ZombiePreload > 0 and M.preloadAny(s) then
            row(out, "preload", T("SumL_preload"), T("SumV_preload", tostring(s.sb.ZombiePreload)))
        end
    else
        row(out, "drops", T("Tab_zombies"), T("SumV_off"))
    end
    row(out, "guide", M.sbLabel("AcquireGuide"), M.valueText("AcquireGuide", s.sb.AcquireGuide))
    return out
end

-- ===== 這次會改變什麼（原本 → 改成）=====
function M.valueText(key, v)
    local f = M.FIELD[key]
    if f.kind == B then return T(v and "On" or "Off") end
    if f.kind == E then return getText("Sandbox_MinidoracatWatch_" .. key .. "_option" .. tostring(v)) end
    return M.num(v)
end

-- 改了會讓自動續租暫停、要玩家重新同意的欄位（Economy 的設計，Phase 6 D3）：每一級的租金、幣別、天數
local TERMS = {}
for _, t in ipairs(M.TIERS) do
    TERMS[t.key .. "RentPrice"], TERMS[t.key .. "Currency"], TERMS[t.key .. "RentDays"] = true, true, true
end
TERMS.SlotAddonRentPrice, TERMS.SlotAddonCurrency, TERMS.SlotAddonRentDays = true, true, true
local RULE_KEYS = {}
for _, f in ipairs(M.FEATURES) do RULE_KEYS[f.key] = f end

local function sameEntry(a, b)
    if a == nil or b == nil then return a == b end
    for _, k in ipairs(W.SLOT_CFG_KEYS) do
        if a[k] ~= b[k] then return false end
    end
    return true
end
-- 第三方槽位一欄的值（白話，給「這次會改變」）
local function entryValue(k, v)
    if k == "mode" then return T("ModeOpt_" .. tostring(v)) end
    if k == "currency" then return M.currencyName(v) end
    if type(v) == "boolean" then return T(v and "On" or "Off") end
    return M.num(v)
end

-- 把 from 之後新增的行標成 id 頁
local function tag(tabs, lines, from, id)
    for i = from + 1, #lines do tabs[i] = id end
end

local function sameDrop(x, y)
    if x.group ~= y.group or x.item ~= y.item or x.chance ~= y.chance then return false end
    if x.group ~= "custom" or x.outfits == y.outfits then return true end
    local a, b = x.outfits, y.outfits
    if not a or not b or #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

function M.dropsEqual(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if not sameDrop(a[i], b[i]) then return false end end
    return true
end

-- 先保留最長的同序段（含重複規則），剩下成對的才是移動。只算兩端相同區間以外的部分。
local function diffDrops(lines, a, b)
    local lo, hi, tail = 1, #a, #b
    while lo <= hi and lo <= tail and sameDrop(a[lo], b[lo]) do lo = lo + 1 end
    if lo > hi and lo > tail then return end
    while hi >= lo and tail >= lo and sameDrop(a[hi], b[tail]) do hi, tail = hi - 1, tail - 1 end
    local lengths = { [hi + 1] = {} }
    for i = hi, lo, -1 do
        local row, nextRow = {}, lengths[i + 1]
        for j = tail, lo, -1 do
            if sameDrop(a[i], b[j]) then row[j] = 1 + (nextRow[j + 1] or 0)
            else row[j] = math.max(nextRow[j] or 0, row[j + 1] or 0) end
        end
        lengths[i] = row
    end
    local position, used, j = {}, {}, lo
    for i = lo, hi do
        while j <= tail and (lengths[i][j + 1] or 0) == lengths[i][j] do j = j + 1 end
        if j <= tail and sameDrop(a[i], b[j]) then
            position[i], used[j], j = j, true, j + 1
        end
    end
    local moved = false
    for i = lo, hi do
        if not position[i] then
            for k = lo, tail do
                if not used[k] and sameDrop(a[i], b[k]) then
                    position[i], used[k], moved = k, true, true
                    break
                end
            end
            if not position[i] then lines[#lines + 1] = T("Diff_DropDel", M.ruleSentence(a[i])) end
        end
    end
    for k = lo, tail do
        if not used[k] then lines[#lines + 1] = T("Diff_DropAdd", M.ruleSentence(b[k])) end
    end
    if not moved then return end
    -- 依舊順位列出對應的新順位；每行至多十組，200 條反序也不會用完稽核行數或單行長度。
    local before, after = {}, {}
    for i = lo, hi do
        local k = position[i]
        if k and i ~= k then
            before[#before + 1], after[#after + 1] = "#" .. i, "#" .. k
        end
        if #before == 10 or (i == hi and #before > 0) then
            lines[#lines + 1] = T("Diff_Line", T("Tab_zombies"), table.concat(before, ", "), table.concat(after, ", "))
            before, after = {}, {}
        end
    end
end

-- 回 lines（白話）, priceWarn（租約條款改了）, count（改了幾項，給「有 N 項修改」）, tabs（和前 count 行平行：
-- 那一行在哪一頁，給頁籤的「未套用」標記與檢查窗分組）。warn 時第 count+1 行是 Diff_PriceWarn（不屬於任何頁）。
function M.diff(a, b)
    local lines, warn, tabs = {}, false, {}
    for _, f in ipairs(M.FIELDS) do
        local k = f[1]
        if a.sb[k] ~= b.sb[k] then
            local feature = RULE_KEYS[k]
            local line
            if feature then
                line = T("Diff_Line", M.featureName(feature.id), M.ruleText(feature, a.sb[k]), M.ruleText(feature, b.sb[k]))
                local to = feature.values[b.sb[k]]
                if to == "module" or to == "off" then line = T("Diff_Note", line, T("Note_rule_" .. to)) end
            else
                line = T("Diff_Line", M.sbLabel(k), M.valueText(k, a.sb[k]), M.valueText(k, b.sb[k]))
                if k == "FullHours" then line = T("Diff_Note", line, T("Note_FullHours")) end
            end
            lines[#lines + 1] = line
            tabs[#lines] = M.FIELD[k].tab
            if TERMS[k] then warn = true end
        end
    end
    -- 第三方模組耗電
    local from = #lines
    local seen = {}
    for _, m in ipairs(M.addonModules()) do
        seen[m.id] = true
        local x, y = M.addonDrain(a, m), M.addonDrain(b, m)
        if x ~= y then lines[#lines + 1] = T("Diff_Drain", M.moduleName(m.id), tostring(x), tostring(y)) end
    end
    for id, v in pairs(b.drains) do
        if not seen[id] and a.drains[id] ~= v then
            lines[#lines + 1] = T("Diff_Drain", id, tostring(a.drains[id] or "-"), tostring(v))
        end
    end
    tag(tabs, lines, from, "battery")
    from = #lines
    -- 第三方槽位逐槽設定：每一欄各自一行（欄名同槽位頁右邊表單的欄名）；租金、幣別、天數改了要提醒
    for _, slot in ipairs(M.addonSlots()) do
        if not sameEntry(a.addon[slot.id], b.addon[slot.id]) then
            local x, y = M.slotEntry(a, slot.id), M.slotEntry(b, slot.id)
            local name, before = M.slotName(slot), #lines
            for _, k in ipairs(W.SLOT_CFG_KEYS) do
                if x[k] ~= y[k] then
                    lines[#lines + 1] = T("Diff_Line", T("Sum_Line", name, T("Col_" .. k)), entryValue(k, x[k]), entryValue(k, y[k]))
                end
            end
            -- 生效的值沒變（改成「用預設」、或改回原值）：仍算一項，寫成開啟方式那句話
            if #lines == before then lines[#lines + 1] = T("Diff_Line", name, M.tierText(x, true), M.tierText(y, true)) end
            if y.mode == "econ" and (x.rentPrice ~= y.rentPrice or x.currency ~= y.currency or x.rentDays ~= y.rentDays) then
                warn = true
            end
        end
    end
    tag(tabs, lines, from, "slots")
    from = #lines
    -- 各物品的戰利品倍率：照列的順序，一樣一行
    for _, g in ipairs(M.lootGroups()) do
        for _, row in ipairs(g.rows) do
            local x, y = a.loot[row.type] or 1, b.loot[row.type] or 1
            if x ~= y then
                lines[#lines + 1] = T("Diff_Line", T("LootDiff", getItemNameFromFullType(row.type)), M.stepText(x), M.stepText(y))
            end
        end
    end
    tag(tabs, lines, from, "acquire")
    from = #lines
    diffDrops(lines, a.drops, b.drops)
    tag(tabs, lines, from, "zombies")
    local n = #lines
    if warn then lines[#lines + 1] = T("Diff_PriceWarn") end
    return lines, warn, n, tabs
end

-- ===== 快速方案（設計稿 PRESETS）=====
function M.applyPreset(s, id)
    if id == "solo" then -- 單人：W.SOLO_PROFILE 全部改成單人值（管理員自己按的，不看現在是不是多人預設）
        for _, e in ipairs(W.SOLO_PROFILE) do s.sb[e.key] = e.sp end
        return true
    end
    local hours = { easy = 168, standard = 72, hard = 24 }
    if not hours[id] then return false end
    s.sb.FullHours = hours[id]
    s.sb.MinimapRule = 2
    for _, f in ipairs(M.FEATURES) do
        if f.id ~= "minimap" and f.id ~= "light" then s.sb[f.key] = id == "easy" and 1 or 3 end
    end
    if id ~= "easy" then s.sb.RuleLight = 1 end
    s.sb.DeadMode = id == "easy" and 2 or 1 -- 寬鬆：沒電時保留小地圖（設計稿 PRESETS）
    if id == "easy" then
        for _, t in ipairs(M.TIERS) do s.sb[t.key] = 1 end
        s.sb.SlotAddon = 1
        for _, e in pairs(s.addon) do e.mode = "free" end
    end
    return true
end

-- ===== 驗證（送出前；伺服器另外再驗）=====
function M.validInt(key, v)
    local f = M.FIELD[key]
    return type(v) == "number" and v == math.floor(v) and v >= f.min and v <= f.max
end
function M.validChance(c) return type(c) == "number" and c == c and c >= 0 and c <= 100 end
-- 自訂服裝欄的文字 → 清單（逗號或空白分隔；名字只收英數、底線、連字號，和伺服器一致）；不合法回 nil
function M.parseOutfits(text)
    local out = {}
    for part in string.gmatch(tostring(text or ""), "[^,%s]+") do
        if not string.match(part, "^[%w_%-]+$") or #part > 64 then return nil end
        out[#out + 1] = part
    end
    if #out == 0 or #out > 64 then return nil end
    return out
end
-- 回問題數（0＝可以送）
function M.problems(s)
    local n = 0
    for _, f in ipairs(M.FIELDS) do
        local v = s.sb[f[1]]
        if f[2] == I and not M.validInt(f[1], v) then n = n + 1 end
        if f[2] == E and not (type(v) == "number" and v >= f[3] and v <= f[4]) then n = n + 1 end
        if f[2] == B and type(v) ~= "boolean" then n = n + 1 end
    end
    for _, r in ipairs(s.drops) do
        if not M.validChance(r.chance) then n = n + 1 end
        if r.group == "custom" and not (type(r.outfits) == "table" and #r.outfits > 0) then n = n + 1 end
    end
    for _, v in pairs(s.drains) do
        if not (type(v) == "number" and v == math.floor(v) and v >= 0 and v <= 1000) then n = n + 1 end
    end
    for _, v in pairs(s.loot) do
        if not W.LOOT_STEP_SET[v] then n = n + 1 end
    end
    return n
end

-- ===== 送出 =====
-- 改了哪些沙盒鍵：{ { key, value } … }（照 FIELDS 順序）
function M.sandboxChanges(a, b)
    local out = {}
    for _, f in ipairs(M.FIELDS) do
        if a.sb[f[1]] ~= b.sb[f[1]] then out[#out + 1] = { f[1], b.sb[f[1]] } end
    end
    return out
end

local function mapEqual(a, b, same)
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k, v in pairs(b) do if not same(a[k], v) then return false end end
    return true
end
local function eq(x, y) return x == y end

-- 伺服器 adminSet 的 args：只帶有改的清單區段（設定檔的形狀）
function M.payload(a, b, rev, reason, changes)
    local lists = {}
    if not M.dropsEqual(a.drops, b.drops) then
        local out = {}
        for i, r in ipairs(b.drops) do
            out[i] = { group = r.group, item = r.item, chance = r.chance }
            if r.group == "custom" then out[i].outfits = r.outfits end
        end
        lists.zombieDrops = out
    end
    if not mapEqual(a.drains, b.drains, eq) then lists.moduleDrains = b.drains end
    if not mapEqual(a.addon, b.addon, sameEntry) then lists.addonSlots = b.addon end
    if not mapEqual(a.loot, b.loot, eq) then lists.lootItems = b.loot end
    return { expected = rev, reason = reason, changes = changes, lists = lists, sandbox = #M.sandboxChanges(a, b) }
end

-- 套用沙盒（伺服器 adminResult 成功之後）：
--   MP：照原版沙盒介面（ISServerSandboxOptionsUI.lua:762-771）複製一份、改值、sendToServer；伺服器 Java 端驗權限、
--       toLua、存 <伺服器名>_SandboxVars.lua、廣播給所有連線（42.23 RC4：GameServer.java:1614-1632、GameClient.java:2474-2482）。
--       這是原版封包，不讀寫 MOD 私檔；清單或稽核未確認時，onResult 不會走到這裡。
--   單機：直接 set 原生選項再 toLua（SandboxOptions.java:279-285）讓 SandboxVars 立刻跟上；存檔時寫進 map_sand.bin
--       （GameWindow.save，GameWindow.java:1032-1040）。
function M.applySandbox(changes)
    if #changes == 0 then return end
    if isClient() then
        local copy = SandboxOptions.new()
        copy:copyValuesFrom(getSandboxOptions())
        for _, c in ipairs(changes) do copy:set("MinidoracatWatch." .. c[1], c[2]) end
        copy:sendToServer()
    else
        local opts = getSandboxOptions()
        for _, c in ipairs(changes) do opts:set("MinidoracatWatch." .. c[1], c[2]) end
        opts:toLua()
    end
end

return M
