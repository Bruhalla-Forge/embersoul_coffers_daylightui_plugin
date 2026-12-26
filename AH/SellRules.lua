-- EmberSoul Coffers: selling rules on DaylightUI's Sell tab (GPL-3.0, see Core.lua).
--
-- Gives the adapter (ns.D.Sell) the answers a rule has for each bag item: its
-- price, that it is held, its duration, and the words for them. DaylightUI still
-- searches, confirms and posts, and a price the player types always wins. An item
-- without a rule keeps DaylightUI's price. So does one whose cheapest listing is the
-- player's own or another of their characters' (the same price), unless that is under
-- the rule's floor.
--
-- The item list only warns: "Holding" (its rule doesn't sell it at today's price) and "Check
-- price" (there is a price, but the player should look first: the floor couldn't be checked,
-- or the market looks bought out). An unchecked floor also asks for a second click on Post.
--
-- Under the deposit card sits the rule dropdown: the player's rules, and the ready-made ones,
-- which are added to them as they are picked. Under it stand up to two lines about the item:
-- that you'd get less than it cost you, that a vendor pays more, that the market looks bought
-- out, or how many sell a day. The lines stay when selling rules are off.

local ADDON, ns = ...
if ns.idle then return end

local D, Rules, Kit = ns.D, ns.Rules, ns.Kit
local SellRules = ns.Sell

local floor = math.floor
local SEP = "  \194\183  "

local function rulesOn() return ns.Opt("ah.rules") ~= false end

---------------------------------------------------------------------------
-- What the adapter asks. These are handed over bare: an error in decide must
-- reach the adapter, which then holds the item.
---------------------------------------------------------------------------

-- A price on the step this item takes, never under one step.
local function roundFor(r)
    return function(copper, dir)
        local out = D.Sell.Round(copper, r, dir ~= "down")
        if out < 1 then out = D.Sell.Round(1, r, true) end
        return out
    end
end

-- Their usual price. A random suffix has prices of its own, which our history
-- (kept by item) can't stand in for.
local function known(r, d)
    local plainKey = type(r.key) == "string" and string.match(r.key, "^%d+$") ~= nil
    return d.usual, plainKey
end

local function shortHint(rule, res)
    if res.atFloor then return "at your floor" end
    if res.empty then return rule.empty == "usual120" and "no one else: usual + 20%" or "no one else: usual price" end
    if res.noUsual then return "no usual price yet: check it" end
    if res.noFloorData then return "your floor couldn't be checked" end
    if rule.mode == "match" then return "your rule: the usual price" end
    if rule.mode == "pct" then return "your rule: " .. rule.pct .. "% under" end
    return "your rule: " .. D.Money(rule.amt) .. " under"
end

local function decide(r, d)
    if not rulesOn() or not r.itemID then return end
    if not d.fresh and not d.saved then return end   -- no answer from the auction house yet
    local rule, src, gi = Rules.Effective(r.itemID)
    if not rule then return end
    local usual, plainKey = known(r, d)
    local mine = d.mine and d.unit or nil
    local info = Rules.Facts(r.itemID, { usual = usual, lowest = d.lowest or ((d.fresh or mine) and 0) or nil,
        mine = mine, round = roundFor(r), floor = rule.floor })
    if not plainKey and not usual then info.usual = nil end
    local res = Rules.Price(rule, info)
    d.coffersRule = { rule = rule, info = info, res = res, src = src, gi = gi }
    if res.status == "none" then return end          -- nothing to go by: the player types a price
    if res.hold then
        return D.Sell.Hold(d, res.floor and "below your floor" or "the cheapest is too low")
    end
    if mine and not res.atFloor and not res.noFloorData then return end   -- the same price as yours stands
    d.unit = res.price
    d.hint = shortHint(rule, res)
    d.coffers = res.status == "check" and "check" or "rule"
end

local function numbers(r)
    if not rulesOn() or type(r) ~= "table" or not r.itemID then return nil end
    local rule = Rules.Effective(r.itemID)
    return rule and Rules.Hours(rule.dur) or nil
end

local function ruleName(gi)
    local g = gi and Rules.Groups()[gi]
    return g and g.name or nil
end

-- The sentence under the form, once the price is fresh. Before that DaylightUI's
-- own says that it is still checking.
local function why(r)
    local d = r.d
    local f = d.coffersRule
    if not f or not d.fresh then return nil end
    local s = Rules.Why(f.rule, f.info, f.res)
    local name = ruleName(f.gi)
    if name then s = name .. ": " .. s end
    if D.Sell.IsHeld(d) then
        if d.hint == "Coffers error" then return nil end
        return s .. " Type a price to post it anyway."
    end
    if d.far and d.usual then s = s .. " That's under half the usual price (" .. D.Money(d.usual) .. ")." end
    return s
end

