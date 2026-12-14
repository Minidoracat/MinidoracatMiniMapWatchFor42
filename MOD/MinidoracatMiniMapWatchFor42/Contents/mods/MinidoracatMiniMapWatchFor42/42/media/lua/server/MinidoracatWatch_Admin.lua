-- MinidoracatWatch_Admin.lua：管理員設定視窗的伺服器端（Phase 4；伺服器／單機）。
-- 使用者裁定（規劃書 §0「管理」）：數值存沙盒、清單存伺服器設定檔。本檔管清單那一半與權限、版本、審計：
--   - 設定檔區段 moduleDrains（第三方模組耗電）與 addonSlots（第三方槽位逐槽設定），讀取端在 shared W.listValue。
--   - 管理員視窗的讀取（adminGet → adminState）與寫回（adminSet → adminResult）：
--     權限＝原版沙盒介面同一個（W.isSettingsAdmin，伺服器這裡再查一次，不信客戶端）；
--     版本＝Cfg.revision（設定檔內容換了就 +1，含手改檔與視窗寫回），請求帶 expected，不同就拒絕（兩位管理員同時改，
--     後送出的不會蓋掉先送出的；照車輛管理 PaidSlots 管理員 SET 的 expectedRevision）；
--     清單逐區段驗證（Cfg.save：任一區段不合格整筆不動），寫檔讀回比對成功才換值；
--     先寫申請與原因，確認稽核接續後才寫清單。申請不代表後續清單或原版沙盒已經落盤。
--   - 沙盒數值由客戶端在 adminResult 成功之後自己送（SandboxOptions:sendToServer；伺服器 Java 端只收有
--     SandboxOptions 權限的連線，PacketTypes.java:421、:301-311；收到後 toLua、存 <伺服器名>_SandboxVars.lua、
--     廣播給所有連線，GameServer.java:1710-1726）。沙盒這一半也算一次套用：版本照樣 +1，另一位管理員的舊畫面會被擋。
--   - 清單變了（任何原因）就廣播給所有客戶端（W.CMD_LISTS）；客戶端第一個 tick 補要一次（W.CMD_LISTS_REQ）。
-- 單機：客戶端直接呼叫 A.state／A.apply（同一個 Lua 狀態），不發指令、不推送。
-- MP 客戶端也會載入 media/lua/server（GameLoadingState.java:148），所以先以 isClient() 早退。
if isClient() then return end
require "MinidoracatWatch"
require "MinidoracatWatch_Config"
require "MinidoracatWatch_Drops" -- zombieDrops 先登記：設定檔裡區段照 zombieDrops、moduleDrains、addonSlots 排
local W = MinidoracatWatchCore
local Cfg = W.Config
local A = {}
W.Admin = A

A.CMD_GET = W.CMD_ADMIN_GET
A.CMD_STATE = W.CMD_ADMIN_STATE
A.CMD_SET = W.CMD_ADMIN_SET
A.CMD_RESULT = W.CMD_ADMIN_RESULT
A.AUDIT_FILE = "admin-audit.log"
A.MAX_ENTRIES = 64     -- moduleDrains／addonSlots 各自最多幾筆
A.MAX_CHANGES = 300    -- 一次套用最多記幾行變更
A.MAX_TEXT = 400       -- 原因與每行變更的長度上限

-- ===== 設定檔區段 =====
-- 物件區段：本檔寫出的空物件是 []（Cfg.encode 把空表當陣列），所以空陣列也收
local function objectOf(raw)
    if type(raw) ~= "table" or raw == Cfg.NULL then return nil end
    if Cfg.isArray(raw) and #raw > 0 then return nil end
    return raw
end
local function intIn(v, lo, hi) return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi end

