-- EmberSoul Coffers: the copy from the old addon (GPL-3.0, see Core.lua).
--
-- Runs only while the old EmberSoul Coffers is loaded (ns.idle == "old"); the
-- rest of the plugin then does nothing, so two ledgers never run together.
--   * Reads EmberSoulCoffersDB and never writes to it.
--   * Every login with the old addon on copies all of it again and replaces what
--     the last copy made. The first time the plugin runs by itself closes that
--     (import.used): from then on our table holds data of its own.
--   * A plugin that ran by itself before anything was copied gets one copy put
--     under its own data: nothing it already has is replaced, and a character the player
--     had it forget stays away.
--   * Converts into tables of its own, a little each frame, and puts them into
--     our saved table in one go at the end. Interrupted before that, nothing was
--     changed and the next login starts over. import.done is set last.
--   * Vendor prices aren't copied: the old addon also saved those of items a
--     vendor has only a few of. They are learned again at vendors.
--   * Afterwards asks the player to switch the old addon off and reload.
--
-- db.import = { done = copied at least once, at = when, used = the plugin ran }

local ADDON, ns = ...
local Import, Data = ns.Import, ns.Data

if not ns.idle then
    ns.Listen("DataReady", function(db) db.import.used = true end, "copy: closed")
end
if ns.idle ~= "old" then return end

local ITEMS_PER_FRAME = 150
local CHAR_FIELDS = { "name", "realm", "class", "faction", "lastSeen", "inv", "money", "moneyAt",
                      "ledger", "mailWaiting", "auctions", "prof", "lastProf" }

local floor = math.floor
local copy = Data.CopyTable

local old                 -- EmberSoulCoffersDB
local stage               -- what has been converted so far
local since               -- when this session's copy began
local replaced = false    -- this session's copy is the whole of our data
local copied = {}         -- charKey -> old charKey: characters a copy under our own data added
local finished = false    -- nothing left to copy, so the player can be told
local copiedNow = false   -- this session's copy is in
local loggedIn = false
local skipped = 0         -- entries that couldn't be read

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function num(v)
    if type(v) ~= "number" or v ~= v or v < 0 then return nil end
    return v
end

local function tbl(v)
    return type(v) == "table" and v or {}
end

-- "US-RPPvP" -> "US-RPvP", and the region filled in where the old addon had
-- none ("??"). nil for something that isn't a key.
local function marketKey(key)
    if type(key) ~= "string" or key == "" then return nil end
    key = key:gsub("%-RPPvP", "-RPvP")
    if key:sub(1, 3) == "??-" then key = (Data.Region() or "??") .. key:sub(3) end
    return key
end

-- The old addon named a character without a realm "Name-<market key>".
local function newCharKey(key)
    if type(key) ~= "string" then return nil end
    local name, rest = key:match("^([^%-]+)%-(.+%-.+)$")
    return name and (name .. "-" .. marketKey(rest)) or key
end

---------------------------------------------------------------------------
-- Prices: { cur = { min, qty, at }, d = { [day] = { min, qty } }, w = { [week] =
-- { min, qty } }, n } becomes the compact item described in Data.lua
---------------------------------------------------------------------------

