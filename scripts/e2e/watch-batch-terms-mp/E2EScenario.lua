-- MinidoracatMiniMapWatchFor42 E2E（client）：付款條件在「按下付款之後、伺服器報價之前」改變時，不得沿用舊的確認扣款。
-- 同價 60 倖存幣、只改每期天數（擴充槽 7→8 天）或寬限（負重槽 I 24→25 小時）：Economy 的方案版本會升、報價金額與幣別不變。
-- 對照組（負重槽 II）在同一時間點重送相同方案（版本不變）：按一次付款就該扣一次。
-- 插入時間點：包住 Economy 客戶端 facade 的 quote（真的那一支照樣呼叫），地圖錶送報價的同一刻先送 termsChange；
-- 兩者走同一條 sendClientCommand，伺服器照順序處理，所以方案在報價前已改、確認頁停在舊條款。是否真的落在這個時間點
-- 不靠推論：報價回來的 termsRevision 要等於 termsChange 回報的新版本（setup 檢查）。付款次數另包 facade 的 purchase 計數。
-- 判定只用伺服器實讀（餘額、玩家訂單數、租約數與條款）＋客戶端送出的 purchase 次數；每段先 log 與拍圖，才斷言。
-- 修前與修後跑同一份：修前預期 days／grace 的「stale confirmation」與「server: no charge」FAIL（已付款），修後全 PASS。
-- 付款按鈕直接呼叫 C.Pay.press（面板按鈕同一個入口），不用真滑鼠。
local W, C = MinidoracatWatchCore, MinidoracatWatchClient
local P = C and C.Pay -- 開機時（主選單）探針先載一次情境，那時 MOD 的 client 檔還沒載入
local SHOT = "mmw-terms-"
local CASES = {
    { tag = "ctl", slot = "wt2", key = "SlotWt2RentDays", field = "rentalDays", from = 7, to = 7 },
    { tag = "days", slot = "ext", key = "SlotExtRentDays", field = "rentalDays", from = 7, to = 8, price = 60 },
    { tag = "grace", slot = "wt1", key = "SlotWt1RetryHours", field = "graceHours", from = 24, to = 25, price = 60 },
    { tag = "before", slot = "adv", key = "SlotAdvRentDays", field = "rentalDays", from = 7, to = 8, price = 150, early = true },
}
local TR = { quotes = {}, buys = {}, arm = {}, pidOf = {} } -- 依產品：報價回覆、送出的 purchase 次數、待插入的改動

local function ask(ctx, flag, cmd, args)
    if not ctx[flag] then
        ctx[flag] = true
        E2E.replies[cmd] = nil
        E2E.server(cmd, args or {})
    end
    return E2E.replies[cmd]
end
local function slot(id) return W.slotById[id] end
local function view(id)
    P.views = {}
    return P.view(slot(id))
end
local function panelAt(id)
    if not C.isPanelOpen() then C.openPanel(0, nil) end
    local pn = C.panel()
    for i, s in ipairs(pn.slots and pn:slots() or W.slotList) do
        if s.id == id then pn.sel = i end
    end
    pn.scanAt = nil
end
-- 驗證過的截圖（runner 回 ack 才算拍到；要 --scratch client1:Screenshots）
local function shot(ctx, file)
    -- 42.23 對版固定的 828ddc7d 探針沒有截圖回條，該版由宿主逐張驗收。
    if not E2E.capture then takeScreenshot(file); return true end
    ctx.shots = ctx.shots or {}
    ctx.shots[file] = ctx.shots[file] or {}
    return E2E.capture(ctx.shots[file], file, function() takeScreenshot(file) end) or nil
