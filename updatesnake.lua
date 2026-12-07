local component = require("component")
local computer = require("computer")
local term = require("term")
local fs = require("filesystem")

if not component.isAvailable("gpu") then
  io.stderr:write("GPU component is required!\n")
  return
end

local gpu = component.gpu
local w, h = gpu.getResolution()

local function showStatus(msg, color)
  gpu.setBackground(0x000000)
  gpu.setForeground(color or 0xFFFFFF)
  term.clear()
  local x = math.max(2, math.floor((w - #msg) / 2))
  local y = math.floor(h / 2)
  gpu.set(x, y, msg)
end

if not component.isAvailable("internet") then
  showStatus("Error: Internet Card Not Found!", 0xFF5252)
  os.sleep(2.5)
  os.execute("/home/snake.lua")
  return
end

local GITHUB_URL = "https://raw.githubusercontent.com/Fixday472/Snakelua-Update/refs/heads/main/snake.lua"
local TARGET_PATH = "/home/snake.lua"

showStatus("Connecting to GitHub...", 0xFFEB3B)

local inet = component.internet
local noCacheUrl = GITHUB_URL .. "?t=" .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999))
local okReq, req = pcall(inet.request, noCacheUrl)

if not okReq or not req then
  showStatus("Update Failed: No Internet Connection", 0xFF5252)
  os.sleep(2.5)
  os.execute(TARGET_PATH)
  return
end

local deadline = computer.uptime() + 5.0
local connected = false

while deadline > computer.uptime() do
  local okFin, res, err = pcall(req.finishConnect)
  if not okFin or (res == nil and err) then
    pcall(req.close)
    showStatus("Update Failed: Connection Error", 0xFF5252)
    os.sleep(2.5)
    os.execute(TARGET_PATH)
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
  showStatus("Update Failed: Connection Timed Out", 0xFF5252)
  os.sleep(2.5)
  os.execute(TARGET_PATH)
  return
end

local okResp, code = pcall(req.response)
if not okResp or tonumber(code) ~= 200 then
  pcall(req.close)
  showStatus("Update Failed: HTTP " .. tostring(code or "Error"), 0xFF5252)
  os.sleep(2.5)
  os.execute(TARGET_PATH)
  return
end

showStatus("Downloading update...", 0x00E5FF)

local chunks = {}
while true do
  local data = req.read(4096)
  if not data then break end
  table.insert(chunks, data)
end
pcall(req.close)

local newCode = table.concat(chunks)

if 100 > #newCode then
  showStatus("Update Failed: Corrupted or Empty File", 0xFF5252)
  os.sleep(2.5)
  os.execute(TARGET_PATH)
  return
end

local f = io.open(TARGET_PATH, "w")
if not f then
  showStatus("Update Failed: Cannot Write to Disk", 0xFF5252)
  os.sleep(2.5)
  os.execute(TARGET_PATH)
  return
end

f:write(newCode)
f:close()

showStatus("Update Complete! Starting Snake...", 0x00E676)
os.sleep(1.5)

gpu.setBackground(0x000000)
gpu.setForeground(0xFFFFFF)
term.clear()
os.execute(TARGET_PATH)
