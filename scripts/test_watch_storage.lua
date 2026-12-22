-- lua scripts/test_watch_storage.lua：只換磁碟與引擎，重開時重新載入產品程式，不沿用設定或版本。
local tests = dofile("scripts/lib_watch_fakes.lua")
local check = tests.check
local dir = "MinidoracatWatch/storage/"
local config, audit = dir .. "server-settings.json", dir .. "admin-audit.log"
local history = "[before] host (revision 4): A\r\n  - 測試\r\n[before] host (revision 5): B\n"
local function json(n) return '{"moduleDrains":{"weather":' .. n .. '},"zombieDrops":[]}' end
local F, disk, W, C, A, boss
local function boot(prior)
    MinidoracatWatchCore, MinidoracatWatchAPI = nil, nil
    F = dofile("scripts/lib_watch_fakes.lua")
    disk = F.files()
    if prior then disk.files, disk.old = prior.files, prior.old end
    function getServerName() return "storage" end
    Capability = { SandboxOptions = "SandboxOptions" }
    require "MinidoracatWatch"
    W = MinidoracatWatchCore
    F.load("server/MinidoracatWatch_Admin.lua")
    F.load("server/MinidoracatWatch_Loot.lua")
    A, C = W.Admin, W.Config
    boss = F.player("owner")
    getmetatable(boss).getRole = function(p) return p.role end
    boss.role = { hasCapability = function(_, c) return c == Capability.SandboxOptions end }
end
local function request(n, reason)
    return { expected = C.revision, lists = { moduleDrains = { weather = n } }, sandbox = 1,
        changes = { "weather" }, reason = reason or "edit" }
end
local function weather() return A.state().moduleDrains.weather end
local function blocked(label)
    local prior = disk.files[config]
    local result = A.apply(boss, request(76))
    check(not result.ok and result.code == "write_failed" and disk.files[config] == prior, label)
end