-- The line under the item's name in the list.
local function sub(r)
    local d = r.d
    if D.Sell.IsHeld(d) then
        if d.hint == "Coffers error" then return nil end
        return tostring(r.have) .. SEP .. "Holding"
    end
    if d.coffers == "check" and d.unit then
        return r.have .. " \195\151 " .. D.Money(d.unit) .. SEP .. "Check price"
    end
    return nil
end

-- A floor that couldn't be checked, or a usual price that isn't known, asks for a
-- second click. A price the player typed doesn't.
local function low(r, _, unit)
    local d = r.d
    local f = d and d.coffersRule
    if not f or d.coffers ~= "check" or unit ~= d.unit then return nil end
    if not (f.res.noFloorData or f.res.noUsual) then return nil end
    return Rules.Why(f.rule, f.info, f.res) .. " Click Post again to post it anyway."
end

local installed = D.Sell.Install({ decide = decide, numbers = numbers, why = why, sub = sub, low = low })

-- Whether rules set prices right now, and else a sentence for the player.
function SellRules.Active()
    if not rulesOn() then return false, "Selling rules are off, so every item keeps DaylightUI's price." end
    if not installed or not D.Has("sell") then
        return false, "DaylightUI's Sell tab isn't available, so rules don't set prices."
    end
    return true
end

---------------------------------------------------------------------------
-- The strip under the deposit card
---------------------------------------------------------------------------

-- What is worth saying about an item, the most important first:
-- { { text, role, full sentence }, ... }
local function notesFor(r)
    local out, d = {}, r.d
    if type(d) ~= "table" or d.failed then return out end
    local f = d.coffersRule
    -- D.Sell.Unit: the price in the form, also one the player typed.
    local unit = D.Sell.Unit and D.Sell.Unit() or d.unit or (f and f.res and f.res.price) or nil
    local get = unit and Rules.AfterCut(unit)
    local cost, how = ns.Cost.FloorCost(r.itemID)
    if get and cost and get < cost then
        out[#out + 1] = { "Below your cost: " .. D.Money(cost), "WARN",
            (how == "craft" and "Its materials cost about " or "It cost you ") .. D.Money(cost) .. " each. At " .. D.Money(unit)
                .. " each you'd get " .. D.Money(get) .. " after the auction house's cut." }
    end
    local vendor = Rules.VendorEach(r.itemID)
    if get and vendor and vendor > 0 and get < vendor then
        out[#out + 1] = { "A vendor pays more: " .. D.Money(vendor), "WARN",
            "A vendor pays " .. D.Money(vendor) .. " each. At " .. D.Money(unit) .. " each you'd get "
                .. D.Money(get) .. " after the auction house's cut." }
    end
    if d.lowest and d.usual and d.usual > 0 and d.lowest > d.usual * Rules.CHECK_OVER then
        local over = floor((d.lowest / d.usual - 1) * 100 + 0.5)
        out[#out + 1] = { "Looks bought out: " .. over .. "% over usual", "WARN",
            "The cheapest is " .. D.Money(d.lowest) .. ", " .. over .. "% above the usual " .. D.Money(d.usual)
                .. ". Someone may have bought out the market, so check the price." }
    end
    local perDay = ns.Prices.GetPerDay(r.itemID)
    if type(perDay) == "number" and not ns.IsSecret(perDay) then
        out[#out + 1] = { perDay >= 0.5 and "About " .. floor(perDay + 0.5) .. " sold a day" or "Hardly any sell", "LABEL",
            "An estimate, from how many listings came and went on the days you've seen its price." }
    end
    return out
end

-- What an item uses without a rule of its own: "The rule for armor (Potions)",
-- "No rule: DaylightUI's price".
local NO_RULE = "No rule: DaylightUI's price"
local function fallbackLabel(itemID)
    local src, id, cat = Rules.FallbackFor(itemID)
    local name = ruleName(Rules.GroupOfRule(id))
    local tail = name and " (" .. name .. ")" or ""
    if src == "category" then return "The rule for " .. string.lower(Rules.CategoryName(cat)) .. tail end
    if src == "default" then return "The rule for everything else" .. tail end
    return NO_RULE
end

