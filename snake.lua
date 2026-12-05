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

if gpu.maxDepth() < 8 then
  io.stderr:write("Tier 3 GPU and Tier 3 Screen are required to run this game!\n")
  return
end

local script_path = process.info().path or os.getenv("_") or "/home/snake.lua"
local current_drive = fs.get(script_path).address
local system_drive = fs.get("/").address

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
-- ССЫЛКА НА GITHUB
-- ==========================================
local GITHUB_URL = "https://raw.githubusercontent.com/Fixday472/Snakelua-Update/refs/heads/main/snake.lua"
local isUpdateExist = false
local netStatus = nil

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

  local deadline = computer.uptime() + 3.0
  local connected = false
  while computer.uptime() < deadline do
    local okFin, res, err = pcall(req.finishConnect)
    if not okFin then
      local errStr = tostring(res or "")
      if errStr:find("404") or errStr:find("FileNotFound") then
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
    elseif res == nil and err then
      if tostring(err):find("404") or tostring(err):find("FileNotFound") then
        isUpdateExist = false
        netStatus = "404 not found"
      else
        isUpdateExist = false
        netStatus = "No Internet Connection"
      end
      pcall(req.close)
      return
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
  if #remoteCode < 100 then
    isUpdateExist = false
    netStatus = "404 not found"
    return
  end

  local f = io.open(script_path, "r")
  if not f then
    isUpdateExist = false
    return
  end
  local localCode = f:read("*a")
  f:close()

  localCode = localCode:gsub("\r\n", "\n")
  remoteCode = remoteCode:gsub("\r\n", "\n")

  if localCode ~= remoteCode then
    isUpdateExist = true
  else
    isUpdateExist = false
  end
end

checkGitHubUpdate()

