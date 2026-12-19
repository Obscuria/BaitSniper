local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

ns.ahOpen = false
ns.scanning = false
ns.deal = nil            -- { itemID, quantity, expectedTotal, maxUnit, market, source }
ns.purchaseState = nil   -- nil | "starting" | "confirm" | "buying"

local queue, queuePos = {}, 0
local awaiting, awaitingSince = nil, 0
local purchaseSince = 0
local lastQuery = 0

local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

-- Bait shows up where the volume is: items with the most gold traded per day are
-- scanned every round, the top half every 2nd round, the rest every 4th.
local round = 0
-- Searches in the last minute, and how often each watched item is checked at that pace.
function ns.ScanRate()
  local q = ns.queryTimes
  if not q or #q < 2 then return end
  local span = math.max(1, GetTime() - q[1])
  return #q / span * 60
end

local function Ranked()
  local ranked = {}
  for id in pairs(ns.db.watchlist) do
    local m = ns.GetMarketValue(id) or 0
    local spd = ns.GetSoldPerDay(id) or 0
    ranked[#ranked + 1] = { id = id, score = m * spd }
  end
  table.sort(ranked, function(a, b) return a.score > b.score end)
  return ranked
end

local function RebuildQueue()
  wipe(queue)
  round = round + 1
  local ranked = Ranked()
  local n = #ranked
  for i, e in ipairs(ranked) do
    local every = (i <= math.ceil(n / 4)) and 1 or (i <= math.ceil(n / 2)) and 2 or 4
    if round % every == 0 or n <= 4 then queue[#queue + 1] = e.id end
  end
  if #queue == 0 and ranked[1] then queue[1] = ranked[1].id end
  queuePos = 0
end

local function NextItem()
  if #queue == 0 then RebuildQueue() end
  if #queue == 0 then return end
  queuePos = queuePos + 1
  if queuePos > #queue then RebuildQueue(); queuePos = 1 end
  return queue[queuePos]
end

local function SendQuery(itemID, why)
  local now = GetTime()
  ns.lastQuery = { id = itemID, t = now, why = why }
  if ns.debug and why == "hunt" then ns.Print("hunt: checking " .. (GetItemInfo(itemID) or itemID)) end
  awaiting, awaitingSince, lastQuery = itemID, now, now
  ns.queryTimes = ns.queryTimes or {}
  table.insert(ns.queryTimes, now)
  while ns.queryTimes[1] and now - ns.queryTimes[1] > 60 do table.remove(ns.queryTimes, 1) end
  C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(itemID), SORTS, false)
end

-- Hunt mode: which item a BUY press with no deal checks. The row you clicked in the
-- Bait Sniper tab (to hunt one item, like Goonberg's quick-buy key), else the list by
-- priority, one item per press.
ns.FRESH = 2.0 -- seconds a deal's results count as current; older ones are re-checked first
local huntCursor = 0
local function HuntTarget()
  local sel = ns.Tab and ns.Tab.selected
  if sel and ns.db.watchlist[sel] then return sel end
  local ranked = Ranked()
  if #ranked == 0 then return end
  huntCursor = huntCursor % #ranked + 1
  return ranked[huntCursor].id
end

local function ClearDeal(reason)
  if reason then ns.Print(reason) end
  ns.deal, ns.purchaseState = nil, nil
  ns.UpdateUI()
end

function ns.StartScanning()
  if not ns.ahOpen then ns.Print("open the auction house first.") return end
  if ns.CountWatch() == 0 then ns.Print("watchlist is empty: /bsnipe add <item>") return end
  RebuildQueue()
  ns.scanning = true
  ns.Print("scanning", #queue, "items.")
  ns.UpdateUI()
end

function ns.StopScanning()
  ns.scanning = false
  ns.UpdateUI()
end

local function Alert(deal)
  local link = select(2, GetItemInfo(deal.itemID)) or ("item " .. deal.itemID)
  local msg = string.format("SNIPE: %dx %s for %s -> profit ~%s (%d%% ROI)%s", deal.quantity, link,
    ns.Money(deal.expectedTotal), ns.Money(deal.profit), math.floor(deal.roi * 100),
    deal.dump and " |cffff8800[price dropping]|r" or "")
  ns.Print(msg)
  PlaySound(SOUNDKIT.RAID_WARNING, "Master")
  if FlashClientIcon then FlashClientIcon() end
  if RaidNotice_AddMessage and RaidWarningFrame then
    RaidNotice_AddMessage(RaidWarningFrame, "BaitSniper: press your BUY key!", ChatTypeInfo["RAID_WARNING"])
  end
end

local function ProcessResults(itemID)
  if not ns.db.watchlist[itemID] then return end
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
  if not n or n == 0 then return end

  local results = {}
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r then results[#results + 1] = r end
  end

  if results[1] and ns.lastSeen then ns.lastSeen[itemID] = { min = results[1].unitPrice, t = time() } end
  ns.lastResult = { id = itemID, t = GetTime(), min = results[1] and results[1].unitPrice }
  if ns.debug and ns.lastQuery and ns.lastQuery.why == "hunt" and ns.lastQuery.id == itemID and results[1] then
    ns.Print(("hunt: %s cheapest %s"):format(GetItemInfo(itemID) or itemID, ns.Money(results[1].unitPrice)))
  end
  local market, src = ns.GetMarketValue(itemID)
  ns.RecordSample(itemID, results)
  local deal, why, detail = ns.Evaluate(itemID, results, market, src)
  ns.Journal.Scanned(itemID, deal, why)
  ns.lastWhy = ns.lastWhy or {}
  ns.lastWhy[itemID] = (not deal) and (why .. (detail and (": " .. detail) or "")) or nil
  if not deal then
    if ns.deal and ns.deal.itemID == itemID and not ns.purchaseState then
      ns.deal = nil -- the bait is gone (bought by someone else, or cancelled)
      ns.UpdateUI()
    end
    if ns.debug and why ~= "nothing under limit" then ns.Print(GetItemInfo(itemID) or itemID, "skipped:", ns.lastWhy[itemID]) end
    if ns.RefreshTab then ns.RefreshTab() end
    return
  end
  local qty = deal.quantity
  deal.t = GetTime()
  local ghost = ns.ghost and ns.ghost[itemID]
  if ghost and GetTime() < ghost.untilT and deal.maxUnit <= ghost.price then
    -- the same cheap listing that just turned out to be gone: wait for fresh results
    ns.lastWhy[itemID] = "just tried: those cheap units were already gone"
    return
  end
  -- Keep the better deal unless a purchase is already in progress.
  if ns.purchaseState then return end
  if ns.deal and ns.deal.savings >= deal.savings and ns.deal.itemID ~= itemID then return end
  local isNew = not ns.deal or ns.deal.itemID ~= itemID or ns.deal.quantity ~= qty
  ns.deal = deal
  ns.UpdateUI()
  if isNew then
    local ok, err = pcall(Alert, deal)
    if not ok then geterrorhandler()(err) end
  end
end

-- Called from the BUY button / keybind (a real hardware event, as Blizzard requires).
function ns.BuyPressed()
  if not ns.ahOpen then return end
  local d = ns.deal
  local hunt = ns.db.huntMode
  if ns.purchaseState == nil and (not d or (hunt and GetTime() - (d.t or 0) > ns.FRESH)) then
    if not hunt then return end
    -- No deal, or one whose results are getting old: check now. If a bait is there,
    -- your next press buys it (keep pressing, like Goonberg's quick-buy key).
    ns.huntRequest = d and d.itemID or HuntTarget()
    if ns.huntRequest and C_AuctionHouse.IsThrottledMessageSystemReady() then
      local id = ns.huntRequest
      ns.huntRequest = nil
      SendQuery(id, "hunt")
    elseif ns.huntRequest and ns.debug then
      ns.Print("hunt: the AH is busy, checking " .. (GetItemInfo(ns.huntRequest) or ns.huntRequest) .. " as soon as it's free")
    elseif not ns.huntRequest then
      ns.Print("hunt: the watchlist is empty")
    end
    ns.UpdateUI()
    return
  end
  if not d then return end
  if ns.purchaseState == "confirm" then
    ns.purchaseState = "buying"
    purchaseSince = GetTime()
    C_AuctionHouse.ConfirmCommoditiesPurchase(d.itemID, d.quantity)
  elseif ns.purchaseState == nil then
    if GetMoney() - d.expectedTotal < ns.db.reserveGold * 10000 then
      ClearDeal("not enough gold above your reserve.") return
    end
    ns.purchaseState = "starting"
    purchaseSince = GetTime()
    C_AuctionHouse.StartCommoditiesPurchase(d.itemID, d.quantity)
  end
  ns.UpdateUI()
end
_G.BaitSniper_BuyPressed = function() ns.BuyPressed() end

function ns.SkipDeal()
  if ns.deal then ns.Journal.Outcome(ns.deal.itemID, "skipped") end
  if ns.purchaseState then C_AuctionHouse.CancelCommoditiesPurchase() end
  ClearDeal()
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
ev:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
ev:RegisterEvent("COMMODITY_PRICE_UPDATED")
ev:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
ev:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
ev:RegisterEvent("COMMODITY_PURCHASE_FAILED")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
ev:SetScript("OnEvent", function(_, event, ...)
  if ns.disabled then return end
  if event == "AUCTION_HOUSE_SHOW" then
    ns.ahOpen = true
    ns.ShowUI()
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ns.ahOpen, ns.scanning, awaiting = false, false, nil
    ns.Journal.CloseAll()
    ClearDeal()
    ns.HideUI()
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    local itemID = ...
    if itemID == awaiting then awaiting = nil end
    ProcessResults(itemID)
  elseif event == "COMMODITY_PRICE_UPDATED" then
    local unitPrice, totalPrice = ...
    local d = ns.deal
    if ns.purchaseState ~= "starting" or not d then return end
    -- Re-check: if someone bought the bait first, the server quotes a higher total.
    -- Still take it if, at the quoted total, the buy keeps the margin and minimum profit.
    local revenue = d.quantity * d.exit * (1 - (d.cut or 0.05))
    local quotedProfit = revenue - totalPrice
    local stillGood = totalPrice > 0 and quotedProfit >= ns.db.minProfit * 10000
      and quotedProfit / totalPrice >= ns.db.minMargin
      and GetMoney() - totalPrice >= ns.db.reserveGold * 10000
    if totalPrice <= d.expectedTotal * 1.01 + 1 or stillGood then
      if ns.db.autoConfirm then
        ns.purchaseState = "buying"
        purchaseSince = GetTime()
        C_AuctionHouse.ConfirmCommoditiesPurchase(d.itemID, d.quantity)
      else
        ns.purchaseState = "confirm"
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON, "Master")
      end
      ns.UpdateUI()
    else
      C_AuctionHouse.CancelCommoditiesPurchase()
      ns.Journal.Outcome(d.itemID, "lost")
      -- The cheap units were gone before our purchase reached the server (another buyer, or
      -- search results the AH hadn't refreshed yet). Don't alert for that price again at once.
      ns.ghost = ns.ghost or {}
      ns.ghost[d.itemID] = { price = d.maxUnit, untilT = GetTime() + 30 }
      ClearDeal(("too late: %dx would now cost %s instead of %s (the cheap ones are gone), not bought.")
        :format(d.quantity, ns.Money(totalPrice), ns.Money(d.expectedTotal)))
    end
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    if ns.deal then ns.Journal.Outcome(ns.deal.itemID, "lost") end
    ClearDeal("deal is gone.")
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    local d = ns.deal
    if d then
      ns.Journal.Outcome(d.itemID, "bought")
      table.insert(ns.db.log, { t = time(), itemID = d.itemID, qty = d.quantity,
                                total = d.expectedTotal, market = d.market,
                                exit = d.exit, profit = d.profit })
      ClearDeal("bought " .. d.quantity .. "x for " .. ns.Money(d.expectedTotal) .. ".")
    end
  elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    local who, func = ...
    if who == addonName and func and func:find("ConfirmCommoditiesPurchase") then
      ns.db.autoConfirm = false
      ns.purchaseState = "confirm"
      ns.Print("this client needs a key press to confirm: auto-confirm turned off. Press BUY again.")
      ns.UpdateUI()
    end
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    ClearDeal("purchase failed.")
  end
end)

-- Scan loop
C_Timer.NewTicker(0.1, function()
  if ns.disabled or not ns.ahOpen then return end
  local now = GetTime()

  -- Purchase timeout
  if ns.purchaseState and now - purchaseSince > 15 then
    C_AuctionHouse.CancelCommoditiesPurchase()
    ClearDeal("purchase timed out.")
  end

  if ns.purchaseState then return end
  if ns.huntRequest and C_AuctionHouse.IsThrottledMessageSystemReady() then
    local id = ns.huntRequest
    ns.huntRequest = nil
    SendQuery(id, "hunt")
    return
  end

  if not ns.scanning then return end
  if awaiting and now - awaitingSince < 3 then return end
  if now - lastQuery < ns.db.scanDelay then return end
  if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end

  local itemID
  ns.focusTurn = not ns.focusTurn
  if ns.deal and ns.focusTurn then
    itemID = ns.deal.itemID -- keep the shown deal fresh: it vanishes as soon as it's gone
  else
    itemID = NextItem()
  end
  if not itemID then return end
  SendQuery(itemID)
  ns.UpdateUI()
end)