-- "Materials (trade goods)"
local function ruleLabel(g)
    local names = {}
    local types = Rules.TypesOf(g.ruleID)
    for _, c in ipairs(Rules.CATEGORIES) do
        if types[c.key] then names[#names + 1] = string.lower(c.name) end
    end
    if types.default then names[#names + 1] = "everything else" end
    if #names == 0 then return g.name end
    return g.name .. " (" .. (#names == 1 and names[1] or #names .. " types") .. ")"
end

local AUTO, EDIT, NEW, READY = "auto", "edit", "new", "ready:"

local function choices()
    local r = D.Sell.Picked()
    if not r or not r.itemID then return {} end
    local out, seen, made = { { key = AUTO, text = fallbackLabel(r.itemID) } }, {}, {}
    for _, g in ipairs(Rules.Groups()) do
        local rule = Rules.Get(g.ruleID)
        if rule and not seen[g.ruleID] then
            if next(seen) == nil then out[#out + 1] = { key = "yours", text = "Your rules", title = true } end
            seen[g.ruleID] = true
            made[Rules.MatchTemplate(rule) or ""] = true
            out[#out + 1] = { key = g.ruleID, text = ruleLabel(g) }
        end
    end
    -- A ready-made rule you have already is up there, under the name you gave it.
    local first = true
    for _, t in ipairs(Rules.TEMPLATES) do
        if not made[t.key] then
            if first then out[#out + 1] = { key = "made", text = "Ready-made", title = true } end
            first = false
            out[#out + 1] = { key = READY .. t.key, text = t.name }
        end
    end
    if ns.RulesTab.Ready and ns.RulesTab.Ready() then
        if Rules.Effective(r.itemID) then out[#out + 1] = { key = EDIT, text = "Edit this rule..." } end
        out[#out + 1] = { key = NEW, text = "New rule for it..." }
    end
    return out
end

local function current()
    local r = D.Sell.Picked()
    local g = r and Rules.Groups()[Rules.GroupIndexOf(r.itemID) or 0]
    return g and g.ruleID or AUTO
end

local function label()
    local r = D.Sell.Picked()
    if not r or not r.itemID then return "" end
    local rule, src, gi, cat = Rules.Effective(r.itemID)
    if not rule then return NO_RULE end
    local words = "Rule: " .. (ruleName(gi) or rule.name)
    if src == "category" then return words .. " (" .. string.lower(Rules.CategoryName(cat)) .. ")" end
    return src == "default" and words .. " (everything else)" or words
end

local function pickRule(key)
    local r, Tab = D.Sell.Picked(), ns.RulesTab
    if not r or not r.itemID then return end
    local itemID = r.itemID
    if key == NEW then return Tab.New(itemID) end
    if key == EDIT then
        local _, _, gi = Rules.Effective(itemID)
        local g = gi and Rules.Groups()[gi]
        return g and Tab.Open(g.ruleID)
    end
    local ok
    local ready = string.match(key, "^" .. READY .. "(.+)$")
    if ready then
        ok = Rules.UseTemplateFor(itemID, ready) ~= nil
    else
        ok = Rules.SetItemGroup(itemID, key ~= AUTO and Rules.GroupOfRule(key) or nil)
    end
    if not ok then ns.Print("rules can't be changed right now.") end
end

local STRIP_W, LINES = 220, 2

local function buildSlot(frame)
    local b = Kit.Pick(frame, { w = STRIP_W, menuW = STRIP_W, rows = 18, where = "rule dropdown",
        items = choices, current = current, label = label, onPick = pickRule })
    b:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    frame.coffersPick, frame.coffersNotes = b, {}
    for i = 1, LINES do frame.coffersNotes[i] = Kit.Hover(frame) end
end

local function fillSlot(frame, r)
    local show = type(r) == "table" and r.itemID ~= nil
    local pick = frame.coffersPick
    pick:SetShown(show and rulesOn())
    if pick:IsShown() then pick.Paint() end
    local notes = show and notesFor(r) or {}
    local y = pick:IsShown() and Kit.H + 4 or 0
    for i, line in ipairs(frame.coffersNotes) do
        local n = notes[i]
        line:SetShown(n ~= nil)
        if n then
            line.Put(n[1], n[2])
            line.tip = n[3]
            local _, high = line.text:GetFont()
            line:SetHeight(floor(high or 12) + 4)
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -y)
            y = y + line:GetHeight()
        end
    end
end

D.Sell.Slot(buildSlot, fillSlot)

---------------------------------------------------------------------------
-- Staying current
---------------------------------------------------------------------------

-- itemID: only its own rule changed.
ns.Listen("RulesChanged", function(itemID)
    D.Sell.Retry(itemID)
    D.Sell.Repaint()
end, "rules on Sell")

ns.Listen("SettingsChanged", function(path)
    if path ~= "ah.rules" then return end
    D.Sell.Retry()
    D.Sell.Repaint()
end, "rules switch on Sell")

ns.Listen("RuleItemLoaded", function() D.Sell.Repaint() end, "rule item on Sell")
ns.Listen("CraftCostsChanged", function() D.Sell.Repaint() end, "costs on Sell")

ns.Probe.Register("sellrules", function(add)
    local on, reason = SellRules.Active()
    add("rules set prices: %s", on and "yes" or ("no, " .. tostring(reason)))
    local r = D.Sell.Picked()
    if not r then return add("no item picked on Sell") end
    local rule, src = Rules.Effective(r.itemID)
    local d = type(r.d) == "table" and r.d or {}
    add("picked %s (%s): rule %s from %s; answer %s, unit %s, lowest %s, usual %s, hint '%s'", tostring(r.name),
        tostring(r.key), rule and tostring(rule.name) or "none", tostring(src), tostring(d.coffers), tostring(d.unit),
        tostring(d.lowest), tostring(d.usual), tostring(d.hint))
end)
