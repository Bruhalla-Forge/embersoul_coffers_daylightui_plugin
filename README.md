<p align="center">
  <img src="Media/logo.png" alt="EmberSoul Coffers logo: an ember-orange and soul-purple flame" width="128">
</p>

# EmberSoul Coffers (DaylightUI Plugin)

A World of Warcraft addon for **WoW: Forever** (client 1.60.1, Interface 16001). It is a plugin for [DaylightUI](https://daylightui.com) that adds selling rules, shopping lists, gold tracking and price advice to DaylightUI's auction house, professions and tooltips, and a Coffers window of its own.

It needs **DaylightUI 3.0.5 or newer** and does nothing without it. DaylightUI is made by a different author. This plugin is by **ExGadris**.

This page describes version 0.6.1.

## What it does

### Selling rules
- A rule sets the price on DaylightUI's Sell tab: a percentage or an amount under the cheapest listing, or the usual price.
- A rule can have a **price floor**: a share of the usual price, a fixed amount, what the item cost you to buy or craft, or what a vendor pays. Under the floor the item is held, or posted at the floor, as you choose.
- A rule can cover single items, whole item types such as trade goods, or everything else. Six ready-made rules are there to start from, also right on the Sell tab.
- The Sell tab warns you when a price would leave you with less than the item cost you.
- No rule applies until you pick one, and a price you type always wins. DaylightUI still does the searching, confirming and posting.
- The **Expired** list on the Rules tab shows what came back unsold, and auctions you canceled after being undercut. **Repost** posts them again, one item at a time, and My auctions has a link to it.
- A line in chat when someone undercuts one of your auctions, while the auction window is open.
- **Ask before posting at a low price** in the options: off, one click posts, also under a vendor's price or far under what others ask.

### Shopping list
- Add a recipe and how many you want from the panel on DaylightUI's profession window or from What to make, or add single items by name. The list works out the materials and what you still need.
- Group it by where to buy things or by recipe. Count what all your characters have, only the one you're on, or one you pick. What isn't counted is still named, so you don't buy it twice.
- It's in four places: the profession panel, a **Shopping** tab at the auction house, the side window and the Coffers window.
- **Update prices** looks up today's prices. **Next** names the next item and opens it on DaylightUI's Buy tab with the amount filled in. You press Buy yourself.
- It marks prices that are only the usual one, prices well above usual, items nobody is selling, and recipes that would lose money.
- Items a vendor sells are listed separately, once you've visited that vendor. A line in chat tells you when the vendor you're at sells something on your list. What you bought isn't asked for again while it's in the mail.

### The side window at the auction house

A panel on the right of DaylightUI's auction window, on every tab, with six views. It remembers which one you like on Buy, Sell and My auctions.

| View | What it shows |
|---|---|
| **Shopping** | What is left to buy, and the next item |
| **Price** | Price history, sales per day, what you own and what it cost you, for the item you have open |
| **Deals** | Items under your Deal price that sell every day |
| **Watchlist** | Your DaylightUI favorites, with the lowest price last seen and how the usual price changed this week |
| **Craft** | The best things to make, with a + that puts the materials on your list |
| **Today** | What needs you, and today's auction gold |

The Buy tab also gets a **Deals only** switch. It uses DaylightUI's own Deal price.

At the top of the auction window, beside **Full scan**, you see how long ago your last full scan was. It fades from green to orange as your prices get old. You pick both colors and how long that takes, in the options under Auction house.

### The Coffers window

| Tab | What it shows |
|---|---|
| **Overview** | What you made in the range you pick and today, gold on the market, gold over time, where it came from and went, recent activity, a savings goal, and **What to do now** |
| **Ledger** | Where your gold came from and went, in five views: List, Graph, Days, Items and Characters |
| **Prices** | One item's price history, how many were listed, sales per day, the cheapest and most expensive days of the week, and your own sales |
| **What to make** | The recipes of all your characters on this market, with cost, sale price, profit, margin and sales per day, and the full sum for one or for as many as you want to make |
| **Shopping** | The same shopping list, wherever you are |

**What to do now** lists undercut auctions, expired ones to repost, auctions ending soon, auctions that ended on any of your characters, waiting mail, an old full scan, the best craft and the best deal. The options have a page for it, with a switch for each, how far ahead "ending soon" looks and when prices count as old. **Choose what shows** on the Overview opens that page.

**What to make** and the profits in DaylightUI's profession window go by the newest prices or by usual prices. One choice in the options, under Professions, sets both. The profession window shows the profit of a whole craft, the list in What to make that of one item.

### The ledger

- **List:** every entry, with bars and totals by source or by zone. Click a bar to see that day. Search by item, player, quest or note, hide small amounts, and copy it into a spreadsheet. Loot from the same hour and zone is one line that opens up, and so are vendor sales, or expenses of the same kind, made close together (auction expenses only for the same item).
- **Graph:** earned and spent, or your gold over time, by day, week or month. Click a bar to see its entries.
- **Days:** one line per day, week or month, with the biggest source of each.
- **Items:** the items you add yourself, or everything you bought and sold in the range, with how many and what that earned and cost you.
- **Characters:** gold on hand, earned, spent and net for each character. A right-click forgets a character you deleted.
- The time range and the character are shared with the Overview. A line at the top compares the range with the one before it.
- Gold you mail between your own characters has its own source and stays out of the totals for all characters. That starts with 0.4.0: older entries stay as they were, but you can move them by hand. Log in once on each character so Coffers knows its full name.
- **Gold per hour** for the current session, which a `/reload` doesn't restart.
- Right-click an entry to move it to another source or give it a note. The amount can't be changed.
- The newest 10,000 entries of each character are kept ready (1,000 to 50,000 in the options). Older ones are packed into an archive for a year, or as long as you choose, and **Load older entries** brings them back for as long as the window is open, to read, search and copy, not to change. All your characters together keep up to 60,000: past that, the oldest entries of characters you aren't playing are archived first. Totals by day are kept for good.

The ledger counts loot, vendors, repairs, quests, trades, travel, training, mail and auctions. DaylightUI's own ledger counts only mail and auctions, so the two show different totals.

### Tooltips
- A Coffers section on item tooltips: a suggestion (sell, vendor, disenchant, keep or hold) with a short reason, what to do if you sell something worth keeping, sales per day, what it disenchants into, the deposit, how many of your recipes use it, and how long ago your last full scan was. Each line has its own switch. With **Disenchanting** off, Coffers doesn't suggest disenchanting anywhere either.

## Opening the Coffers window

- The minimap button. Its tooltip shows today's gold and what needs you. Right-click it for the options.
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
- Open the next item on the shopping list
- Repost next expired auction

## Options

In DaylightUI's options, in the **EmberSoul Coffers** section, or with the gear in the Coffers window. They are saved in your DaylightUI profile. Prices, gold history, rules and the shopping list are shared by all your characters.

## Requirements

- [DaylightUI](https://daylightui.com) 3.0.5 or newer
- DaylightUI's Auction House module, for everything in the auction window
- DaylightUI's profession window, for the shopping panel and the prices its profits go by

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
| `UI/Kit.lua` | The dropdowns, lists, boxes and text the pages share |
| `Tooltip.lua` | The tooltip lines and the suggestion |
| `AH/SellRules.lua` | Your rules on the Sell tab |
| `AH/RulesTab.lua` | The Rules tab and its Expired list |
| `AH/MyAuctions.lua` | Your auctions: expired, repost and undercut alerts |
| `AH/BuyExtras.lua` | The extras on the Buy tab |
| `AH/Side.lua` | The side window at the auction house |
| `AH/ScanAge.lua` | How long ago the last full scan was, in the auction window |
| `AH/ShoppingTab.lua` | The shopping list at the auction house and in the Coffers window |
| `Craft/Pane.lua` | The panel on the profession window |
| `Window/Window.lua` | The Coffers window |
| `Window/Maths.lua` | The numbers behind its pages |
| `Window/Todo.lua` | What to do now |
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
| `Media/` | The logo and the icons |

## Reporting bugs

Open an issue here. A screenshot helps, and so does any error text from BugSack and what `/coffers probe` prints.

## License

GPL-3.0. See [LICENSE](LICENSE). Copyright ExGadris.

This is an independent, free plugin. It isn't made by or affiliated with the author of DaylightUI, and it contains no code or art from it.
