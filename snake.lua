-- game for opencomputers!!!!!
local component = require("component")
local computer = require("computer")
local term = require("term")
local event = require("event")
local keyboard = require("keyboard")
local fs = require("filesystem")
local process = require("process")

-- Component Required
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
-- ССЫЛКА НА GITHUB (МЕНЯТЬ ТОЛЬКО ЗДЕСЬ)
-- ==========================================
local GITHUB_URL = "https://githubusercontent.com"
local isUpdateExist = false
local netStatus = nil

-- Точная проверка обновлений и HTTP-кодов (200 / 404) без кэширования CDN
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
-- ONLINE MASTER (ЧЕРЕЗ WIRELESS CARD TIER 2)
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

  -- Хост всегда чёрный (0x000000), Клиент/Гость всегда голубой (0x00E5FF)
  local myColor = isHost and 0x000000 or 0x00E5FF
  local peerColor = isHost and 0x00E5FF or 0x000000

  -- Клиентский респавн и полный сброс без отключения от сервера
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

    gpu.setForeground(myColor)
    for _, part in ipairs(mySnake) do
      gpu.set(part.x, part.y, "■")
    end
  end

  local lastPacketReceived = computer.uptime()
  local lastPingSent = computer.uptime()
  local currentPing = 50
  local waitingAck = false
  local lastMoveTime = computer.uptime()

  local function exitWithMessage(msg)
    gpu.setBackground(0x000000)
    gpu.setForeground(0xFFFFFF)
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

  respawnMySnake()

  while true do
    local id, _, a1, a2, _, cmd, p1, p2, p3 = event.pull(0.05)
    local now = computer.uptime()

    local silenceDuration = now - lastPacketReceived

    if silenceDuration > 1.0 then
      currentPing = math.floor(silenceDuration * 1000)
      drawOnlineHUD()
    end

    if silenceDuration >= 15.0 then
      exitWithMessage("No Server Signal")
    end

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
      lastPacketReceived = now

      if waitingAck then
        currentPing = math.max(1, math.floor((now - lastPingSent) * 1000))
        waitingAck = false
      end

      if cmd == "FORCE_STOP" then
        exitWithMessage("The game is over by console")
      elseif cmd == "PEER_LEFT" then
        exitWithMessage("Opponent disconnected! Final score: " .. mScore)
      elseif cmd == "PEER_STATE" and p1 then
        gpu.setBackground(0x2E7D32)
        for _, part in ipairs(peerSnake) do
          gpu.set(part.x, part.y, " ")
        end
        peerSnake = {}
        for px, py in p1:gmatch("(%d+),(%d+)") do
          table.insert(peerSnake, {x = tonumber(px), y = tonumber(py)})
        end
        if not isHost and p2 and p3 then
          gpu.set(mFood.x, mFood.y, "  ")
          mFood.x, mFood.y = tonumber(p2), tonumber(p3)
        end
      end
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

      gpu.setBackground(0x2E7D32)
      gpu.setForeground(0xFFFFFF)
      gpu.set(mFood.x, mFood.y, "🍎")

      gpu.setForeground(myColor)
      for _, part in ipairs(mySnake) do
        gpu.set(part.x, part.y, "■")
      end

      gpu.setForeground(peerColor)
      for _, part in ipairs(peerSnake) do
      gpu.set(part.x, part.y, "■")
end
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
