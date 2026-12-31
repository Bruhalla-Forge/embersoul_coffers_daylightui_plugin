-- EmberSoul Coffers: item tooltip lines and the sell-or-vendor advice (GPL-3.0, see Core.lua).
--
-- One "Coffers" section on item tooltips with what DaylightUI's own lines leave
-- out: a suggestion, sales per day, disenchanting, the deposit, your recipes and how
-- long ago the last full scan was. Each has its own switch.
-- "Usual price" joins only while DaylightUI's own usual line is off.
--
-- DaylightUI's tooltips draw the lines (me.AddTooltipLines). While those are off
-- (API.TooltipStyle() is nil) our own post-call writes them on the game's tooltip.
-- The post-call also notes which tooltip is being filled and how many items it
-- stands for. It is registered at file load, and DaylightUI's tooltip module
-- registers at login, so ours has run by the time DaylightUI asks for our lines.
-- Only GameTooltip and ItemRefTooltip: compare tooltips get nothing.
--
-- Amounts are for the whole stack; Shift shows one, as in DaylightUI's lines.
--
-- Public:
--   Tooltip.Advice(itemID, count, bound) -> { key, text, reason, role } | nil
--       key: "keep" | "ah" | "hold" | "disenchant" | "vendor". role: a color name
--       for the text. bound: true or false when known, nil to work it out. With
--       "keep" it also has sell = { key, text, reason }: what to do if you sell it all the
--       same, nil when there is nothing to say.
--   Tooltip.Suggest(itemID, count | nil) -> { key, text, role, why, note, sell = { text, why } | nil } | nil
--       the same suggestion for other places. note: a warning that goes with it, or nil.
--   Tooltip.Deposit(itemID, qty, dur) -> copper, exact | nil
--       dur: the game's duration index (default 3, 24 hours). exact is false for
--       an estimate.
-- Saved: db.client.deposit[dur] = { rate, at }, deposit rates learned at the
-- auction house.

local ADDON, ns = ...
if ns.idle then return end

local Tooltip, Data, API, D = ns.Tooltip, ns.Data, ns.API, ns.D

local floor, max, min = math.floor, math.max, math.min

local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

local function money(copper) return D.Money(copper) end

---------------------------------------------------------------------------
-- Item facts (C_Item.GetItemInfo, ItemDocumentation.lua)
---------------------------------------------------------------------------

local BIND_ON_PICKUP, BIND_QUEST = 1, 4
local CLASS_QUEST = 12

-- { sellPrice, bindType, classID }, or nil while the item loads.
local function itemFacts(itemID)
    local name, _, quality, _, _, _, _, _, _, _, sellPrice, classID, _, bindType = C_Item.GetItemInfo(itemID)
    if ns.AnySecret(name, quality, sellPrice, classID, bindType) or name == nil then return nil end
    return { sellPrice = max(0, floor(tonumber(sellPrice) or 0)), bindType = tonumber(bindType) or 0,
             classID = tonumber(classID), quality = tonumber(quality) }
end

local function bagSlots()
    local get = ns.Inv.BagSlots
    return type(get) == "function" and get() or {}
end

-- True when the bags hold the item and every copy is bound, such as gear that was worn.
local function boundInBags(itemID)
    local any = false
    for _, slot in ipairs(bagSlots()) do
        if slot.itemID == itemID then
            if not slot.bound then return false end
            any = true
        end
    end
    return any
end

local function isBound(itemID, facts, bound)
    if facts.bindType == BIND_ON_PICKUP or facts.bindType == BIND_QUEST or facts.classID == CLASS_QUEST then return true end
    if bound ~= nil then return bound end
    return boundInBags(itemID)
end

local function afterCut(total)
    return total - floor(total * Data.Cut() + 0.5)
end

---------------------------------------------------------------------------
-- Deposit. Exact at the auction house for an item in the bags; each exact
-- answer teaches the rate deposit / (vendor price * amount). Elsewhere the
-- learned rate, or a guess. UNVERIFIED (T36): the guessed rates.
---------------------------------------------------------------------------

local DAY_LONG = 3                                           -- 2, 8 and 24 hours are 1, 2 and 3
local DEFAULT_RATE = { [1] = 0.15, [2] = 0.30, [3] = 0.60 }  -- of the vendor price
local RATE_REFRESH = 86400       -- an unchanged rate is saved again once a day
local RATE_MIN, RATE_MAX = 0.01, 3
local LEARN_MIN_BASE = 1000      -- below a vendor value of 10 silver, rounding skews the rate

