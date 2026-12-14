-- MinidoracatMiniMapWatchFor42 E2E（client）：第二批管理員套用（MP、--clients 2 --admin；伺服器端同目錄 E2EScenarioServer.lua）。
-- 修前修後跑同一份。每一段都先量測、印 log、拍圖才斷言；等待一律有上限，逾時記 CHECK FAIL 繼續往下收證（修前不會停在第一個失敗）。
--   權限：A 把 B 降成 gm、再降成一般玩家 user；兩次 B 偽造 adminGet／adminSet 都要 denied、開窗不成，伺服器版本與稽核不變。
--   案 1（套用後立即關窗）：A 改 FullHours／ZombieDropCap（只動沙盒）→ 檢查並套用 → 送出的同一幀關主視窗、再按開啟。
--     驗：回覆 ok、版本 +1；重開會自己出現（可等回覆後才開）；伺服器 SandboxVars＝新值、重開讀到新值；B 同步到新值；
--     稽核這次原因剛好 1 筆，之後幾秒不重複套用。
--   失敗回覆：伺服器另一來源讓版本 +1（mmwbBump，等同手改設定檔）→ A 視窗以舊版本套用＝真 conflict：
--     回覆碼 conflict、頁尾是衝突不是已套用、視窗重讀到新版本、伺服器與兩端沙盒都沒變、稽核 0 筆。
--   案 3（掉落規則只換順序）：用編輯列把第 1、2 條規則內容對調 → 要看得出修改、開得出檢查窗（截圖）→ 照順序送出 →
--     伺服器設定檔與 B 收到的清單是新順序，關窗重開讀回新順序且沒有多出的修改（相同內容不誤報）。
--     修前檢查窗開不出來時，以同一份草稿直接 AU.send 收伺服器端證據（log 標 fallback）。
local W, C = MinidoracatWatchCore, MinidoracatWatchClient
local A = E2E.role ~= "B"
local R1, RC, R3 = "E2E batch close-after-send", "E2E batch real conflict", "E2E batch swap rules 1-2"
local REASONS = { R1, RC, R3, "forged", "E2E batch stay closed", "E2E batch stay open" }
local I1, IC, I3, IF = 1, 2, 3, 4
local WAIT = 12000 -- 等回覆、重開、同步的上限（ms）

local function AU() return MinidoracatWatchAdminUI end
local function S() return AU().state end
local function M() return MinidoracatWatchAdminModel end
local function T(key, ...) return MinidoracatWatchAdminModel.T(key, ...) end
local function shot(name)
    takeScreenshot("mmw-batch-admin-mp-" .. (A and "a-" or "b-") .. name .. ".png")
    E2E.log("shot " .. name)
end
local function sbv(key) return (SandboxVars.MinidoracatWatch or {})[key] end
local function sig(list, chance)
    local out = {}
    for i, r in ipairs(list or {}) do
        out[i] = tostring(r.group) .. "/" .. tostring(r.item) .. (chance and ("/" .. tostring(r.chance)) or "")
    end
    return table.concat(out, ";")
end
local function winOpen()
    local s = S()
    return s ~= nil and s.win ~= nil and (s.win:isVisible() or s.review ~= nil)
end
local function openWin() AU().SECTION.actions[1].run(0) end -- 齒輪分類的「開啟地圖錶設定」：MP 先向伺服器要 adminState
local function roleName(p)
    local ok, n = pcall(function() return p:getRole():getName() end)
    return ok and tostring(n) or "?"
end
local function tell(cmd, args) E2E.server("mmwbTell", { cmd = cmd, args = args or {} }) end

