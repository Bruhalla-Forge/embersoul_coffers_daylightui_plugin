-- EmberSoul Coffers: what you own (GPL-3.0, see Core.lua).
--
-- Counts every item in this character's bags and bank and saves the counts with
-- the character (chars[charKey].inv = { bags, bank, bankAt }), so "you own" can
-- cover bags, bank and alts.
--   * Bags are read at login and after every bag change.
--   * The bank is read only while it is open; the saved copy is used after that.
--   * Until Data.CanWrite() the counts live in memory only.
--
-- Public: Inv.GetOwned(itemID), Inv.Where(itemID), Inv.GetOwnedSet(), Inv.BagSlots(),
-- Inv.Refresh(), Inv.BankOpen().
-- Signal: InventoryChanged(charKey), at login, then only when a count changed or a
-- character was forgotten.

local ADDON, ns = ...
local Inv, Data = ns.Inv, ns.Data
if ns.idle then return end

-- This character, kept even before anything may be saved.
local live = {
    bags = {},        -- [itemID] = count
    bank = nil,       -- [itemID] = count, nil until the bank was read this session
    slots = {},       -- bag slots, see Inv.BagSlots
}
local bankOpen = false
local ownedSet        -- cache of Inv.GetOwnedSet

---------------------------------------------------------------------------
-- Reading containers. A slot with a secret item or count is skipped.
---------------------------------------------------------------------------

-- The backpack, four bags and the reagent bag.
local function lastBagIndex()
    return tonumber(NUM_TOTAL_EQUIPPED_BAG_SLOTS) or 5
end

local function plain(v)
    if ns.IsSecret(v) then return nil end
    return v
end

