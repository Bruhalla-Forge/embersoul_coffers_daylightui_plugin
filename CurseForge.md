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
| **Overview** | What you made today and in the range you pick, gold on the market, your gold over time, where it came from and went, and what needs you now |
| **Ledger** | Every bit of gold in and out, in five views |
| **Prices** | One item's lowest and usual price, price history, how many were listed, sales per day, and its cheapest and most expensive days of the week |
| **What to make** | Your characters' recipes, ranked by profit and how fast they sell |
| **Shopping** | Your shopping list, wherever you are |

### What to do now
The Overview keeps an eye on eight things and tells you when one needs you:

- Auctions you've been undercut on
- Expired auctions to repost
- Auctions ending soon
- Auctions that ended, on any of your characters
- Mail waiting to be collected
- Prices that are getting old
- The best thing to craft
- The best deal

Each one has its own switch in the options. You choose how many hours ahead "ending soon" looks, and after how many hours or days prices count as old.

You can also set a **savings goal**, for one character or for all of them on this auction house. It shows how far along you are and about how many days are left.

### The side window at the auction house
A panel beside DaylightUI's auction window, with six views. It remembers which one you like on Buy, Sell and My auctions, and you can close it or switch it off.

| View | What it shows |
|---|---|
| **Shopping** | What's left to buy, and the next item |
| **Price** | Price history, sales per day, what you own and what it cost you, for the item you have open |
| **Deals** | Items well under their usual price that sell every day |
| **Watchlist** | Your DaylightUI favorites, with the lowest price last seen and how the usual price changed this week |
| **Craft** | The best things to make. One click puts the materials on your list |
| **Today** | What needs you, and today's auction gold |

The Buy tab also gets a **Deals only** switch. Both it and the Deals view use the Deal price you set in DaylightUI. For the item you open there, it also shows sales per day, how many you own, what yours cost, and the average price for the amount you're buying.

At the top of the auction window, beside **Full scan**, you see how long ago your last full scan was. It fades from green to orange as your prices get old. You pick both colors and how long that takes, in the options under Auction house.

### The Ledger
Coffers counts loot, vendors, repairs, quests, trades, travel, training, mail and auctions, on every character you play. Look at all your characters on this auction house or just one, in five views:

| View | What it shows |
|---|---|
| **List** | Every entry, with a graph on top and totals by source or by zone. Click a bar to see that day. Loot from the same hour and zone is one line that opens up, and so are vendor sales, or expenses of the same kind, made close together (auction expenses only for the same item) |
| **Graph** | What you earned and spent, or your gold over time, by day, week or month |
| **Days** | One line for each day, week or month, with its biggest source |
| **Items** | The items you follow, or everything you bought and sold: how many, and what that earned and cost you |
| **Characters** | Gold on hand, earned, spent and net for each character |

- **Find anything.** Search by item, player, quest or note, pick a source or a zone, or hide small amounts. You can copy the list into a spreadsheet.
- **See how you're doing.** Gold per hour this session, and how the days you're looking at compare with the ones before.
- **Make it yours.** Right-click an entry to move it to another source or add a note. Archived entries can only be read.
- **Mail between your own characters** is listed, but isn't counted as earned or spent for the whole account.
- **It remembers.** Each character's newest 10,000 entries are kept ready, or up to 50,000 if you like, and up to 60,000 for all your characters together. Older ones are packed away for a year, or for as long as you choose, and you can load them again to look back. Totals by day are kept for good.
- Gold that changed while the plugin wasn't running is listed as **Not seen**, so the ledger can still match your real gold. If something doesn't add up, the Ledger tells you.
- DaylightUI's own ledger counts only mail and auctions, so the two show different totals.

### What to make
- See cost, sale price, profit, margin and sales per day for every recipe your characters know.
- Pick a recipe for the full breakdown: who can make it, each material and its price, what's missing, and the auction house cut, for one or for as many as you want to make.
- It also shows how many you already have and have listed, so you don't craft more of what isn't selling.
- Recipes that would lose money are hidden until you ask for them. You can also filter by profession, by character, by what you can craft now, or by what sells at least 10 a day.
- In the options, under Professions, choose which prices profit goes by: the newest ones or the usual price. It counts for DaylightUI's profession window too. That window shows the profit of a whole craft, the list here that of one item.
- Put the materials on your shopping list right from there.

