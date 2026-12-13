-- 地圖錶離線測試共用的假 PZ 全域（test_*.lua 與 smoke_harness.lua 以 dofile 載入）。
-- 形狀照 42.21 反編譯：WornItems 依部位順序排列（WornItems.java:53-82，左腕在右腕前）、
-- 電池用量照 DrainableComboItem（UseDelta 0.007、setCurrentUsesFloat 夾 0..1 後 round，:83-92）、
-- syncItemModData／send* 只在伺服器有作用（LuaManager.java:12326-12334、GameServer.java:2405-2421）。
local F = {}
F.MEDIA = "MOD/MinidoracatMiniMapWatchFor42/Contents/mods/MinidoracatMiniMapWatchFor42/42/media/lua"

F.now = 5000000
F.mode = "server" -- "server"｜"client"｜"sp"
F.paused = false
F.logs, F.halos, F.synced, F.added, F.removed, F.clientCmds, F.serverCmds = {}, {}, {}, {}, {}, {}, {}

function F.reset()
    F.logs, F.halos, F.synced, F.added, F.removed, F.clientCmds, F.serverCmds = {}, {}, {}, {}, {}, {}, {}
    F.sounds, F.damages = {}, {}
end

-- 每次開 writer 就建立／截斷目標。RC4 只在讀時回退，appender 不會帶入舊歷史。
function F.files(modern)
    local d = { files = {}, old = {}, unreadable = {}, writes = {} }
    local function text(path)
        if d.files[path] ~= nil then return d.files[path] end
        return d.old[path]
    end
    local function reader(path)
        local s = text(path)
        if not s or d.unreadable[path] then return nil end
        local pos = 1
        return {
            readLine = function()
                if d.stop == path and pos > 1 then return end -- Java 讀到一半失敗
                if pos > #s then return nil end
                local e = s:find("\n", pos, true) or #s + 1
                local line = s:sub(pos, e - 1):gsub("\r$", "")
                pos = e + 1
                return line
            end,
            read = function()
                local byte = s:byte(pos)
                pos = pos + 1
                return byte or -1
            end,
            available = function() return #s - pos + 1 end,
            skip = function(_, n) pos = pos + n; return n end,
            transferTo = function(_, out) out:write(s); return #s end,
            close = function() end,
        }
    end
    local function writer(path, _, append)
        if d.writeFails or path == d.block then return nil end
        d.writes[path] = (d.writes[path] or 0) + 1
        if not append or not d.files[path] then d.files[path] = "" end
        return { write = function(_, s)
            if path == d.truncate then s = s:sub(1, d.limit or 4) end
            d.files[path] = d.files[path] .. s
            if d.afterWrite then d.afterWrite(path) end
        end, close = function() end }
    end
    -- compat-4222: Stable 後刪舊 API 替身，保留雙根與回退。
    if not modern then
        getModStorage = nil
        getFileReader, getFileInput, getFileWriter = reader, reader, writer
        function cacheFileExists(path) return d.files[path] ~= nil end
        return d
    end
    getFileReader, getFileInput, getFileWriter, cacheFileExists = nil, nil, nil, nil
    function getCallingModId() return "MinidoracatMiniMapWatchFor42" end
    function getMyDocumentFolder() return "/cache" end
    function fileExists(path)
        local name = path:match("^/cache/mod_storage/minidoracatminimapwatchfor42/(.+)$")
        if name then return d.files[name] ~= nil end
        return d.old[assert(path:match("^/cache/Lua/(.+)$"))] ~= nil
    end
    local store = {}
    function store:exists(path) if not d.unknown then return text(path) ~= nil end end
    function store:reader(path) return reader(path) end
    store.dataInput = store.reader
    function store:writer(path) return writer(path, true, false) end
    store.dataOutput = store.writer
    function store:appender(path) return writer(path, true, true) end
    function getModStorage() return store end
    return d
end

function getTimestampMs() return F.now end
function isClient() return F.mode == "client" end
function isServer() return F.mode == "server" end
function isGamePaused() return F.paused end
function isAdmin() return F.admin == true end
F.steam = false
function getSteamModeActive() return F.steam end -- LuaManager.java:9359-9364
function getItemNameFromFullType(t) return "item:" .. t end
function getText(key, ...)
    local out = key
    for i = 1, select("#", ...) do
        local a = select(i, ...)
        if a == nil then break end
        out = out .. "|" .. tostring(a)
    end
    return out
