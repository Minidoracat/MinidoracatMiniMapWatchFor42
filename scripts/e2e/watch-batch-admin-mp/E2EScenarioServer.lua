-- MinidoracatMiniMapWatchFor42 E2E（server）：第二批管理員套用（雙客戶端，搭配同目錄 E2EScenario.lua）。
-- 只量測、不改產品：轉話（mmwbTell）、伺服器眼中的沙盒／設定檔／清單推送／稽核次數（mmwbProbe）、
-- 模擬手改設定檔讓版本 +1（mmwbBump，供真 conflict）。稽核次數以包住 W.Admin.audit 計（A.apply 以 A.audit 欄位呼叫）。
if isClient() then return end
local W = MinidoracatWatchCore

local function other(player)
    local online = getOnlinePlayers()
    for i = 0, online:size() - 1 do
        local o = online:get(i)
        if o and o:getUsername() ~= player:getUsername() then return o end
    end
    return nil
end

local function roleOf(p)
    if not p then return "-" end
    local ok, n = pcall(function() return p:getRole():getName() end)
    return ok and tostring(n) or "?"
end

E2E.serverCommands.mmwbTell = function(player, args)
    local o = other(player)
    if o then sendServerCommand(o, "PZE2E", args.cmd, args.args or {}) end
end

-- 每次 W.Admin.audit 呼叫一筆（含原因、版本、寫檔成功與否）
local calls, hooked = {}, false
local function hook()
    if hooked or not (W and W.Admin and W.Admin.audit) then return end
    hooked = true
    local orig = W.Admin.audit
    W.Admin.audit = function(name, rev, reason, changes)
        local ok = orig(name, rev, reason, changes)
        calls[#calls + 1] = { reason = tostring(reason or ""), ok = ok == true }
        print(string.format("[E2E] mmwb audit #%d by=%s rev=%s ok=%s changes=%s reason=%s", #calls, tostring(name),
            tostring(rev), tostring(ok == true), tostring(type(changes) == "table" and #changes or -1), tostring(reason)))
        return ok
    end
end
hook()

-- compat-4222: 穩定後刪；42.23 起探針不可跨根讀本 MOD 私檔（回 -1，只看包住 audit 的次數）
local function fileCount(reason)
    if getModStorage ~= nil then return -1 end
    local r = getFileReader(W.Config.folder() .. W.Admin.AUDIT_FILE, false)
    if not r then return 0 end
    local n = 0
    while true do
        local l = r:readLine()
        if l == nil then break end
        if l:find(reason, 1, true) then n = n + 1 end
    end
    r:close()
    return n
end

local function native(key)
    local ok, v = pcall(function() return getSandboxOptions():getOptionByName("MinidoracatWatch." .. key):getValue() end)
    return ok and tonumber(v) or nil
end

local function dropsSig(list, chance)
    local out = {}
    for i, r in ipairs(list or {}) do
        out[i] = tostring(r.group) .. "/" .. tostring(r.item) .. (chance and ("/" .. tostring(r.chance)) or "")
    end
    return table.concat(out, ";")
end

E2E.serverCommands.mmwbProbe = function(player, args)
    hook()
    local Cfg = W.Config
    Cfg.poll()
    local sb = SandboxVars.MinidoracatWatch or {}
    local auditN, fileN = {}, {}
    for i, reason in ipairs(type(args.reasons) == "table" and args.reasons or {}) do
        local n = 0
        for _, c in ipairs(calls) do if c.reason == reason then n = n + 1 end end
        auditN[i], fileN[i] = n, fileCount(reason)
    end
    local o = other(player)
    local lists = W.Admin.lists()
    local out = { tag = args.tag, rev = Cfg.revision, fullHours = sb.FullHours, cap = sb.ZombieDropCap,
        nFull = native("FullHours"), nCap = native("ZombieDropCap"), drops = dropsSig(Cfg.get("zombieDrops"), true),
        lists = lists.drops and dropsSig(lists.drops, false) or "nil", auditN = auditN, fileN = fileN, auditTotal = #calls,
        hooked = hooked, nameB = o and o:getUsername() or "", roleA = roleOf(player), roleB = roleOf(o),
        adminB = o ~= nil and W.isSettingsAdmin(o) == true }
    print(string.format("[E2E] mmwbProbe tag=%s rev=%s full=%s/%s cap=%s/%s audit=%s file=%s total=%s roleA=%s roleB=%s adminB=%s drops=%s lists=%s",
        tostring(out.tag), tostring(out.rev), tostring(out.fullHours), tostring(out.nFull), tostring(out.cap),
        tostring(out.nCap), table.concat(auditN, ","), table.concat(fileN, ","), tostring(out.auditTotal), out.roleA,
        out.roleB, tostring(out.adminB), out.drops, out.lists))
    E2E.reply(player, "mmwbProbe", out)
end

-- 另一個來源讓設定檔版本 +1（等同管理員手改設定檔後 Cfg.poll 換版本）：A 視窗手上的版本變舊，下一次套用是真 conflict
E2E.serverCommands.mmwbBump = function(player, args)
    local Cfg = W.Config
    Cfg.poll()
    local before = Cfg.revision
    Cfg.bump()
    print("[E2E] mmwbBump rev " .. tostring(before) .. " -> " .. tostring(Cfg.revision))
    E2E.reply(player, "mmwbBump", { tag = args.tag, before = before, rev = Cfg.revision })
end
