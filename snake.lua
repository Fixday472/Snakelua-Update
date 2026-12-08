-- game for opencomputers!!!!!
local component = require("component")
local computer = require("computer")
local term = require("term")
local event = require("event")
local keyboard = require("keyboard")
local fs = require("filesystem")
local process = require("process")

if not component.isAvailable("gpu") then
  io.stderr:write("GPU component is required!\n")
  return
end

local gpu = component.gpu

if 8 > gpu.maxDepth() then
  io.stderr:write("Tier 3 GPU and Tier 3 Screen are required to run this game!\n")
  return
end

local script_path = process.info().path or os.getenv("_") or "/home/snake.lua"
local current_drive = fs.get(script_path).address
local system_drive = fs.get("/").address

local HWID = tostring(computer.address() or "0000"):sub(1, 12) .. ":" .. tostring(system_drive or "0000"):sub(1, 12)

-- Anti-Pirate System
if current_drive ~= system_drive then
  gpu.setBackground(0x000000)
  gpu.setForeground(0xAAAAAA)
  term.clear()
  print("MS-DOS Version 6.22")
  print("Copyright (C) 1981-1994 Microsoft Corp.")
  print("")
  io.stderr:write("FATAL ERROR:\n")
  io.stderr:write("DATA IN FLOPPY DISK SECTOR CORRUPTED OR NO EXIST\n")
  os.exit()
end

local origW, origH = gpu.getResolution()
local width, height = 50, 20
gpu.setResolution(width, height)

-- ==========================================
-- ВЕРСИЯ И ССЫЛКА НА GITHUB
-- ==========================================
local VERSION = "4.2"
local GITHUB_URL = "https://raw.githubusercontent.com/Fixday472/Snakelua-Update/refs/heads/main/snake.lua"
local isUpdateExist = false
local netStatus = nil

-- ==========================================
-- ДОНАТЫ И СКИНЫ (GOLD / SHIELD / SHADOW)
-- ==========================================
local VIP_FILE = "/home/snake_vip.db"
local vipData = { goldSkin = false, startShield = false, shadowSkin = false, activeSkin = "DEFAULT" }

local function loadVipData()
  if not fs.exists(VIP_FILE) then return end
  local f = io.open(VIP_FILE, "r")
  if not f then return end
  local raw = f:read("*a") or ""
  f:close()
  vipData.goldSkin = raw:find("GOLD=1") ~= nil
  vipData.startShield = raw:find("SHIELD=1") ~= nil
  vipData.shadowSkin = raw:find("SHADOW=1") ~= nil
  local sk = raw:match("SKIN=([A-Z]+)")
  if sk then vipData.activeSkin = sk end
end

local function saveVipData()
  local f = io.open(VIP_FILE, "w")
  if not f then return end
  f:write(string.format("GOLD=%d;SHIELD=%d;SHADOW=%d;SKIN=%s",
    vipData.goldSkin and 1 or 0,
    vipData.startShield and 1 or 0,
    vipData.shadowSkin and 1 or 0,
    vipData.activeSkin))
  f:close()
end

local function applyDonateCode(code)
  if code == "GOLD" then
    vipData.goldSkin = true
    vipData.activeSkin = "GOLD"
  elseif code == "SHIELD" then
    vipData.startShield = true
  elseif code == "SHADOW" then
    vipData.shadowSkin = true
    vipData.activeSkin = "SHADOW"
  end
  saveVipData()
end

local function revokeDonateCode(code)
  if code == "GOLD" then
    vipData.goldSkin = false
    if vipData.activeSkin == "GOLD" then vipData.activeSkin = "DEFAULT" end
  elseif code == "SHIELD" then
    vipData.startShield = false
  elseif code == "SHADOW" then
    vipData.shadowSkin = false
    if vipData.activeSkin == "SHADOW" then vipData.activeSkin = "DEFAULT" end
  end
  saveVipData()
end

local function syncDonatesFromServerList(listStr)
  if listStr == nil then return end
  vipData.goldSkin = false
  vipData.startShield = false
  vipData.shadowSkin = false
  for code in tostring(listStr):gmatch("([^,]+)") do
    if code == "GOLD" then vipData.goldSkin = true
    elseif code == "SHIELD" then vipData.startShield = true
    elseif code == "SHADOW" then vipData.shadowSkin = true end
  end
  if vipData.activeSkin == "GOLD" and not vipData.goldSkin then vipData.activeSkin = "DEFAULT" end
  if vipData.activeSkin == "SHADOW" and not vipData.shadowSkin then vipData.activeSkin = "DEFAULT" end
  if vipData.activeSkin == "DEFAULT" then
    if vipData.shadowSkin then vipData.activeSkin = "SHADOW"
    elseif vipData.goldSkin then vipData.activeSkin = "GOLD" end
  end
  saveVipData()
end

local function drawStyledSnake(snakeTable, defaultColor, skinName)
  for idx, p in ipairs(snakeTable) do
    if skinName == "GOLD" then
      gpu.setForeground(0xFFD700)
    elseif skinName == "SHADOW" then
      gpu.setForeground((idx % 2 == 1) and 0x1A1A1A or 0x9C27B0)
    else
      gpu.setForeground(defaultColor)
    end
    gpu.set(p.x, p.y, "■")
  end
end

loadVipData()

local function checkGitHubUpdate()
  if not component.isAvailable("internet") then
    isUpdateExist = false
    netStatus = "Internet Card Not Found"
    return
  end

  local inet = component.internet
  local noCacheUrl = GITHUB_URL .. "?t=" .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999))
  local okReq, req = pcall(inet.request, noCacheUrl)
  if not okReq or not req then
    isUpdateExist = false
    netStatus = "No Internet Connection"
    return
  end

  local deadline = computer.uptime() + 8.0
  local connected = false
  while deadline > computer.uptime() do
    local okFin, res, err = pcall(req.finishConnect)
    if not okFin or (res == nil and err) then
      local s = tostring(res or err or "")
      if s:find("404") or s:find("FileNotFound") then
        isUpdateExist = false
        netStatus = "404 not found"
      else
        isUpdateExist = false
        netStatus = "No Internet Connection"
      end
      pcall(req.close)
      return
    end
    if res == true then
      connected = true
      break
    end
    os.sleep(0.05)
  end

  if not connected then
    pcall(req.close)
    isUpdateExist = false
    netStatus = "No Internet Connection"
    return
  end

  local okResp, code = pcall(req.response)
  if okResp and tonumber(code) == 404 then
    pcall(req.close)
    isUpdateExist = false
    netStatus = "404 not found"
    return
  end

  if not okResp or tonumber(code) ~= 200 then
    pcall(req.close)
    isUpdateExist = false
    netStatus = "No Internet Connection"
    return
  end

  local chunks = {}
  while true do
    local data = req.read(4096)
    if not data then break end
    table.insert(chunks, data)
  end
  pcall(req.close)

  local remoteCode = table.concat(chunks)
  if 100 > #remoteCode then
    isUpdateExist = false
    netStatus = "404 not found"
    return
  end

  local f = io.open(script_path, "r") or io.open("/home/snake.lua", "r")
  if not f then
    isUpdateExist = false
    return
  end
  local localCode = f:read("*a")
  f:close()

  local remoteVer = remoteCode:match('local VERSION%s*=%s*"([^"]+)"')
  isUpdateExist = (localCode:gsub("\r\n", "\n") ~= remoteCode:gsub("\r\n", "\n")) or (remoteVer ~= nil and remoteVer ~= VERSION)
end

checkGitHubUpdate()

local function drawArena(borderColor)
  term.clear()
  gpu.setBackground(0x2E7D32)
  gpu.fill(1, 1, width, height, " ")
  gpu.setBackground(borderColor or 0x1B5E20)
  gpu.setForeground(0xFFFFFF)
  gpu.fill(1, 1, width, 1, "═")
  gpu.fill(1, height, width, 1, "═")
  gpu.fill(1, 1, 1, height, "║")
  gpu.fill(width, 1, 1, height, "║")
end

local function exitGame(msg, color)
  gpu.setBackground(0x000000)
  gpu.setForeground(color or 0xFFFFFF)
  gpu.setResolution(origW, origH)
  term.clear()
  print(msg)
  os.exit()
end

local function exitHwidError()
  gpu.setBackground(0x000000)
  gpu.setForeground(0xFF5252)
  gpu.setResolution(origW, origH)
  term.clear()
  io.stderr:write("ipconfig 4443456 H F\n")
  io.stderr:write("FATAL NETWORK ADAPTER ERROR: 0x004443456\n")
  io.stderr:write("Hardware socket initialization failed (H-F)\n")
  os.exit()
