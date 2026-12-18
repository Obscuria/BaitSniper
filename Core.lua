local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon
_G.BaitSniper = ns

BINDING_HEADER_BAITSNIPER = "BaitSniper"
BINDING_NAME_BAITSNIPER_BUY = "Buy / confirm current deal"

-- Only these item classes can be watched (fast-selling stackables).
-- 0 = Consumable, 5 = Reagent, 7 = Trade Goods
ns.ALLOWED_CLASSES = { [0] = true, [5] = true, [7] = true }

local defaults = {
  threshold      = 0.80,   -- sanity limit: never look at listings above 80% of market
  minMargin      = 0.20,   -- net return on the last unit bought, after the AH cut (20%)
  minProfit      = 0.5,    -- gold: minimum expected profit for one buy (0.5 = 50s)
  sellDays       = 3,      -- hold at most this many days of the market's sales
  dumpDays       = 1,      -- cheap units > 1 day of sales = price is moving, not a bait
  dumpExtraMargin = 0.25,  -- ...then demand this much more margin
  unknownSalesExtraMargin = 0.15, -- no sales data: demand this much more margin
  maxSpendPerBuy = 20,     -- gold, cap for a single purchase
  reserveGold    = 50,     -- gold this character never spends below
  maxQuantity    = 1000,   -- max units per purchase
  minMarketValue = 50,     -- copper; ignore items worth less than this (50c)
  minSamples     = 5,      -- own-history samples needed before trusting it
  priceSource    = "auto", -- auto | goonberg | tsm | auctionator | own
  minSoldPerWeek = 50,     -- (Goonberg only) skip items that sell fewer units than this per 7 days
  autoConfirm    = true,
  huntMode       = true,   -- BUY with no deal = check now, so pressing repeatedly buys a bait at once
  useAuctionMaster = true, -- also use AuctionMaster's usual price (lower of the two wins)   -- confirm instantly when the server's quote still matches (1 press)
  tsmPriceString = "dbmarket",
  scanDelay      = 0.3,    -- seconds between searches (also throttled by the server)
  watchlist      = {},     -- [itemID] = true
  history        = {},     -- [itemID] = { {t=, p=}, ... }
  log            = {},     -- purchases
  amSales        = {},     -- [itemID] = { s = "well", t = time() }, read from AuctionMaster's tooltip
  moderateExtraMargin = 0.10, -- AuctionMaster says "moderately": demand this much more margin
}

function ns.Print(...)
  print("|cff33ff99BaitSniper|r:", ...)
end

function ns.Money(copper)
  copper = math.floor(copper or 0) -- profits are fractional: show whole copper
  return GetMoneyString and GetMoneyString(copper, true) or tostring(copper)
end

local function ItemInfoInstant(item)
  if C_Item and C_Item.GetItemInfoInstant then return C_Item.GetItemInfoInstant(item) end
  return GetItemInfoInstant(item)
end

local function ParseItem(arg)
  if not arg or arg == "" then return end
  local id = tonumber(arg) or tonumber(arg:match("item:(%d+)"))
  local itemID, _, _, _, _, classID = ItemInfoInstant(id or arg)
  return itemID, classID
end

local function InitDB()
  BaitSniperDB = BaitSniperDB or {}
  for k, v in pairs(defaults) do
    if BaitSniperDB[k] == nil then
      BaitSniperDB[k] = type(v) == "table" and {} or v
    end
  end
  ns.db = BaitSniperDB
  if (ns.db.version or 1) < 2 then
    ns.db.threshold, ns.db.version = 0.80, 2
  end
  if ns.db.version < 3 then
    -- 0.1-0.4 defaults were for a mature economy and blocked buying on a new server
    -- (a 1000g reserve, items under 10s ignored). Reset only values still at the old default.
    if ns.db.reserveGold == 1000 then ns.db.reserveGold = 50 end
    if ns.db.minMarketValue == 1000 then ns.db.minMarketValue = 50 end
    if ns.db.minProfit == 20 then ns.db.minProfit = 0.5 end
    if ns.db.maxSpendPerBuy == 5000 then ns.db.maxSpendPerBuy = 20 end
    ns.db.version = 3
  end
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function(_, _, name)
  if name ~= addonName then return end
  InitDB()
  if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery and C_AuctionHouse.StartCommoditiesPurchase) then
    ns.Print("|cffff4444This client has no modern auction house API. BaitSniper is disabled.|r")
    ns.disabled = true
  end
  f:UnregisterEvent("ADDON_LOADED")
end)

