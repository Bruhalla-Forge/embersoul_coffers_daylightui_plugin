-- EmberSoul Coffers: the price history (GPL-3.0, see Core.lua).
--
-- Records what the auction house shows, per market, in the compact price items
-- described in Data.lua. Nothing here sends a search. Prices come from:
--   * DaylightUI (D.OnSeen): everything it records, its full scan included;
--   * the game's browse lists, which give each item's whole amount;
--   * the game's answers to a search for one item, only while DaylightUI's window
--     isn't in use: it hands us those itself.
-- The same item heard twice within a minute counts as one sighting.
--
-- A listed amount we don't know (only the first page of sellers was seen, or
-- only one variant of the item) leaves the last known one for GetListed. The day's
-- history gets -1 unless its amount was seen earlier that day; the functions here
-- then give nil for it.
--
--   Prices.Record(id, min, qty, at, partial) -> bool   min: lowest price for one.
--       qty: nil when not known. partial: one variant of the item only.
--   Prices.MarkGone(id, at)          nobody is selling it now
--   Prices.BeginBatch(), Prices.EndBatch()   many records, one signal. They nest.
--   Prices.GetLowest(id) -> copper, at | nil    GetListed(id) -> qty, at | nil
--   Prices.GetSeen(id) -> n
--   Prices.GetUsual(id) -> copper | nil     DaylightUI's usual price; without one, the
--       middle of our last 14 daily prices, else the last seen price
--   Prices.GetPerDay(id) -> n | nil         an estimate: show it with a "~"
--   Prices.GetHistory(id, days) -> { { day, min, qty | nil }, ... }   one entry a day,
--       older weeks one entry each (mid-week)
--   Prices.SeenDays(id) -> { [day] = true }   the daily points' days on which the price was
--       seen for certain. A day that only repeats the one before isn't among them.
--   Prices.PricePoints(id, days) -> points, usual   points as GetHistory; usual[i] =
--       { day, copper }: the middle price of the 14 days up to points[i]
--   Prices.AddCost(id, qty, copper), Prices.AddCraftedCost(id, qty, copper),
--   Prices.GetCost(id) -> average copper for one | nil
-- Signal: PricesUpdated(marketKey, { [itemID] = true } | nil for very many).

local ADDON, ns = ...
local Prices, Data, D = ns.Prices, ns.Data, ns.D
if ns.idle then return end

local floor, max, min = math.floor, math.max, math.min

local WINDOW = 14           -- days behind the usual price and sales per day
local USUAL_MIN_DAYS = 3    -- fewer days than this: the last seen price instead
local PERDAY_MIN_SEEN = 4   -- sales per day needs this many sightings ...
local PERDAY_MIN_SPAN = 3   -- ... over this many days
local SIGHTING = 60         -- seconds: the same item seen again sooner is one sighting
local MANY = 200            -- more changed items than this: the signal names none
local FLUSH = 0.5           -- seconds DaylightUI's prices are gathered for one signal
local UNKNOWN = -1          -- a history point without a known amount

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- A plain number of 0 or more, else nil.
local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v or v < 0 then return nil end
    return v
end

local function row(itemID)
    local m = Data.Market(false)
    local r = m and m.items[tonumber(itemID) or 0]
    return type(r) == "table" and r or nil
end

