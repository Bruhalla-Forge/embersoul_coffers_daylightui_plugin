-- EmberSoul Coffers: settings (GPL-3.0, see Core.lua).
--
-- Registers our module with DaylightUI, so the settings (ns.DEFAULTS) live in the
-- player's DaylightUI profile, and draws the pages of our section in its options:
-- Tooltips, Auction house, Professions, Window and buttons, and Data. The rows and pages follow
-- DaylightUI's API.md. Fires SettingsChanged(path, value) when one changes.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger

-- disabled = off("tooltip.on"): the row is dimmed while that switch is off.
local function off(key)
    return function(get) return not get(key) end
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

local function pickMarket(key)
    if key == "auto" then
        if not Data.UseGameMarket() then
            ns.Print("the game doesn't say which auction house you're on, so nothing changed.")
        end
    else
        Data.SetMarket(Data.MakeMarketKey(Data.Region(), key), true)
    end
    API.RefreshOptions()
end

local function currentMarket()
    if not Data.MarketChosen() then return "auto" end
    return (tostring(Data.MarketKey()):match("%-(.+)$"))
end

local marketRow = {
    type = "custom", label = "This character's auction house", fits = true,
    build = function(row)
        row.coffersName = API.Text(row, "body", "LEFT")
        row.coffersName:SetPoint("LEFT", row, "LEFT", ROW_PAD, 0)
        local b = API.Button(row, "", 24)
        b:SetSize(170, 24)
        b:SetPoint("RIGHT", row, "RIGHT", -ROW_PAD, 0)
        b:SetScript("OnClick", ns.Guard(function()
            API.Menu(b, MARKET_KEYS, MARKET_WORDS, currentMarket(), ns.Guard(pickMarket, "market menu"), 170)
        end, "market button"))
        row.coffersButton = b
    end,
    update = function(row)
        ink(row.coffersName, "TEXT")
        row.coffersName:SetText("This character's auction house")
        row.coffersButton.text:SetText(Data.MarketLabel(Data.MarketKey()))
    end,
    height = function() return 34 end,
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
-- Reset buttons. A press asks in DaylightUI's question box; without the box a
-- second press within a few seconds is the answer.
---------------------------------------------------------------------------

local armed = {}   -- reset name -> GetTime() of the first press

local function resetButton(name, label, desc, question, done, run)
    local function go()
        if run() then
            ns.Print(done)
        else
            ns.Print("nothing can be saved right now, so nothing was reset.")
        end
        API.RefreshOptions()
    end
    return {
        type = "button", label = label, text = "Reset", desc = desc,
        func = ns.Guard(function()
            local ask = ns.D.Ask
            if type(ask) == "function" and ask({ text = question, yes = "Reset", no = "Keep it",
                    onYes = ns.Guard(go, "reset " .. name) }) ~= false then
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
        end, "reset button " .. name),
    }
end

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
              desc = "Sell, vendor, disenchant, keep or hold, with a short reason." },
            { type = "toggle", key = "tooltip.perDay", label = "Sales per day", disabled = off("tooltip.on"),
              desc = "About how many sell each day, from the prices seen so far." },
            { type = "toggle", key = "tooltip.disenchant", label = "Disenchanting", disabled = off("tooltip.on"),
              desc = "What it disenchants into, with chances and values, and who can do it." },
            { type = "toggle", key = "tooltip.deposit", label = "Deposit", disabled = off("tooltip.on"),
              desc = "What listing it at the auction house costs up front." },
            { type = "toggle", key = "tooltip.usedIn", label = "Used in your recipes", disabled = off("tooltip.on"),
              desc = "How many of your characters' recipes need it." },
            { type = "toggle", key = "tooltip.usual", label = "Usual price", disabled = off("tooltip.on"),
              desc = "Only shows while DaylightUI's own usual price line is off." },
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
            { type = "toggle", key = "alerts.undercut", label = "Undercut alerts",
              desc = "A chat line when someone undercuts one of your auctions, while the auction window is open." },
        } },
        { label = "Buying", items = {
            { type = "toggle", key = "ah.shopping", label = "Shopping tab", reload = true,
              desc = "Your shopping list at the auction house, with Search all and Buy next. The tab comes or goes after a /reload." },
            { type = "toggle", key = "ah.buyInfo", label = "Extra facts on the Buy tab",
              desc = "For the open item: sales per day, how many you own, what yours cost, and what each costs on average for the amount you're buying." },
            { type = "toggle", key = "ah.chart", label = "Price chart on the Buy tab",
              desc = "The open item's price history beside the window." },
            { type = "slider", key = "ah.deals", label = "Deals: percent of the usual price", min = 30, max = 95, step = 5,
              desc = "Deals only shows items at or under this share of their usual price." },
        } },
    },
}

local professions = {
    id = "professions", label = "Professions", desc = "What Coffers adds to DaylightUI's profession window.",
    groups = {
        { label = "Shopping panel", items = {
            { type = "toggle", key = "pane.on", label = "Shopping panel",
              desc = "A panel on the profession window's right edge: materials, prices and your shopping list." },
            { type = "toggle", key = "pane.folded", label = "Fold the panel", disabled = off("pane.on"),
              desc = "Shows the panel as a thin strip. The fold button on the panel changes this too." },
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
            { type = "toggle", key = "ledger.group", label = "Group small loot",
              desc = "In the Ledger's List, loot from the same hour and zone is one line that opens with a click." },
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
        { label = "Reset", items = {
            resetButton("prices", "Price history", "Deletes every price seen so far, on every market.",
                "Delete all price history? This can't be undone.",
                "price history deleted.", Data.ResetPrices),
            resetButton("gold", "Gold history", "Deletes the gold history of all your characters, the archive too. Your savings goal and the items you follow stay.",
                "Delete the gold history of all your characters, the archive too? This can't be undone.",
                "gold history deleted.", Data.ResetGold),
            resetButton("shopping", "Shopping list", "Empties your shopping list.",
                "Empty your shopping list? This can't be undone.",
                "shopping list emptied.", Data.ResetShopping),
        } },
    },
}

ns.DUI:RegisterModule(ns.MODULE, {
    plugin = ADDON,
    label = ns.TITLE,
    defaults = Data.CopyTable(ns.DEFAULTS),
    options = { pages = { tooltips, auctions, professions, window, data } },
})

ns.me.On("SettingChanged", function(scope, path, value)
    if scope == ns.MODULE then ns.Fire("SettingsChanged", path, value) end
end)
