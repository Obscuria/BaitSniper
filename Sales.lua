-- BaitSniper: learns how well items sell from AuctionMaster's tooltip line ("Sells: very well").
-- AuctionMaster computes it from AuctionMasterData (every auction of the AH, every hour) but
-- doesn't offer it in its public API, so we read the line whenever the game shows it to you
-- (hovering an item, at the AH or anywhere) and remember it for 7 days.
local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

local KEEP = 7 * 86400

-- AuctionMaster's labels in its three languages (enUS is used by every other client).
local LABELS = {
  ["Sells:"] = true, ["Verkauft sich:"] = true, ["Se vend:"] = true,
}
local WORDS = {
  ["very well"] = "veryWell", ["well"] = "well", ["moderately"] = "moderately", ["poorly"] = "poorly", ["rarely"] = "rarely",
  ["sehr gut"] = "veryWell", ["gut"] = "well", ["mäßig"] = "moderately", ["schlecht"] = "poorly", ["selten"] = "rarely",
  ["très bien"] = "veryWell", ["bien"] = "well", ["modérément"] = "moderately", ["mal"] = "poorly", ["rarement"] = "rarely",
}
ns.SALES_TEXT = { veryWell = "|cff40ff40v.well|r", well = "|cff40ff40well|r", moderately = "|cffffd100mod.|r",
                  rarely = "|cffff8040rare|r", poorly = "|cffff4040poor|r" }
-- AuctionMaster's levels mean "the units listed sell out within about N days".
ns.SALES_DAYS = { veryWell = 1, well = 3, moderately = 7 }

function ns.GetSalesLabel(itemID)
  local e = ns.db and ns.db.amSales and ns.db.amSales[itemID]
  if e and time() - e.t <= KEEP then return e.s end
end

local function readTooltip(tip)
  if not tip:IsShown() or not tip.GetItem then return end
  local _, link = tip:GetItem()
  local itemID = link and tonumber(link:match("item:(%d+)"))
  if not itemID then return end
  local name = tip:GetName()
  for i = 2, tip:NumLines() do
    local left = _G[name .. "TextLeft" .. i]
    local text = left and left:GetText()
    if text and LABELS[text] then
      local right = _G[name .. "TextRight" .. i]
      local key = right and WORDS[(right:GetText() or ""):lower()]
      if key then
        ns.db.amSales = ns.db.amSales or {}
        local e = ns.db.amSales[itemID]
        if not e or e.s ~= key or time() - e.t > 3600 then
          ns.db.amSales[itemID] = { s = key, t = time() }
          if ns.db.watchlist[itemID] and ns.RefreshTab then ns.RefreshTab() end
        end
      end
      return
    end
  end
end

-- AuctionMaster fills the tooltip after the game does, so look a moment later, a few times a second.
local tips = { GameTooltip, ItemRefTooltip }
C_Timer.NewTicker(0.3, function()
  if not ns.db then return end
  for _, tip in ipairs(tips) do
    if tip then pcall(readTooltip, tip) end
  end
end)
