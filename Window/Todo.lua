-- EmberSoul Coffers: what needs you now (GPL-3.0, see Core.lua).
--
-- "What to do now" in words, for the Overview, the side window's Today and the tooltips of
-- the minimap button and the info bar. No frames in here, and no work of its own: the
-- numbers come from Auctions, Mail, Maths and DaylightUI's last Full scan. Words like "4 auctions
-- end soon" are made here only, so every place says the same.
--
--   Todo.KINDS = { "undercut", "expired", "ending", "ended", "mail", "scan", "craft", "deal" }
--       in the order they are shown.
--   Todo.On(key) -> bool     a kind that is off is nowhere. The switches: Options.lua
--   Todo.Hours() -> 1-24     "ending soon": within so many hours
--   Todo.Age() -> 1-99, "hours" | "days"     prices are old after so long
--   Todo.Scan() -> { at, ago, old } | nil    DaylightUI's last Full scan here: when (nil: never), that in
--       words, and whether prices from then count as old. nil when DaylightUI can't tell.
--   Todo.ScanColor(scan) -> { r, g, b }    the color for that time: from the player's first color
--       right after a scan to the second one once prices count as old, and for never.
--   Todo.List(only | nil) -> { row, ... }     the kinds that are on, in order. only = { [key] = true }:
--       just these. A row:
--       { key, state, title, line, short, brief, right, tip, icon, quality, itemID, recipeID, charKey,
--         count, copper, mine }
--       state    "ok": something to do. Then there are title and line, the two lines of a full
--                row; brief and right, the same on one line, right nil when it has nothing
--                to add; and tip, lines for a tooltip: texts, or { left, right }.
--                "none": nothing to do. "wait": not known yet, or not ready. "unknown": undercut, before
--                your auctions were read this session, or while some of them weren't compared
--                yet. These have short, the small grey line, and may have a tip. A tick stands
--                before "none", a dash before the others.
--       mine     how many of them are of the character you are on
--       itemID   only for craft and deal. icon and quality are of one item it is about.
--       charKey  who makes the craft; for ended and mail the character, when it is only one
--       copper   mail: the gold; craft: the profit for one; deal: the lowest price
--       There is no scan row when DaylightUI can't tell, nor while Todo.Steps has "prices".
--   Todo.Steps() -> { { key = "prices" | "recipes", title, line, tip }, ... }
--       The first things to do for a new player. "prices": no Full scan and no price at all;
--       it follows the switch for old prices. "recipes": this character has a crafting
--       profession that was never read; it follows the one for the best craft.
--   Todo.Watch(on, who)   while anyone watches, crafts and deals are worked out, and TodoChanged
--       also comes once a minute, as auctions end without the game telling. who: a word for you.
-- Signal: TodoChanged(), a moment after anything here may have changed.

local ADDON, ns = ...
if ns.idle then return end

local Todo, Data, D, Kit = ns.Todo, ns.Data, ns.D, ns.Kit
local Auctions, Mail, Maths, Recipes = ns.Auctions, ns.Mail, ns.Maths, ns.Recipes

local floor, min = math.floor, math.min

local SEP = "  \194\183  "
local HOURS_MAX, AGE_MAX = 24, 99
local MAIL_LIFE = 30 * 86400   -- a letter is gone after that
local NAMES = 3                -- characters named in a line, when there are more than four
local TIP_ROWS = 6             -- lines of a list in a tooltip
local MINUTE = 60

Todo.KINDS = { "undercut", "expired", "ending", "ended", "mail", "scan", "craft", "deal" }

local isKind = {}
for _, key in ipairs(Todo.KINDS) do isKind[key] = true end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

-- A whole number from 1 to most, or nil.
local function whole(v, most)
    if ns.IsSecret(v) then return nil end
    v = tonumber(v)
    if not v or v ~= v or v < 1 then return nil end
    return floor(min(v, most))
end

function Todo.On(key)
    return isKind[key] == true and ns.Opt("todo." .. key) ~= false
end

function Todo.Hours()
    return whole(ns.Opt("todo.hours"), HOURS_MAX) or ns.DEFAULTS.todo.hours
end

function Todo.Age()
    return whole(ns.Opt("todo.age"), AGE_MAX) or ns.DEFAULTS.todo.age, ns.Opt("todo.unit") == "hours" and "hours" or "days"
end

