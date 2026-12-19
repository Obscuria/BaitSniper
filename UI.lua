local addonName, ns = ...
-- WoW Forever is a modern client: the old item globals live in C_Item there.
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or _G.GetItemIcon

local frame = CreateFrame("Frame", "BaitSniperFrame", UIParent, "BackdropTemplate")
frame:SetSize(280, 120)
frame:SetPoint("TOP", 0, -120)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:SetBackdrop({
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
frame:SetBackdropColor(0, 0, 0, 0.85)
frame:Hide()

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", 10, -8)
title:SetText("BaitSniper")

local status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
status:SetPoint("TOPRIGHT", -84, -10)

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetSize(32, 32)
icon:SetPoint("TOPLEFT", 10, -28)

local info = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
info:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, 0)
info:SetPoint("RIGHT", -10, 0)
info:SetJustifyH("LEFT")

local toggle = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
toggle:SetSize(70, 24)
toggle:SetPoint("BOTTOMLEFT", 10, 10)
toggle:SetScript("OnClick", function()
  if ns.scanning then ns.StopScanning() else ns.StartScanning() end
end)

local skip = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
skip:SetSize(50, 24)
skip:SetPoint("LEFT", toggle, "RIGHT", 4, 0)
skip:SetText("Skip")
skip:SetScript("OnClick", function() ns.SkipDeal() end)

local buy = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
buy:SetSize(130, 24)
buy:SetPoint("BOTTOMRIGHT", -10, 10)
buy:SetScript("OnClick", function() ns.BuyPressed() end)

local open = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
open:SetSize(70, 20)
open:SetPoint("TOPRIGHT", -8, -6)
open:SetText("Chart")
open:SetScript("OnClick", function() if ns.OpenTab then ns.OpenTab() end end)

function ns.UpdateUI()
  if ns.RefreshTab then
    local ok, err = pcall(ns.RefreshTab)
    if not ok then geterrorhandler()(err) end
  end
  if not frame:IsShown() then return end
  toggle:SetText(ns.scanning and "Stop" or "Start")
  local lr = ns.lastResult
  status:SetText((ns.scanning and ("|cff00ff00scanning|r " .. ns.CountWatch() .. " items") or "|cff888888idle|r")
    .. (lr and ("  ·  %s %.1fs ago"):format(GetItemInfo(lr.id) or lr.id, GetTime() - lr.t) or ""))
  local d = ns.deal
  if not d then
    icon:SetTexture(nil)
    info:SetText("No deal yet.")
    buy:SetText("BUY")
    buy:Disable()
    skip:Disable()
    return
  end
  local name, _, _, _, _, _, _, _, _, tex = GetItemInfo(d.itemID)
  icon:SetTexture(tex or (GetItemIcon and GetItemIcon(d.itemID)))
  info:SetText(string.format("%dx %s\n%s -> profit %s (%d%%)\nrelist at %s",
    d.quantity, name or d.itemID, ns.Money(d.expectedTotal),
    ns.Money(d.profit), math.floor(d.roi * 100), ns.Money(d.exit)))
  skip:Enable()
  if ns.purchaseState == "confirm" then
    buy:SetText("|cff00ff00CONFIRM|r"); buy:Enable()
  elseif ns.purchaseState then
    buy:SetText("..."); buy:Disable()
  else
    buy:SetText("BUY"); buy:Enable()
  end
end

-- A named button for keys and macros: /bsnipe bind BUTTON4, or a macro "/click BaitSniperBuyButton".
-- A key press or macro click is a real hardware event, which buying on the AH requires.
local keyButton = CreateFrame("Button", "BaitSniperBuyButton", UIParent)
keyButton:RegisterForClicks("AnyDown", "AnyUp")
-- Keys can click on press, release or both, and /click macros differ by client: act on the first
-- click of each press and ignore the matching release (within 0.25s), so one press = one action.
local lastPress = 0
keyButton:SetScript("OnClick", function()
  local now = GetTime()
  if now - lastPress < 0.25 then return end
  lastPress = now
  ns.BuyPressed()
end)

local BIND_ACTION = "CLICK BaitSniperBuyButton:LeftButton"
function ns.GetBuyKey()
  if not GetBindingKey then return end
  return GetBindingKey(BIND_ACTION) or GetBindingKey("BAITSNIPER_BUY")
end

function ns.BindBuyKey(key)
  if InCombatLockdown() then ns.Print("can't change keys in combat.") return end
  key = key and key:upper():gsub("%s+", "")
  if not key or key == "" then
    ns.Print("usage: /bsnipe bind <key>   e.g. BUTTON4, BUTTON5, F1, SHIFT-B, CTRL-SPACE")
    return
  end
  local previous = GetBindingAction and GetBindingAction(key)
  -- drop our old key first, so only one key buys
  for _, action in ipairs({ BIND_ACTION, "BAITSNIPER_BUY" }) do
    local old = GetBindingKey(action)
    if old then SetBinding(old) end
  end
  if not SetBindingClick(key, "BaitSniperBuyButton", "LeftButton") then
    ns.Print("|cffff4040the game didn't accept the key '" .. key .. "'.|r")
    return
  end
  SaveBindings(GetCurrentBindingSet())
  ns.Print("BUY key set to |cffffd100" .. key .. "|r.")
  if previous and previous ~= "" and previous ~= BIND_ACTION then
    ns.Print("(it was used for " .. previous .. ": that action no longer has this key)")
  end
end

function ns.UnbindBuyKey()
  if InCombatLockdown() then ns.Print("can't change keys in combat.") return end
  for _, action in ipairs({ BIND_ACTION, "BAITSNIPER_BUY" }) do
    local key = GetBindingKey(action)
    while key do
      SetBinding(key)
      key = GetBindingKey(action)
    end
  end
  SaveBindings(GetCurrentBindingSet())
  ns.Print("BUY key removed.")
end

function ns.ShowUI() frame:Show(); ns.UpdateUI() end
function ns.HideUI() frame:Hide() end
