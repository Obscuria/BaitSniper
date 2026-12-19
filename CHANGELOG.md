# Changelog

## 0.6.2
- The tab and the small popup now show the last check: which item, and how many seconds ago. Each BUY-key press in hunt mode updates it.
- With `/bsnipe debug` on, every hunt press says in chat which item it checks, the cheapest price found, or that the AH is busy and the check is queued.
- A hunt press with an empty watchlist now says so.

## 0.6.1
- Icon in the game's AddOns list (a spyglass).

## 0.6.0
- Hunt mode: pressing BUY with no deal checks right away, so pressing repeatedly buys a bait on the next press (like Goonberg's quick-buy key). Click a row to hunt only that item.
- A deal older than 2 seconds is re-checked before buying.

## 0.5.8
- The shown deal is re-checked every other search and disappears as soon as it's gone.
- A higher server quote is still bought if it keeps the minimum margin and profit.
- No repeated alerts for a cheap listing that just turned out to be gone.

## 0.5.7
- BUY key: Options > Keybindings, `/bsnipe bind <key>`, or a macro `/click BaitSniperBuyButton`.

## 0.5.6
- Fix: WoW Forever has no global `GetItemInfo` (it's `C_Item.GetItemInfo`).

## 0.5.0 – 0.5.5
- Defaults for a young server economy; `/bsnipe settings`.
- Shift-click and drag & drop into the watch box; click a row to open the item in the AH.
- Row tooltips explain why the last check didn't buy; live searches per minute.

## 0.4.0
- Journal of what the market did (`/bsnipe stats`).

## 0.3.0
- Reads AuctionMaster's "Sells: very well / well / poorly" from its tooltip.

## 0.2.0
- Profit-based deals: AH cut, realistic relist price, liquidity cap, dump detection.

## 0.1.0
- First version: Goonberg Terminal tab, watchlist scanner, one-key buy.
