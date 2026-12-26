-- EmberSoul Coffers: saved data (GPL-3.0, see Core.lua).
--
-- One account-wide table, EmberSoulCoffersDaylightDB. This file fills its
-- defaults, knows which market (auction house) and character it is on, hands
-- out the per-market and per-character tables, and prunes old price history a
-- little each frame. Settings are not here (see ns.Opt in Core.lua), except how
-- long daily prices are kept and how much of the ledger: those belong to the whole
-- account.
--
-- The market is known for each character on its own: chars[key].market, with
-- marketChosen = true when the player picked it by hand.
--
-- A price item is { m = lowest, q = listed, t = seen at, n = times seen,
--   h = { day, min, qty, day, min, qty, ... },     daily points, ascending
--   w = { week, min, qty, ... } }                  older weeks, ascending
-- Days are Data.Day() numbers, the player's own calendar days. Data from 0.1 and
-- from the old addon counted UTC days instead, so its newest day can be one ahead
-- of today for a few hours: readers take that day as today.
-- h holds a point only for a day whose numbers differ from the point before
-- it; the days between, up to the day of t, have the earlier point's numbers.
-- w has one entry for every week it covers.
--
-- A character's gold history (Ledger.lua fills and reads it) is
--   ledger = {
--     start = { t, money },
--     days = { [day] = { [source] = { inn, out } } },             kept for good
--     zones = { [day] = { [zone name] = { [way] = copper } } },   kept for good
--     items = { [itemID] = { [day] = { [way] = { q, c } } } },    followed items, kept for good
--     list = { entry, ... },                                      oldest first
--     archive = { { from, to, n, s, miss }, ... } }               oldest first, see Archive.lua
--       miss = { [itemID] = true } | nil: followed items whose totals are short of this
--       part, which couldn't be read when they were counted
-- way: the source for gold in, "-" and the source for gold out; copper is positive.
-- entry = { t, s = source, c = copper with its sign, d = detail, i = itemID, q =
--   quantity, z = zone, m = the player's note, o = the source before they moved it }
-- Beside it, session = { t = start, inn, out, seen = last change or reload }.
-- chars[key] also has who it is: name, surname (where names have one; nil until the game
-- said it), realm, class, faction, guid. The other files describe their own fields.
-- forgotten = { [key] = { name, realm, class, at } }: characters the player let go, so the
-- copy from the old addon (Import.lua) doesn't bring them back; gone once one logs in again.
-- Account-wide: ledger = { keep, archiveDays }, followed = { [itemID] = time added },
-- goal = nil | { name, copper, char, market, at }.
--
-- Signals: DataReady(db) when the table is loaded, PlayerReady(me) once per
-- login when character and market are known, MarketChanged(new, old),
-- DataReset(what) after a reset ("prices" | "gold" | "shopping"), CharForgotten(charKey)
-- after a character's data was deleted.

local ADDON, ns = ...
local Data = ns.Data

Data.SCHEMA = 2          -- bump when the saved shape changes, and add a migration
Data.ready = false       -- true once the saved table is loaded
Data.readOnly = false    -- true when the saved table is newer than this code
Data.db = nil

Data.KEEP_WEEKS = 26     -- weekly points kept, before the daily ones
Data.EXPIRE_DAYS = 180   -- items unseen this long are dropped (unless kept)
Data.KEEP_MIN, Data.KEEP_MAX = 1000, 50000   -- ledger entries kept for each character
-- ... and for all of them together. The game loads the saved file as one piece of Lua, which
-- can't have more than 262,143 different values, and every entry has a time of its own. An
-- archived part is one text, however many entries it has.
Data.KEEP_ALL = 60000

local DAY = 86400
local floor, max, min = math.floor, math.max, math.min

local db                 -- the same table as Data.db
local me = {}            -- who is logged in: name, surname, realm, class, classFile, faction, guid, region
local charKey            -- this character's key, once found; fixed for the session
local told = false       -- PlayerReady was fired
local marketKey          -- the market this character is on, once known
local chosen = false     -- the player picked it by hand
local loadedArchiveDays  -- Data.ArchiveDays() as it was when the saved table was loaded

local DEFAULTS = {
    import = {},                 -- done, at, used (Import.lua)
    history = { days = 90 },     -- days of daily prices kept
    ledger = { keep = 10000, archiveDays = 365 },   -- entries kept for each character, days the older ones stay archived (0: forever)
    followed = {},               -- [itemID] = time added
    markets = {},
    chars = {},
    forgotten = {},              -- [charKey] = who it was
    costBasis = {},              -- [itemID] = { qty, copper }
    vendor = {},                 -- [itemID] = copper
    rules = {},
    ruleGroups = {},
    ruleDefaults = { default = false, byClass = {} },
    shopping = { recipes = {}, items = {}, removed = {}, pending = {} },
    client = { deposit = {}, ahCutPct = 5, ahCutMeasured = false },
}

---------------------------------------------------------------------------
-- Table helpers
---------------------------------------------------------------------------

function Data.CopyTable(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = Data.CopyTable(v) end
    return out
end

-- Fills missing keys of saved from defaults, recursively. Never overwrites a
-- saved value, except a non-table where the default is a table.
function Data.Fill(saved, defaults)
    for k, v in pairs(defaults) do
        local cur = saved[k]
        if cur == nil then
            saved[k] = Data.CopyTable(v)
        elseif type(v) == "table" then
            if type(cur) ~= "table" then
                saved[k] = Data.CopyTable(v)
            else
                Data.Fill(cur, v)
            end
        end
    end
    return saved
end

---------------------------------------------------------------------------
-- Load
---------------------------------------------------------------------------

-- Drops what an entry can't have: fields that aren't a text, a number or true/false.
-- Without a time or an amount it can be read, those are 0.
function Data.CleanEntry(e)
    for k, v in pairs(e) do
        local kind = type(v)
        if type(k) ~= "string" or (kind ~= "string" and kind ~= "number" and kind ~= "boolean")
                or v ~= v or v == math.huge or v == -math.huge then
            e[k] = nil
        end
    end
    e.t, e.c = tonumber(e.t) or 0, tonumber(e.c) or 0
end

local function byTime(list)
    local place = {}
    for i, e in ipairs(list) do place[e] = i end
    table.sort(list, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        return place[a] < place[b]
    end)
end

-- Brings a gold history from before version 2 up to date: `recent`, a list of 1,000
-- places written round and round with `pos` as the newest, becomes the plain
-- `list`. Every entry is kept. Nothing happens to one that is up to date.
function Data.UpgradeLedger(l)
    if type(l) ~= "table" or l.recent == nil then return end
    local old = type(l.recent) == "table" and l.recent or {}
    local from = type(old.list) == "table" and old.list or {}
    local places = {}
    for i, e in pairs(from) do
        if type(i) == "number" and type(e) == "table" then places[#places + 1] = i end
    end
    table.sort(places)
    local top = places[#places] or 0
    local pos = tonumber(old.pos)
    local known = pos ~= nil and pos >= 0 and pos <= top
    local list = {}
    local function take(e)
        Data.CleanEntry(e)
        list[#list + 1] = e
    end
    if known then
        for _, i in ipairs(places) do
            if i > pos then take(from[i]) end
        end
        for _, i in ipairs(places) do
            if i <= pos then take(from[i]) end
        end
    else
        for _, i in ipairs(places) do take(from[i]) end
    end
    local merged = false
    if type(l.list) == "table" then
        for _, e in ipairs(l.list) do
            if type(e) == "table" then
                take(e)
                merged = true
            end
        end
    end
    if merged or not known then byTime(list) end
    l.list = list
    l.recent = nil
end

-- migrations[n] turns a version n-1 table into version n.
local migrations = {}

migrations[2] = function(t)
    for _, c in pairs(type(t.chars) == "table" and t.chars or {}) do
        if type(c) == "table" then Data.UpgradeLedger(c.ledger) end
    end
end

local function migrate(t)
    local v = tonumber(t.version)
    if not v then
        if next(t) == nil then
            t.version = Data.SCHEMA   -- a fresh table
            return
        end
        v = 0
    end
    for n = v + 1, Data.SCHEMA do
        if migrations[n] then migrations[n](t) end
        t.version = n
    end
end

local function init()
    local saved = EmberSoulCoffersDaylightDB
    if type(saved) ~= "table" then
        saved = {}
        EmberSoulCoffersDaylightDB = saved
    end
    local v = tonumber(saved.version)
    if v and v > Data.SCHEMA then
        -- Work on a copy, so nothing we do is saved over newer data.
        Data.readOnly = true
        db = Data.CopyTable(saved)
        ns.Print("your saved data comes from a newer version of the plugin. Nothing new is saved this session.")
    else
        db = saved
        migrate(db)
    end
    Data.Fill(db, DEFAULTS)
    loadedArchiveDays = Data.ArchiveDays()
    Data.db = db
    Data.ready = true
    ns.Fire("DataReady", db)
end

-- With DaylightUI missing or refusing us the saved table is left untouched.
if not ns.idle or ns.idle == "old" then
    local function onAddonLoaded(_, name)
        if name ~= ADDON then return end
        ns.Off("ADDON_LOADED", onAddonLoaded)
        init()
    end
    ns.On("ADDON_LOADED", onAddonLoaded, "data load")
end

---------------------------------------------------------------------------
-- Who is logged in
---------------------------------------------------------------------------

local REGIONS = { [1] = "US", [2] = "KR", [3] = "EU", [4] = "TW", [5] = "CN" }

local function clean(v)
    if ns.IsSecret(v) or v == nil or v == "" then return nil end
    return v
end

-- "US", "EU"..., or nil if the game won't say.
function Data.Region()
    local name = clean(GetCurrentRegionName and GetCurrentRegionName())
    if type(name) == "string" then return name end
    local id = clean(GetCurrentRegion and GetCurrentRegion())
    return id and REGIONS[id] or nil
end

-- Whether names have a surname and are the only one of their kind in the whole region.
local function namesHaveSurname()
    return RegionalUniqueNamesEnabled ~= nil and RegionalUniqueNamesEnabled() == true
end

local function readIdentity()
    local name, second = UnitName("player")
    me.name = clean(name)
    me.surname = namesHaveSurname() and clean(second) or nil
    me.realm = clean(GetNormalizedRealmName and GetNormalizedRealmName())
    local className, classFile = UnitClass("player")
    me.class = clean(className)
    me.classFile = clean(classFile)
    me.faction = clean((UnitFactionGroup("player")))
    me.guid = clean((UnitGUID("player")))
    me.region = Data.Region()
end

-- The logged-in character: { name, surname, realm, class, classFile, faction, guid,
-- region }. Fields may be nil. Do not modify.
function Data.Me()
    return me
end

---------------------------------------------------------------------------
-- The market: one auction house for each ruleset in a region
---------------------------------------------------------------------------

-- key is stored, label is shown.
Data.RULESETS = {
    { key = "PvE", label = "PvE" },
    { key = "PvP", label = "PvP" },
    { key = "RP", label = "RP" },
    { key = "RPvP", label = "RP PvP" },
    { key = "Hardcore", label = "Hardcore" },
}

local function keyPart(s)
    return (tostring(s or ""):gsub("[%s%-]", ""))
end

-- "US-PvE".
function Data.MakeMarketKey(region, ruleset)
    return keyPart(region or "??") .. "-" .. keyPart(ruleset or "PvE")
end

-- "US-RPvP" -> "US RP PvP", for the player.
function Data.MarketLabel(key)
    if type(key) ~= "string" then return "not known yet" end
    local region, kind = key:match("^([^%-]*)%-(.+)$")
    if not region then return key end
    for _, r in ipairs(Data.RULESETS) do
        if r.key == kind then kind = r.label end
    end
    return region .. " " .. kind
end

function Data.MarketKey()
    return marketKey
end

-- True when the player set this character's market by hand.
function Data.MarketChosen()
    return chosen
end

-- The game's switch for each part of a ruleset, and the ruleset each mix of
-- "pvp" and "rp" makes.
-- UNVERIFIED: these switches are not in the generated docs for this build.
local RULE_NAMES = { hardcore = "HardcoreRuleset", pvp = "PvPRuleset", rp = "RPRuleset" }
local MIXES = { [0] = "PvE", [1] = "PvP", [2] = "RP", [3] = "RPvP" }

-- Is one of those switches on? nil when this client doesn't have it.
local function ruleOn(part)
    local id = Enum and Enum.GameRule and Enum.GameRule[RULE_NAMES[part]]
    if id == nil or not (C_GameRules and C_GameRules.IsGameRuleActive) then return nil end
    return C_GameRules.IsGameRuleActive(id) and true or false
end

-- The ruleset the game says we are on, or nil when it doesn't say. A client
-- with named realms has one auction house per realm, so its rules can't tell.
local function gameRuleset()
    local oneWorld = RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled()
    if not oneWorld then return nil end
    local pvp, rp = ruleOn("pvp"), ruleOn("rp")
    if pvp == nil or rp == nil then return nil end
    if ruleOn("hardcore") then return "Hardcore" end
    return MIXES[(pvp and 1 or 0) + (rp and 2 or 0)]
end

-- The market key by the game's rules, or nil.
function Data.GameMarket()
    local kind = gameRuleset()
    if not kind then return nil end
    return Data.MakeMarketKey(Data.Region(), kind)
end

---------------------------------------------------------------------------
-- The character's key
---------------------------------------------------------------------------

-- Finds this character's entry, else makes up a free key: name-realm, or
-- name-market where the game gives no realm. The entry is found by the game's
-- id for the character first, since the realm can read as empty on one login
-- and not on the next, and two characters can share a first name. Entries
-- copied from the old addon have no id: those go by name and class.
local function findCharKey()
    if not db or not me.name then return nil end
    if me.guid then
        for key, c in pairs(db.chars) do
            if type(c) == "table" and c.guid == me.guid then return key end
        end
    end
    local tail = me.realm or marketKey
    local wanted = tail and (me.name .. "-" .. tail)
    local best, bestSeen
    for key, c in pairs(db.chars) do
        if type(c) == "table" and c.guid == nil and c.name == me.name
                and (c.class == nil or c.class == me.classFile)
                and (c.realm == nil or me.realm == nil or c.realm == me.realm) then
            local seen = (key == wanted) and math.huge or tonumber(c.lastSeen) or 0
            if not best or seen > bestSeen then best, bestSeen = key, seen end
        end
    end
    if best then return best end
    if not wanted then return nil end
    if not me.guid then return wanted end
    local key, n = wanted, 1
    while db.chars[key] do
        n = n + 1
        key = wanted .. "-" .. n
    end
    return key
end

-- This character's key in db.chars, or nil while it can't be told.
function Data.CharKey()
    if not charKey then charKey = findCharKey() end
    return charKey
end

-- Everything that saves checks this first.
function Data.CanWrite()
    return Data.ready and not Data.readOnly and not ns.dead and not ns.idle
        and marketKey ~= nil and Data.CharKey() ~= nil
end

---------------------------------------------------------------------------
-- Per-character and per-market tables
---------------------------------------------------------------------------

-- This character's table, or nil. create = true makes it (only if CanWrite).
function Data.Char(create)
    local key = Data.CharKey()
    if not key then return nil end
    local c = db.chars[key]
    if type(c) ~= "table" then
        if not (create and Data.CanWrite()) then return nil end
        c = {}
        db.chars[key] = c
    end
    return c
end

local function touchChar()
    if not Data.CanWrite() then return end
    local c = Data.Char(true)
    c.name = me.name
    c.surname = me.surname or c.surname
    c.realm = me.realm or c.realm
    c.class = me.classFile or c.class
    c.faction = me.faction or c.faction
    c.guid = me.guid or c.guid
    c.market = marketKey
    c.marketChosen = chosen or nil
    c.lastSeen = time()
    db.forgotten[Data.CharKey()] = nil
end

---------------------------------------------------------------------------
-- Another character of the player's, by the name a letter has
---------------------------------------------------------------------------

-- Small letters for a name, the usual accented ones too.
local function small(text)
    text = text:gsub("\195([\128-\158])", function(c)
        return "\195" .. (c == "\151" and c or string.char(c:byte() + 32))
    end)
    return text:lower()
end

-- "Firstname Surname", "Firstname-Surname", "Name-Realm" or "Name" -> name, the rest | nil,
-- what is between them
local function nameParts(text)
    text = small(text):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    local first, between, rest = text:match("^([^ %-]+) ?([ %-]) ?(.+)$")
    if not first then return text end
    return first, rest, between
end

-- The character of the player's a letter is from or goes to, never the one you're on. -> its
-- key, or nil for a stranger. A name without a realm is on your own.
-- UNVERIFIED: how the game writes the name on a letter here, so every way it can is taken.
-- Until a character logged in with its surname saved, its first name has to do.
function Data.OwnChar(name)
    if not db or clean(name) == nil or type(name) ~= "string" then return nil end
    local first, rest, between = nameParts(name)
    local surnames, likely = namesHaveSurname(), nil
    for key, c in pairs(db.chars) do
        if key ~= Data.CharKey() and type(c) == "table" and type(c.name) == "string" then
            local cFirst, cRest = nameParts(c.name)
            if cFirst == first then
                local surname = type(c.surname) == "string" and small(c.surname) or cRest
                local realm = type(c.realm) == "string" and c.realm or nil
                if not rest then
                    if surnames or not realm or not me.realm or realm == me.realm then return key end
                elseif surname and (rest == surname or rest:match("^[^%-]+") == surname) then
                    return key
                elseif realm and between == "-" and keyPart(rest) == small(keyPart(realm)) then
                    return key
                elseif surnames and not surname then
                    likely = key
                end
            end
        end
    end
    return likely
end

-- Characters on the current market, me first, then by name. c is nil for me
-- until my table exists. Never creates a table. With another market's key: those on that
-- one. A character whose market isn't known yet counts on every one.
-- -> { { charKey, name, class (classFile), isMe, c }, ... }
function Data.CharsOnMarket(other)
    local out = {}
    if not db then return out end
    local market, myKey = Data.MarketKey(), Data.CharKey()
    if other == market then other = nil end
    local function entry(key, c)
        local mine = key == myKey
        local name = c and type(c.name) == "string" and c.name or mine and me.name
            or key:match("^([^%-]+)") or key
        local class = c and type(c.class) == "string" and c.class or mine and me.classFile or nil
        return { charKey = key, name = name, class = class, isMe = mine, c = c }
    end
    local others = {}
    for key, c in pairs(db.chars) do
        if key ~= myKey and type(key) == "string" and type(c) == "table"
                and (c.market == nil or c.market == (other or market)) then
            others[#others + 1] = entry(key, c)
        end
    end
    table.sort(others, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.charKey < b.charKey
    end)
    if myKey and not other then
        local mine = db.chars[myKey]
        out[1] = entry(myKey, type(mine) == "table" and mine or nil)
    end
    for i = 1, #others do out[#out + 1] = others[i] end
    return out
end

-- The current market's table { items }, or nil. create = true makes it (only
-- if CanWrite).
function Data.Market(create)
    local key = Data.MarketKey()
    if not key then return nil end
    local m = db.markets[key]
    if type(m) ~= "table" then
        if not (create and Data.CanWrite()) then return nil end
        m = {}
        db.markets[key] = m
    end
    if type(m.items) ~= "table" then m.items = {} end
    return m
end

---------------------------------------------------------------------------
-- Client facts
---------------------------------------------------------------------------

-- The auction house's share of a sale, as a fraction (0.05).
function Data.Cut()
    local pct = db and tonumber(db.client.ahCutPct) or DEFAULTS.client.ahCutPct
    return pct / 100
end

---------------------------------------------------------------------------
-- Time
---------------------------------------------------------------------------

-- Days from 1 January 1970 to a calendar date.
local function dayNumber(y, m, d)
    if m <= 2 then y, m = y - 1, m + 12 end
    return 365 * y + floor(y / 4) - floor(y / 100) + floor(y / 400) + floor((153 * (m - 3) + 2) / 5) + d - 719469
end

local QUARTER = 900      -- clocks everywhere change day, and to summer time, on a quarter of an hour
local MAX_QUARTERS = 4000
local dayAt, dayCount = {}, 0   -- quarter of an hour -> its day

-- The day of a time on the player's own clock, as a whole number that goes up by
-- one each midnight: day * 86400 is that date at 0:00 in UTC, and day 0 was a
-- Thursday. t nil: now.
function Data.Day(t)
    t = t or time()
    local quarter = floor(t / QUARTER)
    local day = dayAt[quarter]
    if day then return day end
    -- Outside these years the clock functions give up; so does a nonsense time.
    local c = t >= DAY and t < 32503680000 and date("*t", quarter * QUARTER)
    day = c and dayNumber(c.year, c.month, c.day) or floor(t / DAY)
    if dayCount >= MAX_QUARTERS then dayAt, dayCount = {}, 0 end
    dayAt[quarter], dayCount = day, dayCount + 1
    return day
end

function Data.Week(day)
    return floor((day or Data.Day()) / 7)
end

---------------------------------------------------------------------------
-- Pruning
---------------------------------------------------------------------------

local keepChecks = {}

-- fn(itemID) -> true to keep the prices of an item nobody has seen for long.
function Data.AddKeepCheck(fn)
    keepChecks[#keepChecks + 1] = fn
end

function Data.IsKept(itemID)
    for i = 1, #keepChecks do
        if keepChecks[i](itemID) then return true end
    end
    return false
end

-- Puts one price into a weekly list: the week's lowest min and highest qty.
local function foldWeek(list, week, minc, qty)
    local i = #list - 2
    while i >= 1 and list[i] > week do i = i - 3 end
    if i >= 1 and list[i] == week then
        if minc < list[i + 1] then list[i + 1] = minc end
        if qty > list[i + 2] then list[i + 2] = qty end
        return
    end
    table.insert(list, i + 3, week)
    table.insert(list, i + 4, minc)
    table.insert(list, i + 5, qty)
end

-- The points of a saved history, without those a damaged file spoiled | nil: none.
local function sound(list)
    if type(list) ~= "table" then return nil end
    local whole = #list % 3 == 0
    for i = 1, #list do whole = whole and type(list[i]) == "number" end
    if whole then return list end
    local kept = {}
    for i = 1, #list, 3 do
        local day, minc, qty = list[i], list[i + 1], list[i + 2]
        if type(day) == "number" and type(minc) == "number" and type(qty) == "number" then
            local n = #kept
            kept[n + 1], kept[n + 2], kept[n + 3] = day, minc, qty
        end
    end
    return kept[1] and kept or nil
end

-- Folds an item's days before `cut` into weeks and drops weeks before
-- `oldest`. The price that still held on `cut` becomes its first daily point,
-- so the days after it read the same as before.
local function foldItem(row, cut, oldest)
    local h = sound(row.h)
    local w = sound(row.w) or {}
    row.h = h
    if h and h[1] and h[1] < cut then
        local lastDay = max(Data.Day(tonumber(row.t)), h[#h - 2] or 0)
        local kept = {}
        for i = 1, #h, 3 do
            local day, minc, qty = h[i], h[i + 1], h[i + 2]
            if day and minc and qty then
                local nextDay = h[i + 3]
                if day < cut then
                    local last = max(day, min((nextDay or lastDay + 1) - 1, cut - 1))
                    for week = max(Data.Week(day), oldest), Data.Week(last) do
                        foldWeek(w, week, minc, qty)
                    end
                    if lastDay >= cut and (not nextDay or nextDay > cut) then
                        kept[1], kept[2], kept[3] = cut, minc, qty
                    end
                else
                    local n = #kept
                    kept[n + 1], kept[n + 2], kept[n + 3] = day, minc, qty
                end
            end
        end
        row.h = kept
    end
    if w[1] and w[1] < oldest then
        local kept = {}
        for i = 1, #w, 3 do
            if w[i] >= oldest then
                local n = #kept
                kept[n + 1], kept[n + 2], kept[n + 3] = w[i], w[i + 1], w[i + 2]
            end
        end
        w = kept
    end
    row.w = w[1] and w or nil
end

-- How many days of daily prices are kept, on every market.
function Data.HistoryDays()
    return db and tonumber(db.history.days) or DEFAULTS.history.days
end

-- False when nothing may be saved.
function Data.SetHistoryDays(days)
    if not db or Data.readOnly or type(days) ~= "number" then return false end
    db.history.days = floor(days)
    return true
end

-- How many ledger entries each character keeps before the oldest are archived.
function Data.LedgerKeep()
    local n = db and tonumber(db.ledger.keep) or DEFAULTS.ledger.keep
    if n ~= n then n = DEFAULTS.ledger.keep end
    return max(Data.KEEP_MIN, min(Data.KEEP_MAX, floor(n / 1000 + 0.5) * 1000))
end

-- False when nothing may be saved.
function Data.SetLedgerKeep(n)
    if not db or Data.readOnly or type(n) ~= "number" or n ~= n then return false end
    db.ledger.keep = max(Data.KEEP_MIN, min(Data.KEEP_MAX, floor(n / 1000 + 0.5) * 1000))
    if ns.Ledger.Tidy then ns.Ledger.Tidy("limit") end
    return true
end

-- How many days archived entries are kept. 0: forever.
function Data.ArchiveDays()
    local n = db and tonumber(db.ledger.archiveDays)
    if not n or n ~= n or n < 0 then n = DEFAULTS.ledger.archiveDays end
    return floor(n)
end

-- The same for deleting them now: a shorter time waits for the next login, so the
-- longer of the one set and the one this login began with.
function Data.ArchiveDeleteDays()
    local n = Data.ArchiveDays()
    if n == 0 or loadedArchiveDays == 0 then return 0 end
    return max(n, loadedArchiveDays or n)
end

-- A shorter time takes effect at the next login. False when nothing may be saved.
function Data.SetArchiveDays(n)
    if not db or Data.readOnly or type(n) ~= "number" or not (n >= 0 and n < math.huge) then return false end
    db.ledger.archiveDays = floor(n)
    return true
end

-- Prunes one market's history over many frames, then calls done().
function Data.PruneMarket(marketKey, done)
    if not Data.CanWrite() then return end
    local m = db.markets[marketKey or Data.MarketKey()]
    if type(m) ~= "table" or type(m.items) ~= "table" then
        if done then done() end
        return
    end
    local items, now = m.items, time()
    local today = Data.Day(now)
    local cut = today - max(14, Data.HistoryDays())
    local oldest = Data.Week(cut) - Data.KEEP_WEEKS
    return ns.SpreadPairs(items, 200, function(itemID, row)
        local seenAt = type(row) == "table" and tonumber(row.t)
        if not seenAt or (now - seenAt > Data.EXPIRE_DAYS * DAY and not Data.IsKept(itemID)) then
            items[itemID] = nil
            return
        end
        foldItem(row, cut, oldest)
    end, done and function() done() end, "price clean-up")
end

-- Every market, the current one first.
local function pruneAll()
    local queue = { Data.MarketKey() }
    for key in pairs(db.markets) do
        if key ~= queue[1] then queue[#queue + 1] = key end
    end
    local i = 0
    local function nextMarket()
        i = i + 1
        if queue[i] then Data.PruneMarket(queue[i], nextMarket) end
    end
    nextMarket()
end

-- Removes what the ledger can't read from one of its tables: t[key] and t[key][key2]
-- have to be tables (deep) or numbers, and nothing empty stays.
local function pruneDays(t, deep)
    for day, d in pairs(t) do
        if type(d) ~= "table" or type(day) ~= "number" then
            t[day] = nil
        else
            for key, v in pairs(d) do
                if type(v) ~= (deep and "table" or "number") then d[key] = nil end
            end
            if next(d) == nil then t[day] = nil end
        end
    end
end

-- Tidies this character's gold history: removes only parts the ledger can't read
-- (days, sources, zones or entries that aren't tables) and the totals of items
-- nobody follows. Day totals are kept for good. An archived part is never touched
-- here, whatever is in it.
function Data.PruneLedger()
    if not Data.CanWrite() then return end
    local followed = db.followed
    for id, at in pairs(followed) do
        if type(id) ~= "number" or type(at) ~= "number" then followed[id] = nil end
    end
    local c = Data.Char(false)
    local l = c and c.ledger
    if type(l) ~= "table" then return end
    Data.UpgradeLedger(l)
    if type(l.days) == "table" then pruneDays(l.days, true) end
    if type(l.zones) == "table" then
        for day, zones in pairs(l.zones) do
            if type(day) ~= "number" or type(zones) ~= "table" then
                l.zones[day] = nil
            else
                for name, ways in pairs(zones) do
                    if type(name) ~= "string" or type(ways) ~= "table" then zones[name] = nil end
                end
                if next(zones) == nil then l.zones[day] = nil end
            end
        end
    end
    if type(l.items) == "table" then
        for id, days in pairs(l.items) do
            if type(days) ~= "table" or not followed[id] then l.items[id] = nil else pruneDays(days, true) end
        end
    end
    if type(l.list) == "table" then
        local n, good = 0, 0
        for i, e in pairs(l.list) do
            n = n + 1
            if type(i) == "number" and type(e) == "table" and type(e.t) == "number" then good = good + 1 end
        end
        if n ~= #l.list or good ~= n then
            -- Holes or junk in it: what can be read, in its old order.
            local places, list = {}, {}
            for i, e in pairs(l.list) do
                if type(i) == "number" and type(e) == "table" then places[#places + 1] = i end
            end
            table.sort(places)
            for _, i in ipairs(places) do
                Data.CleanEntry(l.list[i])
                list[#list + 1] = l.list[i]
            end
            l.list = list
        end
    end
end

---------------------------------------------------------------------------
-- Resets (the options' buttons). Each returns false when nothing may be saved.
---------------------------------------------------------------------------

-- Every market's price history.
function Data.ResetPrices()
    if not Data.CanWrite() then return false end
    for key, m in pairs(db.markets) do
        if type(m) == "table" and type(m.items) == "table" then
            wipe(m.items)
        else
            db.markets[key] = nil
        end
    end
    ns.Fire("DataReset", "prices")
    ns.Fire("PricesUpdated", Data.MarketKey(), nil)
    return true
end

-- Every character's gold history: totals, entries, the archive, items' totals and
-- the session. Gold on hand, waiting mail, followed items and the goal stay.
function Data.ResetGold()
    if not Data.CanWrite() then return false end
    for _, c in pairs(db.chars) do
        if type(c) == "table" then c.ledger, c.session = nil, nil end
    end
    ns.Fire("DataReset", "gold")
    return true
end

function Data.ResetShopping()
    if not Data.CanWrite() then return false end
    for _, list in pairs(db.shopping) do
        if type(list) == "table" then wipe(list) end
    end
    ns.Fire("DataReset", "shopping")
    ns.Fire("ShoppingChanged")
    return true
end

---------------------------------------------------------------------------
-- Forgetting a character
---------------------------------------------------------------------------

-- Deletes everything saved for one character: its gold and its history, items, professions,
-- auctions and mail. -> true | false, why. One that logs in again starts over.
function Data.ForgetChar(key)
    if not Data.CanWrite() then return false, "Nothing can be saved right now." end
    if key == Data.CharKey() then return false, "You're on this character." end
    local c = key ~= nil and db.chars[key]
    if type(c) ~= "table" then return false, "Nothing is saved for this character." end
    db.chars[key] = nil
    db.forgotten[key] = { name = c.name, realm = c.realm, class = c.class, at = time() }
    local goal = type(db.goal) == "table" and db.goal.char == key and db.goal
    if goal then
        -- Every character on its auction house saves for it from now on.
        goal.char, goal.market = nil, goal.market or c.market
    end
    if db.shopping.from == key then db.shopping.from = nil end
    ns.Fire("CharForgotten", key)
    if goal then ns.Fire("GoalChanged") end
    ns.Fire("LedgerChanged", key)
    if ns.Ledger.Tidy then ns.Ledger.Tidy() end   -- there may be room for older entries now
    return true
end

-- Whether a character the old addon has (c, under this key) is one the player let go.
function Data.IsForgotten(key, c)
    if db.forgotten[key] then return true end
    for _, f in pairs(db.forgotten) do
        if type(f) == "table" and f.name ~= nil and f.name == c.name and (f.class == nil or c.class == nil or f.class == c.class)
                and (f.realm == nil or c.realm == nil or f.realm == c.realm) then
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Size
---------------------------------------------------------------------------

local memoryKB, memoryAt

-- The plugin's memory in KB, our best sign of the saved data's size. Asking
-- the game is slow, so the answer is kept for a minute.
function Data.MemoryKB()
    if not memoryAt or GetTime() - memoryAt > 60 then
        UpdateAddOnMemoryUsage()
        memoryKB = tonumber(GetAddOnMemoryUsage(ADDON)) or 0
        memoryAt = GetTime()
    end
    return memoryKB
end

-- How many items have prices on the current market.
function Data.CountItems()
    local m, n = Data.Market(false), 0
    if m then for _ in pairs(m.items) do n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- Login: settling the market and the character
---------------------------------------------------------------------------

local function announce()
    if told or not Data.MarketKey() or not Data.CharKey() then return end
    told = true
    ns.Fire("PlayerReady", me)
    -- A little after login, when nothing else is busy.
    ns.After(20, function()
        if not Data.CanWrite() then return end
        Data.PruneLedger()
        pruneAll()
        if ns.Ledger.Tidy then ns.Ledger.Tidy("login") end
    end, "clean-up")
end

-- Changes this character's market. byHand: the player picked it, so the game's
-- own answer no longer changes it.
function Data.SetMarket(key, byHand)
    if not db or type(key) ~= "string" or key == "" then return false end
    if byHand then chosen = true end
    local old = marketKey
    marketKey = key
    touchChar()
    if old ~= key then ns.Fire("MarketChanged", key, old) end
    announce()
    return true
end

-- Who is logged in, and the market this character was on last.
local function recall()
    readIdentity()
    local c = Data.Char(false)
    if not c or marketKey then return end
    if type(c.market) == "string" then
        marketKey, chosen = c.market, c.marketChosen == true
    end
end

-- Takes the game's answer, unless the player picked a market. -> true if a
-- market is settled for this character now.
local settled = false
local function settle()
    if not db then return false end
    if not me.name then recall() end
    local key = chosen and marketKey or Data.GameMarket()
    if key then
        settled = true
        Data.SetMarket(key)
    end
    return settled
end

-- Back to the game's answer. False when the game doesn't give one.
function Data.UseGameMarket()
    local key = Data.GameMarket()
    if not db or not key then return false end
    chosen = false
    return Data.SetMarket(key)
end

-- The game hasn't said yet: this character's last market. With none, keep trying
-- for a while, since its answer can come well after login, then ask the player.
-- Never another character's market, which can be on another auction house.
local FIRST_TRY, NEXT_TRY, LAST_TRY = 10, 5, 45      -- seconds after login
local function settleAnyway(waited)
    if settle() then return end
    if marketKey then return Data.SetMarket(marketKey) end
    if waited < LAST_TRY then
        return ns.After(NEXT_TRY, function() settleAnyway(waited + NEXT_TRY) end, "market fallback")
    end
    ns.Print("the game didn't say which auction house you're on. Type /coffers market PvE (or PvP, RP, RPvP, Hardcore).")
end

if not ns.idle then
    ns.On("PLAYER_LOGIN", function()
        recall()
        ns.After(FIRST_TRY, function() settleAnyway(FIRST_TRY) end, "market fallback")
    end, "data login")

    -- The rules may not be in yet when the world appears, so wait a moment.
    -- UNVERIFIED: that they are right by then. GAME_RULES_CHANGED corrects it.
    local function soon() ns.Debounce("market", 1, settle, "market") end
    ns.On("PLAYER_ENTERING_WORLD", soon, "market")
    ns.On("GAME_RULES_CHANGED", soon, "market")

    ns.RegisterSlash("market", function(rest)
        rest = string.lower(rest or ""):gsub("[%s%-]", "")
        if rest == "auto" then
            if Data.UseGameMarket() then return ns.Print("market: %s, as the game says.", Data.MarketLabel(Data.MarketKey())) end
            return ns.Print("the game doesn't say which auction house you're on.")
        end
        for _, r in ipairs(Data.RULESETS) do
            if string.lower(r.key) == rest then
                Data.SetMarket(Data.MakeMarketKey(Data.Region(), r.key), true)
                return ns.Print("market set to %s.", Data.MarketLabel(Data.MarketKey()))
            end
        end
        ns.Print("market: %s. To change it: /coffers market PvE, PvP, RP, RPvP, Hardcore or auto.",
            Data.MarketLabel(Data.MarketKey()))
    end, "show or set your auction house's ruleset")
end

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("data", function(add)
    if not db then return add("saved data not loaded") end
    add("schema %s (code %d), read-only: %s, can write: %s", tostring(db.version), Data.SCHEMA,
        tostring(Data.readOnly), tostring(Data.CanWrite()))
    add("market: %s, by hand: %s, the game says: %s, region: %s", tostring(Data.MarketKey()),
        tostring(Data.MarketChosen()), tostring(Data.GameMarket()), tostring(Data.Region()))
    add("name '%s', realm '%s', key '%s'", tostring(me.name), tostring(me.realm), tostring(Data.CharKey()))
    for key, m in pairs(db.markets) do
        local items, numbers = 0, 0
        for _, row in pairs(type(m) == "table" and type(m.items) == "table" and m.items or {}) do
            items = items + 1
            if type(row) == "table" then
                numbers = numbers + #(type(row.h) == "table" and row.h or {}) + #(type(row.w) == "table" and row.w or {})
            end
        end
        add("prices %s: %d items, %d history points", tostring(key), items, numbers / 3)
    end
    local names = {}
    for _, e in ipairs(Data.CharsOnMarket()) do names[#names + 1] = e.name .. (e.isMe and "*" or "") end
    add("characters here (* me): %s", #names > 0 and table.concat(names, ", ") or "none")
    add("memory: %.1f MB; old data copied: %s", Data.MemoryKB() / 1024, tostring(db.import.done == true))
end)
