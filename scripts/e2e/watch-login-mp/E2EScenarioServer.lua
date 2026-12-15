if not isServer() then return end
local W = MinidoracatWatchCore
local offline = "WatchE2EOffline"

E2E.serverCommands.watchLogin = function(player, args)
    local name = W.account(player)
    local all = ModData.getOrCreate(W.UNLOCK_TABLE)
    if getSteamModeActive() or name ~= "test" or W.econStatus ~= "READY" or W.slotCardAlso(W.slotById.ext)
        or W.slotMode(W.slotById.ext) ~= "econ" or W.slotMode(W.slotById.adv) ~= "card" or W.slotMode(W.slotById.core) ~= "off" then
        E2E.reply(player, "watchLogin", { ok = false, reason = "requires isolated no-steam test, Economy ready, ext=3 (no cards), adv=2, core=4" })
        return
    end
    if not args.second then
        if all[name] ~= nil or all[offline] ~= nil then
            E2E.reply(player, "watchLogin", { ok = false, reason = "expected fresh test world" })
            return
        end
        all[name] = { n = { adv = true }, s1 = { ext = true }, s2 = { core = true, ext = true },
            sp = { wt1 = true }, sBad = { wt2 = true } }
        all[offline] = { s0 = { ext = true }, s999982 = { missing_addon = true } }
        E2E.reply(player, "watchLogin", { ok = true })
        return
    end
    local row = all[offline]
    local merged = row and row.n and row.n.ext and row.n.missing_addon and row.s0.ext and row.s999982.missing_addon
    local _, renew = W.Econ.validatePurchase(offline, "watch_ext", "rental", 1, { permanent = 0 })
    local _, buy = W.Econ.validatePurchase(name, "watch_ext", "permanent", 1, {})
    E2E.reply(player, "watchLogin", { ok = true, offline = merged == true,
        noCharge = renew == "CARD_UNLOCKED" and buy == "CARD_UNLOCKED" })
end
