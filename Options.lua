-- EmberSoul Coffers: settings (GPL-3.0, see Core.lua).
--
-- Registers our module with DaylightUI, so the settings (ns.DEFAULTS) live in the
-- player's DaylightUI profile, and draws the pages of our section in its options:
-- Tooltips, Auction house, What to do now, Professions, Window and buttons, and Data. The rows and
-- pages follow DaylightUI's API.md. Fires SettingsChanged(path, value) when one changes.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger

-- disabled = off("tooltip.on"): the row is dimmed while that switch is off, or another one named.
local function off(key, other)
    return function(get) return not get(key) or other ~= nil and not get(other) end
end

---------------------------------------------------------------------------
-- Rows of our own on the Data page
---------------------------------------------------------------------------

local ROW_PAD = 14

local function ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

-- A name on the left and a value on the right, read again at each refresh.
local function infoRow(label, value)
    return {
        type = "custom", label = label, fits = true,
        build = function(row)
            row.coffersName = API.Text(row, "body", "LEFT")
            row.coffersName:SetPoint("LEFT", row, "LEFT", ROW_PAD, 0)
            row.coffersName:SetText(label)
            row.coffersValue = D.Text(row, "body", "RIGHT")
            row.coffersValue:SetPoint("RIGHT", row, "RIGHT", -ROW_PAD, 0)
        end,
        update = function(row)
            ink(row.coffersName, "TEXT")
            ink(row.coffersValue, "VALUE")
            row.coffersValue:SetText(value())
        end,
        height = function() return 30 end,
    }
end

