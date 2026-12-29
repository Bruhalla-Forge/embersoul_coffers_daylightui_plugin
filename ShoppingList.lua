-- EmberSoul Coffers: the shopping list (GPL-3.0, see Core.lua).
--
-- What to buy. The list remembers recipes with how many of each to make, plus
-- items added by hand, and works out the materials each time it is read: two
-- recipes sharing a material add up, and what you own is counted once. The list is
-- shared by the whole account; whose bags and bank count for it can be chosen: every
-- character on this market, the one being played, or one of them.
--
-- Saved in db.shopping:
--   recipes = { { recipeID, charKey, count }, ... }   crafting one takes one off
--   items   = { [itemID] = how many to buy, whatever you own }
--   removed = { [itemID or "itemID,itemID"] = need }   materials taken off by the player,
--       a slot that takes several items under all of them; hidden until the recipes
--       need more than that, or it is added again
--   from    = nil (all characters) | "me" | charKey: whose materials count
--   pending = { [itemID] = { qty, at, have, market, by } }   bought, still in the mail. It
--       goes down as the items are taken from the mail (have: how many all characters
--       owned at the last look), and is dropped after three days. It only counts on the
--       market it was bought on. by = { [charKey] = how many of qty that character bought };
--       what no name stands beside counts for everyone.
--
--   Shopping.GetList() -> rows, dearest first, what a vendor sells last. Read only:
--       { itemID, name, icon, quality, need, have, missing, unit, cost, source, age, over,
--         vendor, manual, recipes = { { recipeID, count, name }, ... }, owned, coming, none,
--         bags, bank, alts = { { charKey, name, count }, ... },
--         notCounted = { { charKey, name, count, bought }, ... } }
--       have: what the recipes can use of what counts. owned: all that counts. coming:
--       bought and in the mail. missing: still to get. manual: added by hand.
--       source: "vendor", "now" (seen this hour) or "usual". age: seconds since the
--       lowest price was seen | nil. over: how many percent today's price is above the
--       usual one, from 15 on | nil. none: the last search found nobody selling it.
--       bags, bank: this character's; alts: the others'. Only those who count. notCounted: what
--       there is, but on someone who doesn't count; bought = true: still in their mail.
--   Shopping.Total() -> copper, count, unpriced
--   Shopping.Group() -> "where" | "recipe" | "none"     Shopping.SetGroup(kind) -> bool
--   Shopping.Groups() -> { { kind, title, total, unpriced, rows, recipe }, ... }   the list in
--       the order on screen. Read only. kind: "ah" and "vendor", or "recipe" and "hand", or
--       "all". total: copper. unpriced: how many of its rows have no price.
--       A recipe group's recipe is its entry of Recipes(). Every recipe has one, in the order
--       they were added. Its rows and those of "hand" are tables of their own: this recipe's
--       share of a row, with need, have, coming, missing, cost and owned of that share, the
--       row's own name, icon, price and so on, and row = the row of the list. What two
--       recipes can both use goes to the one added first. Materials it has all of are there
--       too, with missing = 0. The shares always add up to the row and the totals to Total().
--   Shopping.Order() -> the list's rows, each once, in the order of the groups
--   Shopping.Recipes() -> { { index, recipeID, charKey, count, name, icon, unread, who, cost,
--       unpriced, removed, state, where, words, sell, loses }, ... }   Read only.
--       who: the maker's name. cost: what is still to buy for it | nil. unpriced: how many of
--       those materials have no price. removed: how many of its materials were taken off
--       while they are still short. state: "unread" (its materials aren't known yet),
--       "removed", "missing", "carried" (the maker has everything in the bags), "bank" (the
--       rest is in the maker's bank) or "elsewhere" (the rest is on someone else, or in more
--       than one place; where = who). words: that state for the player | nil.
--       sell = { cost, sell, cut, profit, loses }: the sum for its count at these prices, and
--       loses = true, only when that would lose money.
--   Shopping.AddRecipe(recipeID, charKey | nil, count), Shopping.SetRecipe(index, count),
--   Shopping.RemoveRecipe(index), Shopping.OnList(recipeID, charKey | nil) -> count, index
--   Shopping.PutBack(index) -> bool     its taken-off materials are on the list again
--   Shopping.Add(itemID, qty), Shopping.Remove(itemID), Shopping.ClearAll() -> bool
--   Shopping.From() -> nil | "me" | charKey     Shopping.SetFrom(who) -> bool
--   Shopping.FromKey() -> the charKey that counts | nil for all. A character that is
--       forgotten or on another market: all.
--   Shopping.Materials(recipeID, charKey | nil, count) -> { { itemID, ids, need, have, coming,
--       missing, unit, cost, source ... as in a row }, ... } | nil, info
--       have: all that counts, also past the need.
--   Shopping.Missing(recipeID, charKey | nil, count, units) -> materials short, copper, unpriced
--       | nil. units, optional: { [a material's first itemID] = copper for one }, used before
--       the list's own prices.
--   Shopping.Price(itemID) -> copper | nil, source, age     Shopping.ItemInfo(itemID) -> name, icon, quality
--   Shopping.CopyText() -> text     Shopping.Bought(itemID, qty)
--   Shopping.SearchAll(onProgress(done, total, finished)) -> ok, why
--   Shopping.Searching() -> done, total | nil
--   Shopping.Next() -> row | nil, why     An item bought for a character who doesn't count
--       is passed over until the auction house closes.
--   Shopping.Upcoming() -> row | nil, why     what the next press of Next goes to: not the
--       item it opened before, once that shows on Buy
--   Shopping.WhyClosed() -> why nothing can be bought from the list right now | nil
--   Shopping.BuyNext(), Shopping.BuyItem(itemID) -> ok, why. They open the item on
--       DaylightUI's Buy tab with the amount filled in. They never buy.
-- At a merchant who sells something on the list, chat says so once (alerts.vendor).
-- Signal: ShoppingChanged(), also when prices, what you own or the grouping changed.

local ADDON, ns = ...
if ns.idle then return end

local Shopping, Data, D = ns.Shopping, ns.Data, ns.D
local floor, max, min = math.floor, math.max, math.min

local TIMES = " \195\151 "
local MOST = 9999                 -- the highest amount for a recipe or an item
local PENDING_FOR = 3 * 86400     -- seconds bought items are waited for
local FRESH = 3600                -- seconds a seen price counts as today's
local DEAR = 15                   -- percent above the usual price from which a row says so
local SEARCH_IDLE = 40            -- seconds without an answer that end a search
local LOOK_FOR = 20               -- seconds a search on Buy may take

local S = {
    dirty = true,
    list = {}, byItem = {},       -- the rows, and the row an itemID belongs to
    recipes = {},
    shares = {},                  -- a recipe's entry -> its share of each row; "hand" -> what was added by hand
    groups = nil, groupsFor = nil, order = nil,   -- the list in groups, made when asked for
    total = 0, unpriced = 0,
    read = {},                    -- recipeID -> { slots, info }, read from the game
    names = {}, noName = {},      -- itemIDs whose names load, or can't
    answer = {},                  -- itemID -> { price, at }: this visit's search
    none = {},                    -- itemID -> true: nobody sells it
    passed = {},                  -- itemID -> true: skipped with Buy next
    bought = {},                  -- itemID -> how many were bought this visit for the recipes
    opened = nil,                 -- the item Buy next opened last
    look = nil,                   -- its search on Buy, until the item opens there
    search = nil,                 -- the running search
}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

-- A whole amount between 1 and MOST, or nil.
local function amount(v)
    v = num(tonumber(v))
    if not v or v < 1 then return nil end
    return min(MOST, floor(v))
end

local function saved()
    return Data.db and Data.db.shopping or nil
end

-- What all characters on this market own, whoever counts for the list.
local function owned(itemID)
    local get = ns.Inv.GetOwned
    return type(get) == "function" and num((get(itemID))) or 0
end

local function charName(charKey)
    local c = Data.db and Data.db.chars[charKey]
    if type(c) == "table" and type(c.name) == "string" then return c.name end
    if charKey == Data.CharKey() and Data.Me().name then return Data.Me().name end
    return tostring(charKey or "?"):match("^([^%-]+)") or tostring(charKey)
end

-- "Anna", "Anna and Bert", "Anna, Bert and Carl"
local function joined(names)
    local n = #names
    if n < 2 then return names[1] or "" end
    return table.concat(names, ", ", 1, n - 1) .. " and " .. names[n]
end

local function changed()
    S.dirty = true
    ns.Fire("ShoppingChanged")
end

local function changedLater()
    S.dirty = true
    ns.Debounce("shopping changed", 0.3, changed, "shopping changed")
end

---------------------------------------------------------------------------
-- Whose materials count
---------------------------------------------------------------------------

-- On this market, or on one that isn't known: the same characters Inv counts.
local function here(charKey)
    if charKey == Data.CharKey() then return true end
    local c = Data.db and Data.db.chars[charKey]
    local market = Data.MarketKey()
    return type(c) == "table" and (c.market == nil or market == nil or c.market == market)
end

function Shopping.From()
    local shop = saved()
    local who = shop and shop.from
    if who == "me" then return who end
    return type(who) == "string" and here(who) and who or nil
end

function Shopping.FromKey()
    local who = Shopping.From()
    if who == "me" then return Data.CharKey() end
    return who
end

function Shopping.SetFrom(who)
    if not Data.CanWrite() then return false end
    if who ~= nil and who ~= "me" and not (type(who) == "string" and here(who)) then return false end
    local shop = saved()
    if shop.from ~= who then
        shop.from = who
        changed()
    end
    return true
end

---------------------------------------------------------------------------
-- What was bought and is in the mail
---------------------------------------------------------------------------

-- The note on an item, if it counts on this market.
local function noteOf(shop, itemID)
    local p = shop.pending[itemID]
    if type(p) ~= "table" or (p.market ~= nil and p.market ~= Data.MarketKey()) then return nil end
    return p
end

-- Who bought what of a note: { [charKey] = n }, and how many have no name beside them.
local function buyers(p)
    local by, left = {}, max(0, num(p.qty) or 0)
    for key, n in pairs(type(p.by) == "table" and p.by or {}) do
        n = min(left, max(0, num(n) or 0))
        if type(key) == "string" and n > 0 then by[key], left = n, left - n end
    end
    return by, left
end

-- How many of an item are in the mail for one character, or for all (charKey nil).
local function inMail(shop, itemID, charKey)
    local p = noteOf(shop, itemID)
    if not p then return 0 end
    if not charKey then return max(0, num(p.qty) or 0) end
    local by, loose = buyers(p)
    return (by[charKey] or 0) + loose
end

---------------------------------------------------------------------------
-- Names and icons, which the game may still be loading
---------------------------------------------------------------------------

local listening = false
local function onItemLoaded(_, itemID, success)
    if ns.IsSecret(itemID) or not S.names[itemID] then return end
    S.names[itemID] = nil
    if success == false then S.noName[itemID] = true else changedLater() end
    if not next(S.names) then
        listening = false
        ns.Off("ITEM_DATA_LOAD_RESULT", onItemLoaded)
    end
end

function Shopping.ItemInfo(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if ns.IsSecret(name) or type(name) ~= "string" or name == "" then name = nil end
    local icon, quality = num(C_Item.GetItemIconByID(itemID)), num(C_Item.GetItemQualityByID(itemID))
    if not name and not S.names[itemID] and not S.noName[itemID] then
        S.names[itemID] = true
        if not listening then
            listening = true
            ns.On("ITEM_DATA_LOAD_RESULT", onItemLoaded, "shopping item names")
        end
        C_Item.RequestLoadItemDataByID(itemID)
    end
    return name or ("Item " .. itemID), icon, quality
end

---------------------------------------------------------------------------
-- Prices
---------------------------------------------------------------------------

local function vendorPrice(itemID)
    local get = ns.Cost.VendorPrice
    return type(get) == "function" and num((get(itemID))) or nil
end

local function usualPrice(itemID)
    local get = ns.Prices.GetUsual
    local usual = type(get) == "function" and num((get(itemID))) or nil
    return usual and usual > 0 and usual or nil
end

-- What buying one costs. An item a vendor sells is priced at the vendor.
-- -> copper | nil, source, seconds since the lowest price was seen | nil
function Shopping.Price(itemID)
    local v = vendorPrice(itemID)
    if v then return v, "vendor" end
    local low, at
    if type(ns.Prices.GetLowest) == "function" then
        low, at = ns.Prices.GetLowest(itemID)
        low, at = num(low), num(at)
    end
    local age = at and max(0, time() - at) or nil
    -- The list's own search, unless a price was seen since. Its clock is finer by a second.
    local a = S.answer[itemID]
    local own = a and max(0, GetTime() - a.at)
    if own and own <= FRESH and not (low and low > 0 and age and age + 1 < own) then return a.price, "now", own end
    if low and low > 0 and age and age <= FRESH then return low, "now", age end
    local usual = usualPrice(itemID)
    if usual then return usual, "usual", age end
    return nil
end

---------------------------------------------------------------------------
-- What a recipe takes
---------------------------------------------------------------------------

-- -> slots { { ids, qty }, ... } | nil, info { name, icon, out, ... } | nil. Nil slots:
-- they can't be read until the profession is opened.
local function slotsOf(recipeID, charKey)
    local R = ns.Recipes
    if charKey and type(R.Recipe) == "function" then
        local row = R.Recipe(charKey, recipeID)
        if type(row) == "table" and type(row.reagents) == "table" and row.reagents[1] then
            return row.reagents, row
        end
    end
    local kept = S.read[recipeID]
    if kept then return kept.slots, kept.info end
    if type(R.Schematic) ~= "function" then return nil end
    local slots, info = R.Schematic(recipeID)
    if type(slots) ~= "table" or not slots[1] then return nil, info end
    S.read[recipeID] = { slots = slots, info = info }
    return slots, info
end

local function recipeName(recipeID, info)
    if type(info) == "table" and type(info.name) == "string" then return info.name end
    local find = ns.Recipes.Name
    return type(find) == "function" and find(recipeID) or ("Recipe " .. recipeID)
end

-- Of the items that will do for one slot, the cheapest; without prices the first.
-- One that nobody sells only when there is no other.
local function pick(ids)
    local best, unit, source, none
    for _, id in ipairs(ids) do
        local p, s = Shopping.Price(id)
        local gone = S.none[id] == true
        if p and (not unit or (none and not gone) or (none == gone and p < unit)) then
            best, unit, source, none = id, p, s, gone
        end
    end
    return best or ids[1], unit, source
end

-- What a slot is known by: its item, or all the items it takes. -> key, the items sorted
local function slotKey(ids)
    local sorted = {}
    for i, id in ipairs(ids) do sorted[i] = id end
    table.sort(sorted)
    return #sorted == 1 and sorted[1] or table.concat(sorted, ","), sorted
end

-- Adds a recipe's slots to groups, those that take the same items as one group.
--   group = { key, ids (sorted), first (as the recipe has them), need, parts }
--   part  = { entry, group, need }: what one recipe needs of a group, in the order of the recipes
local function addSlots(groups, byKey, slots, count, entry)
    for _, slot in ipairs(slots) do
        local qty = type(slot) == "table" and num(slot.qty)
        if qty and qty > 0 and type(slot.ids) == "table" and slot.ids[1] then
            local key, ids = slotKey(slot.ids)
            local g = byKey[key]
            if not g then
                g = { key = key, ids = ids, first = slot.ids, need = 0, parts = {} }
                byKey[key] = g
                groups[#groups + 1] = g
            end
            local p = g.parts[#g.parts]
            if not p or p.entry ~= entry then
                p = { entry = entry, group = g, need = 0 }
                g.parts[#g.parts + 1] = p
                entry.parts[#entry.parts + 1] = p
            end
            p.need = p.need + qty * count
            g.need = g.need + qty * count
        end
    end
end

-- Every recipe's slots. -> groups, entries, whether all could be read
local function gather(shop)
    local groups, byKey, entries, allRead = {}, {}, {}, true
    for index, e in ipairs(shop.recipes) do
        local recipeID, count = num(e.recipeID), amount(e.count)
        if recipeID and count then
            local slots, info = slotsOf(recipeID, e.charKey)
            info = type(info) == "table" and info or {}
            local entry = { index = index, recipeID = recipeID, charKey = e.charKey, count = count,
                            who = charName(e.charKey), name = recipeName(recipeID, info), icon = info.icon,
                            unread = slots == nil, info = info, parts = {} }
            entries[#entries + 1] = entry
            if slots then addSlots(groups, byKey, slots, count, entry) else allRead = false end
        end
    end
    return groups, entries, allRead
end

---------------------------------------------------------------------------
-- Handing out what there is
---------------------------------------------------------------------------

-- Who has an item, read once for each build: Inv's list by character and the sum of
-- those who count.
local function newBook(shop)
    return { shop = shop, from = Shopping.FromKey(), items = {} }
end

local function stockOf(book, itemID)
    local s = book.items[itemID]
    if s then return s end
    local where = ns.Inv.Where
    s = { who = type(where) == "function" and where(itemID).chars or {}, all = 0, counts = 0 }
    for _, w in ipairs(s.who) do
        s.all = s.all + w.count
        if not book.from or w.charKey == book.from then s.counts = s.counts + w.count end
    end
    book.items[itemID] = s
    return s
end

-- Gives groups what they can use of stock(itemID) and mail(itemID). Those with the fewest
-- choices go first, so nothing is counted twice and little is wasted. Sets have, coming
-- and what they are made of: own and post = { [itemID] = n }. -> what is left of the stock
local function share(groups, stock, mail)
    local order = {}
    for i, g in ipairs(groups) do order[i] = g end
    table.sort(order, function(a, b)
        if #a.ids ~= #b.ids then return #a.ids < #b.ids end
        return a.key < b.key
    end)
    local own, post = {}, {}
    for _, g in ipairs(order) do
        g.have, g.coming, g.own, g.post = 0, 0, {}, {}
        for _, id in ipairs(g.ids) do
            own[id] = own[id] or stock(id)
            local n = min(own[id], g.need - g.have)
            if n > 0 then own[id], g.have, g.own[id] = own[id] - n, g.have + n, n end
        end
        for _, id in ipairs(g.ids) do
            post[id] = post[id] or mail(id)
            local n = min(post[id], g.need - g.have - g.coming)
            if n > 0 then post[id], g.coming, g.post[id] = post[id] - n, g.coming + n, n end
        end
    end
    return own
end

local function shareCounted(groups, book)
    return share(groups, function(id) return stockOf(book, id).counts end,
        function(id) return inMail(book.shop, id, book.from) end)
end

-- Splits what some groups got between their parts, the recipe added first before the
-- others. Groups that buy the same item can take different ones (silk only, or silk and
-- mageweave), so a part may push another one's items over to what that one can use as well:
-- everything the groups got finds a place, and the parts always add up to it.
-- Sets have, coming and own = { [itemID] = n } of each part.
local function split(parts, groups)
    local lots = {}
    for _, p in ipairs(parts) do
        p.got, p.sum, p.takes = {}, 0, {}
        for _, id in ipairs(p.group.ids) do p.takes[id] = true end
    end
    local function pull(p, want, seen)
        seen[p] = true
        local got = 0
        for _, lot in ipairs(lots) do
            local n = p.takes[lot.id] and min(lot.left, want - got) or 0
            if n > 0 then lot.left, p.got[lot], got = lot.left - n, (p.got[lot] or 0) + n, got + n end
        end
        if got >= want or #groups < 2 then return got end   -- one group: every part takes the same
        for _, lot in ipairs(lots) do
            for _, q in ipairs(p.takes[lot.id] and parts or {}) do
                local has = q.got[lot] or 0
                if got < want and has > 0 and not seen[q] then
                    local n = pull(q, min(has, want - got), seen)
                    q.got[lot], p.got[lot], got = q.got[lot] - n, (p.got[lot] or 0) + n, got + n
                end
            end
        end
        return got
    end
    for _, kind in ipairs({ "own", "post" }) do
        local sums, ids = {}, {}
        for _, g in ipairs(groups) do
            for id, n in pairs(g[kind]) do
                if not sums[id] then ids[#ids + 1] = id end
                sums[id] = (sums[id] or 0) + n
            end
        end
        table.sort(ids)
        for _, id in ipairs(ids) do lots[#lots + 1] = { id = id, left = sums[id], kind = kind } end
        for _, p in ipairs(parts) do
            local n
            repeat
                n = p.sum < p.need and pull(p, p.need - p.sum, {}) or 0
                p.sum = p.sum + n
            until n <= 0
        end
    end
    for _, p in ipairs(parts) do
        p.have, p.coming, p.own = 0, 0, {}
        for lot, n in pairs(p.got) do
            if lot.kind == "own" then
                p.have = p.have + n
                if n > 0 then p.own[lot.id] = n end
            else
                p.coming = p.coming + n
            end
        end
    end
end

-- Whether the player took a group off. It comes back once the recipes need more of it.
local function takenOff(g, shop, used)
    local was = num(shop.removed[g.key])
    if not was then return false end
    used[g.key] = true
    if g.need > was then
        if Data.CanWrite() then shop.removed[g.key] = nil end
        return false
    end
    if g.need < was and Data.CanWrite() then shop.removed[g.key] = g.need end
    return true
end

---------------------------------------------------------------------------
-- What there is to say about an item and a recipe
---------------------------------------------------------------------------

-- Fills in a row's price and name, and where the items it can use (ids) are.
local function describe(r, ids, book)
    r.unit, r.source, r.age = Shopping.Price(r.itemID)
    r.vendor = r.source == "vendor"
    r.none = S.none[r.itemID] == true
    r.over = nil
    local usual = r.source == "now" and usualPrice(r.itemID)
    if usual and r.unit >= usual * (1 + DEAR / 100) then r.over = floor((r.unit / usual - 1) * 100 + 0.5) end
    r.name, r.icon, r.quality = Shopping.ItemInfo(r.itemID)

    r.owned, r.bags, r.bank, r.alts, r.notCounted = 0, 0, 0, {}, {}
    local alt, other = {}, {}
    for _, id in ipairs(ids) do
        for _, w in ipairs(stockOf(book, id).who) do
            local counts = not book.from or w.charKey == book.from
            if counts then r.owned = r.owned + w.count end
            if counts and w.isMe then
                r.bags, r.bank = r.bags + w.bags, r.bank + w.bank
            else
                local to, known = counts and r.alts or r.notCounted, counts and alt or other
                local e = known[w.charKey or w.name]
                if not e then
                    e = { charKey = w.charKey, name = w.name, count = 0 }
                    known[w.charKey or w.name] = e
                    to[#to + 1] = e
                end
                e.count = e.count + w.count
            end
        end
    end
    if not book.from then return r end
    local bought, keys = {}, {}
    for _, id in ipairs(ids) do
        local p = noteOf(book.shop, id)
        for key, n in pairs(p and (buyers(p)) or {}) do
            if key ~= book.from then
                if not bought[key] then keys[#keys + 1] = key end
                bought[key] = (bought[key] or 0) + n
            end
        end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        r.notCounted[#r.notCounted + 1] = { charKey = key, name = charName(key), count = bought[key], bought = true }
    end
    return r
end

-- Where the materials the recipes got are, for each part: first from its maker's bags,
-- then the maker's bank, then whoever else counts. Nothing is there for two recipes.
local function locate(entries, book)
    local left = {}   -- itemID -> { [charKey] = { bags, bank, name } }
    local function places(id)
        if not left[id] then
            left[id] = {}
            for i, w in ipairs(stockOf(book, id).who) do
                if not book.from or w.charKey == book.from then
                    left[id][i] = { charKey = w.charKey, name = w.name, bags = w.bags, bank = w.bank }
                end
            end
        end
        return left[id]
    end
    -- the characters keep their places in Inv's list, so there can be holes in it
    local function each(id, fn)
        for i = 1, #stockOf(book, id).who do
            local w = places(id)[i]
            if w then fn(w) end
        end
    end
    for _, e in ipairs(entries) do e.inBank, e.on, e.names = 0, {}, {} end
    local function walk(where)
        for _, e in ipairs(entries) do
            for _, p in ipairs(e.parts) do
                for _, id in ipairs(p.group.ids) do
                    each(id, function(w)
                        local mine = w.charKey == e.charKey
                        for _, spot in ipairs(where == "others" and { "bags", "bank" } or { where }) do
                            local n = min(w[spot], p.own[id] or 0)
                            if n > 0 and mine == (where ~= "others") then
                                w[spot], p.own[id] = w[spot] - n, p.own[id] - n
                                if where == "bank" then e.inBank = e.inBank + n end
                                if where == "others" and not e.on[w.name] then
                                    e.on[w.name] = true
                                    e.names[#e.names + 1] = w.name
                                end
                            end
                        end
                    end)
                end
            end
        end
    end
    walk("bags")
    walk("bank")
    walk("others")
end

-- The state of a recipe and the words for it.
local function judge(e)
    if e.unread then
        e.state, e.words = "unread", "open its profession once"
        return
    end
    local short, waits = false, false
    for _, p in ipairs(e.parts) do
        if p.have + p.coming < p.need then
            if p.group.off then e.removed = e.removed + 1 else short = true end
        elseif p.have < p.need then
            waits = true
        end
    end
    if e.removed > 0 then
        e.state = "removed"
        e.words = e.removed == 1 and "1 material taken off" or e.removed .. " materials taken off"
    elseif short or waits then
        e.state, e.words = "missing", not short and "the rest is in the mail" or nil
    elseif #e.names > 0 then
        e.state, e.where = "elsewhere", joined(e.names)
        e.words = "the rest is " .. (e.inBank > 0 and "in the bank and " or "") .. "on " .. e.where
    elseif e.inBank > 0 then
        e.state, e.words = "bank", "the rest is in the bank"
    else
        e.state, e.words = "carried", "all materials here"
    end
end

-- What making a recipe's count costs and brings at the prices of the list. Kept only when
-- it loses money. All its materials count, also those you have: they could be sold.
local function weigh(e)
    local info = e.info
    if e.unread or info.unpriceable or info.enchant or not num(info.out) then return end
    local cost = 0
    for _, p in ipairs(e.parts) do
        local unit = select(2, pick(p.group.first))
        if not unit then return end
        cost = cost + unit * p.need
    end
    local usual = usualPrice(info.out)
    if not usual then return end
    local low = num(info.qMin) or 1
    local sell = floor(usual * e.count * (low + (num(info.qMax) or low)) / 2)
    local cut = floor(sell * Data.Cut())
    local profit = sell - cut - floor(cost)
    if profit >= 0 then return end
    e.loses, e.sell = true, { cost = floor(cost), sell = sell, cut = cut, profit = profit, loses = true }
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

local function byCost(a, b)
    if (a.missing > 0) ~= (b.missing > 0) then return a.missing > 0 end
    if a.vendor ~= b.vendor then return b.vendor end
    if a.cost ~= b.cost then
        if not a.cost then return false end
        if not b.cost then return true end
        return a.cost > b.cost
    end
    if a.name ~= b.name then return a.name < b.name end
    return a.itemID < b.itemID
end

-- What a share says like the row it is part of.
local SAME = { "itemID", "name", "icon", "quality", "unit", "source", "age", "over", "vendor", "none", "owned", "bags",
               "bank", "alts", "notCounted" }

-- Splits a row between its recipes and what was added by hand. The shares of the cost are
-- cut from the running sum, so they add up to the row's.
local function shareRow(r, parts, shares)
    local got, order = {}, {}
    local function of(who, recipe)
        local s = got[who]
        if not s then
            s = { need = 0, have = 0, coming = 0, manual = recipe == nil, recipes = { recipe }, row = r }
            for _, key in ipairs(SAME) do s[key] = r[key] end
            got[who] = s
            order[#order + 1] = who
        end
        return s
    end
    for _, p in ipairs(parts) do
        local e = p.entry
        local s = got[e]
        if not s then
            local recipe = { recipeID = e.recipeID, count = e.count, name = e.name }
            r.recipes[#r.recipes + 1] = recipe
            s = of(e, recipe)
        end
        s.need, s.have, s.coming = s.need + p.need, s.have + p.have, s.coming + p.coming
    end
    if r.manualQty > 0 then of("hand").need = r.manualQty end
    local sum = 0
    for _, who in ipairs(order) do
        local s = got[who]
        s.missing = s.need - s.have - s.coming
        s.cost = r.unit and floor(r.unit * (sum + s.missing)) - floor(r.unit * sum) or nil
        sum = sum + s.missing
        shares[who] = shares[who] or {}
        shares[who][#shares[who] + 1] = s
    end
end

local function build()
    local shop = saved()
    local book = newBook(shop)
    local rows, byID, byItem, shares = {}, {}, {}, {}
    local function row(id)
        local r = byID[id]
        if not r then
            r = { itemID = id, groups = {}, recipeNeed = 0, have = 0, coming = 0, manualQty = 0, allMissing = 0, recipes = {} }
            byID[id] = r
            rows[#rows + 1] = r
        end
        return r
    end

    local groups, entries, allRead = gather(shop)
    local used = {}
    if book.from then   -- what is missing by everybody's stock, for what was bought
        share(groups, function(id) return stockOf(book, id).all end, function(id) return inMail(shop, id) end)
        for _, g in ipairs(groups) do g.allMissing = g.need - g.have - g.coming end
    end
    shareCounted(groups, book)
    for _, g in ipairs(groups) do
        g.off = takenOff(g, shop, used)
        if g.off then
            split(g.parts, { g })
        else
            local r = row((pick(g.first)))
            r.recipeNeed, r.have, r.coming = r.recipeNeed + g.need, r.have + g.have, r.coming + g.coming
            r.allMissing = r.allMissing + (g.allMissing or g.need - g.have - g.coming)
            r.groups[#r.groups + 1] = g
        end
    end
    for id, qty in pairs(shop.items) do
        qty = amount(qty)
        if qty and num(id) then row(id).manualQty = qty end
    end

    local list, total, unpriced = {}, 0, 0
    for _, r in ipairs(rows) do
        r.recipeMissing = r.recipeNeed - r.have - r.coming
        r.need = r.recipeNeed + r.manualQty
        r.missing = r.recipeMissing + r.manualQty
        r.manual = r.manualQty > 0
        r.ids = { r.itemID }
        local listed, parts = { [r.itemID] = true }, {}
        for _, g in ipairs(r.groups) do
            for _, id in ipairs(g.ids) do
                byItem[id] = byItem[id] or r
                if not listed[id] then listed[id], r.ids[#r.ids + 1] = true, id end
            end
            for _, p in ipairs(g.parts) do
                parts[#parts + 1] = p
                p.place = #parts
            end
        end
        table.sort(parts, function(a, b)
            if a.entry.index ~= b.entry.index then return a.entry.index < b.entry.index end
            return a.place < b.place
        end)
        split(parts, r.groups)
        describe(r, r.ids, book)
        r.cost = r.unit and floor(r.unit * r.missing) or nil
        shareRow(r, parts, shares)
        if r.missing > 0 then
            list[#list + 1] = r
            if r.cost then total = total + r.cost else unpriced = unpriced + 1 end
        end
    end
    for _, r in ipairs(rows) do byItem[r.itemID] = r end   -- an item's own row before one it could stand in for
    table.sort(list, byCost)

    locate(entries, book)
    for _, e in ipairs(entries) do
        e.removed, e.unpriced = 0, 0
        judge(e)
        weigh(e)
        local short = false
        for _, s in ipairs(shares[e] or {}) do
            if s.missing > 0 then
                short = true
                if s.cost then e.cost = (e.cost or 0) + s.cost else e.unpriced = e.unpriced + 1 end
            end
        end
        if not short then e.cost = nil end
        e.info, e.parts, e.inBank, e.on, e.names = nil, nil, nil, nil, nil
    end
    for _, g in ipairs(groups) do g.parts, g.own, g.post = nil, nil, nil end
    -- Nothing to hide any more: only sure once every recipe could be read.
    if allRead and Data.CanWrite() then
        for key in pairs(shop.removed) do
            if not used[key] then shop.removed[key] = nil end
        end
    end
    S.list, S.byItem, S.recipes, S.shares, S.total, S.unpriced = list, byItem, entries, shares, total, unpriced
    S.groups, S.order = nil, nil
    S.dirty = false
end

local function fresh()
    if S.dirty and saved() then build() end
end

function Shopping.GetList()
    fresh()
    return S.list
end

function Shopping.Total()
    fresh()
    return S.total, #S.list, S.unpriced
end

function Shopping.Recipes()
    fresh()
    return S.recipes
end

---------------------------------------------------------------------------
-- The list in groups
---------------------------------------------------------------------------

local GROUPINGS = { where = true, recipe = true, none = true }

function Shopping.Group()
    local kind = ns.Opt("shop.group")
    return GROUPINGS[kind] and kind or "where"
end

function Shopping.SetGroup(kind)
    if not GROUPINGS[kind] then return false end
    return Shopping.Group() == kind or ns.SetOpt("shop.group", kind)
end

ns.Listen("SettingsChanged", function(path)
    if type(path) ~= "string" or path == "shop" or path == "shop.group" then ns.Fire("ShoppingChanged") end
end, "shopping grouping")

local function newGroup(kind, title, rows, recipe)
    local g = { kind = kind, title = title, rows = rows, recipe = recipe, total = 0, unpriced = 0 }
    for _, r in ipairs(rows) do
        if r.missing > 0 then
            if r.cost then g.total = g.total + r.cost else g.unpriced = g.unpriced + 1 end
        end
    end
    return g
end

local function makeGroups(kind)
    local out = {}
    local function add(...) out[#out + 1] = newGroup(...) end
    if kind == "recipe" then
        for _, e in ipairs(S.recipes) do
            local rows = S.shares[e] or {}
            table.sort(rows, byCost)
            add("recipe", e.name, rows, e)
        end
        local hand = S.shares.hand
        if hand then
            table.sort(hand, byCost)
            add("hand", "Added by hand", hand)
        end
        return out
    end
    local buy, vendor = {}, {}
    for _, r in ipairs(S.list) do
        local to = kind == "where" and r.vendor and vendor or buy
        to[#to + 1] = r
    end
    if #buy > 0 then
        if kind == "where" then add("ah", "Auction house", buy) else add("all", "All items", buy) end
    end
    if #vendor > 0 then add("vendor", "From a vendor", vendor) end
    return out
end

function Shopping.Groups()
    fresh()
    local kind = Shopping.Group()
    if not S.groups or S.groupsFor ~= kind then
        S.groups, S.groupsFor, S.order = makeGroups(kind), kind, nil
    end
    return S.groups
end

function Shopping.Order()
    local groups = Shopping.Groups()
    if not S.order then
        local out, listed = {}, {}
        for _, g in ipairs(groups) do
            for _, r in ipairs(g.rows) do
                r = r.row or r
                if r.missing > 0 and not listed[r] then
                    listed[r] = true
                    out[#out + 1] = r
                end
            end
        end
        S.order = out
    end
    return S.order
end

function Shopping.CopyText()
    local lines = {}
    for _, r in ipairs(Shopping.Order()) do lines[#lines + 1] = r.missing .. TIMES .. r.name end
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- One recipe's materials, on the list or not
---------------------------------------------------------------------------

function Shopping.Materials(recipeID, charKey, count)
    recipeID = num(tonumber(recipeID))
    if not recipeID then return nil end
    count = amount(count) or 1
    local slots, info = slotsOf(recipeID, charKey or Data.CharKey())
    local known = type(info) == "table" and info or {}
    local about = { name = recipeName(recipeID, info), icon = known.icon, unpriceable = known.unpriceable }
    local shop = saved()
    if not slots or not shop then return nil, about end
    local groups, book = {}, newBook(shop)
    addSlots(groups, {}, slots, count, { parts = {} })
    local left = shareCounted(groups, book)
    local out = {}
    for _, g in ipairs(groups) do
        local r = { itemID = (pick(g.first)), ids = g.ids, need = g.need, have = g.have, coming = g.coming }
        r.missing = r.need - r.have - r.coming
        for _, id in ipairs(g.ids) do r.have, left[id] = r.have + left[id], 0 end   -- what is over shows too
        describe(r, g.ids, book)
        r.cost = r.unit and floor(r.unit * r.missing) or nil
        out[#out + 1] = r
    end
    return out, about
end

function Shopping.Missing(recipeID, charKey, count, units)
    local rows = Shopping.Materials(recipeID, charKey, count)
    if not rows then return nil end
    local n, copper, unpriced = 0, 0, 0
    for _, r in ipairs(rows) do
        if r.missing > 0 then
            n = n + 1
            local unit = units and units[r.ids[1]]
            local cost = unit and floor(unit * r.missing) or r.cost
            if cost then copper = copper + cost else unpriced = unpriced + 1 end
        end
    end
    return n, copper, unpriced
end

---------------------------------------------------------------------------
-- Changing it. Each returns false when nothing changed or may be saved.
---------------------------------------------------------------------------

-- Asked for by hand: every material it will do for is back in the list, and Buy next
-- offers it again.
local function wantAgain(itemID)
    local removed = saved().removed
    for key in pairs(removed) do
        if key == itemID or string.find("," .. key .. ",", "," .. itemID .. ",", 1, true) then removed[key] = nil end
    end
    S.passed[itemID] = nil
end

function Shopping.OnList(recipeID, charKey)
    charKey = charKey or Data.CharKey()
    local shop = saved()
    for i, e in ipairs(shop and shop.recipes or {}) do
        if e.recipeID == recipeID and e.charKey == charKey then return amount(e.count) or 0, i end
    end
    return 0
end

function Shopping.AddRecipe(recipeID, charKey, count)
    recipeID, count = num(tonumber(recipeID)), amount(count or 1)
    charKey = charKey or Data.CharKey()
    if not recipeID or not count or not Data.CanWrite() then return false end
    local list = saved().recipes
    local had, index = Shopping.OnList(recipeID, charKey)
    if index then
        list[index].count = min(MOST, had + count)
    else
        list[#list + 1] = { recipeID = recipeID, charKey = charKey, count = count }
    end
    for _, slot in ipairs(slotsOf(recipeID, charKey) or {}) do
        local ids = type(slot) == "table" and type(slot.ids) == "table" and slot.ids or {}
        if ids[1] then saved().removed[slotKey(ids)] = nil end
        for _, id in ipairs(ids) do S.passed[id] = nil end
    end
    changed()
    return true
end

function Shopping.RemoveRecipe(index)
    local shop = saved()
    if not shop or not shop.recipes[index] or not Data.CanWrite() then return false end
    table.remove(shop.recipes, index)
    changed()
    return true
end

-- A count under 1 takes the recipe off.
function Shopping.SetRecipe(index, count)
    local shop = saved()
    local e = shop and shop.recipes[index]
    if not e or not Data.CanWrite() then return false end
    count = amount(count)
    if not count then return Shopping.RemoveRecipe(index) end
    e.count = count
    changed()
    return true
end

-- For every recipe, as the x takes it off for every recipe.
function Shopping.PutBack(index)
    local shop = saved()
    local e = shop and shop.recipes[index]
    if not e or not Data.CanWrite() then return false end
    local did = false
    for _, slot in ipairs(slotsOf(e.recipeID, e.charKey) or {}) do
        local ids = type(slot) == "table" and type(slot.ids) == "table" and slot.ids or {}
        local key = ids[1] and slotKey(ids)
        if key and shop.removed[key] ~= nil then
            shop.removed[key] = nil
            did = true
            for _, id in ipairs(ids) do S.passed[id] = nil end
        end
    end
    if did then changed() end
    return did
end

function Shopping.Add(itemID, qty)
    itemID, qty = num(tonumber(itemID)), amount(qty or 1)
    if not itemID or itemID < 1 or not qty or not Data.CanWrite() then return false end
    itemID = floor(itemID)
    local items = saved().items
    items[itemID] = min(MOST, (amount(items[itemID]) or 0) + qty)
    wantAgain(itemID)
    changed()
    return true
end

function Shopping.Remove(itemID)
    local shop = saved()
    if not shop or not Data.CanWrite() then return false end
    fresh()
    local r = S.byItem[itemID]
    local did = shop.items[itemID] ~= nil
    shop.items[itemID] = nil
    if r and r.itemID == itemID then
        for _, g in ipairs(r.groups) do
            shop.removed[g.key] = g.need
            did = true
        end
    end
    if did then changed() end
    return did
end

-- Everything off. What is in the mail stays known, so adding a recipe again
-- doesn't ask for it twice.
function Shopping.ClearAll()
    local shop = saved()
    if not shop or not Data.CanWrite() then return false end
    if #shop.recipes == 0 and next(shop.items) == nil then return false end
    wipe(shop.recipes)
    wipe(shop.items)
    wipe(shop.removed)
    S.opened, S.look = nil, nil
    wipe(S.passed)
    changed()
    return true
end

---------------------------------------------------------------------------
-- Things that arrive, are bought or are used up
---------------------------------------------------------------------------

-- What the recipes still need of a row with only one character counting.
local function shortFor(shop, r, charKey)
    local n = r.recipeNeed
    for _, id in ipairs(r.ids) do
        for _, w in ipairs(ns.Inv.Where(id).chars) do
            if w.charKey == charKey then n = n - w.count end
        end
        n = n - inMail(shop, id, charKey)
    end
    return max(0, n)
end

-- What the recipes of a row take from a purchase before any of it comes off what was added
-- by hand: as much as the list asks for them. extra: how much they took this visit without
-- it counting, because the list counts somebody else.
local function forRecipes(r, extra)
    return max(r.allMissing, r.recipeMissing - extra)
end

-- How many of a row were bought this visit and don't count for the list, because it counts
-- somebody else.
local function boughtApart(r)
    local from, n = Shopping.FromKey(), 0
    if not from or from == Data.CharKey() then return 0 end
    for _, id in ipairs(r.ids) do n = n + (S.bought[id] or 0) end
    return n
end

-- A purchase that went through: the recipes' share waits for the mail, the rest comes off
-- what was added by hand. The note in pending holds as much as the recipes could use by any choice of who
-- counts, so another choice later still knows what is on its way.
function Shopping.Bought(itemID, qty)
    itemID, qty = num(tonumber(itemID)), num(tonumber(qty))
    if not itemID or not qty or qty < 1 or not Data.CanWrite() then return end
    fresh()
    local shop, r = saved(), S.byItem[itemID]
    if not r then return end
    local me = Data.CharKey()
    local toRecipes = min(qty, forRecipes(r, boughtApart(r)))
    local toMail = min(qty, max(r.allMissing, r.recipeMissing, shortFor(shop, r, me)))
    if toMail > 0 then
        local p = noteOf(shop, itemID)
        local by = p and (buyers(p)) or {}
        by[me] = (by[me] or 0) + toMail
        shop.pending[itemID] = { qty = inMail(shop, itemID) + toMail, at = time(), have = owned(itemID),
                                 market = Data.MarketKey(), by = by }
        S.bought[itemID] = (S.bought[itemID] or 0) + toMail
    end
    local left = amount(shop.items[itemID])
    if left and qty > toRecipes then
        left = left - (qty - toRecipes)
        shop.items[itemID] = left > 0 and left or nil
    end
    if S.opened == itemID then S.opened = nil end   -- the next press opens it again if more is needed
    changed()
end

D.OnBought(function(itemID, qty) Shopping.Bought(itemID, qty) end, "shopping bought")

local vendorBase            -- itemID -> owned, for hand-added items while at a merchant
local vendorApart = {}      -- itemID -> how many the recipes took at this merchant without it counting

-- What was bought at a merchant comes off the hand-added amounts too, past what the
-- recipes took, as in Bought. How many were bought is seen by what all characters have.
local function countVendorBuys(shop)
    if not vendorBase then return end
    local from = Shopping.FromKey()
    local apart = from ~= nil and from ~= Data.CharKey()
    for id, had in pairs(vendorBase) do
        local now, left = owned(id), amount(shop.items[id])
        if left and now > had then
            local r = S.byItem[id]
            local taken = r and min(now - had, forRecipes(r, vendorApart[id] or 0)) or 0
            if apart then vendorApart[id] = (vendorApart[id] or 0) + taken end
            local extra = now - had - taken
            if extra > 0 then shop.items[id] = left > extra and left - extra or nil end
        end
        vendorBase[id] = now
    end
end

-- What is taken from the mail and wasn't bought: your own auctions coming back, and
-- what players send. itemID -> { n, at }
local notBought = {}
local BACK_FOR = 10         -- seconds a letter's items may take to reach the bags
local mailShut              -- when the mailbox closed

local function noteNotBought(itemID, n)
    local b = notBought[itemID]
    local before = b and GetTime() - b.at <= BACK_FOR and b.n or 0
    notBought[itemID] = { n = before + n, at = GetTime() }
end

-- UNVERIFIED (T27): that the letter can still be read right after the call. The last
-- read of the inbox stands in when it can't.
local function letterTaken(index, first, last)
    local shop, letters = saved(), type(ns.Mail.Letters) == "function" and ns.Mail.Letters() or {}
    if not shop or not num(index) or next(shop.pending) == nil then return end
    local _, _, sender, subject = GetInboxHeaderInfo(index)
    if ns.AnySecret(sender, subject) then return end
    local letter
    for _, l in ipairs(letters) do
        if subject and l.subject == subject and l.sender == sender or not subject and l.index == index then
            letter = l
            break
        end
    end
    if not letter or letter.kind == "bought" or letter.kind == "other" then return end
    local read = false
    for i = first, last do
        local _, itemID, _, n = GetInboxItem(index, i)
        itemID, n = num(itemID), num(n)
        if itemID and n then
            read = true
            noteNotBought(itemID, n)
        end
    end
    if read or type(letter.item) ~= "string" then return end
    for id in pairs(shop.pending) do
        if string.find(letter.item, Shopping.ItemInfo(id), 1, true) == 1 then noteNotBought(id, num(letter.count) or 1) end
    end
end

ns.HookSecure(nil, "TakeInboxItem", function(index, attachment)
    attachment = num(attachment) or 1
    letterTaken(index, attachment, attachment)
end, "shopping mail item")
ns.HookSecure(nil, "AutoLootMailItem", function(index)
    letterTaken(index, 1, num(ATTACHMENTS_MAX_RECEIVE) or 16)
end, "shopping mail letter")
ns.Listen("MailChanged", function(open)
    mailShut = not open and GetTime() or nil
end, "shopping mailbox")

-- The bags are read a moment after a letter is emptied, so the mailbox may be shut by then.
local function atMailbox()
    if type(ns.Mail.IsOpen) == "function" and ns.Mail.IsOpen() then return true end
    return mailShut ~= nil and GetTime() - mailShut < 3
end

-- Takes n arrived items off a note. A mailbox holds only what its own character bought, so
-- that and what has no name beside it go down, never another character's.
local function takeOff(p, n)
    local by, loose = buyers(p)
    local me = Data.CharKey()
    local mine = min(n, by[me] or 0)
    by[me] = (by[me] or 0) > mine and by[me] - mine or nil
    p.by = next(by) and by or nil
    p.qty = p.qty - mine - min(n - mine, loose)
end

-- Mail that arrived: more owned than at the last look, at a mailbox. What comes from
-- anywhere else isn't what was bought. Always by what all characters have: a change of
-- who counts for the list is no delivery.
local function countArrivals(shop)
    local now, market = time(), Data.MarketKey()
    for id, p in pairs(shop.pending) do
        local qty = type(p) == "table" and num(p.qty)
        if not qty or now - (num(p.at) or 0) > PENDING_FOR then
            shop.pending[id] = nil
        elseif p.market == nil or p.market == market then
            local have = owned(id)
            local more = have - (num(p.have) or have)
            if more > 0 and atMailbox() then
                local b = notBought[id]
                if b and GetTime() - b.at <= BACK_FOR then
                    local n = min(more, b.n)
                    more, b.n = more - n, b.n - n
                end
                if more > 0 then takeOff(p, more) end
            end
            p.have = have
            if p.qty <= 0 then shop.pending[id] = nil end
        end
    end
end

ns.Listen("InventoryChanged", function()
    if Data.CanWrite() then
        local shop = saved()
        countVendorBuys(shop)   -- reads the rows as they were before this change
        countArrivals(shop)
    end
    changedLater()
end, "shopping arrivals")

-- One line about what this vendor sells and the list still needs.
local MOST_NAMES = 3
local toldVendor = true     -- said, or nothing to say, for this visit

local function vendorLine()
    if toldVendor or not ns.Opt("alerts.vendor") then return end
    local sells, whole = ns.Cost.MerchantItems()
    local names, n = {}, 0
    for _, r in ipairs(Shopping.Order()) do
        local theirs = sells[r.itemID]
        if theirs then
            n = n + 1
            if n <= MOST_NAMES then names[n] = type(theirs) == "string" and theirs or r.name end
        end
    end
    toldVendor = whole or n > 0
    if n == 0 then return end
    if n > MOST_NAMES then names[MOST_NAMES + 1] = (n - MOST_NAMES) .. " more" end
    ns.Print(n == 1 and "%s is on your shopping list. This vendor sells it."
        or "%s are on your shopping list. This vendor sells them.", joined(names))
end

-- The names and prices come in a moment after the window opens, some only with an update.
local function vendorLineSoon()
    if not toldVendor then ns.Debounce("shopping vendor line", 0.8, vendorLine, "shopping vendor line") end
end
ns.On("MERCHANT_UPDATE", vendorLineSoon, "shopping vendor line")

ns.On("MERCHANT_SHOW", function()
    vendorBase, vendorApart = {}, {}
    local shop = saved()
    fresh()
    for id in pairs(shop and shop.items or {}) do vendorBase[id] = owned(id) end
    toldVendor = shop == nil
    vendorLineSoon()
end, "shopping merchant")
-- The next purchase is measured by the rows as they are now, also with no list on screen.
ns.Listen("ShoppingChanged", function()
    if not vendorBase then return end
    fresh()
    for id in pairs(saved() and saved().items or {}) do vendorBase[id] = vendorBase[id] or owned(id) end
end, "shopping merchant")
-- The bags are read a moment after the last purchase.
ns.On("MERCHANT_CLOSED", function()
    local was = vendorBase
    toldVendor = true
    ns.After(1.5, function()
        if vendorBase == was then vendorBase = nil end
    end, "shopping merchant")
end, "shopping merchant")

-- Making a listed recipe takes one off its count. A recipe's ID is its spell's ID,
-- so this counts crafts from any profession window.
-- UNVERIFIED (Tcraft): that every craft on this client ends in this event once.
local castFrame = CreateFrame("Frame")
castFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
castFrame:SetScript("OnEvent", ns.Guard(function(_, _, _, _, spellID)
    if not num(spellID) or not Data.CanWrite() then return end
    local shop = saved()
    if #shop.recipes == 0 then return end
    local count, index = Shopping.OnList(spellID)
    if not index then return end
    if count > 1 then shop.recipes[index].count = count - 1 else table.remove(shop.recipes, index) end
    changedLater()
end, "shopping crafted"))

---------------------------------------------------------------------------
-- Search all, through DaylightUI's own search queue
---------------------------------------------------------------------------

local function endSearch(run)
    if S.search ~= run then return end
    if run.timer then run.timer:Cancel() end
    S.search = nil
    changed()
    if run.onProgress then run.onProgress(run.done, run.total, true) end
end

local function waitForAnswer(run)
    if run.timer then run.timer:Cancel() end
    run.timer = ns.NewTimer(SEARCH_IDLE, function() endSearch(run) end, "shopping search end")
end

function Shopping.Searching()
    if S.search then return S.search.done, S.search.total end
    return nil
end

local WHY_NOT = {
    closed = "Open the auction house first.",
    off = "DaylightUI's auction house is off.",
    window = "This needs DaylightUI's auction window.",
}

-- Why nothing can be bought from the list right now | nil.
function Shopping.WhyClosed()
    if D.AuctionOpen() then return nil end
    return (D.AtAuction() or not D.Has("auction")) and WHY_NOT.window or WHY_NOT.closed
end

function Shopping.SearchAll(onProgress)
    if S.search then return false, "Still searching." end
    if not D.Has("requests") then return false, WHY_NOT.off end
    -- what the list picked first, then everything else that would do for the same slots
    local ids, listed, list = {}, {}, Shopping.GetList()
    local function want(id)
        if listed[id] or vendorPrice(id) then return end
        listed[id] = true
        ids[#ids + 1] = id
    end
    for _, r in ipairs(list) do want(r.itemID) end
    for _, r in ipairs(list) do
        for _, g in ipairs(r.groups) do
            for _, id in ipairs(g.ids) do want(id) end
        end
    end
    if #ids == 0 then
        return false, #list > 0 and "Everything left comes from a vendor." or "Your shopping list is empty."
    end
    local run = { done = 0, total = #ids, waiting = {}, onProgress = onProgress }
    for _, id in ipairs(ids) do run.waiting[id] = true end
    S.search = run
    wipe(S.none)
    wipe(S.passed)
    waitForAnswer(run)
    local ok, why = D.Request(ids, function(id, price, _, reason)
        price = num(price)
        if price then
            S.answer[id] = { price = price, at = GetTime() }
            S.none[id] = nil
        elseif reason == "none" then
            S.answer[id] = nil
            S.none[id] = true
        end
        if S.search ~= run or not run.waiting[id] then return end
        run.waiting[id] = nil
        run.done = run.done + 1
        if run.done >= run.total or reason == "closed" then return endSearch(run) end
        waitForAnswer(run)
        changedLater()
        if run.onProgress then run.onProgress(run.done, run.total, false) end
    end, "shopping search")
    if not ok then
        if S.search == run then
            run.timer:Cancel()
            S.search = nil
        end
        return false, WHY_NOT[why] or "The search didn't start. Try again in a moment."
    end
    return true
end

---------------------------------------------------------------------------
-- Buy next
---------------------------------------------------------------------------

-- The item Buy next opened comes first while it needs more, then the list in the order on
-- screen. With everything skipped once it starts over. What was bought already for someone
-- who doesn't count isn't offered twice.
function Shopping.Next()
    local list = Shopping.Order()
    local first, unpassed, apart
    for _, r in ipairs(list) do
        if boughtApart(r) >= r.missing then
            apart = true
        elseif not r.vendor and not r.none then
            first = first or r
            if not S.passed[r.itemID] then
                if r.itemID == S.opened then return r end
                unpassed = unpassed or r
            end
        end
    end
    if first then return unpassed or first end
    if #list == 0 then
        return nil, #S.recipes > 0 and "There is nothing left to buy." or "Your shopping list is empty."
    end
    if apart then
        return nil, "You bought what's left. It isn't counted, because the list counts only " .. charName(Shopping.FromKey()) .. "."
    end
    for _, r in ipairs(list) do
        if not r.vendor then return nil, "Nobody is selling what's left on your list." end
    end
    return nil, "Everything left comes from a vendor."
end

-- The row the next press goes to. Next opens an item that is already open on Buy again only
-- to skip it, so while one is open the button names the one after it.
function Shopping.Upcoming()
    local r, why = Shopping.Next()
    if not r then return nil, why end
    local open, id = D.Tab() == "buy" and D.Buy.Open(), r.itemID
    if S.opened ~= id or not (open and open.itemID == id or S.look and S.look.id == id) then return r end
    local was = S.passed[id]
    S.passed[id] = true
    r = Shopping.Next()
    S.passed[id] = was
    return r
end

---------------------------------------------------------------------------
-- The search behind it. When the results are in and the item didn't open, nobody
-- sells it or the player's own filters on Buy hide it, and Buy next moves on.
---------------------------------------------------------------------------

-- look: { id, name, at, query (the search as it was sent), done (when it was answered) }
ns.HookSecure(C_AuctionHouse, "SendBrowseQuery", function(query)
    local look = S.look
    if not look then return end
    local words = type(query) == "table" and query.searchString
    if ns.IsSecret(words) or words ~= look.name then
        S.look = nil   -- the player looks for something else
        return
    end
    look.query, look.done = query, nil
end, "shopping search sent")

local function resultsIn()
    local look = S.look
    if look and look.query and not look.done and C_AuctionHouse.HasFullBrowseResults() == true then look.done = GetTime() end
end
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", resultsIn, "shopping search results")
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", resultsIn, "shopping search results")
ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function() S.look = nil end, "shopping search failed")

D.Buy.OnChange(function(open)
    if not open then return end
    S.look = nil
    if S.none[open.itemID] and (num(open.listed) or 0) > 0 then
        S.none[open.itemID] = nil
        changedLater()
    end
end, "shopping item opened")

-- "busy", "over", or nil when there is no search or its item opened. DaylightUI reads
-- the results over a few frames, so over comes a second later.
local function lookState()
    local look, now = S.look, GetTime()
    if not look then return nil end
    if (look.done and now - look.done >= 1) or now - look.at > LOOK_FOR then return "over" end
    return "busy"
end

local function inResults(itemID)
    local list = C_AuctionHouse.GetBrowseResults()
    for _, b in ipairs(type(list) == "table" and list or {}) do
        if type(b.itemKey) == "table" and num(b.itemKey.itemID) == itemID then return true end
    end
    return false
end

local ONLY = { "UncollectedOnly", "UsableOnly", "CurrentExpansionOnly", "UpgradesOnly", "LegendaryCraftedItemOnly" }
local QUALITY = { [0] = "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality",
                  "LegendaryQuality", "ArtifactQuality" }

-- Whether a search went out with filters that can leave an item of this quality out.
local function mayHide(query, quality)
    if num(query.minLevel) or num(query.maxLevel) then return true end
    if type(query.filters) ~= "table" then return false end
    local values, on = Enum.AuctionHouseFilter, {}
    for _, v in ipairs(query.filters) do on[v] = true end
    for _, name in ipairs(ONLY) do
        if values[name] and on[values[name]] then return true end
    end
    local own = values[QUALITY[quality or -1]]
    return own ~= nil and not on[own]
end

-- Why the search that is over didn't open the row, for the player.
local function whyNotFound(r)
    local look = S.look
    if not look.done then return "The search for " .. r.name .. " got no answer." end
    if inResults(r.itemID) then
        return D.Has("buy") and "The max price you set on Buy hides " .. r.name .. "." or nil
    end
    if mayHide(look.query, r.quality) then
        local a = S.answer[r.itemID]
        if a and GetTime() - a.at <= FRESH then return "Your filters on Buy hide " .. r.name .. "." end
        return "Buy doesn't show " .. r.name .. ": your filters there hide it, or nobody is selling it."
    end
    S.none[r.itemID] = true
    S.answer[r.itemID] = nil
    changed()
    return "Nobody is selling " .. r.name .. "."
end

local function openRow(r)
    S.look = { id = r.itemID, name = r.name, at = GetTime() }   -- the search may go out within the call
    local left = r.missing - boughtApart(r)
    local ok, why = D.OpenOnBuy(r.itemID, left > 0 and left or r.missing)
    if ok then S.opened = r.itemID else S.look = nil end
    return ok, why
end

function Shopping.BuyItem(itemID)
    fresh()
    local r = S.byItem[itemID]
    if not r or r.missing < 1 then return false, "That's no longer on your list." end
    S.passed[r.itemID] = nil
    return openRow(r)
end

-- Pressed again while the item it opened still shows on Buy, or when Buy has nothing
-- of it to show, it goes on to the next one.
function Shopping.BuyNext()
    local r, why = nil, Shopping.WhyClosed()
    if why then return false, why end
    r, why = Shopping.Next()
    if not r then return false, why end
    if S.look and S.look.id == r.itemID then
        local state = lookState()
        if state == "busy" then
            D.ShowTab("buy")
            return true
        end
        local id, note = r.itemID, whyNotFound(r)
        S.look, S.passed[id] = nil, true
        r = Shopping.Next()
        if not r or r.itemID == id then   -- nothing else to go on to
            S.opened, S.passed[id] = nil, nil
            return false, note
        end
        if S.passed[r.itemID] then wipe(S.passed) end
        if note then ns.Print(note) end   -- the window moves on to the next item
        return openRow(r)
    end
    local open = D.Buy.Open()
    if open and S.opened == r.itemID and open.itemID == r.itemID then
        if open.opening then return true end   -- its sellers are still coming in
        if open.listed == 0 or D.Tab() == "buy" then
            S.passed[r.itemID] = true
            r = Shopping.Next()
            if S.passed[r.itemID] then wipe(S.passed) end
        end
    end
    return openRow(r)
end

ns.KeyButton("buyNext", function()
    local ok, why = Shopping.BuyNext()
    if not ok and why then ns.Print(why) end
end)

---------------------------------------------------------------------------
-- What else changes the list
---------------------------------------------------------------------------

D.OnAuction("Closed", function()
    if S.search then endSearch(S.search) end
    wipe(S.answer)
    wipe(S.none)
    wipe(S.passed)
    wipe(S.bought)
    S.opened, S.look = nil, nil
    changedLater()
end, "shopping auction house closed")

ns.Listen("PricesUpdated", function() changedLater() end, "shopping prices")
ns.Listen("VendorPricesUpdated", function() changedLater() end, "shopping vendor prices")
ns.Listen("RecipesUpdated", function() changedLater() end, "shopping recipes")
ns.Listen("PlayerReady", function() changedLater() end, "shopping login")
ns.Listen("MarketChanged", function() changedLater() end, "shopping market")
-- What a forgotten character bought went with it.
ns.Listen("CharForgotten", function(charKey)
    local shop = saved()
    for id, p in pairs(shop and Data.CanWrite() and shop.pending or {}) do
        if type(p) == "table" and type(p.by) == "table" and p.by[charKey] ~= nil then
            local by = buyers(p)
            p.qty = (num(p.qty) or 0) - (by[charKey] or 0)
            p.by[charKey] = nil
            if p.qty <= 0 then shop.pending[id] = nil end
        end
    end
    changedLater()
end, "shopping forgotten")
-- ShoppingChanged follows this one, so the list only has to be marked.
ns.Listen("DataReset", function(what)
    if what ~= "shopping" then return end
    S.dirty, S.opened, S.look = true, nil, nil
    wipe(S.passed)
    wipe(S.bought)
end, "shopping reset")

-- The prices of items on the list stay when old ones are cleaned up.
Data.AddKeepCheck(function(itemID)
    local shop = saved()
    return shop ~= nil and shop.items[itemID] ~= nil
end)

ns.Probe.Register("shopping", function(add)
    local shop = saved()
    if not shop then return add("saved data not loaded") end
    local copper, count, unpriced = Shopping.Total()
    add("rows: %d, total %s, without a price: %d", count, D.Money(copper, { color = false }), unpriced)
    add("counts: %s (saved: %s), grouped by %s", tostring(Shopping.FromKey() or "everybody"), tostring(shop.from), Shopping.Group())
    for _, e in ipairs(Shopping.Recipes()) do
        add("recipe %s x%d for %s: %s", e.name, e.count, tostring(e.charKey), e.state .. (e.words and ", " .. e.words or ""))
    end
    for id, qty in pairs(shop.items) do add("by hand: %s x%s", tostring(id), tostring(qty)) end
    for id, need in pairs(shop.removed) do add("taken off: %s at a need of %s", tostring(id), tostring(need)) end
    for id, p in pairs(shop.pending) do
        local who = {}
        for key, n in pairs(buyers(p)) do who[#who + 1] = key .. " " .. n end
        add("in the mail: %s x%s, owned %s, bought %s, by %s", tostring(id), tostring(p.qty), tostring(p.have), tostring(p.at),
            #who > 0 and table.concat(who, ", ") or "someone")
    end
    add("search running: %s; opened by Buy next: %s", tostring(S.search ~= nil), tostring(S.opened))
end)