-- A keyed table of points as a flat ascending list. changesOnly leaves out a
-- point equal to the one before it. A point saved without a quantity gets -1, not
-- known; with changesOnly so do the unseen days before it, which would otherwise
-- read as the known quantity still standing.
local function flat(points, changesOnly)
    local keys, out = {}, {}
    for key, p in pairs(tbl(points)) do
        if num(key) and type(p) == "table" and num(p[1]) then keys[#keys + 1] = key end
    end
    table.sort(keys)
    local lastMin, lastQty, lastKey
    for _, key in ipairs(keys) do
        local minc = floor(points[key][1])
        local listed = floor(num(points[key][2]) or -1)
        if changesOnly and listed == -1 and lastQty and lastQty ~= -1 and lastKey + 1 < key then
            local n = #out
            out[n + 1], out[n + 2], out[n + 3] = floor(lastKey) + 1, lastMin, -1
            lastQty = -1
        end
        if not changesOnly or minc ~= lastMin or listed ~= lastQty then
            local n = #out
            out[n + 1], out[n + 2], out[n + 3] = floor(key), minc, listed
        end
        lastMin, lastQty, lastKey = minc, listed, key
    end
    return out, keys[#keys]
end

-- -> the compact item, or nil when nothing in it can be used.
function Import.Item(row)
    if type(row) ~= "table" then return nil end
    local cur = tbl(row.cur)
    local minc, qty, at = num(cur[1]), num(cur[2]), num(cur[3])
    local h, lastDay = flat(row.d, true)
    local w = flat(row.w, false)
    if not minc then
        minc, qty = h[#h - 1], num(h[#h])
        if not minc then return nil end
    end
    if not at then
        if not lastDay then return nil end
        at = lastDay * 86400
    end
    return {
        m = floor(minc), q = qty and floor(qty) or nil, t = floor(at), n = floor(num(row.n) or 1),
        h = h, w = w[1] and w or nil,
    }
end

-- When an old row was last seen, or 0.
local function seenAt(row)
    local at = num(tbl(row.cur)[3])
    if at then return at end
    local last = 0
    for day in pairs(tbl(row.d)) do
        if num(day) and day > last then last = day end
    end
    return last * 86400
end

-- Two old rows of one item as one: the price seen last, and the days and weeks
-- of both. Where both have one, the row seen last wins.
local function mergeRows(a, b)
    if seenAt(b) < seenAt(a) then a, b = b, a end   -- b is the newer one
    local function both(field)
        local out = {}
        for _, row in ipairs({ a, b }) do
            for key, p in pairs(tbl(row[field])) do
                if num(key) and type(p) == "table" and num(p[1]) then out[key] = p end
            end
        end
        return out
    end
    local cur = tbl(b.cur)
    return {
        cur = num(cur[1]) and cur or { nil, nil, seenAt(b) },
        d = both("d"), w = both("w"), n = (num(a.n) or 1) + (num(b.n) or 1),
    }
end

-- A compact item as an old row, with every day it covers written out. The old
-- addon's days are UTC days; they are kept as they are (see Data.lua).
local function asRow(item)
    local h, w = tbl(item.h), tbl(item.w)
    local at = num(item.t) or 0
    local row = { cur = { item.m, item.q, at }, d = {}, w = {}, n = item.n }
    for i = 1, #h, 3 do
        local last = h[i + 3] and h[i + 3] - 1 or math.max(h[i], Data.Day(at))
        for day = h[i], last do row.d[day] = { h[i + 1], h[i + 2] } end
    end
    for i = 1, #w, 3 do row.w[w[i]] = { w[i + 1], w[i + 2] } end
    return row
end

-- The new market key -> the old names that become it.
local function marketNames()
    local out = {}
    for name in pairs(tbl(old.markets)) do
        local key = marketKey(name)
        if key then
            out[key] = out[key] or {}
            table.insert(out[key], name)
        end
    end
    return out
end

-- One item out of every old market in names, or nil when nothing can be used.
local function itemFrom(names, id)
    local row
    for _, name in ipairs(names) do
        local r = tbl(tbl(old.markets[name]).items)[id]
        if type(r) == "table" then row = row and mergeRows(row, r) or r end
    end
    return Import.Item(row)
end

---------------------------------------------------------------------------
-- The smaller tables
---------------------------------------------------------------------------

local function convertChar(c)
    local out = {}
    for _, field in ipairs(CHAR_FIELDS) do out[field] = copy(c[field]) end
    out.market = marketKey(c.market)
    Data.UpgradeLedger(out.ledger)   -- the old addon saves its entries the way version 1 did
    return out
end

-- The old addon gave everyone "Match the market" as the default rule. Here no
-- rule applies until the player picks one, so that default isn't carried over;
-- any other default is one they chose.
local function convertDefaults(rules)
    local from = tbl(old.ruleDefaults)
    local out = { default = false, byClass = copy(tbl(from.byClass)) }
    local rule = type(from.default) == "string" and rules[from.default]
    if type(rule) == "table" and not (rule.mode == "match" and (rule.floor or "none") == "none") then
        out.default = from.default
    end
    return out
end

local function convertSmall()
    local shop, client = tbl(old.shopping), tbl(old.client)
    local settings = tbl(old.settings)
    stage.costBasis = copy(tbl(old.costBasis))
    stage.rules = copy(tbl(old.rules))
    stage.ruleGroups = copy(tbl(old.ruleGroups))
    stage.ruleDefaults = convertDefaults(stage.rules)
    stage.items = {}
    for id, qty in pairs(tbl(shop.items)) do
        if num(id) and num(qty) and qty > 0 then stage.items[id] = floor(qty) end
    end
    stage.recipes = {}
    for _, e in ipairs(tbl(shop.queue)) do
        if type(e) == "table" and num(e.recipeID) and num(e.count) and e.count > 0 then
            stage.recipes[#stage.recipes + 1] =
                { recipeID = e.recipeID, charKey = newCharKey(e.charKey), count = floor(e.count) }
        end
    end
    stage.deposit = copy(tbl(client.deposit))
    if settings.ahCutMeasured == true and num(settings.ahCutPct) then stage.cut = settings.ahCutPct end
end

---------------------------------------------------------------------------
-- Putting it all into our table: one call, no waiting in between
---------------------------------------------------------------------------

-- Keys of `from` that `to` doesn't have.
local function addMissing(to, from)
    for k, v in pairs(from) do
        if to[k] == nil then to[k] = v end
    end
end

-- Whether the plugin has run by itself, so our table holds data of its own. Only
-- a character it saw itself has the game's id.
local function ranBefore()
    local db = Data.db
    if db.import.used then return true end
    for _, c in pairs(db.chars) do
        if type(c) == "table" and c.guid then return true end
    end
    return false
end

-- Everything but prices and characters, in place of what is there.
local function putSmall(db)
    db.costBasis = stage.costBasis
    db.rules, db.ruleGroups, db.ruleDefaults = stage.rules, stage.ruleGroups, stage.ruleDefaults
    db.shopping = { recipes = stage.recipes, items = stage.items, removed = {}, pending = {} }
    db.client = { deposit = stage.deposit, ahCutPct = stage.cut or 5, ahCutMeasured = stage.cut ~= nil }
end

-- The copy is all our table holds.
local function replaceAll(db)
    db.markets = {}
    for key, items in pairs(stage.markets) do db.markets[key] = { items = items } end
    db.chars = stage.chars
    db.vendor = {}
    putSmall(db)
end

-- The copy goes under what we already have.
local function addUnder(db)
    for key, items in pairs(stage.markets) do
        local m = db.markets[key]
        if type(m) ~= "table" then
            m = {}
            db.markets[key] = m
        end
        if type(m.items) ~= "table" then m.items = {} end
        for id, item in pairs(items) do
            local ours = m.items[id]
            if type(ours) == "table" then
                item = Import.Item(mergeRows(asRow(item), asRow(ours))) or ours
            end
            m.items[id] = item
        end
    end
    for key, c in pairs(stage.chars) do
        if type(db.chars[key]) == "table" then
            addMissing(db.chars[key], c)
        else
            db.chars[key] = c
            copied[key] = stage.charFrom[key]
        end
    end
    addMissing(db.costBasis, stage.costBasis)
    -- Rules, groups and defaults name each other, so they come as one set.
    if next(db.rules) == nil and next(db.ruleGroups) == nil then
        db.rules, db.ruleGroups, db.ruleDefaults = stage.rules, stage.ruleGroups, stage.ruleDefaults
    end
    addMissing(db.shopping.items, stage.items)
    if #db.shopping.recipes == 0 then db.shopping.recipes = stage.recipes end
    addMissing(db.client.deposit, stage.deposit)
    if stage.cut and not db.client.ahCutMeasured then
        db.client.ahCutPct, db.client.ahCutMeasured = stage.cut, true
    end
end

local function commit()
    local db = Data.db
    replaced = not ranBefore()
    if replaced then replaceAll(db) else addUnder(db) end
    db.import.at = time()
    db.import.done = true
    return true
end

-- Whether an old row says something else now than the item copied from it. When nobody
-- sells an item any more the old addon only sets its amount to 0, not the time.
local function differs(row, item)
    if type(item) ~= "table" then return true end
    local cur = tbl(row.cur)
    local minc, qty = num(cur[1]), num(cur[2])
    return minc ~= nil and (floor(minc) ~= item.m or (qty and floor(qty)) ~= item.q)
end

-- What the old addon recorded since this session's copy began. It goes on
-- recording until the reload, which may be its last: the characters, the small
-- tables and the prices seen or changed since are taken once more. Under data of our own
-- only the characters the copy added are.
local function refresh()
    local db = Data.db
    if not replaced then
        for key, from in pairs(copied) do
            local c = tbl(old.chars)[from]
            if type(c) == "table" then db.chars[key] = convertChar(c) end
        end
        return
    end
    stage = {}
    convertSmall()
    putSmall(db)
    for key, c in pairs(tbl(old.chars)) do
        local newKey = type(c) == "table" and newCharKey(key)
        if newKey then db.chars[newKey] = convertChar(c) end
    end
    for key, names in pairs(marketNames()) do
        local m = db.markets[key]
        if not m then
            m = { items = {} }
            db.markets[key] = m
        end
        for _, name in ipairs(names) do
            for id, row in pairs(tbl(tbl(old.markets[name]).items)) do
                if num(id) and type(row) == "table" and (seenAt(row) >= since or differs(row, m.items[id])) then
                    m.items[id] = itemFrom(names, id) or m.items[id]
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Telling the player
---------------------------------------------------------------------------

-- Runs inside the player's click on Yes. The character's id is left out, so the
-- old addon goes off for every character.
local function switchOff()
    C_AddOns.DisableAddOn(ns.OLD_ADDON)
end

local asked = false
local function tell()
    if asked or not finished or not loggedIn then return end
    asked = true
    local copiedText = copiedNow and "Your data from the old EmberSoul Coffers is copied. "
        or Data.db.import.done and "Your old data was copied before; what the old addon records now isn't. " or ""
    ns.Print("%sSwitch the old EmberSoul Coffers off in the AddOns list, then type /reload. Until then this plugin does nothing.", copiedText)
    if skipped > 0 then ns.Print("%d old entries couldn't be read and were left out.", skipped) end
    -- reload = true: addons may not reload the game themselves, so the box puts
    -- the game's own /reload under Yes.
    local ask = ns.D.Ask
    if type(ask) == "function" then
        ask({
            text = copiedText .. "The old EmberSoul Coffers is still on, and the two can't run together. Switch it off and reload now?",
            yes = "Switch off and reload", no = "Later", reload = true,
            onYes = ns.Guard(switchOff, "switch the old addon off"),
        })
    end
end

---------------------------------------------------------------------------
-- The copy
---------------------------------------------------------------------------

-- All or nothing: gold history left out now could never be added later.
local function failed()
    stage = nil
    ns.Print("the old data couldn't be copied. It's tried again at your next login. The old data is untouched.")
end

local function finish()
    if ns.Call(commit, "copy: save") ~= true then return failed() end
    stage = nil
    finished, copiedNow = true, true
    tell()
end

local function copyChars()
    ns.SpreadPairs(tbl(old.chars), 1, function(key, c)
        local newKey = type(c) == "table" and newCharKey(key)
        if not newKey or Data.IsForgotten(newKey, c) then return end
        stage.chars[newKey] = convertChar(c)
        stage.charFrom[newKey] = key
    end, function(handle)
        if handle.errors > 0 then return failed() end
        finish()
    end, "copy: characters")
end

-- list: one { key, name, names } for each old market.
local function copyMarkets(list, i)
    local e = list[i]
    if not e then return copyChars() end
    local items = stage.markets[e.key] or {}
    stage.markets[e.key] = items
    ns.SpreadPairs(tbl(tbl(old.markets[e.name]).items), ITEMS_PER_FRAME, function(id)
        if items[id] then return end   -- taken with another old name of this market
        local item = num(id) and itemFrom(e.names, id)
        if item then items[id] = item else skipped = skipped + 1 end
    end, function(handle)
        if handle.errors > 0 then return failed() end
        copyMarkets(list, i + 1)
    end, "copy: prices")
end

local function begin()
    old = _G.EmberSoulCoffersDB
    -- Closed, not allowed to save, or the old addon has no data yet.
    if Data.readOnly or type(old) ~= "table" or (Data.db.import.done and ranBefore()) then
        finished = true
        return
    end
    since = time()
    stage = { markets = {}, chars = {}, charFrom = {} }
    convertSmall()
    local list = {}
    for key, names in pairs(marketNames()) do
        for _, name in ipairs(names) do list[#list + 1] = { key = key, name = name, names = names } end
    end
    copyMarkets(list, 1)
end

ns.Listen("DataReady", begin, "copy")

ns.On("PLAYER_LOGIN", function()
    ns.After(6, function()
        loggedIn = true
        tell()
    end, "copy: message")
end, "copy: login")

-- The old addon's own logout work is done by now: it loads first.
ns.On("PLAYER_LOGOUT", function()
    if copiedNow then refresh() end
end, "copy: logout")

ns.Probe.Register("import", function(add)
    local done = Data.db and Data.db.import
    add("copied: %s, at %s, the plugin ran by itself: %s, left out: %d", tostring(done and done.done),
        tostring(done and done.at), tostring(done and done.used), skipped)
end)