end
local function nq(pid) return #(TR.quotes[pid] or {}) end
local function lastQuote(pid) local l = TR.quotes[pid]; return l and l[#l] or {} end
local function sheetOn(pid) return P.sheet ~= nil and P.sheet.pid == pid end

-- 包住 Economy 客戶端 facade（只觀察與插入改動，真的 quote／purchase 照樣送）
local function hook()
    local E = P and P.api()
    if not E then return false end
    if E.e2eTermsHook then return true end
    E.e2eTermsHook = true
    local quote, purchase = E.quote, E.purchase
    E.quote = function(src, pid, kind, qty, cb, rental, periods)
        local a = TR.arm[pid]
        if a then
            TR.arm[pid] = nil
            E2E.replies.termsChange = nil
            E2E.server("termsChange", { pid = pid, key = a.key, value = a.value })
            E2E.log("terms " .. pid .. ": " .. a.key .. "=" .. a.value .. " sent with the pay press, before the quote")
        end
        return quote(src, pid, kind, qty, function(res)
            local q = type(res) == "table" and type(res.quote) == "table" and res.quote or {}
            local list = TR.quotes[pid] or {}
            TR.quotes[pid] = list
            list[#list + 1] = { ok = res and res.ok, err = res and res.error, rev = q.termsRevision, amount = q.amount,
                cur = q.currency }
            if q.id then TR.pidOf[q.id] = pid end
            E2E.log("quote " .. pid .. " #" .. #list .. " ok=" .. tostring(res and res.ok) .. " err=" .. tostring(res and res.error)
                .. " amount=" .. tostring(q.amount) .. " " .. tostring(q.currency) .. " termsRevision=" .. tostring(q.termsRevision))
            if cb then return cb(res) end
        end, rental, periods)
    end
    E.purchase = function(src, quoteId, cb)
        local rid, why = purchase(src, quoteId, cb)
        local pid = TR.pidOf[quoteId] or "?"
        if rid ~= nil then TR.buys[pid] = (TR.buys[pid] or 0) + 1 end
        E2E.log("purchase " .. pid .. " quote=" .. tostring(quoteId) .. " sent=" .. tostring(rid ~= nil) .. " why=" .. tostring(why)
            .. " total=" .. tostring(TR.buys[pid] or 0))
        return rid, why
    end
    return true
end

local function row(c, phase, r)
    local pl = r.plan or {}
    return "TERMS " .. c.tag .. " " .. phase .. " balance=" .. tostring(r.balance) .. " orders=" .. tostring(r.orders)
        .. " rentals=" .. tostring(r.rentals) .. " valid=" .. tostring(r.valid) .. " plan rev=" .. tostring(pl.revision)
        .. " " .. tostring(pl.rentalPrice) .. " " .. tostring(pl.rentalCurrency) .. " " .. tostring(pl.rentalDays) .. "d/"
        .. tostring(pl.graceHours) .. "h terms=" .. tostring(r.termsDays) .. "d/" .. tostring(r.termsGrace) .. "h amount="
        .. tostring(r.termsAmount) .. " rev=" .. tostring(r.termsRev) .. " purchasesSent=" .. tostring(TR.buys[r.pid or ""] or 0)
end

local function caseSteps(c, out)
    local changed = c.from ~= c.to
    local function S(ctx) ctx[c.tag] = ctx[c.tag] or {}; return ctx[c.tag] end

    -- 起點：伺服器實讀（沒持有、方案是舊值）
    out[#out + 1] = { name = c.tag .. "-baseline", timeout = 20000, every = 300, run = function(ctx, p)
        local s = S(ctx)
        local v = view(c.slot)
        if not (v.ready and P.canPay(v)) then return nil end
        local r = ask(ctx, "@" .. c.tag .. "-b", "econInfo", { pid = v.pid })
        if not r then return nil end
        s.pid, s.base = v.pid, r
        r.pid = v.pid
        E2E.log(row(c, "baseline", r))
        local pl = r.plan or {}
        E2E.expect(r.rentals == 0 and (r.permanent or 0) == 0 and pl[c.field] == c.from
            and (not c.price or (pl.rentalPrice == c.price and pl.rentalCurrency == "survivor")),
            c.tag .. " setup: " .. c.slot .. " not owned, plan " .. c.field .. "=" .. c.from
            .. (c.price and (" at " .. c.price .. " survivor") or ""))
        return true
    end }

    -- 開租用確認頁（舊條款），記下玩家看到的條款再拍
    out[#out + 1] = { name = c.tag .. "-sheet", timeout = 15000, every = 300, run = function(ctx, p, ms)
        local s = S(ctx)
        if not s.sheetAt then
            local v = view(c.slot)
            if not P.canPay(v) then return nil end
            if not sheetOn(s.pid) then P.press("rent", p, slot(c.slot)) end
            if not sheetOn(s.pid) then return nil end
            v = view(c.slot)
            s.consent = { days = v.days, grace = v.plan.graceHours, rev = v.plan.revision, amount = (P.sheetMoney(v, P.sheet)) }
            s.consent.value = c.field == "rentalDays" and s.consent.days or s.consent.grace
            E2E.log("TERMS " .. c.tag .. " sheet open: " .. tostring(s.consent.amount) .. " " .. tostring(v.cur) .. " "
                .. tostring(s.consent.days) .. "d/" .. tostring(s.consent.grace) .. "h rev=" .. tostring(s.consent.rev))
            panelAt(c.slot)
            s.sheetAt = ms
            return nil
        end
        if ms - s.sheetAt < 1500 then return nil end
        return shot(ctx, SHOT .. c.tag .. "-1-sheet.png")
    end }

    -- 按付款：同一刻插入方案改動；等報價回來、付款流程停下（沒在處理、沒有結果未知的訂單）
    out[#out + 1] = { name = c.tag .. "-pay", timeout = 30000, every = 200, run = function(ctx, p, ms)
        local s = S(ctx)
        if not s.payAt then
            if not hook() then return nil end
            if c.early then
                local tc = ask(ctx, "@early", "termsChange", { pid = s.pid, key = c.key, value = c.to })
                if not tc then return nil end
                if not s.refresh then
                    s.refresh = true
                    P.api().requestState(W.MOD_ID, s.pid)
                    return nil
                end
                local v = view(c.slot)
                if not v.ready or v.plan.revision ~= tc.revAfter then return nil end
                s.changedAt = s.changedAt or ms
                if ms - s.changedAt < 1000 then return nil end
                E2E.log("TERMS before click cachedRev=" .. tostring(v.plan.revision) .. " consent=" .. tostring(s.consent.rev))
            else
                TR.arm[s.pid] = { key = c.key, value = c.to }
            end
            s.q0, s.b0 = nq(s.pid), TR.buys[s.pid] or 0
            s.payAt = ms
            P.press("pay", p, slot(c.slot))
            return nil
        end
        -- 報價沒回（12 秒）也往下量，由 measure 的 setup 檢查（quoteRev）判定
        if (not c.early and nq(s.pid) <= s.q0 and ms - s.payAt < 12000) or P.busy[s.pid] or P.orders[s.pid]
            or not E2E.replies.termsChange then return nil end
        s.idleAt = s.idleAt or ms
        if ms - s.idleAt < 1000 then return nil end
        return true
    end }

    -- 量測：伺服器實讀＋客戶端狀態，先 log、拍圖，才斷言
    out[#out + 1] = { name = c.tag .. "-measure", timeout = 20000, every = 300, run = function(ctx, p, ms)
        local s = S(ctx)
        local r = ask(ctx, "@" .. c.tag .. "-m", "econInfo", { pid = s.pid })
        if not r then return nil end
        if not s.mid then
            s.mid, s.tc, s.q = r, E2E.replies.termsChange or {}, lastQuote(s.pid)
            r.pid = s.pid
            local m = P.msg[s.pid]
            E2E.log(row(c, "after-pay", r))
            E2E.log("TERMS " .. c.tag .. " change rev " .. tostring(s.tc.revBefore) .. "->" .. tostring(s.tc.revAfter) .. " "
                .. c.field .. " " .. tostring(s.tc.before) .. "->" .. tostring(s.tc.after) .. " consentRev=" .. tostring(s.consent.rev)
                .. " quoteRev=" .. tostring(s.q.rev) .. " quote=" .. tostring(s.q.amount) .. " " .. tostring(s.q.cur)
                .. " purchasesSent=" .. ((TR.buys[s.pid] or 0) - s.b0) .. " sheetOpen=" .. tostring(sheetOn(s.pid))
                .. " notice=" .. tostring(sheetOn(s.pid) and P.sheet.notice) .. " msg=" .. tostring(m and m[1]))
            panelAt(c.slot)
            s.midAt = ms
            return nil
        end
        if ms - s.midAt < 1500 then return nil end
        if not shot(ctx, SHOT .. c.tag .. "-2-after-pay.png") then return nil end
        local base, tc, q, sent = s.base, s.tc, s.q, (TR.buys[s.pid] or 0) - s.b0
        local price = base.plan and base.plan.rentalPrice or 0
        if not changed then
            E2E.expect(tc.ok and tc.revAfter == tc.revBefore and q.rev == tc.revBefore,
                c.tag .. " setup: re-pushing the same plan keeps the revision, the quote uses it")
            E2E.expect(sent == 1 and r.orders == base.orders + 1 and r.balance == base.balance - price and r.rentals == 1,
                c.tag .. ": unchanged terms, one press: one purchase, charged once (" .. price .. ")")
            E2E.expect(W.slotValid(p, slot(c.slot)), c.tag .. ": client: slot active")
            return true
        end
        E2E.expect(tc.ok and tc.after == c.to and tc.revBefore ~= nil and tc.revAfter ~= nil and tc.revAfter > tc.revBefore,
            c.tag .. " setup: server synced " .. c.field .. " " .. c.from .. "->" .. c.to .. " through the Watch sandbox plan push")
        E2E.expect(s.consent.value == c.from and s.consent.rev == tc.revBefore and s.consent.amount == r.plan.rentalPrice,
            c.tag .. " setup: sheet opened on old terms with unchanged amount")
        if c.early then
            E2E.expect(s.changedAt and nq(s.pid) == s.q0, "before: stale sheet rejected before requesting a quote")
        else
            E2E.expect(q.rev == tc.revAfter and s.consent.amount == q.amount and q.cur == "survivor",
                c.tag .. " setup: new terms in same-price quote after pay")
        end
        E2E.expect(sent == 0, c.tag .. ": stale confirmation sent no purchase")
        E2E.expect(r.balance == base.balance and r.orders == base.orders and r.rentals == 0,
            c.tag .. ": server: no charge, no order, no rental under the old confirmation")
        local ui = P.ui(p, W.wornWatch(p), slot(c.slot))
        E2E.expect(ui.sheet and ui.sheet.notice ~= nil, c.tag .. ": the sheet asks for renewed confirmation")
        return true
    end }
    if not changed then return end

    -- 重新確認：確認頁要開著（沒開就重開），等客戶端看到新條款（最多 15 秒）、拍圖，按一次付款
    out[#out + 1] = { name = c.tag .. "-reconfirm", timeout = 60000, every = 300, run = function(ctx, p, ms)
        local s = S(ctx)
        if s.mid.rentals > 0 or (TR.buys[s.pid] or 0) > s.b0 then
            E2E.log("TERMS " .. c.tag .. " reconfirm skipped: already charged under the old confirmation")
            return true
        end
        if not s.rc then
            local v = view(c.slot)
            if not v.ready then return nil end
            if not sheetOn(s.pid) and P.canPay(v) then P.press("rent", p, slot(c.slot)) end
            if not sheetOn(s.pid) then return nil end
            local val = c.field == "rentalDays" and v.days or v.plan.graceHours
            if val ~= c.to and ms < 15000 then return nil end
            s.rc = { at = ms, value = val, rev = v.plan.revision, q0 = nq(s.pid), b0 = TR.buys[s.pid] or 0 }
            E2E.log("TERMS " .. c.tag .. " reconfirm sheet: client sees " .. c.field .. "=" .. tostring(val) .. " rev="
                .. tostring(v.plan.revision) .. " after " .. ms .. " ms notice=" .. tostring(P.sheet.notice))
            panelAt(c.slot)
            return nil
        end
        if not s.rc.pressed then
            if ms - s.rc.at < 1500 or not shot(ctx, SHOT .. c.tag .. "-3-reconfirm-sheet.png") then return nil end
            s.rc.pressed = ms
            P.press("pay", p, slot(c.slot))
            return nil
        end
        -- 不要求一定重新報價（修法可能直接付已顯示的新報價）；流程停下後等槽位生效，最多 6 秒，由 final 判定
        if ms - s.rc.pressed < 1000 or P.busy[s.pid] or P.orders[s.pid] then return nil end
        if not W.slotValid(p, slot(c.slot)) and ms - s.rc.pressed < 6000 then return nil end
        E2E.log("TERMS " .. c.tag .. " reconfirm done: quotes " .. s.rc.q0 .. "->" .. nq(s.pid) .. " purchasesSent "
            .. s.rc.b0 .. "->" .. tostring(TR.buys[s.pid] or 0))
        return true
    end }

    out[#out + 1] = { name = c.tag .. "-final", timeout = 20000, every = 300, run = function(ctx, p, ms)
        local s = S(ctx)
        local r = ask(ctx, "@" .. c.tag .. "-f", "econInfo", { pid = s.pid })
        if not r then return nil end
        if not s.fin then
            s.fin, r.pid = r, s.pid
            E2E.log(row(c, "final", r))
            panelAt(c.slot)
            s.finAt = ms
            return nil
        end
        if ms - s.finAt < 1500 or not shot(ctx, SHOT .. c.tag .. "-4-final.png") then return nil end
        local base, price = s.base, s.base.plan and s.base.plan.rentalPrice or 0
        local days = c.field == "rentalDays" and c.to or base.plan.rentalDays
        local grace = c.field == "graceHours" and c.to or base.plan.graceHours
        E2E.expect((TR.buys[s.pid] or 0) - s.b0 == 1 and r.orders == base.orders + 1 and r.balance == base.balance - price
            and r.rentals == 1, c.tag .. ": in total one purchase, charged exactly once (" .. price .. ")")
        E2E.expect(r.termsDays == days and r.termsGrace == grace,
            c.tag .. ": the rental runs under the new terms (" .. days .. " d / " .. grace .. " h)")
        E2E.expect(W.slotValid(p, slot(c.slot)), c.tag .. ": client: slot active")
        if s.rc then
            E2E.expect(s.rc.value == c.to, c.tag .. ": the re-confirm sheet showed the new " .. c.field .. " (" .. c.to .. ")")
        end
        return true
    end }
end

local steps = {
    { name = "setup", timeout = 60000, every = 500, run = function(ctx, p)
        local r = ask(ctx, "@give", "econSetup", { balance = 10000, types = { "MinidoracatWatch.MapWatch_ValuTech_Left" } })
        if not r then return nil end
        local w = p:getInventory():getItemWithIDRecursiv(r.ids[1])
        if not w then return nil end
        if not ctx["@wear"] then ctx["@wear"] = true; ISTimedActionQueue.add(ISWearClothing:new(p, w)) end
        if W.wornWatch(p) ~= w or W.econStatus ~= "READY" or not hook() then return nil end
        E2E.expect(r.status == "READY" and r.balance == 10000, "server: Economy READY, synthetic wallet 10000 survivor")
        local modes = {}
        for i, c in ipairs(CASES) do modes[i] = c.slot .. "=" .. tostring(W.slotMode(slot(c.slot))) end
        E2E.log("slot modes " .. table.concat(modes, " "))
        local econ = true
        for _, c in ipairs(CASES) do econ = econ and W.slotMode(slot(c.slot)) == "econ" end
        E2E.expect(econ, "client: ext, wt1, wt2, adv are economy slots")
        return true
    end },
}
for _, c in ipairs(CASES) do caseSteps(c, steps) end
E2E.steps(steps)
