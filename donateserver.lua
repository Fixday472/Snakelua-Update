local component = require("component")
local computer = require("computer")
local term = require("term")
local event = require("event")
local keyboard = require("keyboard")
local fs = require("filesystem")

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
local DONATE_DB = "/home/donate_records.db"
local PENDING_DB = "/home/donate_pending.db"

modem.open(MASTER_PORT)
modem.open(BANK_PORT)
modem.open(DONATE_PORT)

local origW, origH = gpu.getResolution()
local w, h = 64, 24
gpu.setResolution(w, h)

local CATALOG = {
  GOLD    = { title = "VIP GOLD",   price = 20,  isOnline = true },
  SHIELD  = { title = "SHIELD +1",  price = 50,  isOnline = false },
  SHADOW  = { title = "SHADOW VIP", price = 120, isOnline = true },
  LICENSE = { title = "LICENSE 2M", price = 40,  isOnline = true }
}

local masterAddr = nil
local masterStatus = "OFFLINE"
local bankAddr = nil
local lastBankSeen = 0

local activeGrants = {}
local pendingTasks = {}
local selectedIdx = 1
local nextReqId = 1
local statusBanner = "Donate Terminal Ready."

local function countRealPending()
  local c = 0
  for _, t in ipairs(pendingTasks) do
    if t.state == "SYNC_MASTER" then c = c + 1 end
  end
  return c
end

local function loadRecords()
  activeGrants = {}
  if not fs.exists(DONATE_DB) then return end
  local f = io.open(DONATE_DB, "r")
  if not f then return end
  for line in f:lines() do
    local net, code, src = line:match("^([^|]+)|([^|]+)|([^|]+)$")
    if net and code then
      table.insert(activeGrants, {net = net, code = code, source = src or "PAID"})
    end
  end
  f:close()
end

local function saveRecords()
  local f = io.open(DONATE_DB, "w")
  if not f then return end
  for _, g in ipairs(activeGrants) do
    f:write(string.format("%s|%s|%s\n", g.net, g.code, g.source))
  end
  f:close()
end

local function savePendingTasks()
  local f = io.open(PENDING_DB, "w")
  if not f then return end
  for _, t in ipairs(pendingTasks) do
    if t.state == "SYNC_MASTER" then
      f:write(string.format("%s|%s|%s|%s|%s\n", t.reqId, t.action, t.buyerAddr, t.itemCode, t.source or "PAID"))
    end
  end
  f:close()
end

local function loadPendingTasks()
  pendingTasks = {}
  if not fs.exists(PENDING_DB) then return end
  local f = io.open(PENDING_DB, "r")
  if not f then return end
  local maxId = 0
  for line in f:lines() do
    local rId, act, bAddr, iCode, src = line:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
    if rId and act and bAddr and iCode then
      local numId = tonumber(rId) or 0
      if numId > maxId then maxId = numId end
      table.insert(pendingTasks, {
        reqId = rId,
        action = act,
        buyerAddr = bAddr,
        itemCode = iCode,
        price = 0,
        source = src,
        state = "SYNC_MASTER",
        createdAt = computer.uptime(),
        lastSend = 0,
        warnedSlow = true
      })
    end
  end
  f:close()
  nextReqId = maxId + 1
end

local function addGrantRecord(net, code, source)
  for _, g in ipairs(activeGrants) do
    if g.net == net and g.code == code then
      g.source = source
      saveRecords()
      return
    end
  end
  table.insert(activeGrants, 1, {net = net, code = code, source = source})
  saveRecords()
end

local function removeGrantRecord(net, code)
  for i = #activeGrants, 1, -1 do
    if activeGrants[i].net == net and activeGrants[i].code == code then
      table.remove(activeGrants, i)
    end
  end
  saveRecords()
end

loadRecords()
loadPendingTasks()

local function broadcastShopStatusToClients()
  modem.broadcast(DONATE_PORT, "SHOP_STATUS_UPDATE", masterStatus)
end

