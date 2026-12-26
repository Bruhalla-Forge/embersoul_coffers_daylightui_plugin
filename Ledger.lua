-- EmberSoul Coffers: the gold ledger engine (GPL-3.0, see Core.lua).
--
-- Books every change in this character's gold to one source, so the ledger always
-- adds up to the gold you really have. It only listens: DaylightUI's windows, the
-- game's own and other addons' all count.
--
-- How a change is booked. PLAYER_MONEY has no payload, so each one compares
-- GetMoney() with the last value seen. The difference goes to the first source
-- that explains it:
--   1. an Expect: a hook on the call that moves the gold said what is coming
--      (letters taken and sent, cash on delivery, repairs, canceled auctions). Letters
--      between the player's own characters have a source of their own, "mailOwn";
--   2. merchant open: a drop in the repair cost of the same size is Repairs,
--      other spending is Vendor buys, income is Vendor sales;
--   3. flight map open: spending is Travel;
--   4. trainer open: spending is Training;
--   5. a quest turned in at the same moment: Quests;
--   6. loot window open: income is Loot;
--   7. trade window open: Trades;
--   8. auction house open: the auction event beside it decides (post = deposit,
--      purchase or bid = buy, cancel = cancel fee);
--   9. mailbox open: income is Other mail; anything else is Other.
-- The order of PLAYER_MONEY and the other events isn't known, so a change without
-- an Expect waits 0.5 s (2 s at the auction house) for its reason.
-- UNVERIFIED (T29): that order, for every source.
--
-- Login: the difference between what the ledger adds up to and the gold you have
-- is booked as "Not seen" (gold moved without the plugin, or while tracking was
-- off). A secret value is never booked. An entry has the zone it was booked in.
--
-- Saved in chars[me]: money and moneyAt (gold on hand, kept up to date also while
-- tracking is off), session, and ledger: day totals, totals by zone, totals of
-- followed items, the newest entries and the archive. Data.lua describes the shape.
-- Totals are kept for good. Each character keeps its newest Data.LedgerKeep()
-- entries as tables, all of them together no more than Data.KEEP_ALL (you keep yours, the
-- oldest of the others go first); the ones before are packed into the archive (Archive.lua),
-- which stays packed until the player asks to see it.
--
-- API
--   Ledger.SOURCES = { { key, label, dir = "in" | "out" | "both" }, ... }
--   Ledger.SourceLabel(key), Ledger.IsTracking()
--   Ledger.Expect(source, { copper, fee, dir, itemID, qty, detail, ttl, tag })
--   Ledger.Retime(tag, ttl) -> bool
--   Ledger.Money(charKey | nil), Ledger.TotalMoney(charKey | nil), Ledger.OnMarket(charKey | nil)
--   Ledger.Balance(charKey) -> { ok, expected, actual, diff } | nil
--   Ledger.FirstDay(charKey) -> the first day the ledger knows of | nil
--   Ledger.Span(range) -> from | nil (no limit), to
-- Totals:
-- Gold between the player's own characters ("mailOwn") is neither earned nor spent by the
-- account: read for more than one character, all of these and ItemTotals and AllItems leave
-- it out unless the filter asks for it. For one character it counts like any source, so for
-- each row of PerChar too: their sum can be more than Totals(nil, ...) of the same range.
--   Ledger.Totals(charKey, range, filter) -> { inn, out, net, bySource = { [key] = { inn, out } },
--       byZone = { [zone] = { inn, out } }, notSeen = signed, own = signed }     "": what was
--       recorded without a zone. notSeen and own: how much of net is gold that changed unseen,
--       and gold between the player's own characters
--   Ledger.DayPoints(charKey, range, filter) -> { { x = day, inn, out, net }, ... }
--   Ledger.Series(charKey, range) -> { { x = day, gold | nil }, ... }
--   Ledger.Periods(charKey, range, filter, "day" | "week" | "month") -> { { from, to, inn, out, net,
--       top = source, topValue = signed }, ... }     newest first, empty ones left out
--   Ledger.PerChar(range, filter) -> { { charKey, name, class, isMe, gold | nil, inn, out, net, lastSeen }, ... }
--   Ledger.Before(charKey, range, filter) -> Totals of as many days just before, with from
--       and to | nil when the ledger doesn't cover both
--   Ledger.Session() -> { t, seconds, inn, out, net, perHour | nil } | nil
-- Entries:
--   Ledger.Recent(charKey, limit, filter, range) -> kept entries, newest first; 50 without a limit
--   Ledger.Entries(charKey, range, filter, test) -> list, seen
--       newest first, the kept ones and the archived ones that are loaded. An entry:
--       { t, source, copper, detail, itemID, qty, zone, note, was = source before a move,
--         charKey, ref = the saved entry | nil, archived = true | nil }
--       test(x) -> bool: x is used again for the next entry. seen counts what passed all but test.
--   Ledger.CopyText(charKey, range, filter, entries | nil) -> text to paste into a spreadsheet:
--       a line of headings and a line for each entry, with tabs between. entries: just these
--   Ledger.CanMove(source, copper) -> bool
--   Ledger.Edit(charKey, ref, { source, note }) -> true | false, why
-- Followed items (the whole account):
--   Ledger.Follow(itemID, onDone) -> bool, Ledger.Unfollow(itemID) -> bool
--   Ledger.Followed() -> { itemID, ... } oldest first, Ledger.IsFollowed(itemID)
--   Ledger.ItemTotals(itemID, charKey, range, filter) -> { bought, sold, earned, spent, net,
--       busy = true while past entries are still being counted, short = true when some
--       archived entries couldn't be read for them; the next login tries those again }
--       Totals of items don't know zones: a zone filter counts every zone, with anyZone = true.
-- Every item:
--   Ledger.AllItems(charKey, range, filter) -> { { itemID, bought, sold, earned, spent, net }, ... },
--       { earned, spent, net, waiting, bad }     highest net first, from the kept and loaded
--       entries that name an item. The second table has the sum of all rows, how many
--       archived entries of the range aren't loaded, and how many can't be read.
-- The archive:
--   Ledger.Tidy(why)     archives what is over the limit, takes back what fits under it
--   Ledger.ArchiveInfo(charKey, range) -> { kept, archived, loaded, waiting, oldest | nil, bad, works,
--       stuck = true when entries over the limit couldn't be packed and are still kept }
--   Ledger.LoadOlder(charKey, range, count, onDone(loaded, why)) -> bool
--   Ledger.DropLoaded()
--
-- charKey nil: every character on this market (Money, Balance and Edit: you). FirstDay,
-- TotalMoney and Totals also take { market = key }: every character on that one.
-- range: nil = all time, a number of days up to today, or { from = day, to = day }.
-- filter: "all" | "in" | "out" | a source key | { zone = name } ("" = without a zone).
-- Signals: LedgerChanged(charKey) after a booking, an edit, the login check or a reset;
-- FollowChanged(itemID) when an item is followed, counted or let go;
-- ArchiveChanged() when entries went to or came from the archive, or couldn't go there.

local ADDON, ns = ...
if ns.idle then return end

local Ledger, Data, D, Archive = ns.Ledger, ns.Data, ns.D, ns.Archive

local HOLD = 0.5           -- seconds a change waits for its reason
local AH_HOLD = 2          -- the same at the auction house
local FACT_LIFE = 5        -- seconds in which two auction events may tell of the same thing
local QUEST_WINDOW = 2     -- a quest reward explains a change this close in time
local EXPECT_TTL = 10      -- an Expect's usual life
local MAX_EXPECTS = 40
local LOG_MAX = 16         -- events kept for the probe
local BOOK_LOG_MAX = 8     -- bookings kept for the probe
local MAX_DAYS = 3660      -- DayPoints and Series never return more points
local PART = 1000          -- entries in one archived part
local LOAD_COUNT = 5000    -- archived entries LoadOlder brings
local NOTE_MAX = 80        -- characters in a note
local PER_HOUR_FROM = 300  -- seconds of a session before it has gold per hour

-- Seconds a window still counts after it closed. Junk sold one by one can pay
-- out after you walk away from the vendor.
local GRACE = { merchant = 1.5, taxi = 2, trainer = 0.5, loot = 0.5, trade = 1, ah = 0.5 }

---------------------------------------------------------------------------
-- Sources
---------------------------------------------------------------------------

Ledger.SOURCES = {
    { key = "ahSale", label = "Auction sales", dir = "in" },
    { key = "vendorSale", label = "Vendor sales", dir = "in" },
    { key = "loot", label = "Loot", dir = "in" },
    { key = "quest", label = "Quests", dir = "in" },
    { key = "mailPlayer", label = "Mail with players", dir = "both" },
    { key = "mailOwn", label = "Between your characters", dir = "both" },
    { key = "mailOther", label = "Other mail", dir = "in" },
    { key = "ahRefund", label = "Outbid refunds", dir = "in" },
    { key = "trade", label = "Trades", dir = "both" },
    { key = "ahBuy", label = "Auction buys and bids", dir = "out" },
    { key = "ahDeposit", label = "Auction deposits", dir = "out" },
    { key = "ahCancel", label = "Auction cancel fees", dir = "out" },
    { key = "vendorBuy", label = "Vendor buys", dir = "out" },
    { key = "repair", label = "Repairs", dir = "out" },
    { key = "travel", label = "Travel", dir = "out" },
    { key = "training", label = "Training", dir = "out" },
    { key = "postage", label = "Postage", dir = "out" },
    { key = "notSeen", label = "Not seen", dir = "both" },
    { key = "other", label = "Other", dir = "both" },
}

local SOURCE = {}   -- key -> { key, label, dir }
for _, s in ipairs(Ledger.SOURCES) do SOURCE[s.key] = s end

function Ledger.SourceLabel(key)
    local s = key and SOURCE[key]
    return s and s.label or "Other"
end

---------------------------------------------------------------------------
-- This session
---------------------------------------------------------------------------

local lastMoney           -- the last GetMoney() we compared with
local reconciled = false  -- the login check ran, so booking may start
local expects = {}        -- { source, dir, copper, fee, itemID, qty, detail, tag, expiry }
local held = {}           -- changes waiting for a reason: { delta, t, due }
local flushTimer
local quests = {}         -- { money, at, title, used }
local facts = {}          -- auction events: { source, copper, itemID, qty, at, used, from, entry }
local posts = {}          -- posts sent, waiting for their event: { itemID, qty, left, life, at, made }
local repairCost          -- the repair cost last read at this vendor, nil when never
local tradeName
local ctxLog, bookLog = {}, {}
local sessionWant         -- "new" after a login, "keep" after a /reload, nil until the game said
local sessionReady = false -- this character's saved session is the running one
local counting            -- the running count of followed items (see there)
local packFault           -- why packing failed last, for the probe
local WEAK = { __mode = "k" }
local loaded = setmetatable({}, WEAK)     -- archived part -> its entries, while they are on show
local onShow = false      -- the player asked for archived entries and hasn't closed the window
local badParts = setmetatable({}, WEAK)   -- archived part -> why it can't be read
local retryAt = setmetatable({}, WEAK)    -- ledger -> entries it must have before packing is tried again

-- One table per window: { open, openAt, closedAt }.
local ctx = { merchant = {}, taxi = {}, trainer = {}, loot = {}, trade = {}, ah = {} }

-- A plain number, or nil (secret, missing or not a number).
local function num(v)
    if ns.IsSecret(v) or v == nil then return nil end
    return tonumber(v)
end

-- A plain text with something in it, or nil.
local function str(v)
    if ns.IsSecret(v) or type(v) ~= "string" or v == "" then return nil end
    return v
end

local function readMoney()
    local m = num(GetMoney())
    return m and math.floor(m) or nil
end

local function push(list, entry, max)
    list[#list + 1] = entry
    while #list > max do table.remove(list, 1) end
end

local function logContext(name) push(ctxLog, { name = name, at = GetTime() }, LOG_MAX) end

-- "12g 3s 4c", for text the player copies.
local function plainMoney(copper, sign)
    if type(copper) ~= "number" then return "-" end
    local n = math.floor(math.abs(copper) + 0.5)
    local g, s, c = math.floor(n / 10000), math.floor(n / 100) % 100, n % 100
    local out = {}
    if g > 0 then out[#out + 1] = g .. "g" end
    if s > 0 then out[#out + 1] = s .. "s" end
    if c > 0 or #out == 0 then out[#out + 1] = c .. "c" end
    local text = table.concat(out, " ")
    if n > 0 and copper < 0 then return "-" .. text end
    if n > 0 and sign then return "+" .. text end
    return text
end

-- A character's ledger table. create = true fills in the parts we write.
local function ledgerOf(c, create)
    if type(c) ~= "table" then return nil end
    local l = c.ledger
    if type(l) ~= "table" then
        if not create then return nil end
        l = { items = {} }
        -- Nothing in it yet, so there is nothing to count for the followed items.
        for id in pairs(Data.db.followed) do l.items[id] = {} end
        c.ledger = l
    end
    if create then
        if type(l.days) ~= "table" then l.days = {} end
        if type(l.list) ~= "table" then l.list = {} end
    end
    return l
end

-- How zones and items name a source and a direction: "loot", "-repair".
local function wayOf(source, signed)
    return signed > 0 and source or "-" .. source
end

-- -> source, whether it is spending
local function fromWay(way)
    if way:byte(1) == 45 then return way:sub(2), true end
    return way, false
end

-- t[key], made when it isn't a table.
local function sub(t, key)
    local v = t[key]
    if type(v) ~= "table" then
        v = {}
        t[key] = v
    end
    return v
end

-- These three add to a total (a negative number takes away) and leave no empty rows.
-- field: "inn" | "out".
local function addDay(l, day, source, field, copper)
    local d = sub(l.days, day)
    local s = sub(d, source)
    s.inn, s.out = tonumber(s.inn) or 0, tonumber(s.out) or 0
    s[field] = s[field] + copper
    if s.inn == 0 and s.out == 0 then d[source] = nil end
    if next(d) == nil then l.days[day] = nil end
end

local function addZone(l, day, zone, way, copper)
    local zones = sub(sub(l, "zones"), day)
    local ways = sub(zones, zone)
    local v = (tonumber(ways[way]) or 0) + copper
    ways[way] = v ~= 0 and v or nil
    if next(ways) == nil then zones[zone] = nil end
    if next(zones) == nil then l.zones[day] = nil end
end

-- days: a followed item's totals.
local function addItem(days, day, way, qty, copper)
    local ways = sub(days, day)
    local r = sub(ways, way)
    r.q, r.c = (tonumber(r.q) or 0) + qty, (tonumber(r.c) or 0) + copper
    if r.q == 0 and r.c == 0 then ways[way] = nil end
    if next(ways) == nil then days[day] = nil end
end

-- The totals of a followed item, or nil while its past entries aren't counted.
local function itemDays(l, itemID)
    local days = type(l.items) == "table" and l.items[itemID]
    return type(days) == "table" and days or nil
end

-- A single piece of gear is saved without a quantity.
local function qtyOf(entry)
    return tonumber(entry.q) or 1
end

-- Takes one entry into its item's totals, or out of them (sign -1).
local function countEntry(l, entry, sign)
    local days = entry.i and itemDays(l, entry.i)
    if not days then return end
    addItem(days, Data.Day(entry.t), wayOf(entry.s, entry.c), sign * qtyOf(entry), sign * math.abs(entry.c))
end

-- Every day's income less its spending.
local function netAll(l)
    local net = 0
    if type(l) ~= "table" or type(l.days) ~= "table" then return net end
    for _, d in pairs(l.days) do
        if type(d) == "table" then
            for _, s in pairs(d) do
                if type(s) == "table" then
                    net = net + (tonumber(s.inn) or 0) - (tonumber(s.out) or 0)
                end
            end
        end
    end
    return net
end

local function heldNet()
    local n = 0
    for _, h in ipairs(held) do n = n + h.delta end
    return n
end

-- The characters to read: one, or every one on this market or the one of { market = key }.
-- -> { { key, c }, ... }; c is nil for me before my first booking.
local function charList(charKey)
    local db = Data.db
    if not db then return {} end
    local market = type(charKey) == "table" and charKey.market or nil
    if charKey and not market then return { { key = charKey, c = db.chars[charKey] } } end
    local out = {}
    for _, e in ipairs(Data.CharsOnMarket(market)) do out[#out + 1] = { key = e.charKey, c = e.c } end
    return out
end

local function charName(key, c)
    if type(c) == "table" and type(c.name) == "string" then return c.name end
    return tostring(key or "?"):match("^([^%-]+)") or tostring(key)
end

---------------------------------------------------------------------------
-- Booking
---------------------------------------------------------------------------

function Ledger.IsTracking()
    if not reconciled or not Data.CanWrite() or ns.Opt("ledger.on") == false then return false end
    local l = ledgerOf(Data.Char(false), false)
    return l ~= nil and type(l.start) == "table"
end

---------------------------------------------------------------------------
-- The session: from one login to the next, over every /reload. Kept in
-- chars[me].session = { t = start, inn, out, seen }.
---------------------------------------------------------------------------

-- Starts a session or carries on with the saved one. Waits until the game said
-- whether this is a login or a /reload.
local function settleSession()
    if not sessionWant or not Data.CanWrite() then return end
    local c, now = Data.Char(true), time()
    local s = c.session
    if sessionWant == "new" or type(s) ~= "table" or not tonumber(s.t) or s.t > now then
        s = { t = now, inn = 0, out = 0 }
        c.session = s
    end
    s.seen = now
    sessionWant, sessionReady = "keep", true
end

-- Gold that changed while Coffers was off, or went between your own characters, isn't made or lost now.
local function addToSession(source, signed)
    if not sessionReady or source == "notSeen" or source == "mailOwn" then return end
    local s = Data.Char(true).session
    if type(s) ~= "table" then return end
    local field = signed > 0 and "inn" or "out"
    s[field] = (tonumber(s[field]) or 0) + math.abs(signed)
    s.seen = time()
end

-- Books one signed amount to a source. info: { detail, itemID, qty } | nil.
-- -> the entry, or nil when nothing was booked.
local function book(source, signed, info)
    signed = math.floor(signed)
    if signed == 0 or not SOURCE[source] or not Ledger.IsTracking() then return nil end
    local l = ledgerOf(Data.Char(true), true)
    local wall = time()
    local day = Data.Day(wall)
    addDay(l, day, source, signed > 0 and "inn" or "out", math.abs(signed))
    -- Gold that moved unseen has no known place.
    local zone = source ~= "notSeen" and str(GetRealZoneText()) or nil
    if zone then addZone(l, day, zone, wayOf(source, signed), math.abs(signed)) end
    local entry = {
        t = wall, s = source, c = signed, z = zone,
        d = info and str(info.detail) or nil, i = info and num(info.itemID) or nil, q = info and num(info.qty) or nil,
    }
    l.list[#l.list + 1] = entry
    countEntry(l, entry, 1)
    addToSession(source, signed)
    if #l.list >= Data.LedgerKeep() + PART and #l.list >= (retryAt[l] or 0) then Ledger.Tidy() end
    push(bookLog, entry, BOOK_LOG_MAX)
    ns.Fire("LedgerChanged", Data.CharKey())
    return entry
end

-- Books what classify or takeExpects found: { { source, amount, info, fact }, ... }.
local function bookParts(parts)
    for _, p in ipairs(parts) do
        local entry = book(p.source, p.amount, p.info)
        if p.fact then p.fact.entry = entry end
    end
end

---------------------------------------------------------------------------
-- Expect: "gold is about to move for this reason"
---------------------------------------------------------------------------

local function dirMatches(want, delta)
    if want == "both" then return true end
    return want == (delta > 0 and "in" or "out")
end

local function pruneExpects()
    local now = GetTime()
    for i = #expects, 1, -1 do
        if expects[i].expiry <= now then table.remove(expects, i) end
    end
end

-- An Expect booked in full. Its fee (postage) goes to its own source.
local function partsOf(ex, delta)
    if ex.fee and ex.copper then
        local sign = delta < 0 and -1 or 1
        return {
            { source = ex.source, amount = sign * (ex.copper - ex.fee), info = ex },
            { source = "postage", amount = sign * ex.fee, info = { detail = ex.detail } },
        }
    end
    return { { source = ex.source, amount = delta, info = ex } }
end

-- Takes the Expects that explain `delta` -> parts, or nil. In order: one of
-- exactly that size; a letter's gold or its postage paid by itself; several in a
-- row that add up to it (letters taken quickly can arrive as one change); one of
-- unknown size. One whose size doesn't fit is left to run out.
local function takeExpects(delta)
    pruneExpects()
    local size = math.abs(delta)
    local fits = {}
    for i, ex in ipairs(expects) do
        if dirMatches(ex.dir, delta) then
            if ex.copper == size then return partsOf(table.remove(expects, i), delta) end
            fits[#fits + 1] = ex
        end
    end
    for _, ex in ipairs(fits) do
        if ex.fee and size == ex.fee then
            ex.copper, ex.fee = ex.copper - ex.fee, nil
            return { { source = "postage", amount = delta, info = { detail = ex.detail } } }
        elseif ex.fee and size == ex.copper - ex.fee then
            local source = ex.source
            ex.source, ex.copper, ex.fee = "postage", ex.fee, nil
            return { { source = source, amount = delta, info = { detail = ex.detail } } }
        end
    end
    for first = 1, #fits do
        local sum = 0
        for last = first, #fits do
            if not fits[last].copper then break end
            sum = sum + fits[last].copper
            if sum > size then break end
            if sum == size then
                local parts, gone = {}, {}
                for k = first, last do
                    gone[fits[k]] = true
                    local sign = delta < 0 and -1 or 1
                    for _, p in ipairs(partsOf(fits[k], sign * fits[k].copper)) do parts[#parts + 1] = p end
                end
                for i = #expects, 1, -1 do
                    if gone[expects[i]] then table.remove(expects, i) end
                end
                return parts
            end
        end
    end
    for i, ex in ipairs(expects) do
        if ex.copper == nil and dirMatches(ex.dir, delta) then return partsOf(table.remove(expects, i), delta) end
    end
    return nil
end

local scheduleFlush   -- set below

-- source: a key of Ledger.SOURCES. info: copper (the size, unsigned, when known),
-- fee (the part of it that is postage), dir ("in" | "out", for a source that goes
-- both ways), itemID, qty, detail, ttl (seconds), tag (for Ledger.Retime).
function Ledger.Expect(source, info)
    if type(source) ~= "string" or not SOURCE[source] or not Ledger.IsTracking() then return end
    if type(info) ~= "table" then info = {} end
    local copper, fee = num(info.copper), num(info.fee)
    if copper then copper = math.floor(math.abs(copper)) end
    if copper == 0 then return end   -- nothing will move
    if not (copper and fee and fee > 0 and fee < copper) then fee = nil end
    local dir = (info.dir == "in" or info.dir == "out") and info.dir or SOURCE[source].dir
    local ttl = math.max(0.5, math.min(300, num(info.ttl) or EXPECT_TTL))
    local ex = {
        source = source, dir = dir, copper = copper, fee = fee, itemID = num(info.itemID), qty = num(info.qty),
        detail = str(info.detail), tag = info.tag, expiry = GetTime() + ttl,
    }
    -- A change that came first and is still waiting: this explains it.
    for i, h in ipairs(held) do
        if dirMatches(dir, h.delta) and (not copper or copper == math.abs(h.delta)) then
            table.remove(held, i)
            bookParts(partsOf(ex, h.delta))
            return scheduleFlush()
        end
    end
    push(expects, ex, MAX_EXPECTS)
end

-- Moves the end of the Expects with this tag to ttl seconds from now, or drops
-- them (ttl 0). -> true if there was one.
function Ledger.Retime(tag, ttl)
    if tag == nil then return false end
    pruneExpects()
    ttl = num(ttl) or 0
    local found = false
    for i = #expects, 1, -1 do
        if expects[i].tag == tag then
            found = true
            if ttl <= 0 then
                table.remove(expects, i)
            else
                expects[i].expiry = GetTime() + math.min(300, ttl)
            end
        end
    end
    return found
end

---------------------------------------------------------------------------
-- Open windows, quests, repairs, auction events
---------------------------------------------------------------------------

local function ctxOpen(name)
    local c = ctx[name]
    c.open, c.openAt, c.closedAt = true, GetTime(), nil
    logContext(name .. " open")
end

local function ctxClose(name)
    local c = ctx[name]
    if not c.open then return end
    c.open, c.closedAt = false, GetTime()
    logContext(name .. " closed")
end

-- Whether a change at time t happened in this window: open then, opened just
-- after, or closed less than its grace before.
local function active(name, t)
    local c = ctx[name]
    if not c.openAt or c.openAt > t + HOLD then return false end
    if c.open then return true end
    return c.closedAt ~= nil and t <= c.closedAt + GRACE[name]
end

local function readRepairCost()
    if type(GetRepairAllCost) ~= "function" then return nil end
    local ok, cost = pcall(GetRepairAllCost)
    cost = ok and num(cost) or nil
    return cost and math.floor(cost) or nil
end

-- One item repaired with the repair cursor: the cost of the rest dropped by about
-- what was paid.
local function isRepair(amount)
    local before, now = repairCost, readRepairCost()
    if now then repairCost = now end
    if not before or not now or now >= before then return false end
    return math.abs(before - now - amount) <= math.max(1, math.floor(amount * 0.01))
end

-- The quest reward that explains a gain: one of the same size, else (unless
-- exactOnly) the nearest in time, since at level 60 a quest's experience is paid
-- in gold on top. UNVERIFIED (T29)
local function findQuest(delta, t, exactOnly)
    if delta <= 0 then return nil end
    local best, bestGap
    for _, q in ipairs(quests) do
        local gap = math.abs(q.at - t)
        if not q.used and gap <= QUEST_WINDOW then
            if q.money == delta then return q end
            if not bestGap or gap < bestGap then best, bestGap = q, gap end
        end
    end
    return not exactOnly and best or nil
end

-- The auction event that explains spending at time t: one of that size, else one
-- of unknown size, else (loose) any.
local function findFact(delta, t, loose)
    if delta >= 0 or not active("ah", t) then return nil end
    local unsized, other
    for _, f in ipairs(facts) do
        if not f.used and math.abs(f.at - t) <= AH_HOLD then
            if f.copper == -delta then return f end
            if f.copper == nil then unsized = unsized or f else other = other or f end
        end
    end
    return unsized or loose and other or nil
end

-- What one waiting change was for -> parts.
local function classify(h)
    local delta, t = h.delta, h.t
    local out = delta < 0
    local parts = takeExpects(delta)
    if parts then return parts end
    local function one(source, info, fact)
        return { { source = source, amount = delta, info = info, fact = fact } }
    end
    if active("merchant", t) then
        if not out then return one("vendorSale") end
        return one(isRepair(-delta) and "repair" or "vendorBuy")
    end
    if out and active("taxi", t) then return one("travel") end
    if out and active("trainer", t) then return one("training") end
    local q = findQuest(delta, t)
    if q then
        q.used = true
        return one("quest", { detail = q.title })
    end
    if not out and active("loot", t) then return one("loot") end
    if active("trade", t) then return one("trade", { detail = tradeName }) end
    local f = findFact(delta, t, true)
    if f then
        f.used = true
        return one(f.source, f, f)
    end
    if not out and ns.Mail.IsOpen and ns.Mail.IsOpen() then return one("mailOther") end
    return one("other")
end

local function bookHeld(i)
    bookParts(classify(table.remove(held, i)))
end

-- Books the waiting changes whose time is up (force: all of them).
local function flush(force)
    local now = GetTime()
    local i = 1
    while i <= #held do
        if force or held[i].due <= now + 0.01 then bookHeld(i) else i = i + 1 end
    end
    scheduleFlush()
end

scheduleFlush = function()
    if flushTimer then
        flushTimer:Cancel()
        flushTimer = nil
    end
    local soon
    for _, h in ipairs(held) do
        if not soon or h.due < soon then soon = h.due end
    end
    if not soon then return end
    flushTimer = ns.NewTimer(math.max(0.01, soon - GetTime()), function()
        flushTimer = nil
        flush(false)
    end, "ledger flush")
end

-- A quest or auction event came: the changes it explains needn't wait longer.
local function bookDecided()
    local i, any = 1, false
    while i <= #held do
        local h = held[i]
        if findQuest(h.delta, h.t, true) or findFact(h.delta, h.t) then
            bookHeld(i)
            any = true
        else
            i = i + 1
        end
    end
    if any then scheduleFlush() end
end

local BID = "bid added"

-- One purchase or post shows in several events, in no known order. `origin` names
-- the event: a second origin within a few seconds adds what it knows to the first
-- (also to an entry already booked), the same origin again is a new purchase. A bid
-- says nothing of its item, so it is never taken for part of a purchase.
local function auctionFact(source, origin, info)
    logContext(origin)
    info = info or {}
    local now = GetTime()
    for _, f in ipairs(facts) do
        if f.source == source and not f.from[origin] and not f.from[BID] and origin ~= BID and now - f.at <= FACT_LIFE
                and (f.itemID == nil or info.itemID == nil or f.itemID == info.itemID) then
            f.from[origin] = true
            f.itemID, f.qty, f.copper = f.itemID or info.itemID, f.qty or info.qty, f.copper or info.copper
            local e = f.entry
            if e and (e.i == nil and f.itemID or e.q == nil and f.qty) then
                local l = ledgerOf(Data.Char(false), false)
                if l then countEntry(l, e, -1) end
                e.i, e.q = e.i or f.itemID, e.q or f.qty
                if l then countEntry(l, e, 1) end
                ns.Fire("LedgerChanged", Data.CharKey())
            end
            return bookDecided()
        end
    end
    push(facts, { source = source, from = { [origin] = true }, at = now,
        copper = info.copper, itemID = info.itemID, qty = info.qty }, 12)
    bookDecided()
end

---------------------------------------------------------------------------
-- The login check
---------------------------------------------------------------------------

local function reconcile(why)
    if reconciled or not Data.CanWrite() then return end
    local m = readMoney()
    if not m then return end
    local c = Data.Char(true)
    lastMoney = m
    c.money, c.moneyAt = m, time()
    if ns.Opt("ledger.on") == false then return end
    local l = ledgerOf(c, true)
    reconciled = true
    settleSession()
    if type(l.start) ~= "table" then
        -- Tracking starts here. Days from before (a copied ledger) still add up.
        l.start = { t = time(), money = m - netAll(l) }
    end
    local gap = m - ((num(l.start.money) or 0) + netAll(l))
    logContext("login check")
    if gap == 0 or not book("notSeen", gap, { detail = why or "While you were away" }) then
        ns.Fire("LedgerChanged", Data.CharKey())
    end
end

-- Forgets what is waiting and starts over from the gold on hand.
local function restart(why)
    held, expects, facts, posts, quests = {}, {}, {}, {}, {}
    scheduleFlush()
    -- After a time without tracking, or with its totals gone, the session starts over.
    if not reconciled or not Data.CanWrite() or type(Data.Char(true).session) ~= "table" then
        sessionWant = sessionWant and "new"
    end
    reconciled = false
    reconcile(why)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

ns.On("PLAYER_MONEY", function()
    local m = readMoney()
    if not m then return end          -- secret or missing: never booked
    if not reconciled then return reconcile() end
    local delta = m - (lastMoney or m)
    lastMoney = m
    if delta == 0 then return end
    logContext(string.format("PLAYER_MONEY %+d", delta))
    if Data.CanWrite() then
        local c = Data.Char(true)
        c.money, c.moneyAt = m, time()
    end
    if not Ledger.IsTracking() then return end
    local parts = takeExpects(delta)
    if parts then return bookParts(parts) end
    local now = GetTime()
    held[#held + 1] = { delta = delta, t = now, due = now + (delta < 0 and active("ah", now) and AH_HOLD or HOLD) }
    if findFact(delta, now) then bookDecided() end
    scheduleFlush()
end, "ledger money")

-- Comes with every loading screen; only the first after a login or a /reload says so.
ns.On("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
    if isLogin or isReload then
        sessionWant = isLogin and "new" or "keep"
    elseif not sessionWant then
        sessionWant = "keep"
    else
        return
    end
    if reconciled then settleSession() end
end, "ledger session")

ns.Listen("PlayerReady", function() reconcile() end, "ledger login")
ns.Listen("MarketChanged", function() reconcile() end, "ledger login")
ns.On("PLAYER_LOGOUT", function() flush(true) end, "ledger logout")

ns.Listen("DataReset", function(what)
    if what == "gold" then restart() end
end, "ledger reset")

ns.Listen("SettingsChanged", function(path)
    if path ~= "ledger" and path ~= "ledger.on" then return end
    restart("While tracking was off")
end, "ledger setting")

ns.On("MERCHANT_SHOW", function()
    ctxOpen("merchant")
    repairCost = readRepairCost()
end, "ledger merchant")
ns.On("MERCHANT_CLOSED", function()
    ctxClose("merchant")
    -- Kept while a change may still be waiting for it.
    ns.After(GRACE.merchant + HOLD, function()
        if not ctx.merchant.open then repairCost = nil end
    end, "ledger merchant")
end, "ledger merchant")

-- Everything repaired at once, by the game's button, DaylightUI's window or its
-- automatic repair, which can run before our MERCHANT_SHOW. The guild's gold isn't
-- yours, so that books nothing. UNVERIFIED (Trepair): that the cost still reads as
-- before right after the call; the cost read when the vendor opened stands in.
if type(RepairAllItems) == "function" then
    ns.HookSecure(nil, "RepairAllItems", function(guild)
        local now = readRepairCost()
        local cost = now and now > 0 and now or repairCost
        ns.After(1, function()
            if ctx.merchant.open then repairCost = readRepairCost() end
        end, "ledger repair")
        if guild or cost == 0 then return end
        Ledger.Expect("repair", { copper = cost, ttl = cost and 5 or 1.5 })
    end, "ledger repair")
end

ns.On("TAXIMAP_OPENED", function() ctxOpen("taxi") end, "ledger taxi")
ns.On("TAXIMAP_CLOSED", function() ctxClose("taxi") end, "ledger taxi")
ns.On("TRAINER_SHOW", function() ctxOpen("trainer") end, "ledger trainer")
ns.On("TRAINER_CLOSED", function() ctxClose("trainer") end, "ledger trainer")

-- Only that the loot window is open; what is in it is never read.
ns.On("LOOT_OPENED", function() ctxOpen("loot") end, "ledger loot")
ns.On("LOOT_CLOSED", function() ctxClose("loot") end, "ledger loot")

ns.On("TRADE_SHOW", function()
    ctxOpen("trade")
    tradeName = str((UnitName("NPC")))
end, "ledger trade")
ns.On("TRADE_CLOSED", function() ctxClose("trade") end, "ledger trade")

ns.On("QUEST_TURNED_IN", function(_, questID, _, moneyReward)
    local id = num(questID)
    push(quests, {
        money = math.floor(num(moneyReward) or 0), at = GetTime(),
        title = id and str(C_QuestLog.GetTitleForQuestID(id)) or nil,
    }, 10)
    logContext("quest turned in")
    bookDecided()
end, "ledger quest")

---------------------------------------------------------------------------
-- The auction house. The calls are hooked for what they know, the events say that
-- they went through.
---------------------------------------------------------------------------

ns.On("AUCTION_HOUSE_SHOW", function() ctxOpen("ah") end, "ledger auction house")
ns.On("AUCTION_HOUSE_CLOSED", function()
    ctxClose("ah")
    posts = {}
end, "ledger auction house")

local function hookAuction(method, fn, where)
    if type(C_AuctionHouse) == "table" and type(C_AuctionHouse[method]) == "function" then
        ns.HookSecure(C_AuctionHouse, method, fn, where)
    end
end

-- Gear posted several at once makes an auction for each one, other items make one
-- for all. The game takes one post at a time, so one that made no auction by the next
-- call never went up (refused, or asked to confirm and dropped): the new one, or its
-- own confirm, takes its place.
local function posted(single)
    return function(item, _, qty)
        qty = num(qty) or 1
        local ok, itemID = pcall(C_Item.GetItemID, item)
        itemID = ok and num(itemID) or nil
        local last = posts[#posts]
        if last and not last.made then table.remove(posts) end
        push(posts, { itemID = itemID, qty = single and 1 or qty, left = single and qty or 1,
            life = 10 + (single and qty or 0), at = GetTime() }, 10)
    end
end
hookAuction("PostItem", posted(true), "ledger post")
hookAuction("PostCommodity", posted(false), "ledger post")
hookAuction("ConfirmPostItem", posted(true), "ledger post")
hookAuction("ConfirmPostCommodity", posted(false), "ledger post")
ns.On("AUCTION_HOUSE_POST_ERROR", function() table.remove(posts) end, "ledger post")
-- The rest of several pieces won't come.
ns.On("AUCTION_MULTISELL_FAILURE", function() table.remove(posts) end, "ledger post")

ns.On("AUCTION_HOUSE_AUCTION_CREATED", function()
    local now = GetTime()
    while posts[1] and now - posts[1].at > posts[1].life do table.remove(posts, 1) end
    local p = posts[1]
    if p then
        p.left, p.made = p.left - 1, true
        if p.left <= 0 then table.remove(posts, 1) end
    end
    auctionFact("ahDeposit", "auction created", p and { itemID = p.itemID, qty = p.qty })
end, "ledger post")

-- The game also says AUCTION_CANCELED when one of yours sells, so the cancel
-- itself is what counts.
hookAuction("CancelAuction", function(auctionID)
    local ok, cost = pcall(C_AuctionHouse.GetCancelCost, auctionID)
    cost = ok and num(cost) or nil
    if cost == 0 then return end
    local itemID, qty
    if type(ns.Auctions.Find) == "function" then itemID, qty = ns.Auctions.Find(num(auctionID)) end
    if cost then
        Ledger.Expect("ahCancel", { copper = cost, itemID = itemID, qty = qty })
    else
        auctionFact("ahCancel", "cancel", { itemID = itemID, qty = qty })
    end
end, "ledger cancel")

D.OnBought(function(itemID, qty, copper)
    auctionFact("ahBuy", "bought", { itemID = itemID, qty = qty, copper = copper })
end, "ledger purchase")
ns.On("COMMODITY_PURCHASED", function(_, itemID, qty)
    auctionFact("ahBuy", "commodity purchased", { itemID = num(itemID), qty = num(qty) })
end, "ledger purchase")
ns.On("ITEM_PURCHASED", function(_, itemID)
    auctionFact("ahBuy", "item purchased", { itemID = num(itemID) })
end, "ledger purchase")
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function()
    auctionFact("ahBuy", "purchase completed")
end, "ledger purchase")
-- UNVERIFIED (T29): that this fires for your own bid.
ns.On("BID_ADDED", function() auctionFact("ahBuy", BID) end, "ledger bid")

---------------------------------------------------------------------------
-- Reading (never writes)
---------------------------------------------------------------------------

-- Gold on hand: live for you, the saved amount for others. nil when unknown.
function Ledger.Money(charKey)
    if charKey == nil or charKey == Data.CharKey() then return readMoney() end
    local c = Data.db and Data.db.chars[charKey]
    return type(c) == "table" and num(c.money) or nil
end

function Ledger.TotalMoney(charKey)
    local total = 0
    for _, e in ipairs(charList(charKey)) do total = total + (Ledger.Money(e.key) or 0) end
    return total
end

-- What the auctions still up ask in all, from the saved lists.
function Ledger.OnMarket(charKey)
    local total, now = 0, time()
    for _, e in ipairs(charList(charKey)) do
        local a = type(e.c) == "table" and e.c.auctions
        for _, r in ipairs(type(a) == "table" and type(a.list) == "table" and a.list or {}) do
            if type(r) == "table" and r.status == "active" and not (tonumber(r.endsAt) and r.endsAt <= now) then
                total = total + (tonumber(r.buyout) or 0) * (tonumber(r.qty) or 0)
            end
        end
    end
    return math.floor(total)
end

-- A saved day as it counts now: one a day ahead (see Data.lua) is today.
local function dayOf(day, today)
    day = tonumber(day)
    return day == today + 1 and today or day
end

function Ledger.Span(range)
    local today = Data.Day()
    if type(range) == "table" then
        return tonumber(range.from), math.min(tonumber(range.to) or today, today)
    end
    local days = tonumber(range)
    if not days or days <= 0 then return nil, today end
    return today - math.floor(days) + 1, today
end

-- The zone a filter asks for, or nil.
local function zoneOf(filter)
    return type(filter) == "table" and type(filter.zone) == "string" and filter.zone or nil
end

-- What of an amount passes the filter; its zone was looked at before.
local function sieve(filter, source, inn, out)
    if filter == nil or filter == "all" or type(filter) == "table" then return inn, out end
    if filter == "in" then return inn, 0 end
    if filter == "out" then return 0, out end
    if filter == source then return inn, out end
    return 0, 0
end

-- The source that doesn't count: gold that went from one of the characters read to another.
-- nil when it does, for one character or when the filter asks for it.
local function sourceLeftOut(charKey, filter)
    if type(charKey) == "string" or filter == "mailOwn" then return nil end
    return "mailOwn"
end

-- fn(day, zone, source, inn, out) for each amount recorded with a zone that passes.
-- without: a source to leave out, or nil.
local function eachZone(l, from, to, filter, without, fn)
    if type(l.zones) ~= "table" then return end
    local today, only = Data.Day(), zoneOf(filter)
    for saved, zones in pairs(l.zones) do
        local day = dayOf(saved, today)
        if day and type(zones) == "table" and (not from or day >= from) and day <= to then
            for zone, ways in pairs(zones) do
                if type(ways) == "table" and (not only or only == zone) then
                    for w, copper in pairs(ways) do
                        local source, isOut = fromWay(w)
                        copper = tonumber(copper) or 0
                        local inn, out = sieve(filter, source, isOut and 0 or copper, isOut and copper or 0)
                        if source ~= without and (inn ~= 0 or out ~= 0) then fn(day, zone, source, inn, out) end
                    end
                end
            end
        end
    end
end

-- fn(day, source, inn, out) for each amount of the days from..to that passes.
local function eachAmount(l, from, to, filter, without, fn)
    local zone = zoneOf(filter)
    if zone and zone ~= "" then
        return eachZone(l, from, to, filter, without, function(day, _, source, inn, out) fn(day, source, inn, out) end)
    end
    if type(l.days) ~= "table" then return end
    local today = Data.Day()
    for saved, d in pairs(l.days) do
        local day = dayOf(saved, today)
        if day and type(d) == "table" and (not from or day >= from) and day <= to then
            -- Without a zone: the day less what its zones have.
            local zoned
            if zone and type(l.zones) == "table" and type(l.zones[saved]) == "table" then
                zoned = {}
                for _, ways in pairs(l.zones[saved]) do
                    for w, copper in pairs(type(ways) == "table" and ways or {}) do
                        zoned[w] = (zoned[w] or 0) + (tonumber(copper) or 0)
                    end
                end
            end
            for source, s in pairs(d) do
                if type(s) == "table" and source ~= without then
                    local inn, out = tonumber(s.inn) or 0, tonumber(s.out) or 0
                    if zoned then
                        inn = math.max(0, inn - (zoned[wayOf(source, 1)] or 0))
                        out = math.max(0, out - (zoned[wayOf(source, -1)] or 0))
                    end
                    inn, out = sieve(filter, source, inn, out)
                    if inn ~= 0 or out ~= 0 then fn(day, source, inn, out) end
                end
            end
        end
    end
end

-- Adds to t[key] = { inn, out }.
local function tallyUp(t, key, inn, out)
    local b = t[key]
    if not b then
        b = { inn = 0, out = 0 }
        t[key] = b
    end
    b.inn, b.out = b.inn + inn, b.out + out
end

local function netOf(b) return b and b.inn - b.out or 0 end

function Ledger.Totals(charKey, range, filter)
    local from, to = Ledger.Span(range)
    local without = sourceLeftOut(charKey, filter)
    local res = { inn = 0, out = 0, net = 0, bySource = {}, byZone = {} }
    local zoneInn, zoneOut = 0, 0
    for _, e in ipairs(charList(charKey)) do
        local l = ledgerOf(e.c, false)
        if l then
            eachAmount(l, from, to, filter, without, function(_, source, inn, out)
                tallyUp(res.bySource, source, inn, out)
                res.inn, res.out = res.inn + inn, res.out + out
            end)
            if zoneOf(filter) ~= "" then
                eachZone(l, from, to, filter, without, function(_, zone, _, inn, out)
                    tallyUp(res.byZone, zone, inn, out)
                    zoneInn, zoneOut = zoneInn + inn, zoneOut + out
                end)
            end
        end
    end
    local inn, out = math.max(0, res.inn - zoneInn), math.max(0, res.out - zoneOut)
    if inn ~= 0 or out ~= 0 then res.byZone[""] = { inn = inn, out = out } end
    res.net = res.inn - res.out
    res.notSeen, res.own = netOf(res.bySource.notSeen), netOf(res.bySource.mailOwn)
    return res
end

-- The earliest day any of the characters has data for (start or entries).
local function earliestDay(list)
    local first
    local today = Data.Day()
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        if l then
            if type(l.start) == "table" and tonumber(l.start.t) then
                local d = Data.Day(l.start.t)
                if not first or d < first then first = d end
            end
            if type(l.days) == "table" then
                for day in pairs(l.days) do
                    day = dayOf(day, today)
                    if day and (not first or day < first) then first = day end
                end
            end
        end
    end
    return first
end

function Ledger.FirstDay(charKey)
    return earliestDay(charList(charKey))
end

-- The first and last day to give points for.
local function pointDays(list, range)
    local from, to = Ledger.Span(range)
    from = from or earliestDay(list) or to
    return math.max(from, to - MAX_DAYS + 1), to
end

function Ledger.DayPoints(charKey, range, filter)
    local list = charList(charKey)
    local from, to = pointDays(list, range)
    local map, without = {}, sourceLeftOut(charKey, filter)
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        if l then
            eachAmount(l, from, to, filter, without, function(day, _, inn, out) tallyUp(map, day, inn, out) end)
        end
    end
    local out = {}
    for day = from, to do
        local m = map[day]
        local inn, o = m and m.inn or 0, m and m.out or 0
        out[#out + 1] = { x = day, inn = inn, out = o, net = inn - o }
    end
    return out
end

function Ledger.Series(charKey, range)
    local list = charList(charKey)
    local today = Data.Day()
    local from, to = pointDays(list, range)
    -- Each character's end-of-day balance, worked back from its money now. Before a
    -- character's own first day it stands at what it started with, so one that joined
    -- later doesn't look like gold earned.
    local perChar, first = {}, math.huge
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        local money = Ledger.Money(e.key)
        if l and type(l.start) == "table" and tonumber(l.start.t) and money then
            local startDay = Data.Day(l.start.t)
            local nets = {}
            if type(l.days) == "table" then
                for day, d in pairs(l.days) do
                    day = dayOf(day, today)
                    if day and type(d) == "table" then
                        local n = nets[day] or 0
                        for _, s in pairs(d) do
                            if type(s) == "table" then
                                n = n + (tonumber(s.inn) or 0) - (tonumber(s.out) or 0)
                            end
                        end
                        nets[day] = n
                    end
                end
            end
            -- Changes after today (a clock change) count as today's.
            for day, n in pairs(nets) do
                if day > today then money = money - n end
            end
            local bal, b = {}, money
            for day = today, from, -1 do
                bal[day] = b
                b = b - (nets[day] or 0)
            end
            perChar[#perChar + 1] = bal
            first = math.min(first, startDay)
        end
    end
    local out = {}
    for day = from, to do
        local sum
        if day >= first then
            sum = 0
            for _, bal in ipairs(perChar) do sum = sum + bal[day] end
        end
        out[#out + 1] = { x = day, gold = sum }
    end
    return out
end

-- The first and last day of the day, week (Monday first) or month a day is in.
local function periodOf(day, unit)
    if unit == "week" then
        local monday = math.floor((day + 3) / 7) * 7 - 3   -- day 0 was a Thursday
        return monday, monday + 6
    elseif unit == "month" then
        local first = day - date("!*t", day * 86400).day + 1
        local after = first + 31                           -- always in the next month
        return first, after - date("!*t", after * 86400).day
    end
    return day, day
end

function Ledger.Periods(charKey, range, filter, unit)
    local list = charList(charKey)
    local from, to = Ledger.Span(range)
    local first = from or earliestDay(list)
    local byStart, starts, startOf, endOf = {}, {}, {}, {}
    local without = sourceLeftOut(charKey, filter)
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        if l then
            eachAmount(l, from, to, filter, without, function(day, source, inn, out)
                if not startOf[day] then startOf[day], endOf[day] = periodOf(day, unit) end
                local start = startOf[day]
                local p = byStart[start]
                if not p then
                    p = { from = math.max(start, first or start), to = math.min(endOf[day], to), inn = 0, out = 0, sources = {} }
                    byStart[start] = p
                    starts[#starts + 1] = start
                end
                p.inn, p.out = p.inn + inn, p.out + out
                tallyUp(p.sources, source, inn, out)
            end)
        end
    end
    table.sort(starts, function(a, b) return a > b end)
    local res = {}
    for i, start in ipairs(starts) do
        local p = byStart[start]
        p.net = p.inn - p.out
        local best = 0
        local function offer(source, value)
            if math.abs(value) > best then best, p.top, p.topValue = math.abs(value), source, value end
        end
        for _, s in ipairs(Ledger.SOURCES) do
            local b = p.sources[s.key]
            if b then
                offer(s.key, b.inn)
                offer(s.key, -b.out)
            end
        end
        for source, b in pairs(p.sources) do
            if not SOURCE[source] then
                offer(source, b.inn)
                offer(source, -b.out)
            end
        end
        p.sources = nil
        res[i] = p
    end
    return res
end

function Ledger.PerChar(range, filter)
    local from, to = Ledger.Span(range)
    local out = {}
    for _, e in ipairs(Data.CharsOnMarket()) do
        local row = { charKey = e.charKey, name = e.name, class = e.class, isMe = e.isMe, gold = Ledger.Money(e.charKey),
            inn = 0, out = 0, lastSeen = e.c and num(e.c.lastSeen) or nil }
        local l = ledgerOf(e.c, false)
        if l then
            eachAmount(l, from, to, filter, nil, function(_, _, inn, spent)
                row.inn, row.out = row.inn + inn, row.out + spent
            end)
        end
        row.net = row.inn - row.out
        out[#out + 1] = row
    end
    return out
end

function Ledger.Before(charKey, range, filter)
    local from, to = Ledger.Span(range)
    if not from or to < from then return nil end
    local days = to - from + 1
    local first = Ledger.FirstDay(charKey)
    if not first or first > from - days then return nil end
    local res = Ledger.Totals(charKey, { from = from - days, to = from - 1 }, filter)
    res.from, res.to = from - days, from - 1
    return res
end

function Ledger.Session()
    if not sessionReady or not Ledger.IsTracking() then return nil end
    local s = Data.Char(false).session
    if type(s) ~= "table" or not tonumber(s.t) then return nil end
    local inn, out = tonumber(s.inn) or 0, tonumber(s.out) or 0
    local seconds = math.max(0, time() - s.t)
    return {
        t = s.t, seconds = seconds, inn = inn, out = out, net = inn - out,
        perHour = seconds >= PER_HOUR_FROM and math.floor((inn - out) / seconds * 3600 + 0.5) or nil,
    }
end

---------------------------------------------------------------------------
-- Reading entries
---------------------------------------------------------------------------

local function matches(entry, filter)
    if filter == nil or filter == "all" then return true end
    local c = tonumber(entry.c) or 0
    if filter == "in" then return c > 0 end
    if filter == "out" then return c < 0 end
    local zone = zoneOf(filter)
    if zone then return (entry.z or "") == zone end
    return entry.s == filter
end

-- Whether a time lies in the days from..to. Most times are far enough from both
-- ends to tell without working out their day.
local function timeCheck(range)
    local from, to = Ledger.Span(range)
    if type(range) ~= "table" or to >= Data.Day() then to = nil end
    local early, late = from and (from + 2) * 86400, to and (to - 2) * 86400
    return function(t)
        if from and t < early and (t < early - 4 * 86400 or Data.Day(t) < from) then return false end
        if to and t > late and (t > late + 5 * 86400 or Data.Day(t) > to) then return false end
        return true
    end
end

local function fillRow(x, e, key, archived)
    x.t, x.source, x.copper, x.detail = tonumber(e.t) or 0, e.s, tonumber(e.c) or 0, e.d
    x.itemID, x.qty, x.zone, x.note, x.was = e.i, e.q, e.z, e.m, e.o
    x.charKey, x.archived = key, archived
    if not archived then x.ref = e else x.ref = nil end
    return x
end

-- One character's entries, newest first. opts: range, filter, test, limit, older
-- (the loaded part of the archive too). -> rows, how many passed all but test
local function gather(key, l, opts)
    local rows, seen = {}, 0
    local inRange, filter, test, limit = timeCheck(opts.range), opts.filter, opts.test, opts.limit or math.huge
    if filter == "all" then filter = nil end
    local spare, last, ordered = opts.spare, math.huge, true
    -- -> false once there are enough
    local function walk(list, archived)
        for i = #list, 1, -1 do
            local e = list[i]
            if type(e) == "table" then
                local t = tonumber(e.t) or 0
                if (not filter or matches(e, filter)) and inRange(t) then
                    seen = seen + 1
                    if not test or test(fillRow(spare, e, key, archived)) then
                        if t > last then ordered = false end
                        last = t
                        rows[#rows + 1] = fillRow({}, e, key, archived)
                        if #rows >= limit then return false end
                    end
                end
            end
        end
        return true
    end
    local more = type(l.list) ~= "table" or walk(l.list, nil)
    if more and opts.older and type(l.archive) == "table" then
        for i = #l.archive, 1, -1 do
            local entries = loaded[l.archive[i]]
            if entries then walk(entries, true) end
        end
    end
    if not ordered then
        -- The clock was set back at some point. Entries of one second stay newest first.
        local place = {}
        for i, x in ipairs(rows) do place[x] = i end
        table.sort(rows, function(a, b)
            if a.t ~= b.t then return a.t > b.t end
            return place[a] < place[b]
        end)
    end
    return rows, seen
end

-- Two lists that are newest first as one; of the same second a's come first.
local function merge(a, b)
    if #a == 0 then return b end
    if #b == 0 then return a end
    local out, i, j = {}, 1, 1
    local x, y = a[1], b[1]
    while x or y do
        if x and (not y or x.t >= y.t) then
            out[#out + 1] = x
            i = i + 1
            x = a[i]
        else
            out[#out + 1] = y
            j = j + 1
            y = b[j]
        end
    end
    return out
end

-- The entries of every character asked for, as one list.
local function gatherAll(charKey, opts)
    local lists, seen = {}, 0
    opts.spare = {}
    for _, e in ipairs(charList(charKey)) do
        local l = ledgerOf(e.c, false)
        if l then
            local rows, n = gather(e.key, l, opts)
            lists[#lists + 1] = rows
            seen = seen + n
        end
    end
    while #lists > 1 do
        local half = {}
        for i = 1, #lists, 2 do half[#half + 1] = lists[i + 1] and merge(lists[i], lists[i + 1]) or lists[i] end
        lists = half
    end
    return lists[1] or {}, seen
end

function Ledger.Recent(charKey, limit, filter, range)
    limit = math.max(1, math.floor(tonumber(limit) or 50))
    local rows = gatherAll(charKey, { range = range, filter = filter, limit = limit })
    for i = #rows, limit + 1, -1 do rows[i] = nil end
    return rows
end

function Ledger.Entries(charKey, range, filter, test)
    return gatherAll(charKey, { range = range, filter = filter, test = test, older = true })
end

function Ledger.Balance(charKey)
    local key = charKey or Data.CharKey()
    local d = Data.db
    if not key or not d then return nil end
    local c = d.chars[key]
    local l = ledgerOf(c, false)
    if not l or type(l.start) ~= "table" then return nil end
    local actual = Ledger.Money(key)
    if not actual then return nil end
    local expected = (num(l.start.money) or 0) + netAll(l)
    -- Changes still waiting a moment for their source are not "off".
    if key == Data.CharKey() then expected = expected + heldNet() end
    local diff = actual - expected
    return { ok = diff == 0, expected = expected, actual = actual, diff = diff }
end

-- A name for each character: with the realm where two have the same one.
local function charNames(charKey)
    local names, count = {}, {}
    for _, e in ipairs(charList(charKey)) do
        local name = charName(e.key, e.c)
        names[e.key], count[name] = name, (count[name] or 0) + 1
    end
    for key, name in pairs(names) do
        if count[name] > 1 then names[key] = key end
    end
    return names
end

-- One cell of the copied text. A space goes before what a spreadsheet would take for a
-- formula, or for the start of a quoted text.
local function cell(text)
    text = tostring(text or ""):gsub("%c+", " ")
    return text:find("^[=+@\"%-]") and " " .. text or text
end

-- Copper as a plain number of gold: -15200 is "-1.52".
local function goldNumber(copper)
    local n = math.floor(math.abs(copper) + 0.5)
    local text = string.format("%d.%04d", math.floor(n / 10000), n % 10000):gsub("%.?0+$", "", 1)
    return (copper < 0 and n > 0 and "-" or "") .. text
end

local COPY_HEAD = { "Date", "Time", "Character", "Source", "Item or detail", "Quantity", "Zone", "Note", "Gold" }

function Ledger.CopyText(charKey, range, filter, entries)
    local names, items, lines = charNames(charKey), {}, { table.concat(COPY_HEAD, "\t") }
    for _, x in ipairs(entries or Ledger.Entries(charKey, range, filter)) do
        local id = x.itemID
        if id and items[id] == nil then items[id] = str(C_Item.GetItemNameByID(id)) or false end
        lines[#lines + 1] = table.concat({
            date("%Y-%m-%d\t%H:%M", x.t), cell(names[x.charKey] or charName(x.charKey)), cell(Ledger.SourceLabel(x.source)),
            cell(id and items[id] or str(x.detail) or id and "Item " .. id), x.qty or id and 1 or "",
            cell(x.zone), cell(x.note), goldNumber(x.copper),
        }, "\t")
    end
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Changing an entry: its source and its note, never its amount
---------------------------------------------------------------------------

function Ledger.CanMove(source, copper)
    local s = SOURCE[source]
    copper = num(copper)
    return s ~= nil and source ~= "notSeen" and copper ~= nil and copper ~= 0 and dirMatches(s.dir, copper)
end

-- A note as it is saved: one line, at most NOTE_MAX characters. nil for none.
local function cleanNote(text)
    text = str(text)
    if not text then return nil end
    text = text:gsub("%c+", " "):match("^%s*(.-)%s*$")
    local count = 0
    for i = 1, #text do
        local b = text:byte(i)
        if b < 128 or b >= 192 then   -- the first byte of a character
            count = count + 1
            if count > NOTE_MAX then
                text = text:sub(1, i - 1):match("^(.-)%s*$")
                break
            end
        end
    end
    return text ~= "" and text or nil
end

-- The day an entry's amount was recorded under: its own, or the one beside it when
-- it was recorded as a UTC day or in another time zone. has(day) -> bool
local function recordedDay(entry, has)
    local day = Data.Day(tonumber(entry.t) or 0)
    return has(day) and day or has(day + 1) and day + 1 or has(day - 1) and day - 1 or nil
end

local function isKept(l, ref)
    for i = #l.list, 1, -1 do
        if l.list[i] == ref then return true end
    end
    return false
end

-- Takes an entry's amount from the source it has to another one, in every total.
-- -> false when no day has the amount.
local function moveAmount(l, e, source)
    local copper, old, new = math.abs(e.c), wayOf(e.s, e.c), wayOf(source, e.c)
    local field = e.c > 0 and "inn" or "out"
    local function zoneHas(day)
        local z = e.z and type(l.zones) == "table" and l.zones[day]
        z = type(z) == "table" and z[e.z]
        return type(z) == "table" and (tonumber(z[old]) or 0) >= copper
    end
    local function dayHas(day)
        local d = l.days[day]
        local s = type(d) == "table" and d[e.s]
        return type(s) == "table" and (tonumber(s[field]) or 0) >= copper
    end
    local day = e.z and recordedDay(e, function(d) return dayHas(d) and zoneHas(d) end) or recordedDay(e, dayHas)
    if not day then return false end
    addDay(l, day, e.s, field, -copper)
    addDay(l, day, source, field, copper)
    if zoneHas(day) then
        addZone(l, day, e.z, old, -copper)
        addZone(l, day, e.z, new, copper)
    end
    local days = e.i and itemDays(l, e.i)
    local itemDay = days and recordedDay(e, function(d)
        local r = type(days[d]) == "table" and days[d][old]
        return type(r) == "table" and (tonumber(r.c) or 0) >= copper
    end)
    if itemDay then
        addItem(days, itemDay, old, -qtyOf(e), -copper)
        addItem(days, itemDay, new, qtyOf(e), copper)
    end
    return true
end

function Ledger.Edit(charKey, ref, change)
    if type(ref) ~= "table" or type(change) ~= "table" then return false, "There is nothing to change." end
    if not Data.CanWrite() then return false, "Nothing can be saved right now." end
    charKey = charKey or Data.CharKey()
    local l = ledgerOf(Data.db.chars[charKey], false)
    if not l or type(l.list) ~= "table" or type(l.days) ~= "table" or not isKept(l, ref) then
        return false, "This entry is archived now, so it can't be changed."
    end
    local source = change.source
    if source ~= nil and source ~= ref.s then
        local back = source == ref.o
        if not (back or Ledger.CanMove(source, ref.c)) then return false, "This amount can't have that source." end
        if not moveAmount(l, ref, source) then return false, "That day's totals don't have this amount." end
        if back then ref.o = nil elseif ref.o == nil then ref.o = ref.s end
        ref.s = source
    end
    if change.note ~= nil then ref.m = cleanNote(change.note) end
    ns.Fire("LedgerChanged", charKey)
    return true
end

---------------------------------------------------------------------------
-- The archive
---------------------------------------------------------------------------

local function partsOfArchive(l)
    return l and type(l.archive) == "table" and l.archive or {}
end

local function sizeOf(part)
    return type(part) == "table" and num(part.n) or 0
end

local function unpackPart(part)
    if loaded[part] then return loaded[part] end
    local entries, why = Archive.Unpack(part)
    if type(part) == "table" then badParts[part] = not entries and why or nil end
    return entries, why
end

local function reaches(part, from, to)
    if type(part) ~= "table" then return false end
    local first, last = num(part.from), num(part.to)
    if from and last and Data.Day(last) < from then return false end
    return not (first and Data.Day(first) > to)
end

-- The entries all characters keep, on every market.
local function keptByAll()
    local n = 0
    for _, c in pairs(Data.db.chars) do
        local l = ledgerOf(c, false)
        if l and type(l.list) == "table" then n = n + #l.list end
    end
    return n
end

function Ledger.ArchiveInfo(charKey, range)
    local from, to = Ledger.Span(range)
    if type(range) ~= "table" then to = math.huge end
    local info = { kept = 0, archived = 0, loaded = 0, waiting = 0, bad = 0, works = Archive.Works() == true }
    for _, e in ipairs(charList(charKey)) do
        local l = ledgerOf(e.c, false)
        local kept = l and type(l.list) == "table" and #l.list or 0
        info.kept = info.kept + kept
        if l and retryAt[l] and (kept > Data.LedgerKeep() or keptByAll() > Data.KEEP_ALL) then info.stuck = true end
        for _, part in ipairs(partsOfArchive(l)) do
            local n = sizeOf(part)
            info.archived = info.archived + n
            if badParts[part] then
                info.bad = info.bad + n
            elseif loaded[part] then
                info.loaded = info.loaded + n
            elseif reaches(part, from, to) then
                info.waiting = info.waiting + n
            end
            local first = type(part) == "table" and num(part.from)
            if first and (not info.oldest or first < info.oldest) then info.oldest = first end
        end
    end
    return info
end

local loading         -- the running LoadOlder: { queue, at, got, want, bad, onDone }

local function loadStep()
    local job = loading
    if not job then return end
    local x = job.queue[job.at]
    if not x or job.got >= job.want then
        loading = nil
        ns.Fire("ArchiveChanged")
        if job.onDone then ns.Call(job.onDone, "archived entries", job.got, job.bad) end
        return
    end
    job.at = job.at + 1
    -- It may have gone back to the kept entries, or its character's history may be gone.
    local still = false
    for _, part in ipairs(partsOfArchive(ledgerOf(Data.db.chars[x.key], false))) do
        if part == x.part then still = true end
    end
    if still and not loaded[x.part] then
        local entries = unpackPart(x.part)
        if entries then
            loaded[x.part] = entries
            onShow = true
            job.got = job.got + #entries
        else
            job.bad = "Some archived entries can't be read."
        end
    end
    ns.After(0, loadStep, "ledger archive")
end

-- False when it is still loading, or there is nothing to load.
function Ledger.LoadOlder(charKey, range, count, onDone)
    if loading then return false end
    local from, to = Ledger.Span(range)
    if type(range) ~= "table" then to = math.huge end
    local queue = {}
    for _, e in ipairs(charList(charKey)) do
        local parts = partsOfArchive(ledgerOf(e.c, false))
        for i = #parts, 1, -1 do
            if not loaded[parts[i]] and not badParts[parts[i]] and reaches(parts[i], from, to) then
                queue[#queue + 1] = { key = e.key, part = parts[i], to = num(parts[i].to) or 0, n = #queue }
            end
        end
    end
    if #queue == 0 then return false end
    table.sort(queue, function(a, b)
        if a.to ~= b.to then return a.to > b.to end
        return a.n < b.n
    end)
    loading = { queue = queue, at = 1, got = 0, want = math.max(1, num(count) or LOAD_COUNT), onDone = onDone }
    ns.After(0, loadStep, "ledger archive")
    return true
end

function Ledger.DropLoaded()
    local job = loading
    loading = nil
    local any = onShow
    onShow = false
    wipe(loaded)
    if any then ns.Fire("ArchiveChanged") end
    if job and job.onDone then ns.Call(job.onDone, "archived entries", 0, "Loading was stopped.") end
end

---------------------------------------------------------------------------
-- Tidying up: over the limit into the archive, under it back out. One part a frame,
-- never in a fight. Each step leaves every entry in exactly one place.
---------------------------------------------------------------------------

local tidy            -- the running one: { limit, login, keys, at, moved, aged, failed }
local tidyWants = {}  -- what the next one is for: limit, login
local wake            -- set below

-- Archived parts that are older than the player wanted to keep them at login. The clock of
-- the computer can be wrong, so the earlier of it and the realm's is taken. Parts that still
-- fit under the character's own limit stay: they are only there to make room for the others.
local function dropAged(l)
    local days = Data.ArchiveDeleteDays()
    if days <= 0 or type(l.archive) ~= "table" then return false end
    local cut = math.min(time(), num(GetServerTime()) or 0) - days * 86400
    local own, n = {}, type(l.list) == "table" and #l.list or 0
    for i = #l.archive, 1, -1 do
        n = n + sizeOf(l.archive[i])
        if n > Data.LedgerKeep() then break end
        own[i] = true
    end
    local kept = {}
    for i, part in ipairs(l.archive) do
        local last = type(part) == "table" and num(part.to)
        if own[i] or not last or last >= cut then kept[#kept + 1] = part end
    end
    if #kept == #l.archive then return false end
    l.archive = kept
    return true
end

-- The oldest `count` kept entries into the archive. -> true when they are there
local function archiveOldest(l, count)
    local list = l.list
    local part, why = Archive.Pack(list, 1, count)
    if not part and Archive.Works() then
        for i = 1, count do
            if type(list[i]) == "table" then Data.CleanEntry(list[i]) end
        end
        part, why = Archive.Pack(list, 1, count)
    end
    if not part then
        packFault = why
        retryAt[l] = #list + PART
        ns.Fire("ArchiveChanged")   -- the page says so
        return false
    end
    local rest, gone = {}, {}
    for i = count + 1, #list do rest[i - count] = list[i] end
    for i = 1, count do gone[i] = list[i] end
    if type(l.archive) ~= "table" then l.archive = {} end
    if onShow then loaded[part] = gone end   -- with older ones on show, these stay on show too
    l.archive[#l.archive + 1] = part
    l.list = rest
    retryAt[l] = nil
    return true
end

local countMissed, tellFound     -- set below

-- The newest archived part back into the kept entries.
local function takeBack(l)
    local part = l.archive[#l.archive]
    local entries = unpackPart(part)
    if not entries then return false end
    local found = countMissed(l, part, entries)
    local list = {}
    for i = 1, #entries do list[i] = entries[i] end
    for i = 1, #l.list do list[#list + 1] = l.list[i] end
    l.archive[#l.archive] = nil
    l.list = list
    tellFound(found)
    return true
end

-- The newest archived part, when all of it fits under the character's own limit.
local function newestThatFits(l)
    local parts = partsOfArchive(l)
    local size = sizeOf(parts[#parts])
    return size > 0 and #l.list + size <= Data.LedgerKeep() and parts[#parts] or nil
end

-- One step for one character. -> true when something moved, so there may be more
local function tidyLedger(l, job, mine)
    if job.login and not job.aged[l] then
        job.aged[l] = true
        if dropAged(l) then job.moved = true end
    end
    if type(l.list) ~= "table" then return false end
    local n, keep = #l.list, Data.LedgerKeep()
    local over = n - keep
    if over >= PART or (job.limit and over > 0) then
        if not job.limit and n < (retryAt[l] or 0) then return false end
        return archiveOldest(l, math.min(PART, over))
    end
    -- Mine come back first; tidyOthers then makes room for them.
    return mine and newestThatFits(l) and takeBack(l)
end

-- What has room for more of the others takes their newest archived entries back.
local function refillOthers(job)
    local room = Data.KEEP_ALL - keptByAll()
    local newest, at
    for key, c in pairs(Data.db.chars) do
        local l = key ~= Data.CharKey() and ledgerOf(c, false)
        local part = l and not job.failed[l] and type(l.list) == "table" and newestThatFits(l)
        if part and sizeOf(part) <= room and (not at or (num(part.to) or 0) > at) then newest, at = l, num(part.to) or 0 end
    end
    if not newest then return false end
    if not takeBack(newest) then job.failed[newest] = true end
    return true
end

-- One step for the limit of all characters together: the oldest entries of the others go.
-- -> true when there may be more to do
local function tidyOthers(job)
    if keptByAll() <= Data.KEEP_ALL then return refillOthers(job) end
    local oldest, at
    for key, c in pairs(Data.db.chars) do
        local l = key ~= Data.CharKey() and ledgerOf(c, false)
        local first = l and not job.failed[l] and type(l.list) == "table" and l.list[1]
        local t = first and (type(first) == "table" and num(first.t) or 0)
        if t and (not at or t < at) then oldest, at = l, t end
    end
    if not oldest then return false end
    if not archiveOldest(oldest, math.min(PART, #oldest.list)) then job.failed[oldest] = true end
    return true
end

local function tidyStep()
    if not Data.CanWrite() then
        tidy = nil
        return true
    end
    -- Past entries of a followed item are being counted: nothing may go now.
    if counting then
        ns.After(0.5, wake, "ledger tidy")
        return true
    end
    local key = tidy.keys[tidy.at]
    if key == nil then
        if tidyOthers(tidy) then
            tidy.moved = true
            ns.After(0, wake, "ledger tidy")
            return true
        end
        local moved = tidy.moved
        tidy = nil
        if moved then ns.Fire("ArchiveChanged") end
        if next(tidyWants) then Ledger.Tidy() end
        return true
    end
    local l = ledgerOf(Data.db.chars[key], false)
    if l and tidyLedger(l, tidy, key == Data.CharKey()) then tidy.moved = true else tidy.at = tidy.at + 1 end
    ns.After(0, wake, "ledger tidy")
    return true
end

wake = function()
    ns.AfterCombat(function()
        if tidy and ns.Call(tidyStep, "ledger tidy") ~= true then tidy = nil end
    end, "ledger tidy", "ledger tidy")
end

-- why: "limit" after the limit was changed (then the list goes down to it exactly),
-- "login" once per login (then what is too old goes too), nil after a booking.
function Ledger.Tidy(why)
    if not Data.CanWrite() then return end
    tidyWants[why or "full"] = true
    ns.Debounce("ledger tidy", why == "limit" and 1 or 0.1, function()
        if tidy or not Data.CanWrite() then return end   -- the running one looks again when it is done
        local me = Data.CharKey()
        local keys = { me }
        for key in pairs(Data.db.chars) do
            if key ~= me then keys[#keys + 1] = key end
        end
        tidy = { limit = tidyWants.limit, login = tidyWants.login, keys = keys, at = 1, aged = {}, failed = {} }
        tidyWants = {}
        wake()
    end, "ledger tidy")
end

---------------------------------------------------------------------------
-- Followed items. A character's ledger.items[itemID] exists once its past entries
-- are counted; from then on each booking adds to it. Counting reads one archived
-- part a frame and notes what it has. The kept entries come last, all in the frame in
-- which the totals are saved, so whatever was recorded, edited or archived meanwhile
-- is in exactly once. Cut short by a /reload, the next login starts it again. An
-- archived part that can't be read is marked with the items it is missing from
-- (part.miss) and added to them once it can be: each login tries again.
---------------------------------------------------------------------------

local onCounted = {}   -- itemID -> functions to call when it is counted
local tryMissed = false   -- the next count tries the parts again that couldn't be read

local function countInto(totals, entries)
    for _, e in ipairs(entries) do
        local days = type(e) == "table" and e.i and totals[e.i]
        if days and type(e.s) == "string" and (tonumber(e.c) or 0) ~= 0 then
            addItem(days, Data.Day(tonumber(e.t) or 0), wayOf(e.s, e.c), qtyOf(e), math.abs(e.c))
        end
    end
end

-- Adds a part's entries to the totals they are missing from. -> those items
countMissed = function(l, part, entries)
    local miss = type(part.miss) == "table" and part.miss or {}
    part.miss = nil
    local totals = {}
    for id in pairs(miss) do totals[id] = itemDays(l, id) end
    countInto(totals, entries)
    return totals
end

tellFound = function(ids)
    for id in pairs(ids) do
        if Data.db.followed[id] then ns.Fire("FollowChanged", id) end
    end
end

local function emptyTotals(ids)
    local out = {}
    for id in pairs(ids) do out[id] = {} end
    return out
end

-- Whether some character's past entries of an item aren't counted yet.
local function isUncounted(itemID, list)
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        if l and not itemDays(l, itemID) then return true end
    end
    return false
end

local function everyChar()
    local out = {}
    for key, c in pairs(Data.db.chars) do out[#out + 1] = { key = key, c = c } end
    return out
end

local startCount      -- set below

local function countDone(ids)
    for id in pairs(ids) do
        if Data.db.followed[id] then
            local fns = onCounted[id]
            onCounted[id] = nil
            ns.Fire("FollowChanged", id)
            for _, fn in ipairs(fns or {}) do ns.Call(fn, "followed item") end
        end
    end
end

-- -> true while there is more to do
local function countStep(job)
    local l = ledgerOf(Data.db.chars[job.keys[job.at]], false)
    local wanted = false
    if job.tried then
        for _, part in ipairs(partsOfArchive(l)) do
            if type(part) == "table" and part.miss and not job.tried[part] then
                job.tried[part] = true
                local entries = unpackPart(part)
                for id in pairs(entries and countMissed(l, part, entries) or {}) do job.found[id] = true end
                return true
            end
        end
    end
    if l then
        for id in pairs(job.ids) do
            if Data.db.followed[id] and not itemDays(l, id) then wanted = true end
        end
    end
    if wanted then
        for _, part in ipairs(partsOfArchive(l)) do
            if type(part) == "table" and not job.parts[part] then
                local totals = emptyTotals(job.ids)
                local entries = unpackPart(part)
                countInto(totals, entries or {})
                job.parts[part] = totals
                job.unread[part] = not entries or nil
                return true
            end
        end
        local totals = emptyTotals(job.ids)
        for _, part in ipairs(partsOfArchive(l)) do
            for id, days in pairs(job.parts[part] or {}) do
                for day, ways in pairs(days) do
                    for w, r in pairs(ways) do addItem(totals[id], day, w, r.q, r.c) end
                end
            end
        end
        countInto(totals, type(l.list) == "table" and l.list or {})
        if type(l.items) ~= "table" then l.items = {} end
        for id, days in pairs(totals) do
            if Data.db.followed[id] and not itemDays(l, id) then
                l.items[id] = days
                for _, part in ipairs(partsOfArchive(l)) do
                    if job.unread[part] then
                        sub(part, "miss")[id] = true
                    elseif type(part) == "table" and type(part.miss) == "table" then
                        part.miss[id] = nil
                    end
                end
            end
        end
        job.parts = {}
    end
    job.at = job.at + 1
    return job.at <= #job.keys
end

local function countTick()
    local job = counting
    if not job then return end
    if not Data.CanWrite() then
        counting = nil
        return
    end
    local more = ns.Call(countStep, "ledger follow", job)
    if more then return ns.After(0, countTick, "ledger follow") end
    counting = nil
    if more == nil then return end   -- an error: the next login tries again
    countDone(job.ids)
    tellFound(job.found)
    startCount()                     -- items followed meanwhile
end

startCount = function()
    if counting or not Data.CanWrite() then return end
    local all, ids, any = everyChar(), {}, false
    for id in pairs(Data.db.followed) do
        if type(id) == "number" and (isUncounted(id, all) or onCounted[id]) then ids[id], any = true, true end
    end
    local tried
    if tryMissed then
        tryMissed = false
        for _, e in ipairs(all) do
            for _, part in ipairs(partsOfArchive(ledgerOf(e.c, false))) do
                if type(part) == "table" and part.miss then tried, any = {}, true end
            end
        end
    end
    if not any then return end
    local keys = {}
    for i, e in ipairs(all) do keys[i] = e.key end
    counting = { ids = ids, keys = keys, at = 1, parts = {}, unread = {}, tried = tried, found = {} }
    ns.After(0, countTick, "ledger follow")
end

function Ledger.IsFollowed(itemID)
    return Data.db ~= nil and itemID ~= nil and Data.db.followed[itemID] ~= nil
end

function Ledger.Followed()
    local out = {}
    local at = Data.db and Data.db.followed or {}
    for id in pairs(at) do
        if type(id) == "number" then out[#out + 1] = id end
    end
    table.sort(out, function(a, b)
        local x, y = tonumber(at[a]) or 0, tonumber(at[b]) or 0
        if x ~= y then return x < y end
        return a < b
    end)
    return out
end

-- False when nothing may be saved. onDone() runs when past entries are counted.
function Ledger.Follow(itemID, onDone)
    itemID = num(itemID)
    if not itemID or not Data.CanWrite() then return false end
    local followed = Data.db.followed
    local new = followed[itemID] == nil
    if new then
        -- Each a second after the one before at least, so they keep their order.
        local at = time()
        for _, other in pairs(followed) do at = math.max(at, (tonumber(other) or 0) + 1) end
        followed[itemID] = at
    end
    if new or type(onDone) == "function" then
        onCounted[itemID] = onCounted[itemID] or {}
        table.insert(onCounted[itemID], onDone)
    end
    if new then ns.Fire("FollowChanged", itemID) end
    startCount()
    return true
end

function Ledger.Unfollow(itemID)
    itemID = num(itemID)
    if not itemID or not Data.CanWrite() then return false end
    Data.db.followed[itemID] = nil
    onCounted[itemID] = nil
    for _, e in ipairs(everyChar()) do
        local l = ledgerOf(e.c, false)
        if l and type(l.items) == "table" then l.items[itemID] = nil end
    end
    ns.Fire("FollowChanged", itemID)
    return true
end

function Ledger.ItemTotals(itemID, charKey, range, filter)
    local from, to = Ledger.Span(range)
    local today = Data.Day()
    local list = charList(charKey)
    local res = { bought = 0, sold = 0, earned = 0, spent = 0, net = 0 }
    if zoneOf(filter) then res.anyZone = true end
    local without = sourceLeftOut(charKey, filter)
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        for _, part in ipairs(partsOfArchive(l)) do
            if type(part) == "table" and type(part.miss) == "table" and part.miss[itemID] and reaches(part, from, to) then
                res.short = true
            end
        end
        for saved, ways in pairs(l and itemDays(l, itemID) or {}) do
            local day = dayOf(saved, today)
            if day and type(ways) == "table" and (not from or day >= from) and day <= to then
                for w, r in pairs(ways) do
                    if type(r) == "table" then
                        local source, isOut = fromWay(w)
                        local copper, qty = tonumber(r.c) or 0, tonumber(r.q) or 0
                        local inn, out = 0, 0
                        if source ~= without then
                            inn, out = sieve(filter, source, isOut and 0 or copper, isOut and copper or 0)
                        end
                        res.earned, res.spent = res.earned + inn, res.spent + out
                        if inn > 0 and source == "ahSale" then res.sold = res.sold + qty end
                        if out > 0 and source == "ahBuy" then res.bought = res.bought + qty end
                    end
                end
            end
        end
    end
    res.net = res.earned - res.spent
    if Ledger.IsFollowed(itemID) and isUncounted(itemID, list) then res.busy = true end
    return res
end

function Ledger.AllItems(charKey, range, filter)
    local inRange, without = timeCheck(range), sourceLeftOut(charKey, filter)
    local rows, byItem = {}, {}
    local info = { earned = 0, spent = 0, net = 0 }
    if filter == "all" then filter = nil end
    local function count(entries)
        for _, e in ipairs(entries) do
            local id = type(e) == "table" and e.i
            local copper = id and tonumber(e.c) or 0
            if copper ~= 0 and e.s ~= without and (not filter or matches(e, filter)) and inRange(tonumber(e.t) or 0) then
                local r = byItem[id]
                if not r then
                    r = { itemID = id, bought = 0, sold = 0, earned = 0, spent = 0 }
                    byItem[id] = r
                    rows[#rows + 1] = r
                end
                if copper > 0 then
                    r.earned = r.earned + copper
                    if e.s == "ahSale" then r.sold = r.sold + qtyOf(e) end
                else
                    r.spent = r.spent - copper
                    if e.s == "ahBuy" then r.bought = r.bought + qtyOf(e) end
                end
            end
        end
    end
    for _, x in ipairs(charList(charKey)) do
        local l = ledgerOf(x.c, false)
        for _, part in ipairs(partsOfArchive(l)) do count(loaded[part] or {}) end
        if l and type(l.list) == "table" then count(l.list) end
    end
    for _, r in ipairs(rows) do
        r.net = r.earned - r.spent
        info.earned, info.spent = info.earned + r.earned, info.spent + r.spent
    end
    info.net = info.earned - info.spent
    table.sort(rows, function(a, b)
        if a.net ~= b.net then return a.net > b.net end
        if a.earned ~= b.earned then return a.earned > b.earned end
        return a.itemID < b.itemID
    end)
    local archive = Ledger.ArchiveInfo(charKey, range)
    info.waiting, info.bad = archive.waiting, archive.bad
    return rows, info
end

-- After login, when nothing else is busy: counting that was cut short, and archived
-- parts that couldn't be read for it.
ns.Listen("PlayerReady", function()
    tryMissed = true
    ns.After(5, startCount, "ledger follow")
end, "ledger follow")

-- Every entry is gone, so nothing of the archive may stay on show.
ns.Listen("DataReset", function(what)
    if what ~= "gold" then return end
    Ledger.DropLoaded()
    ns.Fire("ArchiveChanged")
end, "ledger archive")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("ledger", function(add)
    local c = Data.Char(false)
    local l = ledgerOf(c, false)
    add("tracking: %s, login check done: %s, switched on: %s", tostring(Ledger.IsTracking()), tostring(reconciled),
        tostring(ns.Opt("ledger.on")))
    if l and type(l.start) == "table" then
        add("started %s with %s", date("%Y-%m-%d %H:%M", tonumber(l.start.t) or 0), plainMoney(num(l.start.money)))
    else
        add("not started on this character yet")
    end
    local b = Ledger.Balance()
    if b then
        add("adds up: %s (ledger %s, you have %s, off by %d)", tostring(b.ok), plainMoney(b.expected), plainMoney(b.actual), b.diff)
    end
    local s = Ledger.Session()
    add("session: %s", s and string.format("%d min, earned %s, spent %s, an hour %s", math.floor(s.seconds / 60),
        plainMoney(s.inn), plainMoney(s.out), plainMoney(s.perHour, true)) or "none")
    local info, bytes = Ledger.ArchiveInfo(Data.CharKey()), 0
    for _, part in ipairs(l and type(l.archive) == "table" and l.archive or {}) do
        bytes = bytes + (type(part) == "table" and type(part.s) == "string" and #part.s or 0)
    end
    local _, why = Archive.Works()
    add("entries: %d kept (limit %d), %d archived in %d bytes, %d loaded, %d can't be read; packing works: %s %s",
        info.kept, Data.LedgerKeep(), info.archived, bytes, info.loaded, info.bad, tostring(info.works),
        tostring(why or packFault or ""))
    add("entries of all characters: %d kept (limit %d)", keptByAll(), Data.KEEP_ALL)
    add("followed items: %d%s", #Ledger.Followed(), counting and ", still counting" or "")
    pruneExpects()
    add("expected: %d, waiting: %d, repair cost read: %s", #expects, #held, tostring(repairCost))
    for _, ex in ipairs(expects) do
        add("  expect %s %s, %.1f s left", ex.source, ex.copper and tostring(ex.copper) or "any size", ex.expiry - GetTime())
    end
    for i = #bookLog, 1, -1 do
        local x = bookLog[i]
        add("  booked %s %+d %s %s", x.s, x.c, x.d or "", x.i and ("item " .. x.i .. " x" .. tostring(x.q)) or "")
    end
    -- Event order, timed from the last gold change (T29).
    local anchor
    for i = #ctxLog, 1, -1 do
        if ctxLog[i].name:find("^PLAYER_MONEY") then
            anchor = ctxLog[i].at
            break
        end
    end
    for i = math.max(1, #ctxLog - 11), #ctxLog do
        local x = ctxLog[i]
        add("  event %s %s", x.name, anchor and string.format("%+.2f s", x.at - anchor) or "")
    end
end)
