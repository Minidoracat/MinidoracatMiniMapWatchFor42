-- MinidoracatWatch_Config.lua：伺服器設定檔（使用者裁定：數值放沙盒，清單類設定放伺服器設定檔）。
-- 設定與稽核各自選根。42.23 先讀本 MOD 私檔，沒有才讀 Lua；兩者一律只寫當版的根。
-- 格式：一個 JSON 物件，一個區段一個鍵，例如 { "version": 1, "zombieDrops": [ … ] }。區段由 Cfg.section 登記
-- （zombieDrops 在 _Drops.lua；moduleDrains、addonSlots 在 _Admin.lua，管理員視窗經 Cfg.save 寫回），各自驗證、各自保留上一份有效值：
--   - 檔案不存在：用各區段目前的值（新伺服器＝預設）寫一份；寫完讀回比對才算成功（PrintWriter 吞 I/O 錯誤）。
--   - 讀不到、不是 JSON、最外層不是物件：每個區段都保留上一份有效值，log 一次（同一份內容不重報）。
--   - 缺某個區段：那個區段用預設值。區段驗證失敗：那個區段保留上一份有效值，log 每個問題。未知的鍵：log、不影響其他區段。
-- 每 POLL_MS 比對一次檔案文字（OnTickEvenPaused：空服暫停時 OnTick 不跑），有變才重讀，管理員改檔不必重開伺服器。
-- MP 客戶端也會載入 media/lua/server（GameLoadingState.java:148）：客戶端不碰設定檔。
if isClient() then return end
require "MinidoracatWatch"
local W = MinidoracatWatchCore

local Cfg = { sections = {}, order = {}, values = {}, lastText = nil, loaded = false, revision = 0 }
W.Config = Cfg
Cfg.DIR = "MinidoracatWatch/"
Cfg.FILE = "server-settings.json"
Cfg.VERSION = 1
Cfg.POLL_MS = 10000
Cfg.NULL = setmetatable({}, { __tostring = function() return "null" end })

-- ===== JSON（解碼照 Economy ECCore.jsonDecode；編碼縮排輸出，給管理員手改）=====
local function skipSpace(s, pos)
    local _, e = string.find(s, "^[ \t\r\n]*", pos)
    return e + 1
end

local function decodeError(s, pos, msg)
    return nil, msg .. " at " .. tostring(pos) .. " near '" .. string.sub(s, pos, pos + 12) .. "'"
end

-- Kahlua 的字串是 UTF-16（StringLib.java:760-768）；離線 Lua 是 UTF-8
local function unicodeChar(code)
    if utf8 and utf8.char then return utf8.char(code) end
    if code < 65536 then return string.char(code) end
    code = code - 65536
    return string.char(55296 + math.floor(code / 1024), 56320 + code % 1024)
end

local ESCAPES = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