-- ==========================================
-- ONLINE MASTER
-- ==========================================
local function runOnlineGame(modem, masterAddr, PORT, isHost)
  term.clear()
  gpu.setBackground(0x2E7D32)
  gpu.fill(1, 1, width, height, " ")
  gpu.setBackground(0x1B5E20)
  gpu.setForeground(0xFFFFFF)
  gpu.fill(1, 1, width, 1, "═")
  gpu.fill(1, height, width, 1, "═")
  gpu.fill(1, 1, 1, height, "║")
  gpu.fill(width, 1, 1, height, "║")

  local mySnake = {}
  local peerSnake = {}
  local mdx, mdy = isHost and 1 or -1, 0
  local mScore = 0
  local mFood = {x = 25, y = 10}
  local mSpeed = 0.15

  local myColor = isHost and 0x000000 or 0x00E5FF
  local peerColor = isHost and 0x00E5FF or 0x000000

  local function drawAllEntities()
    gpu.setBackground(0x2E7D32)
    gpu.setForeground(0xFFFFFF)
    gpu.set(mFood.x, mFood.y, "🍎")

    gpu.setForeground(peerColor)
    for _, part in ipairs(peerSnake) do
      gpu.set(part.x, part.y, "■")
    end

    gpu.setForeground(myColor)
    for _, part in ipairs(mySnake) do
      gpu.set(part.x, part.y, "■")
    end
  end

  local function respawnMySnake()
    gpu.setBackground(0x2E7D32)
    for _, part in ipairs(mySnake) do
      if part.x > 1 and part.x < width and part.y > 1 and part.y < height then
        gpu.set(part.x, part.y, " ")
      end
    end

    mScore = 0
    if isHost then
      mySnake = {{x = 12, y = 10}, {x = 11, y = 10}, {x = 10, y = 10}}
      mdx, mdy = 1, 0
    else
      mySnake = {{x = 38, y = 10}, {x = 39, y = 10}, {x = 40, y = 10}}
      mdx, mdy = -1, 0
    end

    drawAllEntities()
  end

  local lastPacketReceived = computer.uptime()
  local lastPeerSeen = computer.uptime()
  local lastPingSent = computer.uptime()
  local currentPing = 50
  local waitingAck = false
  local lastMoveTime = computer.uptime()

  local function exitWithMessage(msg, color)
    gpu.setBackground(0x000000)
    gpu.setForeground(color or 0xFFFFFF)
    gpu.setResolution(origW, origH)
    term.clear()
    print(msg)
    os.exit()
  end

  local function drawOnlineHUD()
    gpu.setBackground(0x1B5E20)
    gpu.setForeground(0xFFFFFF)
    local roleTag = isHost and "HOST" or "GUEST"
    local hudText = string.format(" [%s] Score: %d | Ping: %dms ", roleTag, mScore, currentPing)
    gpu.set(3, 1, hudText)
    local endPos = 3 + #hudText
    if endPos < width then
      gpu.fill(endPos, 1, width - endPos, 1, "═")
    end
    gpu.set(width, 1, "║")
  end

  local function handleModemPacket(cmd, p1, p2, p3, now)
    lastPacketReceived = now

    if waitingAck then
      currentPing = math.max(1, math.floor((now - lastPingSent) * 1000))
      waitingAck = false
    end

    if cmd == "server_m" then
      exitWithMessage("Match Cancelled Server in maintenance", 0xFFEB3B)
    elseif cmd == "FORCE_STOP" then
      exitWithMessage("The game is over by console")
    elseif cmd == "PEER_LEFT" then
      exitWithMessage("Opponent disconnected! Final score: " .. mScore)
    elseif cmd == "PEER_STATE" and p1 then
      lastPeerSeen = now
      gpu.setBackground(0x2E7D32)
      for _, part in ipairs(peerSnake) do
        gpu.set(part.x, part.y, " ")
      end
      peerSnake = {}
      for px, py in p1:gmatch("(%d+),(%d+)") do
        table.insert(peerSnake, {x = tonumber(px), y = tonumber(py)})
      end

      if not isHost and p2 and p3 then
        local fx, fy = tonumber(p2), tonumber(p3)
        if fx and fy and (fx ~= mFood.x or fy ~= mFood.y) then
          gpu.set(mFood.x, mFood.y, "  ")
          mFood.x, mFood.y = fx, fy
        end
      end

      drawAllEntities()
    end
  end

  respawnMySnake()
  drawOnlineHUD()

  while true do
    local waitTime = math.max(0.01, mSpeed - (computer.uptime() - lastMoveTime))
    local id, _, a1, a2, _, cmd, p1, p2, p3 = event.pull(waitTime)
    local now = computer.uptime()

    if id == "key_down" then
      local char, code = a1, a2
      if (code == keyboard.keys.up or char == 119) and mdy == 0 then mdx, mdy = 0, -1
      elseif (code == keyboard.keys.down or char == 115) and mdy == 0 then mdx, mdy = 0, 1
      elseif (code == keyboard.keys.left or char == 97) and mdx == 0 then mdx, mdy = -1, 0
      elseif (code == keyboard.keys.right or char == 100) and mdx == 0 then mdx, mdy = 1, 0
      elseif code == keyboard.keys.q then
        modem.send(masterAddr, PORT, "LEAVE_SESSION")
        exitWithMessage("Game over. Final score: " .. mScore)
      end
    elseif id == "modem_message" and a2 == PORT and a1 == masterAddr then
      handleModemPacket(cmd, p1, p2, p3, now)
    end

    while true do
      local mEv, _, mSender, mPort, _, mCmd, mp1, mp2, mp3 = event.pull(0, "modem_message")
      if not mEv then break end
      if mPort == PORT and mSender == masterAddr then
        handleModemPacket(mCmd, mp1, mp2, mp3, computer.uptime())
      end
    end

    now = computer.uptime()
    local silenceDuration = now - lastPacketReceived

    if silenceDuration > 1.0 then
      currentPing = math.floor(silenceDuration * 1000)
      drawOnlineHUD()
    end

    if silenceDuration >= 15.0 then
      exitWithMessage("No Server Signal")
    end

    if (now - lastPeerSeen >= 4.0) and (silenceDuration < 2.0) then
      modem.send(masterAddr, PORT, "LEAVE_SESSION")
      exitWithMessage("Opponent disconnected! Final score: " .. mScore)
    end

    if (now - lastMoveTime >= mSpeed) and (silenceDuration < 0.8) then
      lastMoveTime = now

      local head = {x = mySnake[1].x + mdx, y = mySnake[1].y + mdy}
      local crashed = false

      if head.x <= 1 or head.x >= width or head.y <= 1 or head.y >= height then
        crashed = true
      end

      for _, part in ipairs(mySnake) do
        if head.x == part.x and head.y == part.y then
          crashed = true
          break
        end
      end

      for _, part in ipairs(peerSnake) do
        if head.x == part.x and head.y == part.y then
          crashed = true
          break
        end
      end

      if crashed then
        respawnMySnake()
