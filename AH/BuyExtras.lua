-- EmberSoul Coffers: extras on DaylightUI's Buy tab (GPL-3.0, see Core.lua).
--
--   * Deals only: a switch that leaves the results at or under the player's deal
--     share of their usual price (ah.deals). Off again after a /reload.
--   * Under the open item: what each costs on average for the amount you're buying, sales
--     per day, how many you own, what yours cost and what your shopping list still needs
--     (ah.buyInfo).
--   * A panel on the window's right edge with the open item's price history
--     (ah.chart). It opens and closes with the item.
-- DaylightUI's searching and buying are never touched.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Prices = ns.API, ns.D, ns.Prices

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
    local share = num(ns.Opt("ah.deals")) or 70
    for i = #rows, 1, -1 do
        if not isDeal(rows[i], share) then table.remove(rows, i) end
    end
end, "deals only")

D.Buy.AddSwitch({
    text = "Deals only",
    get = function() return dealsOnly end,
    set = function(on) dealsOnly = on and true or false end,
    tip = "Only shows items well under their usual price. An item without a usual price is left out. You set how far under in the Coffers options.",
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

---------------------------------------------------------------------------
-- The price panel
---------------------------------------------------------------------------

local WIDTH, EDGE = 300, 16
local RANGES = { 14, 30, 90 }
local FACTS = { "Lowest seen", "Usual", "Listed", "Sales per day", "You own", "Your cost" }

local P = {}               -- the panel's pieces
local range = 30
local shownItem            -- the itemID the panel is about
local shownKey

local function ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function newText(parent, size, justify)
    local fs = API.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function fillPanel()
    if not P.title then return end
    ink(P.title, "TITLE")
    ink(P.note, "LABEL")
    for _, chip in ipairs(P.chips) do chip.SetOn(chip.coffersDays == range) end
    if not shownItem then return end
    local name, _, quality = ns.Shopping.ItemInfo(shownItem)
    P.title:SetText(name)
    if quality then P.title:SetTextColor(D.QualityColor(quality)) end

    local points, usual = {}, {}
    if type(Prices.PricePoints) == "function" then points, usual = Prices.PricePoints(shownItem, range) end
    if P.chart then
        P.chart:Set({
            { points = points or {}, role = "accent", label = "Lowest" },
            { points = usual or {}, role = "LABEL", label = "Usual", dashed = true, area = false },
        })
    end

    local listed = ask(Prices.GetListed, shownItem)
    local perDay = ask(Prices.GetPerDay, shownItem)
    local values = {
        D.Money(ask(Prices.GetLowest, shownItem)),
        D.Money(ask(Prices.GetUsual, shownItem)),
        listed and tostring(listed) or "-",
        perDay and ("~" .. perDay) or "-",
        ownedText(shownItem) or "none",
        D.Money(ask(Prices.GetCost, shownItem)),
    }
    for i, f in ipairs(P.facts) do
        ink(f.label, "LABEL")
        ink(f.value, "VALUE")
        f.value:SetText(values[i])
    end
    local plain = shownKey == nil or string.match(tostring(shownKey), "^%d+$") ~= nil
    P.note:SetText(#(points or {}) < 2 and "The history grows each day this item is seen."
        or not plain and "Counts every version of this item." or "")
end

local side
local function buildPanel(p)
    P.title = newText(p, "head")
    P.title:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -16)
    P.title:SetPoint("RIGHT", p, "RIGHT", -EDGE, 0)
    P.chips = {}
    local prev
    for i, days in ipairs(RANGES) do
        local chip = API.Chip(p, days .. " days")
        chip.FitWidth()
        chip.coffersDays = days
        if prev then
            chip:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        else
            chip:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -44)
        end
        chip:SetScript("OnClick", ns.Guard(function()
            range = days
            if side then side.Fill() end
        end, "price panel range"))
        P.chips[i] = chip
        prev = chip
    end
    if type(ns.Charts.Line) == "function" then
        P.chart = ns.Charts.Line(p, { height = 210, empty = "No prices seen yet" })
        P.chart:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -78)
        P.chart:SetPoint("RIGHT", p, "RIGHT", -EDGE, 0)
    end
    P.facts = {}
    for i, words in ipairs(FACTS) do
        local label, value = newText(p, "body"), newText(p, "body", "RIGHT")
        label:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -304 - (i - 1) * 24)
        label:SetText(words)
        value:SetPoint("TOPRIGHT", p, "TOPRIGHT", -EDGE, -304 - (i - 1) * 24)
        value:SetPoint("LEFT", label, "RIGHT", 10, 0)
        P.facts[i] = { label = label, value = value }
    end
    P.note = API.Text(p, "small", "LEFT")
    P.note:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -304 - #FACTS * 24 - 8)
    P.note:SetWidth(WIDTH - 2 * EDGE)
end

side = D.Buy.Side({ w = WIDTH, build = buildPanel, fill = fillPanel })

local function sync(open)
    if not side then return end
    local id = open and num(open.itemID) or nil
    if ns.Opt("ah.chart") == false then id = nil end
    local new = id ~= shownItem
    if id then shownItem, shownKey = id, open.key end
    local was = side.Shown()
    side.Show(id ~= nil)
    if id and new and was then side.Fill() end   -- it fills itself as it opens
    if not id then shownItem = nil end
end

D.Buy.OnChange(sync, "price panel")

local function refillSoon()
    if side and side.Shown() then ns.Debounce("price panel", 0.5, side.Fill, "price panel") end
end

ns.Listen("PricesUpdated", function(_, set)
    if shownItem and (set == nil or set[shownItem]) then refillSoon() end
end, "price panel prices")
ns.Listen("InventoryChanged", refillSoon, "price panel owned")
D.Style(refillSoon, "price panel colors")

ns.Listen("SettingsChanged", function(path)
    path = type(path) == "string" and path or ""
    if path == "ah.deals" and dealsOnly then
        D.Buy.Refresh(true)
    elseif path == "ah.buyInfo" then
        D.Buy.Refresh()
    elseif path == "ah.chart" then
        sync(D.Buy.Open())
    end
end, "buy tab settings")