local function drawUI()
  gpu.setBackground(0x121212); gpu.fill(1, 1, w, h, " ")
  gpu.setBackground(0x4A148C); gpu.fill(1, 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 1, "=== DONATE ADMIN TERMINAL (PORT 2035 | USD $) ===")
  gpu.set(3, 2, string.format("Master: %-11s | Bank: %-7s | Pending: %d",
    masterStatus,
    bankAddr and "ONLINE" or "OFFLINE",
    countRealPending()))

  gpu.setBackground(0x212121); gpu.fill(1, 3, w, 1, " "); gpu.setForeground(0xFFEB3B)
  gpu.set(3, 3, string.format("GOLD=%d$ | SHIELD=%d$ | SHADOW=%d$ | LIC=%d$",
    CATALOG.GOLD.price, CATALOG.SHIELD.price, CATALOG.SHADOW.price, CATALOG.LICENSE.price))

  gpu.setBackground(0x1B1B1B); gpu.fill(1, 4, w, 1, " "); gpu.setForeground(0x00E5FF)
  gpu.set(3, 4, statusBanner:sub(1, 58))

  gpu.setBackground(0x263238); gpu.fill(1, 6, w, 1, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 6, "NUM   CLIENT NET (SSID)          DONATE ITEM      TYPE")

  local listStartY, listEndY = 7, h - 3
  local maxRows = listEndY - listStartY + 1

  if #activeGrants == 0 then
    gpu.setBackground(0x121212); gpu.setForeground(0x757575)
    gpu.set(17, 12, "No active player donates yet...")
  else
    if selectedIdx > #activeGrants then selectedIdx = #activeGrants end
    if 1 > selectedIdx then selectedIdx = 1 end

    for row = 1, maxRows do
      local y = listStartY + row - 1
      local g = activeGrants[row]
      if g then
        local isSel = (row == selectedIdx)
        gpu.setBackground(isSel and 0x37474F or 0x121212); gpu.fill(1, y, w, 1, " ")
        gpu.setForeground(0xFFFFFF)
        local netShort = g.net:sub(1, 22) .. ".."
        local itemTitle = CATALOG[g.code] and CATALOG[g.code].title or g.code
        gpu.set(1, y, string.format("%s#%-4d %-26s %-16s %s", isSel and "> " or "  ", row, netShort, itemTitle, g.source))
      end
    end
  end

  gpu.setBackground(0x4A148C); gpu.fill(1, h - 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, h - 1, "[UP/DOWN] Select   [G] Give Free Donate   [R] Remove Donate")
  gpu.set(3, h,     "[P] Edit Prices    [Q] Shutdown Donate Server")
end

