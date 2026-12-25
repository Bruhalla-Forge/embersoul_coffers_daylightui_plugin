-- EmberSoul Coffers: selling rules on DaylightUI's Sell tab (GPL-3.0, see Core.lua).
--
-- Gives the adapter (ns.D.Sell) the answers a rule has for each bag item: its
-- price, that it is held, its duration, and the words for them. DaylightUI still
-- searches, confirms and posts, and a price the player types always wins. An item
-- without a rule keeps DaylightUI's price. So does one whose cheapest listing is the
-- player's own or another of their characters' (the same price), unless that is under
-- the rule's floor.
--
-- The words: "Ready" (the rule set today's price), "Holding" (it doesn't sell the item at
-- today's price) and "Check" (there is a price, but the player should look first: the
-- floor couldn't be checked, or the market looks bought out). An unchecked floor also
-- asks for a second click on Post.
--
-- Under the deposit card sits the Rule picker, with one line about the item: that a
-- vendor pays more, that the market looks bought out, or how many sell a day. The line
-- stays when selling rules are off.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Rules = ns.API, ns.D, ns.Data, ns.Rules
local SellRules = ns.Sell

local floor = math.floor
local SEP = "  \194\183  "

local function rulesOn() return ns.Opt("ah.rules") ~= false end

local function ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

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
        return r.have .. " \195\151 " .. D.Money(d.unit) .. SEP .. "Check"
    end
    if d.coffers == "rule" and d.unit and d.fresh then
        return r.have .. " \195\151 " .. D.Money(d.unit) .. SEP .. "Ready"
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

-- The one line worth saying about an item: short text, role, full sentence.
local function noteFor(r)
    local d = r.d
    if type(d) ~= "table" or d.failed then return nil end
    local f = d.coffersRule
    local unit = d.unit or (f and f.res and f.res.price) or nil
    local vendor = Rules.VendorEach(r.itemID)
    if unit and vendor and vendor > 0 and Rules.AfterCut(unit) < vendor then
        return "A vendor pays more: " .. D.Money(vendor), "WARN",
            "A vendor pays " .. D.Money(vendor) .. " each. At " .. D.Money(unit) .. " each you'd get "
                .. D.Money(Rules.AfterCut(unit)) .. " after the auction house's cut."
    end
    if d.lowest and d.usual and d.usual > 0 and d.lowest > d.usual * Rules.CHECK_OVER then
        local over = floor((d.lowest / d.usual - 1) * 100 + 0.5)
        return "Looks bought out: " .. over .. "% over usual", "WARN",
            "The cheapest is " .. D.Money(d.lowest) .. ", " .. over .. "% above the usual " .. D.Money(d.usual)
                .. ". Someone may have bought out the market, so check the price."
    end
    local perDay = type(ns.Prices.GetPerDay) == "function" and ns.Prices.GetPerDay(r.itemID) or nil
    if type(perDay) == "number" and not ns.IsSecret(perDay) then
        local words = "Hardly any sell"
        if perDay >= 0.5 then words = "About " .. floor(perDay + 0.5) .. " sold a day" end
        return words, "LABEL",
            "An estimate, from how many listings came and went on the days you've seen its price."
    end
    return nil
end

-- "Use the Armor rule (Potions)", "No rule: DaylightUI's price".
local function fallbackLabel(itemID)
    local src, id, cat = Rules.FallbackFor(itemID)
    local name = ruleName(Rules.GroupOfRule(id))
    local tail = name and (" (" .. name .. ")") or ""
    if src == "category" then return "The rule for " .. string.lower(Rules.CategoryName(cat)) .. tail end
    if src == "default" then return "The default rule" .. tail end
    return "No rule: DaylightUI's price"
end

local function pickRule(itemID, key)
    local Tab = ns.RulesTab
    if key == "new" then
        if Tab.New then Tab.New(itemID) end
        return
    end
    if key == "edit" then
        local _, _, gi = Rules.Effective(itemID)
        local g = gi and Rules.Groups()[gi]
        if g and Tab.Open then Tab.Open(g.ruleID) end
        return
    end
    local gi
    if key ~= "auto" then
        gi = Rules.GroupOfRule(key)
        if not gi then return end
    end
    if not Rules.SetItemGroup(itemID, gi) then ns.Print("rules can't be changed right now.") end
end

local function openPicker(b)
    local r = D.Sell.Picked()
    if not r or not r.itemID then return end
    local keys, words = { "auto" }, { auto = fallbackLabel(r.itemID) }
    for _, g in ipairs(Rules.Groups()) do
        if g.ruleID and not words[g.ruleID] then
            keys[#keys + 1] = g.ruleID
            words[g.ruleID] = g.name
        end
    end
    if ns.RulesTab.Ready and ns.RulesTab.Ready() then
        if Rules.Effective(r.itemID) then
            keys[#keys + 1], words.edit = "edit", "Edit this rule..."
        end
        keys[#keys + 1], words.new = "new", "New rule for it..."
    end
    local own = Rules.Groups()[Rules.GroupIndexOf(r.itemID) or 0]
    local itemID = r.itemID
    API.Menu(b, keys, words, own and own.ruleID or "auto",
        ns.Guard(function(key) pickRule(itemID, key) end, "rule picker pick"), 200)
end

local function buildSlot(frame)
    local label = API.Text(frame, "small", "LEFT")
    label:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -5)
    label:SetText("Rule")
    local b = API.Button(frame, "", 22)
    b:SetPoint("TOPLEFT", frame, "TOPLEFT", 36, 0)
    b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    b.text:SetWidth(166)
    b.text:SetWordWrap(false)
    b:SetScript("OnClick", ns.Guard(openPicker, "rule picker"))
    local note = API.Text(frame, "small", "LEFT")
    note:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 2, 0)
    note:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    note:SetWordWrap(false)
    frame:EnableMouse(true)
    frame:SetScript("OnEnter", ns.Guard(function(self)
        if not self.coffersTip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        local c = API.Colors()
        GameTooltip:SetText(self.coffersNote:GetText(), c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
        GameTooltip:AddLine(D.TipLine(self.coffersTip), c.TEXT[1], c.TEXT[2], c.TEXT[3], true)
        GameTooltip:Show()
    end, "rule strip tip"))
    frame:SetScript("OnLeave", ns.Guard(function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end, "rule strip tip"))
    frame.coffersLabel, frame.coffersPick, frame.coffersNote = label, b, note
end

local function fillSlot(frame, r)
    local show = type(r) == "table" and r.itemID ~= nil
    frame.coffersLabel:SetShown(show and rulesOn())
    frame.coffersPick:SetShown(show and rulesOn())
    frame.coffersNote:SetShown(show)
    frame.coffersTip = nil
    if not show then return end
    local note, role, tip = noteFor(r)
    frame.coffersNote:SetText(note or "")
    ink(frame.coffersNote, role or "LABEL")
    frame.coffersTip = tip
    if not rulesOn() then return end
    ink(frame.coffersLabel, "LABEL")
    local rule, src, gi, cat = Rules.Effective(r.itemID)
    local text = "None"
    if rule then
        text = ruleName(gi) or rule.name
        if src == "default" then text = text .. " (default)" end
        if src == "category" then text = text .. " (" .. string.lower(Rules.CategoryName(cat)) .. ")" end
    end
    frame.coffersPick.text:SetText(text)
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
