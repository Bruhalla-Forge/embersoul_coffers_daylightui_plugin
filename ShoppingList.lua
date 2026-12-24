-- EmberSoul Coffers: the shopping list (GPL-3.0, see Core.lua).
--
-- What to buy. The list remembers recipes with how many of each to make, plus
-- items added by hand, and works out the materials each time it is read: two
-- recipes sharing a material add up, and what you own (bags, bank and characters
-- on this market) is counted once. It is shared by the whole account.
--
-- Saved in db.shopping:
--   recipes = { { recipeID, charKey, count }, ... }   crafting one takes one off
--   items   = { [itemID] = how many to buy, whatever you own }
--   removed = { [itemID or "itemID,itemID"] = need }   materials taken off by the player,
--       a slot that takes several items under all of them; hidden until the recipes
--       need more than that, or it is added again
--   pending = { [itemID] = { qty, at, have, market } }   bought, still in the mail. It
--       goes down as the items are taken from the mail (have: how many were owned at the
--       last look), and is dropped after three days. It only counts on the market it
--       was bought on.
--
--   Shopping.GetList() -> rows, dearest first, what a vendor sells last. Read only:
--       { itemID, name, icon, quality, need, have, missing, unit, cost, source,
--         vendor, manual, recipes = { { recipeID, count, name }, ... },
--         owned, coming, none }
--       have: what the recipes can use of what you own. owned: all you own.
--       coming: bought and in the mail. missing: still to get. manual: added by hand.
--       source: "vendor", "now" (seen this hour) or "usual". none: the last search
--       found nobody selling it.
--   Shopping.Total() -> copper, count, unpriced
--   Shopping.Recipes() -> { { index, recipeID, charKey, count, name, icon, unread, ready }, ... }
--       unread: its materials aren't known yet. ready: nothing is missing for it.
--   Shopping.AddRecipe(recipeID, charKey | nil, count), Shopping.SetRecipe(index, count),
--   Shopping.RemoveRecipe(index), Shopping.OnList(recipeID, charKey | nil) -> count, index
--   Shopping.Add(itemID, qty), Shopping.Remove(itemID), Shopping.ClearAll() -> bool
--   Shopping.Materials(recipeID, charKey | nil, count) -> { { itemID, ids, name, icon,
--       quality, need, have, missing, unit, cost, source, vendor }, ... } | nil, info
--   Shopping.Price(itemID) -> copper | nil, source     Shopping.ItemInfo(itemID) -> name, icon, quality
--   Shopping.CopyText() -> text     Shopping.Bought(itemID, qty)
--   Shopping.SearchAll(onProgress(done, total, finished)) -> ok, why
--   Shopping.Searching() -> done, total | nil
--   Shopping.Next() -> row | nil, why
--   Shopping.WhyClosed() -> why nothing can be bought from the list right now | nil
--   Shopping.BuyNext(), Shopping.BuyItem(itemID) -> ok, why. They open the item on
--       DaylightUI's Buy tab with the amount filled in. They never buy.
-- Signal: ShoppingChanged(), also when prices or what you own changed.

local ADDON, ns = ...
if ns.idle then return end

local Shopping, Data, D = ns.Shopping, ns.Data, ns.D
local floor, max, min = math.floor, math.max, math.min

local TIMES = " \195\151 "
local MOST = 9999                 -- the highest amount for a recipe or an item
local PENDING_FOR = 3 * 86400     -- seconds bought items are waited for
local FRESH = 3600                -- seconds a seen price counts as today's
local SEARCH_IDLE = 40            -- seconds without an answer that end a search
local LOOK_FOR = 20               -- seconds a search on Buy may take