-- moduleDrains：{ [第三方模組 id] = 0..1000 的整數 % }。內建模組的耗電在沙盒，不收；沒登記的 id 照收
-- （提供模組的 MOD 暫時被移除時設定不消失）。
function A.parseDrains(raw)
    local t = objectOf(raw)
    if not t then return nil, { "must be an object of module id -> drain percent" } end
    local out, problems, n = {}, {}, 0
    for id, v in pairs(t) do
        n = n + 1
        if not W.validId(id) then
            problems[#problems + 1] = "bad module id " .. tostring(id)
        elseif W.BUILTIN[id] then
            problems[#problems + 1] = id .. " is built in: its drain is a sandbox option"
        elseif not intIn(v, 0, 1000) then
            problems[#problems + 1] = id .. ": drain must be a whole number from 0 to 1000"
        else
            out[id] = v
        end
    end
    if n > A.MAX_ENTRIES then problems[#problems + 1] = "more than " .. A.MAX_ENTRIES .. " modules" end
    if #problems > 0 then return nil, problems end
    return out
end

-- addonSlots：{ [第三方槽位 id] = { mode = free|card|econ|off, buy?, buyPrice?, rent?, rentPrice?, card?, currency?,
-- rentDays?, retryHours?, reminderHours?, autoRenew? } }；沒寫的欄位照沙盒 SlotAddon*（card＝經濟系統也接受解鎖卡）。
-- 內建槽位不收。
local SLOT_KEYS = {}
for _, k in ipairs(W.SLOT_CFG_KEYS) do SLOT_KEYS[k] = true end
local SLOT_INTS = { { "buyPrice", 1, 1000000000 }, { "rentPrice", 1, 1000000000 }, { "rentDays", 1, 365 },
    { "retryHours", 0, 168 }, { "reminderHours", 0, 168 } }
function A.parseSlots(raw)
    local t = objectOf(raw)
    if not t then return nil, { "must be an object of slot id -> settings" } end
    local out, problems, n = {}, {}, 0
    local function bad(id, why) problems[#problems + 1] = tostring(id) .. ": " .. why end
    for id, e in pairs(t) do
        n = n + 1
        local s = W.validId(id) and W.slotById[id]
        if not W.validId(id) then
            bad(id, "bad slot id")
        elseif s and s.tier ~= "addon" then
            bad(id, "built-in slot: use the sandbox options")
        elseif type(e) ~= "table" or e == Cfg.NULL or Cfg.isArray(e) then
            bad(id, "must be an object")
        else
            local ok = true
            for k in pairs(e) do
                if not SLOT_KEYS[k] then bad(id, "unknown field " .. tostring(k)); ok = false end
            end
            if not W.MODE_VALUE[e.mode] then bad(id, "mode must be free, card, econ or off"); ok = false end
            for _, f in ipairs({ "buy", "rent", "card", "autoRenew" }) do
                if e[f] ~= nil and type(e[f]) ~= "boolean" then bad(id, f .. " must be true or false"); ok = false end
            end
            if e.currency ~= nil and not W.CURRENCY_VALUE[e.currency] then
                bad(id, "currency must be survivor or cat"); ok = false
            end
            for _, r in ipairs(SLOT_INTS) do
                local f = r[1]
                if e[f] ~= nil and not intIn(e[f], r[2], r[3]) then
                    bad(id, f .. " must be a whole number from " .. r[2] .. " to " .. r[3]); ok = false
                end
            end
            if ok then
                local copy = {}
                for _, k in ipairs(W.SLOT_CFG_KEYS) do copy[k] = e[k] end
                out[id] = copy
            end
        end
    end
    if n > A.MAX_ENTRIES then problems[#problems + 1] = "more than " .. A.MAX_ENTRIES .. " slots" end
    if #problems > 0 then return nil, problems end
    return out
end

Cfg.keyOrder(W.SLOT_CFG_KEYS)
Cfg.section("moduleDrains", { default = function() return {} end, parse = A.parseDrains })
Cfg.section("addonSlots", { default = function() return {} end, parse = A.parseSlots })

-- ===== 推送清單（MP 伺服器）=====
-- 第三方模組耗電與逐槽設定照原樣；玩家看的取得方式（2026-10-15）照開放程度裁切，開放程度不夠的欄位不送，
-- 玩家從封包也讀不到：逐項倍率 3 全送、2 只送「不出現」（0）的物品、1 不送；殭屍掉落規則 2 起送殭屍類型與掉落物
-- （機率 0 的不送，自訂服裝不送服裝清單），機率與每隻上限只在 3 送；掉落總開關關著就不送規則
function A.lists()
    local out = { moduleDrains = W.copyTable(Cfg.get("moduleDrains") or {}),
        addonSlots = W.copyTable(Cfg.get("addonSlots") or {}), lootItems = {} }
    local level = W.guideLevel()
    if level == W.GUIDE_OFF then return out end
    for t, f in pairs(Cfg.get("lootItems") or {}) do
        if level == W.GUIDE_RATES or f == 0 then out.lootItems[t] = f end
    end
    if W.sandbox("ZombieDrops", true) == false then return out end
    local rates = level == W.GUIDE_RATES
    local drops = {}
    for _, r in ipairs(Cfg.get("zombieDrops") or {}) do
        if r.chance > 0 then
            drops[#drops + 1] = { group = r.group, item = r.item, chance = rates and r.chance or nil }
        end
    end
    out.drops = drops
    if rates then out.dropCap = W.Drops.cap() end
    return out
end
-- 單機玩家看的那份（W.guideList）：同一個裁切的快取，設定檔或開放程度變了才重算
local view = nil
function A.view()
    if not view then view = A.lists() end
    return view
end
function A.pushLists(player)
    if not isServer() then return end
    W.invalidate()
    if player then
        local args = A.lists()
        args.to = player:getUsername()
        sendServerCommand(player, W.MODULE, W.CMD_LISTS, args)
    else
        sendServerCommand(W.MODULE, W.CMD_LISTS, A.lists()) -- 沒有 player＝廣播（LuaManager.java:8956-8959）
    end
end
Cfg.onBump = function()
    view = nil
    if isServer() then A.pushLists() else W.invalidate() end
end
-- 開放程度、殭屍掉落的開關與每隻上限是原生沙盒：原版沙盒介面改的不會 bump 設定檔，所以每 2 秒比一次，變了就重送
-- （單機只清快取）
A.POLL_MS = 2000
local lastSig, lastPoll = nil, nil
function A.tick()
    local now = getTimestampMs()
    if lastPoll and now >= lastPoll and now - lastPoll < A.POLL_MS then return end
    lastPoll = now
    local sig = W.guideLevel() .. "|" .. tostring(W.sandbox("ZombieDrops", true) ~= false) .. "|" .. W.Drops.cap()
    if lastSig ~= nil and sig ~= lastSig then
        view = nil
        A.pushLists()
    end
    lastSig = sig
end
Events.OnTickEvenPaused.Add(A.tick)

-- ===== 讀取（管理員視窗開啟時）=====
-- 先 poll：剛手改過的檔案也算進來（版本跟著 +1）
function A.state()
    Cfg.poll()
    local s = { rev = Cfg.revision, econ = W.econStatus }
    for _, name in ipairs(Cfg.order) do
        local spec, v = Cfg.sections[name], Cfg.values[name]
        s[name] = spec.export and spec.export(v) or W.copyTable(v)
    end
    return s
end

-- ===== 審計紀錄 =====
local function clean(s)
    if type(s) ~= "string" then return nil end
    s = string.gsub(s, "%c", " ")
    s = string.gsub(s, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    if s == "" or #s > A.MAX_TEXT then return nil end
    return s
end

local function stamp()
    local ok, s = pcall(os.date, "!%Y-%m-%d %H:%M:%S", math.floor(getTimestampMs() / 1000))
    return ok and s and (s .. " UTC") or tostring(getTimestampMs())
end

function A.audit(name, rev, reason, changes)
    local lines = { "[REQUEST " .. stamp() .. "] " .. name .. " (revision " .. rev .. "): " .. reason }
    for _, c in ipairs(changes) do lines[#lines + 1] = "  - " .. c end
    if not Cfg.appendAudit(table.concat(lines, "\n")) then return false end
    W.log("admin settings request by " .. name .. " (revision " .. rev .. ", " .. #changes .. " changes): " .. reason)
    return true
end

-- ===== 單人設定（2026-10-22 使用者裁定）=====
-- 單人存檔第一次載入地圖手錶時（新世界，或存檔裡還沒有地圖手錶每秒建立的 W.SEEN_TABLE＝這次才加入本 MOD），
-- 把沙盒值還是多人預設的項目改成單人設定（W.SOLO_PROFILE）；玩家建立世界時改過的不動，沙盒 SoloDefaults 關掉就不做。
-- 玩過地圖手錶的單人存檔不動（使用者裁定；要改就用設定視窗的「單人」快速套用）；專用伺服器與自架（Host）不套用。
-- OnInitGlobalModData 的參數＝新世界（GlobalModData.java:51-55；沒有 map_ver.bin、也不是 MP 客戶端，
-- GameLoadingState.java:234-256）；這時存檔的沙盒已經載入（SandboxOptions.load 在 IsoWorld.java:1896，
-- GlobalModData.init 在 :2009）。寫法同設定視窗的單機套用（AdminModel M.applySandbox）：set＋toLua，存檔時寫進 map_sand.bin。
function A.applySolo(isNewGame)
    if isServer() or not W.enabled() or W.nativeSandbox("SoloDefaults", true) == false then return end
    if isNewGame ~= true and ModData.exists(W.SEEN_TABLE) then return end
    local opts = getSandboxOptions()
    local keys, lines = {}, {}
    for _, e in ipairs(W.SOLO_PROFILE) do
        local name = "MinidoracatWatch." .. e.key
        local o = opts:getOptionByName(name)
        if o and o:getValue() == e.mp then
            keys[#keys + 1] = e.key
            lines[#lines + 1] = e.key .. ": " .. tostring(e.mp) .. " -> " .. tostring(e.sp)
        end
    end
    if #keys == 0 or not A.audit("single-player", Cfg.revision, "single-player defaults on first load", lines) then return end
    local i = 1
    for _, e in ipairs(W.SOLO_PROFILE) do
        if e.key == keys[i] then opts:set("MinidoracatWatch." .. e.key, e.sp); i = i + 1 end
    end
    opts:toLua()
    W.soloApplied = keys -- 用戶端進遊戲後跳一次 Toast（client/MinidoracatWatch_Client.lua）
end
Events.OnInitGlobalModData.Add(A.applySolo)

-- ===== 套用 =====
-- args＝{ expected = 版本, reason = 原因, changes = { "原本 → 改成" 文字… }, lists = { 區段名 = 原始值 }?, sandbox = 沙盒改了幾項 }
-- 回 { ok = true, rev } 或 { ok = false, code = denied|bad_request|reason|conflict|invalid|write_failed, rev?, problems? }
local LIST_SECTIONS = { zombieDrops = true, moduleDrains = true, addonSlots = true, lootItems = true }
function A.apply(player, args)
    local name = player and tostring(player:getUsername()) or "?"
    if not W.isSettingsAdmin(player) then
        W.log("admin settings refused for " .. name .. ": no SandboxOptions permission")
        return { ok = false, code = "denied" }
    end
    if type(args) ~= "table" or not W.isFiniteInt(args.expected) or type(args.changes) ~= "table"
            or (args.lists ~= nil and type(args.lists) ~= "table") or #args.changes > A.MAX_CHANGES then
        return { ok = false, code = "bad_request" }
    end
    local reason = clean(args.reason)
    if not reason then return { ok = false, code = "reason" } end
    local changes = {}
    for _, c in ipairs(args.changes) do
        local s = clean(c)
        if not s then return { ok = false, code = "bad_request" } end
        changes[#changes + 1] = s
    end
    local lists, any = {}, false
    for k, v in pairs(args.lists or {}) do
        if not LIST_SECTIONS[k] then return { ok = false, code = "bad_request" } end
        lists[k], any = v, true
    end
    if not any and (tonumber(args.sandbox) or 0) <= 0 then return { ok = false, code = "bad_request" } end
    Cfg.poll() -- 剛手改過的檔案先算進版本
    if not Cfg.writable then return { ok = false, code = "write_failed", rev = Cfg.revision } end
    if args.expected ~= Cfg.revision then return { ok = false, code = "conflict", rev = Cfg.revision } end
    -- 稽核只記申請，不能替尚未送出的原版沙盒封包宣告成功。
    local function recordRequest()
        return A.audit(name, Cfg.revision + 1, reason, changes)
    end
    if any then
        local ok, problems = Cfg.save(lists, recordRequest)
        if not ok then
            local code = problems[1] == "write_failed" and "write_failed" or "invalid"
            local out = {}
            for i = 1, math.min(8, #problems) do out[i] = problems[i] end
            W.log("admin settings from " .. name .. " rejected: " .. table.concat(out, "; "))
            return { ok = false, code = code, problems = out, rev = Cfg.revision }
        end
    else
        if not recordRequest() then return { ok = false, code = "write_failed", rev = Cfg.revision } end
        Cfg.bump() -- 只改沙盒：一樣換版本，擋住另一位管理員的舊畫面
    end
    return { ok = true, rev = Cfg.revision }
end

-- ===== 指令（MP）=====
-- OnClientCommand 的 player 是伺服器用連線反查的（LuaManager.java:8940），payload 指定不了別人。
-- 每人每種指令 250 ms 一次；衝突後視窗立刻要新狀態，SET 不可吞掉這個 GET。
local MIN_INTERVAL_MS = 250
local lastAt = {}
local function throttled(key, now)
    local last = lastAt[key]
    if last and now >= last and now - last < MIN_INTERVAL_MS then return true end
    lastAt[key] = now
    return false
end

function A.onClientCommand(module, command, player, args)
    if module ~= W.MODULE or not player then return end
    local key = tostring(player:getUsername()) .. ":" .. tostring(player:getOnlineID())
    local now = getTimestampMs()
    if command == W.CMD_LISTS_REQ then
        if not throttled(key .. ":l", now) then A.pushLists(player) end
        return
    end
    if command ~= A.CMD_GET and command ~= A.CMD_SET then return end
    local to = player:getUsername()
    local limited = throttled(key .. ":" .. command, now)
    if command == A.CMD_GET then
        if limited then return end
        if not W.isSettingsAdmin(player) then
            W.log("admin settings refused for " .. tostring(to) .. ": no SandboxOptions permission")
            sendServerCommand(player, W.MODULE, A.CMD_RESULT, { to = to, ok = false, code = "denied" })
            return
        end
        local s = A.state()
        s.to = to
        sendServerCommand(player, W.MODULE, A.CMD_STATE, s)
        return
    end
    local res
    if limited then
        if not W.isSettingsAdmin(player) or throttled(key .. ":limited", now) then return end
        res = { ok = false, code = "rate_limit" }
    else
        res = A.apply(player, args)
        if res.ok or res.code == "conflict" then lastAt[key .. ":" .. A.CMD_GET] = nil end
    end
    if type(args) == "table" and W.isFiniteInt(args.request) then res.request = args.request end
    res.to = to
    sendServerCommand(player, W.MODULE, A.CMD_RESULT, res)
end
Events.OnClientCommand.Add(A.onClientCommand)