local function decodeString(s, pos)
    local out, i, n = {}, pos + 1, #s
    while i <= n do
        local c = string.sub(s, i, i)
        if c == '"' then return table.concat(out), i + 1 end
        if c == "\\" then
            local e = string.sub(s, i + 1, i + 1)
            if e == "u" then
                local hex = string.sub(s, i + 2, i + 5)
                if not string.match(hex, "^%x%x%x%x$") then return nil end
                local code = tonumber(hex, 16)
                if code >= 55296 and code <= 56319 then
                    local lowHex = string.sub(s, i + 8, i + 11)
                    if string.sub(s, i + 6, i + 7) ~= "\\u" or not string.match(lowHex, "^%x%x%x%x$") then return nil end
                    local low = tonumber(lowHex, 16)
                    if low < 56320 or low > 57343 then return nil end
                    code = 65536 + (code - 55296) * 1024 + low - 56320
                    i = i + 6
                elseif code >= 56320 and code <= 57343 then
                    return nil
                end
                out[#out + 1] = unicodeChar(code)
                i = i + 6
            elseif ESCAPES[e] then
                out[#out + 1] = ESCAPES[e]
                i = i + 2
            else
                return nil
            end
        else
            if string.byte(c) < 32 then return nil end
            out[#out + 1] = c
            i = i + 1
        end
    end
    return nil
end

local decodeValue
decodeValue = function(s, pos, depth)
    if depth > 32 then return decodeError(s, pos, "too deeply nested") end
    pos = skipSpace(s, pos)
    local c = string.sub(s, pos, pos)
    if c == "{" then
        local obj = {}
        pos = skipSpace(s, pos + 1)
        if string.sub(s, pos, pos) == "}" then return obj, pos + 1 end
        while true do
            pos = skipSpace(s, pos)
            if string.sub(s, pos, pos) ~= '"' then return decodeError(s, pos, "expected key") end
            local key, np = decodeString(s, pos)
            if not key then return decodeError(s, pos, "bad string") end
            pos = skipSpace(s, np)
            if string.sub(s, pos, pos) ~= ":" then return decodeError(s, pos, "expected ':'") end
            local value, np2 = decodeValue(s, pos + 1, depth + 1)
            if type(np2) ~= "number" then return nil, np2 end
            if obj[key] ~= nil then return decodeError(s, pos, "duplicate key") end
            obj[key] = value
            pos = skipSpace(s, np2)
            local d = string.sub(s, pos, pos)
            if d == "," then pos = pos + 1
            elseif d == "}" then return obj, pos + 1
            else return decodeError(s, pos, "expected ',' or '}'") end
        end
    elseif c == "[" then
        local arr = {}
        pos = skipSpace(s, pos + 1)
        if string.sub(s, pos, pos) == "]" then return arr, pos + 1 end
        while true do
            local value, np = decodeValue(s, pos, depth + 1)
            if type(np) ~= "number" then return nil, np end
            arr[#arr + 1] = value
            pos = skipSpace(s, np)
            local d = string.sub(s, pos, pos)
            if d == "," then pos = pos + 1
            elseif d == "]" then return arr, pos + 1
            else return decodeError(s, pos, "expected ',' or ']'") end
        end
    elseif c == '"' then
        local str, np = decodeString(s, pos)
        if not str then return decodeError(s, pos, "bad string") end
        return str, np
    elseif string.sub(s, pos, pos + 3) == "true" then return true, pos + 4
    elseif string.sub(s, pos, pos + 4) == "false" then return false, pos + 5
    elseif string.sub(s, pos, pos + 3) == "null" then return Cfg.NULL, pos + 4
    end
    local numStr = string.match(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
    local num = numStr and tonumber(numStr)
    if not num then return decodeError(s, pos, "unexpected token") end
    return num, pos + #numStr
end

-- 回 value 或 nil, 訊息。物件＝字串鍵 table、陣列＝1 起序列、null＝Cfg.NULL（驗證時當錯誤）
function Cfg.decode(s, ...)
    local objectOnly = ...
    if type(s) ~= "string" then return nil, "not a string" end
    -- Windows PowerShell 5.1 的 Set-Content -Encoding UTF8 會寫 BOM（Java 讀成 U+FEFF）
    if string.byte(s, 1) == 65279 then s = string.sub(s, 2)
    elseif string.sub(s, 1, 3) == "\239\187\191" then s = string.sub(s, 4) end
    -- 解碼後 [] 與 {} 都是空表，必須在此區分。
    if objectOnly and not string.match(s, "^%s*{") then return nil, "expected an object" end
    local value, np = decodeValue(s, 1, 0)
    if type(np) ~= "number" then return nil, np end
    np = skipSpace(s, np)
    if np <= #s then return decodeError(s, np, "trailing garbage") end
    return value
end

-- 陣列＝1..n 連續整數鍵（空表也當陣列：本檔寫出的空表只會是清單）
function Cfg.isArray(t)
    if type(t) ~= "table" or t == Cfg.NULL then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n == #t
end

local function encodeString(s)
    return '"' .. string.gsub(s, '[%c"\\]', function(ch)
        if ch == '"' then return '\\"' elseif ch == "\\" then return "\\\\" elseif ch == "\n" then return "\\n" end
        return string.format("\\u%04x", string.byte(ch))
    end) .. '"'
end

-- 物件鍵依 KEY_ORDER 排：version 先、各區段照登記順序、區段內的鍵照 Cfg.keyOrder，其餘照字母
local KEY_ORDER = { version = 1 }
function Cfg.keyOrder(names)
    for i, k in ipairs(names) do KEY_ORDER[k] = KEY_ORDER[k] or 1000 + i end
end
local function keyLess(a, b)
    local ra, rb = KEY_ORDER[a] or 1e9, KEY_ORDER[b] or 1e9
    if ra ~= rb then return ra < rb end
    return a < b
end

local function encode(v, indent)
    local t = type(v)
    if t == "string" then return encodeString(v) end
    if t == "boolean" then return v and "true" or "false" end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return "null" end
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
        return string.format("%.6g", v)
    end
    if t ~= "table" then return "null" end
    local inner = indent .. "  "
    local parts = {}
    if Cfg.isArray(v) then
        if #v == 0 then return "[]" end
        for i = 1, #v do parts[i] = inner .. encode(v[i], inner) end
        return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
    end
    -- 插入排序（Kahlua 的 table.sort 比較子不一致時會拋錯，家族規則不用；鍵只有幾個）
    local keys = {}
    for k in pairs(v) do
        local key, j = tostring(k), #keys
        while j > 0 and keyLess(key, keys[j]) do keys[j + 1] = keys[j]; j = j - 1 end
        keys[j + 1] = key
    end
    for i, k in ipairs(keys) do parts[i] = inner .. encodeString(k) .. ": " .. encode(v[k], inner) end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end
function Cfg.encode(v) return encode(v, "") end

-- ===== 區段 =====
-- spec.default()：新的一份預設值（不共用 table）；spec.parse(raw)：回 正規化後的值 或 nil, { 問題… }。
-- 呼叫端只讀 Cfg.get 回的值，不改它。
function Cfg.section(name, spec)
    if Cfg.sections[name] then return end
    Cfg.sections[name] = spec
    Cfg.order[#Cfg.order + 1] = name
    KEY_ORDER[name] = 10 + #Cfg.order
    Cfg.values[name] = spec.default()
end

function Cfg.get(name)
    if not Cfg.loaded then Cfg.poll() end
    return Cfg.values[name]
end

-- 套用一份檔案內容；回 true 或 false, { 問題… }（問題已 log）
function Cfg.apply(text)
    local doc, err = Cfg.decode(text, true)
    if not doc then
        local why = err or "top level is not an object"
        W.log("server settings unchanged, file is not a JSON object: " .. why)
        return false, { why }
    end
    if doc.version ~= nil and doc.version ~= Cfg.VERSION then
        W.log("server settings unchanged: unsupported version")
        return false, { "unsupported version" }
    end
    local problems = {}
    for k in pairs(doc) do
        if k ~= "version" and not Cfg.sections[k] then problems[#problems + 1] = "unknown key " .. tostring(k) end
    end
    for _, name in ipairs(Cfg.order) do
        local raw = doc[name]
        if raw == nil then
            Cfg.values[name] = Cfg.sections[name].default()
        else
            local value, errs = Cfg.sections[name].parse(raw)
            if value ~= nil then
                Cfg.values[name] = value
            else
                for _, e in ipairs(errs or { "invalid" }) do
                    problems[#problems + 1] = name .. ": " .. e .. " (keeping the previous " .. name .. ")"
                end
            end
        end
    end
    for _, p in ipairs(problems) do W.log("server settings: " .. p) end
    return #problems == 0, problems
end

-- 一個世界一個資料夾：dedicated 用伺服器名，單機用存檔名
function Cfg.folder()
    local name = isServer() and getServerName() or ("sp_" .. tostring(getWorld():getWorld()))
    name = string.gsub(tostring(name or ""), "[^%w%-_]", "_")
    if name == "" or name == "sp_" then name = "default" end
    return Cfg.DIR .. name .. "/"
end
function Cfg.path() return Cfg.folder() .. Cfg.FILE end

-- ModStorage.exists 也會命中 42.22.2 留下的舊檔，不能拿它判斷是否已接續。只查本包固定的相對檔名。
local OLD = "Lua/"
local ROOT = "mod_storage/" .. string.lower(W.MOD_ID) .. "/"

local function locate(path)
    if getCallingModId() ~= W.MOD_ID then return nil end
    local store, base = getModStorage(), getMyDocumentFolder()
    if not store or not base or base == "" then return nil end
    local private = fileExists(base .. "/" .. ROOT .. path)
    local legacy = fileExists(base .. "/" .. OLD .. path)
    if type(private) ~= "boolean" or type(legacy) ~= "boolean"
            or store:exists(path) ~= (private or legacy) then return nil end
    if private then return ROOT, legacy end
    if legacy then return OLD end
    return false
end

local function reader(path, binary)
    local store = getModStorage()
    if binary then return store:dataInput(path) end
    return store:reader(path)
end

local function writer(path, append)
    local store = getModStorage()
    if append then return store:appender(path) end
    return store:writer(path)
end

local REPLACEMENT = unicodeChar(65533)
-- Kahlua 反射吞 Java 例外時回零個值，正常 EOF 則是一個 nil；不能先賦給單一變數。
local function checkedLine(...)
    return select("#", ...) == 1, (...)
end
local function linesOf(r, audit)
    local lines = {}
    while true do
        local ok, line = checkedLine(r:readLine())
        if not ok then return nil end
        if line == nil then return table.concat(lines, "\n") end
        if string.find(line, REPLACEMENT, 1, true) or string.find(line, "%z") then return nil end
        if audit and not string.match(line, "^%[.+%] .+ %(revision %d+%): .+")
                and (#lines == 0 or not string.match(line, "^  %- .+")) then return nil end
        lines[#lines + 1] = line
    end
end

local function readText(path, ...)
    local audit = ...
    local r = reader(path, false)
    if not r then return nil end
    local ok, text = pcall(linesOf, r, audit)
    r:close()
    if ok then return text end
end

-- PrintWriter 吞 I/O 錯誤；連寫入根也要核對，否則可能只讀回舊檔。
local function writeText(path, text, ...)
    local prefix = ...
    local w = writer(path, prefix ~= nil)
    if not w then return false end
    local ok = pcall(function() w:write(text .. "\n") end)
    w:close()
    if not ok or locate(path) ~= ROOT then return false end
    local expected = prefix and prefix ~= "" and prefix .. "\n" .. text or text
    return readText(path) == expected
end

-- 每個檔案獨立記錄未完成寫入。留在 pending 時，即使截斷點剛好在完整一行也不再自動寫。
local function inspect(path, audit)
    local root, both = locate(path)
    local marker = path .. ".state.txt"
    local marked = locate(marker)
    if root == nil or marked == nil then return nil, "unreadable" end
    local state
    if marked then
        state = readText(marker)
        if not root or marked ~= root or not state then return nil, "unconfirmed" end
        if not audit and state ~= "ready " .. root then return nil, "unconfirmed" end
    end
    local text
    if root then
        text = readText(path, audit)
        if not text then return nil, "unreadable" end
    end
    return { root = root, both = both, marker = marker, state = state, text = text }
end

local function auditSize(path)
    local r = reader(path, true)
    if not r then return nil end
    local ok, size = pcall(function()
        local n = r:available()
        if n and n > 0 and r:skip(n - 1) == n - 1 and r:read() == 10 and r:read() == -1 then return n end
    end)
    r:close()
    if ok then return size end
end

-- 只在舊檔獨有時執行。先保全再切換，不能把 CRLF、非 ASCII 名稱逐行重編碼。
local function copyLog(src, dest, size, text)
    local store = getModStorage()
    local input = store:dataInput(src)
    if not input then return false end
    local output = store:dataOutput(dest)
    if not output then input:close(); return false end
    local ok, n = pcall(function() return input:transferTo(output) end)
    input:close()
    output:close()
    return ok and n == size and locate(dest) == ROOT and auditSize(dest) == size and readText(dest) == text
end

local function appendAudit(path, entry)
    if string.find(entry, REPLACEMENT, 1, true) or string.find(entry, "%z") then return false, "invalid text" end
    local f, why = inspect(path, true)
    if not f then return false, why end
    local backup = Cfg.folder() .. "admin-audit.legacy.log"
    -- 2026-12-22 使用者裁定（取代 12-14 裁定 A）：兩份並存時接著寫新檔，舊檔不讀、不改、不刪、不合併，狀態記 dual。
    -- 第一次只認「沒有狀態檔、也沒有搬移備份」：本版動手前一定先寫 pending，所以這時的新檔只可能是舊版寫的。
    local first = f.both and not f.state
    if first and locate(backup) ~= false then return false, "check existing history backup" end
    local size, migrated = nil, false
    if f.root then
        size = auditSize(path)
        if not size then return false, "missing final newline" end
        migrated = f.state == "migrated " .. f.root .. size
        local dual = first or f.root == ROOT and f.state == "dual " .. ROOT .. size
        local ready = not f.state or f.state == "ready " .. f.root .. size
        if not migrated and not dual and (f.both or not ready) then
            return false, ready and "unverified histories" or "unverified history or length"
        end
        if migrated then
            local original = locate(backup) == ROOT and readText(backup, true)
            if not original or original == "" or not auditSize(backup)
                    or string.sub(f.text, 1, #original + 1) ~= original .. "\n" then return false, "history mismatch" end
        end
    end
    local transfer = f.root and f.root ~= ROOT
    if transfer and locate(backup) ~= false then return false, "check existing history backup" end
    if not writeText(f.marker, "pending") then return false, "cannot mark pending" end
    if transfer then
        migrated = true
        if not copyLog(path, backup, size, f.text) or locate(path) ~= OLD
                or auditSize(path) ~= size or readText(path) ~= f.text or not copyLog(backup, path, size, f.text) then
            return false, "history transfer failed"
        end
    end
    if not writeText(path, entry, f.text or "") then return false, "append failed" end
    local length = auditSize(path)
    -- 舊檔移走後回到 ready：之後又冒出來就照舊擋下
    local status = migrated and "migrated " or f.both and "dual " or "ready "
    if not length or not writeText(f.marker, status .. ROOT .. length) then return false, "unconfirmed append" end
    if first then
        W.log("admin audit: kept the older history at Zomboid/" .. OLD .. path
            .. " untouched; new requests continue in Zomboid/" .. ROOT .. path)
    end
    return true
end

function Cfg.appendAudit(entry)
    local path = Cfg.folder() .. W.Admin.AUDIT_FILE
    local ok, saved, why = pcall(appendAudit, path, entry)
    if ok and saved then
        W.log("admin request recorded: Zomboid/" .. ROOT .. path)
        return true
    end
    why = tostring(why or saved)
    if why == "unverified histories" then
        -- 只剩新檔（ready）之後舊檔又冒出來：分不出來源，請管理員停服、把舊檔移到兩根之外後續寫新根。
        W.log("admin audit blocked: both Zomboid/" .. OLD .. path .. " and Zomboid/" .. ROOT .. path
            .. " exist without a migration record. Stop the server, move Zomboid/" .. OLD .. path
            .. " outside both folders to keep it, then restart; new requests continue in Zomboid/" .. ROOT .. path)
    else
        W.log("admin audit blocked, check both roots before retry: Zomboid/" .. ROOT .. path .. " (" .. why .. ")")
    end
    return false
end

local function replaceSettings(path, out, previous)
    if previous then
        if not writeText(Cfg.folder() .. "server-settings.prev.json", previous) then return false end
        -- 稽核與備份期間管理員若另存檔案，拒絕用過時的畫面覆蓋它。
        if locate(path) ~= Cfg.source or readText(path) ~= previous then return false end
    elseif locate(path) ~= false then return false end
    if not writeText(path .. ".state.txt", "pending") then return false end
    if previous then
        if locate(path) ~= Cfg.source or readText(path) ~= previous then return false end
    elseif locate(path) ~= false then return false end
    return writeText(path, out) and writeText(path .. ".state.txt", "ready " .. ROOT)
end

-- 寫出的文件：各區段的 export（沒有就原值；只留設定檔欄位）
local function documentOf(values)
    local doc = { version = Cfg.VERSION }
    for _, name in ipairs(Cfg.order) do
        local spec, v = Cfg.sections[name], values[name]
        if v == nil then v = Cfg.values[name] end
        doc[name] = spec.export and spec.export(v) or v
    end
    return doc
end
function Cfg.document() return documentOf(Cfg.values) end

-- 版本號：檔案內容換了（管理員改檔、管理員視窗寫回）就 +1。管理員視窗以它擋兩人同時修改（MinidoracatWatch_Admin.lua）；
-- 只存在記憶體（重開伺服器時所有視窗也都斷線了）。onBump 給管理員模組推送清單。
function Cfg.bump()
    Cfg.revision = Cfg.revision + 1
    if Cfg.onBump then Cfg.onBump() end
end

-- 管理員視窗寫回（伺服器／單機）：updates＝{ [區段名] = 原始值 }。全部區段先驗證（任何一個不合格就什麼都不動），
-- 再寫檔、讀回比對成功才換值並 +1 版本。回 true 或 false, { 問題… }（寫檔失敗＝{ "write_failed" }）。
function Cfg.save(updates, ...)
    local recordRequest = ...
    if not recordRequest then Cfg.poll() end
    if not Cfg.writable then return false, { "write_failed" } end
    local parsed, problems = {}, {}
    for name, raw in pairs(updates) do
        local spec = Cfg.sections[name]
        if not spec then
            problems[#problems + 1] = "unknown section " .. tostring(name)
        else
            local v, errs = spec.parse(raw)
            if v == nil then
                for _, e in ipairs(errs or { "invalid" }) do problems[#problems + 1] = name .. ": " .. e end
            else
                parsed[name] = v
            end
        end
    end
    if #problems > 0 then return false, problems end
    local out = Cfg.encode(documentOf(parsed))
    if recordRequest and not recordRequest() then return false, { "write_failed" } end
    local path = Cfg.path()
    local ok, saved = pcall(replaceSettings, path, out, Cfg.lastText)
    if not ok or not saved then
        W.log("server settings write unconfirmed, inspect file and backup: Zomboid/" .. ROOT .. path)
        if recordRequest then Cfg.bump() end -- 申請已登記，拒絕同一版本的重送
        return false, { "write_failed" }
    end
    W.log("server settings saved: Zomboid/" .. ROOT .. path)
    Cfg.source = ROOT
    for name, v in pairs(parsed) do Cfg.values[name] = v end
    Cfg.lastText = out
    Cfg.bump()
    return true
end

function Cfg.poll()
    Cfg.loaded = true
    local path = Cfg.path()
    local ok, f, why = pcall(inspect, path, false)
    if ok and f and not f.root then
        local out = Cfg.encode(Cfg.document())
        local wrote, saved = pcall(replaceSettings, path, out, nil)
        if wrote and saved then
            Cfg.lastText, Cfg.source, Cfg.writable, Cfg.failure = out, ROOT, true, nil
            W.log("server settings written with defaults: Zomboid/" .. ROOT .. path)
            return
        end
        f, why = nil, "could not be written"
    end
    if not ok or not f then
        why = why or "unreadable"
        if Cfg.failure ~= why then
            W.log("server settings " .. why .. ", keeping previous values; check Zomboid/" .. ROOT .. path .. " and Lua fallback")
        end
        Cfg.failure, Cfg.writable = why, false
        return
    end
    if not Cfg.failure and Cfg.source == f.root and Cfg.lastText == f.text then return end
    Cfg.failure, Cfg.source, Cfg.lastText = nil, f.root, f.text
    Cfg.writable = false
    Cfg.writable = Cfg.apply(f.text)
    local status = Cfg.writable and "loaded" or "not writable"
    W.log("server settings " .. status .. ": Zomboid/" .. f.root .. path .. (f.both and " (shadows Lua copy)" or ""))
    Cfg.bump()
end

local lastPoll = nil
function Cfg.tick()
    local now = getTimestampMs()
    if lastPoll and now >= lastPoll and now - lastPoll < Cfg.POLL_MS then return end
    lastPoll = now
    Cfg.poll()
end
Events.OnTickEvenPaused.Add(Cfg.tick)
