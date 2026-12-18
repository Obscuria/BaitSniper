local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

local MAX_SAMPLES = 300
local WINDOW = 7 * 24 * 3600

-- Own history: one robust sample per scan = the unit price at the 5% quantity mark,
-- so a single bait listing doesn't pull the history down.
function ns.RecordSample(itemID, results)
  local total = 0
  for _, r in ipairs(results) do total = total + r.quantity end
  if total == 0 then return end
  local mark, cum = math.max(1, math.floor(total * 0.05)), 0
  local price
  for _, r in ipairs(results) do
    cum = cum + r.quantity
    if cum >= mark then price = r.unitPrice break end
  end
  local h = ns.db.history[itemID] or {}
  ns.db.history[itemID] = h
  -- at most one sample every 10 minutes per item
  local last = h[#h]
  if last and time() - last.t < 600 then return end
  h[#h + 1] = { t = time(), p = price }
  while #h > MAX_SAMPLES do table.remove(h, 1) end
end

function ns.GetOwnMedian(itemID)
  local h = ns.db.history[itemID]
  if not h then return end
  local now, vals = time(), {}
  for _, s in ipairs(h) do
    if now - s.t <= WINDOW then vals[#vals + 1] = s.p end
  end
  if #vals < ns.db.minSamples then return end
  table.sort(vals)
  return vals[math.floor((#vals + 1) / 2)]
end

-- Goonberg Terminal (built for WoW Forever). Its FairValue is a 14-day weighted
-- median of daily prices that already leaves out troll/bait spikes.
local function GoonItem(itemID)
  local GT = _G.GoonbergTerminal
  if not (GT and GT.Item and GT.History) then return end
  local ok, it = pcall(GT.Item, GT, itemID)
  if ok and it then return it, GT.History end
end

-- Units the market buys per day (Goonberg measures it over the time it watched), or nil.
function ns.GetSoldPerDay(itemID)
  local it, H = GoonItem(itemID)
  if not it then return end
  if H.Stats then
    local ok, s = pcall(H.Stats, it, time())
    if ok and s and s.soldPerDay then return s.soldPerDay end
  end
  if H.SoldListed then
    local ok, v = pcall(H.SoldListed, it, time(), 7)
    if ok and v and v > 0 then return v / 7 end
  end
end

function ns.GetSoldPerWeek(itemID)
  local d = ns.GetSoldPerDay(itemID)
  return d and d * 7
end

-- AuctionMaster's public API (AuctionMaster.API, see its API.md). With AuctionMasterData
-- installed, its "usual price" is the 30-day median of the LOWEST price of every hourly
-- snapshot of the whole AH: what an item really relists at, a good exit price.
local function AMUsual(itemID)
  local API = _G.AuctionMaster and _G.AuctionMaster.API
  local fn = API and (API.GetUsualPrice or API.GetMarketPrice)
  if not fn then return end
  local ok, v = pcall(fn, itemID)
  if ok and type(v) == "number" and v > 0 then return v end
end
ns.AMUsual = AMUsual

-- Returns marketValue (copper), sourceName
function ns.GetMarketValue(itemID)
  local src = ns.db.priceSource
  if src == "auto" or src == "goonberg" then
    local it, H = GoonItem(itemID)
    if it then
      -- Conservative: the LOWEST of the 14-day fair value, the 3-day and the 1-day
      -- median. In a falling market the recent price is the one you'll sell at.
      local now, best = time(), nil
      local function take(fn, ...)
        if not fn then return end
        local ok, v = pcall(fn, it, now, ...)
        if ok and type(v) == "number" and v > 0 then best = best and math.min(best, v) or v end
      end
      take(H.FairValue)
      take(H.RecentValue, 3)
      take(H.RecentValue, 1)
      -- Cross-check with AuctionMaster: the lower of the two is what you can count on.
      local am = ns.db.useAuctionMaster and AMUsual(itemID)
      if best and am and am < best then return math.floor(am), "AuctionMaster" end
      if best then return math.floor(best), am and "Goonberg+AM" or "Goonberg" end
    end
  end
  if (src == "auto" or src == "auctionmaster") then
    local am = AMUsual(itemID)
    if am then return math.floor(am), "AuctionMaster" end
  end
  if (src == "auto" or src == "tsm") and TSM_API and TSM_API.GetCustomPriceValue then
    local ok, v = pcall(TSM_API.GetCustomPriceValue, ns.db.tsmPriceString, "i:" .. itemID)
    if ok and v and v > 0 then return v, "TSM" end
  end
  if (src == "auto" or src == "auctionator") and Auctionator and Auctionator.API and Auctionator.API.v1 then
    local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, addonName, itemID)
    if ok and v and v > 0 then return v, "Auctionator" end
  end
  if src == "auto" or src == "own" then
    local v = ns.GetOwnMedian(itemID)
    if v then return v, "own history" end
  end
end
