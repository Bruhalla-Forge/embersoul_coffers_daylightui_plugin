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
--      (letters taken and sent, cash on delivery, repairs, canceled auctions);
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
-- off). A secret value is never booked.
--
-- Saved in chars[me]: money and moneyAt (gold on hand, kept up to date also while
-- tracking is off), ledger = { start = { t, money }, days = { [day] = { [source] =
-- { inn, out } } }, recent = { pos, list } }. Day totals are kept for good; the
-- newest Data.LEDGER_RING entries { t, s = source, c = copper, d = detail, i =
-- itemID, q = quantity } are kept in a ring.
--
-- API
--   Ledger.SOURCES = { { key, label, dir = "in" | "out" | "both" }, ... }
--   Ledger.SourceLabel(key), Ledger.IsTracking()
--   Ledger.Expect(source, { copper, fee, dir, itemID, qty, detail, ttl, tag })
--   Ledger.Retime(tag, ttl) -> bool
--   Ledger.Money(charKey | nil), Ledger.TotalMoney(charKey | nil), Ledger.OnMarket(charKey | nil)
--   Ledger.Totals(charKey, days) -> { inn, out, net, bySource = { [key] = { inn, out } } }
--   Ledger.DayPoints(charKey, days) -> { { x = day, inn, out, net }, ... }
--   Ledger.Series(charKey, days) -> { { x = day, gold | nil }, ... }
--   Ledger.FirstDay(charKey) -> the first day the ledger knows of | nil
--   Ledger.Recent(charKey, limit, filter, days) -> { { t, source, copper, detail, itemID, qty, charKey }, ... }
--       newest first. limit: 50 without one, and as high as you like: each character has
--       its own Data.LEDGER_RING newest entries.
--   Ledger.Balance(charKey) -> { ok, expected, actual, diff } | nil
--   Ledger.CopyText(charKey, days, filter) -> text
-- charKey nil: every character on this market (Money and Balance: you). days nil:
-- all time. filter: "all" | "in" | "out" | a source key.
-- Signal: LedgerChanged(charKey) after a booking, the login check or a reset.

local ADDON, ns = ...
if ns.idle then return end

local Ledger, Data, D = ns.Ledger, ns.Data, ns.D

local HOLD = 0.5           -- seconds a change waits for its reason
local AH_HOLD = 2          -- the same at the auction house
local FACT_LIFE = 5        -- seconds in which two auction events may tell of the same thing
local QUEST_WINDOW = 2     -- a quest reward explains a change this close in time
local EXPECT_TTL = 10      -- an Expect's usual life
local MAX_EXPECTS = 40
local LOG_MAX = 16         -- events kept for the probe
local BOOK_LOG_MAX = 8     -- bookings kept for the probe
local MAX_DAYS = 3660      -- DayPoints and Series never return more points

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
        l = {}
        c.ledger = l
    end
    if create then
        if type(l.days) ~= "table" then l.days = {} end
        if type(l.recent) ~= "table" then l.recent = { pos = 0, list = {} } end
        if type(l.recent.list) ~= "table" then l.recent.list = {} end
        l.recent.pos = math.floor(tonumber(l.recent.pos) or 0)
    end
    return l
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