local atAuction = false

local function depositStore()
    local db = Data.db
    local client = type(db) == "table" and db.client
    return type(client) == "table" and type(client.deposit) == "table" and client.deposit or nil
end

local function learnedRate(dur)
    local store = depositStore()
    local e = store and store[dur]
    local rate = type(e) == "table" and num(e.rate)
    if rate and rate >= RATE_MIN and rate <= RATE_MAX then return rate end
    return nil
end

local function learnRate(dur, rate)
    if rate < RATE_MIN or rate > RATE_MAX or not Data.CanWrite() then return end
    local store = depositStore()
    if not store then return end
    local e, now = store[dur], time()
    if type(e) == "table" and num(e.rate) and math.abs(e.rate - rate) < 0.0005
        and now - (num(e.at) or 0) < RATE_REFRESH then return end
    store[dur] = { rate = rate, at = now }
end

-- An unbound bag slot with the item, as an ItemLocation.
local function bagLocation(itemID)
    for _, slot in ipairs(bagSlots()) do
        if slot.itemID == itemID and slot.bag and slot.slot and not slot.bound then
            local loc = ItemLocation:CreateFromBagAndSlot(slot.bag, slot.slot)
            if C_Item.DoesItemExist(loc) then
                local id = num(C_Item.GetItemID(loc))
                if id == itemID then return loc end
            end
        end
    end
    return nil
end

-- copper, commodity; nil away from the auction house or without the item.
local function exactDeposit(itemID, qty, dur)
    local loc = atAuction and bagLocation(itemID)
    if not loc then return nil end
    local ok, status = pcall(C_AuctionHouse.GetItemCommodityStatus, loc)
    local commodity = ok and num(status) == Enum.ItemCommodityStatus.Commodity
    local deposit
    if commodity then
        ok, deposit = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, dur, qty)
    else
        ok, deposit = pcall(C_AuctionHouse.CalculateItemDeposit, loc, dur, qty)
    end
    deposit = ok and num(deposit)
    if not deposit or deposit < 0 then return nil end
    return floor(deposit), commodity
end

-- Whole silver where the auction house takes no copper.
local function roundDeposit(copper)
    if copper > 0 and C_AuctionHouse.SupportsCopperValues() == false then return math.ceil(copper / 100) * 100 end
    return copper
end

function Tooltip.Deposit(itemID, qty, dur)
    itemID = num(itemID)
    if not itemID then return nil end
    qty = max(1, floor(num(qty) or 1))
    dur = num(dur) or DAY_LONG
    local facts = itemFacts(itemID)
    if not facts then return nil end
    local base = facts.sellPrice * qty
    local exact, commodity = exactDeposit(itemID, qty, dur)
    if exact then
        -- One item, or a commodity: a stack read from a smaller bag slot could be off.
        if base >= LEARN_MIN_BASE and exact > 0 and (qty == 1 or commodity) then learnRate(dur, exact / base) end
        return roundDeposit(exact), true
    end
    local rate = learnedRate(dur) or DEFAULT_RATE[dur] or DEFAULT_RATE[DAY_LONG]
    return roundDeposit(floor(base * rate + 0.5)), false
end

---------------------------------------------------------------------------
-- The advice, in this order:
--   keep        one of your recipes uses it. What follows is then the advice for
--               selling it anyway
--   disenchant  its switch is on, one of your characters can (only you, for a bound item), and it
--               beats both the vendor by your margin and the auction house
--   ah          it sells, and what is left after the cut and the deposits you
--               may lose beats the vendor by your margin; "hold" instead while
--               the lowest price is far under the usual one
--   unknown     a vendor buys it, but no auction price was seen yet, so there is no
--               telling. Bound and poor items go on to the vendor
--   vendor      a vendor buys it
-- Deposits at risk: a listing sells with chance p (sales per day over the number
-- listed), so expect (1 - p) / p listings to run out first, counted up to 5.
-- While the sales per day aren't known yet the prices are compared all the same,
-- and a note says so.
---------------------------------------------------------------------------

local HOLD_SHARE = 0.70      -- lowest under this share of the usual price: hold
local HOLD_FRESH = 86400     -- seconds the lowest price counts for that
local P_MIN, P_MAX = 0.05, 0.95
local MAX_LOST = 5
local P_UNKNOWN = 0.5        -- the chance while the sales per day aren't known