---------------------------------------------------------------------------
-- Words
---------------------------------------------------------------------------

local function plural(n, one, many) return n == 1 and ("1 " .. one) or (n .. " " .. many) end

local function capital(text) return (text:gsub("^%l", string.upper)) end

-- "you, Bankof and Malefis" from entries with name and isMe; the first ones and how many more.
local function namesOf(list)
    local out = {}
    local shown = #list > NAMES + 1 and NAMES or #list
    for i = 1, shown do out[i] = list[i].isMe and "you" or list[i].name end
    if shown < #list then out[shown + 1] = (#list - shown) .. " more" end
    return Kit.Names(out)
end

local function tipName(e) return e.isMe and "You" or e.name end

-- Whether there is anyone else whose auctions could be meant.
local function alone() return #Data.CharsOnMarket() < 2 end

local function lookOf(itemID)
    if not itemID then return nil end
    local _, icon, quality = ns.Shopping.ItemInfo(itemID)
    return icon, quality
end

-- Cuts a list of tooltip lines and says how many there were more.
local function cutTip(tip, all)
    if all > TIP_ROWS then tip[#tip + 1] = "and " .. (all - TIP_ROWS) .. " more" end
    return tip
end

---------------------------------------------------------------------------
-- The kinds. Each gives its row, or nil when there is nothing to say at all.
---------------------------------------------------------------------------

local BUILD = {}

-- What the tooltip says while some of your auctions weren't compared.
local function restTip(n)
    return { n.compared .. " of your " .. n.priced .. " auctions were compared with the others.",
             "The rest are checked at the auction house, also when you open My auctions." }
end

function BUILD.undercut()
    local n = Auctions.GetCounts()
    if n.undercut <= 0 then
        if not n.checked or n.priced > 0 and n.compared <= 0 then
            return { state = "unknown", short = "Undercut: checked at the auction house",
                     tip = { "Your auctions are compared with the others while you are at the auction house." } }
        end
        if n.compared < n.priced then
            return { state = "unknown", short = "Undercut: none in " .. n.compared .. " of " .. n.priced .. " checked", tip = restTip(n) }
        end
        return { state = "none", short = "No undercut auctions",
                 tip = n.checkedAt and { "Checked " .. Maths.Ago(n.checkedAt) .. "." } or nil }
    end
    local names = {}
    for i, name in ipairs(n.undercutNames) do names[i] = name end
    if n.undercutItems > #names then names[#names + 1] = (n.undercutItems - #names) .. " more" end
    local tip, all, first = {}, 0, nil
    for _, r in ipairs(Auctions.Active()) do
        if r.undercut then
            all, first = all + 1, first or r.itemID
            if all <= TIP_ROWS then
                tip[all] = { (ns.Shopping.ItemInfo(r.itemID)), D.Money(r.undercut) .. ", you ask " .. D.Money(r.each) }
            end
        end
    end
    cutTip(tip, all)
    if n.compared < n.priced then
        for _, line in ipairs(restTip(n)) do tip[#tip + 1] = line end
    end
    if n.checkedAt then tip[#tip + 1] = "Checked " .. Maths.Ago(n.checkedAt) .. "." end
    local title = plural(n.undercut, "auction undercut", "auctions undercut")
    local icon, quality = lookOf(first)
    return { state = "ok", title = title, line = Kit.Names(names), brief = title, tip = tip, icon = icon, quality = quality,
             count = n.undercut, mine = n.undercut }
end

function BUILD.expired()
    local ready, held, mailed, cancelled, tip, first = 0, 0, 0, 0, {}, nil
    for _, row in ipairs(Auctions.Expired()) do
        if row.inBags and not row.held then
            ready, first = ready + 1, first or row
            if row.cancelled then cancelled = cancelled + 1 end
            if ready <= TIP_ROWS then tip[ready] = { row.name, "x" .. row.qty } end
        elseif row.inBags then
            held = held + 1
        elseif row.away and not row.guess then
            mailed = mailed + 1
        end
    end
    if ready == 0 then
        if held > 0 then return { state = "wait", short = held .. " expired, held by a rule" } end
        if mailed > 0 then return { state = "wait", short = mailed .. " expired, still in your mail" } end
        return { state = "none", short = "No expired auctions" }
    end
    cutTip(tip, ready)
    if cancelled > 0 then
        tip[#tip + 1] = (cancelled == ready and "You cancelled " .. (ready == 1 and "it" or "them")
            or "You cancelled " .. cancelled .. " of them") .. " after being undercut."
    end
    if held > 0 then tip[#tip + 1] = held .. " more " .. (held == 1 and "is" or "are") .. " held by a rule." end
    return { state = "ok", title = "Repost " .. plural(ready, "expired auction", "expired auctions"),
             line = ready == 1 and "It is back in your bags" or "They are back in your bags",
             brief = ready .. " expired, back in your bags", tip = tip, icon = first.icon, quality = first.quality,
             count = ready, mine = ready }
end

function BUILD.ending()
    local e = Auctions.Ending(Todo.Hours())
    if e.count <= 0 then return { state = "none", short = "Nothing ending soon" } end
    local first = (e.count > 1 and "first in " or "in ") .. Kit.Until(e.first)
    local tip, soonest = {}, e.by[1]
    for _, one in ipairs(e.by) do
        if one.first < soonest.first then soonest = one end
        tip[#tip + 1] = { tipName(one), one.count .. (one.count > 1 and ", first in " or ", in ") .. Kit.Until(one.first) }
    end
    -- The oldest list says how far to trust it.
    local at
    for _, one in ipairs(e.by) do at = one.at and min(at or one.at, one.at) or at end
    tip[#tip + 1] = "As of " .. (e.mine == e.count and "your" or #e.by == 1 and "that character's" or "each character's")
        .. " last visit to the auction house" .. (at and ", " .. Maths.Ago(at) or "") .. ". Some may have sold already."
    local title = plural(e.count, "auction ends soon", "auctions end soon")
    local icon, quality = lookOf(soonest.itemID)
    return { state = "ok", title = title, line = alone() and capital(first) or capital(namesOf(e.by)) .. SEP .. first,
             brief = title, right = first, tip = tip, icon = icon, quality = quality, count = e.count, mine = e.mine }
end

function BUILD.ended()
    local e = Auctions.Ended()
    if e.count <= 0 then return { state = "none", short = "No auctions to collect" } end
    local row = { state = "ok", title = plural(e.count, "auction ended", "auctions ended"), count = e.count, mine = 0, tip = {} }
    for i, one in ipairs(e.by) do
        row.tip[i] = { tipName(one), tostring(one.count) }
        if one.isMe then row.mine = one.count end
    end
    local one = e.by[1]
    if #e.by > 1 then
        row.line, row.brief, row.right = capital(namesOf(e.by)), row.title, "on " .. #e.by .. " characters"
        row.tip[#row.tip + 1] = "Sold or expired. The gold and the items are in each character's mailbox."
    elseif one.isMe then
        row.line, row.brief, row.right = "Sold or expired, look in your mailbox", row.title, "look in your mailbox"
        row.tip = { "The gold and the items are in your mailbox." }
    else
        row.title = row.title .. " on " .. one.name
        row.line, row.brief, row.right = "Sold or expired, log on to collect", row.title, "log on to collect"
        row.tip = { "The gold and the items are in " .. one.name .. "'s mailbox." }
    end
    row.charKey = #e.by == 1 and one.charKey or nil
    row.icon, row.quality = lookOf(one.itemID)
    return row
end

function BUILD.mail()
    local copper, letters, by, now = 0, 0, {}, time()
    for _, e in ipairs(Data.CharsOnMarket()) do
        local gold, n, at = Mail.Waiting(e.charKey)
        gold, n = gold or 0, n or 0
        if (gold > 0 or n > 0) and not (at and now - at > MAIL_LIFE) then
            copper, letters = copper + gold, letters + n
            by[#by + 1] = { charKey = e.charKey, name = e.name, isMe = e.isMe, copper = gold, letters = n, at = at }
        end
    end
    if #by == 0 then return { state = "none", short = "No mail waiting" } end
    local row = { state = "ok", copper = copper, count = letters, mine = 0, tip = {}, charKey = #by == 1 and by[1].charKey or nil }
    for i, one in ipairs(by) do
        if one.isMe then row.mine = one.letters end
        local words = one.letters > 0 and plural(one.letters, "letter", "letters") or nil
        if one.copper > 0 then words = D.Money(one.copper) .. (words and ", " .. words or "") end
        row.tip[i] = { tipName(one), words .. (one.at and ", seen " .. Maths.Ago(one.at) or "") }
    end
    local many = plural(letters, "letter", "letters")
    row.title = (copper > 0 and Kit.Short(copper) or many) .. " waiting in the mail"
    row.right = copper > 0 and Kit.Short(copper) or many
    row.line = capital(namesOf(by)) .. (#by == 1 and by[1].at and ", seen " .. Maths.Ago(by[1].at) or "")
    if #by > 1 then
        row.brief = "Mail waiting on " .. #by .. " characters"
    else
        row.brief = "Mail waiting" .. (by[1].isMe and "" or " on " .. by[1].name)
        if by[1].isMe and alone() then row.line = capital(row.line:gsub("^You, ", "")) end
    end
    return row
end

-- When DaylightUI's Full scan last ran here -> time | nil: never, whether that is known.
local function lastScan()
    if not D.FullScanAt then return nil, false end
    local at, known = D.FullScanAt()
    return at, at ~= nil or known == true
end

local function noPrices()
    if lastScan() then return false end
    local m = Data.Market(false)
    return not (m and type(m.items) == "table" and next(m.items) ~= nil)
end

local function oldAfter()   -- in seconds
    local n, unit = Todo.Age()
    return n * (unit == "hours" and 3600 or 86400)
end

function Todo.Scan()
    local at, known = lastScan()
    if not known then return nil end
    if not at then return { ago = "none yet", old = true } end
    return { at = at, ago = Maths.Ago(at), old = time() - at >= oldAfter() }
end

local function rgb(path, default)
    local c = ns.Opt(path)
    if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then return c end
    return default
end

function Todo.ScanColor(scan)
    local usual = ns.DEFAULTS.scanColor
    local a, b = rgb("scanColor.new", usual.new), rgb("scanColor.old", usual.old)
    local part = scan.at and math.max(0, math.min(1, (time() - scan.at) / oldAfter())) or 1
    return { a[1] + (b[1] - a[1]) * part, a[2] + (b[2] - a[2]) * part, a[3] + (b[3] - a[3]) * part }
end

local PRESS = "Press Full scan at the auction house"
local SCAN_TIP = "It reads the price of everything at once. A search for one item doesn't count."

function BUILD.scan()
    local scan = Todo.Scan()
    if not scan or noPrices() then return nil end
    if not scan.at then
        return { state = "ok", title = "Get prices", line = PRESS, brief = "No full scan yet", right = "press Full scan",
                 tip = { SCAN_TIP } }
    end
    if not scan.old then
        return { state = "none", short = "Prices are recent", tip = { "Last full scan: " .. Maths.When(scan.at) } }
    end
    local ago = scan.ago
    return { state = "ok", title = "Last full scan was " .. ago, line = PRESS, brief = "Last full scan " .. ago,
             right = "press Full scan", tip = { SCAN_TIP } }
end

-- The names of this character's crafting professions that were never read.
local function unread()
    local out, me = {}, Data.CharKey()
    if not me or not Recipes.NeedsRead then return out end
    for _, p in ipairs(Recipes.Professions(me)) do
        if p.craftUI == true and Recipes.NeedsRead(p.skillLineID) == "new" then out[#out + 1] = p.name or "Profession" end
    end
    return out
end

local NEEDS = { prices = "Best craft: needs prices", days = "Best craft: needs a few days of prices" }

function BUILD.craft()
    local rows, state, why = Maths.Crafts(1)
    local c = rows[1]
    if state == "wait" then return { state = "wait", short = "Best craft: working it out" } end
    if not c then
        -- Without a profession to read there is nothing a player could do about it.
        local needs = NEEDS[why] or why == "recipes" and #unread() > 0 and "Best craft: needs your recipes"
        if needs then return { state = "wait", short = needs } end
        return { state = "none", short = "Nothing worth crafting" }
    end
    local me, maker = c.charKey == Data.CharKey(), nil
    for _, w in ipairs(c.who) do
        if w.charKey == c.charKey then maker = w.name end
    end
    local tip = { { "Profit each", D.Money(c.profit) }, { "Sold a day", "~" .. c.perDay } }
    if maker and not me then tip[#tip + 1] = { "Made by", maker } end
    if c.have > 0 then tip[#tip + 1] = { "You have", tostring(c.have) } end
    if c.listed > 0 then tip[#tip + 1] = { "You have listed", tostring(c.listed) } end
    return { state = "ok", title = "Craft " .. c.name, line = Kit.Short(c.profit) .. " profit each" .. SEP .. "~" .. c.perDay
                 .. " a day" .. (maker and not me and SEP .. "on " .. maker or ""),
             brief = "Craft " .. c.name, right = Kit.Short(c.profit) .. " profit each", tip = tip, icon = c.icon,
             quality = c.quality, itemID = c.itemID, recipeID = c.recipeID, charKey = c.charKey, copper = c.profit,
             mine = me and 1 or 0 }
end

function BUILD.deal()
    local rows, state = Maths.Deals(1)
    local d = rows[1]
    if state == "wait" then return { state = "wait", short = "Best deal: checking prices" } end
    if state == "early" then return { state = "wait", short = "Best deal: needs a few days of prices" } end
    if not d then return { state = "none", short = "No deals" } end
    local tip = { { "Lowest now", D.Money(d.low) }, { "Usual price", D.Money(d.usual) }, { "Sold a day", "~" .. d.perDay } }
    if d.listed then tip[#tip + 1] = { "Listed", tostring(d.listed) } end
    tip[#tip + 1] = { "Seen", Maths.Ago(d.seenAt) }
    return { state = "ok", title = "Buy " .. d.name, line = Kit.Short(d.low) .. ", " .. d.pct .. "% of usual" .. SEP .. "~"
                 .. d.perDay .. " a day" .. (d.listed and SEP .. d.listed .. " listed" or ""),
             brief = "Buy " .. d.name, right = d.pct .. "% of usual", tip = tip, icon = d.icon, quality = d.quality,
             itemID = d.itemID, copper = d.low, count = d.listed }
end

function Todo.List(only)
    local out = {}
    for _, key in ipairs(Todo.KINDS) do
        -- each guarded by itself: an error in one leaves the others
        local row = Todo.On(key) and (not only or only[key]) and ns.Call(BUILD[key], "what to do now, " .. key) or nil
        if row then
            row.key = key
            out[#out + 1] = row
        end
    end
    return out
end

function Todo.Steps()
    local out = {}
    if Todo.On("scan") and noPrices() then
        out[1] = { key = "prices", title = "Get prices", tip = { "Most of what Coffers shows is worked out from auction prices." },
                   line = D.Has("auction") and PRESS or "Search for items at the auction house" }
    end
    local names = Todo.On("craft") and unread() or {}
    if #names > 0 then
        out[#out + 1] = { key = "recipes", title = "Learn your recipes", line = "Open each of your professions once",
                          tip = { "Not read yet: " .. Kit.Names(names) .. "." } }
    end
    return out
end

---------------------------------------------------------------------------
-- Watching
---------------------------------------------------------------------------

local viewers, ticker = {}, nil

local function tell() ns.Fire("TodoChanged") end
local function soon() ns.Debounce("coffers to do", 0.3, tell, "what to do now") end

function Todo.Watch(on, who)
    who = who or "to do"
    viewers[who] = on and true or nil
    Maths.WatchMoves(on, "to do, " .. who)
    if next(viewers) and not ticker then
        ticker = ns.NewTicker(MINUTE, tell, nil, "what to do now")
    elseif not next(viewers) and ticker then
        ticker:Cancel()
        ticker = nil
    end
end

for _, signal in ipairs({ "AuctionsChanged", "MailChanged", "MovesChanged", "PricesUpdated", "RecipesUpdated", "MarketChanged",
                          "RulesChanged", "DataReset", "PlayerReady", "CharForgotten" }) do
    ns.Listen(signal, soon, "what to do now")
end
ns.Listen("SettingsChanged", function(path)
    -- With the selling rules off, none holds an expired auction.
    if type(path) == "string" and (path == "todo" or path:find("^todo%.") or path == "ah" or path == "ah.rules") then soon() end
end, "what to do now")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("todo", function(add)
    local at, known = lastScan()
    local age, unit = Todo.Age()
    add("last full scan %s (known: %s); ending within %d h, prices old after %d %s", at and date("%Y-%m-%d %H:%M", at) or "never",
        tostring(known), Todo.Hours(), age, unit)
    for _, s in ipairs(Todo.Steps()) do add("  step %s: %s", s.key, s.line) end
    for _, r in ipairs(Todo.List()) do
        add("  %s (%s): %s", r.key, r.state, r.state == "ok" and r.title .. " / " .. r.line or r.short)
    end
end)
