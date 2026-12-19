-- BaitSniper as a Goonberg Terminal plugin: adds a "Bait Sniper" tab to Goonberg's
-- sidebar (under Opportunities) with the watchlist, the current deal and BUY button,
-- and Goonberg's own candlestick chart for the selected item.
local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon
local GT = _G.GoonbergTerminal
if not (GT and GT.UI and GT.UI.GROUPS and GT.Widgets) then return end

local UI, W = GT.UI, GT.Widgets
local TAB = "baitsniper"
local ROW_H, PAD, LEFT_W = 22, 10, 330

ns.lastSeen = {} -- [itemID] = { min = copper, t = time() }

-- 1) Sidebar entry. The sidebar is built from UI.GROUPS the first time the window
--    opens, so the entry must be added before that (we load right after Goonberg).
for _, group in ipairs(UI.GROUPS) do
  if group[1] == "Opportunities" then
    table.insert(group[2], 1, { TAB, "Bait Sniper" })
    break
  end
end
if UI.frame then
  ns.Print("Goonberg's window was already built: /reload to see the Bait Sniper tab.")
end

-- 2) Tab maker. UI.makers is created inside UI:Build, so add ours right after it.
local Tab = {}
ns.Tab = Tab
hooksecurefunc(UI, "Build", function(self)
  if self.makers and not self.makers[TAB] then
    self.makers[TAB] = function(parent) return Tab:Build(parent) end
  end
end)

local function C() return GT.colors end
local function money(c) return c and GT.Money(math.floor(c)) or "-" end
local function itemName(id) return (GT.ItemName and GT:ItemName(id)) or GetItemInfo(id) or ("item " .. id) end
local function itemIcon(id) return GetItemIcon and GetItemIcon(id) end

-- Open the item's page in the Auction House (its buy view), if the AH is open.
-- Straight to the item by its key; if that's not possible, type its name into the search.
function ns.OpenInAH(itemID)
  local AHF, CA = _G.AuctionHouseFrame, _G.C_AuctionHouse
  if not (AHF and AHF:IsShown()) then return false end
  local buyMode = _G.AuctionHouseFrameDisplayMode and _G.AuctionHouseFrameDisplayMode.Buy
  local ok = false
  if AHF.SelectBrowseResult and CA and CA.MakeItemKey then
    ok = pcall(function()
      if buyMode and AHF.SetDisplayMode then AHF:SetDisplayMode(buyMode) end
      AHF:SelectBrowseResult({ itemKey = CA.MakeItemKey(itemID), minPrice = 0 })
    end)
  end
  if not ok and AHF.SearchBar and AHF.SearchBar.SearchBox then
    local name = GetItemInfo(itemID)
    if name then
      ok = pcall(function()
        if buyMode and AHF.SetDisplayMode then AHF:SetDisplayMode(buyMode) end
        AHF.SearchBar.SearchBox:SetText(name)
        AHF.SearchBar:StartSearch()
      end)
    end
  end
  return ok
end

