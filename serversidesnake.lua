local component = require("component")
local computer = require("computer")
local term = require("term")
local event = require("event")
local keyboard = require("keyboard")
local fs = require("filesystem")

if not component.isAvailable("modem") then
  io.stderr:write("Wireless Network Card (Tier 2) is required!\n")
  return
end

local modem = component.modem
if not modem.isWireless() or 400 > modem.setStrength(400) then
  io.stderr:write("Tier 2 Wireless Card is required (400 blocks range)!\n")
  return
end

local gpu = component.gpu
local PORT = 2026
local MOD_PORT = 2027
local MAX_PLAYING = 3
local MAX_TOTAL_ROOMS = 5
local MAX_MODS = 3
local BAN_FILE = "/home/banlist.db"
local AC_LOG_FILE = "/home/anticheat.log"
local DONATE_FILE = "/home/donates.db"
local GAME_DAY_SEC = 86400

modem.open(PORT)
modem.open(MOD_PORT)

local origW, origH = gpu.getResolution()
local w, h = 64, 24
gpu.setResolution(w, h)

local banList = {}
local knownHwids = {}
local playerDonates = {} -- [ssid] = { GOLD = true, SHIELD = true, SHADOW = true }
local reports = {}
local appeals = {}
local acLogs = {}
local moderators = {}
local viewMode = "SESSIONS"
local selectedIndex = 1
local selectedReportIndex = 1
local selectedAppealIndex = 1
local selectedAcIndex = 1
local selectedBanIndex = 1
local nextRoomId = 1
local nextReportId = 1
local nextAppealId = 1
local nextAcId = 1
local maintenanceMode = false
local uiDirty = true

-- ==========================================
-- ВЕЧНАЯ БАЗА ДОНАТОВ ПО SSID (NET)
-- ==========================================
local function loadDonates()
  playerDonates = {}
  if not fs.exists(DONATE_FILE) then return end
  local f = io.open(DONATE_FILE, "r")
  if not f then return end
  for line in f:lines() do
    local ssid, itemsStr = line:match("^([^|]+)|(.*)$")
    if ssid and itemsStr then
      playerDonates[ssid] = {}
      for code in itemsStr:gmatch("([^,]+)") do
        playerDonates[ssid][code] = true
      end
    end
  end
  f:close()
end

local function saveDonates()
  local f = io.open(DONATE_FILE, "w")
  if not f then return end
  for ssid, items in pairs(playerDonates) do
    local list = {}
    for code, active in pairs(items) do
      if active then table.insert(list, code) end
    end
    if #list > 0 then
      f:write(ssid .. "|" .. table.concat(list, ",") .. "\n")
    end
  end
  f:close()
end

local function grantDonateToNet(ssid, itemCode)
  if not ssid or ssid == "" or not itemCode or itemCode == "" then return end
  if not playerDonates[ssid] then playerDonates[ssid] = {} end
  playerDonates[ssid][itemCode] = true
  saveDonates()
  uiDirty = true
end

local function revokeDonateFromNet(ssid, itemCode)
  if not ssid or not playerDonates[ssid] then return end
  playerDonates[ssid][itemCode] = nil
  saveDonates()
  uiDirty = true
end

local function getDonateStringForNet(ssid)
  local items = playerDonates[ssid]
  if not items then return "" end
  local list = {}
  for code, active in pairs(items) do
    if active then table.insert(list, code) end
  end
  return table.concat(list, ",")
end

local function countTotalDonates()
  local c = 0
  for _, items in pairs(playerDonates) do
    for _, active in pairs(items) do
      if active then c = c + 1 end
    end
  end
  return c
end

loadDonates()

-- ==========================================
-- ЛОГИ АНТИЧИТА
-- ==========================================
local function addAcLog(ssid, reasonText)
  local dayNum = math.floor(os.time() / GAME_DAY_SEC)
  local entry = {
    id = nextAcId,
    addr = tostring(ssid),
    reason = tostring(reasonText),
    day = dayNum
  }
  nextAcId = nextAcId + 1
  table.insert(acLogs, 1, entry)
  if #acLogs > 50 then table.remove(acLogs) end

  local f = io.open(AC_LOG_FILE, "a")
  if f then
    f:write(string.format("[Day %d] SSID: %s | %s\n", dayNum, entry.addr, entry.reason))
    f:close()
  end
  uiDirty = true
end

-- ==========================================
-- ЧЁРНЫЙ СПИСОК (NET + HWID)
-- ==========================================
local function loadBanList()
  banList = {}
  if not fs.exists(BAN_FILE) then return end
  local f = io.open(BAN_FILE, "r")
  if not f then return end
  for line in f:lines() do
    local key, cnt, unban, act, mode, pair = line:match("^([^|]+)|(%d+)|([%-0-9]+)|(%d+)|([^|]*)|?(.*)$")
    if key then
      local bMode = (mode == "HWID") and "HWID" or "NET"
      banList[key] = {
        count = tonumber(cnt) or 1,
        unbanTime = tonumber(unban) or 0,
        active = (act == "1"),
        mode = bMode,
        pairKey = (pair ~= "" and pair) or nil
      }
      if not key:find("^HWID:") and pair and pair:find("^HWID:") then
        knownHwids[key] = pair:gsub("^HWID:", "")
      end
    end
  end
  f:close()
end

local function saveBanList()
  local f = io.open(BAN_FILE, "w")
  if not f then return end
  for key, info in pairs(banList) do
    f:write(string.format("%s|%d|%d|%d|%s|%s\n", key, info.count, math.floor(info.unbanTime), info.active and 1 or 0, info.mode or "NET", info.pairKey or ""))
  end
  f:close()
end

local function linkIdentity(ssid, hwid)
  if ssid and hwid and hwid ~= "" then
    knownHwids[ssid] = tostring(hwid)
  end
end

local function checkSingleKeyBan(key)
  local info = banList[key]
  if not info or not info.active then return nil, nil end
  if info.unbanTime == -1 then return "UNLIMITED", info.mode or "NET" end
  local nowGame = os.time()
  if nowGame >= info.unbanTime then
    info.active = false
    saveBanList()
    return nil, nil
  end
  return tostring(math.max(1, math.ceil((info.unbanTime - nowGame) / GAME_DAY_SEC))), info.mode or "NET"
end