-- The last day an item's history reaches.
local function lastDay(r)
    local h = r.h
    return max(Data.Day(num(r.t) or 0), type(h) == "table" and h[#h - 2] or 0)
end

---------------------------------------------------------------------------
-- Derived numbers are kept for ten minutes, or until the item is seen again
---------------------------------------------------------------------------

local usualCache, perDayCache = {}, {}
local cacheStamp

local function clearCaches()
    usualCache, perDayCache = {}, {}
end

local function freshCaches()
    local stamp = floor(time() / 600)
    if cacheStamp ~= stamp then
        clearCaches()
        cacheStamp = stamp
    end
end

local function forget(itemID)
    usualCache[itemID], perDayCache[itemID] = nil, nil
end

ns.Listen("MarketChanged", clearCaches, "prices market")
ns.Listen("PlayerReady", clearCaches, "prices ready")
ns.Listen("DataReset", clearCaches, "prices reset")

---------------------------------------------------------------------------
-- The signal
---------------------------------------------------------------------------

local depth = 0
local changed, changedCount = {}, 0

local function noteChanged(itemID)
    if depth == 0 then
        ns.Fire("PricesUpdated", Data.MarketKey(), { [itemID] = true })
    elseif not changed[itemID] then
        changed[itemID] = true
        changedCount = changedCount + 1
    end
end

function Prices.BeginBatch()
    depth = depth + 1
end

function Prices.EndBatch()
    if depth == 0 then return end
    depth = depth - 1
    if depth > 0 or changedCount == 0 then return end
    local set = changedCount <= MANY and changed or nil
    changed, changedCount = {}, 0
    ns.Fire("PricesUpdated", Data.MarketKey(), set)
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------

-- The newest point is a day ahead (see Data.lua), so it is one of today's: it moves
-- to `day`, together with a point that is there. -> the length of h
local function pullBack(h, n, day)
    if h[n - 5] ~= day then
        h[n - 2] = day
        return n
    end
    h[n - 4] = min(h[n - 4], h[n - 1])
    if h[n] ~= UNKNOWN then h[n - 3] = h[n] end
    h[n], h[n - 1], h[n - 2] = nil, nil, nil
    return n - 3
end

-- Puts one sighting into the daily points: the day's lowest price and its
-- latest amount (qty nil: the one known from earlier that day, else unknown).
-- seenToday: the item was already seen that day, even if that needed no point of
-- its own. Without it a point the day already has is one MarkGone carried over, and
-- the new price replaces it. MarkGone's 0 is never carried on: it's for sale again.
-- An unknown amount also ends the known one on the last day it was seen, so the
-- days nobody looked don't read as days on which nothing sold.
local function addPoint(r, day, minc, qty, seenToday)
    if type(r.h) ~= "table" then r.h = {} end
    local h = r.h
    local n = #h
    if n < 3 then
        r.h = { day, minc, qty or UNKNOWN }
        return
    end
    if h[n - 2] == day + 1 then n = pullBack(h, n, day) end
    if day < h[n - 2] then return end
    local last = lastDay(r)
    local newMin = seenToday and min(h[n - 1], minc) or minc
    local newQty = qty or (seenToday and h[n] ~= 0 and h[n]) or UNKNOWN
    if newQty == UNKNOWN and h[n] ~= UNKNOWN and last + 1 < day then
        h[n + 1], h[n + 2], h[n + 3] = last + 1, h[n - 1], UNKNOWN
        n = n + 3
    end
    if newMin == h[n - 1] and newQty == h[n] then return end
    if h[n - 2] < day then
        h[n + 1], h[n + 2], h[n + 3] = day, newMin, newQty
        return
    end
    if n >= 6 and h[n - 4] == newMin and h[n - 3] == newQty then
        h[n], h[n - 1], h[n - 2] = nil, nil, nil   -- the same as the day before again
    else
        h[n - 1], h[n] = newMin, newQty
    end
end

local sighted = {}   -- itemID -> GetTime() of its last counted sighting

function Prices.Record(itemID, minUnit, qty, at, partial)
    itemID, minUnit, qty = num(itemID), num(minUnit), num(qty)
    if not itemID or not minUnit or minUnit < 1 or not Data.CanWrite() then return false end
    local m = Data.Market(true)
    if not m then return false end
    minUnit = floor(minUnit)
    qty = not partial and qty and floor(qty) or nil
    at = floor(num(at) or time())

    local r = m.items[itemID]
    if type(r) ~= "table" then
        r = {}
        m.items[itemID] = r
    end
    local t = num(r.t)
    if t and at < t and t <= time() then return false end   -- an older sighting changes nothing

    local day = Data.Day(at)
    local seenToday = t ~= nil and Data.Day(t) == day
    if not (partial and seenToday and num(r.m) and r.m <= minUnit) then r.m = minUnit end
    addPoint(r, day, minUnit, qty, seenToday)
    if qty then r.q = qty elseif r.q == 0 then r.q = nil end
    r.t = at

    local now = GetTime()
    if not sighted[itemID] or now - sighted[itemID] >= SIGHTING then
        sighted[itemID] = now
        r.n = (num(r.n) or 0) + 1
    end
    forget(itemID)
    noteChanged(itemID)
    return true
end

-- Keeps the last price and when it was seen; the listed amount becomes 0.
function Prices.MarkGone(itemID, at)
    itemID = num(itemID)
    local r = itemID and Data.CanWrite() and row(itemID)
    if not r or not r.m or r.q == 0 then return false end
    r.q = 0
    local h = r.h
    addPoint(r, Data.Day(num(at)), type(h) == "table" and h[#h - 1] or r.m, 0, true)
    forget(itemID)
    noteChanged(itemID)
    return true
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------

function Prices.GetLowest(itemID)
    local r = row(itemID)
    local low = r and num(r.m)
    if not low then return nil end
    return low, num(r.t)
end

function Prices.GetListed(itemID)
    local r = row(itemID)
    local qty = r and num(r.q)
    if not qty then return nil end
    return qty, num(r.t)
end

function Prices.GetSeen(itemID)
    local r = row(itemID)
    return r and num(r.n) or 0
end

local function median(list)
    local n = #list
    if n == 0 then return nil end
    table.sort(list)
    if n % 2 == 1 then return list[(n + 1) / 2] end
    return floor((list[n / 2] + list[n / 2 + 1]) / 2 + 0.5)
end

-- The daily points from day `first` on, with the days between filled in. A newest
-- point one day ahead counts as today's.
local function daily(r, first)
    local out, h = {}, r.h
    if type(h) ~= "table" then return out end
    local today = Data.Day()
    local last = min(lastDay(r), today)
    for i = 1, #h - 2, 3 do
        local qty = h[i + 2] >= 0 and h[i + 2] or nil
        for day = max(h[i], first), min((h[i + 3] or last + 1) - 1, last) do
            out[#out + 1] = { day, h[i + 1], qty }
        end
    end
    local n = #h
    if h[n - 2] == today + 1 and today >= first then
        local low, qty = h[n - 1], h[n] >= 0 and h[n] or nil
        local had = out[#out]
        if had and had[1] == today then out[#out] = nil else had = nil end
        if had and h[n - 5] == today then low, qty = min(low, had[2]), qty or had[3] end
        out[#out + 1] = { today, low, qty }
    end
    return out
end

function Prices.GetUsual(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    freshCaches()
    local cached = usualCache[itemID]
    if cached ~= nil then return cached or nil end
    local value = num(D.Usual(itemID))
    if value then
        value = floor(value + 0.5)
    else
        local r = row(itemID)
        if r then
            local mins = {}
            for i, p in ipairs(daily(r, Data.Day() - WINDOW + 1)) do mins[i] = p[2] end
            value = #mins >= USUAL_MIN_DAYS and median(mins) or r.m
        end
    end
    usualCache[itemID] = value or false
    return value
end

-- Listed units that went away from one known amount to the next, averaged over the
-- days covered. They may have sold, expired or been cancelled, so it's an estimate.
function Prices.GetPerDay(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    freshCaches()
    local cached = perDayCache[itemID]
    if cached ~= nil then return cached or nil end
    local value
    local r = row(itemID)
    if r and (num(r.n) or 0) >= PERDAY_MIN_SEEN then
        local gone, span, before, day = 0, 0, nil, nil
        for _, p in ipairs(daily(r, Data.Day() - WINDOW + 1)) do
            if p[3] then
                if before then
                    gone = gone + max(0, before - p[3])
                    span = span + p[1] - day
                end
                before, day = p[3], p[1]
            end
        end
        if span >= PERDAY_MIN_SPAN then
            value = gone / span
            value = value >= 10 and floor(value + 0.5) or floor(value * 10 + 0.5) / 10
        end
    end
    perDayCache[itemID] = value or false
    return value
end

function Prices.GetHistory(itemID, days)
    local r = row(itemID)
    if not r then return {} end
    local first = Data.Day() - max(1, floor(tonumber(days) or WINDOW)) + 1
    local points = daily(r, first)
    local w = r.w
    if type(w) ~= "table" then return points end
    local firstDaily = type(r.h) == "table" and r.h[1] or math.huge
    local out = {}
    for i = 1, #w - 2, 3 do
        local day = w[i] * 7 + 3
        if day >= first and day < firstDaily then
            out[#out + 1] = { day, w[i + 1], w[i + 2] >= 0 and w[i + 2] or nil }
        end
    end
    for i = 1, #points do out[#out + 1] = points[i] end
    return out
end

-- A point with the price of the one before and no amount only marks where the days
-- nobody looked begin (addPoint), or that the item was gone (MarkGone).
function Prices.SeenDays(itemID)
    local out, r = {}, row(itemID)
    local h = r and r.h
    if type(h) ~= "table" then return out end
    local today = Data.Day()
    for i = 1, #h - 2, 3 do
        if i == 1 or h[i + 1] ~= h[i - 2] or h[i + 2] > 0 then out[min(h[i], today)] = true end
    end
    if num(r.t) then out[min(Data.Day(r.t), today)] = true end
    return out
end

function Prices.PricePoints(itemID, days)
    days = max(1, floor(tonumber(days) or WINDOW))
    local first = Data.Day() - days + 1
    local all = Prices.GetHistory(itemID, days + WINDOW - 1)   -- the first point needs the days before it
    local points, usual = {}, {}
    local from = 1
    for i, p in ipairs(all) do
        while all[from][1] <= p[1] - WINDOW do from = from + 1 end
        if p[1] >= first then
            local mins = {}
            for k = from, i do mins[#mins + 1] = all[k][2] end
            points[#points + 1] = p
            usual[#usual + 1] = { p[1], median(mins) }
        end
    end
    return points, usual
end

---------------------------------------------------------------------------
-- What things cost us, for the whole account: items move by mail
---------------------------------------------------------------------------

-- qty items for copper in total.
function Prices.AddCost(itemID, qty, copper)
    itemID, qty, copper = num(itemID), num(qty), num(copper)
    if not itemID or not copper or not qty or qty < 1 or not Data.CanWrite() then return false end
    local basis = Data.db.costBasis
    local c = basis[itemID]
    if type(c) ~= "table" then
        c = { 0, 0 }
        basis[itemID] = c
    end
    c[1] = (num(c[1]) or 0) + floor(qty)
    c[2] = (num(c[2]) or 0) + floor(copper)
    return true
end

-- Something we made: copper is what its materials cost.
Prices.AddCraftedCost = Prices.AddCost

function Prices.GetCost(itemID)
    local c = Data.db and Data.db.costBasis[tonumber(itemID) or 0]
    local qty = type(c) == "table" and num(c[1]) or 0
    if qty <= 0 or not num(c[2]) then return nil end
    return floor(c[2] / qty + 0.5)
end

-- The total isn't always known; such a purchase is left out of the average.
D.OnBought(function(itemID, qty, copper)
    if copper then Prices.AddCost(itemID, qty, copper) end
end, "prices bought")

---------------------------------------------------------------------------
-- Prices DaylightUI records. A full scan sends thousands, so they are gathered
-- for a moment and told as one change.
---------------------------------------------------------------------------

local gathering = false

D.OnSeen(function(itemID, unit, qty, at, exact)
    forget(itemID)   -- DaylightUI's usual price may have moved too
    if not gathering then
        gathering = true
        Prices.BeginBatch()
        ns.After(FLUSH, function()
            gathering = false
            Prices.EndBatch()
        end, "prices gathered")
    end
    -- theirs is the server's clock, ours this computer's
    local ago = num(at) and max(0, GetServerTime() - at) or 0
    Prices.Record(itemID, unit, exact and qty or nil, time() - ago)
end, "prices from DaylightUI")

---------------------------------------------------------------------------
-- Prices from the game's own results
---------------------------------------------------------------------------

-- DaylightUI's window is in use and hands us its prices.
local function covered()
    return D.AuctionOpen() and D.Has("seen")
end

-- The item of a key, and whether the key is one variant of it (an item level or
-- a suffix). Battle pets share one item, so they are left out.
local function readKey(itemKey)
    if type(itemKey) ~= "table" then return nil end
    local id, level, suffix, pet = itemKey.itemID, itemKey.itemLevel, itemKey.itemSuffix, itemKey.battlePetSpeciesID
    if ns.AnySecret(id, level, suffix, pet) or type(id) ~= "number" or id == 0 then return nil end
    if (pet or 0) ~= 0 then return nil end
    return id, (level or 0) ~= 0 or (suffix or 0) ~= 0
end

local browse = {}   -- the open list so far: itemID -> { min, qty }, all its variants together

-- Rows of the browse list. Later pages can hold more variants of an item from
-- an earlier one, so each item is recorded with everything seen of it so far.
local function captureBrowse(results)
    if type(results) ~= "table" then return end
    local touched = {}
    for _, res in ipairs(results) do
        local id = type(res) == "table" and readKey(res.itemKey)
        local price = id and num(res.minPrice)
        if price and price > 0 then
            local b = browse[id]
            if not b then
                b = { price, 0 }
                browse[id] = b
            end
            b[1] = min(b[1], price)
            b[2] = b[2] + (num(res.totalQuantity) or 0)
            touched[id] = b
        end
    end
    Prices.BeginBatch()
    for id, b in pairs(touched) do Prices.Record(id, b[1], b[2]) end
    Prices.EndBatch()
end

ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
    browse = {}
    captureBrowse(C_AuctionHouse.GetBrowseResults())
end, "prices browse")

ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(_, added) captureBrowse(added) end, "prices browse more")

ns.On("AUCTION_HOUSE_CLOSED", function() browse = {} end, "prices closed")

-- One item's auctions. buyoutAmount is the price of one, whatever the quantity.
-- UNVERIFIED (T4): seen that way by DaylightUI; auctions of gear hold one anyway.
local function captureItem(_, itemKey)
    if covered() then return end
    local id, variant = readKey(itemKey)
    if not id then return end
    local best
    for i = 1, num(C_AuctionHouse.GetNumItemSearchResults(itemKey)) or 0 do
        local res = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        local buyout = type(res) == "table" and num(res.buyoutAmount)
        if buyout and buyout > 0 and (not best or buyout < best) then best = buyout end
    end
    if not best then return end
    local whole = C_AuctionHouse.HasFullItemSearchResults(itemKey) == true
    Prices.Record(id, best, whole and C_AuctionHouse.GetItemSearchResultsQuantity(itemKey) or nil, nil, variant)
end
ns.On("ITEM_SEARCH_RESULTS_UPDATED", captureItem, "prices item search")
ns.On("ITEM_SEARCH_RESULTS_ADDED", captureItem, "prices item search")

-- One commodity's listings, the cheapest first. An empty, complete answer means
-- nobody sells it; DaylightUI doesn't pass that on, so it's read in its window too.
local function captureCommodity(_, itemID)
    itemID = num(itemID)
    if not itemID then return end
    local whole = C_AuctionHouse.HasFullCommoditySearchResults(itemID) == true
    local n = num(C_AuctionHouse.GetNumCommoditySearchResults(itemID)) or 0
    if n == 0 then
        if whole and C_AuctionHouse.HasSearchResults(C_AuctionHouse.MakeItemKey(itemID)) == true then
            Prices.MarkGone(itemID)
        end
        return
    end
    if covered() then return end
    local best
    for i = 1, min(n, 20) do
        local res = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        local unit = type(res) == "table" and num(res.unitPrice)
        if unit and unit > 0 and (not best or unit < best) then best = unit end
    end
    if best then
        Prices.Record(itemID, best, whole and C_AuctionHouse.GetCommoditySearchResultsQuantity(itemID) or nil)
    end
end
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", captureCommodity, "prices commodity search")
ns.On("COMMODITY_SEARCH_RESULTS_ADDED", captureCommodity, "prices commodity search")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("prices", function(add)
    local m = Data.Market(false)
    local count, sample = 0, nil
    for id, r in pairs(m and m.items or {}) do
        count = count + 1
        if type(r) == "table" and (not sample or (num(r.n) or 0) > Prices.GetSeen(sample)) then sample = id end
    end
    add("market %s: %d items; fed by DaylightUI: %s", tostring(Data.MarketKey()), count, tostring(D.Has("seen")))
    if sample then
        local low, at = Prices.GetLowest(sample)
        add("most seen: item %d, %d times, lowest %s (%s s ago), listed %s", sample, Prices.GetSeen(sample),
            tostring(low), at and tostring(time() - at) or "?", tostring(Prices.GetListed(sample)))
        add("  usual %s (DaylightUI says %s), a day ~%s, %d numbers saved, %d days of history",
            tostring(Prices.GetUsual(sample)), tostring(D.Usual(sample)), tostring(Prices.GetPerDay(sample)),
            #(row(sample).h or {}), #Prices.GetHistory(sample, 90))
    end
    local costs = 0
    for _ in pairs(Data.db and Data.db.costBasis or {}) do costs = costs + 1 end
    add("items with a known cost: %d; open batches: %d", costs, depth)
end)