### Shopping list
- Add recipes from the shopping panel on DaylightUI's profession window or from What to make, or add items by name. The list works out the materials and subtracts what you already own.
- You'll find it on that panel, on a **Shopping** tab at the auction house, in the side window and in the Coffers window.
- **Group it** by where to buy things, or by recipe.
- **Choose whose materials count:** all your characters, the one you're on, or one you pick. What isn't counted is still named, so you don't buy it twice.
- **Update prices** looks up today's prices. **Next** opens the next item on the Buy tab with the amount filled in. You press Buy yourself.
- It points out prices well above usual, items nobody is selling, and recipes that would lose money.
- Items a vendor sells are listed separately, once you've visited that vendor, and a line in chat tells you when the vendor you're at sells something you need. What you've bought isn't asked for again while it's in the mail.

### Selling rules
- Pick a rule and DaylightUI's Sell tab fills in the price: a percentage or an amount under the cheapest listing, or the usual price.
- Set a **price floor**: a share of the usual price, a fixed amount, what the item cost you to buy or craft, or what a vendor pays. Below it, the item is held or posted at the floor, whichever you choose.
- Give rules to single items, to whole item types such as trade goods, or to everything else. Start from six ready-made rules or make your own on the new **Rules** tab at the auction house.
- The Sell tab warns you when a price would leave you with less than the item cost you.
- **No rule applies until you pick one**, and a price you type always wins.
- The **Expired** list on the Rules tab shows what came back unsold, and auctions you canceled after being undercut. **Repost** posts them again, one item at a time.
- Get a line in chat when someone undercuts one of your auctions.
- Tired of the second click when you post something cheap? Turn off **Ask before posting at a low price** in the options.

### Tooltips
- A suggestion with a short reason: sell, vendor, disenchant, keep or hold. You set how much more than a vendor the auction house must pay.
- Sales per day, what an item disenchants into, the deposit, how many of your recipes use it, and how long ago your last full scan was. Each line has its own switch.

---

## Opening the Coffers window

- Click the **minimap button**. Point at it to see today's gold and what needs you, or right-click it for the options.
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
- Open the next item on the shopping list
- Repost next expired auction

---

## Requirements

- **[DaylightUI](https://daylightui.com) 3.0.5 or newer**
- DaylightUI's Auction House module, for everything in the auction window
- DaylightUI's profession window, for the shopping panel and the prices its profits go by

Gold tracking, tooltips and the Coffers window work without the last two.

If DaylightMogul runs your auction house or professions instead of DaylightUI, what Coffers adds there is off. The rest still works.

## Installing

1. Install DaylightUI.
2. Install this plugin like any other addon. Its folder is `EmberSoul_Coffers_Daylight`.
3. Log in once on each of your characters, so Coffers knows who is yours. The settings are in DaylightUI's options, in the **EmberSoul Coffers** section, or behind the gear in the Coffers window.

---

## Good to know

- **It learns as you play.** Prices come from what you see at the auction house and from DaylightUI's searches and full scans, so a new install knows little at first. A full scan is the quickest way to start. Sales per day, deals and the best crafts need a few days of prices, and the cheapest day of the week needs about two weeks.
- A character's recipes are known once you've opened each of its professions. Its bags are known once you've logged in, and its bank once you've visited it.
- Rules and the shopping list are shared by all your characters. Prices and gold totals are shared by your characters on the same auction house, and kept separately for each region and realm type.
- Sales per day and disenchanting results are estimates.
- Undercut alerts come while DaylightUI's auction window is open.
- The side window needs room next to the auction window. If your screen is too narrow, it stays closed and its button says why.
- If a DaylightUI update changes something the plugin uses, only that part switches off, with a line in chat. DaylightUI keeps working.
- The plugin is in English only.

---

## Feedback

Found a bug or something that doesn't look right? Leave a comment with a screenshot, plus any error from BugSack if there is one.

---

*This is an independent, free plugin by ExGadris, under the GPL-3.0 license. It isn't made by or affiliated with the author of DaylightUI, and it contains no code or art from it.*