end

local function formatBanText(val)
  if tostring(val) == "UNLIMITED" then return "UNLIMITED / Permanent" end
  return tostring(val or 2) .. " game days"
end

-- ==========================================
-- ОПЛАТА БАНКОВСКОЙ КАРТОЙ (ДОНАТ И ЛИЦЕНЗИЯ)
-- ==========================================
local function promptCardPayment(modem, donateAddr, DONATE_PORT, MASTER_PORT, BANK_PORT, itemObj)
  gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
  gpu.setForeground(0xFFEB3B)
  gpu.set(11, 10, "Checking Bank Server status...")
  modem.broadcast(BANK_PORT, "BANK_PING")

  local bankAlive, bDead = false, computer.uptime() + 3.5
  while bDead > computer.uptime() do
    local ev, _, _, port, _, cmd = event.pull(0.4, "modem_message")
    if ev and port == BANK_PORT and cmd == "bank_is_alive" then
      bankAlive = true; break
    end
  end

  if not bankAlive then
    gpu.setForeground(0xFF5252); gpu.fill(1, 1, width, height, " ")
    gpu.set(9, 9, "Bank Server is OFFLINE!")
    gpu.set(7, 11, "Ввод данных карты недоступен")
    os.sleep(2.2)
    return false, nil
  end

  local step = 1
  local bufNum, bufExp, bufCvc = "", "", ""
  local statusMsg = nil
  local payDeadline = 0

  local function render()
    gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
    gpu.setBackground(0x4A148C); gpu.fill(1, 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
    gpu.set(9, 1, "=== ОПЛАТА БАНКОВСКОЙ КАРТОЙ ===")
    gpu.set(7, 2, string.format("Товар: %s | Цена: %d$", itemObj.title, itemObj.price))

    gpu.setBackground(0x121212)
    gpu.setForeground(step == 1 and 0x00E676 or 0x9E9E9E)
    gpu.set(4, 4, "1. Номер карты (16 цифр):")
    gpu.setBackground(0x000000); gpu.fill(4, 5, width - 6, 1, " ")
    gpu.setForeground(0xFFEB3B); gpu.set(5, 5, "> " .. bufNum .. (step == 1 and "_" or ""))

    gpu.setBackground(0x121212)
    gpu.setForeground(step == 2 and 0x00E676 or 0x9E9E9E)
    gpu.set(4, 7, "2. Срок действия (День окончания):")
    gpu.setBackground(0x000000); gpu.fill(4, 8, width - 6, 1, " ")
    gpu.setForeground(0xFFEB3B); gpu.set(5, 8, "> " .. bufExp .. (step == 2 and "_" or ""))

    gpu.setBackground(0x121212)
    gpu.setForeground(step == 3 and 0x00E676 or 0x9E9E9E)
    gpu.set(4, 10, "3. CVC-код (3 цифры на обороте):")
    gpu.setBackground(0x000000); gpu.fill(4, 11, width - 6, 1, " ")
    gpu.setForeground(0xFFEB3B); gpu.set(5, 11, "> " .. bufCvc .. (step == 3 and "_" or ""))
gpu.setBackground(0x121212); gpu.setForeground(0xFFFFFF)
gpu.set(4, 14, "[ENTER] Далее / Оплатить   [ESC] Отмена")
if statusMsg then
gpu.setForeground(step == 4 and 0x00E5FF or 0xFF5252)
gpu.set(4, 17, statusMsg:sub(1, 44))
end
end
render()
while true do
local ev, _, a1, a2, _, cmd, p1, p2 = event.pull(0.25)
local now = computer.uptime()
if step == 4 and now > payDeadline then
step = 1
statusMsg = "Таймаут ответа от банка/сервера!"
render()
end
if ev == "modem_message" then
if a2 == DONATE_PORT and a1 == donateAddr then
if cmd == "DONATE_GRANTED" then
if (p1 or itemObj.code) ~= "LICENSE" then applyDonateCode(p1 or itemObj.code) end
return true, "Успешно куплено: " .. itemObj.title .. "!"
elseif cmd == "DONATE_PENDING_WARN" then
if (p2 or itemObj.code) ~= "LICENSE" then applyDonateCode(p2 or itemObj.code) end
return true, "Оплачено! Сервер занят (Pending)"
elseif cmd == "DONATE_FAIL" then
step = 1
statusMsg = tostring(p1 or "Оплата отклонена банком!")
render()
end
elseif a2 == MASTER_PORT then
if cmd == "APPLY_DONATE" then
applyDonateCode(p1 or itemObj.code)
syncDonatesFromServerList(p2)
return true, "Успешно куплено: " .. itemObj.title .. "!"
elseif cmd == "LICENSE_UPDATED" and itemObj.code == "LICENSE" then
return true, "Лицензия активирована на 60 дней!"
end
end
elseif ev == "key_down" and step ~= 4 then
if a2 == keyboard.keys.escape then
return false, nil
elseif a2 == keyboard.keys.back then
if step == 1 and #bufNum > 0 then bufNum = bufNum:sub(1, -2)
elseif step == 2 and #bufExp > 0 then bufExp = bufExp:sub(1, -2)
elseif step == 3 and #bufCvc > 0 then bufCvc = bufCvc:sub(1, -2) end
render()
elseif a2 == keyboard.keys.enter or a1 == 13 then
if step == 1 then
local clean = bufNum:gsub("%s+", "")
if #clean == 16 then step = 2; statusMsg = nil else statusMsg = "Введите ровно 16 цифр карты!" end
render()
elseif step == 2 then
if #bufExp > 0 then step = 3; statusMsg = nil else statusMsg = "Введите день окончания карты!" end
render()
elseif step == 3 then
if #bufCvc == 3 then
step = 4
payDeadline = now + 8.0
statusMsg = "Связь с банком и мастером..."
render()
modem.send(donateAddr, DONATE_PORT, "BUY_DONATE", itemObj.code, itemObj.price, bufNum:gsub("%s+", ""), bufExp, bufCvc)
else
statusMsg = "Введите 3 цифры CVC!"
render()
end
end
elseif a1 and ((a1 >= 48 and 57 >= a1) or a1 == 32) then
local ch = string.char(a1)
if step == 1 and 19 > #bufNum then bufNum = bufNum .. ch
elseif step == 2 and 6 > #bufExp and a1 ~= 32 then bufExp = bufExp .. ch
elseif step == 3 and 3 > #bufCvc and a1 ~= 32 then bufCvc = bufCvc .. ch end
render()
end
end
end
end
-- ==========================================
-- МАГАЗИН ДОНАТОВ
-- ==========================================
local function openDonateShop()
if not component.isAvailable("modem") then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(8, 10, "Wireless Card is required!"); os.sleep(2); return
end
local modem = component.modem
if not modem.isWireless() or 400 > modem.setStrength(400) then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(7, 10, "Tier 2 Wireless Card is required!"); os.sleep(2); return
end
local MASTER_PORT = 2026
local BANK_PORT = 2030
local DONATE_PORT = 2035
modem.open(MASTER_PORT)
modem.open(BANK_PORT)
modem.open(DONATE_PORT)
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); term.clear()
gpu.set(11, 10, "Connecting to Donate Server...")
modem.broadcast(DONATE_PORT, "DONATE_PING")
modem.broadcast(MASTER_PORT, "SYNC_MY_DONATES", HWID)
local donateAddr, masterShopStatus, dl = nil, "OFFLINE", computer.uptime() + 4.5
while dl > computer.uptime() do
local ev, _, sender, port, _, cmd, p1 = event.pull(0.5, "modem_message")
if ev then
if port == DONATE_PORT and cmd == "server_is_alive" then
donateAddr = sender
masterShopStatus = tostring(p1 or "OFFLINE")
break
elseif port == MASTER_PORT and cmd == "DONATE_LIST" then
syncDonatesFromServerList(p1)
end
end
end
if not donateAddr then
gpu.setForeground(0xFF5252); term.clear()
gpu.set(12, 10, "Donate Server offline!"); os.sleep(2); return
end
local cards = {
{
code = "GOLD",
title = "VIP GOLD",
price = 20,
isOnline = true,
color = 0xFFD700,
desc1 = "Золотой",
desc2 = "цвет",
desc3 = "твоей",
desc4 = "змейки",
owned = function() return vipData.goldSkin end
},
{
code = "SHIELD",
title = "SHIELD +1",
price = 50,
isOnline = false,
color = 0x00E5FF,
desc1 = "+1 щит",
desc2 = "на старте",
desc3 = "в оффлайн",
desc4 = "режимах",
owned = function() return vipData.startShield end
},
{
code = "SHADOW",
title = "NEON VIP",
price = 120,
isOnline = true,
color = 0x9C27B0,
desc1 = "Тёмный и",
desc2 = "фиолетовый",
desc3 = "сегменты",
desc4 = "змейки",
owned = function() return vipData.shadowSkin end
}
}
local selected = 1
local bannerMsg = nil
local function renderShop()
gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x4A148C); gpu.fill(1, 1, width, 1, " "); gpu.setForeground(0xFFFFFF)
gpu.set(13, 1, "=== DONATE SHOP (1 DIA = 10$) ===")
local boxW = 14
local boxH = 12
local startY = 3
local positions = {3, 19, 35}
for i, item in ipairs(cards) do
local bx = positions[i]
local isSel = (i == selected)
local isOwned = item.owned()
local isLocked = (item.isOnline and masterShopStatus ~= "ONLINE" and not isOwned)
if isLocked then
gpu.setBackground(isSel and 0xB71C1C or 0x4E342E)
else
gpu.setBackground(isSel and 0x00E676 or 0x37474F)
end
gpu.fill(bx, startY, boxW, boxH, " ")
gpu.setBackground(isSel and 0x263238 or 0x1C1C1C)
gpu.fill(bx + 1, startY + 1, boxW - 2, boxH - 2, " ")
gpu.setForeground(isLocked and 0x9E9E9E or item.color)
gpu.set(bx + 2, startY + 1, item.title)
gpu.setForeground(isLocked and 0x757575 or 0xFFFFFF)
gpu.set(bx + 2, startY + 3, item.desc1)
gpu.set(bx + 2, startY + 4, item.desc2)
gpu.set(bx + 2, startY + 5, item.desc3)
gpu.set(bx + 2, startY + 6, item.desc4)
if isOwned then
gpu.setForeground(0x00E676)
gpu.set(bx + 2, startY + 9, "[КУПЛЕНО]")
elseif isLocked then
gpu.setForeground(0xFF5252)
gpu.set(bx + 2, startY + 9, "[ЗАБЛОК.]")
else
gpu.setForeground(0xFFEB3B)
gpu.set(bx + 4, startY + 9, string.format("%d$", item.price))
end
end
gpu.setBackground(0x121212)
gpu.setForeground(0x00E5FF)
gpu.set(3, 16, "[S] Скин: " .. vipData.activeSkin .. " | Master: " .. masterShopStatus)
if bannerMsg then
gpu.setForeground(0xFFEB3B)
gpu.set(3, 17, bannerMsg:sub(1, 44))
elseif masterShopStatus ~= "ONLINE" then
gpu.setForeground(0xFF5252)
gpu.set(3, 17, "Master оффлайн/техработы: доступен только Щит!")
end
gpu.setBackground(0x212121); gpu.fill(1, height - 1, width, 2, " ")
gpu.setForeground(0xFFFFFF)
gpu.set(3, height - 1, "[A / D] Выбор карточки   [ENTER] Купить")
gpu.set(3, height,     "[S] Сменить скин         [Q] Назад в меню")
end
renderShop()
while true do
local ev, _, a1, a2, _, cmd, p1, p2 = event.pull(0.25)
if ev == "modem_message" then
if a2 == DONATE_PORT and cmd == "SHOP_STATUS_UPDATE" then
masterShopStatus = tostring(p1 or "OFFLINE")
renderShop()
elseif a2 == MASTER_PORT then
if cmd == "APPLY_DONATE" then
applyDonateCode(p1)
syncDonatesFromServerList(p2)
bannerMsg = "Привилегия активирована!"
renderShop()
elseif cmd == "REVOKE_DONATE" then
revokeDonateCode(p1)
syncDonatesFromServerList(p2)
bannerMsg = "Привилегия снята администратором!"
renderShop()
elseif cmd == "DONATE_LIST" then
syncDonatesFromServerList(p1)
renderShop()
end
end
elseif ev == "key_down" then
if a2 == keyboard.keys.q or a1 == 113 then
return
elseif a2 == keyboard.keys.a or a1 == 97 or a2 == keyboard.keys.left then
selected = (selected > 1) and (selected - 1) or #cards
bannerMsg = nil
renderShop()
elseif a2 == keyboard.keys.d or a1 == 100 or a2 == keyboard.keys.right then
selected = (#cards > selected) and (selected + 1) or 1
bannerMsg = nil
renderShop()
elseif a2 == keyboard.keys.s or a1 == 115 then
if vipData.activeSkin == "DEFAULT" and vipData.goldSkin then vipData.activeSkin = "GOLD"
elseif (vipData.activeSkin == "DEFAULT" or vipData.activeSkin == "GOLD") and vipData.shadowSkin then vipData.activeSkin = "SHADOW"
else vipData.activeSkin = "DEFAULT" end
saveVipData()
renderShop()
elseif a2 == keyboard.keys.enter or a1 == 13 then
local chosen = cards[selected]
if chosen.owned() then
if chosen.code == "GOLD" then vipData.activeSkin = "GOLD"; saveVipData(); bannerMsg = "Надет скин: VIP GOLD"
elseif chosen.code == "SHADOW" then vipData.activeSkin = "SHADOW"; saveVipData(); bannerMsg = "Надет скин: NEON VIP (Shadow)"
else bannerMsg = "Стартовый щит уже активен!" end
renderShop()
elseif chosen.isOnline and masterShopStatus ~= "ONLINE" then
bannerMsg = "Master " .. masterShopStatus .. "! Доступен только Щит"
renderShop()
else
local ok, resMsg = promptCardPayment(modem, donateAddr, DONATE_PORT, MASTER_PORT, BANK_PORT, chosen)
if ok and resMsg then
bannerMsg = resMsg
end
renderShop()
end
end
end
end
end
-- ==========================================
-- ЭКРАН БАНА С ПОДАЧЕЙ АПЕЛЛЯЦИИ [A]
-- ==========================================
local function showBanAndAppealScreen(modem, masterAddr, PORT, banDays, isAnticheat)
local writingAppeal = false
local appealText = ""
local statusMsg = nil
local appealSent = false
local sending = false
local lastSendAttempt = 0
local function render()
gpu.setBackground(0x121212)
gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0xB71C1C)
gpu.fill(1, 1, width, 2, " ")
gpu.setForeground(0xFFFFFF)
gpu.set(14, 1, "=== ВЫ ЗАБАНЕНЫ ===")
gpu.set(6, 2, "Срок: " .. formatBanText(banDays))
gpu.setBackground(0x121212)
gpu.setForeground(0xFF8A80)
if isAnticheat then
gpu.set(4, 4, "Причина: System Noticed Exploit Active")
else
gpu.set(4, 4, "Причина: Блокировка администрацией")
end
gpu.setForeground(0x9E9E9E)
gpu.set(4, 5, "Ваш SSID: " .. modem.address:sub(1, 26) .. "..")
if not writingAppeal then
gpu.setForeground(0x00E676)
gpu.set(4, 9, "[A] Написать апелляцию на разбан")
gpu.setForeground(0xFFFFFF)
gpu.set(4, 11, "[Q] Выйти из игры")
if statusMsg then
gpu.setForeground(0xFFEB3B)
gpu.set(4, 14, statusMsg)
end
else
gpu.setForeground(0xFFFFFF)
gpu.set(4, 7, string.format("Текст апелляции (%d/200 символов):", #appealText))
gpu.setBackground(0x000000)
gpu.fill(4, 9, width - 6, 4, " ")
gpu.setForeground(0xFFEB3B)
local lineLen = width - 8
for row = 0, 3 do
local chunk = appealText:sub(row * lineLen + 1, (row + 1) * lineLen)
local cursor = (row == math.floor(#appealText / lineLen)) and "_" or ""
gpu.set(5, 9 + row, chunk .. cursor)
end
gpu.setBackground(0x121212)
gpu.setForeground(0x00E676)
gpu.set(4, 15, "[ENTER] Отправить   [ESC] Отмена")
if statusMsg then
gpu.setForeground(0x00E5FF)
gpu.set(4, 17, statusMsg)
end
end
end
render()
while true do
local ev, _, a1, a2, _, cmd = event.pull(0.25)
local now = computer.uptime()
if sending and (now - lastSendAttempt >= 1.5) then
lastSendAttempt = now
modem.send(masterAddr, PORT, "SEND_APPEAL", appealText, HWID)
end
if ev == "modem_message" and a2 == PORT and a1 == masterAddr then
if cmd == "APPEAL_RECEIVED" then
sending = false
appealSent = true
writingAppeal = false
statusMsg = "Апелляция доставлена на сервер!"
render()
elseif cmd == "APPEAL_EXISTS" then
sending = false
appealSent = true
writingAppeal = false
statusMsg = "Вы уже подавали апелляцию!"
render()
end
elseif ev == "key_down" then
if not writingAppeal then
if a2 == keyboard.keys.q or a1 == 113 then
exitGame("You Banned! (" .. formatBanText(banDays) .. ")", 0xFF5252)
elseif a2 == keyboard.keys.a or a1 == 97 then
if appealSent then
statusMsg = "Вы уже отправили заявку!"
render()
else
writingAppeal = true
statusMsg = nil
render()
end
end
else
if a2 == keyboard.keys.escape then
sending = false
writingAppeal = false
render()
elseif a2 == keyboard.keys.back then
if #appealText > 0 and not sending then
appealText = appealText:sub(1, -2)
render()
end
elseif a2 == keyboard.keys.enter or a1 == 13 then
if #appealText >= 3 and not sending then
sending = true
lastSendAttempt = now
modem.send(masterAddr, PORT, "SEND_APPEAL", appealText, HWID)
statusMsg = "Отправка на сервер..."
render()
elseif 3 > #appealText then
statusMsg = "Напишите хотя бы 3 символа!"
render()
end
elseif a1 and a1 >= 32 and 126 >= a1 and 200 > #appealText and not sending then
appealText = appealText .. string.char(a1)
render()
end
end
end
end
end
-- ==========================================
-- ONLINE MASTER (HWID + ANTICHEAT + REPORT [R] + PEER SKINS + NICKS)
-- ==========================================
local function runOnlineGame(modem, masterAddr, enemyAddr, PORT, isHost, enemyNick)
drawArena(0x1B5E20)
local mySnake, peerSnake = {}, {}
local mdx, mdy = isHost and 1 or -1, 0
local mScore, enemyScore = 0, 0
local mFood, mSpeed, waitingNewFood, guestEats, lastGuestEats = {x = 25, y = 10}, 0.24, false, 0, 0
local myColor = isHost and 0x000000 or 0x00E5FF
local peerColor = isHost and 0x00E5FF or 0x000000
local peerSkin = "DEFAULT"
local inReport = false
local reportSent = false
local enemyLabel = (enemyNick and enemyNick ~= "") and enemyNick:sub(1, 12) or "Enemy"
local function drawAll()
if inReport then return end
gpu.setBackground(0x2E7D32)
gpu.setForeground(0xFFFFFF)
gpu.set(mFood.x, mFood.y, "🍎")
drawStyledSnake(peerSnake, peerColor, peerSkin)
drawStyledSnake(mySnake, myColor, vipData.activeSkin)
end
local function drawHUD(ping)
if inReport then return end
gpu.setBackground(0x1B5E20)
gpu.setForeground(0xFFFFFF)
local txt = string.format(" [%s] You:%d | %s:%d | [R]Rep | %dms ", isHost and "HOST" or "GUEST", mScore, enemyLabel, enemyScore, ping)
gpu.set(2, 1, txt)
if width > 2 + #txt then gpu.fill(2 + #txt, 1, width - (2 + #txt), 1, "═") end
gpu.set(width, 1, "║")
end
local function drawReportWindow(inputText, statusMsg)
gpu.setBackground(0x121212)
gpu.setForeground(0xFFFFFF)
gpu.fill(4, 3, width - 6, height - 5, " ")
gpu.setBackground(0xB71C1C)
gpu.fill(4, 3, width - 6, 1, " ")
gpu.set(6, 3, "=== ПОДАТЬ ЖАЛОБУ ([Z] Закрыть) ===")
gpu.setBackground(0x121212)
gpu.setForeground(0x9E9E9E)
gpu.set(6, 5, "Выберите цель (подсвечен соперник):")
gpu.setBackground(0x263238)
gpu.fill(6, 7, width - 10, 1, " ")
gpu.setForeground(0x00E676)
gpu.set(7, 7, "> " .. enemyLabel .. " (" .. tostring(enemyAddr or "Unknown"):sub(1, 16) .. "..)")
gpu.setBackground(0x121212)
gpu.setForeground(0xFFFFFF)
gpu.set(6, 10, "Причина жалобы ([Enter] Отправить):")
gpu.setBackground(0x000000)
gpu.fill(6, 11, width - 10, 1, " ")
gpu.setForeground(0xFFEB3B)
gpu.set(7, 11, "> " .. inputText .. "_")
if statusMsg then
gpu.setBackground(0x121212)
gpu.setForeground(0x00E676)
gpu.set(6, 14, statusMsg)
end
end
local function sendSyncState()
local ser = {}
for _, p in ipairs(mySnake) do
table.insert(ser, p.x .. "," .. p.y)
end
local snakeStr = table.concat(ser, ";")
modem.send(masterAddr, PORT, "GAME_STATE", snakeStr, mFood.x, mFood.y, mScore, guestEats, vipData.activeSkin)
return snakeStr .. "|" .. mFood.x .. "|" .. mFood.y .. "|" .. mScore .. "|" .. guestEats .. "|" .. vipData.activeSkin
end
local lastSentPayload, lastSentTime = "", 0
local function respawn()
gpu.setBackground(0x2E7D32)
for _, p in ipairs(mySnake) do
if p.x > 1 and width > p.x and p.y > 1 and height > p.y then gpu.set(p.x, p.y, " ") end
end
mScore = 0
mySnake = isHost and {{x = 12, y = 10}, {x = 11, y = 10}, {x = 10, y = 10}} or {{x = 38, y = 10}, {x = 39, y = 10}, {x = 40, y = 10}}
mdx, mdy = isHost and 1 or -1, 0
lastSentTime = computer.uptime()
lastSentPayload = sendSyncState()
drawAll()
end
local lastPkt, lastPeer, lastPingSent, ping, waitAck, lastMove = computer.uptime(), computer.uptime(), computer.uptime(), 50, false, computer.uptime()
local reportBuffer = ""
local function onPacket(cmd, p1, p2, p3, p4, p5, p6, now)
lastPkt = now
if waitAck then
ping = math.max(1, math.floor((now - lastPingSent) * 1000))
waitAck = false
end
if cmd == "server_m" then
exitGame("Match Cancelled Server in maintenance", 0xFFEB3B)
elseif cmd == "HWID_BLOCKED" then
exitHwidError()
elseif cmd == "EXPLOIT_BANNED" then
showBanAndAppealScreen(modem, masterAddr, PORT, p1, true)
elseif cmd == "MATCH_CANCELLED_ENEMY_EXPLOIT" then
exitGame("Match Cancelled\nAnticheat System Noticed Exploit in your enemy", 0xFFEB3B)
elseif cmd == "YOU_BANNED" then
showBanAndAppealScreen(modem, masterAddr, PORT, p1, false)
elseif cmd == "FORCE_STOP" then
exitGame("The game is over by console")
elseif cmd == "PEER_LEFT" then
exitGame(string.format("Opponent disconnected! You: %d | %s: %d", mScore, enemyLabel, enemyScore))
elseif cmd == "APPLY_DONATE" then
applyDonateCode(p1)
syncDonatesFromServerList(p2)
drawAll()
elseif cmd == "REVOKE_DONATE" then
revokeDonateCode(p1)
syncDonatesFromServerList(p2)
drawAll()
elseif cmd == "PEER_STATE" and p1 then
lastPeer = now
if p4 then enemyScore = tonumber(p4) or enemyScore end
if p6 and p6 ~= "" then peerSkin = tostring(p6) end
if not inReport then
gpu.setBackground(0x2E7D32)
for _, p in ipairs(peerSnake) do gpu.set(p.x, p.y, " ") end
end
peerSnake = {}
for px, py in p1:gmatch("(%d+),(%d+)") do
table.insert(peerSnake, {x = tonumber(px), y = tonumber(py)})
end
if isHost then
local gEats = tonumber(p5) or 0
if gEats > lastGuestEats then
lastGuestEats = gEats
if not inReport then
gpu.setBackground(0x2E7D32)
gpu.set(mFood.x, mFood.y, "  ")
end
mFood = {x = math.random(4, width - 5), y = math.random(4, height - 4)}
end
elseif p2 and p3 then
local fx, fy = tonumber(p2), tonumber(p3)
if fx and fy and (fx ~= mFood.x or fy ~= mFood.y) then
if not inReport then
gpu.setBackground(0x2E7D32)
gpu.set(mFood.x, mFood.y, "  ")
end
mFood.x, mFood.y = fx, fy
waitingNewFood = false
end
end
drawAll()
drawHUD(ping)
end
end
respawn()
drawHUD(ping)
while true do
local id, _, a1, a2, _, cmd, p1, p2, p3, p4, p5, p6 = event.pull(math.max(0.01, mSpeed - (computer.uptime() - lastMove)))
local now = computer.uptime()
if id == "key_down" then
if inReport then
if a2 == keyboard.keys.z or a1 == 122 or a2 == keyboard.keys.escape then
inReport = false
drawArena(0x1B5E20)
drawAll()
drawHUD(ping)
elseif a2 == keyboard.keys.back then
if #reportBuffer > 0 then
reportBuffer = reportBuffer:sub(1, -2)
drawReportWindow(reportBuffer)
end
elseif a2 == keyboard.keys.enter or a1 == 13 then
if not reportSent then
local finalReason = (#reportBuffer > 0) and reportBuffer or "Exploit / Cheating"
modem.send(masterAddr, PORT, "SEND_REPORT", enemyAddr, finalReason)
reportSent = true
drawReportWindow(reportBuffer, "Жалоба отправлена! Нажмите [Z]")
else
drawReportWindow(reportBuffer, "Вы уже отправили жалобу!")
end
elseif a1 and a1 >= 32 and 126 >= a1 and 32 > #reportBuffer then
reportBuffer = reportBuffer .. string.char(a1)
drawReportWindow(reportBuffer)
end
else
if (a2 == keyboard.keys.up or a1 == 119) and mdy == 0 then mdx, mdy = 0, -1
elseif (a2 == keyboard.keys.down or a1 == 115) and mdy == 0 then mdx, mdy = 0, 1
elseif (a2 == keyboard.keys.left or a1 == 97) and mdx == 0 then mdx, mdy = -1, 0
elseif (a2 == keyboard.keys.right or a1 == 100) and mdx == 0 then mdx, mdy = 1, 0
elseif a2 == keyboard.keys.r or a1 == 114 then
inReport = true
drawReportWindow(reportBuffer, reportSent and "Жалоба уже отправлена" or nil)
elseif a2 == keyboard.keys.q then
modem.send(masterAddr, PORT, "LEAVE_SESSION")
exitGame(string.format("Match over! You: %d | %s: %d", mScore, enemyLabel, enemyScore))
end
end
elseif id == "modem_message" and a2 == PORT and a1 == masterAddr then
local latestCmd, lp1, lp2, lp3, lp4, lp5, lp6 = cmd, p1, p2, p3, p4, p5, p6
if latestCmd == "server_m" or latestCmd == "FORCE_STOP" or latestCmd == "PEER_LEFT" or
latestCmd == "EXPLOIT_BANNED" or latestCmd == "MATCH_CANCELLED_ENEMY_EXPLOIT" or
latestCmd == "YOU_BANNED" or latestCmd == "HWID_BLOCKED" or
latestCmd == "APPLY_DONATE" or latestCmd == "REVOKE_DONATE" then
onPacket(latestCmd, lp1, lp2, lp3, lp4, lp5, lp6, computer.uptime())
end
while true do
local mEv, _, mS, mP, _, mC, mp1, mp2, mp3, mp4, mp5, mp6 = event.pull(0, "modem_message")
if not mEv then break end
if mP == PORT and mS == masterAddr then
if mC == "server_m" or mC == "FORCE_STOP" or mC == "PEER_LEFT" or
mC == "EXPLOIT_BANNED" or mC == "MATCH_CANCELLED_ENEMY_EXPLOIT" or
mC == "YOU_BANNED" or mC == "HWID_BLOCKED" or
mC == "APPLY_DONATE" or mC == "REVOKE_DONATE" then
onPacket(mC, mp1, mp2, mp3, mp4, mp5, mp6, computer.uptime())
elseif mC == "PEER_STATE" then
latestCmd, lp1, lp2, lp3, lp4, lp5, lp6 = mC, mp1, mp2, mp3, mp4, mp5, mp6
end
end
end
onPacket(latestCmd, lp1, lp2, lp3, lp4, lp5, lp6, computer.uptime())
end
now = computer.uptime()
local silence = now - lastPkt
if silence > 1.2 then
ping = math.floor(silence * 1000)
drawHUD(ping)
end
if silence >= 16.0 then
exitGame("No Server Signal")
end
if (now - lastPeer >= 5.5) and (2.5 > silence) then
modem.send(masterAddr, PORT, "LEAVE_SESSION")
exitGame(string.format("Opponent disconnected! You: %d | %s: %d", mScore, enemyLabel, enemyScore))
end
if (now - lastMove >= mSpeed) and (1.0 > silence) then
lastMove = now
if not inReport then
local head = {x = mySnake[1].x + mdx, y = mySnake[1].y + mdy}
local crash = (1 >= head.x or head.x >= width or 1 >= head.y or head.y >= height)
for _, p in ipairs(mySnake) do
if head.x == p.x and head.y == p.y then crash = true; break end
end
for _, p in ipairs(peerSnake) do
if head.x == p.x and head.y == p.y then crash = true; break end
end
if crash then
respawn()
else
table.insert(mySnake, 1, head)
if (head.x == mFood.x or head.x == mFood.x + 1) and head.y == mFood.y and (isHost or not waitingNewFood) then
mScore = mScore + 1
if isHost then
gpu.setBackground(0x2E7D32)
gpu.set(mFood.x, mFood.y, "  ")
mFood = {x = math.random(4, width - 5), y = math.random(4, height - 4)}
else
waitingNewFood = true
guestEats = guestEats + 1
end
else
local tail = table.remove(mySnake)
gpu.setBackground(0x2E7D32)
gpu.set(tail.x, tail.y, " ")
end
end
end
local ser = {}
for _, p in ipairs(mySnake) do
table.insert(ser, p.x .. "," .. p.y)
end
local snakeStr = table.concat(ser, ";")
local payloadKey = snakeStr .. "|" .. mFood.x .. "|" .. mFood.y .. "|" .. mScore .. "|" .. guestEats .. "|" .. vipData.activeSkin
if payloadKey ~= lastSentPayload or (now - lastSentTime >= 1.5) then
lastSentPayload = payloadKey
lastSentTime = now
if not waitAck then
lastPingSent = now
waitAck = true
end
modem.send(masterAddr, PORT, "GAME_STATE", snakeStr, mFood.x, mFood.y, mScore, guestEats, vipData.activeSkin)
end
drawAll()
drawHUD(ping)
end
end
end
-- ==========================================
-- LICENSED ACCOUNT & LOBBY SETTINGS
-- ==========================================
local function promptSetLicenseNick(modem, masterAddr, PORT)
local nickBuf = ""
local statusMsg = "Введите уникальный ник (3-16 символов: A-Z, 0-9, _)"
local waiting = false
local function render()
gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x00695C); gpu.fill(1, 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(8, 1, "=== РЕГИСТРАЦИЯ НИКА ЛИЦЕНЗИИ ===")
gpu.set(7, 2, "Лицензия активна на 60 игровых дней (2 мес.)!")
gpu.setBackground(0x121212); gpu.setForeground(0x00E676)
gpu.set(4, 5, "Придумайте игровой никнейм:")
gpu.setBackground(0x000000); gpu.fill(4, 6, width - 6, 1, " ")
gpu.setForeground(0xFFEB3B); gpu.set(5, 6, "> " .. nickBuf .. (waiting and "" or "_"))
gpu.setBackground(0x121212); gpu.setForeground(0xFFFFFF)
gpu.set(4, 9, "[ENTER] Подтвердить ник   [ESC] Позже")
if statusMsg then
gpu.setForeground(0x00E5FF)
gpu.set(4, 12, statusMsg:sub(1, 44))
end
end
render()
while true do
local ev, _, a1, a2, _, cmd, p1, p2 = event.pull(0.25)
if ev == "modem_message" and a2 == PORT and a1 == masterAddr then
if cmd == "NICK_SET_OK" then
return tostring(p1), tonumber(p2) or 60
elseif cmd == "NICK_ERROR" then
waiting = false
statusMsg = tostring(p1 or "Ошибка установки ника!")
render()
end
elseif ev == "key_down" and not waiting then
if a2 == keyboard.keys.escape then
return nil, nil
elseif a2 == keyboard.keys.back and #nickBuf > 0 then
nickBuf = nickBuf:sub(1, -2); render()
elseif a2 == keyboard.keys.enter or a1 == 13 then
if #nickBuf >= 3 then
waiting = true
statusMsg = "Проверка уникальности ника..."
render()
modem.send(masterAddr, PORT, "SET_LICENSE_NICK", nickBuf, HWID)
else
statusMsg = "Минимум 3 символа!"; render()
end
elseif a1 and ((a1 >= 48 and 57 >= a1) or (a1 >= 65 and 90 >= a1) or (a1 >= 97 and 122 >= a1) or a1 == 95) and 16 > #nickBuf then
nickBuf = nickBuf .. string.char(a1); render()
end
end
end
end
local function openLicenseRegistry(modem, masterAddr, MASTER_PORT, curNick, curDays)
local BANK_PORT = 2030
local DONATE_PORT = 2035
modem.open(BANK_PORT)
modem.open(DONATE_PORT)
gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
gpu.setForeground(0xFFEB3B); gpu.set(10, 10, "Connecting to Donate Server...")
modem.broadcast(DONATE_PORT, "DONATE_PING")
local donateAddr, licPrice, dl = nil, 40, computer.uptime() + 3.5
while dl > computer.uptime() do
local ev, _, sender, port, _, cmd, _, p2 = event.pull(0.4, "modem_message")
if ev and port == DONATE_PORT and cmd == "server_is_alive" then
donateAddr = sender
if tonumber(p2) and tonumber(p2) > 0 then licPrice = tonumber(p2) end
break
end
end
if not donateAddr then
gpu.setForeground(0xFF5252); gpu.fill(1, 1, width, height, " ")
gpu.set(11, 10, "Donate Server is OFFLINE!")
os.sleep(2); return curNick, curDays
end
while true do
gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x00695C); gpu.fill(1, 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(9, 1, "=== LICENSED ACCOUNT REGISTRY ===")
gpu.set(11, 2, string.format("Price: %d$ / 2 Months (60 Days)", licPrice))
gpu.setBackground(0x121212)
if curDays and curDays > 0 then
gpu.setForeground(0x00E676)
gpu.set(4, 5, "Статус: АКТИВНА (Осталось " .. curDays .. " дн.)")
gpu.setForeground(0xFFEB3B)
gpu.set(4, 7, "Текущий ник: " .. (curNick ~= "" and curNick or "[Не задан]"))
gpu.setForeground(0xFFFFFF)
gpu.set(4, 10, "[N] Изменить / задать ник")
gpu.set(4, 12, string.format("[B] Продлить лицензию (+60 дн. за %d$)", licPrice))
else
gpu.setForeground(0xFF5252)
gpu.set(4, 5, "Статус: НЕТ ЛИЦЕНЗИИ")
gpu.setForeground(0x9E9E9E)
gpu.set(4, 7, "Даёт уникальный ник и доступ в [LIC] лобби")
gpu.setForeground(0x00E676)
gpu.set(4, 10, string.format("[B] Купить Licensed Account (%d$)", licPrice))
end
gpu.setForeground(0xFFFFFF)
gpu.set(4, 15, "[Q] Назад в Online Master")
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.q or char == 113 then
return curNick, curDays
elseif (code == keyboard.keys.n or char == 110) and curDays and curDays > 0 then
local newN, newD = promptSetLicenseNick(modem, masterAddr, MASTER_PORT)
if newN then curNick, curDays = newN, newD end
elseif code == keyboard.keys.b or char == 98 then
local itemObj = { code = "LICENSE", title = "LICENSED ACCOUNT (2M)", price = licPrice }
local ok = promptCardPayment(modem, donateAddr, DONATE_PORT, MASTER_PORT, BANK_PORT, itemObj)
if ok then
curDays = (curDays or 0) + 60
local newN, newD = promptSetLicenseNick(modem, masterAddr, MASTER_PORT)
if newN then curNick, curDays = newN, newD end
end
end
end
end
local function promptLobbySettings()
local onlyLicensed = false
local function render()
gpu.setBackground(0x121212); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x1A237E); gpu.fill(1, 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(12, 1, "=== CREATE LOBBY SETTINGS ===")
gpu.set(11, 2, "Настройте параметры вашей комнаты")
gpu.setBackground(0x121212); gpu.setForeground(0xFFFFFF)
gpu.set(3, 6, "Players can join to lobby only with licensed")
gpu.set(3, 7, "account:")
gpu.setBackground(0x263238); gpu.fill(3, 9, width - 4, 1, " ")
if onlyLicensed then
gpu.setForeground(0x00E676)
gpu.set(5, 9, "> [ENABLED]  (Только игроки с лицензией)")
else
gpu.setForeground(0xFFEB3B)
gpu.set(5, 9, "> [DISABLED] (Могут зайти все игроки)")
end
gpu.setBackground(0x121212); gpu.setForeground(0x9E9E9E)
gpu.set(3, 13, "[SPACE / LEFT / RIGHT] Переключить")
gpu.setForeground(0x00E676)
gpu.set(3, 15, "[ENTER] Создать лобби   [ESC] Отмена")
end
render()
while true do
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.escape or code == keyboard.keys.q or char == 113 then
return nil
elseif code == keyboard.keys.space or char == 32 or code == keyboard.keys.left or code == keyboard.keys.right or code == keyboard.keys.a or code == keyboard.keys.d then
onlyLicensed = not onlyLicensed
render()
elseif code == keyboard.keys.enter or char == 13 then
return onlyLicensed
end
end
end
local function startOnlineMaster()
if not component.isAvailable("modem") then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(8, 10, "Wireless Network Card not found!"); os.sleep(2); return false
end
local modem = component.modem
if not modem.isWireless() or 400 > modem.setStrength(400) then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(7, 10, "Tier 2 Wireless Card is required!"); os.sleep(2); return false
end
local PORT = 2026
modem.open(PORT)
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); term.clear()
gpu.set(12, 10, "Connecting to Online Master...")
modem.broadcast(PORT, "PING_MASTER", HWID)
local masterAddr, status, p1Val, deadline = nil, nil, nil, computer.uptime() + 5.0
while deadline > computer.uptime() do
local ev, _, sender, port, _, cmd, p1 = event.pull(0.5, "modem_message")
if ev and port == PORT and (cmd == "server_is_alive" or cmd == "server_m" or cmd == "YOU_BANNED" or cmd == "HWID_BLOCKED") then
masterAddr, status, p1Val = sender, cmd, p1; break
end
end
if not masterAddr then
gpu.setForeground(0xFF5252); term.clear(); gpu.set(13, 10, "Server answering timedout"); os.sleep(2); return false
end
if status == "HWID_BLOCKED" then
exitHwidError()
end
if status == "YOU_BANNED" then
showBanAndAppealScreen(modem, masterAddr, PORT, p1Val, false)
end
if status == "server_m" then
gpu.setForeground(0xFFEB3B); term.clear(); gpu.set(15, 10, "server in maintenance"); os.sleep(2); return false
end
if status == "server_is_alive" and p1Val ~= nil then
syncDonatesFromServerList(p1Val)
end
local serverList, lastSeen = {}, computer.uptime()
local myLicNick, myLicDays = "", 0
local function abort(msg, col)
gpu.setBackground(0x000000); gpu.setForeground(col); term.clear(); gpu.set(13, 10, msg); os.sleep(2.5); return false
end
local function drawLobby()
gpu.setBackground(0x000000); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x1A237E); gpu.fill(1, 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(13, 1, "=== ONLINE MASTER SERVERS ===")
if myLicDays > 0 then
gpu.setForeground(0x00E676)
local tag = string.format("License: %s (%dd left)", myLicNick ~= "" and myLicNick or "Active", myLicDays)
gpu.set(math.max(2, math.floor((width - #tag) / 2)), 2, tag)
else
gpu.setForeground(0xFFEB3B)
gpu.set(7, 2, "Press [L] to Registry Licensed Account (40$)")
end
gpu.setBackground(0x212121);
gpu.fill(1, height - 1, width, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(3, height - 1, "[1-6] Join Lobby       [C] Create Server")
gpu.set(3, height,     "[L] Licensed Account   [Q] Back")
end
local function drawBars()
for i = 1, 6 do
local y, srv = 2 + (i * 2), serverList[i]
if srv then
gpu.setBackground(0x263238); gpu.fill(3, y, width - 4, 1, " "); gpu.setForeground(0xFFFFFF)
local lockBadge = srv.onlyLic and "*" or " "
gpu.set(4, y, string.format("%d.%s %s", i, lockBadge, srv.host:sub(1, 24)))
if srv.status == "In Queue" then
gpu.setBackground(0xF57F17); gpu.set(width - 10, y, " [QUEUE] ")
else
gpu.setBackground(0x2E7D32); gpu.set(width - 9, y, " [JOIN] ")
end
else
gpu.setBackground(0x000000); gpu.fill(3, y, width - 4, 1, " ")
end
end
end
drawLobby()
modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
local lastRef = computer.uptime()
while true do
local ev, _, a1, a2, _, cmd, data, extraDonates, licNick, licDays = event.pull(0.25)
local now = computer.uptime()
if now - lastSeen > 7.0 then return abort("Server answering timedout", 0xFF5252) end
if now - lastRef >= 2.5 then lastRef = now; modem.send(masterAddr, PORT, "GET_SERVERS", HWID) end
if ev == "modem_message" and a2 == PORT and a1 == masterAddr then
lastSeen = now
if cmd == "HWID_BLOCKED" then exitHwidError()
elseif cmd == "YOU_BANNED" then showBanAndAppealScreen(modem, masterAddr, PORT, data, false)
elseif cmd == "APPLY_DONATE" then applyDonateCode(data); syncDonatesFromServerList(extraDonates)
elseif cmd == "REVOKE_DONATE" then revokeDonateCode(data); syncDonatesFromServerList(extraDonates)
elseif cmd == "LICENSE_UPDATED" then
myLicNick = tostring(data or "")
myLicDays = tonumber(extraDonates) or 60
drawLobby(); drawBars()
elseif cmd == "server_m" then return abort("server in maintenance", 0xFFEB3B)
elseif cmd == "SERVER_LIST" then
if extraDonates ~= nil then syncDonatesFromServerList(extraDonates) end
local newNick = tostring(licNick or "")
local newDays = tonumber(licDays) or 0
if newNick ~= myLicNick or newDays ~= myLicDays then
myLicNick, myLicDays = newNick, newDays
drawLobby()
end
serverList = {}
if data and data ~= "" then
for item in data:gmatch("([^;]+)") do
local id, host, st, lTag = item:match("^(%d+)|([^|]+)|([^|])|?(.)$")
if id then
table.insert(serverList, {
id = tonumber(id),
host = host,
status = st ~= "" and st or "Waiting...",
onlyLic = (lTag == "1")
})
end
end
end
drawBars()
end
elseif ev == "key_down" then
if a2 == keyboard.keys.q or a1 == 113 then
return false
elseif a2 == keyboard.keys.l or a1 == 108 then
myLicNick, myLicDays = openLicenseRegistry(modem, masterAddr, PORT, myLicNick, myLicDays)
lastSeen = computer.uptime()
drawLobby()
modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
elseif a2 == keyboard.keys.c or a1 == 99 then
local onlyLicSetting = promptLobbySettings()
lastSeen = computer.uptime()
if onlyLicSetting == nil then
drawLobby()
modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
elseif onlyLicSetting == true and 0 >= myLicDays then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(7, 9, "Ошибка: Нет лицензионного аккаунта!")
gpu.set(6, 11, "Купите Licensed Account по [L] в меню")
os.sleep(2.5)
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
else
modem.send(masterAddr, PORT, "CREATE_SERVER", HWID, onlyLicSetting)
local created, serverFull, licReqErr, roomStatus, qPos, ack = false, false, false, "Waiting...", 1, computer.uptime() + 4.5
while ack > computer.uptime() do
local cE, _, cS, cP, _, cC, cp1, cSt, cPos = event.pull(0.5, "modem_message")
if cE and cP == PORT and cS == masterAddr then
lastSeen = computer.uptime()
if cC == "HWID_BLOCKED" then exitHwidError()
elseif cC == "YOU_BANNED" then showBanAndAppealScreen(modem, masterAddr, PORT, cp1, false)
elseif cC == "SERVER_CREATED" then created, roomStatus, qPos = true, cSt or "Waiting...", tonumber(cPos) or 1; break
elseif cC == "SERVER_FULL" then serverFull = true; break
elseif cC == "CREATE_LICENSE_REQUIRED" then licReqErr = true; break
elseif cC == "server_m" then return abort("server in maintenance", 0xFFEB3B) end
end
end
if licReqErr then
myLicDays = 0; myLicNick = ""
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(7, 9, "Ошибка: Нет лицензионного аккаунта!")
gpu.set(6, 11, "Купите Licensed Account по [L] в меню")
os.sleep(2.5)
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
elseif serverFull then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(13, 9, "Достигнут лимит лобби")
gpu.set(12, 11, "повторите попытку позже")
os.sleep(2.5)
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
elseif not created then
return abort("Server answering timedout", 0xFF5252)
else
local function drawHostScreen(st, pos, hasGuest)
gpu.setBackground(0x000000); term.clear()
gpu.setForeground(0x00E676)
gpu.set(8, 5, "Lobby created! " .. (onlyLicSetting and "[LICENSED ONLY]" or "[PUBLIC]"))
gpu.setForeground(0xFFFFFF)
gpu.set(8, 7, "Your SSID: " .. modem.address:sub(1, 24) .. "...")
if st == "In Queue" or st == "Queued (2/2)" then
gpu.setForeground(0xFFEB3B)
gpu.set(8, 9, "Status: You are in queue (#" .. tostring(pos or 1) .. ")")
if hasGuest then
gpu.setForeground(0x00E676)
gpu.set(8, 11, "Player joined! Game Started soon...")
else
gpu.setForeground(0x9E9E9E)
gpu.set(8, 11, "Waiting for player & free slot...")
end
else
gpu.setForeground(0x00E676)
gpu.set(8, 9, "Status: Ready! Waiting for player...")
end
gpu.setForeground(0xFFFFFF)
gpu.set(8, 14, "Press [Q] to cancel")
end
local hasGuest = false
drawHostScreen(roomStatus, qPos, hasGuest)
local lastHb = computer.uptime()
while true do
local wE, _, wA1, wA2, _, wC, wP1, wP2, wP3 = event.pull(0.25)
local wNow = computer.uptime()
if wNow - lastSeen > 7.0 then return abort("Server answering timedout", 0xFF5252) end
if wNow - lastHb >= 2.5 then
lastHb = wNow
modem.send(masterAddr, PORT, "WAIT_HEARTBEAT")
end
if wE == "key_down" and (wA2 == keyboard.keys.q or wA1 == 113) then
modem.send(masterAddr, PORT, "LEAVE_SESSION"); break
elseif wE == "modem_message" and wA2 == PORT and wA1 == masterAddr then
lastSeen = wNow
if wC == "HWID_BLOCKED" then exitHwidError()
elseif wC == "YOU_BANNED" then showBanAndAppealScreen(modem, masterAddr, PORT, wP1, false)
elseif wC == "server_m" then return abort("server in maintenance", 0xFFEB3B)
elseif wC == "FORCE_STOP" then exitGame("The game is over by console")
elseif wC == "ROOM_STATUS" then
roomStatus, qPos, hasGuest = wP1, tonumber(wP2) or 1, (wP3 == true)
drawHostScreen(roomStatus, qPos, hasGuest)
elseif wC == "START_MATCH" then runOnlineGame(modem, masterAddr, wP1, PORT, true, wP2); return true end
end
end
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
end
end
elseif a1 and a1 >= 49 and 54 >= a1 then
local srv = serverList[a1 - 48]
if srv then
modem.send(masterAddr, PORT, "JOIN_SERVER", srv.id, HWID)
local jd, matched, enemyId, enemyNick, inQueue, qPos, licDenied = computer.uptime() + 4.5, false, nil, "", false, 1, false
while jd > computer.uptime() do
local jE, _, jS, jP, _, jC, jp1, jp2 = event.pull(0.5, "modem_message")
if jE and jP == PORT and jS == masterAddr then
lastSeen = computer.uptime()
if jC == "HWID_BLOCKED" then exitHwidError()
elseif jC == "YOU_BANNED" then showBanAndAppealScreen(modem, masterAddr, PORT, jp1, false)
elseif jC == "START_MATCH" then matched, enemyId, enemyNick = true, jp1, tostring(jp2 or ""); break
elseif jC == "JOINED_QUEUE" then inQueue, qPos = true, tonumber(jp1) or 1; break
elseif jC == "JOIN_LICENSE_REQUIRED" then licDenied = true; break
elseif jC == "server_m" then return abort("server in maintenance", 0xFFEB3B)
elseif jC == "JOIN_FAILED" then break end
end
end
if licDenied then
gpu.setBackground(0x000000); gpu.setForeground(0xFF5252); term.clear()
gpu.set(7, 9, "Access Denied! Licensed Account Only")
gpu.set(8, 11, "Press [L] in lobby to buy License")
os.sleep(2.5)
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
elseif matched then
runOnlineGame(modem, masterAddr, enemyId, PORT, false, enemyNick); return true
elseif inQueue then
local function drawGuestQueueScreen(pos)
gpu.setBackground(0x000000); term.clear()
gpu.setForeground(0x00E676)
gpu.set(10, 7, "Game Started soon")
gpu.setForeground(0xFFEB3B)
gpu.set(10, 9, "Status: In queue (#" .. tostring(pos or 1) .. ")")
gpu.setForeground(0xFFFFFF)
gpu.set(10, 12, "Press [Q] to leave queue")
end
drawGuestQueueScreen(qPos)
local lastHb = computer.uptime()
while true do
local qE, _, qA1, qA2, _, qC, qp1, qp2 = event.pull(0.25)
local qNow = computer.uptime()
if qNow - lastSeen > 7.0 then return abort("Server answering timedout", 0xFF5252) end
if qNow - lastHb >= 2.5 then
lastHb = qNow
modem.send(masterAddr, PORT, "WAIT_HEARTBEAT")
end
if qE == "key_down" and (qA2 == keyboard.keys.q or qA1 == 113) then
modem.send(masterAddr, PORT, "LEAVE_SESSION"); break
elseif qE == "modem_message" and qA2 == PORT and qA1 == masterAddr then
lastSeen = qNow
if qC == "HWID_BLOCKED" then exitHwidError()
elseif qC == "YOU_BANNED" then showBanAndAppealScreen(modem, masterAddr, PORT, qp1, false)
elseif qC == "server_m" then return abort("server in maintenance", 0xFFEB3B)
elseif qC == "FORCE_STOP" then exitGame("The game is over by console")
elseif qC == "PEER_LEFT" then
abort("Host closed the lobby", 0xFF5252); break
elseif qC == "ROOM_STATUS" then
qPos = tonumber(qp2) or 1
drawGuestQueueScreen(qPos)
elseif qC == "START_MATCH" then
runOnlineGame(modem, masterAddr, qp1, PORT, false, tostring(qp2 or "")); return true
end
end
end
drawLobby(); modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
else
modem.send(masterAddr, PORT, "GET_SERVERS", HWID)
end
end
end
end
end
end
-- ==========================================
-- ОРИГИНАЛЬНАЯ ИГРА
-- ==========================================
local snake, dx, dy, food, score, speed, scoreMultiplier, shields, shieldsBought, isHardcore, borderIndent = nil, 1, 0, nil, 0, 0.18, 1, 0, 0, false, 4
local function spawnFood()
while true do
local rx = math.random(borderIndent, width - borderIndent)
local ry = math.random(borderIndent, height - (borderIndent - 1))
local onSnake = false
for _, p in ipairs(snake) do
if (p.x == rx or p.x == rx + 1) and p.y == ry then onSnake = true; break end
end
local nx, ny = snake[1].x + dx, snake[1].y + dy
if ((rx == snake[1].x or rx + 1 == snake[1].x) and ry == snake[1].y) or
((rx == nx or rx + 1 == nx) and ry == ny) then
onSnake = true
end
if not onSnake then food = {x = rx, y = ry}; break end
end
end
local function selectMode()
while true do
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); term.clear()
gpu.set(12, 4, "=== SELECT GAME MODE ===")
gpu.set(12, 7, "1. Classic Nokia Mode")
gpu.set(12, 9, "2. HARDCORE Mode (Super Fast!)")
gpu.set(12, 11, "3. Online Master")
gpu.setForeground(0xE040FB); gpu.set(12, 13, "5. Donate Shop (VIP)"); gpu.setForeground(0xFFFFFF)
local ver = "Version: " .. VERSION
gpu.setForeground(0x9E9E9E); gpu.set(width - #ver, height, ver); gpu.setForeground(0xFFFFFF)
if isUpdateExist then
gpu.setForeground(0x00E676); gpu.set(12, 15, "4. Update Game"); gpu.setForeground(0xFFFFFF)
elseif netStatus then
gpu.setForeground(0xFF5252); gpu.set(12, 17, netStatus); gpu.setForeground(0xFFFFFF)
end
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.one or char == 49 then isHardcore, speed, borderIndent = false, 0.18, 4; break
elseif code == keyboard.keys.two or char == 50 then isHardcore, speed, borderIndent = true, 0.07, 2; break
elseif code == keyboard.keys.three or char == 51 then if startOnlineMaster() then break end
elseif code == keyboard.keys.five or char == 53 then openDonateShop()
elseif isUpdateExist and (code == keyboard.keys.four or char == 52) then
gpu.setBackground(0x000000); term.clear(); os.execute("/home/updatesnake.lua"); os.exit()
end
end
end
local function initGame()
score, scoreMultiplier, shields, shieldsBought, dx, dy = 0, isHardcore and 2 or 1, vipData.startShield and 1 or 0, 0, 1, 0
drawArena(isHardcore and 0x9E9E9E or 0x1B5E20)
local sx, sy = math.floor(width / 2), math.floor(height / 2)
snake = {{x = sx, y = sy}, {x = sx - 1, y = sy}, {x = sx - 2, y = sy}}
spawnFood()
end
local function openShop()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF); gpu.fill(5, 3, width - 8, height - 5, " ")
gpu.set(7, 4, "=== APPLE SHOP (Press 1-3 to buy, Z to exit) ===")
local function drawUI()
gpu.set(7, 6, "Your Apples: " .. score .. " ")
gpu.set(7, 9, "1. Speed Down [Cost: 5] - Slows snake down")
gpu.set(7, 11, "2. Score Multiplier [Cost: 10] - Current: x" .. scoreMultiplier)
gpu.set(7, 13, shieldsBought >= 2 and ("3. Wall Shield [MAX OUT] - Bought: " .. shieldsBought .. "/2 ") or ("3. Wall Shield [Cost: 15] - Bought: " .. shieldsBought .. "/2 (Active: " .. shields .. ")"))
end
drawUI()
while true do
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.one or char == 49 then
if score >= 5 then score = score - 5; speed = speed + 0.02; drawUI(); gpu.set(7, 16, "Purchased: Speed Down! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.two or char == 50 then
if score >= 10 then score = score - 10; scoreMultiplier = scoreMultiplier + 1; drawUI(); gpu.set(7, 16, "Purchased: Multiplier Up! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.three or char == 51 then
if shieldsBought >= 2 then gpu.set(7, 16, "Maximum purchases reached! ")
elseif score >= 15 then score = score - 15; shields = shields + 1; shieldsBought = shieldsBought + 1; drawUI(); gpu.set(7, 16, "Purchased: Wall Shield! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.z or char == 122 then break end
end
drawArena(isHardcore and 0x9E9E9E or 0x1B5E20)
end
selectMode()
initGame()
while true do
local id, _, char, code = event.pull(speed, "key_down")
if id == "key_down" then
if (code == keyboard.keys.up or char == 119) and dy == 0 then dx, dy = 0, -1
elseif (code == keyboard.keys.down or char == 115) and dy == 0 then dx, dy = 0, 1
elseif (code == keyboard.keys.left or char == 97) and dx == 0 then dx, dy = -1, 0
elseif (code == keyboard.keys.right or char == 100) and dx == 0 then dx, dy = 1, 0
elseif code == keyboard.keys.p or char == 112 then openShop()
elseif code == keyboard.keys.q then exitGame("Game over. Final score: " .. score) end
end
local head = {x = snake[1].x + dx, y = snake[1].y + dy}
local collision = (1 >= head.x or head.x >= width or 1 >= head.y or head.y >= height)
for _, p in ipairs(snake) do
if head.x == p.x and head.y == p.y then collision = true end
end
if collision then
if shields > 0 then
shields = shields - 1
local sx, sy = math.floor(width / 2) - snake[1].x, math.floor(height / 2) - snake[1].y
for _, p in ipairs(snake) do p.x, p.y = p.x + sx, p.y + sy end
drawArena(isHardcore and 0x9E9E9E or 0x1B5E20)
head = {x = snake[1].x + dx, y = snake[1].y + dy}
else
initGame()
goto continue
end
end
table.insert(snake, 1, head)
if (head.x == food.x or head.x == food.x + 1) and head.y == food.y then
score = score + scoreMultiplier
spawnFood()
speed = math.max(isHardcore and 0.03 or 0.06, speed - 0.005)
else
local tail = table.remove(snake)
gpu.setBackground(0x2E7D32)
gpu.set(tail.x, tail.y, " ")
end
gpu.setBackground(0x2E7D32)
gpu.setForeground(0xFFFFFF)
gpu.set(food.x, food.y, "🍎")
drawStyledSnake(snake, 0x000000, vipData.activeSkin)
gpu.setBackground(isHardcore and 0x9E9E9E or 0x1B5E20)
gpu.setForeground(0xFFFFFF)
gpu.set(3, 1, " Mode: " .. (isHardcore and "HARDCORE" or "Classic") .. " | Apples: " .. score .. " | Shields: " .. shields .. " ")
::continue::
end
