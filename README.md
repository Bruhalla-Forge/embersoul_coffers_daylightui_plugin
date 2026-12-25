<p align="center">
  <img src="Media/logo.png" alt="EmberSoul Coffers logo: an ember-orange and soul-purple flame" width="128">
</p>

# EmberSoul Coffers (DaylightUI Plugin)

A World of Warcraft addon for **WoW: Forever** (client 1.60.1, Interface 16001). It is a plugin for [DaylightUI](https://daylightui.com) that adds selling rules, shopping lists, gold tracking and price advice to DaylightUI's auction house, professions and tooltips, and a Coffers window of its own.

It needs **DaylightUI 3.0.5 or newer** and does nothing without it. DaylightUI is made by a different author. This plugin is by **ExGadris**.

This page describes version 0.3.1.

## What it does

### Selling rules
- A rule sets the price on DaylightUI's Sell tab: a percentage or an amount under the cheapest listing, or the usual price.
- A rule can have a **price floor**: a share of the usual price, a fixed amount, what the item cost you to buy or craft, or what a vendor pays. Under the floor the item is held, or posted at the floor, as you choose.
- Give a rule to single items, to a whole item type, or to everything. Six ready-made rules are there to start from.
- No rule applies until you pick one, and a price you type always wins. DaylightUI still does the searching, confirming and posting.
- The **Expired** list on the Rules tab shows what came back unsold. The **Repost** button posts them again, one item at a time.
- A line in chat when someone undercuts one of your auctions, while the auction window is open.

### Shopping list
- Add a recipe and how many you want from the panel on DaylightUI's profession window, or add single items by hand. The list works out the materials, and counts what's in your bags, your bank and on your other characters.
- It's in three places: the profession panel, a **Shopping** tab at the auction house, and the Coffers window.
- **Search all** looks up today's prices. **Buy next** opens the next item on DaylightUI's Buy tab with the amount filled in. You press Buy yourself.
- Items a vendor sells are listed separately, once you've visited that vendor. What you bought isn't asked for again while it's in the mail.

### More on the Buy tab
- A **Deals only** switch that shows only items well under their usual price.
- For the open item: sales per day, how many you own, what yours cost, the average price for the amount you're buying, and a price chart.

### The Coffers window

| Tab | What it shows |
|---|---|
| **Overview** | Gold on hand, today, the last 30 days and gold on the market, gold over time, where it came from and went, your best moves right now, and a savings goal if you set one |
| **Ledger** | Where your gold came from and went, in five views: List, Graph, Days, Items and Characters |
| **Prices** | One item's price history, how many were listed, sales per day, the cheapest and most expensive days of the week, and your own sales |
| **What to make** | The recipes of all your characters on this market, with cost, sale price, profit and sales per day |
| **Shopping** | The same shopping list, wherever you are |

### The ledger

- **List:** every entry, with bars and totals by source or by zone. Search it by item, player, quest or note, hide small amounts, and copy it as text. Small loot from the same hour and zone is one line that opens up.
- **Graph:** earned and spent, or your gold over time, by day, week or month. Click a bar to see its entries.
- **Days:** one line per day, week or month, with the biggest source of each.
- **Items:** the items you choose to follow, with how many you bought and sold and what that earned and cost you.
- **Characters:** gold on hand, earned, spent and net for each character.
- The time range, the character and the source or zone you pick are kept when you switch views. Items can't be split by zone, and Characters always lists everyone. The title line compares the range with the one before it.
- **Gold per hour** for the current session, which a `/reload` doesn't restart.
- Right-click an entry to move it to another source or give it a note. The amount can't be changed.
- The newest 10,000 entries of each character are kept ready (1,000 to 50,000 in the options). Older ones are packed into an archive for a year, or as long as you choose, and **Load older entries** brings them back for as long as the window is open, to read, search and copy, not to change. All your characters together keep up to 60,000: past that, the oldest entries of characters you aren't playing are archived first. Totals by day are kept for good.

The ledger counts loot, vendors, repairs, quests, trades, travel, training, mail and auctions. DaylightUI's own ledger counts only mail and auctions, so the two show different totals.

### Tooltips
- A Coffers section on item tooltips: a suggestion (sell, vendor, disenchant, keep or hold) with a short reason, sales per day, what it disenchants into, the deposit, and how many of your recipes use it. Each line has its own switch.

## Opening the Coffers window

- The minimap button. Right-click it for the options.
- The Coffers button in the header of DaylightUI's auction window.
- The coin icon in DaylightUI's bag window.
- The "Coffers: gold today" data text, in the strip under DaylightUI's minimap. Pick it for a slot in DaylightUI's options, under Minimap and info > Data texts.
- `/coffers`, or a key of your choice.

The minimap button, the auction window button and the coin icon each have a switch in the options.

## Commands

`/cof` is short for `/coffers`, unless another addon already uses it. `/dui coffers` works too.

| Command | What it does |
|---|---|
| `/coffers` | Opens or closes the Coffers window |
| `/coffers options` | Opens the options |
| `/coffers list` | Prints your shopping list in chat |
| `/coffers market` | Shows which auction house this character uses, and how to change it |
| `/coffers probe` | Prints facts to paste into a bug report |
| `/coffers help` | Lists the commands |

## Key bindings

In the game's key bindings, under **EmberSoul Coffers**. None has a key until you set one.

- Open or close Coffers
- Buy next on the shopping list
- Repost next expired auction

## Options

In DaylightUI's options, in the **EmberSoul Coffers** section. They are saved in your DaylightUI profile. Prices, gold history, rules and the shopping list are shared by all your characters.

## Requirements

- [DaylightUI](https://daylightui.com) 3.0.5 or newer
- DaylightUI's Auction House module, for everything in the auction window
- DaylightUI's profession window, for the shopping panel

Gold tracking, tooltips and the Coffers window work without those two parts.

If DaylightMogul runs your auction house or professions instead of DaylightUI, what Coffers adds there is off. The rest still works.

## Installing from this repo

1. Install DaylightUI 3.0.5 or newer.
2. Download or clone this repo into the Forever client's `Interface\AddOns` folder. The folder must be named `EmberSoul_Coffers_Daylight`, exactly like the `.toc` file, or the game won't load it. The repo has a different name, so rename the folder.
3. Log in, or `/reload` if you're already in game.

`README.md`, `CurseForge.md` and `.gitattributes` aren't part of the addon, and the game ignores them.

## How it's built

- It never edits DaylightUI's files. Only `Daylight.lua` touches DaylightUI's inner workings, and it checks that each piece exists first.
- If a piece is missing after a DaylightUI update, or something in the plugin errors, only that part switches off, with a line in chat. DaylightUI keeps working.
- If a selling rule errors, the item is held. It never goes up at a price the rule didn't set.
- It buys, posts and cancels nothing by itself.

| File | What it does |
|---|---|
| `Core.lua` | Start-up, chat output, events, the safety switches, settings, commands and key bindings |
| `Daylight.lua` | The connection to DaylightUI: its windows, widgets, Sell and Buy tabs |
| `Data.lua` | The saved data, and which market and character you're on |
| `Import.lua` | Brings in existing Coffers data at login, if there is any |
| `Options.lua` | The section in DaylightUI's options |
| `Inventory.lua` | What you own in bags, bank and on other characters |
| `Prices.lua` | The price history |
| `Disenchant.lua` | What items disenchant into |
| `Recipes.lua` | Every character's recipes, and what they cost to make |
| `Rules.lua` | Selling rules |
| `Archive.lua` | Packs and unpacks old ledger entries |
| `Ledger.lua` | Gold tracking |
| `MailWatch.lua` | Tells the ledger what gold in the mail is for |
| `ShoppingList.lua` | The shopping list |
| `UI/Charts.lua` | The charts |
| `Tooltip.lua` | The tooltip lines and the suggestion |
| `AH/SellRules.lua` | Your rules on the Sell tab |
| `AH/RulesTab.lua` | The Rules tab and its Expired list |
| `AH/MyAuctions.lua` | Your auctions: expired, repost and undercut alerts |
| `AH/BuyExtras.lua` | The extras on the Buy tab |
| `AH/ShoppingTab.lua` | The shopping list at the auction house and in the Coffers window |
| `Craft/Pane.lua` | The panel on the profession window |
| `Window/Window.lua` | The Coffers window |
| `Window/Maths.lua` | The numbers behind its pages |
| `Window/Goal.lua` | The savings goal |
| `Window/Overview.lua` | The Overview page |
| `Window/LedgerPage.lua` | The Ledger page around its views |
| `Window/LedgerList.lua` | The List view |
| `Window/LedgerGraph.lua` | The Graph view |
| `Window/LedgerDays.lua` | The Days view |
| `Window/LedgerItems.lua` | The Items view |
| `Window/LedgerChars.lua` | The Characters view |
| `Window/PricesPage.lua` | The Prices page |
| `Window/MakePage.lua` | The What to make page |
| `Window/ShoppingPage.lua` | The Shopping page |
| `Openers.lua` | The minimap button, the auction window button, the bag icon, the data text and the key |
| `Bindings.xml` | The key bindings |
| `Media/` | The logo and the coin icon |

## Reporting bugs

Open an issue here. A screenshot helps, and so does any error text from BugSack and what `/coffers probe` prints.

## License

GPL-3.0. See [LICENSE](LICENSE). Copyright ExGadris.

This is an independent, free plugin. It isn't made by or affiliated with the author of DaylightUI, and it contains no code or art from it.