local S = {
    dirty = true,
    list = {}, byItem = {},       -- the rows, and the row an itemID belongs to
    recipes = {},
    total = 0, unpriced = 0,
    read = {},                    -- recipeID -> { slots, info }, read from the game
    names = {}, noName = {},      -- itemIDs whose names load, or can't
    answer = {},                  -- itemID -> { price, at }: this visit's search
    none = {},                    -- itemID -> true: nobody sells it
    passed = {},                  -- itemID -> true: skipped with Buy next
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

-- How many of an item are in the mail on this market.
local function inMail(shop, itemID)
    local p = shop.pending[itemID]
    if type(p) ~= "table" or (p.market ~= nil and p.market ~= Data.MarketKey()) then return 0 end
    return num(p.qty) or 0
end

local function owned(itemID)
    local get = ns.Inv.GetOwned
    return type(get) == "function" and num((get(itemID))) or 0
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

-- What buying one costs. An item a vendor sells is priced at the vendor.
function Shopping.Price(itemID)
    local v = vendorPrice(itemID)
    if v then return v, "vendor" end
    local a = S.answer[itemID]
    if a and GetTime() - a.at <= FRESH then return a.price, "now" end
    local Prices = ns.Prices
    if type(Prices.GetLowest) == "function" then
        local low, at = Prices.GetLowest(itemID)
        low, at = num(low), num(at)
        if low and low > 0 and at and time() - at <= FRESH then return low, "now" end
    end
    local usual = type(Prices.GetUsual) == "function" and num((Prices.GetUsual(itemID))) or nil
    if usual and usual > 0 then return usual, "usual" end
    return nil
end

---------------------------------------------------------------------------
-- A recipe's materials
---------------------------------------------------------------------------

-- -> slots { { ids, qty }, ... } | nil, info { name, icon } | nil. Nil slots: they
-- can't be read until the profession is opened.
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
    local name = C_Spell.GetSpellName(recipeID)
    if ns.IsSecret(name) or type(name) ~= "string" or name == "" then return "Recipe " .. recipeID end
    return name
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

function Shopping.Materials(recipeID, charKey, count)
    recipeID = num(tonumber(recipeID))
    if not recipeID then return nil end
    count = amount(count) or 1
    local slots, info = slotsOf(recipeID, charKey or Data.CharKey())
    local about = { name = recipeName(recipeID, info), icon = type(info) == "table" and info.icon or nil,
                    unpriceable = type(info) == "table" and info.unpriceable or nil }
    if not slots then return nil, about end
    local out = {}
    for _, slot in ipairs(slots) do
        local qty = type(slot) == "table" and num(slot.qty)
        if qty and type(slot.ids) == "table" and slot.ids[1] then
            local id, unit, source = pick(slot.ids)
            local r = { itemID = id, ids = slot.ids, need = qty * count, have = 0, unit = unit, source = source,
                        vendor = source == "vendor" }
            for _, any in ipairs(slot.ids) do r.have = r.have + owned(any) end
            r.missing = max(0, r.need - r.have)
            r.cost = unit and floor(unit * r.missing) or nil
            r.name, r.icon, r.quality = Shopping.ItemInfo(id)
            out[#out + 1] = r
        end
    end
    return out, about
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

local function byCost(a, b)
    if a.vendor ~= b.vendor then return b.vendor end
    if a.cost ~= b.cost then
        if not a.cost then return false end
        if not b.cost then return true end
        return a.cost > b.cost
    end
    if a.name ~= b.name then return a.name < b.name end
    return a.itemID < b.itemID
end

-- What a slot is known by: its item, or all the items it takes. -> key, the items sorted
local function slotKey(ids)
    local sorted = {}
    for i, id in ipairs(ids) do sorted[i] = id end
    table.sort(sorted)
    return #sorted == 1 and sorted[1] or table.concat(sorted, ","), sorted
end

-- Every recipe's slots, those that take the same items as one group.
local function gather(shop)
    local groups, byKey, entries, allRead = {}, {}, {}, true
    for index, e in ipairs(shop.recipes) do
        local recipeID, count = num(e.recipeID), amount(e.count)
        if recipeID and count then
            local slots, info = slotsOf(recipeID, e.charKey)
            local entry = { index = index, recipeID = recipeID, charKey = e.charKey, count = count,
                            name = recipeName(recipeID, info), icon = type(info) == "table" and info.icon or nil,
                            unread = slots == nil, groups = {} }
            entries[#entries + 1] = entry
            if not slots then allRead = false end
            for _, slot in ipairs(slots or {}) do
                local qty = type(slot) == "table" and num(slot.qty)
                if qty and qty > 0 and type(slot.ids) == "table" and slot.ids[1] then
                    local key, ids = slotKey(slot.ids)
                    local g = byKey[key]
                    if not g then
                        g = { key = key, ids = ids, need = 0, recipes = {} }
                        byKey[key] = g
                        groups[#groups + 1] = g
                    end
                    g.need = g.need + qty * count
                    if g.recipes[#g.recipes] ~= entry then g.recipes[#g.recipes + 1] = entry end
                    entry.groups[#entry.groups + 1] = g
                end
            end
        end
    end
    return groups, entries, allRead
end

-- Hands out what you own and what is in the mail. Slots with the fewest choices go
-- first, so nothing is counted twice and little is wasted.
local function share(groups, shop)
    table.sort(groups, function(a, b)
        if #a.ids ~= #b.ids then return #a.ids < #b.ids end
        return a.key < b.key
    end)
    local own, mail = {}, {}
    for _, g in ipairs(groups) do
        g.have, g.coming = 0, 0
        for _, id in ipairs(g.ids) do
            own[id] = own[id] or owned(id)
            local n = min(own[id], g.need - g.have)
            own[id], g.have = own[id] - n, g.have + n
        end
        for _, id in ipairs(g.ids) do
            mail[id] = mail[id] or inMail(shop, id)
            local n = min(mail[id], g.need - g.have - g.coming)
            mail[id], g.coming = mail[id] - n, g.coming + n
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

local function build()
    local shop = saved()
    local rows, byID, byItem = {}, {}, {}
    local function row(id)
        local r = byID[id]
        if not r then
            r = { itemID = id, groups = {}, recipeNeed = 0, have = 0, coming = 0, manualQty = 0, recipes = {} }
            byID[id] = r
            rows[#rows + 1] = r
        end
        return r
    end

    local groups, entries, allRead = gather(shop)
    local used = {}
    share(groups, shop)
    for _, g in ipairs(groups) do
        if not takenOff(g, shop, used) then
            local r = row((pick(g.ids)))
            r.recipeNeed, r.have, r.coming = r.recipeNeed + g.need, r.have + g.have, r.coming + g.coming
            r.groups[#r.groups + 1] = g
            for _, e in ipairs(g.recipes) do
                if not r.recipes[e] then
                    r.recipes[e] = true
                    r.recipes[#r.recipes + 1] = { recipeID = e.recipeID, count = e.count, name = e.name }
                end
            end
        end
    end
    for id, qty in pairs(shop.items) do
        qty = amount(qty)
        if qty and num(id) then row(id).manualQty = qty end
    end

    local list, total, unpriced = {}, 0, 0
    for _, r in ipairs(rows) do
        r.recipeMissing = max(0, r.recipeNeed - r.have - r.coming)
        r.need = r.recipeNeed + r.manualQty
        r.missing = r.recipeMissing + r.manualQty
        r.manual = r.manualQty > 0
        for _, g in ipairs(r.groups) do
            for _, id in ipairs(g.ids) do byItem[id] = byItem[id] or r end
        end
        if r.missing > 0 then
            r.owned = owned(r.itemID)
            r.unit, r.source = Shopping.Price(r.itemID)
            r.vendor = r.source == "vendor"
            r.cost = r.unit and floor(r.unit * r.missing) or nil
            r.none = S.none[r.itemID] == true
            r.name, r.icon, r.quality = Shopping.ItemInfo(r.itemID)
            list[#list + 1] = r
            if r.cost then total = total + r.cost else unpriced = unpriced + 1 end
        end
    end
    for _, r in ipairs(rows) do byItem[r.itemID] = r end   -- an item's own row before one it could stand in for
    table.sort(list, byCost)

    for _, e in ipairs(entries) do
        e.ready = not e.unread
        for _, g in ipairs(e.groups) do
            if g.have < g.need then e.ready = false end
        end
        e.groups = nil
    end
    -- Nothing to hide any more: only sure once every recipe could be read.
    if allRead and Data.CanWrite() then
        for key in pairs(shop.removed) do
            if not used[key] then shop.removed[key] = nil end
        end
    end
    S.list, S.byItem, S.recipes, S.total, S.unpriced = list, byItem, entries, total, unpriced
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

function Shopping.CopyText()
    local lines = {}
    for _, r in ipairs(Shopping.GetList()) do lines[#lines + 1] = r.missing .. TIMES .. r.name end
    return table.concat(lines, "\n")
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

-- A purchase that went through: the recipes' share waits for the mail, the rest
-- comes off what was added by hand.
function Shopping.Bought(itemID, qty)
    itemID, qty = num(tonumber(itemID)), num(tonumber(qty))
    if not itemID or not qty or qty < 1 or not Data.CanWrite() then return end
    fresh()
    local shop, r = saved(), S.byItem[itemID]
    if not r then return end
    local toRecipes = min(qty, r.recipeMissing)
    if toRecipes > 0 then
        shop.pending[itemID] = { qty = inMail(shop, itemID) + toRecipes, at = time(), have = owned(itemID),
                                 market = Data.MarketKey() }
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

-- What was bought at a merchant comes off the hand-added amounts too, past what the
-- recipes took.
local function countVendorBuys(shop)
    if not vendorBase then return end
    for id, had in pairs(vendorBase) do
        local now, left = owned(id), amount(shop.items[id])
        if left and now > had then
            local r = S.byItem[id]
            local extra = now - had - (r and r.recipeMissing or 0)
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

-- Mail that arrived: more owned than at the last look, at a mailbox. What comes from
-- anywhere else isn't what was bought.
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
                qty = qty - more
            end
            p.have, p.qty = have, qty
            if qty <= 0 then shop.pending[id] = nil end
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

ns.On("MERCHANT_SHOW", function()
    vendorBase = {}
    local shop = saved()
    fresh()
    for id in pairs(shop and shop.items or {}) do vendorBase[id] = owned(id) end
end, "shopping merchant")
-- The bags are read a moment after the last purchase.
ns.On("MERCHANT_CLOSED", function()
    local was = vendorBase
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
    window = "Buy next needs DaylightUI's auction window.",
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

-- The item Buy next opened comes first while it needs more, then the list in order.
-- With everything skipped once it starts over.
function Shopping.Next()
    local list = Shopping.GetList()
    local first, unpassed
    for _, r in ipairs(list) do
        if not r.vendor and not r.none then
            first = first or r
            if not S.passed[r.itemID] then
                if r.itemID == S.opened then return r end
                unpassed = unpassed or r
            end
        end
    end
    if first then return unpassed or first end
    if #list == 0 then return nil, "Your shopping list is empty." end
    for _, r in ipairs(list) do
        if not r.vendor then return nil, "Nobody is selling what's left on your list." end
    end
    return nil, "Everything left comes from a vendor."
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
    local ok, why = D.OpenOnBuy(r.itemID, r.missing)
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
    S.opened, S.look = nil, nil
    changedLater()
end, "shopping auction house closed")

ns.Listen("PricesUpdated", function() changedLater() end, "shopping prices")
ns.Listen("VendorPricesUpdated", function() changedLater() end, "shopping vendor prices")
ns.Listen("RecipesUpdated", function() changedLater() end, "shopping recipes")
ns.Listen("PlayerReady", function() changedLater() end, "shopping login")
ns.Listen("MarketChanged", function() changedLater() end, "shopping market")
-- ShoppingChanged follows this one, so the list only has to be marked.
ns.Listen("DataReset", function(what)
    if what ~= "shopping" then return end
    S.dirty, S.opened, S.look = true, nil, nil
    wipe(S.passed)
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
    for _, e in ipairs(Shopping.Recipes()) do
        add("recipe %s x%d for %s%s", e.name, e.count, tostring(e.charKey), e.unread and " (materials unknown)" or "")
    end
    for id, qty in pairs(shop.items) do add("by hand: %s x%s", tostring(id), tostring(qty)) end
    for id, need in pairs(shop.removed) do add("taken off: %s at a need of %s", tostring(id), tostring(need)) end
    for id, p in pairs(shop.pending) do
        add("in the mail: %s x%s, owned %s, bought %s", tostring(id), tostring(p.qty), tostring(p.have), tostring(p.at))
    end
    add("search running: %s; opened by Buy next: %s", tostring(S.search ~= nil), tostring(S.opened))
end)
