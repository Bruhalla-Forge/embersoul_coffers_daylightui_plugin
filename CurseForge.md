# EmberSoul Coffers (DaylightUI Plugin)

**Know where your gold comes from, sell by your own rules, and always have a shopping list for what you're crafting, all inside DaylightUI.**

EmberSoul Coffers adds selling rules, shopping lists, gold tracking and price advice to DaylightUI's auction house, professions and tooltips. It also gives you a Coffers window for everything about your gold.

It's a plugin for [DaylightUI](https://daylightui.com), which is made by a different author. **You need DaylightUI 3.0.5 or newer.** Without it, this plugin does nothing.

Made for **WoW: Forever**.

---

## Features

### The Coffers window

| Tab | What it's for |
|---|---|
| **Overview** | Gold on hand for all your characters on this auction house, today, the last 30 days and gold on the market. A chart of your gold over time, where it came from and went, and a savings goal if you want one |
| **Ledger** | Every bit of gold in and out, in five views |
| **Prices** | Any item's price history, how many were listed, sales per day, how much the price swings, and its cheapest and most expensive days of the week. Your best earners, too |
| **What to make** | Your characters' recipes, ranked by profit and how fast they sell |
| **Shopping** | Your shopping list, wherever you are |

- **Best moves**, on the Overview, points out what's worth doing now: a profitable craft, an item selling well under its usual price, auctions you've been undercut on, and gold waiting in your mail.
- **What to make** shows who can craft each recipe and which materials are missing. Show only profitable recipes, ones you can craft now, or ones that sell at least 10 a day. One click puts the materials on your shopping list.

### The Ledger
Coffers counts loot, vendors, repairs, quests, trades, travel, training, mail and auctions, on every character you play. Look at all your characters on this auction house or just one, in five views:

| View | What it shows |
|---|---|
| **List** | Every entry, with bars and totals by source or by zone. Small loot from the same hour and zone is one line that opens up |
| **Graph** | What you earned and spent, or your gold over time, by day, week or month. Click a bar to see its entries |
| **Days** | One line for each day, week or month, with its biggest source |
| **Items** | The items you choose to follow: how many you bought and sold, and what that earned and cost you |
| **Characters** | Gold on hand, earned, spent and net for each character |

- **Find anything.** Search by item, player, quest or note, pick a source or a zone, or hide small amounts. You can copy the list as text.
- **See how you're doing.** Gold per hour this session, and how the days you're looking at compare with the ones before.
- **Set a savings goal** for one character or all of them on this auction house. The Overview shows how far along you are and about how many days are left.
- **Make it yours.** Right-click an entry to move it to another source or add a note. Archived entries can only be read.
- **It remembers.** Each character's newest 10,000 entries are kept ready, or up to 50,000 if you like, and up to 60,000 for all your characters together. Older ones are packed away for a year, or for as long as you choose, and you can load them again to look back. Totals by day are kept for good.
- Gold that changed while the plugin wasn't running is listed as **Not seen**, so the ledger can still match your real gold. The Ledger tab tells you whether it does.
- DaylightUI's own ledger counts only mail and auctions, so the two show different totals.

### Selling rules
- Pick a rule and DaylightUI's Sell tab fills in the price: a percentage or an amount under the cheapest listing, or the usual price.
- Set a **price floor**: a share of the usual price, a fixed amount, what the item cost you to buy or craft, or what a vendor pays. Below it, the item is held or posted at the floor, whichever you choose.
- Give rules to single items, to a whole item type, or to everything. Start from six ready-made rules or make your own.
- **No rule applies until you pick one**, and a price you type always wins.
- See what came back unsold and post it again with the **Repost** button, one item at a time.
- Get a line in chat when someone undercuts one of your auctions.

### Shopping list
- Add recipes from a panel on DaylightUI's profession window, or add items by hand. The list works out the materials and subtracts what your characters already own.
- **Search all** looks up today's prices.
- **Buy next** opens the next item on the Buy tab with the amount filled in. You press Buy yourself.
- Items a vendor sells are listed separately, once you've visited that vendor. What you've bought isn't asked for again while it's in the mail.

### More on the Buy tab
- **Deals only** shows only items well under their usual price. You choose how far under.
- For the open item: sales per day, how many you own, what yours cost, the average price for the amount you're buying, and a price chart.

### Tooltips
- A suggestion with a short reason: sell, vendor, disenchant, keep or hold. You set how much more than a vendor the auction house must pay.
- Sales per day, what an item disenchants into, the deposit, and how many of your recipes use it. Each line has its own switch.

---

## Opening the Coffers window

- Click the **minimap button**. Right-click it for the options.
- Click the **Coffers button** in DaylightUI's auction window, or the **coin icon** in its bag window.
- Click the **Coffers: gold today** data text in the strip under DaylightUI's minimap. First pick it for a slot in DaylightUI's options, under Minimap and info > Data texts.
- Type `/coffers`, or set a key.

The minimap button, the auction window button and the coin icon can each be switched off in the options.

## Commands

| Command | What it does |
|---|---|
| `/coffers` | Opens or closes the Coffers window |
| `/coffers options` | Opens the options |
| `/coffers list` | Prints your shopping list in chat |
| `/coffers market` | Shows which auction house this character uses, and how to change it |
| `/coffers probe` | Prints facts to paste into a bug report |
| `/coffers help` | Lists the commands |

`/cof` works too, unless another addon already uses it.

## Key bindings

Set these in the game's key bindings, under **EmberSoul Coffers**:

- Open or close Coffers
- Buy next on the shopping list
- Repost next expired auction

---

## Requirements

- **[DaylightUI](https://daylightui.com) 3.0.5 or newer**
- DaylightUI's Auction House module, for everything in the auction window
- DaylightUI's profession window, for the shopping panel

Gold tracking, tooltips and the Coffers window work without the last two.

If DaylightMogul runs your auction house or professions instead of DaylightUI, what Coffers adds there is off. The rest still works.

## Installing

1. Install DaylightUI.
2. Install this plugin like any other addon. Its folder is `EmberSoul_Coffers_Daylight`.
3. Log in. The settings are in DaylightUI's options, in the **EmberSoul Coffers** section.

---

## Good to know

- **It learns as you play.** Prices come from what you see at the auction house and from DaylightUI's searches and scans, so a new install knows little at first.
- A character's recipes are known once you've opened each of its professions. Its bags are known once you've logged in, and its bank once you've visited it.
- Prices are kept separately for each region and realm type. Rules, prices, gold history and the shopping list are shared by all your characters.
- Sales per day and disenchanting results are estimates.
- Undercut alerts come while DaylightUI's auction window is open.
- It buys, posts and cancels nothing by itself.
- If a DaylightUI update changes something the plugin uses, only that part switches off, with a line in chat. DaylightUI keeps working.
- The plugin is in English only.

---

## Feedback

Found a bug or something that doesn't look right? Leave a comment with a screenshot, plus any error from BugSack if there is one.

---

*This is an independent, free plugin by ExGadris, under the GPL-3.0 license. It isn't made by or affiliated with the author of DaylightUI, and it contains no code or art from it.*