local function beatsVendor(value, vendor, count)
    if ns.Opt("advisor.mode") == "fixed" then
        return value > vendor + max(0, num(ns.Opt("advisor.fixed")) or 5000) * count
    end
    return value > vendor * (1 + max(0, num(ns.Opt("advisor.pct")) or 20) / 100)
end

-- A price function's first two answers as plain numbers. nil while the file that
-- has it is missing.
local function price(name, itemID)
    local fn = ns.Prices[name]
    if type(fn) ~= "function" then return nil end
    local a, b = fn(itemID)
    return num(a), num(b)
end

local function recipesUsing(itemID)
    local fn = ns.Recipes.UsedIn
    local n = type(fn) == "function" and num((fn(itemID)))
    return n or 0
end

local function recipeWords(n) return n == 1 and "1 recipe" or (n .. " recipes") end

-- What selling count brings after the cut and the deposits at risk, or nil and why not.
local function auctionValue(itemID, count, bound, usual, perDay)
    if bound then return nil, "It's bound to you." end
    if not usual or usual <= 0 then return nil, "No auction house price seen yet." end
    if perDay and perDay <= 0 then return nil, "It hasn't been selling at the auction house." end
    local listed = price("GetListed", itemID) or 0
    local p = perDay and max(P_MIN, min(P_MAX, perDay / max(1, count, listed))) or P_UNKNOWN
    local deposit = Tooltip.Deposit(itemID, count, DAY_LONG) or 0
    return afterCut(usual * count) - floor(deposit * min(MAX_LOST, (1 - p) / p) + 0.5)
end

-- What disenchanting count brings after the cut, and who can: "You" or a name.
local function disenchantValue(itemID, count, bound)
    if not ns.Opt("tooltip.disenchant") then return nil end
    local DE = ns.Disenchant
    if type(DE.Outcomes) ~= "function" then return nil end
    local list, info = DE.Outcomes(itemID)
    if not list or not info then return nil end
    local charKey, name = DE.WhoCan(info.skill, bound)
    local value = charKey and num((DE.Value(itemID)))
    if not value or value <= 0 then return nil end
    return afterCut(value * count), charKey == Data.CharKey() and "You" or tostring(name)
end

-- What to do with an item you don't keep. bound: known by now.
local function sellAdvice(itemID, count, bound, facts)
    local vendor = facts.sellPrice * count
    local usual = price("GetUsual", itemID)
    local perDay = price("GetPerDay", itemID)
    local sale, why = auctionValue(itemID, count, bound, usual, perDay)
    local note = sale and not perDay and "Not enough price history yet to say how well it sells." or nil
    if sale and not beatsVendor(sale, vendor, count) then
        sale, why = nil, "The auction house wouldn't pay enough more."
    end

    local broken, who = disenchantValue(itemID, count, bound)
    if broken and beatsVendor(broken, vendor, count) and (not sale or broken > sale) then
        return { key = "disenchant", text = "Disenchant", role = "accent",
                 reason = "Worth about " .. money(broken) .. ". " .. who .. " can do it." }
    end

    if sale then
        local low, seenAt = price("GetLowest", itemID)
        if low and seenAt and time() - seenAt <= HOLD_FRESH and low < usual * HOLD_SHARE then
            return { key = "hold", text = "Hold", role = "WARN", note = note,
                     reason = string.format("The auction house is %d%% under the usual price now.", floor((1 - low / usual) * 100 + 0.5)) }
        end
        return { key = "ah", text = "Sell at the auction house", role = "GOOD", note = note,
                 reason = vendor > 0 and ("About " .. money(sale - vendor) .. " more than a vendor.")
                     or ("About " .. money(sale) .. " after the cut.") }
    end
    if vendor > 0 and not bound and not (usual and usual > 0) and facts.quality ~= Enum.ItemQuality.Poor then
        return { key = "unknown", text = "No price yet", reason = "Search the auction house first.", role = "LABEL" }
    end
    if vendor > 0 then return { key = "vendor", text = "Sell to a vendor", reason = why, note = note, role = "VALUE" } end
    return nil
end

function Tooltip.Advice(itemID, count, bound)
    itemID = num(itemID)
    if not itemID then return nil end
    count = max(1, floor(num(count) or 1))
    local facts = itemFacts(itemID)
    if not facts then return nil end
    bound = isBound(itemID, facts, bound)
    local a = sellAdvice(itemID, count, bound, facts)
    local recipes = recipesUsing(itemID)
    if recipes == 0 then return a end
    -- "No price yet" says nothing about what to do.
    local sell = a and a.key ~= "unknown" and { key = a.key, text = a.text, reason = a.reason } or nil
    return { key = "keep", text = "Keep for crafting", reason = "Used in " .. recipeWords(recipes) .. ".", role = "accent",
             sell = sell }