-- Adds one container to counts, and its slots to `slots` when given. Returns
-- how many slots the container has (0 if it can't be read).
local function readContainer(bag, counts, slots)
    local n = C_Container.GetContainerNumSlots(bag)
    if ns.IsSecret(n) or type(n) ~= "number" then return 0 end
    for slot = 1, n do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then
            local itemID, count = plain(info.itemID), plain(info.stackCount)
            if itemID and count then
                counts[itemID] = (counts[itemID] or 0) + count
                if slots then
                    slots[#slots + 1] = {
                        bag = bag, slot = slot, itemID = itemID, count = count,
                        link = plain(info.hyperlink), quality = plain(info.quality), icon = plain(info.iconFileID),
                        bound = plain(info.isBound) == true or nil,
                        locked = plain(info.isLocked) == true or nil,
                    }
                end
            end
        end
    end
    return n
end

-- The containers of this character's bank: each bought tab's ID is one. (The
-- Characterbanktab container only holds the bank bags themselves.)
local function bankContainers()
    local list = {}
    local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, Enum.BankType.Character)
    if ok and type(tabs) == "table" then
        for _, tab in ipairs(tabs) do
            if type(tab) == "table" and type(plain(tab.ID)) == "number" then list[#list + 1] = tab.ID end
        end
    end
    if #list == 0 then
        for i = 1, 9 do
            local id = Enum.BagIndex["CharacterBankTab_" .. i]
            if id then list[#list + 1] = id end
        end
    end
    return list
end

---------------------------------------------------------------------------
-- Snapshots
---------------------------------------------------------------------------

-- This character's saved inv table, or nil while nothing may be saved.
local function savedInv()
    if not Data.CanWrite() then return nil end
    local c = Data.Char(true)
    if not c then return nil end
    if type(c.inv) ~= "table" then c.inv = {} end
    local inv = c.inv
    if type(inv.bags) ~= "table" then inv.bags = {} end
    if type(inv.bank) ~= "table" then inv.bank = {} end
    if type(inv.bankAt) ~= "number" then inv.bankAt = 0 end
    return inv
end

local function sameCounts(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for id, n in pairs(a) do
        if b[id] ~= n then return false end
    end
    for id in pairs(b) do
        if a[id] == nil then return false end
    end
    return true
end

-- Both return true when a count changed, here or in the saved copy.
local function snapshotBags()
    local counts, slots, seen = {}, {}, 0
    for bag = 0, lastBagIndex() do
        seen = seen + readContainer(bag, counts, slots)
    end
    if seen == 0 then return false end   -- the bags aren't in yet: keep the last good read
    local changed = not sameCounts(counts, live.bags)
    live.bags, live.slots = counts, slots
    local inv = savedInv()
    if inv and not sameCounts(counts, inv.bags) then
        inv.bags = Data.CopyTable(counts)
        changed = true
    end
    return changed
end

-- closing: the bank is shutting, so an empty answer isn't trusted.
local function snapshotBank(closing)
    if not bankOpen then return false end
    local counts, seen = {}, 0
    for _, bag in ipairs(bankContainers()) do
        seen = seen + readContainer(bag, counts, nil)
    end
    -- No tab has any slots: not in yet, or already gone. Never save that as empty.
    if seen == 0 or (closing and next(counts) == nil) then return false end
    local changed = not sameCounts(counts, live.bank)
    live.bank = counts
    local inv = savedInv()
    if inv then
        inv.bankAt = time()
        if not sameCounts(counts, inv.bank) then
            inv.bank = Data.CopyTable(counts)
            changed = true
        end
    end
    return changed
end

local function refresh(closing, always)
    local bags, bank = snapshotBags(), snapshotBank(closing)
    if bags or bank or always then
        ownedSet = nil
        ns.Fire("InventoryChanged", Data.CharKey())
    end
end

-- Reads the bags, and the bank while it is open, now.
function Inv.Refresh() refresh() end

local function refreshSoon()
    ns.Debounce("inventory", 0.3, Inv.Refresh, "inventory refresh")
end

-- True while the bank can be read.
function Inv.BankOpen()
    return bankOpen
end

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------

-- This character's bank: read this session, else saved, else the game's own
-- count of everything less the bags.
local function myBankCount(itemID)
    if live.bank then return live.bank[itemID] or 0 end
    local c = Data.Char(false)
    local inv = c and c.inv
    if type(inv) == "table" and type(inv.bank) == "table" and (tonumber(inv.bankAt) or 0) > 0 then
        return inv.bank[itemID] or 0
    end
    -- GetItemCount(item, includeBank, includeUses, includeReagentBank, includeAccountBank)
    local ok, all = pcall(C_Item.GetItemCount, itemID, true, false, true, false)
    local ok2, bags = pcall(C_Item.GetItemCount, itemID, false, false, false, false)
    if ok and ok2 and not ns.AnySecret(all, bags) and type(all) == "number" and type(bags) == "number" then
        return math.max(0, all - bags)
    end
    return 0
end

-- Calls fn(charKey, character, bags, bank) for every other character on this market
-- who has the item.
local function eachAlt(itemID, fn)
    local db = Data.db
    if not db then return end
    local me, market = Data.CharKey(), Data.MarketKey()
    for key, c in pairs(db.chars) do
        if key ~= me and type(c) == "table" and type(c.inv) == "table"
                and (c.market == nil or market == nil or c.market == market) then
            local bags = type(c.inv.bags) == "table" and tonumber(c.inv.bags[itemID]) or 0
            local bank = type(c.inv.bank) == "table" and tonumber(c.inv.bank[itemID]) or 0
            if bags + bank > 0 then fn(key, c, bags, bank) end
        end
    end
end

-- -> total, { bags = n, bank = n, alts = { [charKey] = n } }. Alts: only
-- characters on the same market, since they can mail it over.
function Inv.GetOwned(itemID)
    itemID = tonumber(itemID)
    local detail = { bags = 0, bank = 0, alts = {} }
    if not itemID then return 0, detail end
    detail.bags = live.bags[itemID] or 0
    detail.bank = myBankCount(itemID)
    local total = detail.bags + detail.bank
    eachAlt(itemID, function(key, _, bags, bank)
        detail.alts[key] = bags + bank
        total = total + bags + bank
    end)
    return total, detail
end

-- The same by character: { bags, bank, chars = { { charKey, name, isMe, bags, bank,
-- count }, ... } }. bags and bank are this character's. chars: only those who have any,
-- me first, then by name; their counts add up to GetOwned's total.
function Inv.Where(itemID)
    itemID = tonumber(itemID)
    local out = { bags = 0, bank = 0, chars = {} }
    if not itemID then return out end
    out.bags, out.bank = live.bags[itemID] or 0, myBankCount(itemID)
    local list = out.chars
    eachAlt(itemID, function(key, c, bags, bank)
        local name = type(c.name) == "string" and c.name or tostring(key):match("^([^%-]+)") or tostring(key)
        list[#list + 1] = { charKey = key, name = name, isMe = false, bags = bags, bank = bank, count = bags + bank }
    end)
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.charKey) < tostring(b.charKey)
    end)
    if out.bags + out.bank > 0 then
        local me = Data.CharKey()
        table.insert(list, 1, { charKey = me, name = Data.Me().name or tostring(me or "?"):match("^([^%-]+)"), isMe = true,
                                bags = out.bags, bank = out.bank, count = out.bags + out.bank })
    end
    return out
end

-- This character's bag slots: { { bag, slot, itemID, count, link, quality, icon,
-- bound, locked }, ... }, as of the last read. The rows are shared: read only.
function Inv.BagSlots()
    local out = {}
    for i = 1, #live.slots do out[i] = live.slots[i] end
    return out
