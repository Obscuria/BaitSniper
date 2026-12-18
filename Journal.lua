-- BaitSniper: a journal of what the market did, to tune the settings with real data.
-- For every bait seen: when it appeared, how much it was worth, and what happened to it
-- (you bought it, someone else did first, it went away, you skipped it), plus how often
-- each item was scanned and why deals were rejected. Saved in BaitSniperDB.journal.
-- /bsnipe stats prints a summary.
local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

local MAX_DEALS = 1500
local J = {}
ns.Journal = J

local function db()
  local j = ns.db.journal
  if not j then
    j = { deals = {}, skips = {}, items = {}, scans = 0, since = time() }
    ns.db.journal = j
  end
  return j
end

local open = {} -- [itemID] = record of a deal still listed

local function close(itemID, outcome)
  local r = open[itemID]
  if not r then return end
  open[itemID] = nil
  r.outcome = r.outcome or outcome
  r.life = time() - r.t
  local list = db().deals
  list[#list + 1] = r
  while #list > MAX_DEALS do table.remove(list, 1) end
end

-- Called for every scan result of a watched item.
function J.Scanned(itemID, deal, why)
  local j = db()
  j.scans = j.scans + 1
  local it = j.items[itemID] or { scans = 0, deals = 0, skips = {} }
  j.items[itemID] = it
  it.scans = it.scans + 1
  if deal then
    if not open[itemID] then
      it.deals = it.deals + 1
      open[itemID] = {
        item = itemID, t = time(), qty = deal.quantity, cost = deal.expectedTotal,
        profit = math.floor(deal.profit), roi = math.floor(deal.roi * 100),
        unit = deal.maxUnit, market = deal.market, exit = deal.exit, src = deal.source,
        label = deal.salesLabel, spd = deal.soldPerDay and math.floor(deal.soldPerDay),
        est = deal.spdEstimated or nil, dump = deal.dump or nil,
      }
    end
  else
    if why and why ~= "nothing under limit" then
      j.skips[why] = (j.skips[why] or 0) + 1
      it.skips[why] = (it.skips[why] or 0) + 1
    end
    close(itemID, "gone") -- the deal isn't there anymore and we didn't buy it
  end
end

-- outcome: "bought", "lost" (someone was faster), "skipped" (you pressed Skip)
function J.Outcome(itemID, outcome)
  local r = open[itemID]
  if r then
    r.outcome = outcome
    if outcome == "bought" then r.react = time() - r.t end
    close(itemID, outcome)
  end
end

-- Closing the AH: deals still open are unknown.
function J.CloseAll()
  for id in pairs(open) do close(id, "unknown") end
end

local function median(t)
  if #t == 0 then return nil end
  table.sort(t)
  return t[math.floor((#t + 1) / 2)]
end

function J.PrintStats()
  local j = db()
  ns.Print(("Journal since %s: %d scans"):format(date("%d/%m %H:%M", j.since), j.scans))
  local n, by, lives, profit = 0, {}, {}, 0
  for _, r in ipairs(j.deals) do
    n = n + 1
    by[r.outcome] = (by[r.outcome] or 0) + 1
    if r.outcome ~= "bought" then lives[#lives + 1] = r.life end
    if r.outcome == "bought" then profit = profit + r.profit end
  end
  print(("  deals seen %d: bought %d, lost to others %d, gone %d, skipped %d"):format(
    n, by.bought or 0, by.lost or 0, by.gone or 0, by.skipped or 0))
  local m = median(lives)
  if m then print(("  a bait you didn't buy stayed listed ~%ds (median)"):format(m)) end
  print("  expected profit of what you bought: " .. ns.Money(profit))
  local reasons = {}
  for why, c in pairs(j.skips) do reasons[#reasons + 1] = { why, c } end
  table.sort(reasons, function(a, b) return a[2] > b[2] end)
  if reasons[1] then
    print("  rejected because:")
    for i = 1, math.min(6, #reasons) do print(("    %s: %d"):format(reasons[i][1], reasons[i][2])) end
  end
end

function J.Reset()
  ns.db.journal = nil
  wipe(open)
  ns.Print("journal cleared.")
end
