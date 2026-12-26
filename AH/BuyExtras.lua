-- EmberSoul Coffers: extras on DaylightUI's Buy tab (GPL-3.0, see Core.lua).
--
--   * Deals only: a switch that leaves the results at or under DaylightUI's own Deal
--     price, those it shows in green (D.DealShare). Off again after a /reload.
--   * Under the open item: what each costs on average for the amount you're buying, sales
--     per day, how many you own, what yours cost and what your shopping list still needs
--     (ah.buyInfo).
-- The item's price history is in the side window (AH/Side.lua). DaylightUI's searching
-- and buying are never touched.

local ADDON, ns = ...
if ns.idle then return end

local D, Prices = ns.D, ns.Prices

local dealsOnly = false

-- A plain number, or nil.
local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

local function ask(fn, itemID)
    if type(fn) ~= "function" then return nil end
    return num((fn(itemID)))
end

local function ownedText(itemID)
    local get = ns.Inv.GetOwned
    if type(get) ~= "function" then return nil end
    local total, where = get(itemID)
    total = num(total)
    if not total or total < 1 then return nil end
    local others = 0
    for _, n in pairs(type(where) == "table" and type(where.alts) == "table" and where.alts or {}) do
        others = others + (num(n) or 0)
    end
    if others <= 0 then return tostring(total) end
    if others >= total then return total .. " on other characters" end
    return total .. " (" .. others .. " on other characters)"
end

-- What the shopping list still wants of an item.
local function wanted(itemID)
    for _, r in ipairs(ns.Shopping.GetList()) do
        if r.itemID == itemID then return r.missing end
    end
    return nil
end

---------------------------------------------------------------------------
-- Deals only
---------------------------------------------------------------------------

local function isDeal(row, share)
    local pct = num(row.pct)
    if not pct then
        local unit, usual = num(row.unit), num(row.usual)
        if not (unit and usual) or usual <= 0 then return false end
        pct = unit / usual * 100
    end
    return pct <= share
end

D.Buy.WrapRows(function(rows)
    if not dealsOnly then return end
    local share = D.DealShare()
    for i = #rows, 1, -1 do
        if not isDeal(rows[i], share) then table.remove(rows, i) end
    end
end, "deals only")

D.Buy.AddSwitch({
    text = "Deals only",
    get = function() return dealsOnly end,
    set = function(on) dealsOnly = on and true or false end,
    tip = "Only shows items well under their usual price. An item without a usual price is left out. Deal price in DaylightUI's auction options says how far under.",
})

---------------------------------------------------------------------------
-- Under the open item
---------------------------------------------------------------------------

-- What each of the chosen amount costs, as dearer listings come in | nil for one, or when
-- not all of it is for sale.
local function averageText(open)
    local n, total = num(open.amount), num(open.total)
    if not open.commodity or not n or n < 2 or not total then return nil end
    return "Buying " .. n .. " costs " .. D.Money(total / n) .. " each on average."
end

local averageShown        -- the sentence as last written
D.Buy.WrapWhy(function(text, open)
    averageShown = nil
    if ns.Opt("ah.buyInfo") == false or not open or not open.itemID then return nil end
    local id, bits = open.itemID, {}
    local need = wanted(id)
    if need then bits[#bits + 1] = "Your shopping list needs " .. need .. "." end
    averageShown = averageText(open)
    bits[#bits + 1] = averageShown
    local perDay = ask(Prices.GetPerDay, id)
    if perDay and perDay > 0 then bits[#bits + 1] = "About " .. perDay .. " sold a day." end
    local owned = ownedText(id)
    if owned then bits[#bits + 1] = "You own " .. owned .. "." end
    local cost = ask(Prices.GetCost, id)
    if cost then bits[#bits + 1] = "Yours cost " .. D.Money(cost) .. " each on average." end
    if #bits == 0 then return nil end
    return (type(text) == "string" and text ~= "" and text .. " " or "") .. table.concat(bits, " ")
end, "buy tab facts")

-- DaylightUI writes that text as the item's sellers come in, not when the amount changes.
D.Buy.OnChange(function(open)
    if ns.Opt("ah.buyInfo") == false or not open or averageText(open) == averageShown then return end
    ns.Debounce("buy average", 0.2, D.Buy.Refresh, "buy tab average")
end, "buy tab average")

-- The results already in go by a changed Deal price at once.
ns.me.On("SettingChanged", ns.Guard(function(scope, path)
    if dealsOnly and scope == "AuctionHouse" and path == "dealBelow" then D.Buy.Refresh(true) end
end, "deals only setting"))

ns.Listen("SettingsChanged", function(path)
    if path == "ah.buyInfo" or path == "ah" then D.Buy.Refresh() end
end, "buy tab settings")
