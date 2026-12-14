-- MinidoracatMiniMapWatchFor42 E2E（server）：付款條件（天數／寬限）在按下付款後改變的伺服器端夾具。
-- 錢包與權益讀取沿用 watch-econ-mp 的夾具（give／setBalance／info／econSetup／econInfo；info 的槽位改成照產品查，
-- 多回方案版本、訂單數與這張租約的條款，watch_ext／watch_core 的舊欄位不變）。新的只有 termsChange：
-- 照管理員改沙盒在伺服器端的結果（原生選項 set＋toLua，AdminModel M.applySandbox／伺服器收到沙盒封包後同樣 toLua），
-- 再呼叫地圖錶自己的方案同步 W.Econ.pushPlans（簽名變了才 setPlan，Economy 公開 API）。不改 Economy、帳本或存檔。
if isClient() then return end
local W = MinidoracatWatchCore
local EC = MinidoracatEconomy
local seq = 0

local function login(player) return EC and EC.Server and EC.Server.login(player) or player:getUsername() end

local function give(player, item)
    local inv = player:getInventory()
    inv:AddItem(item)
    sendAddItemToContainer(inv, item)
    return item
end

-- 合成測試錢包（watch-econ-mp 原樣）：SYSTEM_MINT 補到或扣到指定餘額
local function setBalance(user, target)
    local have = EC.Ledger.getBalance(user, "survivor").available
    seq = seq + 1
    local opts = { requestId = "e2e-watch-terms-" .. getTimestampMs() .. "-" .. seq, reasonCode = "e2e" }
    if target > have then return EC.Ledger.credit(user, "survivor", target - have, "SYSTEM_MINT", opts) end
    if target < have then return EC.Ledger.debit(user, "survivor", have - target, "SYSTEM_MINT", opts) end
    return { ok = true }
end

local function planOf(pid)
    local ok, res = pcall(W.Econ.src.getPlan, pid)
    return ok and type(res) == "table" and res.plan or nil
end

local function info(player, pid)
    local user = login(player)
    local snap = W.Econ.src and W.Econ.src.getEntitlement(user, pid)
    local ent = snap and snap.entitlement or {}
    local r = ent.rentals and ent.rentals[#ent.rentals] or {}
    local slot = W.Econ.slotByProduct[pid] or W.slotById.ext
    local buys = 0 -- 玩家自己付的訂單（自動續租的 auto=true 不算）
    for _, o in ipairs(snap and snap.orders or {}) do
        if not o.auto then buys = buys + 1 end
    end
    W.invalidate()
    local t = r.terms or {}
    local out = { ok = true, now = getTimestampMs(), user = user, status = W.Econ.status, freeze = W.Econ.freeze,
        balance = EC.Ledger.getBalance(user, "survivor").available, permanent = ent.permanent,
        state = r.state, paidUntil = r.paidUntil, graceUntil = r.graceUntil, autoState = r.autoRenewState,
        notice = ent.notice and ent.notice.code, noticeError = ent.notice and ent.notice.error,
        rentals = ent.rentals and #ent.rentals or 0, valid = W.Econ.valid(player, slot),
        scan = MinidoracatWatchAPI.getWatchModuleState(player, "scan"),
        comm = MinidoracatWatchAPI.getWatchModuleState(player, "comm"),
        orders = buys, plan = planOf(pid), termsDays = t.days, termsGrace = t.graceHours, termsAmount = t.amount,
        termsRev = r.termsRevision }
    local pl = out.plan or {}
    print("[E2E] econInfo " .. pid .. " state=" .. tostring(out.state) .. " valid=" .. tostring(out.valid)
        .. " balance=" .. tostring(out.balance) .. " rentals=" .. out.rentals .. " orders=" .. buys
        .. " plan rev=" .. tostring(pl.revision) .. " " .. tostring(pl.rentalPrice) .. " " .. tostring(pl.rentalCurrency)
        .. " " .. tostring(pl.rentalDays) .. "d/" .. tostring(pl.graceHours) .. "h terms=" .. tostring(t.days) .. "d/"
        .. tostring(t.graceHours) .. "h rev=" .. tostring(out.termsRev))
    return out
end

E2E.serverCommands.econSetup = function(player, args)
    local ids = {}
    for i, t in ipairs(args.types) do ids[i] = give(player, instanceItem(t)):getID() end
    local res = setBalance(login(player), args.balance)
    local out = info(player, "watch_ext")
    out.ids, out.credited = ids, res and res.ok == true
    print("[E2E] econSetup status=" .. tostring(W.Econ.status) .. " freeze=" .. tostring(W.Econ.freeze)
        .. " balance=" .. tostring(out.balance))
    E2E.reply(player, "econSetup", out)
end

E2E.serverCommands.econInfo = function(player, args)
    E2E.reply(player, "econInfo", info(player, args.pid))
end

-- 改一個沙盒值（key 不含 MinidoracatWatch. 前綴）並立刻跑地圖錶的方案同步；value 和現值相同＝對照組（不該升版）
local FIELD = { RentDays = "rentalDays", RetryHours = "graceHours" }
E2E.serverCommands.termsChange = function(player, args)
    local field = FIELD[tostring(args.key):match("(%u%l+%u%l+)$") or ""]
    local before = planOf(args.pid) or {}
    local opts = getSandboxOptions()
    local okSet = opts:getOptionByName("MinidoracatWatch." .. args.key) ~= nil
    if okSet then
        opts:set("MinidoracatWatch." .. args.key, args.value)
        opts:toLua()
        W.Econ.pushPlans()
    end
    local after = planOf(args.pid) or {}
    local out = { ok = okSet and field ~= nil, pid = args.pid, key = args.key, sandbox = W.sandbox(args.key),
        revBefore = before.revision, revAfter = after.revision,
        before = field and before[field], after = field and after[field], at = getTimestampMs() }
    print("[E2E] termsChange " .. tostring(args.pid) .. " " .. tostring(args.key) .. "=" .. tostring(args.value)
        .. " sandbox=" .. tostring(out.sandbox) .. " " .. tostring(field) .. " " .. tostring(out.before) .. "->"
        .. tostring(out.after) .. " rev " .. tostring(out.revBefore) .. "->" .. tostring(out.revAfter))
    E2E.reply(player, "termsChange", out)
end