local function watchedSorted()
  local list = {}
  for id in pairs(ns.db.watchlist) do list[#list + 1] = id end
  table.sort(list, function(a, b) return itemName(a) < itemName(b) end)
  return list
end

function Tab:Build(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetAllPoints()
  self.frame = f

  -- Header ------------------------------------------------------------------
  local title = W.Text(f, 16, C().gold)
  title:SetPoint("TOPLEFT", PAD, -PAD)
  title:SetText("Bait Sniper")

  local toggle = W.Button(f, "Start", 90, 26, "go")
  toggle:SetPoint("TOPRIGHT", -PAD, -PAD + 2)
  toggle:SetScript("OnClick", function()
    if ns.scanning then ns.StopScanning() else ns.StartScanning() end
  end)
  self.toggle = toggle

  local status = W.Text(f, 11, C().muted)
  status:SetPoint("RIGHT", toggle, "LEFT", -12, 0)
  self.status = status

  local plus = W.Button(f, "+5%", 44, 22)
  plus:SetPoint("LEFT", title, "RIGHT", 24, 0)
  local thr = W.Text(f, 12, C().text)
  thr:SetPoint("LEFT", plus, "RIGHT", 8, 0)
  local minus = W.Button(f, "-5%", 44, 22)
  minus:SetPoint("LEFT", thr, "RIGHT", 8, 0)
  plus:SetScript("OnClick", function() ns.db.minMargin = math.min(2, ns.db.minMargin + 0.05); Tab:Refresh() end)
  minus:SetScript("OnClick", function() ns.db.minMargin = math.max(0.05, ns.db.minMargin - 0.05); Tab:Refresh() end)
  self.thr = thr

  -- Left: add box + watchlist -------------------------------------------------
  local left = W.Box(f)
  left:SetPoint("TOPLEFT", PAD, -46)
  left:SetPoint("BOTTOMLEFT", PAD, PAD)
  left:SetWidth(LEFT_W)
  self.left = left

  local eb = W.EditBox(left, LEFT_W - 90, "Shift-click an item, or its ID")
  eb:SetPoint("TOPLEFT", 8, -8)
  local add = W.Button(left, "Watch", 64, 22)
  add:SetPoint("LEFT", eb, "RIGHT", 6, 0)
  local function doAdd()
    local txt = eb:GetText()
    if txt and txt ~= "" then SlashCmdList.BAITSNIPER("add " .. txt) end
    eb:SetText(""); eb:ClearFocus(); Tab:Refresh()
  end
  add:SetScript("OnClick", doAdd)
  eb:SetScript("OnEnterPressed", doAdd)

  -- Shift-click an item (bags, AH, chat links) while the box has focus: watch it at once.
  -- Newer clients route the click through ChatFrameUtil.InsertLink instead of the old
  -- global ChatEdit_InsertLink, so hook every path; doing it twice is harmless.
  local function takeLink(link)
    if type(link) ~= "string" or not link:find("item:", 1, true) then return end
    if eb:IsVisible() and eb:HasFocus() then
      eb:SetText(link)
      doAdd()
    end
  end
  if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", takeLink) end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", takeLink) end
  if HandleModifiedItemClick then
    hooksecurefunc("HandleModifiedItemClick", function(link)
      if IsModifiedClick and IsModifiedClick("CHATLINK") then takeLink(link) end
    end)
  end

  -- Or drag an item from the bags and drop it on the box (or the Watch button).
  local function takeCursor()
    local kind, itemID, link = GetCursorInfo()
    if kind == "item" and (link or itemID) then
      ClearCursor()
      eb:SetText(link or tostring(itemID))
      doAdd()
    end
  end
  eb:SetScript("OnReceiveDrag", takeCursor)
  eb:HookScript("OnMouseDown", function() if GetCursorInfo() == "item" then takeCursor() end end)
  add:SetScript("OnReceiveDrag", takeCursor)
  add:HookScript("PreClick", function() if GetCursorInfo() == "item" then takeCursor() end end)

  local hdr = W.Text(left, 10, C().muted)
  hdr:SetPoint("TOPLEFT", 8, -40)
  hdr:SetText("ITEM                          MARKET   NOW %    SELLS")

  self.rows, self.offset = {}, 0
  for i = 1, 30 do
    local r = CreateFrame("Button", nil, left)
    r:SetHeight(ROW_H)
    r:SetPoint("TOPLEFT", 4, -54 - (i - 1) * ROW_H)
    r:SetPoint("RIGHT", left, "RIGHT", -4, 0)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    r.hl:SetAllPoints(); r.hl:SetColorTexture(1, 1, 1, 0.08); r.hl:Hide()
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18); r.icon:SetPoint("LEFT", 2, 0)
    r.name = W.Text(r, 11, C().text)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 0); r.name:SetWidth(130)
    r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.mkt = W.Text(r, 11, C().text); r.mkt:SetPoint("LEFT", 156, 0); r.mkt:SetWidth(70); r.mkt:SetJustifyH("RIGHT")
    r.now = W.Text(r, 11, C().text); r.now:SetPoint("LEFT", 230, 0); r.now:SetWidth(44); r.now:SetJustifyH("RIGHT")
    r.sold = W.Text(r, 11, C().muted); r.sold:SetPoint("LEFT", 276, 0); r.sold:SetWidth(42); r.sold:SetJustifyH("RIGHT")
    r:SetScript("OnClick", function(btn, mouse)
      if not btn.itemID then return end
      if mouse == "RightButton" then
        ns.db.watchlist[btn.itemID] = nil
        ns.Print("removed", itemName(btn.itemID))
      elseif Tab.selected == btn.itemID then
        Tab.selected = nil -- click again: hunt the whole list
      else
        Tab.selected = btn.itemID
        ns.OpenInAH(btn.itemID) -- also jump to its page in the AH, when it's open
      end
      Tab:Refresh()
    end)
    r:SetScript("OnEnter", function(btn)
      if not btn.itemID then return end
      GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(btn.itemID)
      local s = ns.GetSoldPerWeek(btn.itemID)
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("BaitSniper: " .. (s and ("~%d sold/week (Goonberg)"):format(s) or "no Goonberg sales data"), 0.6, 0.8, 1)
      local seen = ns.lastSeen[btn.itemID]
      local mkt = ns.GetMarketValue(btn.itemID)
      if seen then
        GameTooltip:AddLine(("Cheapest now: %s%s  (%ds ago)"):format(money(seen.min),
          mkt and ("  =  %d%% of market %s"):format(math.floor(seen.min / mkt * 100), money(mkt)) or "",
          time() - seen.t), 1, 1, 1)
      end
      local why = ns.lastWhy and ns.lastWhy[btn.itemID]
      if why then GameTooltip:AddLine("Last check: " .. why, 1, 0.8, 0.4, true) end
      GameTooltip:AddLine("Left-click: chart + open in the AH + the BUY key hunts only this item (click again: whole list)", 0.6, 0.6, 0.6, true)
      GameTooltip:AddLine("Right-click: stop watching", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    self.rows[i] = r
  end
  left:EnableMouseWheel(true)
  left:SetScript("OnMouseWheel", function(_, d)
    Tab.offset = math.max(0, Tab.offset - d * 3); Tab:Refresh()
  end)

  -- Right: deal panel ---------------------------------------------------------
  local deal = W.Box(f)
  deal:SetPoint("TOPLEFT", left, "TOPRIGHT", PAD, 0)
  deal:SetPoint("RIGHT", -PAD, 0)
  deal:SetHeight(74)
  self.deal = deal

  local icon = deal:CreateTexture(nil, "ARTWORK")
  icon:SetSize(44, 44); icon:SetPoint("LEFT", 12, 0)
  self.dealIcon = icon
  local jump = CreateFrame("Button", nil, deal)
  jump:SetPoint("TOPLEFT", 8, -4)
  jump:SetPoint("BOTTOMRIGHT", deal, "BOTTOMRIGHT", -230, 4)
  jump:SetScript("OnClick", function() if ns.deal then ns.OpenInAH(ns.deal.itemID) end end)
  jump:SetScript("OnEnter", function(b)
    if not ns.deal then return end
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Click: open this item in the Auction House", 1, 1, 1)
    GameTooltip:Show()
  end)
  jump:SetScript("OnLeave", GameTooltip_Hide)
  local dtext = W.Text(deal, 13, C().text)
  dtext:SetPoint("LEFT", icon, "RIGHT", 10, 0)
  dtext:SetPoint("RIGHT", deal, "RIGHT", -240, 0)
  dtext:SetHeight(60)
  dtext:SetJustifyH("LEFT")
  dtext:SetJustifyV("MIDDLE")
  dtext:SetWordWrap(true)
  if dtext.SetMaxLines then dtext:SetMaxLines(3) end
  self.dealText = dtext

  local buy = W.Button(deal, "BUY", 150, 36, "go")
  buy:SetPoint("RIGHT", -12, 0)
  buy:SetScript("OnClick", function() ns.BuyPressed() end)
  self.buy = buy
  local skip = W.Button(deal, "Skip", 60, 36)
  skip:SetPoint("RIGHT", buy, "LEFT", -8, 0)
  skip:SetScript("OnClick", function() ns.SkipDeal() end)
  self.skip = skip

  -- Right: Goonberg's own candlestick chart ------------------------------------
  local ok, view = pcall(GT.ChartView.Create, GT.ChartView, f, { preset = "1W" })
  if ok and view then
    view.box:SetPoint("TOPLEFT", deal, "BOTTOMLEFT", 0, -PAD)
    view.box:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    self.view = view
  else
    local msg = W.Text(f, 12, C().muted)
    msg:SetPoint("TOP", deal, "BOTTOM", 0, -40)
    msg:SetText("Goonberg's chart could not be loaded here: use the Chart tab.")
    if not ok then geterrorhandler()(view) end
  end

  f.Refresh = function() Tab:Refresh() end
  return f
end

local function setLabel(b, text)
  if b.SetLabel then b:SetLabel(text) else b:SetText(text) end
end

function Tab:Refresh()
  local f = self.frame
  if not f or not f:IsVisible() or not ns.db then return end
  local col = C()

  setLabel(self.toggle, ns.scanning and "Stop" or "Start")
  local statusText
  if not ns.ahOpen then
    statusText = "Open the Auction House to scan"
  elseif ns.scanning then
    local rate = ns.ScanRate()
    statusText = ("Scanning %d items%s"):format(ns.CountWatch(),
      rate and ("  ·  %d searches/min"):format(rate) or "")
  else
    statusText = "Idle"
  end
  local lr = ns.lastResult
  if lr and ns.ahOpen then
    statusText = statusText .. ("  ·  last check: %s %.1fs ago"):format(itemName(lr.id), GetTime() - lr.t)
  end
  if ns.db.huntMode and ns.ahOpen then
    local target = (self.selected and ns.db.watchlist[self.selected]) and itemName(self.selected) or "whole list"
    statusText = statusText .. "  ·  BUY key hunts: |cffffd100" .. target .. "|r"
  end
  self.status:SetText(statusText)
  self.thr:SetText(("Min margin |cffffd100%d%%|r after AH cut  ·  min profit %s"):format(
    math.floor(ns.db.minMargin * 100 + 0.5), money(ns.db.minProfit * 10000)))

  -- watchlist rows (as many as fit)
  local list = watchedSorted()
  local fit = math.max(1, math.floor(((self.left:GetHeight() or 400) - 60) / ROW_H))
  self.offset = math.max(0, math.min(self.offset, #list - fit))
  for i, r in ipairs(self.rows) do
    local id = (i <= fit) and list[i + self.offset]
    r.itemID = id
    if id then
      local market, src = ns.GetMarketValue(id)
      local seen = ns.lastSeen[id]
      local sold = ns.GetSoldPerWeek(id) -- per week, shown in the SOLD/WK column
      r.icon:SetTexture(itemIcon(id))
      r.name:SetText(itemName(id))
      r.mkt:SetText(market and money(market) or "|cff888888no price|r")
      if seen and market then
        local pct = math.floor(seen.min / market * 100)
        local buyMax = market * (1 - ns.CutRate()) / (1 + ns.db.minMargin)
        local c = seen.min <= buyMax and "|cff66ff66" or (pct < 100 and "|cffffd100" or "|cffaaaaaa")
        r.now:SetText(c .. pct .. "%|r")
      else
        r.now:SetText("-")
      end
      local label = ns.GetSalesLabel(id)
      r.sold:SetText(label and ns.SALES_TEXT[label] or (sold and tostring(math.floor(sold)) or "-"))
      if label == "poorly" or label == "rarely" or (sold and sold < ns.db.minSoldPerWeek) then r.name:SetTextColor(0.6, 0.6, 0.6) else r.name:SetTextColor(col.text[1], col.text[2], col.text[3]) end
      r.hl:SetShown(id == self.selected)
      r:Show()
    else
      r:Hide()
    end
  end

  -- deal panel
  local d = ns.deal
  if d then
    self.dealIcon:SetTexture(itemIcon(d.itemID))
    self.dealText:SetText(("|cff66ff66%dx|r %s%s\nCost %s  ·  relist at %s  ·  AH cut %d%%\n|cff66ff66Profit ~%s  (%d%% ROI)|r%s"):format(
      d.quantity, itemName(d.itemID), d.dump and "  |cffff8800price dropping|r" or "",
      money(d.expectedTotal), money(d.exit), math.floor(d.cut * 100 + 0.5),
      money(d.profit), math.floor(d.roi * 100),
      d.salesLabel and ("  ·  sells " .. ns.SALES_TEXT[d.salesLabel]) or
        (d.soldPerDay and ("  ·  sells %d/day"):format(d.soldPerDay) or "")))
    if ns.purchaseState == "confirm" then setLabel(self.buy, "CONFIRM"); self.buy:Enable()
    elseif ns.purchaseState then setLabel(self.buy, "Buying..."); self.buy:Disable()
    else setLabel(self.buy, "BUY"); self.buy:Enable() end
    self.skip:Enable()
  else
    self.dealIcon:SetTexture(nil)
    self.dealText:SetText(ns.scanning and "|cff888888Watching for bait listings...|r" or "|cff888888No deal. Press Start with the Auction House open.|r")
    setLabel(self.buy, "BUY"); self.buy:Disable(); self.skip:Disable()
  end

  -- chart: the deal's item, else the selected row, else the first watched item
  local chartID = (d and d.itemID) or self.selected or list[1]
  if self.view and chartID and chartID ~= self.view.itemID then
    self.view:SetItem(chartID)
  elseif self.view then
    self.view:Draw()
  end
end

function ns.RefreshTab()
  if Tab.frame and Tab.frame:IsVisible() then Tab:Refresh() end
end

function ns.OpenTab()
  UI:Show(TAB)
end