end

function Tooltip.Suggest(itemID, count)
    local a = Tooltip.Advice(itemID, count)
    if not a then return nil end
    return { key = a.key, text = a.text, role = a.role, why = a.reason, note = a.note,
             sell = a.sell and { text = a.sell.text, why = a.sell.reason } or nil }
end

---------------------------------------------------------------------------
-- The lines. Each adds rows to out: { label, value, role } or { text = , role = }.
-- ctx = { count, bound, worn }.
---------------------------------------------------------------------------

local function stackWord(word, count)
    if count > 1 then return string.format("%s, stack of %d", word, count) end
    return word
end

-- DaylightUI shows its own usual price: its price lines and the usual one are on.
local function theirUsual()
    return D.Has("auction") and API.GetSetting("AuctionHouse", "tooltip") == true
        and API.GetSetting("AuctionHouse", "tooltipUsual") == true
end

local function adviceLine(out, itemID, ctx)
    if ctx.worn then return end
    local a = Tooltip.Advice(itemID, ctx.count, ctx.bound)
    if not a then return end
    out[#out + 1] = { "Suggestion", a.text, a.role }
    if a.sell and ns.Opt("tooltip.ifSold") then out[#out + 1] = { "If you sell it", a.sell.text } end
    if not ns.Opt("tooltip.reason") then return end
    -- The recipe count has a line of its own.
    if a.reason and not (a.key == "keep" and ns.Opt("tooltip.usedIn")) then
        out[#out + 1] = { text = a.reason, role = "LABEL" }
    end
    if a.note then out[#out + 1] = { text = a.note, role = "LABEL" } end
end

local function usualLine(out, itemID, ctx)
    if theirUsual() then return end
    local usual = price("GetUsual", itemID)
    if usual and usual > 0 then
        out[#out + 1] = { stackWord("Usual price", ctx.count), money(usual * ctx.count) }
    end
end

local function perDayLine(out, itemID)
    local n = price("GetPerDay", itemID)
    if not n or n < 0.05 then return end
    out[#out + 1] = { "Sales per day", n >= 10 and ("~" .. floor(n + 0.5)) or string.format("~%.1f", n) }
end

-- "You, Anna, Bert +2"
local WHO_NAMES = 3
local function whoText(list)
    local names = {}
    for i = 1, math.min(#list, WHO_NAMES) do
        names[i] = list[i].charKey == Data.CharKey() and "You" or tostring(list[i].name)
    end
    return table.concat(names, ", ") .. (#list > WHO_NAMES and " +" .. (#list - WHO_NAMES) or "")
end

local function disenchantLine(out, itemID, ctx)
    local DE = ns.Disenchant
    if type(DE.Outcomes) ~= "function" then return end
    local list, info = DE.Outcomes(itemID)
    if not list or not info then return end
    local facts = itemFacts(itemID)
    if not facts then return end
    local value = num((DE.Value(itemID)))
    local materials = ns.Opt("tooltip.materials")
    out[#out + 1] = { materials and "Disenchants into" or "Disenchant value", value and ("~" .. money(value)) or "no price yet" }
    for _, o in ipairs(materials and list or {}) do
        local each = num(DE.UsualOf(o.itemID))
        local many = o.min == o.max and tostring(o.min) or (o.min .. "-" .. o.max)
        out[#out + 1] = { string.format("%s %s x%s", DE.PctText(o.chance), DE.MaterialName(o.itemID), many),
                          each and (money(each) .. " each") or "no price yet", each and "VALUE" or "LABEL" }
    end
    if not ns.Opt("tooltip.who") then return end
    local charKey, _, all = DE.WhoCan(info.skill, isBound(itemID, facts, ctx.worn or ctx.bound))
    if charKey then
        out[#out + 1] = { "Can disenchant it", whoText(all) }
    else
        out[#out + 1] = { "Enchanting needed", tostring(info.skill), "LABEL" }
    end
end

local function depositLine(out, itemID, ctx)
    if ctx.worn then return end
    local facts = itemFacts(itemID)
    if not facts or isBound(itemID, facts, ctx.bound) then return end
    local copper, exact = Tooltip.Deposit(itemID, ctx.count, DAY_LONG)
    if not copper or (copper == 0 and not exact) then return end
    out[#out + 1] = { stackWord("Deposit, 24 h", ctx.count), (exact and "" or "~") .. money(copper) }
end

local function usedInLine(out, itemID)
    local n = recipesUsing(itemID)
    if n > 0 then out[#out + 1] = { "Used in", "your " .. recipeWords(n) } end
end

local function scanLine(out, itemID, ctx)
    if ctx.worn then return end
    local facts = itemFacts(itemID)
    if not facts or isBound(itemID, facts, ctx.bound) then return end
    -- no vendor price and never seen for sale: such as conjured food
    if facts.sellPrice == 0 and not price("GetUsual", itemID) and not price("GetLowest", itemID) then return end
    local scan = ns.Todo.Scan()
    if scan then out[#out + 1] = { "Last full scan", scan.ago, ns.Todo.ScanColor(scan) } end
end

local LINES = {
    { key = "advice", fn = adviceLine },
    { key = "usual", fn = usualLine },
    { key = "perDay", fn = perDayLine },
    { key = "disenchant", fn = disenchantLine },
    { key = "deposit", fn = depositLine },
    { key = "usedIn", fn = usedInLine },
    { key = "scan", fn = scanLine },
}

-- A hovered bag item fills its tooltip several times a second, so the rows are
-- kept for a moment, and dropped when something they rest on changes.
local MEMO_TIME, MEMO_MAX = 2, 64
local memo, memoCount = {}, 0

local function forget()
    if memoCount > 0 then memo, memoCount = {}, 0 end
end
for _, signal in ipairs({ "InventoryChanged", "PricesUpdated", "SettingsChanged", "RecipesUpdated",
                          "MarketChanged", "PlayerReady", "CharForgotten" }) do
    ns.Listen(signal, forget, "tooltip memo")
end
D.Style(forget, "tooltip memo")

ns.On("AUCTION_HOUSE_SHOW", function() atAuction = true; forget() end, "tooltip auction house")
ns.On("AUCTION_HOUSE_CLOSED", function() atAuction = false; forget() end, "tooltip auction house")

local function rowsFor(itemID, ctx)
    local key = itemID .. ":" .. ctx.count .. ":" .. tostring(ctx.bound) .. (ctx.worn and ":worn" or "")
    local now = GetTime()
    local hit = memo[key]
    if hit and now - hit.at < MEMO_TIME then return hit.rows end
    local rows = {}
    for _, line in ipairs(LINES) do
        if ns.Opt("tooltip." .. line.key) then
            ns.Call(line.fn, "tooltip " .. line.key, rows, itemID, ctx)
        end
    end
    if not hit then
        if memoCount >= MEMO_MAX then forget() end
        memoCount = memoCount + 1
    end
    memo[key] = { at = now, rows = rows }
    return rows
end

---------------------------------------------------------------------------
-- The tooltip being filled, and what it was filled from
---------------------------------------------------------------------------

local filling                     -- { tip, count, bound, worn }; tip nil: not one of ours

-- What the game filled the tooltip from: count, bound, worn. The getter's name
-- and arguments: CreateBaseTooltipInfo, TooltipDataHandler.lua.
-- UNVERIFIED (T9): that both can be read here for every bag item.
local function source(tip)
    -- DaylightUI's bags can show several stacks as one; the adapter knows its total.
    local shown = type(D.StackCount) == "function" and num(D.StackCount(tip)) or nil
    local info = tip:GetProcessingTooltipInfo() or tip:GetPrimaryTooltipInfo()
    local name = type(info) == "table" and info.getterName
    local args = type(info) == "table" and info.getterArgs
    if ns.IsSecret(name) or type(name) ~= "string" or type(args) ~= "table" then return shown or 1 end
    local a, b = args[1], args[2]
    if ns.AnySecret(a, b) then return shown or 1 end
    if name == "GetBagItem" and type(a) == "number" and type(b) == "number" then
        local item = C_Container.GetContainerItemInfo(a, b)
        if type(item) ~= "table" then return shown or 1 end
        local bound = item.isBound
        if ns.IsSecret(bound) then bound = nil end
        return max(shown or 1, num(item.stackCount) or 1), bound
    elseif name == "GetMerchantItem" and type(a) == "number" then
        local item = C_MerchantFrame.GetItemInfo(a)
        return shown or (type(item) == "table" and num(item.stackCount)) or 1
    elseif name == "GetInventoryItem" then
        return shown or 1, true, true
    end
    return shown or 1
end

local function linesOn() return Data.ready and ns.Opt("tooltip.on") == true end

-- Rows for the noted tooltip, or nil when there is nothing to add.
local function rowsNow(itemID)
    if not filling or not itemID or not linesOn() then return nil end
    local count = max(1, floor(filling.count))
    if IsShiftKeyDown() then count = 1 end
    local rows = rowsFor(itemID, { count = count, bound = filling.bound, worn = filling.worn })
    return #rows > 0 and rows or nil
end

---------------------------------------------------------------------------
-- DaylightUI's tooltips
---------------------------------------------------------------------------

-- role: a name in API.Colors(), "accent", or a color of its own.
local function roleColor(colors, role)
    if type(role) == "table" then return role end
    if role == "accent" then return { API.Accent() } end
    return colors[role or "VALUE"] or colors.VALUE
end

ns.me.AddTooltipLines("item", ns.Guard(function(lines, data)
    local rows = rowsNow(num(data.itemID))
    if not rows then return end
    local colors = API.Colors()
    lines.Section("Coffers")
    for _, row in ipairs(rows) do
        if row.text then
            lines.Text(D.TipLine(row.text), roleColor(colors, row.role))
        else
            lines.Row(row[1], row[2], roleColor(colors, row[3]))
        end
    end
end, "tooltip lines"))

---------------------------------------------------------------------------
-- The game's own tooltip, while DaylightUI's are off
---------------------------------------------------------------------------

local written = setmetatable({}, { __mode = "k" })   -- tooltip -> { itemID, lines } after ours

local function writeLines(tip, itemID)
    local count = tip:NumLines()
    if ns.IsSecret(count) then return end
    local mark = written[tip]
    if mark and mark.itemID == itemID and mark.lines == count then return end   -- the same fill again
    local rows = rowsNow(itemID)
    if not rows then return end
    local colors = API.Colors()
    local label = colors.TEXT
    tip:AddLine(" ")
    tip:AddLine("Coffers", API.Accent())
    for _, row in ipairs(rows) do
        local c = roleColor(colors, row.role or row[3])
        if row.text then
            tip:AddLine(row.text, c[1], c[2], c[3], true)
        else
            tip:AddDoubleLine(row[1], row[2], label[1], label[2], label[3], c[1], c[2], c[3])
        end
    end
    written[tip] = { itemID = itemID, lines = tip:NumLines() }
    -- The game shows the tooltip again after its post-calls, which fits it to the lines.
end

local function onItem(tip, data)
    filling = nil
    if tip ~= GameTooltip and tip ~= ItemRefTooltip then return end
    if tip:IsForbidden() or not linesOn() then return end
    local note = { count = 1 }
    local count, bound, worn = ns.Call(source, "tooltip stack", tip)
    note.count, note.bound, note.worn = count or 1, bound, worn
    filling = note
    if API.TooltipStyle() == nil then
        local itemID = type(data) == "table" and num(data.id)
        if itemID then writeLines(tip, itemID) end
    end
end

-- The guard returns nothing here, as a post-call should.
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ns.Guard(onItem, "tooltip"))

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("tooltip", function(add)
    local on = {}
    for _, line in ipairs(LINES) do on[#on + 1] = line.key .. "=" .. (ns.Opt("tooltip." .. line.key) and "on" or "off") end
    add("lines: %s; %s", linesOn() and "on" or "off", table.concat(on, " "))
    add("DaylightUI tooltip style: %s; its usual price line: %s", tostring(API.TooltipStyle()), theirUsual() and "on" or "off")
    for dur = 1, 3 do
        local rate = learnedRate(dur)
        add("deposit rate %d: %s", dur, rate and string.format("%.3f (learned)", rate) or string.format("%.2f (a guess)", DEFAULT_RATE[dur]))
    end
    local _, link = GameTooltip:GetItem()
    if ns.IsSecret(link) or type(link) ~= "string" then return add("hover an item and run this again for its advice") end
    local id = tonumber(link:match("item:(%d+)"))
    local facts = id and itemFacts(id)
    if not facts then return add("%s: still loading", link) end
    add("%s: vendor pays %d, bind type %d, stands for %s", link, facts.sellPrice, facts.bindType,
        tostring(filling and filling.count))
    local a = Tooltip.Advice(id, 1)
    add("advice: %s", a and (a.key .. ", " .. tostring(a.reason)) or "none")
end)
