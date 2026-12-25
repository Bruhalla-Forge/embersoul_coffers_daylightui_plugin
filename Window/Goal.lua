-- EmberSoul Coffers: the savings goal (GPL-3.0, see Core.lua).
--
-- One goal for the whole account: a name and an amount, saved up by one character or
-- by all of them on the auction house it was set on. This file works out how far along it is, and has the line that shows
-- it on the Overview and the small box to set it. Saved as Data.db.goal = { name,
-- copper, char = charKey | nil for every character on the auction house market, at }.
--
--   Goal.Get() -> { name, copper, char | nil, market | nil when it is the one you're on } | nil
--   Goal.Set{ name, copper, char, market } -> true | false, why     market nil: the one you're on
--   Goal.Clear() -> true | false, why
--   Goal.Progress() -> p | nil without a goal
--       p = { name, copper, char, who, have, left, share (0-1), perDay | nil, covered | nil,
--             days | nil, words, role }
--       perDay: net gold a day over the last 14 days, or as many as the ledger has (covered).
--       nil while gold tracking is off. days: until it is reached at that pace. words: how
--       long, in short; "" when there is nothing to say.
--   Goal.Strip(parent) -> f        the line, f.HEIGHT px tall: you anchor it. f.Paint(p) fills
--       it. A click on it opens the box.
--   Goal.Open(window), Goal.Close()    the box, in the middle of that frame
--   Signal GoalChanged()

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Maths = ns.API, ns.D, ns.Data, ns.Ledger, ns.Maths
local Goal, Window = ns.Goal, ns.Window

local NAME_MAX = 30             -- letters
local GOLD_LETTERS, SILVER_LETTERS = 6, 2   -- what MOST needs
local MOST = 9999999900         -- 999,999 gold and 99 silver
local PACE_DAYS = 14
local PACE_LEAST = 3            -- days the ledger needs before it says how long
local YEAR = 365
local DEFAULT_NAME = "Savings goal"
local READ_ONLY = "Nothing can be saved right now."
local SEP = "  \194\183  "

local HEIGHT = 30               -- the line
local PAD, SPACE = 12, 14
local BAR_H = 8

local BOX_W, BOX_H = 380, 218
local EDGE = 16
local LABEL_W = 92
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
    for _, c in ipairs(Window.Kit.Chars()) do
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
        p.perDay = Ledger.Totals(p.char or all, PACE_DAYS).net / p.covered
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

local function money(copper) return D.Money(copper, { color = false }) end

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
    Window.Kit.Tip(f, p.name, lines)
end

function Goal.Strip(parent)
    local Kit = Window.Kit
    local f
    if D.Has("tile") then
        f = D.Tile(parent)      -- the look of the numbers above it, with texts of our own
        f.Set("", "")
    else
        f = CreateFrame("Frame", nil, parent)
    end
    f.HEIGHT = HEIGHT
    f:SetHeight(HEIGHT)
    f:EnableMouse(true)
    f.hi = f:CreateTexture(nil, "BORDER")
    f.hi:SetColorTexture(1, 1, 1, 0.05)
    f.hi:SetAllPoints(f)
    f.hi:Hide()

    f.name = Kit.Text(f, "body")
    f.name:SetPoint("LEFT", f, "LEFT", PAD, 0)
    f.when = Kit.Text(f, "small", "RIGHT")
    f.when:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
    f.amount = Kit.Text(f, "small", "RIGHT")
    f.bar = API.ProgressBar(f, BAR_H)
    f.bar:SetPoint("LEFT", f.name, "RIGHT", SPACE, 0)
    f.bar:SetPoint("RIGHT", f.amount, "LEFT", -SPACE, 0)

    f:SetScript("OnEnter", guard(function(self)
        API.Light(self.hi, true)
        lineTip(self)
    end, "tooltip"))
    f:SetScript("OnLeave", guard(function(self)
        API.Light(self.hi, false)
        Kit.HideTip(self)
    end, "tooltip"))
    f:SetScript("OnMouseUp", guard(function(self, button, inside)
        if button == "LeftButton" and inside ~= false then Goal.Open(self.window) end
    end, "click"))

    function f.Paint(p)
        f.progress = p
        f.name:SetWidth(0)
        f.name:SetText(p.char and p.name .. SEP .. p.who or p.name)
        local most = math.floor((f:GetWidth() or 0) * 0.34)
        if most > 0 and f.name:GetUnboundedStringWidth() > most then f.name:SetWidth(most) end
        Kit.Ink(f.name, "VALUE")
        f.when:SetText(p.words)
        Kit.Ink(f.when, p.role)
        f.amount:ClearAllPoints()
        if p.words ~= "" then
            f.amount:SetPoint("RIGHT", f.when, "LEFT", -SPACE, 0)
        else
            f.amount:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
        end
        f.amount:SetText(Kit.Short(p.have) .. " of " .. money(p.copper))
        Kit.Ink(f.amount, "TEXT")
        f.bar:SetValue(p.share)
        API.BarAccent(f.bar)
        if GameTooltip:IsShown() and GameTooltip:IsOwned(f) then lineTip(f) end
    end
    return f
end

---------------------------------------------------------------------------
-- The box
---------------------------------------------------------------------------

local box                       -- made on first use
local char, market              -- who it is for, while the box is open; market as Goal.Get has it

local function say(text)
    box.said:SetText(text or "")
    Window.Kit.Ink(box.said, "WARN")
end

local function typedCopper()
    return (tonumber(box.gold:GetText()) or 0) * 10000 + (tonumber(box.silver:GetText()) or 0) * 100
end

local function save()
    local ok, why = Goal.Set({ name = box.name:GetText(), copper = typedCopper(), char = char, market = market })
    if ok then return Goal.Close() end
    say(why)
    box.gold:SetFocus()
end

local function remove()
    local ok, why = Goal.Clear()
    if ok then return Goal.Close() end
    say(why)
end

local function paintWho()
    local Kit = Window.Kit
    box.chars = Kit.Chars()
    local label = whoOf(char)
    box.who.tip = char and not Kit.Known(char, box.chars)
            and "This character is on another auction house. Click to pick one from this auction house, or all of them together."
        or not market and Kit.OnlyOne(box.chars)
        or "Click to pick who saves up for it: one character, or all of them on " .. house(market) .. " together."
    box.who.tipTitle = label
    Kit.Fit(box.who, label, BOX_W - 2 * EDGE - LABEL_W)
    box.who.SetOn(char ~= nil)
end

local function paintBox()
    local Kit = Window.Kit
    Kit.Ink(box.title, "TITLE")
    for _, fs in ipairs(box.labels) do Kit.Ink(fs, "LABEL") end
    box.gold.coin:SetText(coinMark(10000))
    box.silver.coin:SetText(coinMark(100))
    paintWho()
    -- the player's text size may have changed
    local at = -EDGE
    for _, b in ipairs({ box.save, box.cancel }) do
        b.FitWidth(76)
        b:ClearAllPoints()
        b:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", at, 14)
        at = at - b:GetWidth() - 8
    end
    box.remove.FitWidth(76)
    box.remove:SetShown(Goal.Get() ~= nil)
end

-- Escape while no text box has the cursor. During a fight the game doesn't let an addon
-- hold a key back, so there it closes the whole window.
local function takeKeys(f)
    f:SetScript("OnShow", guard(function(self)
        if InCombatLockdown() then return self:EnableKeyboard(false) end
        self:SetPropagateKeyboardInput(true)
        self:EnableKeyboard(true)
    end, "keys"))
    f:SetScript("OnKeyDown", guard(function(self, key)
        if InCombatLockdown() then return end
        self:SetPropagateKeyboardInput(key ~= "ESCAPE")
        if key == "ESCAPE" then Goal.Close() end
    end, "keys"))
end

local function makeBox(window)
    local Kit = Window.Kit
    local f = CreateFrame("Frame", nil, window)
    f:Hide()
    f:SetSize(BOX_W, BOX_H)
    f:SetPoint("CENTER", window, "CENTER", 0, 0)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    API.Skin(f, {})
    box = f
    takeKeys(f)

    f.title = Kit.Text(f, "head")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -14)
    f.title:SetText("Savings goal")
    API.Close(f, function() Goal.Close() end):SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)

    f.labels = {}
    local function row(text, y)
        local fs = Kit.Text(f, "body")
        fs:SetPoint("LEFT", f, "TOPLEFT", EDGE, -y - 13)
        fs:SetText(text)
        f.labels[#f.labels + 1] = fs
        return EDGE + LABEL_W, -y
    end

    f.name = API.Input(f, { maxLetters = NAME_MAX, hint = "Epic mount" })
    f.name:SetPoint("TOPLEFT", f, "TOPLEFT", row("What for", 48))
    f.name:SetWidth(BOX_W - 2 * EDGE - LABEL_W)

    -- A number with its coin behind it, COIN_W wide. paintBox writes the coin.
    local function amount(letters, width, x, y)
        local edit = API.Input(f, { numeric = true, maxLetters = letters, justify = "RIGHT" })
        edit:SetWidth(width)
        edit:SetPoint("TOPLEFT", f, "TOPLEFT", x, y)
        edit.coin = Kit.Text(f, "small", "CENTER")
        edit.coin:SetPoint("LEFT", edit, "RIGHT", 0, 0)
        edit.coin:SetWidth(COIN_W)
        return edit
    end
    local x, y = row("Amount", 82)
    f.gold = amount(GOLD_LETTERS, 84, x, y)
    f.silver = amount(SILVER_LETTERS, 46, x + 84 + COIN_W + 6, y)

    f.who = Kit.Chip(f, "", function(self)
        for _, edit in ipairs(f.edits) do edit:ClearFocus() end   -- Escape then shuts the menu first
        Kit.CharMenu(self, f.chars, char, function(key)
            char, market = key, nil      -- a new choice is about where you are now
            paintWho()
        end)
    end, nil, "savings goal character")
    f.who:SetPoint("TOPLEFT", f, "TOPLEFT", row("Who saves", 117))

    f.edits = { f.name, f.gold, f.silver }
    for i, edit in ipairs(f.edits) do
        edit:SetScript("OnEnterPressed", guard(save, "save"))
        edit:SetScript("OnEscapePressed", guard(function() Goal.Close() end, "box"))
        edit:SetScript("OnTabPressed", guard(function()
            local to = f.edits[(i - 1 + (IsShiftKeyDown() and -1 or 1)) % #f.edits + 1]
            to:SetFocus()
            to:HighlightText()
        end, "box"))
    end

    f.said = Kit.Text(f, "small")
    f.said:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -150)
    f.said:SetPoint("TOPRIGHT", f, "TOPRIGHT", -EDGE, -150)
    local function button(text, onClick)
        local b = API.Button(f, text, 26)
        b:SetScript("OnClick", guard(onClick, "button " .. text))
        return b
    end
    f.save = button("Save", save)
    API.MainButton(f.save, true)
    f.cancel = button("Cancel", function() Goal.Close() end)
    f.remove = button("Remove", remove)
    f.remove:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", EDGE, 14)
    D.Style(guard(function()
        if f:IsShown() then paintBox() end
    end, "style"), "savings goal style")
end

function Goal.Open(window)
    if not box then makeBox(window or UIParent) end
    if box:IsShown() then return box:Raise() end
    local g = Goal.Get()
    char, market = g and g.char or nil, g and g.market or nil
    box.name:SetText(g and g.name or "")
    box.gold:SetText(g and g.copper >= 10000 and tostring(math.floor(g.copper / 10000)) or "")
    local silver = g and math.floor(g.copper / 100) % 100 or 0
    box.silver:SetText(silver > 0 and tostring(silver) or "")
    say(nil)
    box:Show()
    box:Raise()
    paintBox()
    box.name:SetFocus()
end

function Goal.Close()
    if box then box:Hide() end
end