boot()
disk.old[config], disk.old[audit] = json(19), history
check(weather() == 19 and not disk.files[config], "legacy settings remain editable until a list is saved")
disk.old[config] = json(20)
F.fire("OnTickEvenPaused")
check(C.get("moduleDrains").weather == 20, "poll consumes legacy edit")
local req = request(39, "first request")
check(A.apply(F.player("player"), req).code == "denied" and not next(disk.writes), "denied before any file operation")
check(A.apply(boss, req).ok and weather() == 39 and #A.state().zombieDrops == 0, "list update preserved unrelated empty section")
local first = disk.files[audit] or ""
check(first:sub(1, #history) == history and first:find("first request", 1, true) and disk.files[dir .. "admin-audit.legacy.log"] == history,
    "migration and first append preserve exact CRLF and UTF-8")
check(A.apply(boss, req).code == "conflict" and disk.files[audit] == first, "lost response and retry: no duplicate")
A.onClientCommand(W.MODULE, W.CMD_ADMIN_SET, boss, req)
A.onClientCommand(W.MODULE, W.CMD_ADMIN_GET, boss, {})
check(F.serverCmds[#F.serverCmds].command == W.CMD_ADMIN_STATE, "conflict: immediate refresh receives authoritative state")
check(disk.old[audit] == history and disk.old[config] == json(20), "old roots untouched")
boot(disk)
check(weather() == 39, "reopen: private wins")
local stale = request(70)
disk.files[config] = json(45)
check(A.apply(boss, stale).code == "conflict" and weather() == 45, "external edit invalidates stale form")
check(A.apply(boss, request(49, "second request")).ok and disk.files[audit]:sub(1, #first) == first
    and disk.writes[audit] == 1 and disk.files[dir .. "server-settings.prev.json"]:find(json(45), 1, true), "reopen and append only once")
boot(disk)
check(weather() == 49 and disk.files[audit]:find("second request", 1, true), "second restart: settings and history retained")
local before = disk.files[audit]
disk.files[audit] = before:gsub(": A", ": X", 1)
blocked("migrated prefix changed without changing byte count")
check(not next(disk.writes), "changed history is not extended")
disk.files[config] = nil
check(weather() == 49 and not C.writable, "deleted private file does not resurrect shadowed settings")

for _, bad in ipairs({ "", "[]", "null", "{", '{"version":2}', '{"moduleDrains":null}', '{"future":true}', '{"version":1,"version":1}' }) do
    boot()
    disk.files[config], disk.old[config] = bad, json(1)
    A.state()
    blocked("no overwrite of " .. bad)
    check(not next(disk.writes) and not C.writable, "invalid settings stop before audit: " .. bad)
end
for _, bad in ipairs({ "", "bad\n", history:sub(1, -2), "  - no header\n", "[a] boss (revision 1): \239\191\189\n" }) do
    boot()
    disk.files[config], disk.files[audit] = json(7), bad
    A.state()
    blocked("unusable audit is not replaced or appended")
    check(disk.files[audit] == bad and not next(disk.writes), "no writes on damaged history")
end
-- 使用者 2026-12-22 裁定：0.11.0 在 42.23 寫過新根（兩份並存、沒有狀態檔與搬移備份）時，舊檔不動、接著寫新檔。
local private, backup, marker = "[private] host (revision 6): C\n", dir .. "admin-audit.legacy.log", audit .. ".state.txt"
local function dual()
    boot()
    disk.old[config], disk.files[config], disk.old[audit], disk.files[audit] = json(2), json(3), history, private
    A.state()
end
local function continues(n, word, label)
    local prior = disk.files[audit]
    local reason = "continue " .. n
    check(A.apply(boss, request(n, reason)).ok and weather() == n and disk.files[audit]:sub(1, #prior) == prior
        and select(2, disk.files[audit]:gsub(reason, "")) == 1, label .. ": append once to the new log")
    check(not disk.files[backup] and disk.files[marker]
        == word .. " mod_storage/minidoracatminimapwatchfor42/" .. #disk.files[audit] .. "\n", label .. ": " .. word .. " marker with the new length")
end
local function logged(text)
    local n = 0
    for _, line in ipairs(F.logs) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local kept, moveOut = "kept the older history at Zomboid/Lua/" .. audit, "Stop the server, move Zomboid/Lua/" .. audit
dual()
check(weather() == 3, "both settings: new wins")
continues(8, "dual", "dual histories")
continues(9, "dual", "dual histories, same session")
check(logged(kept) == 1 and logged("blocked") == 0, "dual histories: log names the old file once")
boot(disk)
A.state()
continues(10, "dual", "dual histories after restart")
check(logged(kept) == 0 and disk.old[audit] == history and disk.old[config] == json(2), "restart: no repeated notice, old roots untouched")
disk.old[audit] = nil
boot(disk)
A.state()
continues(11, "ready", "old log moved out later")
boot(disk)
A.state()
continues(12, "ready", "old log moved out, after restart")
disk.old[audit] = history
boot(disk)
A.state()
blocked("ready marker, then an old log turns up")
check(not next(disk.writes) and logged(moveOut) == 1, "late old log: nothing written, log names the file to move out")
-- 前一版照 log 移走舊檔、還沒有狀態檔的伺服器：照舊從新檔接著寫。
boot()
disk.files[config], disk.files[audit] = json(3), private
A.state()
continues(8, "ready", "old log moved out before updating")
-- 備份還在、狀態檔不見：不能叫管理員移走舊檔，照做會跳過備份核對。
dual()
disk.files[backup] = history
blocked("dual histories, backup without its marker")
check(logged(moveOut) == 0 and logged("(check existing history backup)") == 1, "backup without its marker: log asks to check the backup, not to move the old log")
-- dual 只有新檔才會有：舊檔旁邊的 dual 不能讓它走進搬移。
boot()
disk.old[config], disk.old[audit], disk.old[marker] = json(2), history, "dual Lua/" .. #history .. "\n"
A.state()
blocked("dual marker beside the old log")
check(not next(disk.writes) and disk.old[audit] == history, "dual marker beside the old log: nothing migrated")
-- 其餘都照舊擋下，而且什麼都不寫。
for label, spoil in pairs({
    ["migration backup without its marker"] = function() disk.files[backup] = history end,
    ["migration backup in the old root"] = function() disk.old[backup] = history end,
    ["pending marker"] = function() disk.files[marker] = "pending\n" end,
    ["empty marker"] = function() disk.files[marker] = "" end,
    ["marker only in the old root"] = function() disk.old[marker] = "dual Lua/" .. #private .. "\n" end,
    ["dual marker with another length"] = function()
        disk.files[marker] = "dual mod_storage/minidoracatminimapwatchfor42/" .. #private + 1 .. "\n"
    end,
    ["new log cut at the tail"] = function() disk.files[audit] = private:sub(1, -2) end,
    ["new log with a foreign line"] = function() disk.files[audit] = private .. "bad\n" end,
    ["empty new log"] = function() disk.files[audit] = "" end,
}) do
    dual()
    spoil()
    blocked("dual histories, " .. label)
    check(not next(disk.writes) and disk.old[audit] == history, "dual histories, nothing written: " .. label)
end
dual()
disk.truncate = audit
check(not A.apply(boss, request(8)).ok and disk.files[marker] == "pending\n", "dual histories: interrupted first append stays pending")
boot(disk)
A.state()
blocked("dual histories: restart after an interrupted append")
check(not next(disk.writes), "dual histories: interrupted append preserved for recovery")
dual()
continues(8, "dual", "dual histories before losing the new log")
disk.files[audit] = nil
boot(disk)
A.state()
blocked("dual marker without its new log does not fall back to the old one")
check(not next(disk.writes), "lost new log: nothing written")
boot()
disk.unknown = true
A.state()
blocked("nil exists does not initialize defaults")
check(not next(disk.writes), "unknown does not write")
boot()
disk.old[config] = json(2)
disk.unreadable[config] = true
A.state()
blocked("existing but unreadable does not become default")
disk.unreadable[config], disk.stop = nil, config
disk.old[config] = json(3) .. "\ntrailing data"
blocked("read aborted after a valid first line is not EOF")
check(not next(disk.writes), "no default or backup created after interrupted read")
boot()
disk.old[config], disk.old[audit], disk.stop = json(9), history, audit
A.state()
blocked("partial audit read")
check(not next(disk.writes), "no partial migration when reader returns zero values")
for _, file in ipairs({ dir .. "admin-audit.legacy.log", audit, config }) do
    boot()
    disk.old[config], disk.old[audit], disk.truncate = json(7), history, file
    A.state()
    local submit = request(55)
    local r = A.apply(boss, submit)
    check(A.apply(boss, submit).code == "write_failed", "retry during pending must not discard the draft")
    check(not r.ok and C.get("moduleDrains").weather == 7 and disk.old[audit] == history and disk.old[config] == json(7), "short write: " .. file)
    boot(disk)
    A.state()
    blocked("restart after short write cannot continue: " .. file)
    check(not next(disk.writes), "interrupted write preserved for recovery: " .. file)
end
boot()
disk.files[config], disk.files[audit], disk.truncate = json(4), history, audit
A.state()
local retry = request(5)
check(not A.apply(boss, retry).ok and disk.files[audit]:sub(1, #history) == history, "failed append never truncates existing history")
local partial = disk.files[audit]
disk.truncate = nil
check(not A.apply(boss, retry).ok and disk.files[audit] == partial, "pending blocks replay even after the disk recovers")
boot()
disk.files[config] = json(5)
A.state()
disk.afterWrite = function(path) if path == audit then disk.files[config] = json(9) end end
local race = request(6)
check(not A.apply(boss, race).ok and weather() == 9 and A.apply(boss, race).code == "conflict", "external edit during audit preserved, replay refused")
boot()
disk.files[config] = json(5)
A.state()
check(not A.apply(boss, request(6, "bad\239\191\189")).ok and not next(disk.writes), "bad text cannot poison the log")
check(A.apply(boss, request(6)).ok, "valid request still works")
disk.old[audit] = history
blocked("private-only ready marker is not proof of migration")
check(disk.writes[audit] == 1, "late legacy file blocks appending")
boot()
disk.files[config] = json(5)
A.state()
disk.files[config] = '{"version":2}'
check(weather() == 5 and #A.state().zombieDrops == 0 and not C.writable, "unsupported version keeps known values")
disk.files[config] = json(5)
A.state()
disk.files[config] = '{"unknown":' .. string.rep('[', 1100) .. string.rep(']', 1100) .. '}'
check(weather() == 5 and not C.writable, "nested document refused without exhausting stack")
blocked("cached invalid document cannot become writable")
boot()
disk.files[config] = json(5)
A.state()
disk.afterWrite = function(path) if path == config .. ".state.txt" then disk.files[config] = json(42) end end
check(not A.apply(boss, request(6)).ok and disk.files[config] == json(42), "hand edit during pending marker is not overwritten")
boot()
disk.old[config], disk.old[audit] = json(2), history
disk.files[dir .. "admin-audit.legacy.log"] = "other history"
A.state()
blocked("existing backup requires reconciliation")
check(not next(disk.writes), "preflight failure does not create a pending marker")
disk.files[dir .. "admin-audit.legacy.log"] = nil
check(A.apply(boss, request(6)).ok, "can resume after the backup conflict is resolved")
-- 42.22.2 版留下的舊根：完整設定檔＋REQUEST 稽核（含申請明細），升級後照讀並無損接續。
boot()
local receipts = "[REQUEST 2026-12-13 10:00:00] owner (revision 2): 42.22.2 edit\n  - weather\n"
disk.old[config], disk.old[audit] = json(11), receipts
check(weather() == 11 and A.apply(boss, request(22)).ok and disk.files[audit]:sub(1, #receipts) == receipts
    and disk.old[audit] == receipts and weather() == 22, "upgrade with existing 42.22.2 receipts")
tests.finish("test_watch_storage")
