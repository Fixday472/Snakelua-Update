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

local transposer = component.isAvailable("transposer") and component.transposer or nil
local gpu = component.gpu

local BANK_PORT = 2030
local DB_FILE = "/home/bank_accounts.db"
local GAME_DAY_SEC = 86400
local CARD_LIFETIME_DAYS = 30
local DIAMOND_RATE_USD = 10 -- 1 алмаз = 10$

modem.open(BANK_PORT)

local origW, origH = gpu.getResolution()
local w, h = 64, 24
gpu.setResolution(w, h)

local accounts = {} -- [cardNum] = { expDay = N, cvc = "123", balance = 0 }
local statusBanner = "ATM Ready (1 Diamond = 10$). [N] New Card | [D] Deposit"

local function getCurrentGameDay()
  return math.floor(os.time() / GAME_DAY_SEC)
end

local function loadAccounts()
  accounts = {}
  if not fs.exists(DB_FILE) then return end
  local f = io.open(DB_FILE, "r")
  if not f then return end
  for line in f:lines() do
    local cNum, exp, cvc, bal = line:match("^(%d+)|(%d+)|(%d+)|(%d+)$")
    if cNum and #cNum == 16 then
      accounts[cNum] = {
        expDay = tonumber(exp) or 0,
        cvc = cvc,
        balance = tonumber(bal) or 0
      }
    end
  end
  f:close()
end

local function saveAccounts()
  local f = io.open(DB_FILE, "w")
  if not f then return end
  for cNum, acc in pairs(accounts) do
    f:write(string.format("%s|%d|%s|%d\n", cNum, acc.expDay, acc.cvc, acc.balance))
  end
  f:close()
end

local function generateCardNumber()
  while true do
    local num = "4276"
    for i = 1, 12 do
      num = num .. string.format("%d", math.random(0, 9))
    end
    if not accounts[num] then return num end
  end
end

local function formatCard(cNum)
  return cNum:sub(1, 4) .. " " .. cNum:sub(5, 8) .. " " .. cNum:sub(9, 12) .. " " .. cNum:sub(13, 16)
end

local function createNewCard()
  local newNum = generateCardNumber()
  local expDay = getCurrentGameDay() + CARD_LIFETIME_DAYS
  local cvc = string.format("%03d", math.random(100, 999))
  accounts[newNum] = {expDay = expDay, cvc = cvc, balance = 0}
  saveAccounts()
  return newNum, expDay, cvc
end

local function collectDiamondsFromDispenser()
  if not transposer then return 0, "Transposer not connected!" end
  local dispenserSide, vaultSide = nil, nil
  for side = 0, 5 do
    local invName = transposer.getInventoryName(side)
    if invName then
      local low = invName:lower()
      if low:find("dispenser") or low:find("dropper") then dispenserSide = side
      elseif low:find("chest") or low:find("barrel") or low:find("shulker") then vaultSide = side end
    end
  end
  if not dispenserSide then return 0, "Dispenser not found!" end

  local total = 0
  local slots = transposer.getInventorySize(dispenserSide) or 9
  for slot = 1, slots do
    local stack = transposer.getStackInSlot(dispenserSide, slot)
    if stack and stack.name == "minecraft:diamond" and stack.size > 0 then
      local moved = vaultSide and transposer.transferItem(dispenserSide, vaultSide, stack.size, slot) or stack.size
      total = total + moved
    end
  end
  if total == 0 then return 0, "No Diamonds in Dispenser!" end
  return total, "OK"
end

loadAccounts()

local function promptCardNumberForDeposit()
  local buf = ""
  local function render()
    gpu.setBackground(0x004D40); gpu.setForeground(0xFFFFFF)
    gpu.fill(8, 8, w - 16, 7, " ")
    gpu.set(10, 9, "=== ПОПОЛНЕНИЕ КАРТЫ (1 АЛМАЗ = 10$) ===")
    gpu.set(10, 11, "Введите номер карты ([ENTER] / [ESC]):")
    gpu.setBackground(0x000000); gpu.fill(10, 12, w - 20, 1, " ")
    gpu.setForeground(0xFFEB3B); gpu.set(11, 12, "> " .. buf .. "_")
  end
  render()
  while true do
    local ev, _, char, code = event.pull("key_down")
    if ev == "key_down" then
      if code == keyboard.keys.escape then return nil
      elseif code == keyboard.keys.back and #buf > 0 then buf = buf:sub(1, -2); render()
      elseif code == keyboard.keys.enter or char == 13 then
        return buf:gsub("%s+", "")
      elseif char and ((char >= 48 and 57 >= char) or char == 32) and 19 > #buf then
        buf = buf .. string.char(char); render()
      end
    end
  end
end