end
function instanceof(o, cls) return type(o) == "table" and o._class == cls end
local realPrint = print
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
    F.logs[#F.logs + 1] = table.concat(parts, " ")
end
F.print = realPrint

SandboxVars = { MinidoracatWatch = { Enabled = true, MinimapRule = 2, FullHours = 72, DrainOffline = false, DrainPaused = false } }

HaloTextHelper = { addBadText = function(player, text) F.halos[#F.halos + 1] = { player = player, text = text } end }

-- ===== Events =====
F.handlers = {}
Events = setmetatable({}, { __index = function(t, name)
    local ev = {
        Add = function(fn) F.handlers[name] = F.handlers[name] or {}; table.insert(F.handlers[name], fn) end,
        Remove = function(fn)
            local list = F.handlers[name] or {}
            for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end
        end,
    }
    rawset(t, name, ev)
    return ev
end })
function F.fire(name, ...)
    local list = {}
    for i, fn in ipairs(F.handlers[name] or {}) do list[i] = fn end
    for _, fn in ipairs(list) do fn(...) end
end

-- ===== Java 風格清單 =====
function F.javaList(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end, _items = items }
end
-- 可改的清單（ArrayList 的 size／get／contains／remove(物件)）
function F.mutableList(items)
    local L = { _items = items }
    function L:size() return #items end
    function L:get(i) return items[i + 1] end
    function L:contains(o) for _, v in ipairs(items) do if v == o then return true end end return false end
    function L:remove(o) for i, v in ipairs(items) do if v == o then table.remove(items, i); return true end end return false end
    return L
end

-- ===== 物品 =====
local nextId = 1000
local function newId() nextId = nextId + 1; return nextId end

local Item = {}
Item.__index = Item
function Item:getID() return self.id end
function Item:getFullType() return self.fullType end
function Item:hasModData() return self.md ~= nil end
function Item:getModData() self.md = self.md or {}; return self.md end
function Item:getContainer() return self.container end
function Item:getDisplayName() return self.fullType end
function Item:isBroken() return self.broken == true end
function Item:getTex() return "tex:" .. self.fullType end
-- ItemVisual：textureChoice 初值 -1（ItemVisual.java:31）；setTextureChoice 只賦值（:735-740）
local Visual = {}
Visual.__index = Visual
function Visual:getTextureChoice() return self.choice end
function Visual:setTextureChoice(c) self.choice = c end
function Visual:getItemType() return self.fullType end
function F.visual(fullType, choice) return setmetatable({ fullType = fullType, choice = choice or -1 }, Visual) end
function Item:getVisual()
    self.visual = self.visual or F.visual(self.fullType)
    return self.visual
end
-- Battery：UseDelta 是 Java float 0.007f（Lua 讀到 0.007000000216066837）；uses 是整數格
function Item:getUseDelta() return self.useDelta end
function Item:getMaxUses() return math.floor(1 / self.useDelta) end
function Item:getCurrentUses() return self.uses end
function Item:setCurrentUses(n)
    assert(math.type and math.type(n) == "integer" or n == math.floor(n), "setCurrentUses needs an int")
    self.uses = n
end
function Item:getCurrentUsesFloat() return self.uses * self.useDelta end
-- DrainableComboItem.setCurrentUsesFloat：夾 0..1 後 Math.round（四捨五入，DrainableComboItem.java:83-87）
function Item:setCurrentUsesFloat(f)
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    self.uses = math.floor(f / self.useDelta + 0.5)
end
-- 手持遮罩（腳本的 primaryAnimMask／secondaryAnimMask，Item.java:1462-1474）：有才會平常就畫在手上
function Item:getItemReplacementPrimaryHand() return self.maskP end
function Item:getItemReplacementSecondHand() return self.maskS end

F.BATTERY_DELTA = 0.007000000216066837
function F.item(fullType)
    local it = setmetatable({ id = newId(), fullType = fullType, _class = "InventoryItem" }, Item)
    if fullType == "Base.Battery" then
        it.useDelta = F.BATTERY_DELTA
        it.uses = it:getMaxUses() -- 新電池＝getMaxUses（142 格）
    end
    if fullType == "Base.Screwdriver" then it.tags = { Screwdriver = true } end
    return it
end
-- 物品類型不存在時 instanceItem 回 nil（InventoryItemFactory.CreateItem）：測試把類型放進 missingTypes
F.missingTypes = {}
-- 全域 ModData（ModData.java:16-22）
F.globalModData = {}
ModData = { getOrCreate = function(tag)
    F.globalModData[tag] = F.globalModData[tag] or {}
    return F.globalModData[tag]
end, exists = function(tag) return F.globalModData[tag] ~= nil end }
F.RIGHT = "MinidoracatWatch.MapWatch_ValuTech_Right"
F.LEFT = "MinidoracatWatch.MapWatch_ValuTech_Left"
function instanceItem(fullType)
    if F.missingTypes[fullType] then return nil end
    return F.item(fullType)
end
ItemTag = { SCREWDRIVER = "Screwdriver" } -- ItemTag.java:370

-- ===== 容器 =====
local Container = {}
Container.__index = Container
-- Lua 數字進 Java int 參數：小數向 0 截斷、NaN→0、±Inf 夾到 int 範圍（KahluaNumberConverter；
-- 所以「型別是 number」不夠，id 必須先驗整數）。假容器照這個語意查，非整數 id 才會真的命中別件物品。
local function javaInt(n)
    if type(n) ~= "number" then error("expected int, got " .. type(n)) end
    if n ~= n then return 0 end
    if n >= 2147483647 then return 2147483647 end
    if n <= -2147483648 then return -2147483648 end
    return n >= 0 and math.floor(n) or -math.floor(-n)
end
-- AddItem 也收字串（ItemContainer.AddItem(String) 建一件再放進來）
function Container:AddItem(item)
    if type(item) == "string" then item = F.item(item) end
    if item.container then item.container:DoRemoveItem(item) end
    table.insert(self.items, item)
    item.container = self
    return item
end
function Container:DoRemoveItem(item)
    for i = #self.items, 1, -1 do
        if self.items[i] == item then table.remove(self.items, i) end
    end
    item.container = nil
end
function Container:getItemWithID(id)
    for _, it in ipairs(self.items) do if it.id == id then return it end end
    return nil
end
function Container:getItemWithIDRecursiv(id)
    id = javaInt(id)
    for _, it in ipairs(self.items) do
        if it.id == id then return it end
        if it.bag then
            local found = it.bag:getItemWithIDRecursiv(id)
            if found then return found end
        end
    end
    return nil
end
-- containsRecursive(InventoryItem)：同一個物件在這個容器或裡面的背包
function Container:containsRecursive(item) return item ~= nil and self:getItemWithIDRecursiv(item.id) == item end
function Container:getAllTypeRecurse(fullType)
    local out = {}
    local function walk(c)
        for _, it in ipairs(c.items) do
            if it.fullType == fullType then out[#out + 1] = it end
            if it.bag then walk(it.bag) end
        end
    end
    walk(self)
    return F.javaList(out)
end
-- containsTagEvalRecurse(ItemTag, LuaClosure)：ItemContainer.java:1166
function Container:containsTagEvalRecurse(tag, fn)
    local function walk(c)
        for _, it in ipairs(c.items) do
            if it.tags and it.tags[tag] and fn(it) then return true end
            if it.bag and walk(it.bag) then return true end
        end
        return false
    end
    return walk(self)
end
function F.container() return setmetatable({ items = {} }, Container) end
function F.bag(inv)
    local b = F.item("Base.Bag_Schoolbag")
    b.bag = F.container()
    inv:AddItem(b)
    return b.bag
end

-- ===== 玩家 =====
local LOC_ORDER = { leftwrist = 1, rightwrist = 2 }
local Player = {}
Player.__index = Player
function Player:getInventory() return self.inv end
function Player:isDead() return self.dead == true end
function Player:isAsleep() return self.asleep == true end
-- 引擎的動作清單（IsoGameCharacter.characterActions，裡面是 Java 動作）：動作 begin 時放進去
function Player:getCharacterActions()
    local list = self.actions or {}
    return { contains = function(_, a)
        for _, x in ipairs(list) do if x == a then return true end end
        return false
    end }
end
function Player:getModData() return self.md end
function Player:getPlayerNum() return self.pn end
function Player:getUsername() return self.name end
function Player:getOnlineID() return self.onlineId end
-- SteamID 來自連線（GameServer.java:2843-2844）：改名帶不走；no-steam 是 0
function Player:getSteamID() return self.sid or 0 end
function Player:removeFromHands() end
function Player:isTimedActionInstant() return false end
function Player:getX() return self.x or 0 end
function Player:getY() return self.y or 0 end
function Player:resetModelNextFrame() self.resets = (self.resets or 0) + 1 end
-- 遠端玩家畫的是 remotePlayerItemVisuals（IsoPlayer.java:7679-7689）；測試直接放 visual
function Player:getItemVisuals() return F.javaList(self.remoteVisuals or {}) end
function getPlayerByOnlineID(id)
    for _, p in ipairs(F.players) do if p.onlineId == id then return p end end
    return nil
end
function Player:getWornItems()
    local list = {}
    for _, w in ipairs(self.worn) do list[#list + 1] = { getItem = function() return w.item end } end
    return F.javaList(list)
end
-- 測試用：直接穿上（照 WornItems.setItem 的部位排序；同部位覆蓋）
function F.wear(player, item)
    local loc = item.fullType:find("Left") and "leftwrist" or "rightwrist"
    for i = #player.worn, 1, -1 do
        if player.worn[i].loc == loc or player.worn[i].item == item then table.remove(player.worn, i) end
    end
    table.insert(player.worn, { loc = loc, item = item })
    table.sort(player.worn, function(a, b) return LOC_ORDER[a.loc] < LOC_ORDER[b.loc] end)
end
function F.unwear(player, item)
    for i = #player.worn, 1, -1 do if player.worn[i].item == item then table.remove(player.worn, i) end end
end
-- 充電：所在車輛（BaseVehicle.isEngineRunning）與所在格（IsoGridSquare 的 getRoom／haveElectricity／hasGridPower）。
-- 格子只給這三個方法，發電機（{ fuel = n }）藏在 closure 裡：被測程式碰到別的方法就當場報錯，也碰不到燃料。
function Player:getVehicle() return self.vehicle end
function Player:getPrimaryHandItem() return self.primary end
function Player:getSecondaryHandItem() return self.secondary end
function Player:isAiming() return self.aiming == true end
function Player:getTimedActionToRetrigger() return self.retrigger end
function Player:setTimedActionToRetrigger(a) self.retrigger = a end
function Player:getCurrentSquare() return self.square end
function F.vehicle(running)
    return { running = running, isEngineRunning = function(v) return v.running == true end }
end
function F.square(room, generator, grid)
    return { getRoom = function() return room end,
        haveElectricity = function() return generator ~= nil and generator.fuel > 0 end,
        hasGridPower = function() return grid == true end }
end
-- 音效：玩家 emitter 的本機播放（FMODSoundEmitter.java:484-492：名稱沒登記回 0；setVolume :284-298）。
-- 登記的名稱照真的 sound script 讀（script 漏寫、改名就播不出來）。F.sounds 收 { player, name, ref, volume }。
F.sounds, F.soundNames, F.soundRef = {}, {}, 0
do
    local f = assert(io.open(F.MEDIA .. "/../scripts/MinidoracatWatch_sounds.txt", "r"))
    for name in f:read("*a"):gmatch("sound%s+([%w_]+)%s*{") do F.soundNames[name] = true end
    f:close()
end
local Emitter = {}
Emitter.__index = Emitter
function Emitter:playSoundImpl(name, obj)
    if not F.soundNames[name] then return 0 end
    F.soundRef = F.soundRef + 1
    F.sounds[#F.sounds + 1] = { player = self.player, name = name, ref = F.soundRef }
    return F.soundRef
end
function Emitter:setVolume(ref, v)
    for _, s in ipairs(F.sounds) do if s.ref == ref then s.volume = v end end
end
function Emitter:stopSoundLocal(ref)
    for _, s in ipairs(F.sounds) do if s.ref == ref then s.stopped = true end end
end
function Player:getEmitter()
    self.emitter = self.emitter or setmetatable({ player = self }, Emitter)
    return self.emitter
end

-- 負重基數（IsoGameCharacter.maxWeightBase，預設 8；引擎下一次更新才重算 maxWeight）與 sendDamage（伺服器立即推
-- PlayerDamagePacket，LuaManager.java:4320-4326）：測試看基數與推送次數
F.damages = {}
function Player:getMaxWeightBase() return self.maxWeightBase or 8 end
function Player:setMaxWeightBase(v)
    assert(v == math.floor(v), "setMaxWeightBase needs an int")
    self.maxWeightBase = v
end
-- 引擎同步來的負重上限（客戶端讀這個；測試直接設 maxWeight，故意不從基數推，擋「客戶端拿不同步的基數算」）
function Player:getMaxWeight() return self.maxWeight or 12 end
function sendDamage(player)
    if F.mode == "server" then F.damages[#F.damages + 1] = player end
end
-- 角色數值（Stats.get／set，set 夾在 CharacterStat 的範圍：Stats.java、CharacterStat.java:14 耐力 0..1、預設 1）
CharacterStat = { ENDURANCE = "Endurance" }
local Stats = {}
Stats.__index = Stats
function Stats:get(stat) return self.v[stat] or 1 end
function Stats:set(stat, value) self.v[stat] = math.max(0, math.min(1, value)) end
function Player:getStats()
    self.stats = self.stats or setmetatable({ v = {} }, Stats)
    return self.stats
end

F.players = {}
function F.player(name, pn)
    local p = setmetatable({ inv = F.container(), worn = {}, md = {}, pn = pn or 0, name = name or "alice",
        onlineId = #F.players, _class = "IsoPlayer" }, Player)
    F.players[#F.players + 1] = p
    return p
end
function getOnlinePlayers()
    if F.mode ~= "server" then return F.javaList({}) end
    return F.javaList(F.players)
end
function getNumActivePlayers() return F.mode == "server" and 0 or #F.players end
function getSpecificPlayer(pn)
    for _, p in ipairs(F.players) do if p.pn == pn then return p end end
    return nil
end

-- ===== 網路 =====
function syncItemModData(player, item)
    if F.mode == "server" then F.synced[#F.synced + 1] = { player = player, item = item } end
end
function sendAddItemToContainer(c, item) if F.mode == "server" then F.added[#F.added + 1] = item end end
function sendRemoveItemFromContainer(c, item) if F.mode == "server" then F.removed[#F.removed + 1] = item end end
function sendClientCommand(player, module, command, args)
    F.clientCmds[#F.clientCmds + 1] = { player = player, module = module, command = command, args = args }
end
-- 有 player 的多載只送那位玩家；沒有 player 的多載廣播給所有連線（LuaManager.java:8956-8970）
function sendServerCommand(player, module, command, args)
    if type(player) == "string" then
        player, module, command, args = nil, player, module, command
    end
    F.serverCmds[#F.serverCmds + 1] = { player = player, module = module, command = command, args = args,
        broadcast = player == nil }
end

-- ===== 照明（Phase 8）：光源物品、attached、AttachedLocations =====
-- activated 是物品自己的狀態；LightDistance 初值照 script（4）。getFirstType 全名比對、只看主背包（ItemContainer.java:1540）。
function Item:isActivated() return self.activated == true end
function Item:setActivated(on) self.activated = on end
function Item:getLightDistance() return self.lightDistance or 4 end
function Item:setLightDistance(n) self.lightDistance = n end
function Container:getFirstType(t)
    for _, it in ipairs(self.items) do if it.fullType == t then return it end end
    return nil
end
-- setItem 對沒定義的 location 丟例外（AttachedLocationGroup.java:63-71）；MP 客戶端的本機玩家掛東西會送封包（IsoGameCharacter.java:3569-3571）
F.attachedLocs, F.attachPackets, F.attachSent = {}, {}, {}
AttachedLocations = { getGroup = function()
    return { getOrCreateLocation = function(_, id) F.attachedLocs[id] = true end }
end }
function Player:getAttachedItem(loc) return self.attached and self.attached[loc] or nil end
function Player:setAttachedItem(loc, item)
    if not F.attachedLocs[loc] then error("no attached location " .. tostring(loc)) end
    self.attached = self.attached or {}
    self.attached[loc] = item
    if F.mode == "client" then F.attachPackets[#F.attachPackets + 1] = { player = self, loc = loc, item = item } end
end
-- 伺服器的 sendAttachedItem 送範圍內客戶端（LuaManager.java:12394-12401）；其他端是 no-op
function sendAttachedItem(player, loc, item)
    if F.mode == "server" then F.attachSent[#F.attachSent + 1] = { player = player, loc = loc, item = item } end
end

-- ===== 原版穿戴動作（只留 isValid／complete 的形狀；WalkBodyLocations 是走路不打斷的部位表，ISWearClothing.lua:176-213）=====
ISWearClothing = { isValid = function(self) return true end,
    complete = function(self) F.wear(self.character, self.item); return true end, WalkBodyLocations = {} }
ISClothingExtraAction = { isValid = function(self) return true end,
    complete = function(self)
        -- 原版：舊物移除、instanceItem 新物、複製 modData、穿上（ISClothingExtraAction.lua:121-137）
        local p, old = self.character, self.item
        F.unwear(p, old)
        local new = F.item(self.extra)
        if old.md then new.md = {}; for k, v in pairs(old.md) do new.md[k] = v end end
        p.inv:DoRemoveItem(old)
        p.inv:AddItem(new)
        F.wear(p, new)
        return true
    end }
function F.action(cls, character, item, extra)
    return setmetatable({ character = character, item = item, extra = extra }, { __index = cls })
end

-- ===== 部位登錄與部位群組（media/registries.lua 與核心檔載入時用到）=====
-- ItemBodyLocation.register 回登錄物件，這裡用小寫 id 字串代替；原版部位只放核心檔用到的，拼錯的名稱是 nil，
-- 群組方法收到 nil 就 error（實機 BodyLocationGroup.getLocationNotNull 也會丟例外）。
-- 群組記下規則：order＝部位建立順序；alt／hide＝「外衣>部位」集合；exclusive 雙向（BodyLocationGroup.java:68-98）。
ItemBodyLocation = { register = function(id) return id:lower() end }
for _, k in ipairs({ "LEFT_WRIST", "RIGHT_WRIST", "FORE_ARM_LEFT", "FORE_ARM_RIGHT", "SHIRT", "BATH_ROBE", "FULL_ROBE",
    "FULL_SUIT", "FULL_SUIT_HEAD", "FULL_TOP", "JACKET", "JACKET_SUIT", "JACKET_BULKY", "JACKET_HAT_BULKY", "SWEATER",
    "SWEATER_HAT", "BOILERSUIT" }) do
    ItemBodyLocation[k] = "base:" .. k:lower()
end
function F.resetBodyGroup() F.bodyGroup = { order = {}, alt = {}, hide = {}, exclusive = {} } end
F.resetBodyGroup()
local Group = {}
function Group:getOrCreateLocation(id)
    assert(id, "getOrCreateLocation：部位是 nil")
    for _, v in ipairs(F.bodyGroup.order) do if v == id then return end end
    table.insert(F.bodyGroup.order, id)
end
function Group:setAltModel(a, b) assert(a and b, "setAltModel：部位是 nil"); F.bodyGroup.alt[a .. ">" .. b] = true end
function Group:setHideModel(a, b) assert(a and b, "setHideModel：部位是 nil"); F.bodyGroup.hide[a .. ">" .. b] = true end
function Group:setExclusive(a, b)
    assert(a and b, "setExclusive：部位是 nil")
    F.bodyGroup.exclusive[a .. "|" .. b], F.bodyGroup.exclusive[b .. "|" .. a] = true, true
end
BodyLocations = { getGroup = function(name) assert(name == "Human"); return Group end }
dofile(F.MEDIA .. "/../registries.lua")

-- ===== 物品腳本（getScriptManager():FindItem／getItem 的替身）=====
-- 同一個 fullType 回同一個物件（ScriptManager 的物品腳本是單例）；部位照腳本、玩家選項會換（W.setWristCovered）。
-- 測試要的其他欄位用 extra 傳入，只在第一次建立時放；自己替換 getScriptManager 的測試也用它建物件。
local ScriptItem = { __index = { getBodyLocation = function(self) return self.loc end,
    setBodyLocation = function(self, loc) self.loc = loc end,
    getFullName = function(self) return self.fullType end,
    hasTag = function(self, tag) return self.tags ~= nil and self.tags[tag] == true end,
    getUsedInRecipes = function(self) self.usedIn = self.usedIn or F.mutableList({}); return self.usedIn end } }
F.scripts = {}
function F.scriptItem(t, extra)
    local s = F.scripts[t]
    if not s then
        s = setmetatable(extra or {}, ScriptItem)
        s.fullType = t
        s.loc = t:find("_Left", 1, true) and MinidoracatWatchLocations.LEFT or MinidoracatWatchLocations.RIGHT
        F.scripts[t] = s
    end
    return s
end
-- 假 ScriptManager：物品腳本照上面；配方預設一條都沒有，測試用 over 換掉要的方法
function F.scriptManager(over)
    local function find(_, t) if F.missingTypes[t] then return nil end return F.scriptItem(t) end
    local sm = { FindItem = find, getItem = find,
        getCraftRecipe = function() return nil end,
        getAllCraftRecipes = function() return F.javaList({}) end, getAllBuildableRecipes = function() return F.javaList({}) end }
    for k, v in pairs(over or {}) do sm[k] = v end
    return sm
end
function getScriptManager() return F.scriptManager() end

-- ===== 計時動作與佇列 =====
-- 照原版做到看錶測試需要的程度：ISBaseTimedAction.lua（isValid 預設不回值＝無效、begin 建 Java 動作並 StartAction、
-- perform 交棒、stop 清整列）、ISTimedActionQueue.lua:9-17,60-109（空佇列 add 同步 begin、onCompleted 的 current 與
-- 進度回寫、resetQueue）；引擎每幀的動作更新是 F.engineUpdate。Java 動作用一張表代替：started、forceComplete、delta。
ISBaseTimedAction = {}
ISBaseTimedAction.__index = ISBaseTimedAction
function ISBaseTimedAction:derive(name)
    local c = setmetatable({ Type = name }, { __index = self })
    c.__index = c
    return c
end
function ISBaseTimedAction.new(cls, character)
    return setmetatable({ character = character, stopOnWalk = true, stopOnRun = true, stopOnAim = true, maxTime = -1 }, cls)
end
function ISBaseTimedAction:isValidStart() return true end
function ISBaseTimedAction:isValid() end
function ISBaseTimedAction:waitToStart() return false end
function ISBaseTimedAction:isStarted() return self.action ~= nil and self.action:isStarted() end
function ISBaseTimedAction:start() end
function ISBaseTimedAction:update() end
function ISBaseTimedAction:stop() ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue() end
function ISBaseTimedAction:perform()
    F.performed = (F.performed or 0) + 1
    ISTimedActionQueue.getTimedActionQueue(self.character):onCompleted(self)
end
function ISBaseTimedAction:forceComplete() self.action.forceComplete = true end
function ISBaseTimedAction:getJobDelta() return self.action.delta end
function ISBaseTimedAction:setJobDelta(d) self.action.delta = d end
-- stopOnAim／stopOnRun 在建立時讀一次（LuaTimedActionNew.java:38-55）；getTable 回 Lua 動作表
local JavaAction = { isStarted = function(self) return self.started == true end, getTable = function(self) return self.owner end }
JavaAction.__index = JavaAction
function F.javaAction(owner, delta)
    return setmetatable({ owner = owner, delta = delta or 0, stopOnAim = owner.stopOnAim, stopOnRun = owner.stopOnRun }, JavaAction)
end
-- 原版 begin（ISBaseTimedAction.lua:83-89）：不是中斷者就清掉「要接回的動作」。
-- StartAction：引擎清單換成它，有效才開始（IsoGameCharacter.java:5456-5462）
function ISBaseTimedAction:begin()
    if not self.retriggerLastAction then self.character.retrigger = nil end
    self.action = F.javaAction(self)
    self.character.actions = { self.action }
    if self:isValid() == true and self:waitToStart() == false then
        self.action.started = true
        self:start()
    end
end
-- 姿勢：poseCalls 記呼叫順序
local function poseCall(a, what) a.poseCalls = a.poseCalls or {}; a.poseCalls[#a.poseCalls + 1] = what end
function ISBaseTimedAction:setActionAnim(anim) poseCall(self, "anim:" .. tostring(anim)) end
function ISBaseTimedAction:setOverrideHandModels(primary, secondary)
    self.hands = { primary, secondary }
    poseCall(self, "hands")
end
setmetatable(ISWearClothing, { __index = ISBaseTimedAction })
setmetatable(ISClothingExtraAction, { __index = ISBaseTimedAction })
F.queues = {}
local queueObjs = {}
local Queue = {}
Queue.__index = Queue
function Queue:addToQueue(a)
    local count = #self.queue
    table.insert(self.queue, a)
    if count == 0 then
        self.current = a
        a:begin()
    end
end
function Queue:indexOfType(t) -- 找不到回 -1（ISTimedActionQueue.lua:30-37）
    for i, v in ipairs(self.queue) do if v.Type == t then return i end end
    return -1
end
function Queue:removeFromQueue(a)
    for i, v in ipairs(self.queue) do
        if v == a then
            table.remove(self.queue, i)
            return
        end
    end
end
function Queue:resetQueue()
    for i = #self.queue, 1, -1 do self.queue[i] = nil end
    self.current = nil
end
-- 照原版（:60-95）。前半：剛做完的是「做完要接回被打斷動作」的中斷者（開關門）時，把那個動作排回來，而且只有
-- 緊接著的下一個動作免查 isValidStart；後半：下一個動作的進度在 begin 之前讀、begin 之後才寫回 self.current
function Queue:onCompleted(a)
    local cur, p, addedBack = self.current, self.character, false
    if cur and cur.retriggerLastAction and p:getTimedActionToRetrigger() then
        local t = p:getTimedActionToRetrigger():getTable()
        t.relaunchWithDelta, t.fromRelaunch = true, true
        self:addToQueue(t)
        addedBack = true
    end
    if cur and cur.retriggerLastAction then p:setTimedActionToRetrigger(nil) end
    self:removeFromQueue(a)
    self.current = self.queue[1]
    if not self.current then return end
    if not addedBack and not self.current:isValidStart() then return self:resetQueue() end
    local newDelta = 0
    if self.current.action then newDelta = self.current:getJobDelta() end
    self.current:begin()
    if self.current and self.current.relaunchWithDelta and self.current.action then self.current:setJobDelta(newDelta) end
end
ISTimedActionQueue = {
    getTimedActionQueue = function(p)
        F.queues[p] = F.queues[p] or {}
        queueObjs[p] = queueObjs[p] or setmetatable({ character = p }, Queue)
        queueObjs[p].queue = F.queues[p] -- 測試會直接換掉 F.queues[p]
        return queueObjs[p]
    end,
    add = function(a)
        if a.character:isAsleep() then return end
        if a.character.farming then a.stopOnAim = false end -- 原版農作中入列（ISTimedActionQueue.lua:171-173）
        local q = ISTimedActionQueue.getTimedActionQueue(a.character)
        q:addToQueue(a)
        return q
    end,
    -- 原版（ISTimedActionQueue.lua:46-58,236-243）：StopAllActionQueue 對已開始的動作呼叫 stop（它會 resetQueue；
    -- IsoGameCharacter.java:5468-5474），沒開始的不通知 Lua；再 clearQueue，只清佇列、current 留著
    clear = function(p)
        local act = (p.actions or {})[1]
        if act and act.started then act.owner:stop() end
        p.actions = {}
        local q = ISTimedActionQueue.getTimedActionQueue(p).queue
        for i = #q, 1, -1 do q[i] = nil end
    end,
}
-- 引擎一幀：動作更新（IsoGameCharacter.java:9176-9204；Java 的 start 先清 forceComplete 才呼叫 Lua 的 start）
-- 再跑佇列的 tick（第一個動作不在引擎清單＝整列清掉，ISTimedActionQueue.lua:112-125）
function F.engineUpdate(p)
    local act = (p.actions or {})[1]
    -- 步行時玩家輸入先處理：瞄準／跑步中第一個動作是 stopOnAim／stopOnRun 就停掉（IsoPlayer.java:2074-2080,
    -- 2400-2402,2659-2664、IsoGameCharacter.java:5502-5511）；在車上不走這條
    if act and not p.vehicle and ((p.aiming and act.stopOnAim) or (p.running and act.stopOnRun)) then
        if act.started then act.owner:stop() end
        p.actions, act = {}, nil
    end
    if act then
        if p.retrigger == act then p.retrigger = nil end -- IsoGameCharacter.java:9171-9174
        local a = act.owner
        local valid = a:isValid() == true
        if valid and not act.started then
            if a:waitToStart() == false then
                act.started, act.forceComplete = true, nil
                a:start()
            end
        elseif valid and not act.forceComplete then
            a:update()
        end
        if not valid or act.forceComplete then
            if act.forceComplete then
                a:perform()
            elseif act.started then
                a:stop()
            end
            if p.actions[1] == act then p.actions = {} end
            act.forceComplete = nil
        end
    end
    local q = ISTimedActionQueue.getTimedActionQueue(p)
    local first = q.queue[1]
    if first and (p.actions or {})[1] ~= first.action then q:resetQueue() end
end
-- 跑完一位玩家佇列裡的所有動作：isValid 為假＝動作被取消（不 perform）
function F.runActions(p)
    local q = F.queues[p] or {}
    F.queues[p] = {}
    local done = 0
    for _, a in ipairs(q) do
        if a:isValid() then a:perform(); done = done + 1 end
    end
    return done
end

-- ===== require：本 MOD 模組載真檔，原版模組已由上面的假物件代替 =====
local MODULES = {
    MinidoracatWatch = F.MEDIA .. "/shared/MinidoracatWatch.lua",
    MinidoracatWatch_Modules = F.MEDIA .. "/shared/MinidoracatWatch_Modules.lua",
    MinidoracatWatch_Light = F.MEDIA .. "/shared/MinidoracatWatch_Light.lua",
    MinidoracatWatch_Cores = F.MEDIA .. "/shared/MinidoracatWatch_Cores.lua",
    MinidoracatWatch_Action = F.MEDIA .. "/client/MinidoracatWatch_Action.lua",
    MinidoracatWatch_Client = F.MEDIA .. "/client/MinidoracatWatch_Client.lua",
    MinidoracatWatch_Sound = F.MEDIA .. "/client/MinidoracatWatch_Sound.lua",
    MinidoracatWatch_Config = F.MEDIA .. "/server/MinidoracatWatch_Config.lua",
    MinidoracatWatch_Pay = F.MEDIA .. "/shared/MinidoracatWatch_Pay.lua",
    MinidoracatWatch_PayClient = F.MEDIA .. "/client/MinidoracatWatch_PayClient.lua",
    MinidoracatWatch_Economy = F.MEDIA .. "/server/MinidoracatWatch_Economy.lua",
    MinidoracatWatch_Skins = F.MEDIA .. "/client/MinidoracatWatch_Skins.lua",
    MinidoracatWatch_DropData = F.MEDIA .. "/shared/MinidoracatWatch_DropData.lua",
    MinidoracatWatch_Drops = F.MEDIA .. "/server/MinidoracatWatch_Drops.lua",
    MinidoracatWatch_Admin = F.MEDIA .. "/server/MinidoracatWatch_Admin.lua",
    MinidoracatWatch_AdminModel = F.MEDIA .. "/client/MinidoracatWatch_AdminModel.lua",
    MinidoracatWatch_AdminUI = F.MEDIA .. "/client/MinidoracatWatch_AdminUI.lua",
    MinidoracatWatch_Look = F.MEDIA .. "/client/MinidoracatWatch_Look.lua",
}
local loaded = {}
-- 第三方 MOD 的模組：F.required[路徑]＝它 return 的值（PZ 的 require 對已載入的檔回同一份，LuaManager.java:1349-1350）；
-- F.requires[路徑] 記被要了幾次（沒啟用的 MOD 不該去 require，會印 require failed）
F.required, F.requires = {}, {}
function require(name)
    if F.required[name] ~= nil or name:find("/", 1, true) then
        F.requires[name] = (F.requires[name] or 0) + 1
        return F.required[name]
    end
    if loaded[name] then return end
    loaded[name] = true
    if MODULES[name] then dofile(MODULES[name]) end
end
F.activeMods = {}
function getActivatedMods() return { contains = function(_, id) return F.activeMods[id] == true end } end
function F.load(rel) dofile(F.MEDIA .. "/" .. rel) end

-- ===== 家族 UI 框架的替身（面板、Dock、Toast 用到的面）=====
-- 形狀照框架 ARCHITECTURE §3.2／§3.7／§3.10：Button.new 回已 initialise 的元素（_focusKind="button"、自動寬度＝
-- 標題寬＋20、有圖示再加 22）、Window（contentTop、close→onClose、keyboardTargets＝可見的 _focusKind 子元件依閱讀順序）、
-- Theme.create（框架 token＋consumer 自帶 token）、Toast.show／setAvoid。F.draws 計所有繪製、F.texts 收文字、F.icons 收圖示 key。
F.draws, F.texts, F.icons, F.toasts, F.avoid = 0, {}, {}, {}, {}
UIFont = UIFont or { Small = "S", Medium = "M", Code = "C" }
Keyboard = Keyboard or {}
for k, v in pairs({ KEY_LEFT = 203, KEY_RIGHT = 205, KEY_UP = 200, KEY_DOWN = 208, KEY_RETURN = 28, KEY_NUMPADENTER = 156,
    KEY_SPACE = 57, KEY_TAB = 15 }) do Keyboard[k] = Keyboard[k] or v end
function getTexture(path) return "tex:" .. path end
F.layouts = {}
ISLayoutManager = { RegisterWindow = function(name, funcs, target) F.layouts[name] = { funcs = funcs, target = target } end }
-- 原版「穿上」（ISInventoryPaneContextMenu.lua wearItem）：記下最後一次
ISInventoryPaneContextMenu = { wearItem = function(item, pn) F.woreItem = { item = item, pn = pn } end }

local Element = {}
Element.__index = Element
F.Element = Element
local function draw() F.draws = F.draws + 1 end
function Element:drawText(t) draw(); F.texts[#F.texts + 1] = t end
Element.drawTextCentre, Element.drawRect, Element.drawRectBorder, Element.drawTextureScaled = draw, draw, draw, draw
function Element:derive(name) local c = setmetatable({ Type = name }, { __index = self }); c.__index = c; return c end
function Element:new(x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h, visible = true }, self) end
function Element:initialise() end
function Element:setX(v) self.x = v end
function Element:setY(v) self.y = v end
function Element:getX() return self.x end
function Element:getY() return self.y end
function Element:getWidth() return self.width end
function Element:getHeight() return self.height end
function Element:getRight() return self.x + self.width end
function Element:getChildren() return self.children or {} end
function Element:setWidth(v) self.width = v end
function Element:setHeight(v) self.height = v end
function Element:setVisible(v) self.visible = v end
function Element:getIsVisible() return self.visible end
function Element:isMouseOver() return self.mouseOver == true end
function Element:getMouseX() return self.mx or 0 end
function Element:getMouseY() return self.my or 0 end
function Element:getAbsoluteX() return self.x end
function Element:getAbsoluteY() return self.y end
function Element:addChild(c) self.children = self.children or {}; c.parent = self; table.insert(self.children, c) end
function Element:removeChild(c)
    for i, x in ipairs(self.children or {}) do
        if x == c then table.remove(self.children, i); c.parent = nil; return end
    end
end
function Element:update() end
function Element:prerender() end
function Element:render() end
ISUIElement = Element

function F.installUI(rev)
    local Theme = { __index = {} }
    function Theme.__index:fill(el, x, y, w, h, c, shape) draw(); F.fills = F.fills or {}; F.fills[#F.fills + 1] = c end
    Theme.__index.border, Theme.__index.dot = draw, draw
    local TOKENS = { "surface", "surfaceTitle", "well", "border", "text", "textMuted", "textFaint", "textDisabled", "accent",
        "hover", "selected", "errorSurface", "errorText", "onAccent", "titleText", "titleMuted" }
    local Button = Element:derive("FakeUIButton")
    function Button:setTitle(t) if t ~= self.title then self.title = t; self:fit() end end
    function Button:setIcon(i) if i ~= self.icon then self.icon = i; self:fit() end end
    function Button:fit() self.width = #(self.title or "") * 7 + 20 + (self.icon and 22 or 0) end
    function Button:setStyle(s) self.style = s end
    function Button:setEnabled(e) self.enable = e ~= false end
    function Button:isEnabled() return self.enable == true end
    function Button:setActive(a) self.active = a == true end
    function Button:setTooltip(t) self.tooltip = t end
    function Button:forceClick() if self.visible and self.enable then self.onClick(self.target, self) end end
    local Window = Element:derive("FakeUIWindow")
    function Window:contentTop() return 26 end
    function Window:setTitle(t) self.title = t end
    function Window:prerender() draw() end
    function Window:render() draw() end
    function Window:addToUIManager() self.inUI = true; F.lastPanel = self end
    function Window:removeFromUIManager() self.inUI = false end
    function Window:close() self:setVisible(false); if self.onClose then self.onClose(self) end end
    function Window:bringToTop() self.onTop = true end
    function Window:onMouseDown() return true end
    function Window:onMouseUp() return true end
    function Window:keyboardTargets()
        local out = {}
        for _, c in ipairs(self.children or {}) do
            if c._focusKind and c.visible then out[#out + 1] = c end
        end
        table.sort(out, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.x < b.x end)
        return out
    end
    function Window.new(o)
        local w = Element.new(Window, o.x, o.y, o.width, o.height)
        w.title, w.icon, w.theme, w.closable, w.onClose = o.title, o.icon, o.theme, o.closable, o.onClose
        return w
    end
    F.uiButtons = {}
    local UI = { API_MAJOR = 1, API_REVISION = rev or 15,
        CAPABILITIES = { controls = true, window = true, toast = true, toastAvoid = true, dock = true, focus = true },
        Theme = { create = function(o)
            o = o or {}
            local colors = {}
            for _, t in ipairs(TOKENS) do colors[t] = { r = 1, g = 1, b = 1, a = 1 } end
            for k, v in pairs(o.colors or {}) do colors[k] = v end
            return setmetatable({ colors = colors, variant = o.variant, radius = o.radius, opts = o }, Theme)
        end },
        Skin = { fill = draw, border = draw, dot = draw },
        Icons = { draw = function(el, name) draw(); F.icons[#F.icons + 1] = name; return true end },
        Window = Window,
        Button = { new = function(o)
            local b = Element.new(Button, o.x or 0, o.y or 0, 0, 26)
            b.title, b.icon, b.style, b.theme, b.target, b.onClick = o.title or "", o.icon, o.style or "normal", o.theme, o.target, o.onClick
            b.enable, b._focusKind = true, "button"
            b:fit()
            F.uiButtons[#F.uiButtons + 1] = b
            return b
        end },
        Toast = { show = function(o) F.toasts[#F.toasts + 1] = o.message end,
            setAvoid = function(owner, fn) F.avoid[owner] = fn end },
        Dock = { register = function(spec) F.dockSpec = spec; return true end,
            refresh = function() F.dockRefreshes = (F.dockRefreshes or 0) + 1 end },
    }
    if UI.API_REVISION >= 15 then UI.Skin.shapeOf = function() return nil end end
    -- rev 7：Checkbox（onChange(target, checked, box)，非 silent 且值真的變了才回呼）與 Dialog（記下 F.dialog＝opts，
    -- 測試自己呼叫 opts.onResult）
    local Check = Element:derive("FakeUICheckbox")
    function Check:setChecked(v, silent)
        v = v == true
        if v == self.checked then return end
        self.checked = v
        if not silent and self.onChange then self.onChange(self.target, v, self) end
    end
    function Check:getChecked() return self.checked end
    function Check:setEnabled(e) self.enable = e ~= false end
    function Check:setLabel(l) self.label = l end
    function Check:forceClick() if self.visible and self.enable then self:setChecked(not self.checked) end end
    UI.Checkbox = { new = function(o)
        local c = Element.new(Check, o.x or 0, o.y or 0, o.width or (#(o.label or "") * 7 + 40), 20)
        c.label, c.checked, c.theme, c.target, c.onChange, c.tooltip = o.label, o.checked == true, o.theme, o.target, o.onChange,
            o.tooltip
        c.enable, c._focusKind = true, "button"
        c._toggleTheme = o.theme -- 真框架在建構時用這個 theme 組開關顏色（Controls.lua:804），之後改 .theme 不重組
        return c
    end }
    UI.CAPABILITIES.dialog = true
    F.dialog = nil
    UI.Dialog = { show = function(o) F.dialog = o; return {} end }
    -- rev 11：Table（VirtualList＋cell 類別）。替身在 setItems 時把每一列都綁成 cell（真框架只綁看得到的列），
    -- 測試讀 list.cells[i]；click(i) 走滑鼠點列的路徑（先選取再 onSelect）
    if UI.API_REVISION >= 11 then
        UI.CAPABILITIES.table = true
        local List = Element:derive("FakeUITable")
        function List:setItems(items)
            self.items = items
            if self.sel and self.sel > #items then self.sel = nil end
            self.cells = {}
            for i, it in ipairs(items) do
                local c = Element.new(self.cellClass, 0, 0, self.width, self.rowHeight)
                c.list, c.theme, c.entry, c.index = self, self.theme, it, i
                if c.onBind then c:onBind() end
                self.cells[i] = c
            end
        end
        function List:getItems() return self.items end
        function List:setSelectedIndex(i) self.sel = i end
        function List:scrollToIndex(i) self.scrolledTo = i end
        function List:getSelectedIndex() return self.sel end
        function List:getSelectedItem() return self.sel and self.items[self.sel] end
        function List:isSelected(i) return self.sel == i end
        function List:resize(w, h) self.width, self.height = w, h end
        function List:click(i)
            self.sel = i
            if self.onSelect then self.onSelect(self, self.items[i], i) end
        end
        UI.Table = { new = function(o)
            local l = Element.new(List, o.x or 0, o.y or 0, o.width or 100, o.height or 100)
            l.cellClass, l.theme, l.rowHeight, l.onSelect, l.onHighlight = o.cell, o.theme, o.rowHeight, o.onSelect, o.onHighlight
            l.items, l.cells, l.cols, l._focusKind = {}, {}, {}, "list"
            return l
        end, rowBackground = function(cell) draw(); return cell.list:isSelected(cell.index) end }
    end
    -- rev 17：SliderRow（標籤＋滑桿＋數值）；setValue 夾限＋依 step 量化，非 silent 時值真的變了才回呼（同真框架）
    if UI.API_REVISION >= 17 then
        UI.CAPABILITIES.sliderRow = true
        local SliderRow = Element:derive("FakeUISliderRow")
        function SliderRow:getValue() return self.value end
        function SliderRow:setValue(v, silent)
            v = math.max(self.min, math.min(self.max, self.min + math.floor((v - self.min) / self.step + 0.5) * self.step))
            if v == self.value then return end
            self.value = v
            if not silent and self.onChange then self.onChange(self.target, v, self) end
        end
        UI.SliderRow = { new = function(o)
            local r = Element.new(SliderRow, o.x or 0, o.y or 0, o.width or 240, 20)
            r.label, r.tooltip, r.min, r.max, r.step, r.value = o.label, o.tooltip, o.min, o.max, o.step or 1, o.value
            r.format, r.theme, r.target, r.onChange, r._focusKind = o.format, o.theme, o.target, o.onChange, "button"
            return r
        end }
    end
    MinidoracatUI = { v1 = UI }
    return UI
end

-- ===== 斷言 =====
F.failures, F.count = 0, 0
function F.check(ok, label)
    F.count = F.count + 1
    if not ok then
        F.failures = F.failures + 1
        F.print("  FAIL  " .. label)
    end
end
function F.near(a, b, eps) return a ~= nil and b ~= nil and math.abs(a - b) <= (eps or 1e-9) end
function F.finish(name)
    if F.failures > 0 then
        F.print(name .. ": " .. F.failures .. " / " .. F.count .. " FAIL")
        os.exit(1)
    end
    F.print(name .. ": " .. F.count .. " checks OK")
end

return F