-- The characters to read: one, or every one on this market.
-- -> { { key, c }, ... }; c is nil for me before my first booking.
local function charList(charKey)
    local db = Data.db
    if not db then return {} end
    if charKey then return { { key = charKey, c = db.chars[charKey] } } end
    local out = {}
    for _, e in ipairs(Data.CharsOnMarket()) do out[#out + 1] = { key = e.charKey, c = e.c } end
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

-- Books one signed amount to a source. info: { detail, itemID, qty } | nil.
-- -> the entry, or nil when nothing was booked.
local function book(source, signed, info)
    signed = math.floor(signed)
    if signed == 0 or not SOURCE[source] or not Ledger.IsTracking() then return nil end
    local l = ledgerOf(Data.Char(true), true)
    local wall = time()
    local day = Data.Day(wall)
    local d = l.days[day]
    if type(d) ~= "table" then
        d = {}
        l.days[day] = d
    end
    local s = d[source]
    if type(s) ~= "table" then
        s = { inn = 0, out = 0 }
        d[source] = s
    end
    if signed > 0 then
        s.inn = (tonumber(s.inn) or 0) + signed
    else
        s.out = (tonumber(s.out) or 0) - signed
    end
    local r = l.recent
    r.pos = (r.pos % Data.LEDGER_RING) + 1
    local entry = {
        t = wall, s = source, c = signed,
        d = info and str(info.detail) or nil, i = info and num(info.itemID) or nil, q = info and num(info.qty) or nil,
    }
    r.list[r.pos] = entry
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
                e.i, e.q = e.i or f.itemID, e.q or f.qty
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

-- First day of a range of `days` days ending today (nil days = no limit).
local function fromDay(days)
    days = tonumber(days)
    if not days or days <= 0 then return nil end
    return Data.Day() - math.floor(days) + 1
end

function Ledger.Totals(charKey, days)
    local from, today = fromDay(days), Data.Day()
    local res = { inn = 0, out = 0, net = 0, bySource = {} }
    for _, e in ipairs(charList(charKey)) do
        local l = ledgerOf(e.c, false)
        if l and type(l.days) == "table" then
            for day, d in pairs(l.days) do
                day = dayOf(day, today)
                if day and type(d) == "table" and (not from or day >= from) and day <= today then
                    for src, s in pairs(d) do
                        if type(s) == "table" then
                            local inn, out = tonumber(s.inn) or 0, tonumber(s.out) or 0
                            local b = res.bySource[src]
                            if not b then
                                b = { inn = 0, out = 0 }
                                res.bySource[src] = b
                            end
                            b.inn = b.inn + inn
                            b.out = b.out + out
                            res.inn = res.inn + inn
                            res.out = res.out + out
                        end
                    end
                end
            end
        end
    end
    res.net = res.inn - res.out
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

-- Per-day { inn, out } summed over the characters.
local function dayMap(list)
    local map = {}
    local today = Data.Day()
    for _, e in ipairs(list) do
        local l = ledgerOf(e.c, false)
        if l and type(l.days) == "table" then
            for day, d in pairs(l.days) do
                day = dayOf(day, today)
                if day and type(d) == "table" then
                    local m = map[day]
                    if not m then
                        m = { inn = 0, out = 0 }
                        map[day] = m
                    end
                    for _, s in pairs(d) do
                        if type(s) == "table" then
                            m.inn = m.inn + (tonumber(s.inn) or 0)
                            m.out = m.out + (tonumber(s.out) or 0)
                        end
                    end
                end
            end
        end
    end
    return map
end

function Ledger.DayPoints(charKey, days)
    local list = charList(charKey)
    local today = Data.Day()
    local from = fromDay(days) or earliestDay(list) or today
    from = math.max(from, today - MAX_DAYS + 1)
    local map = dayMap(list)
    local out = {}
    for day = from, today do
        local m = map[day]
        local inn, o = m and m.inn or 0, m and m.out or 0
        out[#out + 1] = { x = day, inn = inn, out = o, net = inn - o }
    end
    return out
end

function Ledger.Series(charKey, days)
    local list = charList(charKey)
    local today = Data.Day()
    local from = fromDay(days) or earliestDay(list) or today
    from = math.max(from, today - MAX_DAYS + 1)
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
    for day = from, today do
        local sum
        if day >= first then
            sum = 0
            for _, bal in ipairs(perChar) do sum = sum + bal[day] end
        end
        out[#out + 1] = { x = day, gold = sum }
    end
    return out
end

local function matches(entry, filter)
    if filter == nil or filter == "all" then return true end
    local c = tonumber(entry.c) or 0
    if filter == "in" then return c > 0 end
    if filter == "out" then return c < 0 end
    return entry.s == filter
end

function Ledger.Recent(charKey, limit, filter, days)
    limit = math.max(1, math.floor(tonumber(limit) or 50))
    local from = fromDay(days)
    local all = {}
    for _, e in ipairs(charList(charKey)) do
        local l = ledgerOf(e.c, false)
        local r = l and l.recent
        if type(r) == "table" and type(r.list) == "table" then
            local n = #r.list
            local pos = math.floor(tonumber(r.pos) or 0)
            local got = 0
            for step = 0, n - 1 do
                local idx = ((pos - 1 - step) % n) + 1
                local x = r.list[idx]
                if type(x) == "table" and matches(x, filter) and (not from or Data.Day(tonumber(x.t) or 0) >= from) then
                    all[#all + 1] = {
                        n = #all, t = tonumber(x.t) or 0, source = x.s, copper = tonumber(x.c) or 0,
                        detail = x.d, itemID = x.i, qty = x.q, charKey = e.key,
                    }
                    got = got + 1
                    if got >= limit then break end
                end
            end
        end
    end
    -- n: entries of one second stay newest first.
    table.sort(all, function(a, b)
        if a.t ~= b.t then return a.t > b.t end
        return a.n < b.n
    end)
    for i = #all, limit + 1, -1 do all[i] = nil end
    return all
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

function Ledger.CopyText(charKey, days, filter)
    local names = {}
    for _, e in ipairs(charList(charKey)) do names[e.key] = charName(e.key, e.c) end
    local from = fromDay(days)
    local lines = {}
    lines[1] = string.format("EmberSoul Coffers ledger: %s, %s", charKey and names[charKey] or "all characters",
        from and string.format("last %d days", math.floor(tonumber(days))) or "all time")
    for _, x in ipairs(Ledger.Recent(charKey, Data.LEDGER_RING, filter, days)) do
        local parts = { date("%Y-%m-%d %H:%M", x.t), names[x.charKey] or charName(x.charKey),
            Ledger.SourceLabel(x.source), plainMoney(x.copper, true) }
        local what = x.itemID and str(C_Item.GetItemNameByID(x.itemID)) or str(x.detail)
        if what and x.qty and x.qty > 1 then what = what .. " x" .. x.qty end
        if what then parts[#parts + 1] = what end
        lines[#lines + 1] = table.concat(parts, "  ")
    end
    local tot = Ledger.Totals(charKey, days)
    local inn, out = tot.inn, tot.out
    if filter == "in" then
        out = 0
    elseif filter == "out" then
        inn = 0
    elseif filter and filter ~= "all" then
        local b = tot.bySource[filter] or { inn = 0, out = 0 }
        inn, out = b.inn, b.out
    end
    lines[#lines + 1] = string.format("Total: earned %s, spent %s, net %s", plainMoney(inn), plainMoney(out),
        plainMoney(inn - out, true))
    return table.concat(lines, "\n")
end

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