else
table.insert(mySnake, 1, head)
if (head.x == mFood.x or head.x == mFood.x + 1) and head.y == mFood.y then
mScore = mScore + 1
gpu.setBackground(0x2E7D32)
gpu.set(mFood.x, mFood.y, "  ")
mFood = {x = math.random(4, width - 5), y = math.random(4, height - 4)}
else
local tail = table.remove(mySnake)
gpu.setBackground(0x2E7D32)
gpu.set(tail.x, tail.y, " ")
end
end
local serialized = {}
for _, part in ipairs(mySnake) do
table.insert(serialized, part.x .. "," .. part.y)
end
if not waitingAck then
lastPingSent = now
waitingAck = true
end
modem.send(masterAddr, PORT, "GAME_STATE", table.concat(serialized, ";"), mFood.x, mFood.y)
drawAllEntities()
drawOnlineHUD()
end
end
end
local function startOnlineMaster()
if not component.isAvailable("modem") then
gpu.setBackground(0x000000)
gpu.setForeground(0xFF5252)
term.clear()
gpu.set(8, 10, "Wireless Network Card not found!")
os.sleep(2)
return false
end
local modem = component.modem
if not modem.isWireless() or modem.setStrength(400) < 400 then
gpu.setBackground(0x000000)
gpu.setForeground(0xFF5252)
term.clear()
gpu.set(7, 10, "Tier 2 Wireless Card is required!")
os.sleep(2)
return false
end
local PORT = 2026
modem.open(PORT)
gpu.setBackground(0x000000)
gpu.setForeground(0xFFFFFF)
term.clear()
gpu.set(12, 10, "Connecting to Online Master...")
modem.broadcast(PORT, "PING_MASTER")
local masterAddr = nil
local serverStatus = nil
local deadline = computer.uptime() + 2.0
while computer.uptime() < deadline do
local ev, _, sender, port, _, cmd = event.pull(0.5, "modem_message")
if ev and port == PORT and (cmd == "server_is_alive" or cmd == "server_m") then
masterAddr = sender
serverStatus = cmd
break
end
end
if not masterAddr then
gpu.setForeground(0xFF5252)
term.clear()
gpu.set(13, 10, "Server answering timedout")
os.sleep(2)
return false
end
if serverStatus == "server_m" then
gpu.setForeground(0xFFEB3B)
term.clear()
gpu.set(15, 10, "server in maintenance")
os.sleep(2)
return false
end
local serverList = {}
local lastMasterSeen = computer.uptime()
local function showTimeoutAndExit()
gpu.setBackground(0x000000)
gpu.setForeground(0xFF5252)
term.clear()
gpu.set(13, 10, "Server answering timedout")
os.sleep(2)
return false
end
local function showMaintenanceAndExit()
gpu.setBackground(0x000000)
gpu.setForeground(0xFFEB3B)
term.clear()
gpu.set(15, 10, "server in maintenance")
os.sleep(2)
return false
end
local function drawLobbyLayout()
gpu.setBackground(0x000000)
gpu.fill(1, 1, width, height, " ")
gpu.setBackground(0x1A237E)
gpu.fill(1, 1, width, 2, " ")
gpu.setForeground(0xFFFFFF)
gpu.set(13, 1, "=== ONLINE MASTER SERVERS ===")
gpu.set(8, 2, "Press [1-9] to JOIN  |  [C] Create Server")
gpu.setBackground(0x212121)
gpu.fill(1, height, width, 1, " ")
gpu.setForeground(0xFFFFFF)
gpu.set(9, height, "[C] Create Server      [Q] Back")
end
local function drawServerBars()
for i = 1, 6 do
local y = 2 + (i * 2)
local srv = serverList[i]
if srv then
gpu.setBackground(0x263238)
gpu.fill(3, y, width - 4, 1, " ")
gpu.setForeground(0xFFFFFF)
gpu.set(4, y, string.format("%d. SSID: %s", i, srv.host:sub(1, 22) .. "..."))
gpu.setBackground(0x2E7D32)
gpu.setForeground(0xFFFFFF)
gpu.set(width - 9, y, " [JOIN] ")
else
gpu.setBackground(0x000000)
gpu.fill(3, y, width - 4, 1, " ")
end
end
end
local function requestServers()
modem.send(masterAddr, PORT, "GET_SERVERS")
end
drawLobbyLayout()
requestServers()
local lastRefresh = computer.uptime()
while true do
local ev, _, a1, a2, _, cmd, data = event.pull(0.25)
local now = computer.uptime()
if now - lastMasterSeen > 3.0 then return showTimeoutAndExit() end
if now - lastRefresh >= 1.0 then lastRefresh = now; requestServers() end
if ev == "modem_message" and a2 == PORT and a1 == masterAddr then
lastMasterSeen = now
if cmd == "server_m" then return showMaintenanceAndExit()
elseif cmd == "SERVER_LIST" then
serverList = {}
if data and data ~= "" then
for item in data:gmatch("([^;]+)") do
local id, hostFull = item:match("^(%d+)|(.+)$")
if id then table.insert(serverList, {id = tonumber(id), host = hostFull}) end
end
end
drawServerBars()
end
elseif ev == "key_down" then
local char, code = a1, a2
if code == keyboard.keys.q or char == 113 then return false
elseif code == keyboard.keys.c or char == 99 then
modem.send(masterAddr, PORT, "CREATE_SERVER")
local created, waitAck = false, computer.uptime() + 2.0
while computer.uptime() < waitAck do
local cEv, _, cSender, cPort, _, cCmd = event.pull(0.5, "modem_message")
if cEv and cPort == PORT and cSender == masterAddr then
lastMasterSeen = computer.uptime()
if cCmd == "SERVER_CREATED" then created = true; break
elseif cCmd == "server_m" then return showMaintenanceAndExit() end
end
end
if not created then return showTimeoutAndExit() end
gpu.setBackground(0x000000); term.clear()
gpu.set(10, 8, "Server created! Waiting for player...")
gpu.set(10, 10, "Your SSID: " .. modem.address:sub(1, 24) .. "...")
gpu.set(10, 12, "Press [Q] to cancel")
while true do
local wEv, _, wA1, wA2, _, wCmd = event.pull(0.25)
local wNow = computer.uptime()
if wNow - lastMasterSeen > 3.0 then return showTimeoutAndExit() end
if wEv == "key_down" and (wA2 == keyboard.keys.q or wA1 == 113) then
modem.send(masterAddr, PORT, "LEAVE_SESSION"); break
elseif wEv == "modem_message" and wA2 == PORT and wA1 == masterAddr then
lastMasterSeen = wNow
if wCmd == "server_m" then return showMaintenanceAndExit()
elseif wCmd == "FORCE_STOP" then
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear()
print("The game is over by console"); os.exit()
elseif wCmd == "START_MATCH" then
runOnlineGame(modem, masterAddr, PORT, true); return true
end
end
end
drawLobbyLayout(); requestServers()
elseif char and char >= 49 and char <= 57 then
local targetSrv = serverList[char - 48]
if targetSrv then
modem.send(masterAddr, PORT, "JOIN_SERVER", targetSrv.id)
local joinDeadline, matched = computer.uptime() + 2.5, false
while computer.uptime() < joinDeadline do
local jEv, _, jSender, jPort, _, jCmd = event.pull(0.5, "modem_message")
if jEv and jPort == PORT and jSender == masterAddr then
lastMasterSeen = computer.uptime()
if jCmd == "START_MATCH" then matched = true; break
elseif jCmd == "server_m" then return showMaintenanceAndExit()
elseif jCmd == "JOIN_FAILED" then break end
end
end
if matched then runOnlineGame(modem, masterAddr, PORT, false); return true
else requestServers() end
end
end
end
end
end
-- ==========================================
-- ОРИГИНАЛЬНАЯ ИГРА
-- ==========================================
local snake, dx, dy, food, score, speed, running
local scoreMultiplier, shields, shieldsBought, isHardcore, borderIndent = 1, 0, 0, false, 4
local function spawnFood()
while true do
local rx = math.random(borderIndent, width - borderIndent)
local ry = math.random(borderIndent, height - (borderIndent - 1))
local onSnake = false
for _, part in ipairs(snake) do
if (part.x == rx or part.x == rx + 1) and part.y == ry then onSnake = true; break end
end
local nextHeadX, nextHeadY = snake[1].x + dx, snake[1].y + dy
if ((rx == snake[1].x or rx + 1 == snake[1].x) and ry == snake[1].y) or
((rx == nextHeadX or rx + 1 == nextHeadX) and ry == nextHeadY) then onSnake = true end
if not onSnake then food = {x = rx, y = ry}; break end
end
end
local function selectMode()
while true do
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); term.clear()
gpu.set(12, 5, "=== SELECT GAME MODE ===")
gpu.set(12, 8, "1. Classic Nokia Mode")
gpu.set(12, 10, "2. HARDCORE Mode (Super Fast!)")
gpu.set(12, 12, "3. Online Master")
if isUpdateExist then
gpu.setForeground(0x00E676); gpu.set(12, 14, "4. Update Game"); gpu.setForeground(0xFFFFFF)
elseif netStatus then
gpu.setForeground(0xFF5252); gpu.set(12, 16, netStatus); gpu.setForeground(0xFFFFFF)
end
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.one or char == 49 then isHardcore = false; speed = 0.18; borderIndent = 4; break
elseif code == keyboard.keys.two or char == 50 then isHardcore = true; speed = 0.07; borderIndent = 2; break
elseif code == keyboard.keys.three or char == 51 then if startOnlineMaster() then break end
elseif isUpdateExist and (code == keyboard.keys.four or char == 52) then
gpu.setBackground(0x000000); term.clear(); os.execute("/home/updatesnake.lua"); os.exit()
end
end
end
local function initGame()
term.clear(); score = 0; scoreMultiplier = isHardcore and 2 or 1; shields = 0; shieldsBought = 0; dx, dy = 1, 0; running = true
gpu.setBackground(0x2E7D32); gpu.fill(1, 1, width, height, " ")
local startX, startY = math.floor(width / 2), math.floor(height / 2)
snake = {{x = startX, y = startY}, {x = startX - 1, y = startY}, {x = startX - 2, y = startY}}
spawnFood()
gpu.setBackground(isHardcore and 0x9E9E9E or 0x1B5E20); gpu.setForeground(0xFFFFFF)
gpu.fill(1, 1, width, 1, "═"); gpu.fill(1, height, width, 1, "═"); gpu.fill(1, 1, 1, height, "║"); gpu.fill(width, 1, 1, height, "║")
end
local function useShieldSave()
shields = shields - 1
local startX, startY = math.floor(width / 2), math.floor(height / 2)
local shiftX, shiftY = startX - snake[1].x, startY - snake[1].y
gpu.setBackground(0x2E7D32)
for _, part in ipairs(snake) do gpu.set(part.x, part.y, " "); part.x = part.x + shiftX; part.y = part.y + shiftY end
gpu.setBackground(isHardcore and 0x9E9E9E or 0x1B5E20); gpu.setForeground(0xFFFFFF)
gpu.fill(1, 1, width, 1, "═"); gpu.fill(1, height, width, 1, "═"); gpu.fill(1, 1, 1, height, "║"); gpu.fill(width, 1, 1, height, "║")
end
local function openShop()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF); gpu.fill(5, 3, width - 8, height - 5, " ")
gpu.set(7, 4, "=== APPLE SHOP (Press 1-3 to buy, Z to exit) ===")
local function drawShopInterface()
gpu.set(7, 6, "Your Apples: " .. score .. " ")
gpu.set(7, 9, "1. Speed Down [Cost: 5] - Slows snake down")
gpu.set(7, 11, "2. Score Multiplier [Cost: 10] - Current: x" .. scoreMultiplier)
gpu.set(7, 13, shieldsBought >= 2 and ("3. Wall Shield [MAX OUT] - Bought: " .. shieldsBought .. "/2 ") or ("3. Wall Shield [Cost: 15] - Bought: " .. shieldsBought .. "/2 (Active: " .. shields .. ")"))
end
drawShopInterface()
while true do
local _, _, char, code = event.pull("key_down")
if code == keyboard.keys.one or char == 49 then
if score >= 5 then score = score - 5; speed = speed + 0.02; drawShopInterface(); gpu.set(7, 16, "Purchased: Speed Down! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.two or char == 50 then
if score >= 10 then score = score - 10; scoreMultiplier = scoreMultiplier + 1; drawShopInterface(); gpu.set(7, 16, "Purchased: Multiplier Up! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.three or char == 51 then
if shieldsBought >= 2 then gpu.set(7, 16, "Maximum purchases reached! ")
elseif score >= 15 then score = score - 15; shields = shields + 1; shieldsBought = shieldsBought + 1; drawShopInterface(); gpu.set(7, 16, "Purchased: Wall Shield! ")
else gpu.set(7, 16, "Not enough apples! ") end
elseif code == keyboard.keys.z or char == 122 then break end
end
gpu.setBackground(0x2E7D32); gpu.fill(1, 1, width, height, " ")
gpu.setBackground(isHardcore and 0x9E9E9E or 0x1B5E20); gpu.setForeground(0xFFFFFF)
gpu.fill(1, 1, width, 1, "═"); gpu.fill(1, height, width, 1, "═"); gpu.fill(1, 1, 1, height, "║"); gpu.fill(width, 1, 1, height, "║")
end
local function handleKeyDown(char, code)
if (code == keyboard.keys.up or char == 119) and dy == 0 then dx, dy = 0, -1
elseif (code == keyboard.keys.down or char == 115) and dy == 0 then dx, dy = 0, 1
elseif (code == keyboard.keys.left or char == 97) and dx == 0 then dx, dy = -1, 0
elseif (code == keyboard.keys.right or char == 100) and dx == 0 then dx, dy = 1, 0
elseif code == keyboard.keys.p or char == 112 then openShop()
elseif code == keyboard.keys.q then
running = false; gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear()
print("Game over. Final score: " .. score); os.exit()
end
end
selectMode(); initGame()
while true do
local id, _, char, code = event.pull(speed, "key_down")
if id == "key_down" then handleKeyDown(char, code) end
local head = {x = snake[1].x + dx, y = snake[1].y + dy}
local collision = (head.x <= 1 or head.x >= width or head.y <= 1 or head.y >= height)
for _, part in ipairs(snake) do if head.x == part.x and head.y == part.y then collision = true end end
if collision then
if shields > 0 then useShieldSave(); head = {x = snake[1].x + dx, y = snake[1].y + dy}
else initGame(); goto continue end
end
table.insert(snake, 1, head)
if (head.x == food.x or head.x == food.x + 1) and head.y == food.y then
score = score + scoreMultiplier; spawnFood(); speed = math.max(isHardcore and 0.03 or 0.06, speed - 0.005)
else
local tail = table.remove(snake); gpu.setBackground(0x2E7D32); gpu.set(tail.x, tail.y, " ")
end
gpu.setBackground(0x2E7D32); gpu.setForeground(0xFFFFFF); gpu.set(food.x, food.y, "🍎")
gpu.setBackground(0x2E7D32); gpu.setForeground(0x000000); gpu.set(head.x, head.y, "■")
gpu.setBackground(isHardcore and 0x9E9E9E or 0x1B5E20); gpu.setForeground(0xFFFFFF)
gpu.set(3, 1, " Mode: " .. (isHardcore and "HARDCORE" or "Classic") .. " | Apples: " .. score .. " | Shields: " .. shields .. " ")
::continue::
end
