-- 只跑在全新的隔離世界。由外部在 PHASE1 DONE 後正常停服存檔，再以相同 run 重啟。
local W = MinidoracatWatchCore
local file = "PZE2EWatchLogin.txt"
local r = getFileReader(file, false)
local second = r and r:readLine() == "1"
if r then r:close() end

E2E.steps({
    { name = second and "verify-login" or "seed-login", timeout = 60000, every = 500, run = function(ctx, player)
        if not ctx.sent then
            ctx.sent = true
            E2E.server("watchLogin", { second = second == true })
        end
        local reply = E2E.replies.watchLogin
        if not reply then return nil end
        if not reply.ok then return false, reply.reason end
        if not second then
            local out = getFileWriter(file, true, false)
            out:write("1")
            out:close()
            E2E.log("PHASE1 DONE")
            return true
        end
        if W.econStatus ~= "READY" or not W.isUnlocked(player, "ext") then return nil end
        E2E.expect(reply.offline, "offline cards merged at startup, original buckets preserved")
        E2E.expect(reply.noCharge, "permanent cards block renewal and purchase")
        E2E.expect(W.slotValid(player, W.slotById.ext) and W.slotValid(player, W.slotById.adv), "old and new cards active")
        E2E.expect(W.isUnlocked(player, "core") and not W.slotValid(player, W.slotById.core), "closed slot stays disabled")
        E2E.expect(not W.isUnlocked(player, "wt1") and not W.isUnlocked(player, "wt2"), "sp and invalid keys stay separate")
        return true
    end },
})
