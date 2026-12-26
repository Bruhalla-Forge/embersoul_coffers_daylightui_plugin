-- EmberSoul Coffers: the numbers behind the window's pages (GPL-3.0, see Core.lua).
--
-- No frames in here. Everything is read from the engines (Ledger, Prices, Recipes,
-- Cost) and nothing is saved. Gold is in copper, whole numbers. Days
-- are the player's own calendar days (Data.Day). days nil: all time. charKey nil:
-- every character on this market.
--
-- WORDS
--   Maths.Ago(t) -> "just now", "5 min ago", "3 h ago", "2 days ago"; "" without a time
--   Maths.When(t) -> "Today 14:05", "Yesterday 09:12", "Tue 18:30", "3 Dec", "3 Dec 2025"
-- GOLD
--   Maths.Sources(charKey, days, "in" | "out", { limit, all }) -> { { key, label, value, share,
--       text }, ... }, total       biggest first; share is 0-1 of the total, which counts
--       every source, also those past the limit. all: Travel and Training are there without
--       spending too (value 0, text "none yet"). Fits Charts.HBars as it is.
--   Maths.Days(charKey, days) -> n   the days of a range the ledger really covers, 1 or more
--   Maths.Average(charKey, days) -> copper a day, n   net gold over those n days,
--       without what changed while Coffers was off and what went between your own characters
--   Maths.Sales(days, limit) -> { { itemID, name, qty, copper }, ... }   best first
--   Maths.SalesOf(itemID, days) -> qty, copper
--       What auction sales paid: the gold in the letters, so after the cut, with the
--       deposit back, on the day it was collected. Counted from
--       the entries that are kept (Data.LedgerKeep), not from the archive.
-- ONE ITEM
--   Maths.Glance(itemID) -> { usual, lowest, seenAt, listed, perDay, trend, lo, hi, daysSeen,
--       swing, swingPct }    trend: percent the usual price moved in a week. lo, hi:
--       of the daily lowest prices of 30 days. daysSeen: how many of those days are known,
--       never more than the times it was seen. swing: "Steady" and so on, from 5 of them on.
--   Maths.PriceLines(itemID, days) -> low, usual, bars   { { day, value }, ... } each, for
--       Charts.Line (low, usual) and Charts.Bars (bars: how many were listed)
--   Maths.Weekdays(itemID) -> { { name, short, pct | nil } x7 }, text | nil, why
--       Monday first. pct: dearer (+) or cheaper (-) than that week's average, from
--       the days the price was seen on. Without
--       enough prices every pct and text are nil, and why says what is missing. With a clear
--       pattern the numbers (1-7) of the cheapest and the dearest day come 4th and 5th.
--   Maths.You(itemID) -> { own, bags, bank, alts, soldQty, soldCopper, paid }   sold: 30 days
--   Maths.Looked(itemID)             remembers an item for Recent, this session only
--   Maths.Recent(limit) -> { itemID, ... }   looked at, then from the ledger, newest first
--   Maths.Find(text, limit, onDone)  onDone({ { itemID, name, icon, quality }, ... }) once,
--       some frames later: names that start with the text first. An item number or link
--       finds that item. Only names the game already has are found. A new call cancels the
--       one before. Without a text onDone(nil, "short") runs at once.
-- WORTH BUYING, WORTH MAKING
--   Maths.Deals(n | nil) -> { { itemID, name, icon, quality, low, usual, pct, perDay, listed | nil,
--       seenAt, score }, ... }, state      best first. Under your Deal price, seen in the last
--       day and selling every day; weapons and armor are left out, as their versions share one
--       price. score: what one saves times how many sell. state: "wait" (still looking), "ok",
--       "none", "early" (no item has enough days of prices yet)
--   Maths.Crafts(n | nil) -> rows as MakeRows has them, state, why    best first: a profit, sales
--       and no running cooldown. state: "wait", "ok", "none", "early" with why = "recipes" (none
--       saved), "prices" (no recipe has all its prices) or "days" (too few days of prices)
--   Maths.WatchMoves(on, who)        deals and crafts are worked out only while someone looks.
--       who: a word for the one who does
--   Signal MovesChanged()
-- WHAT TO MAKE
--   Maths.MakeRows(opts, sortID, desc) -> rows, state, done, total, hidden
--       opts = { char, line, losses, now, busy, fresh }. losses: recipes that would lose
--       money are left out, and hidden is how many. fresh: a recipeID whose figures are
--       worked out again right now, the others keep those of the last round. state: "wait" (first time, rows has what is
--       worked out so far), "ready", "none" (no saved recipes for this character and
--       profession). done of total: recipes worked out.
--       row = { recipeID, charKey, who, name, icon, line, prof, itemID, quality, yield, cost,
--               sell, cut, profit, margin, perDay, score, canMake, estimated, cdLeft, note,
--               noteRole, noteShort, why, enchant, have, listed }
--       One row a recipe. cost, sell, cut and profit are for ONE item: sell - cut - cost =
--       profit. score = profit * perDay. who = { { charKey, name, isMe, canMake, cdLeft }, ... },
--       you first. charKey, canMake, cdLeft and note are of the first one who can make it now,
--       else the first without a cooldown, else the first. why: text for a row without a profit.
--       noteShort: the note for the list ("Skill-up" for "Skill-up chance").
--       have: how many of the product you own, listed: how many you have up, both on every
--       character here. why and have are worked out when they are read.
--       sortID: name, cost, sell, profit, margin, perDay; nil: best first. Rows without a
--       profit come last either way, before them those without the value.
--   Maths.MakeChars() -> { { charKey, name, isMe }, ... }   those with saved recipes
--   Maths.MakeLines(charKey) -> { { line, name, icon }, ... }
--   Signal MakeChanged(): call MakeRows again. It also starts the work, so nothing runs
--       before a page asks. Later changes are worked out while the old rows stay.

