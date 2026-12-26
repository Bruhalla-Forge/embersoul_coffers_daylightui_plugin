-- EmberSoul Coffers: the savings goal (GPL-3.0, see Core.lua).
--
-- One goal for the whole account: a name and an amount, saved up by one character or
-- by all of them on the auction house it was set on. This file works out how far along it is,
-- and has the line that shows it on the Overview and the small box to set it. Saved as Data.db.goal = { name,
-- copper, char = charKey | nil for every character on the auction house market, at }.
--
--   Goal.Get() -> { name, copper, char | nil, market | nil when it is the one you're on } | nil
--   Goal.Set{ name, copper, char, market } -> true | false, why     market nil: the one you're on
--   Goal.Clear() -> true | false, why
--   Goal.Progress() -> p | nil without a goal
--       p = { name, copper, char, who, have, left, share (0-1), perDay | nil, covered | nil,
--             days | nil, words, role }
--       perDay: net gold a day over the last 14 days, or as many as the ledger has (covered),
--       without what came or went unseen and without mail between your own characters. nil
--       while gold tracking is off. days: until it is reached at that pace. words: how
--       long, in short; "" when there is nothing to say.
--   Goal.Strip(parent) -> f        the line, f.HEIGHT px tall: you anchor it, with a width. Its texts
--       start at its left edge. f.Paint(p) fills it; p = nil: a link to set a goal stands there
--       instead. A click on it opens the box over f.window.
--   Goal.Open(window), Goal.Close()    the box, in the middle of that window
--   Signal GoalChanged()

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Maths = ns.API, ns.D, ns.Data, ns.Ledger, ns.Maths
local Goal, Kit = ns.Goal, ns.Kit

local NAME_MAX = 30             -- letters
local GOLD_LETTERS, SILVER_LETTERS = 6, 2   -- what MOST needs
local MOST = 9999999900         -- 999,999 gold and 99 silver
local PACE_DAYS = 14
local PACE_LEAST = 3            -- days the ledger needs before it says how long
local YEAR = 365
local DEFAULT_NAME = "Savings goal"
local READ_ONLY = "Nothing can be saved right now."
local SEP = "  \194\183  "

local HEIGHT = 24               -- the line
local NAME_GAP, SPACE = 24, 14  -- behind the name, and between the rest
local BAR_W, BAR_LEAST, BAR_H = 150, 60, 8

local BOX_W, BOX_H = 380, 226
local LABEL_W = 88
local FIELD_W = 252
local COIN_W = 24               -- for a coin behind its number

local function guard(fn, where) return ns.Guard(fn, "savings goal " .. where) end

---------------------------------------------------------------------------
-- The goal
---------------------------------------------------------------------------

-- At most `most` letters; one letter may be several bytes.
local function cut(text, most)
    local at = 0
    for i = 1, #text do
        local b = text:byte(i)
        if b < 128 or b > 191 then
            at = at + 1
            if at > most then return text:sub(1, i - 1) end
        end
    end
    return text
end

local function goodCopper(v)
    if type(v) ~= "number" or v ~= v or v < 1 then return nil end
    return math.min(math.floor(v), MOST)
end

local function anyoneOn(market)
    for _, c in pairs(Data.db.chars) do
        if type(c) == "table" and c.market == market then return true end
    end
    return false
end

-- The goal's auction house when it isn't the one you're on. One that none of your characters
-- is on any more no longer counts.
local function marketOf(g)
    local market = type(g.char) ~= "string" and type(g.market) == "string" and g.market or nil
    if not market or market == Data.MarketKey() or not anyoneOn(market) then return nil end
    return market
end

-- A character's market was corrected: the goal goes along, unless others are still there.
ns.Listen("MarketChanged", function(new, old)
    local g = Data.CanWrite() and Data.db.goal
    if type(g) ~= "table" or old == nil or g.market ~= old or anyoneOn(old) then return end
    g.market = new
    ns.Fire("GoalChanged")
end, "savings goal market")

function Goal.Get()
    local g = Data.db and Data.db.goal
    local copper = type(g) == "table" and goodCopper(g.copper)
    if not copper then return nil end
    return { name = type(g.name) == "string" and g.name ~= "" and g.name or DEFAULT_NAME, copper = copper,
             char = type(g.char) == "string" and g.char or nil, market = marketOf(g) }
end

function Goal.Set(goal)
    local copper = goodCopper(goal.copper)
    if not copper then return false, "Type an amount first." end
    if not Data.CanWrite() then return false, READ_ONLY end
    local name = strtrim(cut(strtrim(type(goal.name) == "string" and goal.name or ""), NAME_MAX))
    Data.db.goal = { name = name ~= "" and name or DEFAULT_NAME, copper = copper,
                     char = type(goal.char) == "string" and goal.char or nil,
                     market = type(goal.market) == "string" and goal.market or Data.MarketKey(), at = time() }
    ns.Fire("GoalChanged")
    return true
end

function Goal.Clear()
    if not Data.CanWrite() then return false, READ_ONLY end
    Data.db.goal = nil
    ns.Fire("GoalChanged")
    return true
end

local function whoOf(charKey)
    if not charKey then return "All characters" end
    for _, c in ipairs(Kit.Chars()) do
        if c.charKey == charKey then return c.label end
    end
    local c = Data.db.chars[charKey]
    return type(c) == "table" and type(c.name) == "string" and c.name or charKey
end

function Goal.Progress()
    local p = Goal.Get()
    if not p then return nil end
    p.who = whoOf(p.char)
    local all = p.market and { market = p.market } or nil
    if p.char then p.have = Ledger.Money(p.char) or 0 else p.have = Ledger.TotalMoney(all) end
    p.left = math.max(0, p.copper - p.have)
    p.share = math.min(1, math.max(0, p.have / p.copper))
    p.words, p.role = "", "LABEL"
    if ns.Opt("ledger.on") ~= false then
        p.covered = Maths.Days(p.char or all, PACE_DAYS)
        local t = Ledger.Totals(p.char or all, PACE_DAYS)
        p.perDay = (t.net - (t.notSeen or 0) - (t.own or 0)) / p.covered
    end
    if p.left == 0 then
        p.words, p.role = "Reached", "GOOD"
    elseif not p.perDay then
        return p
    elseif p.covered < PACE_LEAST then
        p.words = "Too early to say how long"
    elseif p.perDay <= 0 then
        p.words = "Not getting closer at the moment"
    else
        local days = math.ceil(p.left / p.perDay)
        p.days = days
        p.words = days > YEAR and "More than a year left"
            or "About " .. days .. (days == 1 and " day" or " days") .. " left"
    end
    return p
end

---------------------------------------------------------------------------
-- The line on the Overview
---------------------------------------------------------------------------

local function money(copper) return D.Money(copper, { pad = true, color = false }) end

-- What stands behind the number in an amount of only this coin: its picture or letter,
-- whichever the player's DaylightUI writes.
local function coinMark(copper)
    local text = money(copper)
    local _, digits = text:find("^%d+")
    return digits and text:sub(digits + 1) or ""
end

local function house(market)
    return market and "the " .. Data.MarketLabel(market) .. " auction house" or "this auction house"
end

local function lineTip(f)
    local p = f.progress
    if not p then return end
    local percent = math.floor(p.share * 100)
    local lines = {
        { "Saved up by", p.char and p.who or "All characters on " .. house(p.market) },
        { "Gold on hand", D.Money(p.have) },
        { "Goal", D.Money(p.copper) },
    }
    if p.left > 0 then lines[#lines + 1] = { "Still to go", D.Money(p.left) .. " (" .. percent .. "% there)" } end
    if p.perDay then
        lines[#lines + 1] = { "Net a day", D.Money(math.floor(p.perDay + 0.5), { sign = true }) }
        lines[#lines + 1] = "Going by the last " .. PACE_DAYS .. " days" .. (p.covered < PACE_DAYS
            and ", of which the ledger has " .. p.covered .. "." or ".")
    else
        lines[#lines + 1] = "How long it takes shows while gold tracking is on."
    end
    lines[#lines + 1] = "Click to change it."
    Kit.Tip(f, p.name, lines)
end

function Goal.Strip(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.HEIGHT = HEIGHT
    f:SetHeight(HEIGHT)
    f:EnableMouse(true)
    f.name = Kit.Text(f, "body")
    f.name:SetPoint("LEFT", f, "LEFT", 0, 0)
    f.amount = Kit.Text(f, "small")
    f.amount:SetPoint("LEFT", f.name, "RIGHT", NAME_GAP, 0)
    f.bar = CreateFrame("Frame", nil, f)        -- like the bars of the sources on the page
    f.bar:SetHeight(BAR_H)
    f.bar:SetPoint("LEFT", f.amount, "RIGHT", SPACE, 0)
    f.bar.track = f.bar:CreateTexture(nil, "BACKGROUND")
    f.bar.track:SetAllPoints(f.bar)
    f.bar.fill = f.bar:CreateTexture(nil, "ARTWORK")
    f.bar.fill:SetPoint("LEFT", f.bar, "LEFT", 0, 0)
    f.bar.fill:SetHeight(BAR_H)
    f.when = Kit.Text(f, "small")
    f.when:SetPoint("LEFT", f.bar, "RIGHT", SPACE, 0)
    f.set = Kit.Link(f, "Set a savings goal", function() Goal.Open(f.window) end,
        "Name something to save up for, and see here how far along you are.", "savings goal link")
    f.set:SetPoint("LEFT", f, "LEFT", 0, 0)
    f.set:Hide()

    local over = false
    local function inks()
        Kit.Ink(f.name, "VALUE")
        Kit.Ink(f.amount, over and "VALUE" or "LABEL")
        Kit.Ink(f.when, over and f.progress.role == "LABEL" and "VALUE" or f.progress.role)
    end
    local function light(on)
        over = on
        if f.progress then inks() end
    end
    f:SetScript("OnEnter", guard(function(self)
        light(true)
        lineTip(self)
    end, "tooltip"))
    f:SetScript("OnLeave", guard(function(self)
        light(false)
        Kit.HideTip(self)
    end, "tooltip"))
    f:SetScript("OnHide", guard(function() light(false) end, "tooltip"))
    f:SetScript("OnMouseUp", guard(function(self, button, inside)
        if button == "LeftButton" and inside ~= false and self.progress then Goal.Open(self.window) end
    end, "click"))

    function f.Paint(p)
        f.progress = p
        f.set:SetShown(p == nil)
        for _, piece in ipairs({ f.name, f.amount, f.bar, f.when }) do piece:SetShown(p ~= nil) end
        if not p then
            if GameTooltip:IsOwned(f) then GameTooltip:Hide() end
            return f:SetHitRectInsets(0, 0, 0, 0)
        end
        f.amount:SetText(Kit.Short(p.have) .. " of " .. money(p.copper))
        f.when:SetText(p.words)
        f.name:SetWidth(0)
        f.name:SetText(p.char and p.name .. SEP .. p.who or p.name)
        -- The name gives way first, then the bar gets what is left.
        local room = f:GetWidth() or 0
        local rest = f.amount:GetUnboundedStringWidth() + f.when:GetUnboundedStringWidth() + NAME_GAP + 2 * SPACE
        local name = f.name:GetUnboundedStringWidth()
        if room > 0 and name + rest + BAR_LEAST > room then
            name = math.max(40, room - rest - BAR_LEAST)
            f.name:SetWidth(name)
        end
        local bar = room > 0 and math.min(BAR_W, math.max(BAR_LEAST, room - rest - name)) or BAR_W
        f.bar:SetWidth(bar)
        local good, tan = API.Colors().GOOD, API.Colors().LABEL
        f.bar.track:SetColorTexture(tan[1], tan[2], tan[3], 0.12)
        f.bar.fill:SetColorTexture(good[1], good[2], good[3], 0.9)
        f.bar.fill:SetWidth(math.max(1, bar * p.share))
        f.bar.fill:SetShown(p.share > 0)
        -- the empty part of the line isn't a button
        f:SetHitRectInsets(0, math.max(0, room - name - rest - bar), 0, 0)
        inks()
        if GameTooltip:IsShown() and GameTooltip:IsOwned(f) then lineTip(f) end
    end
    return f
end

---------------------------------------------------------------------------
-- The box
---------------------------------------------------------------------------

local box                       -- made on first use
local char, market              -- who it is for, while the box is open; market as Goal.Get has it
local chars = {}                -- who can be picked

local function typedCopper()
    return (tonumber(box.gold:GetText()) or 0) * 10000 + (tonumber(box.silver:GetText()) or 0) * 100
end

local function save()
    local ok, why = Goal.Set({ name = box.name:GetText(), copper = typedCopper(), char = char, market = market })
    if ok then return Goal.Close() end
    box.Say(why)
    box.gold:SetFocus()
end

local function remove()
    local ok, why = Goal.Clear()
    if ok then return Goal.Close() end
    box.Say(why)
end

-- With one character there is nothing to pick, unless the goal is another one's or of
-- another auction house.
local function paintWho()
    local here = char == nil or Kit.Known(char, chars) ~= nil
    local pick = #chars > 1 or not here or market ~= nil
    box.who:SetShown(pick)
    box.whoLabel:SetShown(pick)
    box.who.tip = not here and "This character is on another auction house. Pick one from this auction house, or all of them together."
        or "Who saves up for it: one character, or all of them on " .. house(market) .. " together."
    if pick then box.who.Paint() end
end

local function paintBox()
    Kit.Ink(box.gold.coin, "LABEL")
    Kit.Ink(box.silver.coin, "LABEL")
    box.gold.coin:SetText(coinMark(10000))
    box.silver.coin:SetText(coinMark(100))
    chars = Kit.Chars()
    paintWho()
end

local function makeBox(window)
    local f = Kit.Box(window, { w = BOX_W, h = BOX_H, title = "Savings goal", where = "savings goal box", onEnter = save })
    box = f
    f.Label("What for", 0)
    f.name = f.Input({ maxLetters = NAME_MAX, hint = "Epic mount" })
    f.name:SetPoint("TOPLEFT", f.body, "TOPLEFT", LABEL_W, 0)
    f.name:SetWidth(FIELD_W)

    -- A number with its coin behind it, COIN_W wide. paintBox writes the coin.
    f.Label("Amount", 36)
    local function amount(letters, width, x)
        local edit = f.Number(letters)
        edit:SetWidth(width)
        edit:SetPoint("TOPLEFT", f.body, "TOPLEFT", LABEL_W + x, -36)
        edit.coin = Kit.Text(f.body, "small", "CENTER")
        edit.coin:SetPoint("LEFT", edit, "RIGHT", 2, 0)
        edit.coin:SetWidth(COIN_W)
        return edit
    end
    f.gold = amount(GOLD_LETTERS, 84, 0)
    f.silver = amount(SILVER_LETTERS, 48, 84 + COIN_W + 8)

    f.whoLabel = f.Label("Who saves", 72)
    f.who = Kit.Pick(f.body, {
        w = FIELD_W, where = "savings goal character",
        items = function()
            local out = { { key = false, text = "All characters" } }
            for i, c in ipairs(chars) do out[i + 1] = { key = c.charKey, text = c.label .. (c.isMe and " (you)" or "") } end
            return out
        end,
        current = function()
            if market then return nil end        -- everyone, but on another auction house
            return char or false
        end,
        label = function() return whoOf(char) end,
        onPick = function(key)
            char, market = key or nil, nil       -- a new choice is about where you are now
            paintWho()
        end,
    })
    f.who:SetPoint("TOPLEFT", f.body, "TOPLEFT", LABEL_W, -73)

    f.save = f.Button("Save", save, { main = true })
    f.cancel = f.Button("Cancel", function() Goal.Close() end)
    f.remove = f.Button("Remove", remove, { left = true, ink = "BAD" })
    f.OnPaint = paintBox
end

function Goal.Open(window)
    if not box then makeBox(window) end
    if box.IsOpen() then return end
    local g = Goal.Get()
    char, market = g and g.char or nil, g and g.market or nil
    box.name:SetText(g and g.name or "")
    box.gold:SetText(g and g.copper >= 10000 and tostring(math.floor(g.copper / 10000)) or "")
    local silver = g and math.floor(g.copper / 100) % 100 or 0
    box.silver:SetText(g and tostring(silver) or "")
    box.remove:SetShown(g ~= nil)
    box.Open(window)
    box.name:SetFocus()
end

function Goal.Close()
    if box then box.Close() end
end