local function CountWatch()
  local n = 0
  for _ in pairs(ns.db.watchlist) do n = n + 1 end
  return n
end
ns.CountWatch = CountWatch

local HELP = {
  "/bsnipe                          - open the Bait Sniper tab in Goonberg",
  "/bsnipe add <item link or ID>  - watch an item",
  "/bsnipe remove <item link or ID>",
  "/bsnipe list | clear",
  "/bsnipe start | stop             - toggle scanning (AH must be open)",
  "/bsnipe margin 0.2               - min net return after AH cut (20%)",
  "/bsnipe minprofit <gold>         - min expected profit per buy (0.5 = 50 silver)",
  "/bsnipe minvalue <gold>          - ignore items worth less (0.005 = 50 copper)",
  "/bsnipe settings                 - show all settings and what you can spend now",
  "/bsnipe selldays <n>             - hold at most n days of sales",
  "/bsnipe threshold 0.8            - ignore listings above 80% of market",
  "/bsnipe debug                    - print why each item was skipped",
  "/bsnipe maxspend <gold> | reserve <gold> | maxqty <n>",
  "/bsnipe source auto|goonberg|auctionmaster|tsm|auctionator|own",
  "/bsnipe am on|off                - cross-check prices with AuctionMaster",
  "/bsnipe minsold <units>          - min units sold per week (Goonberg data)",
  "/bsnipe autoconfirm on|off       - 1-press buy (on) or press again to confirm (off)",
  "/bsnipe hunt on|off              - BUY with no deal checks right away (press repeatedly)",
  "/bsnipe bind BUTTON4             - set the BUY key (mouse 4); /bsnipe unbind",
  "  or Options > Keybindings > Buy / confirm current deal",
  "  or a macro: /click BaitSniperBuyButton",
  "/bsnipe log                      - recent purchases",
  "/bsnipe stats | resetstats       - what the market did (deals seen, lost, why rejected)",
  "Set a key: Options > Keybindings > AddOns > BaitSniper",
}