local ADDON, ns = ...
if ns.idle then return end

ns.Maths = ns.Maths or {}
local Maths, Data, D = ns.Maths, ns.Data, ns.D
local Ledger, Prices, Recipes, Cost = ns.Ledger, ns.Prices, ns.Recipes, ns.Cost
local Inv, Shopping, Rules = ns.Inv, ns.Shopping, ns.Rules

local floor, max, min = math.floor, math.max, math.min

local DAY = 86400
local SALE_DAYS = 30            -- behind the You line
local RANGE_DAYS = 30           -- behind lo, hi and the swings
local SWING_MIN_DAYS = 5
local PATTERN_DAYS = 84         -- twelve weeks
local PATTERN_MIN_DAYS = 14
local LOOKED_MAX = 40
local RECENT_ENTRIES = 1000     -- newest ledger entries looked through for items
local FIND_PER_FRAME = 400
local DEAL_PER_FRAME = 200
local DEAL_FRESH = DAY          -- a deal's price is at most this old
local DEAL_MIN_PER_DAY = 1
local DEAL_MAX_PER_DAY = 20     -- more sales a day than this don't make a deal better
local DEAL_GAP = 10             -- seconds between two walks over the prices
local DEAL_KEEP = 40            -- the best ones kept, as some are gone by the time they are asked for
local NO_DEAL = { [Enum.ItemClass.Weapon] = true, [Enum.ItemClass.Armor] = true }   -- Rules.CategoryOf
local MAKE_PER_FRAME = 15
local MAKE_GAP = 5              -- seconds between two rounds over the recipes
local MAKE_TELL = 0.5           -- seconds between two signals during the first round
local BUSY_PER_DAY = 10         -- "Sells at least 10 a day"

local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

local function round(v) return floor(v + 0.5) end

local function plural(n, one, many) return n == 1 and ("1 " .. one) or (n .. " " .. many) end

