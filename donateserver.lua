local component = require("component")
local computer = require("computer")
local term = require("term")
local event = require("event")
local keyboard = require("keyboard")

if not component.isAvailable("modem") then
  io.stderr:write("Tier 2 Wireless Card is required!\n")
  return
end

local modem = component.modem
if not modem.isWireless() or 400 > modem.setStrength(400) then
  io.stderr:write("Tier 2 Wireless Card (400 range) is required!\n")
  return
end

local gpu = component.gpu
local MASTER_PORT = 2026
local BANK_PORT = 2030
local DONATE_PORT = 2035

modem.open(MASTER_PORT)
modem.open(BANK_PORT)
modem.open(DONATE_PORT)

local origW, origH = gpu.getResolution()
local w, h = 64, 24
gpu.setResolution(w, h)

-- Официальные цены донатного сервера в долларах ($) (1 алмаз = 10$)
local CATALOG = {
  GOLD   = { title = "VIP GOLD",   price = 20 },
  SHIELD = { title = "SHIELD +1",  price = 50 },
  SHADOW = { title = "SHADOW VIP", price = 120 }
}

local masterAddr = nil
local bankAddr = nil
local pendingPayments = {} -- [reqId] = { buyerAddr, itemCode, price, state = "WAIT_BANK"|"SYNC_MASTER", lastSend = 0 }
local history = {}
local nextReqId = 1

local function drawUI()
  gpu.setBackground(0x121212); gpu.fill(1, 1, w, h, " ")
  gpu.setBackground(0x4A148C); gpu.fill(1, 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 1, "=== DONATE CASSETTE SERVER (PORT 2035 | USD $) ===")
  gpu.set(3, 2, string.format("Master: %s | Bank: %s | Pending: %d",
    masterAddr and "ONLINE" or "SEARCHING",
    bankAddr and "ONLINE" or "SEARCHING",
    #pendingPayments))

  gpu.setBackground(0x263238); gpu.fill(1, 4, w, 1, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 4, "PRICES: VIP GOLD = 20$ | SHIELD +1 = 50$ | SHADOW VIP = 120$")

  for i = 1, 14 do
    local y = 5 + i
    local item = history[i]
    gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
    if item then
      gpu.setForeground(0x00E676)
      gpu.set(3, y, string.format("#%s | NET: %s.. | %s (%d$)", item.id, item.buyer:sub(1, 14), item.item, item.price))
    end
  end

  gpu.setBackground(0x4A148C); gpu.fill(1, h, w, 1, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, h, "[Q] Shutdown Donate Cassette")
end

drawUI()
local lastPing = 0

while true do
  local ev, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = event.pull(0.2)
  local now = computer.uptime()

  if now - lastPing >= 2.5 then
    lastPing = now
    if not masterAddr then modem.broadcast(MASTER_PORT, "PING_MASTER") end
    if not bankAddr then modem.broadcast(BANK_PORT, "BANK_PING") end
  end

  -- Циклическая отправка DONATE_SUCCESS Мастер-серверу до получения DONATE_ACK
  for i = #pendingPayments, 1, -1 do
    local p = pendingPayments[i]
    if p.state == "SYNC_MASTER" and (now - p.lastSend >= 0.5) then
      p.lastSend = now
      if masterAddr then
        modem.send(masterAddr, MASTER_PORT, "DONATE_SUCCESS", p.reqId, p.buyerAddr, p.itemCode)
      else
        modem.broadcast(MASTER_PORT, "DONATE_SUCCESS", p.reqId, p.buyerAddr, p.itemCode)
      end
    end
  end

  if ev == "key_down" and a3 == keyboard.keys.q then
    gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear(); os.exit()

  elseif ev == "modem_message" then
    local sender, port, cmd, arg1, arg2, arg3, arg4, arg5 = a2, a3, a5, a6, a7, a8, a9, a10

    if port == MASTER_PORT then
      if cmd == "server_is_alive" or cmd == "server_m" then
        if not masterAddr then masterAddr = sender; drawUI() end
      elseif cmd == "DONATE_ACK" then
        local ackId = tostring(arg1 or "")
        for i = #pendingPayments, 1, -1 do
          if pendingPayments[i].reqId == ackId then
            local done = table.remove(pendingPayments, i)
            modem.send(done.buyerAddr, DONATE_PORT, "DONATE_GRANTED", done.itemCode)
            table.insert(history, 1, {id = done.reqId, buyer = done.buyerAddr, item = done.itemCode, price = done.price})
            drawUI()
            break
          end
        end
      end

    elseif port == BANK_PORT then
      if cmd == "bank_is_alive" then
        if not bankAddr then bankAddr = sender; drawUI() end
      elseif cmd == "BANK_PAY_OK" then
        local reqId = tostring(arg2 or "")
        for _, p in ipairs(pendingPayments) do
          if p.reqId == reqId and p.state == "WAIT_BANK" then
            p.state = "SYNC_MASTER"
            p.lastSend = 0
            drawUI()
            break
          end
        end
      elseif cmd == "BANK_PAY_FAIL" then
        local errText = tostring(arg1 or "Payment rejected")
        local reqId = tostring(arg2 or "")
        for i = #pendingPayments, 1, -1 do
          if pendingPayments[i].reqId == reqId then
            local failed = table.remove(pendingPayments, i)
            modem.send(failed.buyerAddr, DONATE_PORT, "DONATE_FAIL", errText)
            drawUI()
            break
          end
        end
      end

    elseif port == DONATE_PORT then
      if cmd == "DONATE_PING" then
        modem.send(sender, DONATE_PORT, "server_is_alive")
      elseif cmd == "BUY_DONATE" then
        local code = tostring(arg1 or "")
        local itemInfo = CATALOG[code]
        if not itemInfo then
          modem.send(sender, DONATE_PORT, "DONATE_FAIL", "Unknown donate item!")
        else
          local realPrice = itemInfo.price
          local rId = tostring(nextReqId)
          nextReqId = nextReqId + 1
          table.insert(pendingPayments, {
            reqId = rId,
            buyerAddr = sender,
            itemCode = code,
            price = realPrice,
            state = "WAIT_BANK",
            lastSend = now
          })
          drawUI()
          if bankAddr then
            modem.send(bankAddr, BANK_PORT, "BANK_PAY", arg3, arg4, arg5, realPrice, rId)
          else
            modem.broadcast(BANK_PORT, "BANK_PAY", arg3, arg4, arg5, realPrice, rId)
          end
        end
      end
    end
  end
end