local function getBanStatus(ssid, hwid)
  linkIdentity(ssid, hwid)
  local realHwid = hwid or knownHwids[ssid]
  local stNet, modeNet = checkSingleKeyBan(ssid)
  local stHwid = nil
  if realHwid then
    stHwid = checkSingleKeyBan("HWID:" .. realHwid)
  end

  if stHwid and not stNet and ssid then
    local hInfo = banList["HWID:" .. realHwid]
    banList[ssid] = {count = hInfo.count, unbanTime = hInfo.unbanTime, active = true, mode = "HWID", pairKey = "HWID:" .. realHwid}
    saveBanList()
    return stHwid, "HWID"
  end

  if stHwid then return stHwid, "HWID" end
  if stNet then return stNet, modeNet or "NET" end
  return nil, nil
end

local function banPlayer(ssid, customDays, banMode)
  local mode = (banMode == "HWID") and "HWID" or "NET"
  local hwid = knownHwids[ssid]
  local hwidKey = (mode == "HWID" and hwid) and ("HWID:" .. hwid) or nil

  local prevNet = banList[ssid]
  local prevHwid = hwidKey and banList[hwidKey] or nil
  local prevCount = math.max(prevNet and prevNet.count or 0, prevHwid and prevHwid.count or 0)
  local newCount = prevCount + 1
  local unbanAt, label

  if customDays == -1 then
    unbanAt = -1
    label = "UNLIMITED"
  elseif customDays and customDays > 0 then
    unbanAt = os.time() + (customDays * GAME_DAY_SEC)
    label = tostring(customDays)
  else
    local autoDays = (newCount == 1) and 2 or ((newCount == 2) and 7 or (7 * (2 ^ (newCount - 2))))
    unbanAt = os.time() + (autoDays * GAME_DAY_SEC)
    label = tostring(autoDays)
  end

  banList[ssid] = {count = newCount, unbanTime = unbanAt, active = true, mode = mode, pairKey = hwidKey}
  if hwidKey then
    banList[hwidKey] = {count = newCount, unbanTime = unbanAt, active = true, mode = "HWID", pairKey = ssid}
  end
  saveBanList()
  return label, mode
end

local function unbanPlayer(key)
  local info = banList[key]
  if info then
    info.active = false
    info.unbanTime = 0
    if info.pairKey and banList[info.pairKey] then
      banList[info.pairKey].active = false
      banList[info.pairKey].unbanTime = 0
    end
    saveBanList()
  end
end

local function getActiveBansList()
  local list = {}
  local seen = {}
  for key, info in pairs(banList) do
    if not key:find("^HWID:") and not seen[key] then
      local st, m = checkSingleKeyBan(key)
      if st then
        seen[key] = true
        local hwidTag = info.pairKey and info.pairKey:gsub("^HWID:", "") or knownHwids[key] or "NoHWID"
        table.insert(list, {addr = key, hwid = hwidTag, status = st, mode = m or "NET", count = info.count})
      end
    end
  end
  return list
end

loadBanList()

local function serializeModData()
  local repParts = {}
  for _, r in ipairs(reports) do
    local cleanReason = tostring(r.reason or "Cheating"):gsub("[|;]", " ")
    table.insert(repParts, r.id .. "|" .. r.targetAddr .. "|" .. cleanReason)
  end
  local banParts = {}
  for _, b in ipairs(getActiveBansList()) do
    table.insert(banParts, b.addr .. "|" .. b.status .. " (" .. b.mode .. ")")
  end
  return table.concat(repParts, ";"), table.concat(banParts, ";")
end

local function syncAllModerators()
  if #moderators == 0 then return end
  local repStr, banStr = serializeModData()
  for _, m in ipairs(moderators) do
    modem.send(m.addr, MOD_PORT, "MOD_SYNC", repStr, banStr)
  end
end

local function findModIndex(addr)
  for i, m in ipairs(moderators) do
    if m.addr == addr then return i end
  end
  return nil
end

local sessions = {}
local function countPlaying()
  local c = 0
  for _, s in ipairs(sessions) do
    if s.status == "Playing" then c = c + 1 end
  end
  return c
end