-- What the game knows of an item already. Asks for nothing.
local function known(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if ns.IsSecret(name) or type(name) ~= "string" or name == "" then name = nil end
    return name, num(C_Item.GetItemIconByID(itemID)), num(C_Item.GetItemQualityByID(itemID))
end

---------------------------------------------------------------------------
-- Words for a time
---------------------------------------------------------------------------

function Maths.Ago(t)
    t = num(t)
    if not t then return "" end
    local gone = time() - t
    if gone < 60 then return "just now" end
    if gone < 3600 then return floor(gone / 60) .. " min ago" end
    if gone < DAY then return floor(gone / 3600) .. " h ago" end
    return plural(floor(gone / DAY), "day", "days") .. " ago"
end

function Maths.When(t)
    t = num(t)
    if not t then return "" end
    local back = Data.Day() - Data.Day(t)
    if back <= 0 then return "Today " .. date("%H:%M", t) end
    if back == 1 then return "Yesterday " .. date("%H:%M", t) end
    if back < 7 then return (date("%a %H:%M", t)) end
    local text = date("%b", t) .. " " .. tonumber(date("%d", t))
    if back > 330 then text = text .. ", " .. date("%Y", t) end
    return text
end

-- "2 days", "5 h", "12 min", for a cooldown.
local function leftText(seconds)
    if seconds >= DAY then return plural(floor(seconds / DAY), "day", "days") end
    if seconds >= 3600 then return floor(seconds / 3600) .. " h" end
    return max(1, floor(seconds / 60)) .. " min"
end

---------------------------------------------------------------------------
-- Gold
---------------------------------------------------------------------------

local ALWAYS = { travel = true, training = true }   -- shown under Spent also without any

function Maths.Sources(charKey, days, dir, opts)
    opts = opts or {}
    local by = Ledger.Totals(charKey, days).bySource
    local out, total = {}, 0
    local function add(key, always)
        local s = by[key]
        local value = s and num(dir == "in" and s.inn or s.out) or 0
        if value > 0 or always then
            total = total + value
            out[#out + 1] = { key = key, label = Ledger.SourceLabel(key), value = value,
                              text = value <= 0 and "none yet" or nil }
        end
    end
    for key in pairs(by) do add(key) end
    if opts.all and dir == "out" then
        for key in pairs(ALWAYS) do
            if not by[key] or (num(by[key].out) or 0) <= 0 then add(key, true) end
        end
    end
    table.sort(out, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        if a.label ~= b.label then return a.label < b.label end
        return tostring(a.key) < tostring(b.key)
    end)
    for _, s in ipairs(out) do s.share = total > 0 and s.value / total or 0 end
    if opts.limit then
        for i = #out, opts.limit + 1, -1 do out[i] = nil end
    end
    return out, total
end

function Maths.Days(charKey, days)
    local first = Ledger.FirstDay(charKey)
    local covered = first and Data.Day() - first + 1 or 1
    days = num(days)
    if days and days > 0 then covered = min(covered, floor(days)) end
    return max(1, covered)
end

local NOT_EARNED = { "notSeen", "mailOwn" }   -- says nothing about how gold comes in

function Maths.Average(charKey, days)
    local n = Maths.Days(charKey, days)
    local t = Ledger.Totals(charKey, days)
    local net = t.net
    for _, key in ipairs(NOT_EARNED) do
        local s = t.bySource[key]
        if s then net = net - ((num(s.inn) or 0) - (num(s.out) or 0)) end
    end
    return round(net / n), n
end

-- Sales by item, kept until the ledger changes: [days or 0] = { [itemID] = { qty, copper } }.
local sales, salesDay = {}, nil

local function forgetSales() sales = {} end
ns.Listen("LedgerChanged", forgetSales, "sales")
ns.Listen("DataReset", forgetSales, "sales")
ns.Listen("MarketChanged", forgetSales, "sales")
ns.Listen("PlayerReady", forgetSales, "sales")

local function salesIn(days)
    local today = Data.Day()
    if salesDay ~= today then sales, salesDay = {}, today end
    local key = num(days) or 0
    local set = sales[key]
    if set then return set end
    set = {}
    for _, e in ipairs(Ledger.Recent(nil, math.huge, "ahSale", days)) do
        local id = num(e.itemID)
        if id and e.copper > 0 then
            local s = set[id]
            if not s then
                s = { qty = 0, copper = 0 }
                set[id] = s
            end
            s.qty = s.qty + (num(e.qty) or 1)
            s.copper = s.copper + e.copper
        end
    end
    sales[key] = set
    return set
end

function Maths.Sales(days, limit)
    local out = {}
    for id, s in pairs(salesIn(days)) do out[#out + 1] = { itemID = id, qty = s.qty, copper = s.copper } end
    table.sort(out, function(a, b)
        if a.copper ~= b.copper then return a.copper > b.copper end
        return a.itemID < b.itemID
    end)
    if limit then
        for i = #out, limit + 1, -1 do out[i] = nil end
    end
    for _, s in ipairs(out) do s.name = Shopping.ItemInfo(s.itemID) end
    return out
end

function Maths.SalesOf(itemID, days)
    local s = salesIn(days)[tonumber(itemID) or 0]
    if not s then return 0, 0 end
    return s.qty, s.copper
end

---------------------------------------------------------------------------
-- One item's prices
---------------------------------------------------------------------------

-- { { day, low }, ... } over the last `days` days.
local function lows(itemID, days)
    local out = {}
    for _, p in ipairs(Prices.GetHistory(itemID, days)) do
        if num(p[2]) and p[2] > 0 then out[#out + 1] = { p[1], p[2] } end
    end
    return out
end

local function swingWord(share)
    if share < 0.05 then return "Steady" end
    if share < 0.15 then return "Small swings" end
    if share < 0.30 then return "Big swings" end
    return "Wild swings"
end

-- Percent between the usual price of the newest day and that of seven days before.
-- Both are the middle of our own 14 days up to that day: DaylightUI's usual price has no
-- past to compare with. nil when the newest price is old or a week ago isn't known.
local function weekTrend(itemID, list)
    local _, usual = Prices.PricePoints(itemID, 14)
    local newest = usual[#usual]
    if not newest or Data.Day() - newest[1] > 3 then return nil end
    local day, before, seen = newest[1] - 7, nil, 0
    for _, p in ipairs(usual) do
        if p[1] == day then before = p[2] end
    end
    for _, p in ipairs(list) do
        if p[1] <= day and p[1] > day - 14 then seen = seen + 1 end
    end
    -- The list also has the days between two sightings: three before and one now are needed.
    if not before or before <= 0 or seen < 3 or Prices.GetSeen(itemID) < 4 then return nil end
    return (newest[2] - before) * 100 / before
end

function Maths.Glance(itemID)
    local g = { usual = num(Prices.GetUsual(itemID)), perDay = num(Prices.GetPerDay(itemID)),
                listed = num((Prices.GetListed(itemID))) }
    g.lowest, g.seenAt = Prices.GetLowest(itemID)
    local list = lows(itemID, RANGE_DAYS)
    g.daysSeen = min(#list, max(1, Prices.GetSeen(itemID)))
    if #list == 0 then return g end
    g.trend = weekTrend(itemID, list)
    local sum = 0
    for _, p in ipairs(list) do
        g.lo, g.hi = min(g.lo or p[2], p[2]), max(g.hi or p[2], p[2])
        sum = sum + p[2]
    end
    if g.daysSeen >= SWING_MIN_DAYS then
        local mean, spread = sum / #list, 0
        for _, p in ipairs(list) do spread = spread + (p[2] - mean) ^ 2 end
        local share = math.sqrt(spread / #list) / mean
        g.swing, g.swingPct = swingWord(share), round(share * 100)
    end
    return g
end

function Maths.PriceLines(itemID, days)
    local points, usual = Prices.PricePoints(itemID, days)
    local low, bars = {}, {}
    for i, p in ipairs(points) do
        low[i] = { p[1], p[2] }
        bars[i] = { p[1], p[3] }
    end
    -- Today's is the one the page names, so the line ends on that number.
    local last, now = usual[#usual], num(Prices.GetUsual(itemID))
    if last and now and last[1] == Data.Day() then last[2] = now end
    return low, usual, bars
end

-- Monday first; day numbers count from a Thursday, so (day + 3) % 7 is 0 on a Monday.
local WEEK = { { "Monday", "Mon" }, { "Tuesday", "Tue" }, { "Wednesday", "Wed" }, { "Thursday", "Thu" },
               { "Friday", "Fri" }, { "Saturday", "Sat" }, { "Sunday", "Sun" } }

-- Each day against the average of its own week, so a price that slowly rises or
-- falls hardly tilts it. Only days the price was seen on count, as the days between
-- them would show a pattern of the player's visits. Weeks with fewer than three such days
-- say nothing and don't count.
function Maths.Weekdays(itemID)
    local out = {}
    for i, w in ipairs(WEEK) do out[i] = { name = w[1], short = w[2] } end
    local weeks, sure = {}, Prices.SeenDays(itemID)
    for _, p in ipairs(lows(itemID, PATTERN_DAYS)) do
        if sure[p[1]] then
            local key = floor((p[1] + 3) / 7)
            local w = weeks[key]
            if not w then
                w = { sum = 0 }
                weeks[key] = w
            end
            w[#w + 1] = p
            w.sum = w.sum + p[2]
        end
    end
    local sum, n, days = {}, {}, 0
    for _, w in pairs(weeks) do
        if #w >= 3 then
            days = days + #w
            for _, p in ipairs(w) do
                local i = (p[1] + 3) % 7 + 1
                sum[i] = (sum[i] or 0) + p[2] * #w / w.sum
                n[i] = (n[i] or 0) + 1
            end
        end
    end
    if days < PATTERN_MIN_DAYS then return out, nil, "Needs about two weeks of prices to show a pattern." end
    local cheap, dear, have = nil, nil, 0
    local pct = {}
    for i = 1, 7 do
        if n[i] then
            have = have + 1
            pct[i] = (sum[i] / n[i] - 1) * 100
            if not cheap or pct[i] < pct[cheap] then cheap = i end
            if not dear or pct[i] > pct[dear] then dear = i end
        end
    end
    if have < 5 then return out, nil, "Needs prices on more days of the week to show a pattern." end
    for i = 1, 7 do out[i].pct = pct[i] end
    local apart = pct[dear] - pct[cheap]
    if apart < 3 then return out, "No clear weekly pattern: the price is about the same every day." end
    return out, string.format("Usually cheapest on %s and most expensive on %s, about %d%% apart.",
        WEEK[cheap][1], WEEK[dear][1], round(apart)), nil, cheap, dear
end

function Maths.You(itemID)
    local own, where = Inv.GetOwned(itemID)
    local alts = 0
    for _, n in pairs(where.alts) do alts = alts + n end
    local qty, copper = Maths.SalesOf(itemID, SALE_DAYS)
    return { own = own, bags = where.bags, bank = where.bank, alts = alts, soldQty = qty, soldCopper = copper,
             paid = num(Prices.GetCost(itemID)) }
end

---------------------------------------------------------------------------
-- Recent items, and finding one by name
---------------------------------------------------------------------------

local looked = {}   -- newest first

function Maths.Looked(itemID)
    itemID = num(itemID)
    if not itemID then return end
    for i = #looked, 1, -1 do
        if looked[i] == itemID then table.remove(looked, i) end
    end
    table.insert(looked, 1, itemID)
    looked[LOOKED_MAX + 1] = nil
end

function Maths.Recent(limit)
    limit = limit or LOOKED_MAX
    local out, seen = {}, {}
    local function add(id)
        if id and not seen[id] and #out < limit then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    for _, id in ipairs(looked) do add(id) end
    if #out < limit then
        for _, e in ipairs(Ledger.Recent(nil, RECENT_ENTRIES)) do
            add(num(e.itemID))
            if #out >= limit then break end
        end
    end
    return out
end

local finding   -- the running search's handle

function Maths.Find(text, limit, onDone)
    if finding then finding:Cancel() end
    finding = nil
    limit = limit or 60
    text = string.lower(type(text) == "string" and text or "")
    text = text:match("item:(%d+)") or text:match("^%s*(.-)%s*$")
    if text == "" then return ns.Call(onDone, "item search", nil, "short") end

    local ids, seen = {}, {}
    local function add(id)
        id = tonumber(id)
        if id and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    local number = tonumber(text:match("^#?(%d+)$"))
    if number then
        if C_Item.GetItemInfoInstant(number) then add(number) end
    else
        for _, id in ipairs(looked) do add(id) end
        for _, row in ipairs(Shopping.GetList()) do add(row.itemID) end
        for id in pairs(Inv.GetOwnedSet()) do add(id) end
        for _, e in ipairs(Ledger.Recent(nil, RECENT_ENTRIES)) do add(e.itemID) end
        local m = Data.Market(false)
        for id in pairs(m and m.items or {}) do add(id) end
    end

    local hits = {}
    finding = ns.Spread(#ids, FIND_PER_FRAME, function(i)
        local id = ids[i]
        if number then
            local name, icon, quality = Shopping.ItemInfo(id)
            hits[1] = { itemID = id, name = name, icon = icon, quality = quality, first = true }
            return
        end
        if C_Item.IsItemDataCachedByID(id) ~= true then return end
        local name = known(id)
        local at = name and string.lower(name):find(text, 1, true)
        if at then hits[#hits + 1] = { itemID = id, name = name, first = at == 1 } end
    end, function()
        finding = nil
        table.sort(hits, function(a, b)
            if a.first ~= b.first then return a.first end
            if a.name ~= b.name then return a.name < b.name end
            return a.itemID < b.itemID
        end)
        local out = {}
        for i = 1, min(limit, #hits) do
            local h = hits[i]
            local _, icon, quality = known(h.itemID)
            out[i] = { itemID = h.itemID, name = h.name, icon = icon, quality = quality }
        end
        ns.Call(onDone, "item search", out)
    end, "item search")
end

---------------------------------------------------------------------------
-- Every recipe of every character, worked out over frames. `shown` is the last whole
-- round, `building` the one that runs. A round is { recipes = { [recipeID] = { recipeID,
-- line, prof, who = { { charKey, name, isMe, row, info }, ... } } }, done, total }.
---------------------------------------------------------------------------

local shown, building
local stale = true        -- something changed since the last round began
local finishedAt, toldAt = 0, 0
local watching, viewers = false, {}   -- WatchMoves; viewers: [who] = true
local movesSoon, wantRound   -- set below
local cut                 -- the auction house's share the last round began with

local function startRound()
    stale, cut = false, Data.Cut()
    local todo = {}
    for _, c in ipairs(Recipes.Characters()) do   -- you first
        for _, p in ipairs(Recipes.Professions(c.charKey)) do
            local saved = Recipes.Get(c.charKey, p.skillLineID)
            for id, row in pairs(saved and type(saved.recipes) == "table" and saved.recipes or {}) do
                if type(id) == "number" and type(row) == "table" then
                    todo[#todo + 1] = { id = id, row = row, char = c, line = p.skillLineID, prof = p.name }
                end
            end
        end
    end
    local now = { recipes = {}, done = 0, total = #todo }
    building = now
    toldAt = GetTime()
    now.handle = ns.Spread(#todo, MAKE_PER_FRAME, function(i)
        local job = todo[i]
        now.done = i
        local e = now.recipes[job.id]
        if not e then
            e = { recipeID = job.id, line = job.line, prof = job.prof, who = {} }
            now.recipes[job.id] = e
        end
        e.who[#e.who + 1] = { charKey = job.char.charKey, name = job.char.name, isMe = job.char.isMe, row = job.row,
                              info = Cost.Recipe(job.char.charKey, job.id) }
        if not shown and GetTime() - toldAt >= MAKE_TELL then
            toldAt = GetTime()
            ns.Fire("MakeChanged")
        end
    end, function()
        shown, building = now, nil
        finishedAt = GetTime()
        ns.Fire("MakeChanged")
        if watching then
            movesSoon()
            wantRound()   -- for what changed during this round
        end
    end, "what to make")
end

-- Starts a round when one is needed. Prices can change all the time (a scan), so the
-- next round waits a moment after the last.
wantRound = function()
    if building or not stale or not Data.MarketKey() then return end
    local wait = shown and finishedAt + MAKE_GAP - GetTime() or 0
    if wait > 0 then return ns.Debounce("coffers what to make", wait, wantRound, "what to make") end
    startRound()
end

local function costsChanged()
    stale = true
    if building or not shown then return end
    ns.Fire("MakeChanged")
    if watching then wantRound() end
end
ns.Listen("CraftCostsChanged", costsChanged, "what to make costs")
-- A sale letter can tell the auction house's real share.
ns.Listen("MailChanged", function()
    if cut and not stale and cut ~= Data.Cut() then costsChanged() end
end, "what to make cut")

-- Another market, other characters: nothing of before may show.
local function dropRounds()
    if building then building.handle:Cancel() end
    shown, building, stale = nil, nil, true
    ns.Fire("MakeChanged")
    if watching then wantRound() end
end
ns.Listen("MarketChanged", dropRounds, "what to make market")
ns.Listen("PlayerReady", dropRounds, "what to make login")

-- The one a recipe's row speaks for: the first who can make it now, else the first
-- without a cooldown, else the first. only: that character. nil: nobody asked for knows it.
local function pickMaker(e, only)
    local can, free, first
    for _, w in ipairs(e.who) do
        if not only or w.charKey == only then
            local left = Recipes.CooldownLeft(w.row)
            local info = w.info
            if info and left == 0 and (info.cdLeft or 0) > 0 then   -- the cooldown ran out since
                info = Cost.Recipe(w.charKey, e.recipeID) or info
                w.info = info
            end
            w.left = left
            w.can = info and ((left or 0) > 0 and 0 or num(info.canMake)) or nil
            first = first or w
            if (left or 0) <= 0 then
                free = free or w
                if not can and (w.can or 0) >= 1 then can = w end
            end
        end
    end
    return can or free or first
end

-- -> the words, their color's role, shorter words for a list | nil when they are short
local function noteOf(w)
    if w.left then
        if w.left > 0 then return "Cooldown in " .. leftText(w.left), "WARN" end
        return "Cooldown ready", "GOOD"
    end
    local d = num(w.row.difficulty)   -- Enum.TradeskillRelativeDifficulty: 3 is trivial
    if not d then return nil end
    if d >= 3 then return "No skill-up", "LABEL" end
    if d == 2 then return "Easy", "LABEL" end
    return "Skill-up chance", "GOOD", "Skill-up"
end

local function whyNoProfit(info)
    if not info then return "Its cost isn't known." end
    if info.enchant then return "An enchant is a service, so there is no auction price to compare." end
    local missing = info.unpriced
    if #missing > 0 then
        local names = {}
        for i = 1, min(4, #missing) do names[i] = Shopping.ItemInfo(missing[i]) end
        local text = table.concat(names, ", ")
        if #missing > 4 then text = text .. " and " .. (#missing - 4) .. " more" end
        return "No price yet for " .. text .. ". Search for it at the auction house, or visit a vendor who sells it."
    end
    if not info.cost then return "It also takes something that has no price in gold." end
    if not info.out then return "It doesn't make an item to sell." end
    return "No auction price yet for " .. Shopping.ItemInfo(info.out) .. ". Search for it at the auction house."
end

-- A row's why is only put into words when it is read: names the game doesn't have yet
-- are asked for then, and a list can have hundreds of such rows. What you own is counted
-- then too.
local infoOf = setmetatable({}, { __mode = "k" })   -- row -> its cost figures
local ROW = { __index = function(row, key)
    local value
    if key == "why" and not row.profit then
        value = whyNoProfit(infoOf[row])
    elseif key == "have" then
        value = row.itemID and Inv.GetOwned(row.itemID) or 0
    else
        return nil
    end
    rawset(row, key, value)
    return value
end }

-- What every character on this market has up -> { [itemID] = the lowest price asked for one },
-- { [itemID] = how many }.
local function ownAuctions()
    local asks, up, now = {}, {}, time()
    for _, e in ipairs(Data.CharsOnMarket()) do
        local a = e.c and e.c.auctions
        for _, r in ipairs(type(a) == "table" and type(a.list) == "table" and a.list or {}) do
            if type(r) == "table" and r.status == "active" and r.itemID and not (num(r.endsAt) and r.endsAt <= now) then
                local each = num(r.buyout)
                if each and each > 0 then asks[r.itemID] = min(asks[r.itemID] or each, each) end
                up[r.itemID] = (up[r.itemID] or 0) + (num(r.qty) or 0)
            end
        end
    end
    return asks, up
end

-- The name this one saved, else any other character's, else that of the spell.
local function recipeName(e, w)
    return w.row.name or Recipes.Name(e.recipeID) or "Recipe " .. e.recipeID
end

-- only: the character asked for, up: ownAuctions().
local function makeRow(e, w, only, up)
    local info, saved = w.info, w.row
    local row = setmetatable({
        recipeID = e.recipeID, charKey = w.charKey, line = e.line, prof = e.prof,
        name = recipeName(e, w), icon = saved.icon, enchant = saved.enchant and true or false,
        canMake = w.can, cdLeft = w.left, yield = 1, listed = 0, who = {},
    }, ROW)
    for _, o in ipairs(e.who) do
        if not only or o.charKey == only then
            row.who[#row.who + 1] = { charKey = o.charKey, name = o.name, isMe = o.isMe, canMake = o.can, cdLeft = o.left }
        end
    end
    row.note, row.noteRole, row.noteShort = noteOf(w)
    row.noteShort = row.noteShort or row.note
    if not info then return row end
    infoOf[row] = info
    row.itemID, row.perDay, row.margin, row.estimated = info.out, num(info.perDay), num(info.margin), info.estimated
    if row.itemID then
        row.quality, row.listed = num(C_Item.GetItemQualityByID(row.itemID)), up[row.itemID] or 0
    end
    row.yield = num(info.yield) or 1
    -- One craft can make several; everything here is for one of them.
    local function one(v) return v and round(v / row.yield) or nil end
    row.cost, row.sell, row.cut, row.profit = one(info.cost), one(info.sell), one(info.cut), one(info.profit)
    if row.profit then
        row.cut = row.sell - row.cost - row.profit   -- rounded apart they could miss by a copper
        if row.perDay then row.score = info.profit / row.yield * row.perDay end
    end
    return row
end

local SORTS = { name = true, cost = true, sell = true, profit = true, margin = true, perDay = true }

-- Rows without a profit last, before them those without the value, then by it, then by name.
local function sortRows(rows, id, desc)
    local best = not SORTS[id]
    if best then id, desc = "score", true end
    table.sort(rows, function(a, b)
        if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
        local va, vb = a[id], b[id]
        if best and va == nil and vb == nil then va, vb = a.profit, b.profit end
        if va ~= vb then
            if va == nil then return false end
            if vb == nil then return true end
            if desc then return va > vb end
            return va < vb
        end
        if a.name ~= b.name then return a.name < b.name end
        return a.recipeID < b.recipeID
    end)
end

function Maths.MakeRows(opts, sortID, desc)
    opts = opts or {}
    wantRound()
    local from = shown or building
    if not from then return {}, "wait", 0, 0 end
    local e = opts.fresh and from.recipes[opts.fresh]
    for _, w in ipairs(e and e.who or {}) do w.info = Cost.Recipe(w.charKey, opts.fresh) or w.info end
    local rows, any, hidden = {}, false, 0
    local _, up = ownAuctions()
    for _, e in pairs(from.recipes) do
        local w = (not opts.line or e.line == opts.line) and pickMaker(e, opts.char)
        if w then
            any = true
            local profit, perDay = w.info and w.info.profit, w.info and w.info.perDay
            if (not opts.now or ((w.can or 0) >= 1 and (w.left or 0) <= 0)) and (not opts.busy or (perDay and perDay >= BUSY_PER_DAY)) then
                if opts.losses and profit and profit < 0 then
                    hidden = hidden + 1
                else
                    rows[#rows + 1] = makeRow(e, w, opts.char, up)
                end
            end
        end
    end
    sortRows(rows, sortID, desc)
    local state = not shown and building.total > 0 and "wait" or any and "ready" or "none"
    return rows, state, from.done, from.total, hidden
end

function Maths.MakeChars()
    local out = {}
    for _, c in ipairs(Recipes.Characters()) do
        for _, p in ipairs(Recipes.Professions(c.charKey)) do
            if p.count > 0 then
                out[#out + 1] = { charKey = c.charKey, name = c.name, isMe = c.isMe }
                break
            end
        end
    end
    return out
end

function Maths.MakeLines(charKey)
    local out, seen = {}, {}
    for _, c in ipairs(Recipes.Characters()) do
        for _, p in ipairs((not charKey or c.charKey == charKey) and Recipes.Professions(c.charKey) or {}) do
            if p.count > 0 and not seen[p.skillLineID] then
                seen[p.skillLineID] = true
                out[#out + 1] = { line = p.skillLineID, name = p.name or "Profession", icon = p.icon }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.line < b.line
    end)
    return out
end

---------------------------------------------------------------------------
-- Worth making
---------------------------------------------------------------------------

movesSoon = function()
    ns.Debounce("coffers moves", 0.3, function() ns.Fire("MovesChanged") end, "best moves")
end

function Maths.Crafts(n)
    if not shown then return {}, "wait" end
    local found, any, priced, sells = {}, false, false, false
    for id, e in pairs(shown.recipes) do
        local w = pickMaker(e)
        local info = w and w.info
        any = true
        if info and info.profit then
            local perDay = num(info.perDay)
            priced, sells = true, sells or perDay ~= nil
            if info.profit > 0 and (perDay or 0) > 0 and (w.left or 0) <= 0 then
                found[#found + 1] = { e = e, w = w, id = id, score = info.profit / (num(info.yield) or 1) * perDay }
            end
        end
    end
    if #found == 0 then
        local why = not any and "recipes" or not priced and "prices" or not sells and "days" or nil
        return {}, why and "early" or "none", why
    end
    table.sort(found, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.id < b.id
    end)
    local rows = {}
    local _, up = ownAuctions()
    for i = 1, min(n or #found, #found) do rows[i] = makeRow(found[i].e, found[i].w, nil, up) end
    return rows, "ok"
end

---------------------------------------------------------------------------
-- Worth buying
---------------------------------------------------------------------------

-- { list = the best of the last walk, known = some item has sales a day, share, at = when the walk
-- ended, handle, timer, stale }
local deals = { stale = true }

-- Percent of the usual price below which something is a deal: DaylightUI's own setting.
local function dealShare()
    return D.DealShare and num(D.DealShare()) or num(ns.Opt("ah.deals")) or 70
end

-- What buying this item now would be worth, or nil when it isn't a deal. asks: ownAuctions().
local function dealOf(itemID, asks, share)
    local low, seenAt = Prices.GetLowest(itemID)
    if not low or low <= 0 or not seenAt or time() - seenAt > DEAL_FRESH then return nil end
    local listed = num((Prices.GetListed(itemID)))
    if listed == 0 then return nil end   -- nobody sells it any more
    if asks[itemID] and asks[itemID] <= low then return nil end   -- the cheapest is your own
    local usual = Prices.GetUsual(itemID)
    if not usual or usual <= 0 or low * 100 > usual * share then return nil end
    local perDay = Prices.GetPerDay(itemID)
    if not perDay or perDay < DEAL_MIN_PER_DAY or NO_DEAL[Rules.CategoryOf(itemID)] then return nil end
    return { itemID = itemID, low = low, usual = usual, perDay = perDay, listed = listed, seenAt = seenAt,
             pct = round(low * 100 / usual), score = (usual - low) * min(perDay, DEAL_MAX_PER_DAY) }
end

local function bestFirst(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.itemID < b.itemID
end

local dealsSoon

local function findDeals()
    if deals.handle or not Data.MarketKey() then return end
    local m = Data.Market(false)   -- nil until the first price is saved
    deals.stale = false
    local list, known = {}, false
    local asks, share = ownAuctions(), dealShare()
    deals.handle = ns.SpreadPairs(m and m.items or {}, DEAL_PER_FRAME, function(itemID)
        known = known or Prices.GetPerDay(itemID) ~= nil
        list[#list + 1] = dealOf(itemID, asks, share)
    end, function()
        deals.handle = nil
        table.sort(list, bestFirst)
        for i = #list, DEAL_KEEP + 1, -1 do list[i] = nil end
        deals.list, deals.known, deals.share, deals.at = list, known, share, GetTime()
        movesSoon()
        if deals.stale then dealsSoon() end
    end, "buy deals")
end

-- A walk for each change would never end during a scan, so there is a gap between two.
dealsSoon = function()
    deals.stale = true
    if not watching or deals.handle or deals.timer then return end
    local wait = deals.at and max(0.5, deals.at + DEAL_GAP - GetTime()) or 0.1
    deals.timer = ns.NewTimer(wait, function()
        deals.timer = nil
        findDeals()
    end, "buy deals")
end

local function stopDeals()
    if deals.handle then
        deals.handle:Cancel()
        deals.handle, deals.stale = nil, true
    end
    if deals.timer then
        deals.timer:Cancel()
        deals.timer = nil
    end
end

function Maths.Deals(n)
    if not deals.at then return {}, "wait" end
    local out, asks, share = {}, ownAuctions(), dealShare()
    if share ~= deals.share then dealsSoon() end
    for _, d in ipairs(deals.list) do
        if n and #out >= n then break end
        out[#out + 1] = dealOf(d.itemID, asks, share)   -- it may be gone since
    end
    table.sort(out, bestFirst)
    for _, d in ipairs(out) do d.name, d.icon, d.quality = Shopping.ItemInfo(d.itemID) end
    return out, #out > 0 and "ok" or deals.known and "none" or "early"
end

---------------------------------------------------------------------------
-- While someone looks
---------------------------------------------------------------------------

function Maths.WatchMoves(on, who)
    viewers[who or "moves"] = on and true or nil
    on = next(viewers) ~= nil
    if watching == on then return end
    watching = on
    if not on then return stopDeals() end
    wantRound()
    if deals.stale then dealsSoon() end
end

ns.Listen("PricesUpdated", dealsSoon, "buy deals prices")
ns.Listen("AuctionsChanged", dealsSoon, "buy deals own auctions")
ns.Listen("SettingsChanged", function(path)
    if path == "ah" or path == "ah.deals" then dealsSoon() end
end, "buy deals setting")
ns.Listen("MarketChanged", function()
    stopDeals()
    deals.list, deals.at = nil, nil
    dealsSoon()
end, "buy deals market")

local function moveInputChanged()
    if watching then movesSoon() end
end
ns.Listen("AuctionsChanged", moveInputChanged, "best moves auctions")
ns.Listen("MailChanged", moveInputChanged, "best moves mail")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("maths", function(add)
    local today = Data.Day()
    add("today is day %d (%s), in UTC day %d", today, date("!%Y-%m-%d", today * DAY), floor(time() / DAY))
    local r = shown or building
    add("what to make: %s, %d of %d recipes, changed since: %s", shown and "ready" or building and "working" or "not asked for",
        r and r.done or 0, r and r.total or 0, tostring(stale))
    local by = {}
    for who in pairs(viewers) do by[#by + 1] = who end
    add("moves watched by: %s; last look for deals: %s, found: %s, under %d%%", #by > 0 and table.concat(by, ", ") or "nobody",
        deals.at and string.format("%d s ago", GetTime() - deals.at) or "never", tostring(deals.list and #deals.list), dealShare())
end)
