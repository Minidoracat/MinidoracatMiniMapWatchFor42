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
boot()
disk.old[config], disk.files[config], disk.old[audit], disk.files[audit] = json(2), json(3), history, "[private] host (revision 6): C\n"
check(weather() == 3, "both settings: new wins")
blocked("unwitnessed dual histories: admin must reconcile")
check(not next(disk.writes), "no automatic merge or deletion")
local told = false
for _, line in ipairs(F.logs) do
    told = told or (line:find("Stop the server, move Zomboid/Lua/" .. audit, 1, true) ~= nil)
end
check(told, "dual histories: log names the old file to move out")
-- 裁定 A：管理員停服、把舊稽核移到兩根之外，重開後在新根續寫，不碰移出的舊檔。
local private = disk.files[audit]
disk.old[audit] = nil
boot(disk)
A.state()
check(A.apply(boss, request(8, "after manual move")).ok and disk.files[audit]:sub(1, #private) == private
    and disk.files[audit]:find("after manual move", 1, true), "after moving the old log out: continue the new log")
check(not disk.files[dir .. "admin-audit.legacy.log"] and disk.files[audit .. ".state.txt"]
    == "ready mod_storage/minidoracatminimapwatchfor42/" .. #disk.files[audit] .. "\n", "after moving out: no legacy copy, ready marker with the new length")
local continued = disk.files[audit]
boot(disk)
A.state()
check(A.apply(boss, request(9, "after restart")).ok and disk.files[audit]:sub(1, #continued) == continued
    and disk.files[audit]:find("after restart", 1, true), "after moving out: restart keeps appending to the new log")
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