local function promptGiveFreeDonate()
  local netBuf = ""
  local step = 1
  local selItem = 1
  local itemKeys = {"GOLD", "SHIELD", "SHADOW", "LICENSE"}

  local function render()
    gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
    gpu.fill(6, 4, w - 12, 15, " ")
    gpu.set(8, 5, "=== ВЫДАТЬ ДОНАТ БЕСПЛАТНО (ADMIN) ===")

    gpu.setForeground(step == 1 and 0x00E676 or 0x9E9E9E)
    gpu.set(8, 7, "1. Введите NET (SSID) клиента:")
    gpu.setBackground(0x000000); gpu.fill(8, 8, w - 16, 1, " ")
    gpu.setForeground(0xFFEB3B); gpu.set(9, 8, "> " .. netBuf .. (step == 1 and "_" or ""))

    gpu.setBackground(0x1A237E)
    gpu.setForeground(step == 2 and 0x00E676 or 0x9E9E9E)
    gpu.set(8, 10, "2. Выберите привилегию ([1-4] или [ENTER]):")
    for i, k in ipairs(itemKeys) do
      local isS = (step == 2 and selItem == i)
      gpu.setForeground(isS and 0x00E676 or 0xFFFFFF)
      gpu.set(10, 10 + i, string.format("%s%d. %s (%s)", isS and "> " or "  ", i, CATALOG[k].title, k))
    end

    gpu.setForeground(0xFFEB3B)
    gpu.set(8, 17, "[ENTER] Далее / Выдать   [ESC] Отмена")
  end

  render()
  while true do
    local ev, _, char, code = event.pull("key_down")
    if ev == "key_down" then
      if code == keyboard.keys.escape then return nil, nil
      elseif step == 1 then
        if code == keyboard.keys.back and #netBuf > 0 then netBuf = netBuf:sub(1, -2); render()
        elseif code == keyboard.keys.enter or char == 13 then
          if #netBuf >= 4 then step = 2; render() end
        elseif char and char >= 33 and 126 >= char and 36 >= #netBuf then
          netBuf = netBuf .. string.char(char); render()
        end
      elseif step == 2 then
        if code == keyboard.keys.up then selItem = (selItem > 1) and (selItem - 1) or #itemKeys; render()
        elseif code == keyboard.keys.down then selItem = (#itemKeys > selItem) and (selItem + 1) or 1; render()
        elseif code == keyboard.keys.enter or char == 13 then return netBuf, itemKeys[selItem]
        elseif char and char >= 49 and 52 >= char then return netBuf, itemKeys[char - 48] end
      end
    end
  end
end

local function promptEditPrices()
  local keys = {"GOLD", "SHIELD", "SHADOW", "LICENSE"}
  local sel = 1
  local buf = ""
  local editing = false

  local function render()
    gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
    gpu.fill(8, 5, w - 16, 13, " ")
    gpu.set(10, 6, "=== НАСТРОЙКА ЦЕН ДОНАТОВ (USD $) ===")
    for i, k in ipairs(keys) do
      local isS = (i == sel)
      gpu.setBackground(isS and 0x37474F or 0x1A237E)
      gpu.fill(10, 7 + i, w - 20, 1, " ")
      gpu.setForeground(isS and 0x00E676 or 0xFFFFFF)
      local valTxt = (isS and editing) and (buf .. "_") or (tostring(CATALOG[k].price) .. "$")
      gpu.set(11, 7 + i, string.format("%s%d. %-12s : %s", isS and "> " or "  ", i, CATALOG[k].title, valTxt))
    end
    gpu.setBackground(0x1A237E); gpu.setForeground(0xFFEB3B)
    gpu.set(10, 15, editing and "[0-9] Цена  [ENTER] Сохранить" or "[UP/DOWN] Выбор  [ENTER] Изменить  [ESC] Выход")
  end

  render()
  while true do
    local ev, _, char, code = event.pull("key_down")
    if ev == "key_down" then
      if not editing then
        if code == keyboard.keys.escape or code == keyboard.keys.q then return
        elseif code == keyboard.keys.up then sel = (sel > 1) and (sel - 1) or #keys; render()
        elseif code == keyboard.keys.down then sel = (#keys > sel) and (sel + 1) or 1; render()
        elseif code == keyboard.keys.enter or char == 13 then editing = true; buf = ""; render() end
      else
        if code == keyboard.keys.escape then editing = false; render()
        elseif code == keyboard.keys.back and #buf > 0 then buf = buf:sub(1, -2); render()
        elseif code == keyboard.keys.enter or char == 13 then
          local num = tonumber(buf)
          if num and num > 0 then CATALOG[keys[sel]].price = num end
          editing = false; render()
          elseif char and char >= 48 and 57 >= char and 5 > #buf then
buf = buf .. string.char(char); render()
end
end
end
end
end
modem.broadcast(MASTER_PORT, "DONATE_HELLO")
modem.broadcast(BANK_PORT, "BANK_PING")
drawUI()
local lastBankCheck = 0
while true do
local ev, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = event.pull(0.2)
local now = computer.uptime()
if now - lastBankCheck >= 3.0 then
lastBankCheck = now
modem.broadcast(BANK_PORT, "BANK_PING")
if bankAddr and (now - lastBankSeen > 8.0) then
bankAddr = nil; drawUI()
end
end
for i = #pendingTasks, 1, -1 do
local t = pendingTasks[i]
if t.state == "WAIT_BANK" and (now - t.createdAt >= 6.0) then
table.remove(pendingTasks, i)
statusBanner = "Bank timeout! Request #" .. t.reqId .. " cancelled."
drawUI()
elseif t.state == "SYNC_MASTER" then
if not t.warnedSlow and (now - t.createdAt >= 1.5) then
t.warnedSlow = true
local warnReason = (masterStatus == "ONLINE") and "Master busy with lobbies! Queued in Pending..." or "Master offline/maint! Saved to DB until online..."
modem.send(t.buyerAddr, DONATE_PORT, "DONATE_PENDING_WARN", warnReason, t.itemCode)
savePendingTasks()
statusBanner = "Pending #" .. t.reqId .. " saved to DB (waiting Master)..."
drawUI()
end
if masterAddr and masterStatus == "ONLINE" and (now - t.lastSend >= 0.6) then
t.lastSend = now
local cmdName = (t.action == "REVOKE") and "DONATE_REVOKE" or "DONATE_SUCCESS"
modem.send(masterAddr, MASTER_PORT, cmdName, t.reqId, t.buyerAddr, t.itemCode)
end
end
end
if ev == "key_down" then
local code = a3
if code == keyboard.keys.q then
savePendingTasks()
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear(); os.exit()
elseif code == keyboard.keys.up then
selectedIdx = math.max(1, selectedIdx - 1); drawUI()
elseif code == keyboard.keys.down then
selectedIdx = math.min(#activeGrants, selectedIdx + 1); drawUI()
elseif code == keyboard.keys.p then
promptEditPrices(); drawUI()
elseif code == keyboard.keys.g then
local targetNet, itemCode = promptGiveFreeDonate()
if targetNet and itemCode then
local rId = tostring(nextReqId)
nextReqId = nextReqId + 1
table.insert(pendingTasks, {
reqId = rId,
action = "GRANT",
buyerAddr = targetNet,
itemCode = itemCode,
price = 0,
source = "FREE",
state = "SYNC_MASTER",
createdAt = now,
lastSend = 0,
warnedSlow = false
})
savePendingTasks()
statusBanner = string.format("Granting %s -> %s..", itemCode, targetNet:sub(1, 14))
end
drawUI()
elseif code == keyboard.keys.r and #activeGrants > 0 then
local target = activeGrants[selectedIdx]
if target then
local tNet, tCode = target.net, target.code
removeGrantRecord(tNet, tCode)
local alreadyQueued = false
for _, pt in ipairs(pendingTasks) do
if pt.action == "REVOKE" and pt.buyerAddr == tNet and pt.itemCode == tCode then
alreadyQueued = true
break
end
end
if not alreadyQueued then
local rId = tostring(nextReqId)
nextReqId = nextReqId + 1
table.insert(pendingTasks, {
reqId = rId,
action = "REVOKE",
buyerAddr = tNet,
itemCode = tCode,
state = "SYNC_MASTER",
createdAt = now,
lastSend = now,
warnedSlow = true
})
savePendingTasks()
if masterAddr and masterStatus == "ONLINE" then
modem.send(masterAddr, MASTER_PORT, "DONATE_REVOKE", rId, tNet, tCode)
end
end
statusBanner = string.format("Removed %s from %s..", tCode, tNet:sub(1, 14))
drawUI()
end
end
elseif ev == "modem_message" then
local sender, port, cmd, arg1, arg2, arg3, arg4, arg5 = a2, a3, a5, a6, a7, a8, a9, a10
if port == MASTER_PORT then
if cmd == "MASTER_ONLINE" or cmd == "server_is_alive" or cmd == "server_m" then
local newStatus = (cmd == "server_m") and "MAINTENANCE" or "ONLINE"
local statusChanged = (masterAddr ~= sender) or (masterStatus ~= newStatus)
masterAddr = sender
masterStatus = newStatus
if statusChanged then
if masterStatus == "MAINTENANCE" then
savePendingTasks()
statusBanner = "Master in MAINTENANCE! Online donates locked."
else
statusBanner = "Master ONLINE! Syncing Pending (" .. countRealPending() .. ")..."
for _, t in ipairs(pendingTasks) do t.lastSend = 0 end
end
broadcastShopStatusToClients()
drawUI()
end
elseif cmd == "MASTER_SHUTDOWN" then
masterAddr = nil
masterStatus = "OFFLINE"
savePendingTasks()
statusBanner = "Master OFFLINE! Pending saved to DB. Online donates locked."
broadcastShopStatusToClients()
drawUI()
elseif cmd == "DONATE_ACK" then
local ackId = tostring(arg1 or "")
for i = #pendingTasks, 1, -1 do
if pendingTasks[i].reqId == ackId then
local done = table.remove(pendingTasks, i)
savePendingTasks()
if done.action == "GRANT" then
addGrantRecord(done.buyerAddr, done.itemCode, done.source or "PAID")
modem.send(done.buyerAddr, DONATE_PORT, "DONATE_GRANTED", done.itemCode)
statusBanner = string.format("Confirmed GRANT %s -> %s..", done.itemCode, done.buyerAddr:sub(1, 14))
elseif done.action == "REVOKE" then
removeGrantRecord(done.buyerAddr, done.itemCode)
modem.send(done.buyerAddr, DONATE_PORT, "DONATE_REVOKED", done.itemCode)
statusBanner = string.format("Confirmed REVOKE %s <- %s..", done.itemCode, done.buyerAddr:sub(1, 14))
end
drawUI()
break
end
end
end
elseif port == BANK_PORT then
if cmd == "bank_is_alive" then
lastBankSeen = now
if bankAddr ~= sender then
bankAddr = sender
drawUI()
end
elseif cmd == "BANK_PAY_OK" then
local reqId = tostring(arg2 or "")
for idx, t in ipairs(pendingTasks) do
if t.reqId == reqId and t.state == "WAIT_BANK" then
if t.itemCode == "SHIELD" then
table.remove(pendingTasks, idx)
addGrantRecord(t.buyerAddr, "SHIELD", "PAID")
modem.send(t.buyerAddr, DONATE_PORT, "DONATE_GRANTED", "SHIELD")
statusBanner = "Shield granted (Offline-only item)!"
else
t.state = "SYNC_MASTER"
t.createdAt = now
t.lastSend = 0
savePendingTasks()
statusBanner = "Bank Paid! Syncing with Master (Pending: " .. countRealPending() .. ")"
end
drawUI()
break
end
end
elseif cmd == "BANK_PAY_FAIL" then
local errText = tostring(arg1 or "Payment rejected")
local reqId = tostring(arg2 or "")
for i = #pendingTasks, 1, -1 do
if pendingTasks[i].reqId == reqId then
local failed = table.remove(pendingTasks, i)
modem.send(failed.buyerAddr, DONATE_PORT, "DONATE_FAIL", errText)
statusBanner = "Payment Failed: " .. errText
drawUI()
break
end
end
end
elseif port == DONATE_PORT then
if cmd == "DONATE_PING" then
modem.send(sender, DONATE_PORT, "server_is_alive", masterStatus, CATALOG.LICENSE.price)
elseif cmd == "BUY_DONATE" then
local code = tostring(arg1 or "")
local itemInfo = CATALOG[code]
if not itemInfo then
modem.send(sender, DONATE_PORT, "DONATE_FAIL", "Unknown donate item!")
elseif itemInfo.isOnline and masterStatus ~= "ONLINE" then
modem.send(sender, DONATE_PORT, "DONATE_FAIL", "Master is " .. masterStatus .. "! Only Shield available.")
elseif not bankAddr then
modem.send(sender, DONATE_PORT, "DONATE_FAIL", "Bank Server is offline!")
else
local realPrice = itemInfo.price
local rId = tostring(nextReqId)
nextReqId = nextReqId + 1
table.insert(pendingTasks, {
reqId = rId,
action = "GRANT",
buyerAddr = sender,
itemCode = code,
price = realPrice,
source = "PAID",
state = "WAIT_BANK",
createdAt = now,
lastSend = now,
warnedSlow = false
})
statusBanner = string.format("Checking Bank for %s (%d$)...", code, realPrice)
drawUI()
modem.send(bankAddr, BANK_PORT, "BANK_PAY", arg3, arg4, arg5, realPrice, rId)
end
end
end
end
end