-- 伺服器對管理員指令的回覆。產品的監聽在 MOD 載入時先登記、先跑，這裡記到的頁尾訊息是 onResult 處理後的
local results, states = {}, 0
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= W.MODULE or type(args) ~= "table" then return end
    if command == W.CMD_ADMIN_RESULT then
        local s = AU() and AU().state
        results[#results + 1] = { ok = args.ok, code = args.code, rev = args.rev, open = s ~= nil, msg = s and s.msg or nil,
            at = getTimestampMs() }
        E2E.log("adminResult ok=" .. tostring(args.ok) .. " code=" .. tostring(args.code) .. " rev=" .. tostring(args.rev)
            .. " windowState=" .. tostring(s ~= nil) .. " msg=" .. tostring(s and s.msg))
    elseif command == W.CMD_ADMIN_STATE then
        states = states + 1
        E2E.log("adminState rev=" .. tostring(args.rev) .. " drops=" .. tostring(type(args.zombieDrops) == "table" and #args.zombieDrops))
    end
end)

-- ===== B：降成 gm、再降成 user，兩次都偽造指令；之後回報自己看到的沙盒與清單 =====
if not A then
    local function forge(ctx, key, p, ms)
        local st = ctx[key]
        if not st then
            st = { at = ms, r0 = #results, s0 = states }
            ctx[key] = st
            sendClientCommand(p, W.MODULE, W.CMD_ADMIN_GET, {})
            return nil
        end
        if not st.set and ms > st.at + 1000 then -- 伺服器每位玩家 250 ms 節流
            st.set = ms
            sendClientCommand(p, W.MODULE, W.CMD_ADMIN_SET, { expected = 1, reason = "forged", changes = { "x" },
                lists = { zombieDrops = {} }, sandbox = 1 })
            return nil
        end
        if not st.set or ms < st.set + 2500 then return nil end
        local denied, other = 0, 0
        for i = st.r0 + 1, #results do
            if results[i].code == "denied" then denied = denied + 1 else other = other + 1 end
        end
        return { denied = denied, other = other, states = states - st.s0 }
    end
    local function waitRole(ctx, key, p, ms, from)
        if not ctx[key] then ctx[key] = ms end
        if (W.isSettingsAdmin(p) or (from ~= nil and roleName(p) == from)) and ms - ctx[key] < 15000 then return nil end
        return true
    end
    E2E.steps({
        { name = "b-wait-gm", timeout = 300000, every = 500, run = function(ctx, p, ms)
            if not E2E.replies.bCheck then
                if not ctx.pingAt or ms - ctx.pingAt > 3000 then
                    ctx.pingAt = ms
                    tell("bReady")
                end
                return nil
            end
            return waitRole(ctx, "gmAt", p, ms, nil) -- 等 PlayerExtraInfo 把本機角色換掉（GameServer.changeRole）
        end },
        { name = "b-gm", timeout = 30000, every = 500, run = function(ctx, p, ms)
            if not ctx.gmShot then
                ctx.gmShot = true
                shot("1-gm")
            end
            local f = forge(ctx, "fGm", p, ms)
            if not f then return nil end
            local hidden = AU().SECTION.visible(0) == false
            ctx.gmRole = roleName(p)
            E2E.log(string.format("B gm role=%s hidden=%s denied=%d other=%d states=%d", ctx.gmRole, tostring(hidden),
                f.denied, f.other, f.states))
            E2E.expect(hidden, "gm: the admin category is hidden")
            E2E.expect(f.denied == 2 and f.other == 0 and f.states == 0, "gm: forged adminGet and adminSet both denied, no settings sent")
            tell("bChecked", { denied = f.denied, other = f.other, states = f.states, hidden = hidden, role = ctx.gmRole })
            return true
        end },
        { name = "b-wait-user", timeout = 300000, every = 500, run = function(ctx, p, ms)
            if not E2E.replies.bUser then return nil end
            return waitRole(ctx, "userAt", p, ms, ctx.gmRole)
        end },
        { name = "b-user", timeout = 30000, every = 500, run = function(ctx, p, ms)
            if not ctx.userOpen then
                ctx.userOpen = true
                openWin() -- 一般玩家按開啟：本機就擋（提示），不送指令、不開視窗
            end
            local f = forge(ctx, "fUser", p, ms)
            if not f then return nil end
            shot("2-user")
            local noWin = AU().state == nil
            local role = roleName(p)
            E2E.log(string.format("B user role=%s noWindow=%s denied=%d other=%d states=%d", role, tostring(noWin),
                f.denied, f.other, f.states))
            E2E.expect(f.denied == 2 and f.other == 0 and f.states == 0 and noWin,
                "user: forged adminGet and adminSet both denied, open does not build a window")
            tell("bChecked2", { denied = f.denied, other = f.other, states = f.states, noWin = noWin, role = role })
            return true
        end },
        { name = "b-sync", timeout = 900000, every = 300, run = function(ctx)
            if E2E.replies.bDone then return true end
            local q = E2E.replies.bSync
            if q and q.tag ~= ctx.lastSync then
                ctx.lastSync = q.tag
                local lists = W.clientLists.drops and sig(W.clientLists.drops, false) or "nil"
                E2E.log(string.format("B sync tag=%s full=%s cap=%s results=%d states=%d lists=%s", tostring(q.tag),
                    tostring(sbv("FullHours")), tostring(sbv("ZombieDropCap")), #results, states, lists))
                tell("bSyncR", { tag = q.tag, fullHours = sbv("FullHours"), cap = sbv("ZombieDropCap"), lists = lists,
                    results = #results, states = states })
            end
            return nil
        end },
    })
    return
end

-- ===== A =====
local seq = 0
-- 帶 tag 的伺服器量測（回覆以 tag 對上，避免讀到上一筆）
local function probe(ctx, key, args)
    key = "probe:" .. key -- ctx.p3 等欄位只留給已回來的讀值，不能先塞入請求。
    local st = ctx[key]
    if not st then
        seq = seq + 1
        st = { tag = seq }
        ctx[key] = st
        local a = args or {}
        a.tag, a.reasons = seq, REASONS
        E2E.server("mmwbProbe", a)
    end
    local r = E2E.replies.mmwbProbe
    if r and r.tag == st.tag then return r end
    return nil
end
-- 重問到 accept 成立或超過 limit（回最後一筆）；伺服器完全沒回＝false
local function probeUntil(ctx, key, ms, accept, limit)
    local t0 = ctx[key .. "@t0"] or ms
    ctx[key .. "@t0"] = t0
    local n = ctx[key .. "@n"] or 1
    local r = probe(ctx, key .. "#" .. n)
    if not r then
        if ms - t0 > limit + 5000 then return false end
        return nil
    end
    if accept(r) or ms - t0 > limit then return r end
    ctx[key .. "@n"] = n + 1
    return nil
end
local function plog(label, r)
    if not r then
        E2E.log("PROBE " .. label .. " no reply")
        return
    end
    E2E.log(string.format("PROBE %s rev=%s full=%s/%s cap=%s/%s audit=%s file=%s total=%s roleB=%s adminB=%s drops=%s lists=%s",
        label, tostring(r.rev), tostring(r.fullHours), tostring(r.nFull), tostring(r.cap), tostring(r.nCap),
        table.concat(r.auditN or {}, ","), table.concat(r.fileN or {}, ","), tostring(r.auditTotal), tostring(r.roleB),
        tostring(r.adminB), tostring(r.drops), tostring(r.lists)))
end
local function audit(r, i) return r and r.auditN and r.auditN[i] end
-- 稽核檔次數（42.22 讀得到才有；42.23 是 -1＝不適用）
local function fileOk(r, i, want)
    local n = r and r.fileN and r.fileN[i]
    return n == nil or n < 0 or n == want
end
local function syncB(ctx, key, ms)
    local st = ctx[key]
    if not st then
        seq = seq + 1
        st = { tag = seq, at = ms }
        ctx[key] = st
        tell("bSync", { tag = seq })
    end
    local r = E2E.replies.bSyncR
    if r and r.tag == st.tag then return r end
    if ms - st.at > WAIT then return false end
    return nil
end
local function newResult(from)
    return #results > from and results[from + 1] or nil
end
local function demote(ctx, key, p, ms, role, accept)
    if not ctx[key .. "At"] then
        ctx[key .. "At"] = ms
        SendCommandToServer('/setaccesslevel "' .. tostring(ctx.nameB) .. '" "' .. role .. '"')
        return nil
    end
    if ms < ctx[key .. "At"] + 2000 then return nil end
    return probeUntil(ctx, key, ms, accept, 15000)
end
local function waitB(ctx, key, cmd, ms)
    ctx[key] = ctx[key] or ms
    local b = E2E.replies[cmd]
    if b then return b end
    if ms - ctx[key] > 40000 then return false end
    return nil
end

-- 在重開之前就量伺服器與本機，不能讓「重開才補送」蒙混過關。
local function applyHours(index, hours, close)
    local name = close and "stay-closed" or "stay-open"
    return { name = name, timeout = 40000, every = 200, run = function(ctx, p, ms)
        local t = ctx[name]
        if not t then
            if ms < 700 then return nil end
            if not winOpen() then openWin(); return nil end
            local s = S()
            t = { at = ms, rev = s.rev, start = #results }
            ctx[name] = t
            s.draft.sb.FullHours = hours
            AU().check(s)
            t.sample = function()
                if not t.native and M().current("FullHours") == hours then t.native = getTimestampMs() end
                if not t.success and s.msg == T("Applied", tostring(t.rev + 1)) then t.success = getTimestampMs() end
            end
            Events.OnTick.Add(t.sample)
            AU().confirm(s, REASONS[index])
            if close then s.win:close() end
            return nil
        end
        local res = newResult(t.start)
        if ms - t.at < 2000 or (not res or not t.native or not (close or t.success)) and ms - t.at < WAIT then return nil end
        local r = probe(ctx, name)
        if not r then return nil end
        Events.OnTick.Remove(t.sample)
        plog(name, r)
        E2E.log(name .. " nativeMs=" .. tostring(t.native) .. " successMs=" .. tostring(t.success))
        E2E.expect(res and res.ok and r.rev == t.rev + 1 and audit(r, index) == 1 and fileOk(r, index, 1), name .. ": accepted once")
        E2E.expect(r.fullHours == hours and r.nFull == hours and sbv("FullHours") == hours and t.native ~= nil,
            name .. ": native and SandboxVars on both ends before re-opening")
        if close then
            E2E.expect(not winOpen(), name .. ": window remains closed")
        else
            E2E.expect(t.success and t.native and t.success >= t.native, name .. ": success not before readback")
            S().win:close()
        end
        return true
    end }
end

E2E.steps({
    { name = "setup", setup = true, timeout = 300000, every = 500, run = function(ctx)
        if not E2E.replies.bReady then return nil end
        local r = probe(ctx, "p0")
        if not r then return nil end
        plog("start", r)
        E2E.expect(C and C.gateActive == true, "main MOD featureApiVersion >= 1: gate registered")
        E2E.expect(AU().registered == true and AU().uiReady == true, "settings category registered, UI framework ready")
        E2E.expect(AU().SECTION.visible(0) == true, "admin: the admin category is visible")
        E2E.expect(r.hooked == true and r.nameB ~= "", "server probe: audit counter hooked, second player online")
        ctx.rev0, ctx.total0, ctx.nameB = r.rev, r.auditTotal, r.nameB
        return true
    end },
    { name = "demote-gm", timeout = 60000, every = 500, run = function(ctx, p, ms)
        local r = demote(ctx, "gm", p, ms, "gm", function(x) return x.roleB == "gm" end)
        if r == nil then return nil end
        plog("demote-gm", r or nil)
        E2E.expect(r and r.roleB == "gm" and r.adminB == false, "server: B is gm without the SandboxOptions permission ("
            .. tostring(r and r.roleB) .. ")")
        tell("bCheck")
        return true
    end },
    { name = "b-gm", timeout = 90000, every = 500, run = function(ctx, p, ms)
        local b = waitB(ctx, "bGmAt", "bChecked", ms)
        if b == nil then return nil end
        local r = probe(ctx, "pGm")
        if not r then return nil end
        plog("after-gm-forge", r)
        E2E.log("B gm report " .. (b and string.format("denied=%s other=%s states=%s hidden=%s role=%s", tostring(b.denied),
            tostring(b.other), tostring(b.states), tostring(b.hidden), tostring(b.role)) or "missing"))
        E2E.expect(b and b.denied == 2 and b.states == 0 and b.hidden == true, "B (gm) reported both forged commands denied")
        E2E.expect(r.rev == ctx.rev0 and r.auditTotal == ctx.total0 and audit(r, IF) == 0,
            "gm's forged commands changed nothing: revision " .. tostring(r.rev) .. ", no audit")
        return true
    end },
    { name = "demote-user", timeout = 60000, every = 500, run = function(ctx, p, ms)
        local r = demote(ctx, "user", p, ms, "user", function(x) return x.roleB ~= "gm" and x.roleB ~= "admin" end)
        if r == nil then return nil end
        plog("demote-user", r or nil)
        E2E.expect(r and r.roleB ~= "gm" and r.roleB ~= "admin" and r.adminB == false,
            "server: B is a regular player without the SandboxOptions permission (" .. tostring(r and r.roleB) .. ")")
        tell("bUser")
        return true
    end },
    { name = "b-user", timeout = 90000, every = 500, run = function(ctx, p, ms)
        local b = waitB(ctx, "bUserAt", "bChecked2", ms)
        if b == nil then return nil end
        local r = probe(ctx, "pUser")
        if not r then return nil end
        plog("after-user-forge", r)
        E2E.log("B user report " .. (b and string.format("denied=%s other=%s states=%s noWin=%s role=%s", tostring(b.denied),
            tostring(b.other), tostring(b.states), tostring(b.noWin), tostring(b.role)) or "missing"))
        E2E.expect(b and b.denied == 2 and b.states == 0 and b.noWin == true, "B (user) reported both forged commands denied, no window")
        E2E.expect(r.rev == ctx.rev0 and r.auditTotal == ctx.total0 and audit(r, IF) == 0,
            "regular player's forged commands changed nothing: revision " .. tostring(r.rev) .. ", no audit")
        ctx.bOwn = (b and b.denied or 0) + ((E2E.replies.bChecked or {}).denied or 0)
        return true
    end },
    { name = "open", setup = true, timeout = 30000, every = 300, run = function(ctx, p, ms)
        if not ctx.openAt then
            ctx.openAt, ctx.states0 = ms, states
            openWin()
            return nil
        end
        if not winOpen() or ms < ctx.openAt + 1500 then return nil end
        local s = S()
        shot("1-overview")
        ctx.full0, ctx.cap0 = s.base.sb.FullHours, s.base.sb.ZombieDropCap
        ctx.T1 = ctx.full0 == 48 and 60 or 48
        ctx.T2 = ctx.cap0 == 3 and 2 or 3
        E2E.log(string.format("open rev=%s full=%s cap=%s drops=%d -> target full=%d cap=%d", tostring(s.rev),
            tostring(ctx.full0), tostring(ctx.cap0), #s.base.drops, ctx.T1, ctx.T2))
        E2E.expect(states == ctx.states0 + 1 and s.rev == ctx.rev0 and #s.base.drops >= 2, "admin: window built from the server state")
        return true
    end },

    -- ===== 案 1：套用後立即關窗、立即重開 =====
    { name = "c1-edit", timeout = 30000, every = 300, run = function(ctx, p, ms)
        local s = S()
        ctx.e1 = (ctx.e1 or 0) + 1
        if ctx.e1 == 1 then
            AU().showTab(s, "battery") -- 文字欄的 onChange 只在看得到的分頁比對
            s.ctrl.FullHours._entry:setText(tostring(ctx.T1))
            return nil
        elseif ctx.e1 == 2 then
            AU().showTab(s, "zombies")
            s.ctrl.ZombieDropCap._entry:setText(tostring(ctx.T2))
            return nil
        end
        local d = s.draft.sb
        if not (d.FullHours == ctx.T1 and d.ZombieDropCap == ctx.T2) and ctx.e1 < 20 then return nil end
        shot("2-edited")
        E2E.log("c1 draft full=" .. tostring(d.FullHours) .. " cap=" .. tostring(d.ZombieDropCap) .. " dirty=" .. tostring(s.dirty))
        E2E.expect(d.FullHours == ctx.T1 and d.ZombieDropCap == ctx.T2, "c1: controls wrote the draft (sandbox only)")
        return true
    end },
    { name = "c1-review", timeout = 20000, every = 300, run = function(ctx, p, ms)
        local s = S()
        if not ctx.c1CheckAt then
            ctx.c1CheckAt = ms
            AU().check(s)
            return nil
        end
        if ms < ctx.c1CheckAt + 1200 then return nil end
        shot("3-confirm")
        E2E.log("c1 review=" .. tostring(s.review ~= nil) .. " shown=" .. tostring(s.review and s.review.shown))
        E2E.expect(s.review ~= nil, "c1: check-and-apply opens the check window")
        return true
    end },
    -- 同一幀：填原因、套用、關主視窗、再按開啟
    { name = "c1-send-close-reopen", timeout = 5000, every = 300, run = function(ctx, p, ms)
        local s = S()
        if not (s and s.review) then
            ctx.skip1 = true
            E2E.log("c1 skipped: no check window")
            return true
        end
        ctx.c1Res0 = #results
        s.review.reason:setText(R1)
        AU().confirm(s, R1)
        local busy = s.busy == true
        s.win:close()
        local closed = AU().state == nil
        openWin()
        ctx.c1At = getTimestampMs()
        E2E.log(string.format("c1 sent busy=%s closedState=%s reopenPending=%s", tostring(busy),
            tostring(closed), tostring(AU().pending[p:getUsername()])))
        return true
    end },
    { name = "c1-settle", timeout = 40000, every = 200, run = function(ctx, p, ms)
        if ctx.skip1 then return true end
        local now = getTimestampMs()
        local res = newResult(ctx.c1Res0)
        if res and not ctx.c1ResMs then ctx.c1ResMs = now - ctx.c1At end
        if winOpen() and not ctx.c1WinMs then ctx.c1WinMs = now - ctx.c1At end
        local synced = sbv("FullHours") == ctx.T1 and sbv("ZombieDropCap") == ctx.T2
        if synced and not ctx.c1SbMs then ctx.c1SbMs = now - ctx.c1At end
        if not (res and ctx.c1WinMs and synced) and now - ctx.c1At < WAIT then return nil end
        shot("4a-after-send")
        E2E.log(string.format("c1 settle result=%s ok=%s code=%s rev=%s resultMs=%s reopenMs=%s localSandboxMs=%s local full=%s cap=%s",
            tostring(res ~= nil), tostring(res and res.ok), tostring(res and res.code), tostring(res and res.rev),
            tostring(ctx.c1ResMs), tostring(ctx.c1WinMs), tostring(ctx.c1SbMs), tostring(sbv("FullHours")), tostring(sbv("ZombieDropCap"))))
        E2E.meta("c1", { resultMs = ctx.c1ResMs, reopenMs = ctx.c1WinMs, localSandboxMs = ctx.c1SbMs })
        E2E.expect(res and res.ok == true and res.rev == ctx.rev0 + 1, "c1: server accepted (ok, revision +1)")
        E2E.expect(ctx.c1WinMs ~= nil, "c1: reopening right after closing brings the window back (may wait for the reply)")
        E2E.expect(synced, "c1: A's SandboxVars received the applied values after the window was closed")
        return true
    end },
    -- 自己沒重開時再按一次開啟（只為了繼續收證，不算通過）
    { name = "c1-reopen-fallback", timeout = 30000, every = 300, run = function(ctx, p, ms)
        if ctx.skip1 or winOpen() then return true end
        if not ctx.fbAt then
            ctx.fbAt = ms
            E2E.log("c1 fallback: open again")
            openWin()
            return nil
        end
        if winOpen() then
            E2E.log("c1 fallback reopen opened after " .. tostring(ms - ctx.fbAt) .. " ms")
            return true
        end
        if ms - ctx.fbAt < WAIT then return nil end
        ctx.noWin = true
        E2E.expect(false, "c1: a second open press builds the window")
        return true
    end },
    { name = "c1-reread", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if ctx.skip1 then return true end
        local s = S()
        if not ctx.noWin and not s then
            ctx.noWin = true
            E2E.expect(false, "c1: reopened window is still there for the reread")
        end
        if not ctx.noWin then
            if s.busy and ms < WAIT then return nil end
            if not ctx.rrAt then ctx.rrAt = ms end
            if ms < ctx.rrAt + 1200 then return nil end
            if not ctx.rrShot then
                ctx.rrShot = true
                AU().showTab(s, "battery")
                shot("4-reopened")
                ctx.rrFull, ctx.rrCap, ctx.rrRev = s.base.sb.FullHours, s.base.sb.ZombieDropCap, s.rev
                ctx.rrText = s.ctrl.FullHours:getText()
                E2E.log(string.format("c1 reopened base full=%s cap=%s field=%s rev=%s busy=%s", tostring(ctx.rrFull),
                    tostring(ctx.rrCap), tostring(ctx.rrText), tostring(ctx.rrRev), tostring(s.busy)))
            end
        end
        local r = probe(ctx, "p1")
        if not r then return nil end
        plog("c1", r)
        ctx.p1 = r
        E2E.expect(r.fullHours == ctx.T1 and r.cap == ctx.T2 and r.nFull == ctx.T1 and r.nCap == ctx.T2,
            "c1: server sandbox has the applied FullHours/ZombieDropCap (" .. tostring(r.fullHours) .. "/" .. tostring(r.cap) .. ")")
        E2E.expect(r.rev == ctx.rev0 + 1, "c1: server revision +1 exactly once")
        E2E.expect(audit(r, I1) == 1 and fileOk(r, I1, 1) and r.auditTotal == ctx.total0 + 1,
            "c1: audit has this reason exactly once (" .. tostring(audit(r, I1)) .. ")")
        if not ctx.noWin then
            E2E.expect(ctx.rrFull == ctx.T1 and ctx.rrCap == ctx.T2 and ctx.rrText == tostring(ctx.T1),
                "c1: reopened window reads the applied values (" .. tostring(ctx.rrFull) .. "/" .. tostring(ctx.rrCap) .. ")")
            E2E.expect(ctx.rrRev == r.rev, "c1: reopened window holds the server revision")
            AU().check(s)
            E2E.log("c1 recheck review=" .. tostring(s.review ~= nil) .. " msg=" .. tostring(s.msg))
            E2E.expect(s.review == nil and s.msg == T("NoChanges"), "c1: reopened window has nothing left to apply")
            if s.review then AU().back(s) end
        end
        return true
    end },
    { name = "c1-sync-b", timeout = 30000, every = 300, run = function(ctx, p, ms)
        if ctx.skip1 then return true end
        local b = syncB(ctx, "s1", ms)
        if b == nil then return nil end
        E2E.log("c1 B " .. (b and string.format("full=%s cap=%s lists=%s results=%s states=%s", tostring(b.fullHours),
            tostring(b.cap), tostring(b.lists), tostring(b.results), tostring(b.states)) or "no reply"))
        E2E.expect(b and b.fullHours == ctx.T1 and b.cap == ctx.T2, "c1: B's SandboxVars synced to the applied values")
        E2E.expect(b and b.lists == ctx.p1.lists, "c1: B's drop list matches the server push")
        E2E.expect(b and b.results == ctx.bOwn and b.states == 0, "c1: B got no admin replies or state of A's apply")
        return true
    end },
    { name = "c1-no-repeat", timeout = 30000, every = 500, run = function(ctx, p, ms)
        if ctx.skip1 then return true end
        if ms < 3000 then return nil end
        local r = probe(ctx, "p1b")
        if not r then return nil end
        plog("c1-later", r)
        E2E.expect(audit(r, I1) == 1 and r.auditTotal == ctx.p1.auditTotal and r.rev == ctx.p1.rev,
            "c1: nothing applied again after reopening (audit still once, revision unchanged)")
        return true
    end },

    -- ===== 失敗回覆：真 conflict =====
    { name = "cf-prep", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if not winOpen() then
            if not ctx.cfOpenAt then
                ctx.cfOpenAt = ms
                openWin()
            end
            if ms - ctx.cfOpenAt < WAIT then return nil end
            ctx.skipC = true
            E2E.expect(false, "conflict: window could not be opened")
            return true
        end
        local r = probe(ctx, "pc0")
        if not r then return nil end
        if not ctx.bumpSent then
            plog("conflict-before", r)
            ctx.pc0, ctx.bumpSent = r, true
            E2E.replies.mmwbBump = nil
            E2E.server("mmwbBump", {})
        end
        local bump = E2E.replies.mmwbBump
        if not bump then return nil end
        ctx.bumpRev = bump.rev
        E2E.log(string.format("conflict bump %s -> %s, window rev %s", tostring(bump.before), tostring(bump.rev), tostring(S().rev)))
        return true
    end },
    { name = "cf-send", timeout = 30000, every = 300, run = function(ctx, p, ms)
        if ctx.skipC then return true end
        local s = S()
        ctx.ec = (ctx.ec or 0) + 1
        if ctx.ec == 1 then
            ctx.TC = (s.base.sb.FullHours == 24 or ctx.pc0.fullHours == 24) and 25 or 24
            AU().showTab(s, "battery")
            s.ctrl.FullHours._entry:setText(tostring(ctx.TC))
            return nil
        end
        if not ctx.cfCheckAt then
            if s.draft.sb.FullHours ~= ctx.TC and ctx.ec < 20 then return nil end
            ctx.cfCheckAt = ms
            AU().check(s)
            return nil
        end
        if ms < ctx.cfCheckAt + 1200 then return nil end
        E2E.log("conflict draft full=" .. tostring(s.draft.sb.FullHours) .. " review=" .. tostring(s.review ~= nil))
        if not s.review then
            ctx.skipC = true
            E2E.expect(false, "conflict: check window opened for the stale edit")
            return true
        end
        ctx.cfRes0 = #results
        s.review.reason:setText(RC)
        AU().confirm(s, RC)
        ctx.cfAt = getTimestampMs()
        return true
    end },
    { name = "cf-result", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if ctx.skipC then return true end
        local now = getTimestampMs()
        local res = newResult(ctx.cfRes0)
        local s = S()
        local reloaded = s ~= nil and s.rev == ctx.bumpRev and not s.reloading and not s.busy
        if not (res and reloaded) and now - ctx.cfAt < WAIT then return nil end
        if not ctx.cfShot then
            ctx.cfShot = now
            shot("5-conflict")
            E2E.log(string.format("conflict result=%s ok=%s code=%s msgAtResult=%s window rev=%s reloading=%s footer=%s dirty=%s",
                tostring(res ~= nil), tostring(res and res.ok), tostring(res and res.code), tostring(res and res.msg),
                tostring(s and s.rev), tostring(s and s.reloading), tostring(s and s.msg), tostring(s and s.dirty)))
            E2E.expect(res and res.code == "conflict" and res.ok ~= true, "conflict: reply code is conflict")
            E2E.expect(res and res.msg == T("Conflict"), "conflict: footer says conflict, not applied")
            E2E.expect(reloaded, "conflict: window reloaded the server revision " .. tostring(ctx.bumpRev))
        end
        if now - ctx.cfShot < 2000 then return nil end -- 等兩秒：成功路徑才會送的沙盒若被誤送，這時已回到兩端
        local r = probe(ctx, "pc1")
        if not r then return nil end
        plog("conflict-after", r)
        ctx.pc1 = r
        E2E.expect(r.fullHours == ctx.pc0.fullHours and r.fullHours ~= ctx.TC and r.rev == ctx.bumpRev,
            "conflict: server sandbox and revision unchanged")
        E2E.expect(audit(r, IC) == 0 and fileOk(r, IC, 0) and r.auditTotal == ctx.pc0.auditTotal, "conflict: nothing audited")
        E2E.expect(sbv("FullHours") ~= ctx.TC, "conflict: A's SandboxVars did not take the rejected value")
        return true
    end },
    { name = "cf-sync-b", timeout = 30000, every = 300, run = function(ctx, p, ms)
        if ctx.skipC then return true end
        local b = syncB(ctx, "s2", ms)
        if b == nil then return nil end
        E2E.log("conflict B " .. (b and ("full=" .. tostring(b.fullHours)) or "no reply"))
        E2E.expect(b and b.fullHours == ctx.pc1.fullHours, "conflict: B's SandboxVars unchanged")
        return true
    end },

    -- ===== 案 3：只交換第 1、2 條掉落規則 =====
    { name = "sw-open", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if not ctx.swCloseAt then
            ctx.swCloseAt = ms
            if S() and S().win then S().win:close() end -- 新開一個視窗：不帶前一段的 reloading／舊版本
            return nil
        end
        if not ctx.swOpenAt then
            if ms < ctx.swCloseAt + 1000 then return nil end
            ctx.swOpenAt = ms
            openWin()
            return nil
        end
        if not winOpen() then
            if ms - ctx.swOpenAt < WAIT then return nil end
            ctx.skip3 = true
            E2E.expect(false, "swap: window could not be opened")
            return true
        end
        if ms < ctx.swOpenAt + 1200 then return nil end
        local s = S()
        local d = s.base.drops
        ctx.sw0 = sig(d, true)
        if #d < 2 or d[1].group == "custom" or d[2].group == "custom" then
            ctx.skip3 = true
            E2E.expect(false, "swap: rules 1 and 2 exist and are not custom outfits (" .. ctx.sw0 .. ")")
            return true
        end
        ctx.r1 = { group = d[1].group, item = d[1].item, chance = d[1].chance }
        ctx.r2 = { group = d[2].group, item = d[2].item, chance = d[2].chance }
        local want = {}
        for i, r in ipairs(d) do want[i] = r end
        want[1], want[2] = ctx.r2, ctx.r1
        ctx.swWant = sig(want, true)
        E2E.log("swap base " .. ctx.sw0 .. " want " .. ctx.swWant .. " rev " .. tostring(s.rev))
        AU().showTab(s, "zombies")
        return true
    end },
    -- 用編輯列改：第 1 條改成第 2 條的內容、第 2 條改成第 1 條的內容
    { name = "sw-edit", timeout = 30000, every = 300, run = function(ctx, p, ms)
        if ctx.skip3 then return true end
        local s = S()
        ctx.es = (ctx.es or 0) + 1
        local n, r1, r2 = ctx.es, ctx.r1, ctx.r2
        if n == 1 then AU().selectRule(s, 1)
        elseif n == 2 then s.edGroup:setSelected(r2.group)
        elseif n == 3 then s.edItem:setSelected(r2.item)
        elseif n == 4 then s.edChance._entry:setText(M().chanceText(r2.chance))
        elseif n == 6 then AU().selectRule(s, 2)
        elseif n == 7 then s.edGroup:setSelected(r1.group)
        elseif n == 8 then s.edItem:setSelected(r1.item)
        elseif n == 9 then s.edChance._entry:setText(M().chanceText(r1.chance))
        elseif n >= 11 then
            local now = sig(s.draft.drops, true)
            if now ~= ctx.swWant and n < 25 then return nil end
            E2E.log("swap draft " .. now)
            if not E2E.expect(now == ctx.swWant, "swap: the rule editor swapped rules 1 and 2") then
                local d = s.draft.drops -- 只為繼續收證
                d[1], d[2] = M().copyDrops({ r2 })[1], M().copyDrops({ r1 })[1]
                AU().refreshRules(s)
                E2E.log("swap fallback: draft swapped directly -> " .. sig(s.draft.drops, true))
            end
            return true
        end
        return nil
    end },
    { name = "sw-review", timeout = 20000, every = 300, run = function(ctx, p, ms)
        if ctx.skip3 then return true end
        local s = S()
        if not ctx.swCheckAt then
            local lines, warn, n = M().diff(s.base, s.draft)
            local pay = M().payload(s.base, s.draft, s.rev, "x", lines)
            ctx.swN, ctx.swPay = n, pay.lists.zombieDrops ~= nil
            E2E.log(string.format("swap diff n=%d warn=%s dirty=%s payloadDrops=%s lines=%s", n, tostring(warn),
                tostring(s.dirty), tostring(ctx.swPay), table.concat(lines, " | ")))
            ctx.swCheckAt = ms
            AU().check(s)
            return nil
        end
        if ms < ctx.swCheckAt + 1200 then return nil end
        shot("6-swap-review") -- 檢查窗；開不出來時拍到的是主視窗頁尾的訊息
        E2E.log("swap check review=" .. tostring(s.review ~= nil) .. " msg=" .. tostring(s.msg) .. " shown="
            .. tostring(s.review and s.review.shown))
        E2E.expect(ctx.swPay, "swap: the payload carries the reordered rules")
        E2E.expect(ctx.swN > 0 and (s.dirty or 0) > 0, "swap: the order change counts as a change (" .. tostring(ctx.swN) .. ")")
        E2E.expect(s.review ~= nil, "swap: check-and-apply opens the check window")
        return true
    end },
    { name = "sw-send", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if ctx.skip3 then return true end
        local s = S()
        if not ctx.swAt then
            ctx.swRes0 = #results
            if s.review then
                s.review.reason:setText(R3)
                AU().confirm(s, R3)
                ctx.swVia = "review"
            else
                AU().send(s, R3, { "E2E fallback: rules 1 and 2 swapped; the check window did not open" })
                ctx.swVia = "fallback"
            end
            ctx.swAt = ms
            E2E.log("swap sent via " .. ctx.swVia)
            return nil
        end
        local res = newResult(ctx.swRes0)
        if not res and ms - ctx.swAt < WAIT then return nil end
        if not ctx.swResAt then ctx.swResAt = ms end
        if ms < ctx.swResAt + 1200 then return nil end
        shot("7-swap-applied")
        E2E.log(string.format("swap result=%s ok=%s code=%s rev=%s via=%s", tostring(res ~= nil), tostring(res and res.ok),
            tostring(res and res.code), tostring(res and res.rev), ctx.swVia))
        E2E.expect(res and res.ok == true, "swap: server accepted the reordered rules")
        return true
    end },
    { name = "sw-server", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if ctx.skip3 then return true end
        if not ctx.p3 then
            local r = probe(ctx, "p3")
            if not r then return nil end
            plog("swap", r)
            ctx.p3 = r
            E2E.expect(r.drops == ctx.swWant, "swap: server settings file has rule 2 first, rule 1 second, the rest unchanged")
            E2E.expect(audit(r, I3) == 1 and fileOk(r, I3, 1), "swap: audit has this reason exactly once")
        end
        local b = syncB(ctx, "s3", ms)
        if b == nil then return nil end
        E2E.log("swap B lists " .. tostring(b and b.lists))
        E2E.expect(b and b.lists == ctx.p3.lists, "swap: B's drop list follows the new order")
        return true
    end },
    { name = "sw-reread", timeout = 40000, every = 300, run = function(ctx, p, ms)
        if ctx.skip3 then
            if S() and S().win then S().win:close() end
            tell("bDone")
            return true
        end
        if not ctx.rwCloseAt then
            ctx.rwCloseAt = ms
            if S() and S().win then S().win:close() end
            return nil
        end
        if not ctx.rwOpenAt then
            if ms < ctx.rwCloseAt + 1000 then return nil end
            ctx.rwOpenAt = ms
            openWin()
            return nil
        end
        local open = winOpen()
        if not open and ms - ctx.rwOpenAt < WAIT then return nil end
        if open and ms < ctx.rwOpenAt + 1200 then return nil end
        local s = S()
        if open then
            AU().showTab(s, "zombies")
            shot("8-swap-reread")
            local base = sig(s.base.drops, true)
            AU().check(s)
            E2E.log("swap reread base " .. base .. " review=" .. tostring(s.review ~= nil) .. " msg=" .. tostring(s.msg))
            E2E.expect(base == ctx.swWant, "swap: reopened window reads the new order")
            E2E.expect(s.review == nil and s.msg == T("NoChanges"), "swap: same content reopened shows no change")
        else
            E2E.expect(false, "swap: window reopened for the reread")
        end
        return true
    end },
    applyHours(5, 36, true),
    applyHours(6, 60, false),
    { name = "done", run = function()
        tell("bDone")
        return true
    end },
})