SLASH_BAITSNIPER1 = "/bsnipe"
SLASH_BAITSNIPER2 = "/baitsniper"
SlashCmdList.BAITSNIPER = function(msg)
  if ns.disabled then ns.Print("disabled on this client.") return end
  local cmd, rest = msg:match("^(%S*)%s*(.-)%s*$")
  cmd = (cmd or ""):lower()
  local db = ns.db

  if cmd == "add" then
    local itemID, classID = ParseItem(rest)
    if not itemID then ns.Print("unknown item (shift-click a link, or use the item ID).") return end
    if not ns.ALLOWED_CLASSES[classID] then
      ns.Print("only consumables, reagents and trade goods can be watched.") return
    end
    db.watchlist[itemID] = true
    ns.Print("watching", select(2, GetItemInfo(itemID)) or itemID)
    local label = ns.GetSalesLabel(itemID)
    if label == "poorly" or label == "rarely" then
      ns.Print("|cffff8040AuctionMaster says it sells " .. label .. ": it will be skipped.|r")
    elseif not label then
      ns.Print("Hover it once with AuctionMaster on, so BaitSniper learns how well it sells.")
    end
  elseif cmd == "remove" or cmd == "rm" then
    local itemID = ParseItem(rest)
    if itemID then db.watchlist[itemID] = nil; ns.Print("removed", itemID) end
  elseif cmd == "list" then
    ns.Print(CountWatch() .. " watched items:")
    for id in pairs(db.watchlist) do
      local market, src = ns.GetMarketValue(id)
      print("  ", select(2, GetItemInfo(id)) or id, market and (ns.Money(market) .. " (" .. src .. ")") or "no price")
    end
  elseif cmd == "clear" then
    wipe(db.watchlist); ns.Print("watchlist cleared.")
  elseif cmd == "start" then
    ns.StartScanning()
  elseif cmd == "stop" then
    ns.StopScanning()
  elseif cmd == "threshold" then
    local v = tonumber(rest)
    if v and v > 0 and v < 1 then db.threshold = v end
    ns.Print("threshold:", db.threshold)
  elseif cmd == "maxspend" then
    db.maxSpendPerBuy = tonumber(rest) or db.maxSpendPerBuy
    ns.Print("max spend per buy:", db.maxSpendPerBuy, "g")
  elseif cmd == "reserve" then
    db.reserveGold = tonumber(rest) or db.reserveGold
    ns.Print("gold reserve:", db.reserveGold, "g")
  elseif cmd == "maxqty" then
    db.maxQuantity = tonumber(rest) or db.maxQuantity
    ns.Print("max quantity:", db.maxQuantity)
  elseif cmd == "source" then
    if rest == "auto" or rest == "goonberg" or rest == "auctionmaster" or rest == "tsm" or rest == "auctionator" or rest == "own" then db.priceSource = rest end
    ns.Print("price source:", db.priceSource)
  elseif cmd == "margin" then
    local v = tonumber(rest); if v and v > 0 and v < 5 then db.minMargin = v end
    ns.Print("min margin:", math.floor(db.minMargin * 100) .. "%")
  elseif cmd == "minprofit" then
    db.minProfit = tonumber(rest) or db.minProfit
    ns.Print("min profit per buy:", db.minProfit, "g")
  elseif cmd == "selldays" then
    db.sellDays = tonumber(rest) or db.sellDays
    ns.Print("max days of sales to hold:", db.sellDays)
  elseif cmd == "am" then
    if rest == "on" then db.useAuctionMaster = true elseif rest == "off" then db.useAuctionMaster = false end
    ns.Print("AuctionMaster cross-check:", db.useAuctionMaster and "on" or "off")
  elseif cmd == "minvalue" then
    local v = tonumber(rest)
    if v then db.minMarketValue = math.floor(v * 10000) end
    ns.Print("ignore items worth less than", ns.Money(db.minMarketValue))
  elseif cmd == "settings" then
    ns.Print("settings:")
    print(("  max spend per buy %sg  ·  reserve %sg  ·  max qty %d"):format(db.maxSpendPerBuy, db.reserveGold, db.maxQuantity))
    print(("  min margin %d%%  ·  min profit %s  ·  ignore items under %s"):format(
      math.floor(db.minMargin * 100 + 0.5), ns.Money(db.minProfit * 10000), ns.Money(db.minMarketValue)))
    print(("  price limit %d%% of market  ·  hold max %s days of sales  ·  auto-confirm %s"):format(
      math.floor(db.threshold * 100 + 0.5), db.sellDays, db.autoConfirm and "on" or "off"))
    print("  BUY key: " .. (ns.GetBuyKey and ns.GetBuyKey() or "|cffff8040none (/bsnipe bind BUTTON4)|r"))
    local budget = math.min(db.maxSpendPerBuy * 10000, GetMoney() - db.reserveGold * 10000)
    if budget <= 0 then
      print("  |cffff4040No budget: this character has less gold than the reserve. /bsnipe reserve <gold>|r")
    else
      print("  can spend now: " .. ns.Money(budget))
    end
  elseif cmd == "hunt" then
    if rest == "on" then db.huntMode = true elseif rest == "off" then db.huntMode = false end
    ns.Print("hunt mode:", db.huntMode and "on (keep pressing BUY: each press checks, the next one buys)" or "off")
  elseif cmd == "bind" then
    ns.BindBuyKey(rest)
  elseif cmd == "unbind" then
    ns.UnbindBuyKey()
  elseif cmd == "stats" then
    ns.Journal.PrintStats()
  elseif cmd == "resetstats" then
    ns.Journal.Reset()
  elseif cmd == "debug" then
    ns.debug = not ns.debug
    ns.Print("debug", ns.debug and "on" or "off")
  elseif cmd == "minsold" then
    db.minSoldPerWeek = tonumber(rest) or db.minSoldPerWeek
    ns.Print("min sold per week:", db.minSoldPerWeek)
  elseif cmd == "autoconfirm" then
    if rest == "on" then db.autoConfirm = true elseif rest == "off" then db.autoConfirm = false end
    ns.Print("auto-confirm:", db.autoConfirm and "on" or "off")
  elseif cmd == "log" then
    local spent, saved = 0, 0
    for i = math.max(1, #db.log - 14), #db.log do
      local e = db.log[i]
      print(date("%m-%d %H:%M", e.t), e.qty .. "x", select(2, GetItemInfo(e.itemID)) or e.itemID,
        "for", ns.Money(e.total), "exp. profit", ns.Money(e.profit or 0))
    end
    for _, e in ipairs(db.log) do spent = spent + e.total; saved = saved + (e.profit or 0) end
    ns.Print("all-time spent", ns.Money(spent), "| expected profit", ns.Money(saved),
      spent > 0 and ("(" .. math.floor(saved / spent * 100) .. "% ROI)") or "")
  elseif cmd == "" and ns.OpenTab then
    ns.OpenTab()
  else
    for _, l in ipairs(HELP) do print(l) end
  end
end
