-- BaitSniper: deal evaluation, the way a gold-maker prices a flip.
--
-- The question is not "is it cheap?" but "how much do I pocket, after the AH cut,
-- reselling at a price the market will really pay, in the time the market takes to
-- absorb it?". So for each possible amount to buy (price tier by price tier):
--   exit price = min(conservative market value, the cheapest listing LEFT after our buy)
--                (you can't relist above the next seller, and never count on more than market)
--   profit     = qty * exit * (1 - AH cut) - cost
-- and we take the amount with the highest profit that still respects:
--   * margin of the last (most expensive) tier >= minMargin  (marginal return, not average)
--   * quantity <= what the market sells in `sellDays` minus what we already hold
--   * spend <= budget (per-buy cap, gold reserve)
--   * absolute profit >= minProfit (a 30% flip worth 2g isn't worth the button press)
-- A "dump" (many units cheap = the price is moving, not a bait) needs a much bigger margin.
local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

local function cutRate()
  local GT = _G.GoonbergTerminal
  if GT and GT.CutRate then
    local ok, v = pcall(GT.CutRate, GT)
    if ok and type(v) == "number" then return v end
  end
  return 0.05
end
ns.CutRate = cutRate

local function held(itemID)
  local get = (C_Item and C_Item.GetItemCount) or GetItemCount
  local ok, n = pcall(get, itemID, true) -- bags + bank
  return ok and n or 0
end

-- results: commodity listings cheapest first ({ quantity, unitPrice, numOwnerItems })
-- Returns a deal table or nil, plus a short reason when rejected (for /bsnipe debug).
function ns.Evaluate(itemID, results, market, src)
  local db = ns.db
  if not market or market < db.minMarketValue then return nil, "no market value" end
  local cut = cutRate()
  local spd = ns.GetSoldPerDay(itemID)               -- units/day, nil if unknown
  -- AuctionMaster's verdict (read from its tooltip), from hourly data of the whole AH.
  local label = ns.GetSalesLabel and ns.GetSalesLabel(itemID)
  if label == "poorly" or label == "rarely" then return nil, "AuctionMaster: sells " .. label end
  local spdEstimated = false
  if not spd and label and ns.SALES_DAYS[label] then
    -- "the listed units sell out in about N days": sales a day ~= units listed now / N
    local listed = 0
    for _, r in ipairs(results) do listed = listed + r.quantity end
    spd, spdEstimated = listed / ns.SALES_DAYS[label], true
  end
  local budget = math.min(db.maxSpendPerBuy * 10000, GetMoney() - db.reserveGold * 10000)
  if budget <= 0 then
    if not ns.warnedBudget then
      ns.warnedBudget = true
      ns.Print("|cffff4040can't buy: this character's gold is under your reserve (" .. db.reserveGold .. "g). /bsnipe reserve <gold>|r")
    end
    return nil, "no budget"
  end

  -- Liquidity cap: never hold more than sellDays of the market's sales.
  local maxQty = db.maxQuantity
  local minMargin = db.minMargin
  if label == "moderately" then minMargin = minMargin + db.moderateExtraMargin end
  if spd then
    if spd * 7 < db.minSoldPerWeek then return nil, "sells too slowly" end
    maxQty = math.min(maxQty, math.floor(spd * db.sellDays) - held(itemID))
    if maxQty <= 0 then return nil, "already holding enough" end
  else
    minMargin = minMargin + db.unknownSalesExtraMargin -- no sales data: demand more
  end

  -- Only listings under the sanity limit are candidates.
  local limit = market * db.threshold
  local tiers = {}
  for _, r in ipairs(results) do
    local avail = r.quantity - (r.numOwnerItems or 0)
    if avail > 0 then tiers[#tiers + 1] = { price = r.unitPrice, qty = avail } end
  end
  if not tiers[1] or tiers[1].price > limit then
    return nil, "nothing under limit", ("cheapest %s is over %d%% of market %s"):format(
      ns.Money(tiers[1] and tiers[1].price or 0), math.floor(db.threshold * 100 + 0.5), ns.Money(math.floor(market)))
  end

  -- Dump check: cheap units worth more than `dumpDays` of sales = a price move, not bait.
  local cheapUnits = 0
  for _, t in ipairs(tiers) do
    if t.price > limit then break end
    cheapUnits = cheapUnits + t.qty
  end
  local dump = spd and cheapUnits > spd * db.dumpDays
  if dump then
    -- In a dump the history lags the market: buy at most one day of sales, so the exit
    -- price is set by the cheap supply still left (often no profit at all = skip).
    minMargin = minMargin + db.dumpExtraMargin
    maxQty = math.min(maxQty, math.floor(spd * db.dumpDays))
  end

  -- Walk the depth: evaluate buying up to and including each tier.
  local best
  local qty, cost = 0, 0
  for i, t in ipairs(tiers) do
    if t.price > limit then break end
    local take = math.min(t.qty, maxQty - qty, math.floor((budget - cost) / t.price))
    if take <= 0 then break end
    qty, cost = qty + take, cost + take * t.price
    local partial = take < t.qty
    local nextPrice = partial and t.price or (tiers[i + 1] and tiers[i + 1].price)
    local exit = nextPrice and math.min(market, nextPrice) or market
    local net = exit * (1 - cut)
    local marginal = (net - t.price) / t.price          -- return on the last unit bought
    local profit = qty * net - cost
    if marginal >= minMargin and (not best or profit > best.profit) then
      best = { quantity = qty, expectedTotal = cost, maxUnit = t.price, exit = exit, profit = profit }
    end
    if partial then break end
  end
  if not best then
    return nil, dump and "dump: margin too thin" or "margin too thin",
      ("relisting at ~%s after the %d%% cut doesn't leave %d%%"):format(ns.Money(math.floor(math.min(market,
        tiers[2] and tiers[2].price or market))), math.floor(cut * 100 + 0.5), math.floor(minMargin * 100 + 0.5))
  end
  if best.profit < db.minProfit * 10000 then
    return nil, "profit too small", ("%dx for %s would make ~%s, minimum is %s"):format(best.quantity,
      ns.Money(best.expectedTotal), ns.Money(math.floor(best.profit)), ns.Money(db.minProfit * 10000))
  end

  best.itemID, best.market, best.source = itemID, market, src
  best.roi = best.profit / best.expectedTotal
  best.savings = best.profit       -- deals are ranked by expected profit
  best.soldPerDay, best.dump, best.cut = spd, dump, cut
  best.salesLabel, best.spdEstimated = label, spdEstimated
  return best
end