end

-- { [itemID] = true } for everything any character owns, on every market.
function Inv.GetOwnedSet()
    if ownedSet then return ownedSet end
    local set = {}
    local function add(list)
        if type(list) ~= "table" then return end
        for id in pairs(list) do set[id] = true end
    end
    add(live.bags)
    add(live.bank)
    for _, c in pairs(Data.db and Data.db.chars or {}) do
        local inv = type(c) == "table" and c.inv
        if type(inv) == "table" then
            add(inv.bags)
            add(inv.bank)
        end
    end
    ownedSet = set
    return set
end

-- The price history of anything a character owns is kept.
Data.AddKeepCheck(function(itemID) return Inv.GetOwnedSet()[itemID] == true end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

ns.Listen("PlayerReady", function() refresh(false, true) end, "inventory login")
ns.Listen("DataReady", function() ownedSet = nil end, "inventory data")
-- What a forgotten character had is gone from every count.
ns.Listen("CharForgotten", function()
    ownedSet = nil
    ns.Fire("InventoryChanged", Data.CharKey())
end, "inventory forgotten")

ns.On("BAG_UPDATE_DELAYED", refreshSoon, "inventory bags")

ns.On("BANKFRAME_OPENED", function()
    bankOpen = true
    refreshSoon()
end, "inventory bank open")

-- One more read as it closes: a deposit made just before may still be waiting.
ns.On("BANKFRAME_CLOSED", function()
    if not bankOpen then return end
    refresh(true)
    bankOpen = false
end, "inventory bank close")

ns.On("PLAYERBANKSLOTS_CHANGED", function()
    if bankOpen then refreshSoon() end
end, "inventory bank slots")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

local function count(t)
    local n = 0
    for _ in pairs(type(t) == "table" and t or {}) do n = n + 1 end
    return n
end

ns.Probe.Register("inventory", function(add)
    add("bags 0-%d: %d slots used, %d different items", lastBagIndex(), #live.slots, count(live.bags))
    local c = Data.Char(false)
    local inv = c and type(c.inv) == "table" and c.inv or {}
    local at = tonumber(inv.bankAt) or 0
    add("bank open: %s, read this session: %s, saved: %d items, %s", tostring(bankOpen), tostring(live.bank ~= nil),
        count(inv.bank), at > 0 and date("%Y-%m-%d %H:%M", at) or "never")
    local list = {}
    for _, id in ipairs(bankContainers()) do
        list[#list + 1] = id .. ":" .. tostring(C_Container.GetContainerNumSlots(id))
    end
    add("bank containers (id:slots): %s", table.concat(list, ", "))
    local alts = 0
    for key, ch in pairs(Data.db and Data.db.chars or {}) do
        if key ~= Data.CharKey() and type(ch) == "table" and type(ch.inv) == "table" then alts = alts + 1 end
    end
    add("other characters with saved items: %d", alts)
end)