local function promoteQueue()
  while MAX_PLAYING > countPlaying() do
    local readyRooms = {}
    for _, s in ipairs(sessions) do
      if s.status == "Queued (2/2)" and s.hostAddr and s.guestAddr then
        table.insert(readyRooms, s)
      end
    end
    if #readyRooms > 0 then
      local chosen = readyRooms[math.random(#readyRooms)]
      chosen.status = "Playing"
      chosen.lastHost = computer.uptime()
      chosen.lastGuest = computer.uptime()
      chosen.acHost = {lastMoveTime = 0, strikes = 0, lastHead = nil, lastScore = 0}
      chosen.acGuest = {lastMoveTime = 0, strikes = 0, lastHead = nil, lastScore = 0}
      modem.send(chosen.hostAddr, PORT, "START_MATCH", chosen.guestAddr)
      modem.send(chosen.guestAddr, PORT, "START_MATCH", chosen.hostAddr)
uiDirty = true
else
break
end
end
local activeOrWaiting = 0
for _, s in ipairs(sessions) do
if s.status == "Playing" or s.status == "Waiting..." then
activeOrWaiting = activeOrWaiting + 1
end
end
for _, s in ipairs(sessions) do
if s.status == "In Queue" and not s.guestAddr and MAX_PLAYING > activeOrWaiting then
s.status = "Waiting..."
activeOrWaiting = activeOrWaiting + 1
uiDirty = true
end
end
end
local function findSessionByAddr(addr)
for i, s in ipairs(sessions) do
if s.hostAddr == addr or s.guestAddr == addr then return i, s end
end
return nil, nil
end
local function getQueuePos(roomId)
local pos = 0
for _, s in ipairs(sessions) do
if s.status == "In Queue" or s.status == "Queued (2/2)" then
pos = pos + 1
if s.id == roomId then return pos end
end
end
return 1
end
local function executeBanOnTarget(targetAddr, customDays, banMode)
local banLabel, appliedMode = banPlayer(targetAddr, customDays, banMode)
local banCmd = (appliedMode == "HWID") and "HWID_BLOCKED" or "YOU_BANNED"
local idx, s = findSessionByAddr(targetAddr)
if idx and s then
local isHost = (s.hostAddr == targetAddr)
local other = isHost and s.guestAddr or s.hostAddr
if s.status == "Playing" then
if appliedMode == "HWID" then
modem.send(targetAddr, PORT, "HWID_BLOCKED")
else
modem.send(targetAddr, PORT, "EXPLOIT_BANNED", banLabel)
end
if other then
modem.send(other, PORT, "MATCH_CANCELLED_ENEMY_EXPLOIT")
end
table.remove(sessions, idx)
promoteQueue()
elseif s.status == "Queued (2/2)" and not isHost then
modem.send(targetAddr, PORT, banCmd, banLabel)
s.guestAddr = nil
s.status = (MAX_PLAYING > countPlaying()) and "Waiting..." or "In Queue"
if s.hostAddr then modem.send(s.hostAddr, PORT, "ROOM_STATUS", s.status, getQueuePos(s.id), false) end
else
modem.send(targetAddr, PORT, banCmd, banLabel)
if other then modem.send(other, PORT, "PEER_LEFT") end
table.remove(sessions, idx)
promoteQueue()
end
else
modem.send(targetAddr, PORT, banCmd, banLabel)
end
for i = #reports, 1, -1 do
if reports[i].targetAddr == targetAddr then
table.remove(reports, i)
end
end
syncAllModerators()
uiDirty = true
return banLabel
end
local function checkAntiCheat(s, isHost, snakeStr, scoreArg, now)
local ac = isHost and s.acHost or s.acGuest
if not ac then return false, nil end
local score = tonumber(scoreArg) or 0
local parts = {}
for px, py in tostring(snakeStr or ""):gmatch("(%d+),(%d+)") do
table.insert(parts, {x = tonumber(px), y = tonumber(py)})
end
if 3 > #parts then return false, nil end
local head = parts[1]
if 1 >= head.x or head.x >= 50 or 1 >= head.y or head.y >= 20 then
return true, string.format("Wallhack / Out of Bounds (%d,%d)", head.x, head.y)
end
if 0 > score or (score - ac.lastScore) > 1 or (#parts ~= score + 3) then
return true, string.format("Score/Length Exploit (Score:%d Len:%d)", score, #parts)
end
local onSpawnPoint = (isHost and head.x == 12 and head.y == 10) or (not isHost and head.x == 38 and head.y == 10)
if onSpawnPoint and score == 0 and #parts == 3 then
ac.lastHead = {x = head.x, y = head.y}
ac.lastScore = 0
ac.lastMoveTime = now
ac.strikes = 0
return false, nil
end
if ac.lastHead and (head.x ~= ac.lastHead.x or head.y ~= ac.lastHead.y) then
local dist = math.abs(head.x - ac.lastHead.x) + math.abs(head.y - ac.lastHead.y)
if dist > 1 then
return true, string.format("Teleport Hack (Dist:%d cells)", dist)
end
local dt = now - ac.lastMoveTime
if ac.lastMoveTime > 0 and 0.16 > dt then
ac.strikes = ac.strikes + 1
if ac.strikes >= 3 then
return true, string.format("Speedhack (dt:%.2fs, 3/3 strikes)", dt)
end
else
ac.strikes = math.max(0, ac.strikes - 1)
end
ac.lastMoveTime = now
end
ac.lastHead = {x = head.x, y = head.y}
ac.lastScore = score
return false, nil
end
local function drawStaticLayout()
gpu.setBackground(0x121212); gpu.fill(1, 1, w, h, " ")
gpu.setBackground(0x1A237E); gpu.fill(1, 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
gpu.set(3, 1, "=== OWNER MASTER SERVER (AC + APPELLATIONS + VIP) ===")
gpu.set(3, 2, string.format("SSID: %s.. | Game:%d | Mod:%d (%d/%d) | Don:%d", modem.address:sub(1, 12), PORT, MOD_PORT, #moderators, MAX_MODS, countTotalDonates()))
gpu.setBackground(0x263238); gpu.fill(1, 5, w, 1, " ")
gpu.setForeground(0xFFFFFF)
if viewMode == "SESSIONS" then
gpu.set(3, 5, "ID    HOST SSID          GUEST SSID         STATUS")
elseif viewMode == "REPORTS" then
gpu.set(3, 5, "ID    TARGET SSID        REASON")
elseif viewMode == "APPEALS" then
gpu.set(3, 5, "ID    BANNED SSID        APPELLATION (PRESS [ENTER] TO READ)")
elseif viewMode == "ACLOGS" then
gpu.set(3, 5, "ID    CHEATER SSID       ANTICHEAT DETECTION")
else
gpu.set(3, 5, "NUM   BANNED SSID / HWID           TYPE & DURATION")
end
gpu.setBackground(0x1A237E); gpu.fill(1, h - 1, w, 2, " ")
gpu.setForeground(0xFFFFFF)
if viewMode == "SESSIONS" then
gpu.set(3, h - 1, "[UP/DOWN] Sel  [E] End  [R] Reports  [P] Appellations [A] AC")
gpu.set(3, h,     "[X] End ALL    [L] Ban List          [M] Maint.       [Q] Quit")
elseif viewMode == "REPORTS" then
gpu.set(3, h - 1, "[UP/DOWN] Sel  [B] BAN Target  [D] Del Report   [S] Sessions")
gpu.set(3, h,     "[P] Appellations [A] AC Logs   [L] Ban List     [Q] Quit")
elseif viewMode == "APPEALS" then
gpu.set(3, h - 1, "[UP/DOWN] Sel  [ENTER] Read Full  [U] Unban     [D] Reject")
gpu.set(3, h,     "[S] Sessions   [R] Reports        [A] AC Logs   [L] Ban List")
elseif viewMode == "ACLOGS" then
gpu.set(3, h - 1, "[UP/DOWN] Sel  [C] Clear AC Logs  [S] Sessions")
gpu.set(3, h,     "[R] Reports    [P] Appellations   [L] Ban List  [Q] Quit")
else
gpu.set(3, h - 1, "[UP/DOWN] Sel  [U] UNBAN Player   [C] Clear ALL Bans")
gpu.set(3, h,     "[S] Sessions   [R] Reports        [P] Appellations [A] AC")
end
end
local function drawMaintenanceBar()
gpu.setBackground(0x212121); gpu.fill(1, 3, w, 1, " "); gpu.setForeground(0xFFFFFF)
gpu.set(3, 3, "[M] Maint:")
if maintenanceMode then
gpu.setForeground(0xFF5252); gpu.set(14, 3, "ON ")
else
gpu.setForeground(0x00E676); gpu.set(14, 3, "OFF")
end
gpu.setForeground(0x9E9E9E)
gpu.set(18, 3, string.format("Play:%d/%d", countPlaying(), MAX_PLAYING))
gpu.setForeground(#reports > 0 and 0xFFEB3B or 0x9E9E9E)
gpu.set(28, 3, string.format("[R]Rep:%d", #reports))
gpu.setForeground(#appeals > 0 and 0x00E5FF or 0x9E9E9E)
gpu.set(37, 3, string.format("[P]App:%d", #appeals))
gpu.setForeground(#acLogs > 0 and 0xFF8A80 or 0x9E9E9E)
gpu.set(46, 3, string.format("[A]AC:%d", #acLogs))
gpu.setForeground(0x9E9E9E)
gpu.set(54, 3, string.format("[L]Ban:%d", #getActiveBansList()))
end
local function drawMainList()
local listStartY, listEndY = 6, h - 3
local maxRows = listEndY - listStartY + 1
drawStaticLayout()
drawMaintenanceBar()
if viewMode == "SESSIONS" then
if #sessions == 0 then
for y = listStartY, listEndY do
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
if y == 11 then gpu.setForeground(0x757575); gpu.set(20, y, "No active sessions...") end
end
return
end
if selectedIndex > #sessions then selectedIndex = #sessions end
if 1 > selectedIndex then selectedIndex = 1 end
for row = 1, maxRows do
local y = listStartY + row - 1
local s = sessions[row]
if s then
local isSelected = (row == selectedIndex)
gpu.setBackground(isSelected and 0x37474F or 0x121212); gpu.fill(1, y, w, 1, " ")
gpu.setForeground(0xFFFFFF)
local hostShort = s.hostAddr:sub(1, 14) .. ".."
local guestShort = s.guestAddr and (s.guestAddr:sub(1, 14) .. "..") or "None            "
gpu.set(1, y, string.format("%s#%-4d %-18s %-18s", isSelected and "> " or "  ", s.id, hostShort, guestShort))
if s.status == "Waiting..." then gpu.setForeground(0x9E9E9E)
elseif s.status == "In Queue" or s.status == "Queued (2/2)" then gpu.setForeground(0xFFEB3B)
else gpu.setForeground(0x00E676) end
gpu.set(46, y, s.status)
else
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
end
end
elseif viewMode == "REPORTS" then
if #reports == 0 then
for y = listStartY, listEndY do
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
if y == 11 then gpu.setForeground(0x757575); gpu.set(21, y, "No player reports...") end
end
return
end
if selectedReportIndex > #reports then selectedReportIndex = #reports end
if 1 > selectedReportIndex then selectedReportIndex = 1 end
for row = 1, maxRows do
local y = listStartY + row - 1
local rep = reports[row]
if rep then
local isSelected = (row == selectedReportIndex)
gpu.setBackground(isSelected and 0x4E342E or 0x121212); gpu.fill(1, y, w, 1, " ")
gpu.setForeground(0xFFFFFF)
local targetShort = rep.targetAddr:sub(1, 15) .. ".."
local reasonShort = tostring(rep.reason or "Cheating"):sub(1, 34)
gpu.set(1, y, string.format("%s#%-4d %-18s %s", isSelected and "> " or "  ", rep.id, targetShort, reasonShort))
else
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
end
end
elseif viewMode == "APPEALS" then
if #appeals == 0 then
for y = listStartY, listEndY do
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
if y == 11 then gpu.setForeground(0x757575); gpu.set(19, y, "No unban appellations...") end
end
return
end
if selectedAppealIndex > #appeals then selectedAppealIndex = #appeals end
if 1 > selectedAppealIndex then selectedAppealIndex = 1 end
for row = 1, maxRows do
local y = listStartY + row - 1
local app = appeals[row]
if app then
local isSelected = (row == selectedAppealIndex)
gpu.setBackground(isSelected and 0x004D40 or 0x121212); gpu.fill(1, y, w, 1, " ")
gpu.setForeground(0xFFFFFF)
local addrShort = app.addr:sub(1, 15) .. ".."
local rawMsg = tostring(app.message or "Please unban")
local msgShort = (#rawMsg > 31) and (rawMsg:sub(1, 31) .. "...") or rawMsg
gpu.set(1, y, string.format("%s#%-4d %-18s %s", isSelected and "> " or "  ", app.id, addrShort, msgShort))
else
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
end
end
elseif viewMode == "ACLOGS" then
if #acLogs == 0 then
for y = listStartY, listEndY do
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
if y == 11 then gpu.setForeground(0x757575); gpu.set(19, y, "Anticheat logs are clean...") end
end
return
end
if selectedAcIndex > #acLogs then selectedAcIndex = #acLogs end
if 1 > selectedAcIndex then selectedAcIndex = 1 end
for row = 1, maxRows do
local y = listStartY + row - 1
local log = acLogs[row]
if log then
local isSelected = (row == selectedAcIndex)
gpu.setBackground(isSelected and 0x4A148C or 0x121212); gpu.fill(1, y, w, 1, " ")
gpu.setForeground(0xFF8A80)
local addrShort = log.addr:sub(1, 15) .. ".."
local detShort = string.format("[D%d] %s", log.day or 0, tostring(log.reason)):sub(1, 34)
gpu.set(1, y, string.format("%s#%-4d %-18s %s", isSelected and "> " or "  ", log.id, addrShort, detShort))
else
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
end
end
else
local activeBans = getActiveBansList()
if #activeBans == 0 then
for y = listStartY, listEndY do
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
if y == 11 then gpu.setForeground(0x757575); gpu.set(21, y, "Ban list is empty...") end
end
return
end
if selectedBanIndex > #activeBans then selectedBanIndex = #activeBans end
if 1 > selectedBanIndex then selectedBanIndex = 1 end
for row = 1, maxRows do
local y = listStartY + row - 1
local b = activeBans[row]
if b then
local isSelected = (row == selectedBanIndex)
gpu.setBackground(isSelected and 0x3E2723 or 0x121212); gpu.fill(1, y, w, 1, " ")
gpu.setForeground(0xFFFFFF)
local idInfo = (b.mode == "HWID") and (b.addr:sub(1, 11) .. "..[" .. b.hwid:sub(1, 9) .. "]") or (b.addr:sub(1, 22) .. "..")
local durTxt = (b.status == "UNLIMITED") and ("UNLIMITED [" .. b.mode .. "]") or (b.status .. "d [" .. b.mode .. "]")
gpu.set(1, y, string.format("%s#%-4d %-26s %s", isSelected and "> " or "  ", row, idInfo, durTxt))
else
gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
end
end
end
end
local function showFullAppealModal(app)
local boxX, boxY, boxW, boxH = 5, 4, w - 8, 16
gpu.setBackground(0x004D40); gpu.setForeground(0xFFFFFF)
gpu.fill(boxX, boxY, boxW, boxH, " ")
gpu.setBackground(0x00251A); gpu.fill(boxX, boxY, boxW, 1, " ")
gpu.set(boxX + 2, boxY, string.format("=== APPELLATION #%d (FULL TEXT) ===", app.id))
gpu.setBackground(0x004D40); gpu.setForeground(0x9E9E9E)
gpu.set(boxX + 2, boxY + 2, "Player SSID: " .. tostring(app.addr):sub(1, 36))
gpu.set(boxX + 2, boxY + 3, "Ban Reason:  " .. tostring(app.banInfo or "Network Ban"):sub(1, 36))
gpu.setForeground(0xFFEB3B)
gpu.set(boxX + 2, boxY + 5, "Message:")
gpu.setBackground(0x121212); gpu.fill(boxX + 2, boxY + 6, boxW - 4, 6, " ")
gpu.setForeground(0xFFFFFF)
local fullText = tostring(app.message or "")
local lineLen = boxW - 6
for lineIdx = 0, 4 do
local chunk = fullText:sub(lineIdx * lineLen + 1, (lineIdx + 1) * lineLen)
if chunk ~= "" then
gpu.set(boxX + 3, boxY + 7 + lineIdx, chunk)
end
end
gpu.setBackground(0x004D40); gpu.setForeground(0x00E676)
gpu.set(boxX + 2, boxY + 14, "[U] Approve & Unban   [D] Reject   [ESC] Back")
while true do
local ev, _, char, code = event.pull("key_down")
if ev == "key_down" then
if code == keyboard.keys.u or char == 117 then return "UNBAN"
elseif code == keyboard.keys.d or char == 100 then return "REJECT"
elseif code == keyboard.keys.escape or code == keyboard.keys.enter or char == 13 or code == keyboard.keys.q then
return "BACK"
end
end
end
end
local function promptTimeBanDuration()
local items = {
{label = "1. 2 days", days = 2},
{label = "2. 6 days", days = 6},
{label = "3. 1 week (7d)", days = 7},
{label = "4. 3 weeks (21d)", days = 21},
{label = "5. 7 weeks (49d)", days = 49},
{label = "6. 1 month (30d)", days = 30},
{label = "7. 4 months (120d)", days = 120},
{label = "8. 7 months (210d)", days = 210},
{label = "9. 1 year (365d)", days = 365}
}
local sel = 1
local function render()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
gpu.fill(10, 4, w - 20, 15, " ")
gpu.set(13, 5, "=== SELECT TIME BAN DURATION ===")
for i, it in ipairs(items) do
local isSel = (i == sel)
gpu.setBackground(isSel and 0x37474F or 0x1A237E)
gpu.fill(12, 6 + i, w - 24, 1, " ")
gpu.setForeground(isSel and 0x00E676 or 0xFFFFFF)
gpu.set(13, 6 + i, (isSel and "> " or "  ") .. it.label)
end
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFEB3B)
gpu.set(13, 17, "[UP/DOWN] Move  [ENTER] Select  [ESC] Cancel")
end
render()
while true do
local ev, _, char, code = event.pull("key_down")
if ev == "key_down" then
if code == keyboard.keys.up then sel = (sel > 1) and (sel - 1) or #items; render()
elseif code == keyboard.keys.down then sel = (#items > sel) and (sel + 1) or 1; render()
elseif code == keyboard.keys.enter or char == 13 then return items[sel].days
elseif code == keyboard.keys.q or code == keyboard.keys.escape or char == 113 then return nil
elseif char and char >= 49 and 57 >= char then return items[char - 48].days end
end
end
end
local function promptDurationType(targetAddr, banMode)
local sel = 1
local function render()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
gpu.fill(8, 6, w - 16, 11, " ")
gpu.set(10, 7, "=== " .. banMode .. " BAN: " .. targetAddr:sub(1, 18) .. ".. ===")
gpu.setBackground(sel == 1 and 0x37474F or 0x1A237E)
gpu.fill(10, 10, w - 20, 1, " ")
gpu.setForeground(sel == 1 and 0x00E676 or 0xFFFFFF)
gpu.set(11, 10, (sel == 1 and "> " or "  ") .. "1. Unlimited Ban (Permanent)")
gpu.setBackground(sel == 2 and 0x37474F or 0x1A237E)
gpu.fill(10, 12, w - 20, 1, " ")
gpu.setForeground(sel == 2 and 0x00E676 or 0xFFFFFF)
gpu.set(11, 12, (sel == 2 and "> " or "  ") .. "2. Time Ban (Select Duration)")
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFEB3B)
gpu.set(11, 15, "[UP/DOWN] Move  [ENTER] Select  [ESC] Cancel")
end
render()
while true do
local ev, _, char, code = event.pull("key_down")
if ev == "key_down" then
if code == keyboard.keys.up or code == keyboard.keys.down then sel = (sel == 1) and 2 or 1; render()
elseif code == keyboard.keys.enter or char == 13 then
if sel == 1 then return -1 else return promptTimeBanDuration() end
elseif code == keyboard.keys.one or char == 49 then return -1
elseif code == keyboard.keys.two or char == 50 then return promptTimeBanDuration()
elseif code == keyboard.keys.q or code == keyboard.keys.escape or char == 113 then return nil end
end
end
end
local function promptBanMenu(targetAddr)
local sel = 1
local function render()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
gpu.fill(8, 6, w - 16, 11, " ")
gpu.set(10, 7, "=== SELECT BAN TYPE: " .. targetAddr:sub(1, 14) .. ".. ===")
gpu.setBackground(sel == 1 and 0x37474F or 0x1A237E)
gpu.fill(10, 10, w - 20, 1, " ")
gpu.setForeground(sel == 1 and 0x00E676 or 0xFFFFFF)
gpu.set(11, 10, (sel == 1 and "> " or "  ") .. "1. NET Ban (Network SSID Only)")
gpu.setBackground(sel == 2 and 0x37474F or 0x1A237E)
gpu.fill(10, 12, w - 20, 1, " ")
gpu.setForeground(sel == 2 and 0xFF5252 or 0xFFFFFF)
gpu.set(11, 12, (sel == 2 and "> " or "  ") .. "2. HWID Ban (Hardware + Error)")
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFEB3B)
gpu.set(11, 15, "[UP/DOWN] Move  [ENTER] Next  [ESC] Cancel")
end
render()
while true do
local ev, _, char, code = event.pull("key_down")
if ev == "key_down" then
if code == keyboard.keys.up or code == keyboard.keys.down then
sel = (sel == 1) and 2 or 1; render()
elseif code == keyboard.keys.enter or char == 13 then
local mode = (sel == 1) and "NET" or "HWID"
local days = promptDurationType(targetAddr, mode)
if days ~= nil then return days, mode end
render()
elseif code == keyboard.keys.one or char == 49 then
local days = promptDurationType(targetAddr, "NET")
if days ~= nil then return days, "NET" end
render()
elseif code == keyboard.keys.two or char == 50 then
local days = promptDurationType(targetAddr, "HWID")
if days ~= nil then return days, "HWID" end
render()
elseif code == keyboard.keys.q or code == keyboard.keys.escape or char == 113 then
return nil, nil
end
end
end
end
local function promptUnbanConfirm(targetAddr)
local sel = 1
local function render()
gpu.setBackground(0x1A237E); gpu.setForeground(0xFFFFFF)
gpu.fill(10, 7, w - 20, 10, " ")
gpu.set(12, 8, "Are you sure you want to unban?")
gpu.setForeground(0x9E9E9E)
gpu.set(12, 9, "SSID: " .. targetAddr:sub(1, 28) .. "..")
gpu.setBackground(sel == 1 and 0x37474F or 0x1A237E)
gpu.fill(12, 11, w - 24, 1, " ")
gpu.setForeground(sel == 1 and 0xFFEB3B or 0xFFFFFF)
gpu.set(13, 11, (sel == 1 and "> " or "  ") .. "1. No")
gpu.setBackground(sel == 2 and 0x37474F or 0x1A237E)
gpu.fill(12, 13, w - 24, 1, " ")
gpu.setForeground(sel == 2 and 0x00E676 or 0xFFFFFF)
gpu.set(13, 13, (sel == 2 and "> " or "  ") .. "2. Yes (Unban)")
gpu.setBackground(0x1A237E); gpu.setForeground(0x9E9E9E)
gpu.set(12, 15, "[UP/DOWN] Select   [ENTER] Confirm")
end
render()
while true do
local ev, _, char, code = event.pull("key_down")
if ev == "key_down" then
if code == keyboard.keys.up or code == keyboard.keys.down then sel = (sel == 1) and 2 or 1; render()
elseif code == keyboard.keys.enter or char == 13 then return (sel == 2)
elseif code == keyboard.keys.one or char == 49 or code == keyboard.keys.q or code == keyboard.keys.escape then return false
elseif code == keyboard.keys.two or char == 50 then return true end
end
end
end
local function approveAppealAndUnban(appIndex)
local app = appeals[appIndex]
if not app then return end
if promptUnbanConfirm(app.addr) then
unbanPlayer(app.addr)
for i = #reports, 1, -1 do
if reports[i].targetAddr == app.addr then table.remove(reports, i) end
end
table.remove(appeals, appIndex)
syncAllModerators()
end
end
local function endSession(index, reasonCmd)
local s = sessions[index]
if not s then return end
local msg = reasonCmd or "FORCE_STOP"
if s.hostAddr then modem.send(s.hostAddr, PORT, msg) end
if s.guestAddr then modem.send(s.guestAddr, PORT, msg) end
table.remove(sessions, index)
promoteQueue()
uiDirty = true
end
local function handleEvent(ev, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
local now = computer.uptime()
if ev == "key_down" then
local char, code = a2, a3
if not code then return end
if code == keyboard.keys.s then
viewMode = "SESSIONS"; drawMainList()
elseif code == keyboard.keys.r then
viewMode = (viewMode == "REPORTS") and "SESSIONS" or "REPORTS"; drawMainList()
elseif code == keyboard.keys.p then
viewMode = (viewMode == "APPEALS") and "SESSIONS" or "APPEALS"; drawMainList()
elseif code == keyboard.keys.a then
viewMode = (viewMode == "ACLOGS") and "SESSIONS" or "ACLOGS"; drawMainList()
elseif code == keyboard.keys.l then
viewMode = (viewMode == "BANLIST") and "SESSIONS" or "BANLIST"; drawMainList()
elseif code == keyboard.keys.up then
if viewMode == "SESSIONS" then selectedIndex = math.max(1, selectedIndex - 1)
elseif viewMode == "REPORTS" then selectedReportIndex = math.max(1, selectedReportIndex - 1)
elseif viewMode == "APPEALS" then selectedAppealIndex = math.max(1, selectedAppealIndex - 1)
elseif viewMode == "ACLOGS" then selectedAcIndex = math.max(1, selectedAcIndex - 1)
else selectedBanIndex = math.max(1, selectedBanIndex - 1) end
drawMainList()
elseif code == keyboard.keys.down then
if viewMode == "SESSIONS" then selectedIndex = math.min(#sessions, selectedIndex + 1)
elseif viewMode == "REPORTS" then selectedReportIndex = math.min(#reports, selectedReportIndex + 1)
elseif viewMode == "APPEALS" then selectedAppealIndex = math.min(#appeals, selectedAppealIndex + 1)
elseif viewMode == "ACLOGS" then selectedAcIndex = math.min(#acLogs, selectedAcIndex + 1)
else selectedBanIndex = math.min(#getActiveBansList(), selectedBanIndex + 1) end
drawMainList()
elseif (code == keyboard.keys.enter or char == 13) and viewMode == "APPEALS" then
local app = appeals[selectedAppealIndex]
if app then
local action = showFullAppealModal(app)
if action == "UNBAN" then
approveAppealAndUnban(selectedAppealIndex)
elseif action == "REJECT" then
table.remove(appeals, selectedAppealIndex)
end
drawMainList()
end
elseif code == keyboard.keys.b and viewMode == "REPORTS" then
local rep = reports[selectedReportIndex]
if rep then
local chosenDays, chosenMode = promptBanMenu(rep.targetAddr)
if chosenDays ~= nil then
executeBanOnTarget(rep.targetAddr, chosenDays, chosenMode)
end
drawMainList()
end
elseif code == keyboard.keys.d then
if viewMode == "REPORTS" and #reports > 0 then
table.remove(reports, selectedReportIndex)
syncAllModerators()
drawMainList()
elseif viewMode == "APPEALS" and #appeals > 0 then
table.remove(appeals, selectedAppealIndex)
drawMainList()
end
elseif code == keyboard.keys.u then
if viewMode == "BANLIST" then
local activeBans = getActiveBansList()
local targetBan = activeBans[selectedBanIndex]
if targetBan then
if promptUnbanConfirm(targetBan.addr) then
unbanPlayer(targetBan.addr)
for i = #reports, 1, -1 do
if reports[i].targetAddr == targetBan.addr then table.remove(reports, i) end
end
for i = #appeals, 1, -1 do
if appeals[i].addr == targetBan.addr then table.remove(appeals, i) end
end
syncAllModerators()
end
drawMainList()
end
elseif viewMode == "APPEALS" and #appeals > 0 then
approveAppealAndUnban(selectedAppealIndex)
drawMainList()
end
elseif code == keyboard.keys.m then
maintenanceMode = not maintenanceMode
if maintenanceMode then while #sessions > 0 do endSession(1, "server_m") end end
modem.broadcast(PORT, maintenanceMode and "server_m" or "server_is_alive")
drawMainList(); uiDirty = false
elseif code == keyboard.keys.e and viewMode == "SESSIONS" then
if #sessions > 0 then endSession(selectedIndex, "FORCE_STOP"); drawMainList(); uiDirty = false end
elseif code == keyboard.keys.x and viewMode == "SESSIONS" then
while #sessions > 0 do endSession(1, "FORCE_STOP") end; drawMainList(); uiDirty = false
elseif code == keyboard.keys.c then
if viewMode == "ACLOGS" then
acLogs = {}
local f = io.open(AC_LOG_FILE, "w")
if f then f:close() end
drawMainList()
elseif viewMode == "BANLIST" then
banList = {}
saveBanList()
syncAllModerators()
drawMainList()
end
elseif code == keyboard.keys.q then
while #sessions > 0 do endSession(1, "FORCE_STOP") end
for _, m in ipairs(moderators) do modem.send(m.addr, MOD_PORT, "MASTER_SHUTDOWN") end
modem.broadcast(PORT, "MASTER_SHUTDOWN")
gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear(); os.exit()
end
elseif ev == "modem_message" then
local sender, port, cmd, arg1, arg2, arg3, arg4, arg5 = a2, a3, a5, a6, a7, a8, a9, a10
if port == MOD_PORT then
local mIdx = findModIndex(sender)
if cmd == "MOD_CONNECT" then
if mIdx then
moderators[mIdx].lastSeen = now
local repStr, banStr = serializeModData()
modem.send(sender, MOD_PORT, "MOD_ACCEPTED", mIdx, repStr, banStr)
elseif MAX_MODS > #moderators then
table.insert(moderators, {addr = sender, lastSeen = now})
local repStr, banStr = serializeModData()
modem.send(sender, MOD_PORT, "MOD_ACCEPTED", #moderators, repStr, banStr)
uiDirty = true
else
modem.send(sender, MOD_PORT, "MOD_SLOTS_FULL")
end
elseif mIdx then
moderators[mIdx].lastSeen = now
if cmd == "MOD_HEARTBEAT" then
local repStr, banStr = serializeModData()
modem.send(sender, MOD_PORT, "MOD_SYNC", repStr, banStr)
elseif cmd == "MOD_DISCONNECT" then
table.remove(moderators, mIdx); uiDirty = true
elseif cmd == "MOD_BAN" and arg1 then
executeBanOnTarget(tostring(arg1), tonumber(arg2), tostring(arg3 or "NET"))
elseif cmd == "MOD_UNBAN" and arg1 then
local tAddr = tostring(arg1)
unbanPlayer(tAddr)
for i = #reports, 1, -1 do
if reports[i].targetAddr == tAddr then table.remove(reports, i) end
end
syncAllModerators(); uiDirty = true
elseif cmd == "MOD_DEL_REPORT" and arg1 then
local rId = tonumber(arg1)
for i = #reports, 1, -1 do
if reports[i].id == rId then table.remove(reports, i); break end
end
syncAllModerators(); uiDirty = true
end
end
return
end
if port ~= PORT then return end
if cmd == "DONATE_HELLO" then
modem.send(sender, PORT, maintenanceMode and "server_m" or "MASTER_ONLINE")
return
elseif cmd == "DONATE_SUCCESS" then
local reqId = tostring(arg1 or "")
local buyerAddr = tostring(arg2 or "")
local itemCode = tostring(arg3 or "")
grantDonateToNet(buyerAddr, itemCode)
modem.send(sender, PORT, "DONATE_ACK", reqId)
modem.send(buyerAddr, PORT, "APPLY_DONATE", itemCode, getDonateStringForNet(buyerAddr))
return
elseif cmd == "DONATE_REVOKE" then
local reqId = tostring(arg1 or "")
local targetAddr = tostring(arg2 or "")
local itemCode = tostring(arg3 or "")
revokeDonateFromNet(targetAddr, itemCode)
modem.send(sender, PORT, "DONATE_ACK", reqId)
modem.send(targetAddr, PORT, "REVOKE_DONATE", itemCode, getDonateStringForNet(targetAddr))
return
end
local clientHwid = nil
if cmd == "PING_MASTER" or cmd == "GET_SERVERS" or cmd == "CREATE_SERVER" or cmd == "SYNC_MY_DONATES" then
clientHwid = arg1
elseif cmd == "JOIN_SERVER" or cmd == "SEND_APPEAL" then
clientHwid = arg2
end
local banSt, banType = getBanStatus(sender, clientHwid)
if cmd == "SEND_APPEAL" then
local exists = false
for _, a in ipairs(appeals) do
if a.addr == sender then exists = true; break end
end
if exists then
modem.send(sender, PORT, "APPEAL_EXISTS")
else
local bInfoText = banSt and (banSt == "UNLIMITED" and "Unlimited Ban" or (banSt .. "d Ban")) or "Ban"
table.insert(appeals, {
id = nextAppealId,
addr = sender,
banInfo = bInfoText,
message = tostring(arg1 or "Please unban me")
})
nextAppealId = nextAppealId + 1
modem.send(sender, PORT, "APPEAL_RECEIVED")
uiDirty = true
end
return
end
if banSt then
if banType == "HWID" then
modem.send(sender, PORT, "HWID_BLOCKED")
else
modem.send(sender, PORT, "YOU_BANNED", banSt)
end
return
end
if cmd == "PING_MASTER" then
modem.send(sender, PORT, maintenanceMode and "server_m" or "server_is_alive", getDonateStringForNet(sender))
elseif cmd == "SYNC_MY_DONATES" then
modem.send(sender, PORT, "DONATE_LIST", getDonateStringForNet(sender))
elseif cmd == "SEND_REPORT" then
local _, s = findSessionByAddr(sender)
local targetAddr = arg1
if (not targetAddr or targetAddr == "") and s then
targetAddr = (s.hostAddr == sender) and s.guestAddr or s.hostAddr
end
if targetAddr and targetAddr ~= "" and targetAddr ~= sender then
table.insert(reports, {
id = nextReportId,
targetAddr = tostring(targetAddr),
reporterAddr = sender,
reason = tostring(arg2 or "Cheating / Exploit")
})
nextReportId = nextReportId + 1
syncAllModerators()
uiDirty = true
end
elseif cmd == "GET_SERVERS" then
if maintenanceMode then
modem.send(sender, PORT, "server_m")
else
local available = {}
for _, s in ipairs(sessions) do
if s.guestAddr == nil and (s.status == "Waiting..." or s.status == "In Queue") then
table.insert(available, s.id .. "|" .. s.hostAddr .. "|" .. s.status)
end
end
modem.send(sender, PORT, "SERVER_LIST", table.concat(available, ";"), getDonateStringForNet(sender))
end
elseif cmd == "CREATE_SERVER" then
if maintenanceMode then modem.send(sender, PORT, "server_m"); return end
local oldIdx = findSessionByAddr(sender)
if oldIdx then table.remove(sessions, oldIdx) end
if #sessions >= MAX_TOTAL_ROOMS then
modem.send(sender, PORT, "SERVER_FULL")
return
end
local busyCount = 0
for _, s in ipairs(sessions) do
if s.status == "Playing" or s.status == "Waiting..." then busyCount = busyCount + 1 end
end
local initStatus = (MAX_PLAYING > busyCount) and "Waiting..." or "In Queue"
local newRoom = {
id = nextRoomId,
hostAddr = sender,
guestAddr = nil,
status = initStatus,
lastHost = now,
lastGuest = now,
lastRelayHost = 0,
lastRelayGuest = 0,
acHost = {lastMoveTime = 0, strikes = 0, lastHead = nil, lastScore = 0},
acGuest = {lastMoveTime = 0, strikes = 0, lastHead = nil, lastScore = 0}
}
nextRoomId = nextRoomId + 1
table.insert(sessions, newRoom)
modem.send(sender, PORT, "SERVER_CREATED", newRoom.id, initStatus, getQueuePos(newRoom.id))
uiDirty = true
elseif cmd == "WAIT_HEARTBEAT" then
local _, s = findSessionByAddr(sender)
if s then
if s.hostAddr == sender then s.lastHost = now
elseif s.guestAddr == sender then s.lastGuest = now end
modem.send(sender, PORT, "ROOM_STATUS", s.status, getQueuePos(s.id), s.guestAddr ~= nil)
end
elseif cmd == "JOIN_SERVER" then
if maintenanceMode then modem.send(sender, PORT, "server_m"); return end
local roomId = tonumber(arg1)
local joined = false
for _, s in ipairs(sessions) do
if s.id == roomId and s.guestAddr == nil and s.hostAddr ~= sender then
s.guestAddr = sender
s.lastGuest = now
joined = true
if MAX_PLAYING > countPlaying() then
s.status = "Playing"
s.lastHost = now
modem.send(s.hostAddr, PORT, "START_MATCH", s.guestAddr)
modem.send(s.guestAddr, PORT, "START_MATCH", s.hostAddr)
else
s.status = "Queued (2/2)"
local qPos = getQueuePos(s.id)
modem.send(s.guestAddr, PORT, "JOINED_QUEUE", qPos)
modem.send(s.hostAddr, PORT, "ROOM_STATUS", s.status, qPos, true)
end
uiDirty = true
break
end
end
if not joined then modem.send(sender, PORT, "JOIN_FAILED") end
elseif cmd == "GAME_STATE" then
local idx, s = findSessionByAddr(sender)
if idx and s and s.status == "Playing" then
local isHost = (sender == s.hostAddr)
local isCheat, cheatReason = checkAntiCheat(s, isHost, arg1, arg4, now)
if isCheat then
addAcLog(sender, cheatReason)
executeBanOnTarget(sender, nil, "NET")
return
end
if isHost then
s.lastHost = now
if now - s.lastRelayHost >= 0.22 then
s.lastRelayHost = now
if s.guestAddr then modem.send(s.guestAddr, PORT, "PEER_STATE", arg1, arg2, arg3, arg4, arg5) end
end
else
s.lastGuest = now
if now - s.lastRelayGuest >= 0.22 then
s.lastRelayGuest = now
if s.hostAddr then modem.send(s.hostAddr, PORT, "PEER_STATE", arg1, arg2, arg3, arg4, arg5) end
end
end
end
elseif cmd == "LEAVE_SESSION" then
local idx, s = findSessionByAddr(sender)
if idx and s then
if s.status == "Queued (2/2)" and sender == s.guestAddr then
s.guestAddr = nil
s.status = (MAX_PLAYING > countPlaying()) and "Waiting..." or "In Queue"
if s.hostAddr then modem.send(s.hostAddr, PORT, "ROOM_STATUS", s.status, getQueuePos(s.id), false) end
else
local other = (sender == s.hostAddr) and s.guestAddr or s.hostAddr
if other then modem.send(other, PORT, "PEER_LEFT") end
table.remove(sessions, idx)
promoteQueue()
end
uiDirty = true
end
end
end
end
drawMainList()
modem.broadcast(PORT, "MASTER_ONLINE")
local lastPulseTime = computer.uptime()
local lastUiCheckTime = computer.uptime()
while true do
local ev, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = event.pull(0.05)
if ev then
handleEvent(ev, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10)
local processed = 0
while 80 > processed do
local qEv, qa1, qa2, qa3, qa4, qa5, qa6, qa7, qa8, qa9, qa10 = event.pull(0)
if not qEv then break end
handleEvent(qEv, qa1, qa2, qa3, qa4, qa5, qa6, qa7, qa8, qa9, qa10)
processed = processed + 1
end
end
local now = computer.uptime()
if now - lastPulseTime >= 2.0 then
lastPulseTime = now
modem.broadcast(PORT, maintenanceMode and "server_m" or "server_is_alive")
end
if now - lastUiCheckTime >= 1.5 then
lastUiCheckTime = now
for i = #sessions, 1, -1 do
local s = sessions[i]
local limit = (s.status == "Playing") and 14.0 or 8.5
if (now - s.lastHost > limit) or (s.guestAddr and now - s.lastGuest > limit) then
local other = (now - s.lastHost > limit) and s.guestAddr or s.hostAddr
if other then modem.send(other, PORT, "PEER_LEFT") end
table.remove(sessions, i)
promoteQueue()
uiDirty = true
end
end
for i = #moderators, 1, -1 do
if now - moderators[i].lastSeen > 10.0 then
table.remove(moderators, i)
uiDirty = true
end
end
if uiDirty then
drawMainList()
uiDirty = false
end
end
end