local function drawBankUI()
  local curDay = getCurrentGameDay()
  gpu.setBackground(0x121212); gpu.fill(1, 1, w, h, " ")
  gpu.setBackground(0x004D40); gpu.fill(1, 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 1, "=== DIAMOND BANK & ATM SERVER (1 DIA = 10$) ===")
  gpu.set(3, 2, string.format("Game Day: %d | Transposer: %s | Port: %d", curDay, transposer and "ONLINE" or "MISSING", BANK_PORT))

  gpu.setBackground(0x212121); gpu.fill(1, 3, w, 1, " "); gpu.setForeground(0xFFEB3B)
  gpu.set(3, 3, statusBanner:sub(1, 58))

  gpu.setBackground(0x263238); gpu.fill(1, 5, w, 1, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, 5, "CARD NUMBER           EXPIRES     CVC   BALANCE ($)")

  local row = 0
  for cNum, acc in pairs(accounts) do
    row = row + 1
    if 15 >= row then
      local y = 5 + row
      local expired = (curDay > acc.expDay)
      gpu.setBackground(0x121212); gpu.fill(1, y, w, 1, " ")
      gpu.setForeground(expired and 0xFF5252 or 0xFFFFFF)
      local expTxt = expired and ("EXP(" .. acc.expDay .. ")") or ("Day " .. acc.expDay)
      gpu.set(3, y, string.format("%-21s %-11s %-5s %d$", formatCard(cNum), expTxt, acc.cvc, acc.balance))
    end
  end
  if row == 0 then
    gpu.setForeground(0x757575); gpu.set(18, 11, "No cards created yet...")
  end

  gpu.setBackground(0x004D40); gpu.fill(1, h - 1, w, 2, " "); gpu.setForeground(0xFFFFFF)
  gpu.set(3, h - 1, "[N] Create New Card     [D] Deposit Diamonds (1 DIA = 10$)")
  gpu.set(3, h,     "[Q] Shutdown Bank")
end

drawBankUI()

while true do
  local ev, a1, a2, a3, a4, a5, a6, a7, a8, a9 = event.pull(0.25)
  if ev == "key_down" then
    local code = a3
    if code == keyboard.keys.q then
      gpu.setBackground(0x000000); gpu.setForeground(0xFFFFFF); gpu.setResolution(origW, origH); term.clear(); os.exit()
    elseif code == keyboard.keys.n then
      local cNum, exp, cvc = createNewCard()
      statusBanner = string.format("NEW CARD: %s | Exp: Day %d | CVC: %s", formatCard(cNum), exp, cvc)
      drawBankUI()
    elseif code == keyboard.keys.d then
      local targetCard = promptCardNumberForDeposit()
      if targetCard then
        if not accounts[targetCard] then
          statusBanner = "Error: Card number not found!"
        elseif getCurrentGameDay() > accounts[targetCard].expDay then
          statusBanner = "Error: Card EXPIRED! Create a new card."
        else
          local diamonds, msg = collectDiamondsFromDispenser()
          if diamonds > 0 then
            local usdAdded = diamonds * DIAMOND_RATE_USD
            accounts[targetCard].balance = accounts[targetCard].balance + usdAdded
            saveAccounts()
            statusBanner = string.format("+%d DIA (+%d$) -> %s (Bal: %d$)", diamonds, usdAdded, formatCard(targetCard), accounts[targetCard].balance)
          else
            statusBanner = msg
          end
        end
      end
      drawBankUI()
    end

  elseif ev == "modem_message" then
    local sender, port, cmd, arg1, arg2, arg3, arg4, arg5 = a2, a3, a5, a6, a7, a8, a9
    if port == BANK_PORT then
      local curDay = getCurrentGameDay()
      if cmd == "BANK_PING" then
        modem.send(sender, BANK_PORT, "bank_is_alive")
      elseif cmd == "BANK_PAY" then
        local cleanNum = tostring(arg1 or ""):gsub("%s+", "")
        local inputExp = tonumber(arg2) or 0
        local inputCvc = tostring(arg3 or "")
        local priceUsd = tonumber(arg4) or 0
        local reqId = tostring(arg5 or "")

        local acc = accounts[cleanNum]
        if not acc then
          modem.send(sender, BANK_PORT, "BANK_PAY_FAIL", "Card not found!", reqId)
        elseif curDay > acc.expDay then
          modem.send(sender, BANK_PORT, "BANK_PAY_FAIL", "Card EXPIRED! Get a new card.", reqId)
        elseif inputExp ~= acc.expDay then
          modem.send(sender, BANK_PORT, "BANK_PAY_FAIL", "Wrong Expiration Day!", reqId)
        elseif inputCvc ~= acc.cvc then
          modem.send(sender, BANK_PORT, "BANK_PAY_FAIL", "Invalid CVC code!", reqId)
        elseif priceUsd > acc.balance then
          modem.send(sender, BANK_PORT, "BANK_PAY_FAIL", "Not enough USD ($)! Need " .. priceUsd .. "$", reqId)
        else
          acc.balance = acc.balance - priceUsd
          saveAccounts()
          statusBanner = string.format("Paid -%d$ from %s (Bal: %d$)", priceUsd, formatCard(cleanNum), acc.balance)
          drawBankUI()
          modem.send(sender, BANK_PORT, "BANK_PAY_OK", acc.balance, reqId)
        end
      end
    end
  end
end