local MARKET_KEYS = { "auto" }
local MARKET_WORDS = { auto = "Let the game decide" }
for _, r in ipairs(Data.RULESETS) do
    MARKET_KEYS[#MARKET_KEYS + 1] = r.key
    MARKET_WORDS[r.key] = r.label
end

local marketRow = {
    type = "dropdown", label = "This character's auction house", values = MARKET_WORDS, order = MARKET_KEYS,
    desc = "Which auction house's prices and gold belong to this character. Change it only when the game gets it wrong.",
    get = function()
        return Data.MarketChosen() and tostring(Data.MarketKey()):match("%-(.+)$") or "auto"
    end,
    set = function(key)
        if key ~= "auto" then return Data.SetMarket(Data.MakeMarketKey(Data.Region(), key), true) end
        if Data.UseGameMarket() then return true end
        ns.Print("the game doesn't say which auction house you're on, so nothing changed.")
        return false
    end,
    -- The one that counts now, also while the game decides. Not in DaylightUI's API.md: without
    -- it the box shows the choice instead.
    shownAs = function() return Data.MarketLabel(Data.MarketKey()) end,
}

-- 12345 -> "12,345"
local function count(n)
    local text, more = string.format("%.0f", n), nil
    repeat
        text, more = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
    until more == 0
    return text
end

local function keptText() return count(Ledger.ArchiveInfo(nil).kept) end

local function archivedText()
    local info = Ledger.ArchiveInfo(nil)
    return count(info.archived) .. (info.bad > 0 and ", " .. count(info.bad) .. " damaged" or "")
end

-- Archiving takes a moment after the limit was changed.
ns.Listen("ArchiveChanged", function()
    ns.Debounce("options ledger entries", 0.2, API.RefreshOptions, "options ledger entries")
end, "options ledger entries")

local ARCHIVE_WORDS = { [90] = "3 months", [180] = "6 months", [365] = "1 year", [730] = "2 years", [0] = "Forever" }
local ARCHIVE_ORDER = { 90, 180, 365, 730, 0 }

local function sizeText()
    return string.format("about %.1f MB (estimate)", Data.MemoryKB() / 1024)
end

---------------------------------------------------------------------------
-- Delete buttons. A press asks in DaylightUI's question box; without the box a
-- second press within a few seconds is the answer.
---------------------------------------------------------------------------

local armed = {}   -- what to delete -> GetTime() of the first press

local function deleteButton(name, label, desc, question, done, run)
    local function go()
        if run() then
            ns.Print(done)
        else
            ns.Print("nothing can be saved right now, so nothing was deleted.")
        end
        API.RefreshOptions()
    end
    return {
        type = "button", label = label, text = "Delete", desc = desc,
        func = ns.Guard(function()
            local ask = ns.D.Ask
            if type(ask) == "function" and ask({ text = question, yes = "Delete", no = "Keep it",
                    onYes = ns.Guard(go, "delete " .. name) }) ~= false then
                return
            end
            local at = armed[name]
            armed[name] = GetTime()
            -- Under half a second is a double-click, not a second thought.
            if at and GetTime() - at > 0.5 and GetTime() - at < 8 then
                armed[name] = nil
                return go()
            end
            ns.Print("%s Press the button again to do it.", question)
        end, "delete button " .. name),
    }
end

---------------------------------------------------------------------------
-- The time since the last full scan: when it is old, and its colors. UNVERIFIED: a "gradient"
-- row and noSearch work in DaylightUI's options but aren't in its API.md's list.
---------------------------------------------------------------------------

local function scanColors() return { lo = ns.Opt("scanColor.new"), hi = ns.Opt("scanColor.old") } end

local function setScanColors(pair)
    ns.SetOpt("scanColor.new", pair.lo)
    ns.SetOpt("scanColor.old", pair.hi)
end

local function usualScanColors() return { lo = ns.DEFAULTS.scanColor.new, hi = ns.DEFAULTS.scanColor.old } end

-- It shows neither in the auction window nor in tooltips.
local function noScanTime(get)
    return not get("ah.scanAge") and not (get("tooltip.on") and get("tooltip.scan"))
end

-- Both pages that go by this time have its rows, so nobody has to look for them on the other.
-- Search finds the first page's.
local function oldPriceRows(again)
    local function unused(get) return noScanTime(get) and not get("todo.scan") end
    return { type = "slider", key = "todo.age", label = "Prices are old after", min = 1, max = 99, step = 1, disabled = unused, noSearch = again,
             desc = "Counted from your last full scan. The reminder under What to do now comes then, and the time since your last full scan has its second color." },
        { type = "dropdown", key = "todo.unit", label = "Counted in", disabled = unused, noSearch = again,
          desc = "Whether the number above is hours or days.",
          values = { hours = "Hours", days = "Days" }, order = { "hours", "days" } }
end

local oldAfter, oldUnit = oldPriceRows()
local oldAfterAgain, oldUnitAgain = oldPriceRows(true)

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

local tooltips = {
    id = "tooltips", label = "Tooltips", desc = "What Coffers adds to an item's tooltip.",
    groups = {
        { label = "Tooltip lines", switch = "tooltip.on", items = {
            { type = "toggle", key = "tooltip.on", label = "Coffers lines",
              desc = "Adds a Coffers section to item tooltips." },
            { type = "toggle", key = "tooltip.advice", label = "Suggestion", disabled = off("tooltip.on"),
              desc = "Sell, vendor, disenchant, keep or hold." },
            { type = "toggle", key = "tooltip.reason", label = "Reason for the suggestion", disabled = off("tooltip.on", "tooltip.advice"),
              desc = "A short line under the suggestion that says why." },
            { type = "toggle", key = "tooltip.ifSold", label = "If you sell it", disabled = off("tooltip.on", "tooltip.advice"),
              desc = "For something worth keeping: the best way to sell it anyway." },
            { type = "toggle", key = "tooltip.perDay", label = "Sales per day", disabled = off("tooltip.on"),
              desc = "About how many sell each day, from the prices seen so far." },
            { type = "toggle", key = "tooltip.deposit", label = "Deposit", disabled = off("tooltip.on"),
              desc = "What listing it at the auction house costs up front." },
            { type = "toggle", key = "tooltip.usedIn", label = "Used in your recipes", disabled = off("tooltip.on"),
              desc = "How many of your characters' recipes need it." },
            { type = "toggle", key = "tooltip.usual", label = "Usual price", disabled = off("tooltip.on"),
              desc = "Only shows while DaylightUI's own usual price line is off." },
            { type = "toggle", key = "tooltip.scan", label = "Last full scan", disabled = off("tooltip.on"),
              desc = "How long ago your last full scan was, on items you can sell at the auction house. Its colors, and when it counts as old, are on the Auction house page under Full scan." },
        } },
        { label = "Disenchanting", switch = "tooltip.disenchant", items = {
            { type = "toggle", key = "tooltip.disenchant", label = "Disenchanting",
              desc = "What disenchanting an item brings, in its tooltip. While this is off, Coffers doesn't suggest disenchanting anywhere either. DaylightUI's own Disenchant line has its own switch, in its Auction House options under Prices." },
            { type = "toggle", key = "tooltip.materials", label = "Disenchanting materials", disabled = off("tooltip.on", "tooltip.disenchant"),
              desc = "Each material it can turn into, with the chance and the price." },
            { type = "toggle", key = "tooltip.who", label = "Who can disenchant it", disabled = off("tooltip.on", "tooltip.disenchant"),
              desc = "Your characters who can, or the Enchanting skill it takes." },
        } },
        { label = "Sell or vendor", items = {
            { type = "dropdown", key = "advisor.mode", label = "Suggest the auction house when it pays",
              desc = "How much more than a vendor it must pay, after the auction house's cut.",
              values = { pct = "A percentage more", fixed = "A fixed amount more" }, order = { "pct", "fixed" } },
            { type = "slider", key = "advisor.pct", label = "Percent more than a vendor", min = 0, max = 200, step = 5,
              desc = "20 means the auction house must pay at least 20% more.",
              hidden = function(get) return get("advisor.mode") ~= "pct" end },
            { type = "dropdown", key = "advisor.fixed", label = "Amount more than a vendor",
              desc = "The auction house must pay at least this much more for each item.",
              values = { [100] = "1 silver", [500] = "5 silver", [1000] = "10 silver", [2500] = "25 silver",
                         [5000] = "50 silver", [10000] = "1 gold", [50000] = "5 gold", [100000] = "10 gold" },
              order = { 100, 500, 1000, 2500, 5000, 10000, 50000, 100000 },
              hidden = function(get) return get("advisor.mode") ~= "fixed" end },
        } },
    },
}

local auctions = {
    id = "auctions", label = "Auction house", desc = "What Coffers adds to DaylightUI's auction house.",
    groups = {
        { label = "Selling", items = {
            { type = "toggle", key = "ah.rules", label = "Selling rules",
              desc = "Your rules set the prices on the Sell tab. An item without a rule keeps DaylightUI's price. While this is off, no rule sets a price. The Rules tab and its Expired list still work." },
            { type = "toggle", key = "ah.askLow", label = "Ask before posting at a low price",
              desc = "A price under what a vendor pays, or far under what others ask, needs a second click on Post or Repost. While this is off, the first click posts it, also when the game itself would ask. A rule that can't check its floor still asks." },
            { type = "toggle", key = "alerts.undercut", label = "Undercut alerts",
              desc = "A chat line when someone undercuts one of your auctions, while the auction window is open." },
        } },
        { label = "Side window", items = {
            { type = "toggle", key = "side.on", label = "Side window",
              desc = "A Coffers window at the right of the auction window, on every tab: your shopping list, prices, deals, your favorites, what to craft and what to do today. A button beside the Coffers button opens and closes it." },
        } },
        { label = "Buying", items = {
            { type = "toggle", key = "ah.shopping", label = "Shopping tab", reload = true,
              desc = "Your shopping list at the auction house, with a button that opens the next item on Buy. The tab comes or goes after a /reload." },
            { type = "toggle", key = "alerts.vendor", label = "Vendor reminder",
              desc = "A chat line when a vendor you open sells something on your shopping list." },
            { type = "toggle", key = "ah.buyInfo", label = "Extra facts on the Buy tab",
              desc = "For the open item: sales per day, how many you own, what yours cost, and what each costs on average for the amount you're buying." },
        } },
        { label = "Full scan", items = {
            { type = "toggle", key = "ah.scanAge", label = "Time since your last full scan",
              desc = "Beside Full scan at the top of the auction window." },
            { type = "gradient", label = "Colors for that time", disabled = noScanTime, get = scanColors, set = setScanColors, default = usualScanColors,
              desc = "Left: right after a scan. Right: once prices are old. It fades from one to the other, in item tooltips too." },
            oldAfter, oldUnit,
        } },
    },
}

local todo = {
    id = "todo", label = "What to do now", desc = "What Coffers reminds you of on its Overview page. All but the best craft and the best deal also show in the side window's Today and in the tooltips of the minimap button and the data text.",
    groups = {
        { label = "Your auctions", items = {
            { type = "toggle", key = "todo.undercut", label = "Undercut auctions",
              desc = "Someone sells the same for less." },
            { type = "toggle", key = "todo.expired", label = "Expired auctions to repost",
              desc = "Auctions that didn't sell and can go up again." },
            { type = "toggle", key = "todo.ending", label = "Auctions ending soon",
              desc = "Auctions that run out within the hours below." },
            { type = "slider", key = "todo.hours", label = "Hours ahead", min = 1, max = 24, step = 1, disabled = off("todo.ending"),
              desc = "How many hours before its end an auction counts as ending soon." },
            { type = "toggle", key = "todo.ended", label = "Ended auctions to collect",
              desc = "On any of your characters. It goes away once that character has opened the mailbox." },
        } },
        { label = "Old prices", items = {
            { type = "toggle", key = "todo.scan", label = "Old prices",
              desc = "Reminds you when it's time for a full scan." },
            oldAfterAgain, oldUnitAgain,
        } },
        { label = "Everything else", items = {
            { type = "toggle", key = "todo.mail", label = "Mail waiting",
              desc = "Letters in the mailbox of any of your characters." },
            { type = "toggle", key = "todo.craft", label = "Best thing to craft",
              desc = "The craft that earns the most right now." },
            { type = "toggle", key = "todo.deal", label = "Best deal to buy",
              desc = "Something for sale far under its usual price." },
        } },
    },
}

local professions = {
    id = "professions", label = "Professions", desc = "What Coffers adds to DaylightUI's profession window, and the prices its profits go by.",
    groups = {
        { label = "Profit", items = {
            { type = "dropdown", key = "make.prices", label = "Prices used for profit",
              desc = "For DaylightUI's profession window, What to make and the crafts Coffers suggests. Newest: the lowest price when an item was last seen, or its usual price once that was 12 hours ago. Usual: a middle price over many days, so one odd listing hardly changes it. The shopping list and your selling rules keep their own prices.",
              values = { newest = "Newest prices", usual = "Usual prices" }, order = { "newest", "usual" } },
        } },
        { label = "Shopping panel", items = {
            { type = "toggle", key = "pane.on", label = "Shopping panel",
              desc = "A panel on the profession window's right edge: materials, prices and your shopping list. A button on the panel folds it to a thin strip." },
        } },
    },
}

local window = {
    id = "window", label = "Window and buttons", desc = "The Coffers window and the ways to open it.",
    groups = {
        { label = "Buttons that open Coffers", items = {
            { type = "toggle", key = "open.minimap", label = "Minimap button",
              desc = "Drag it to move it around the minimap. When DaylightUI collects the minimap buttons, it sits with the others." },
            { type = "toggle", key = "open.auction", label = "Coffers button in the auction window",
              desc = "At the top of DaylightUI's auction window, beside its icons." },
            { type = "toggle", key = "open.bags", label = "Coin icon in the bag window",
              desc = "A coin beside the search box of DaylightUI's bags." },
        } },
        { label = "More ways", items = {
            { type = "text", label = "Data text: today's gold can show in the strip under DaylightUI's minimap. In DaylightUI's options, go to Minimap and info, then Data texts, and pick \"Coffers: gold today\" for a slot." },
            { type = "text", label = "Key: set \"Open or close Coffers\" in the game's key bindings." },
            { type = "text", label = "Chat: type /coffers." },
        } },
    },
}

local data = {
    id = "data", label = "Data", desc = "What Coffers remembers. It's shared by all your characters and DaylightUI profiles.",
    groups = {
        { label = "Gold tracking", items = {
            { type = "toggle", key = "ledger.on", label = "Track gold",
              desc = "Records every gold change and where it came from. While it's off, changes aren't recorded." },
            { type = "toggle", key = "ledger.group", label = "Group similar entries",
              desc = "In the Ledger's List, loot from the same hour and zone is one line, and so are vendor sales, or expenses of the same kind, made close together. Auction expenses also have to be for the same item. Click a line to see each entry." },
        } },
        -- Both of these are saved with the ledger they apply to, like the days of prices below.
        { label = "Ledger entries", items = {
            { type = "slider", label = "Ledger entries kept", min = Data.KEEP_MIN, max = Data.KEEP_MAX, step = 1000, onRelease = true,
              get = Data.LedgerKeep, set = Data.SetLedgerKeep, default = function() return 10000 end,
              desc = "For each character. Older entries aren't lost: they are archived, and Load older entries in the List opens them again. All your characters together keep up to 60,000: past that, the oldest ones of characters you aren't playing are archived first. More entries need more memory and make your login slower. The graphs and totals by day always count everything." },
            { type = "dropdown", label = "Keep archived entries for", values = ARCHIVE_WORDS, order = ARCHIVE_ORDER,
              get = Data.ArchiveDays, set = Data.SetArchiveDays, default = function() return 365 end,
              desc = "Entries older than this are deleted from the archive. Totals by day stay for good. A shorter time takes effect at your next login and can't be undone." },
            infoRow("Kept on this auction house", keptText),
            infoRow("Archived", archivedText),
        } },
        { label = "Price history", items = {
            -- Saved with the prices it applies to, not in the profile. UNVERIFIED: get
            -- and set on a page's row work in DaylightUI's options but aren't in its API.md.
            { type = "slider", label = "Days of daily prices", min = 30, max = 180, step = 10,
              get = Data.HistoryDays, set = Data.SetHistoryDays, default = function() return 90 end,
              desc = "The same for every character and profile. The half year before those is kept as weekly prices. A lower number takes effect at your next login and can't be undone." },
            infoRow("Items with prices", function() return tostring(Data.CountItems()) end),
            infoRow("Memory used", sizeText),
        } },
        { label = "Market", items = { marketRow } },
        { label = "Delete data", items = {
            deleteButton("prices", "Price history", "Deletes every price seen so far, on every market.",
                "Delete all price history? This can't be undone.",
                "price history deleted.", Data.ResetPrices),
            deleteButton("gold", "Gold history", "Deletes the gold history of all your characters, the archive too. Your savings goal and the items you added to the Ledger's Items stay.",
                "Delete the gold history of all your characters, the archive too? This can't be undone.",
                "gold history deleted.", Data.ResetGold),
            deleteButton("shopping", "Shopping list", "Empties your shopping list.",
                "Empty your shopping list? This can't be undone.",
                "shopping list emptied.", Data.ResetShopping),
        } },
    },
}

ns.DUI:RegisterModule(ns.MODULE, {
    plugin = ADDON,
    label = ns.TITLE,
    defaults = Data.CopyTable(ns.DEFAULTS),
    options = { pages = { tooltips, auctions, todo, professions, window, data } },
})

ns.me.On("SettingChanged", function(scope, path, value)
    if scope == ns.MODULE then ns.Fire("SettingsChanged", path, value) end
end)
