-- EmberSoul Coffers: the Overview page of the Coffers window (GPL-3.0, see Core.lua).
--
-- Four numbers on top. Left: gold over time, where it came from and what it went to;
-- a click on a bar opens the Ledger with that source and range. Right: the best moves
-- right now, each with the button that takes you there, and the newest entries. With a
-- savings goal (Goal.lua) a line under the numbers shows how far along it is.
--
-- Also the small pieces this page and the Ledger page share:
--   Window.Kit
--     Kit.Ink(text, role), Kit.Text(parent, size, justify) -> a text on one line
--     Kit.Short(copper, sign) -> money for a narrow spot: no copper from one gold up,
--         no silver from a hundred
--     Kit.RANGES = { { days, text, tip }, ... }   days 0 is all time
--     Kit.Days(days) -> days | nil, as the engines want it. Kit.Range(days) -> "last 14 days"
--     Kit.Source(key) -> a source's name, short enough for a column
--     Kit.What(entry) -> "Silk Cloth x20" | nil, what a ledger entry was about
--     Kit.Chars() -> { { charKey, label, class, isMe }, ... } on this market, you first
--     Kit.Known(charKey, chars) -> charKey, or nil when it isn't one of them
--     Kit.CharMenu(owner, chars, current, onPick(charKey | nil))
--     Kit.OnlyOne(chars) -> why there is only one to pick | nil
--     Kit.Tip(owner, title, lines, anchor)   lines: texts, or { left, right }
--     Kit.HideTip(owner), Kit.EntryTip(owner, entry, last line, anchor)
--     Kit.Chip(parent, text, onClick, tip, where) -> chip; chip.tip: text or lines
--     Kit.Fit(chip, text, max)   writes it, cut short past max pixels
--     Kit.Row(page, chips, x) -> x   places the shown ones side by side; a chip's .before
--         is more room in front of it
--     Kit.Size(page) -> w, h   also before the game has laid it out

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Charts, Maths, Shopping, Window = ns.Charts, ns.Maths, ns.Shopping, ns.Window
local Goal = ns.Goal

local EDGE = 16
local CHIPS_Y = 60
local SEP = "  \194\183  "
local TRACKING_OFF = "Gold tracking is off. Turn it on in the Coffers options."

---------------------------------------------------------------------------
-- Shared with the Ledger page
---------------------------------------------------------------------------

local Kit = {}
Window.Kit = Kit

Kit.TRACKING_OFF = TRACKING_OFF

function Kit.Ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end
local ink = Kit.Ink

function Kit.Text(parent, size, justify)
    local fs = D.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end
local newText = Kit.Text

function Kit.Short(copper, sign)
    local size = math.abs(copper)
    local step = size >= 1000000 and 10000 or size >= 10000 and 100 or 1
    local n = math.floor(size / step) * step
    return D.Money(copper < 0 and -n or n, { sign = sign, color = false })
end

Kit.RANGES = {
    { days = 7, text = "7 days" },
    { days = 14, text = "14 days" },
    { days = 30, text = "30 days" },
    { days = 0, text = "All", tip = "Everything since Coffers started counting." },
}

function Kit.Days(days) return days > 0 and days or nil end

function Kit.Range(days) return days > 0 and "last " .. days .. " days" or "all time" end

local SHORT = { ahBuy = "Auction buys", ahCancel = "Cancel fees", mailPlayer = "Player mail" }
function Kit.Source(key) return SHORT[key] or Ledger.SourceLabel(key) end

local nameless = {}   -- items shown by number until the game has loaded their names

local function gameName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if not ns.IsSecret(name) and type(name) == "string" and name ~= "" then return name end
end

function Kit.What(e)
    local name = e.itemID and gameName(e.itemID)
    if not name and type(e.detail) == "string" and e.detail ~= "" then name = e.detail end
    if not name and e.itemID then
        name = (Shopping.ItemInfo(e.itemID))   -- asks the game for it; ShoppingChanged when it has it
        nameless[e.itemID] = true
    end
    if name and type(e.qty) == "number" and e.qty > 1 then name = name .. " x" .. e.qty end
    return name
end

ns.Listen("ShoppingChanged", function()
    local came = false
    for itemID in pairs(nameless) do
        if gameName(itemID) then
            nameless[itemID] = nil
            came = true
        end
    end
    if came then
        Window.Refresh("overview")
        Window.Refresh("ledger")
    end
end, "ledger item names")

function Kit.Chars()
    local out, named = {}, {}
    for i, c in ipairs(Data.CharsOnMarket()) do
        out[i] = { charKey = c.charKey, label = c.name, class = c.class, isMe = c.isMe }
        named[c.name] = (named[c.name] or 0) + 1
    end
    -- the same name on two realms: with the realm
    for _, c in ipairs(out) do
        if named[c.label] > 1 then c.label = c.charKey end
    end
    return out
end

function Kit.Known(charKey, chars)
    for _, c in ipairs(chars) do
        if c.charKey == charKey then return charKey end
    end
    return nil
end

-- Why there is only one to pick, or nil.
function Kit.OnlyOne(chars)
    return #chars < 2 and "Your other characters show up here once you've logged in on each of them with Coffers on." or nil
end

function Kit.CharMenu(owner, chars, current, onPick)
    local keys, words = { "" }, { [""] = "All characters" }
    for _, c in ipairs(chars) do
        keys[#keys + 1] = c.charKey
        words[c.charKey] = c.label .. (c.isMe and " (you)" or "")
    end
    API.Menu(owner, keys, words, current or "", ns.Guard(function(key)
        onPick(key ~= "" and key or nil)
    end, "character menu"), 170)
end

local function addLines(lines)
    local c = API.Colors()
    local a, v = c.TEXT, c.VALUE
    if type(lines) == "string" then lines = { lines } end
    for _, line in ipairs(lines or {}) do
        if type(line) == "table" then
            GameTooltip:AddDoubleLine(line[1], line[2], a[1], a[2], a[3], v[1], v[2], v[3])
        else
            GameTooltip:AddLine(D.TipLine(line), a[1], a[2], a[3], true)
        end
    end
end

function Kit.Tip(owner, title, lines, anchor)
    local c = API.Colors().TITLE
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_TOP")
    GameTooltip:SetText(title, c[1], c[2], c[3], 1, true)
    addLines(lines)
    GameTooltip:Show()
end

function Kit.HideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

local WHY = { notSeen = "Gold that came or went while Coffers wasn't watching." }

function Kit.EntryTip(owner, e, last, anchor)
    local who = Data.db and Data.db.chars[e.charKey]
    local lines = {
        { Ledger.SourceLabel(e.source), D.Money(e.copper, { sign = true }) },
        { type(who) == "table" and who.name or tostring(e.charKey or "?"), Maths.When(e.t) },
    }
    lines[#lines + 1] = WHY[e.source]
    lines[#lines + 1] = last
    if not e.itemID then
        return Kit.Tip(owner, Kit.What(e) or Ledger.SourceLabel(e.source), lines, anchor or "ANCHOR_RIGHT")
    end
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(e.itemID)
    addLines(lines)
    GameTooltip:Show()
end

function Kit.Chip(parent, text, onClick, tip, where)
    local chip = API.Chip(parent, text)
    chip.tip = tip
    chip.FitWidth()
    chip:SetScript("OnClick", ns.Guard(onClick, where))
    ns.HookScript(chip, "OnEnter", function(self)
        if self.tip then Kit.Tip(self, self.tipTitle or self.text:GetText(), self.tip) end
    end, "chip tooltip")
    ns.HookScript(chip, "OnLeave", Kit.HideTip, "chip tooltip")
    return chip
end

function Kit.Fit(chip, text, most)
    chip.text:SetWidth(0)
    chip.text:SetWordWrap(false)
    chip.text:SetText(text)
    chip.FitWidth()
    if chip:GetWidth() > most then
        chip:SetWidth(most)
        chip.text:SetWidth(math.max(10, most - 16))
    end
end

function Kit.Row(page, chips, x)
    local first = true
    for _, chip in ipairs(chips) do
        if chip:IsShown() then
            x = x + (first and 0 or 6 + (chip.before or 0))
            chip:ClearAllPoints()
            chip:SetPoint("TOPLEFT", page, "TOPLEFT", x, -CHIPS_Y)
            x = x + chip:GetWidth()
            first = false
        end
    end
    return x
end

function Kit.Size(page)
    local w, h = page:GetSize()
    return w and w > 0 and w or 960, h and h > 0 and h or 585
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local TILES_Y = 94
local TOP = 144                -- where the two columns begin
local GOAL_Y = 142             -- the savings goal, when there is one; the columns then begin under it
local RIGHT_W = 388
local GAP = 20                 -- between the columns, and between the two bar lists
local BARS, BAR_ROW = 7, 24    -- most rows of a bar list, and one's height
local AROUND_CHART = 236       -- the headings and bar lists under the chart
local CHART_MIN = 130
local MOVE_H, LINE_H = 38, 32
local RECENT, RECENT_GOAL = 6, 5   -- newest entries, and with a savings goal on the page
local COIN = "Interface\\Icons\\inv_misc_coin_01"
local COINS = "Interface\\Icons\\inv_misc_coin_02"
local NOTE = "Interface\\Icons\\INV_Misc_Note_02"

local state = { char = nil, days = 14 }   -- this session's choice; char nil: all
local V = {}                              -- the page's pieces
local paint

local function guard(fn, where) return ns.Guard(fn, "overview " .. where) end

-- What the Ledger page opens with from here: this character and range.
local function ledger(more)
    local arg = { char = state.char, days = state.days }
    for k, v in pairs(more or {}) do arg[k] = v end
    Window.Open("ledger", arg)
end

---------------------------------------------------------------------------
-- Chips
---------------------------------------------------------------------------

local function pick(charKey)
    state.char = charKey
    paint()
end

-- One chip a character while they fit on the row, else one with a menu.
local function paintChips(chars)
    local left = Kit.Size(V.page) - 2 * EDGE
    for _, chip in ipairs(V.ranges) do
        chip.FitWidth()   -- the player's text size may have changed
        chip.SetOn(chip.days == state.days)
        left = left - chip:GetWidth() - 6
    end
    local row = {}
    local function charChip(i)
        local chip = V.chars[i]
        if not chip then
            chip = Kit.Chip(V.page, "", function(self) pick(self.charKey) end, nil, "overview character")
            V.chars[i] = chip
        end
        chip:Show()
        row[#row + 1] = chip
        return chip
    end
    local wide = 0
    if #chars > 0 then
        local all = charChip(1)
        all.charKey = nil
        all.tip = Kit.OnlyOne(chars)
        Kit.Fit(all, "All characters", 200)
        wide = all:GetWidth()
        for i, c in ipairs(chars) do
            local chip = charChip(i + 1)
            chip.charKey = c.charKey
            Kit.Fit(chip, c.label, 400)
            wide = wide + chip:GetWidth() + 6
        end
    end
    local fits = wide + 12 <= left
    if not fits then row = {} end
    for i, chip in ipairs(V.chars) do
        chip:SetShown(fits and #chars > 0 and i <= #chars + 1)
        chip.SetOn(chip.charKey == state.char)
    end
    V.menu:SetShown(not fits)
    if not fits then
        local label = "All characters"
        for _, c in ipairs(chars) do
            if c.charKey == state.char then label = c.label end
        end
        V.menu.list = chars
        Kit.Fit(V.menu, "Character: " .. label, math.max(60, left - 12))
        V.menu.SetOn(state.char ~= nil)
        V.menu.tipTitle = label
        row[1] = V.menu
    end
    for i, chip in ipairs(V.ranges) do
        chip.before = i == 1 and #row > 0 and 12 or nil
        row[#row + 1] = chip
    end
    Kit.Row(V.page, row, EDGE)
end

---------------------------------------------------------------------------
-- The four numbers
---------------------------------------------------------------------------

local function netColor(net)
    return net ~= 0 and API.Colors()[net > 0 and "GOOD" or "BAD"] or nil
end

local function goldTip(chars)
    if state.char or #chars < 2 then return { "What this character carries, as last seen." } end
    local lines = { "What each character carries, as last seen." }
    for i, c in ipairs(chars) do
        if i > 12 then
            lines[#lines + 1] = "and " .. (#chars - 12) .. " more"
            break
        end
        local gold = Ledger.Money(c.charKey)
        lines[#lines + 1] = { c.label, gold and D.Money(gold) or "not seen yet" }
    end
    return lines
end

local function inOut(t, first)
    return { first, { "Earned", D.Money(t.inn) }, { "Spent", D.Money(t.out) } }
end

local function paintTiles(chars)
    if not V.tiles[1] then return end
    local char = state.char
    local function set(i, value, caption, color, tip)
        local t = V.tiles[i]
        t.Set(value, caption, color)
        t.title, t.tip = caption, tip
    end
    set(1, D.Money(Ledger.TotalMoney(char)), "Gold on hand", nil, goldTip(chars))

    local today = Ledger.Totals(char, 1)
    set(2, D.Money(today.net, { sign = true, color = false }), "Today", netColor(today.net), inOut(today, "Since midnight."))

    local month = Ledger.Totals(char, 30)
    local each, days = Maths.Average(char, 30)
    local tip = inOut(month, "What came in, less what went out.")
    tip[#tip + 1] = { "Average per day" .. (days < 30 and " (" .. days .. (days == 1 and " day" or " days") .. " so far)" or ""),
                      D.Money(each, { sign = true }) }
    set(3, D.Money(month.net, { sign = true, color = false }), "Last 30 days", netColor(month.net), tip)

    set(4, D.Money(Ledger.OnMarket(char)), "On the market", nil,
        { "The total asking price of your active auctions, before the auction house cut." })
end

---------------------------------------------------------------------------
-- The savings goal
---------------------------------------------------------------------------

-- Its line, or the link to set one. The two columns begin under it.
local function paintGoal()
    local p = Goal.Progress()
    V.goal:SetShown(p ~= nil)
    V.setGoal:SetShown(p == nil)
    if p then V.goal.Paint(p) else V.setGoal.SetLabel("Set a savings goal") end
    local top = p and GOAL_Y + V.goal.HEIGHT + 10 or TOP
    if V.top == top then return end
    V.top = top
    V.rightSide:SetPoint("TOPRIGHT", V.page, "TOPRIGHT", -EDGE, -top)
    V.leftSide:SetPoint("TOPLEFT", V.page, "TOPLEFT", EDGE, -top)
end

---------------------------------------------------------------------------
-- Best moves
---------------------------------------------------------------------------

local MOVES = { "craft", "deal", "undercut", "mail" }
local PLAIN = { craft = COIN, deal = COIN, undercut = COINS, mail = NOTE }   -- without an item

-- The button of a move that is there: { text, tip, go = fn() -> ok, why, off = why | nil }
local function moveButton(key, m)
    if key == "craft" then
        return { text = "What to make", tip = "Shows its materials and profit.",
                 go = function() Window.Open("make", { recipeID = m.recipeID, char = m.charKey }) end }
    elseif key == "deal" then
        if D.AuctionOpen() and D.Has("buy") then
            return { text = "Find it", tip = "Opens it on the auction house's Buy tab. You buy it there.",
                     go = function() return D.OpenOnBuy(m.itemID) end }
        end
        return { text = "Prices", tip = "Shows its price history."
                     .. (D.AtAuction() and "" or " At the auction house this button finds it there."),
                 go = function() Window.Open("prices", { itemID = m.itemID }) end }
    elseif key == "undercut" then
        local off = not D.AuctionOpen() and (D.AtAuction() and "DaylightUI's auction house is off."
            or "Open the auction house first.") or nil
        return { text = "My auctions", tip = "Opens My auctions, where you can cancel and repost them.", off = off,
                 go = function() return D.ShowTab("auctions"), "The tab didn't open." end }
    end
end

-- The line under a move with shorter money, to fit beside the button. The tooltip has it whole.
local function moveLine(key, m)
    if m.state ~= "ok" or not m.perDay then return m.line end
    local often = SEP .. "~" .. m.perDay .. " a day"
    if key == "craft" and m.profit then
        local who = not m.isMe and Data.db and Data.db.chars[m.charKey]
        return Kit.Short(m.profit) .. " profit each" .. often
            .. (type(who) == "table" and who.name and SEP .. "on " .. who.name or "")
    elseif key == "deal" and m.low and m.usual then
        return Kit.Short(m.low) .. " each" .. SEP .. "usual " .. Kit.Short(m.usual) .. often
    end
    return m.line
end

local function moveTip(b)
    local m = b.move
    if not m then return end
    if m.state ~= "ok" or not m.itemID then return Kit.Tip(b, m.title, m.line, "ANCHOR_RIGHT") end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(m.itemID)
    local lines = { " ", m.title }
    if m.perDay and (m.profit or m.low and m.usual) then
        if m.profit then
            lines[3] = { "Profit each", D.Money(m.profit) }
        else
            lines[3], lines[4] = { "Lowest price", D.Money(m.low) }, { "Usual price", D.Money(m.usual) }
        end
        lines[#lines + 1] = { "Sells", "~" .. m.perDay .. " a day" }
        local who = m.charKey and not m.isMe and Data.db and Data.db.chars[m.charKey]
        if type(who) == "table" and who.name then lines[#lines + 1] = { "Made by", who.name } end
    else
        lines[3] = m.line
    end
    addLines(lines)
    GameTooltip:Show()
end

local function buttonTip(b)
    if b.spec then Kit.Tip(b.go, b.spec.text, { b.spec.tip, b.spec.off }) end
end

local function makeMove(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:EnableMouse(true)
    b:SetScript("OnEnter", guard(moveTip, "move tooltip"))
    b:SetScript("OnLeave", guard(Kit.HideTip, "move tooltip"))
    D.ItemIcon(b, 28)
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.title = newText(b, "body")
    b.line = newText(b, "small")
    b.go = API.Button(b, "", 24)
    b.go:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.go:SetMotionScriptsWhileDisabled(true)   -- its tooltip says why it is off
    b.go:SetScript("OnClick", guard(function()
        local spec = b.spec
        if not spec or spec.off then return end
        local ok, why = spec.go()
        if ok == false and why then
            b.line:SetText(why)
            ink(b.line, "WARN")
        end
    end, "move button"))
    ns.HookScript(b.go, "OnEnter", function() buttonTip(b) end, "overview move button")
    ns.HookScript(b.go, "OnLeave", Kit.HideTip, "overview move button")
    return b
end

local function paintMoves()
    if not V.moves then return end
    local moves = Maths.Moves()
    for i, key in ipairs(MOVES) do
        local b, m = V.moves[i], moves[key]
        local on = m.state == "ok"
        b.move, b.spec = m, on and moveButton(key, m) or nil
        D.SetItemIcon(b, on and m.icon or PLAIN[key], on and m.quality or nil)
        b.icon:SetAlpha(on and 1 or 0.4)
        b.title:SetText(m.title)
        b.line:SetText(moveLine(key, m))
        ink(b.title, on and "VALUE" or "LABEL")
        ink(b.line, on and "LABEL" or "OFF")
        b.go:SetShown(b.spec ~= nil)
        if b.spec then
            b.go.text:SetText(b.spec.text)
            b.go.FitWidth(80)
            b.go.SetOff(b.spec.off ~= nil)
        end
        for fs, y in pairs({ [b.title] = 8, [b.line] = -8 }) do
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", b, "LEFT", 44, y)
            if b.spec then
                fs:SetPoint("RIGHT", b.go, "LEFT", -8, y)
            else
                fs:SetPoint("RIGHT", b, "RIGHT", 0, y)
            end
        end
        -- An open tooltip follows what is under the mouse.
        if GameTooltip:IsShown() and GameTooltip:IsOwned(b) then
            moveTip(b)
        elseif GameTooltip:IsShown() and GameTooltip:IsOwned(b.go) then
            if b.spec then buttonTip(b) else GameTooltip:Hide() end
        end
    end
end

local movesChanged = guard(function()
    if V.page and V.page:IsVisible() then paintMoves() end
end, "best moves")
ns.Listen("MovesChanged", movesChanged, "overview best moves")

-- A frame later: by then the auction house and its window both know they're open or shut.
for _, signal in ipairs({ "Opened", "Closed", "WindowOpened", "WindowClosed" }) do
    D.OnAuction(signal, function()
        ns.Debounce("overview auction house", 0, movesChanged, "overview best moves")
    end, "overview auction house")
end

---------------------------------------------------------------------------
-- The two columns
---------------------------------------------------------------------------

-- A list of bars, set in on the side of the other column.
local function makeBars(role, dir, left, right, empty)
    return function(parent)
        local b = CreateFrame("Frame", nil, parent)
        b.list = Charts.HBars(b, { role = role, row = BAR_ROW, max = BARS, empty = empty,
            onClick = guard(function(row) ledger({ source = row.key, view = "all" }) end, dir .. " bar") })
        b.list:SetPoint("TOPLEFT", b, "TOPLEFT", left, 0)
        b.list:SetPoint("TOPRIGHT", b, "TOPRIGHT", -right, 0)
        return b
    end
end
local makeIn = makeBars("GOOD", "earned", 0, GAP / 2, "Nothing earned in this range yet.")
local makeOut = makeBars("BAD", "spent", GAP / 2, 0, "Nothing spent in this range yet.")

local function barRows(dir, days)
    local rows, total = Maths.Sources(state.char, days, dir)
    for _, r in ipairs(rows) do
        local short = Kit.Source(r.key)
        r.tip = (short ~= r.label and r.label .. ". " or "") .. "Exactly " .. D.Money(r.value) .. ". Click to see it in the ledger."
        r.label, r.text = short, Kit.Short(r.value)
    end
    return rows, total
end

local function paintLeft()
    local s, days = V.left, Kit.Days(state.days)
    local at = s:Scrolled()
    local net = Ledger.Totals(state.char, days).net
    s:Begin()
    s:Section("Gold over time", { value = Kit.Range(state.days) .. SEP .. "net " .. D.Money(net, { sign = true }) })
    local _, high = Kit.Size(V.page)
    local chart = s:Piece("chart", function(parent)
        return Charts.Line(parent, { legend = false, empty = "Your gold over time shows here after a day or two of play." })
    end, math.max(CHART_MIN, math.floor(high - V.top - 12 - AROUND_CHART)))
    local points = {}
    for i, p in ipairs(Ledger.Series(state.char, days)) do points[i] = { p.x, p.gold } end
    chart:Set({ { points = points, role = "accent", label = "Gold" } })

    for i, side in ipairs({ { "in", "Where it came from", makeIn }, { "out", "Spent on", makeOut } }) do
        local rows, total = barRows(side[1], days)
        s:Column(i)
        s:Section(side[2], { value = Kit.Short(total) })
        local h = math.max(1, math.min(BARS, #rows)) * BAR_ROW
        local b = s:Piece(side[1], side[3], h)
        b.list:Set(rows)
        s:Gap(math.max(0, b.list:Height() - h))   -- the empty text on two lines
    end
    s:End()
    s:ScrollTo(at)
end

local function recentLine(s, e, several)
    local colors = API.Colors()
    local what, source = Kit.What(e), Kit.Source(e.source)
    local who = several and Data.db and Data.db.chars[e.charKey]
    local sub = Maths.Ago(e.t)
    if type(who) == "table" and who.name then sub = who.name .. SEP .. sub end
    if what then sub = source .. SEP .. sub end
    local icon = e.itemID and C_Item.GetItemIconByID(e.itemID)
    if ns.IsSecret(icon) then icon = nil end
    s:Line({
        h = LINE_H, icon = icon or COIN, text = what or source, sub = sub,
        value = D.Money(e.copper, { sign = true, color = false }), valueColor = colors[e.copper < 0 and "BAD" or "GOOD"],
        tooltip = guard(function(b) Kit.EntryTip(b, e, "Click to see entries like it in the ledger.") end, "entry tooltip"),
        onClick = guard(function()
            -- an entry older than the range would not be in the list
            local inside = state.days == 0 or Data.Day() - Data.Day(e.t) < state.days
            ledger({ source = e.source, view = "all", days = inside and state.days or 0 })
        end, "entry"),
    })
end

local function paintRight(chars)
    local s = V.right
    local at = s:Scrolled()
    s:Begin()
    s:Section("Best moves")
    V.moves = {}
    for i, key in ipairs(MOVES) do V.moves[i] = s:Piece("move", makeMove, MOVE_H, 2, key) end
    s:Section("Recent activity", { action = { text = "Open the ledger", onClick = guard(function() ledger() end, "ledger link") } })
    local list = Ledger.Recent(state.char, V.goal:IsShown() and RECENT_GOAL or RECENT)
    for _, e in ipairs(list) do recentLine(s, e, not state.char and #chars > 1) end
    if #list == 0 then
        s:Text(Ledger.ArchiveInfo(state.char).archived > 0 and "These entries are archived. You can load them at the end of the Ledger's List."
            or ns.Opt("ledger.on") == false and TRACKING_OFF
            or "Nothing recorded yet. Loot, sell or buy something and it shows here.", { color = API.Colors().LABEL, size = 12 })
    end
    s:End()
    s:ScrollTo(at)
    paintMoves()
end

paint = function()
    if V.broken then return end
    local chars = Kit.Chars()
    state.char = Kit.Known(state.char, chars)
    ink(V.title, "TITLE")
    local off = ns.Opt("ledger.on") == false
    local words = off and TRACKING_OFF or "What you have, what comes in and where it goes."
    if not off and #chars > 1 then
        words = "All " .. #chars .. " characters on this auction house."
        for _, c in ipairs(chars) do
            if c.charKey == state.char then words = "Only " .. c.label .. "." end
        end
    end
    V.meta:SetText(words)
    ink(V.meta, off and "WARN" or "LABEL")
    paintChips(chars)
    paintTiles(chars)
    paintGoal()
    paintLeft()
    paintRight(chars)
end

-- Without tracking no LedgerChanged follows when your gold changes.
local function moneyChanged()
    if Ledger.IsTracking() then return end
    ns.Debounce("overview money", 0.3, function() Window.Refresh("overview") end, "overview gold")
end

---------------------------------------------------------------------------
-- Building it
---------------------------------------------------------------------------

local function makeTiles(page)
    V.tiles = {}
    if not D.Has("tile") then return end
    for i = 1, 4 do
        local t = D.Tile(page)
        t:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -TILES_Y)
        t:EnableMouse(true)
        t:SetScript("OnEnter", guard(function(self) Kit.Tip(self, self.title, self.tip) end, "tile tooltip"))
        t:SetScript("OnLeave", guard(Kit.HideTip, "tile tooltip"))
        V.tiles[i] = t
    end
    local width
    local function lay()
        local w = page:GetWidth()
        if type(w) ~= "number" or w <= 0 or w == width then return end
        width = w
        local each = math.floor((w - 2 * EDGE - 3 * 8) / 4)
        for i, t in ipairs(V.tiles) do
            t:SetWidth(each)
            t:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE + (i - 1) * (each + 8), -TILES_Y)
        end
    end
    ns.HookScript(page, "OnSizeChanged", lay, "overview tiles")
    lay()
end

local function build(page)
    V.page = page
    V.title = newText(page, "head")
    V.title:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
    V.title:SetText("Your gold")
    V.meta = newText(page, "small")
    V.meta:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -36)
    V.meta:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -36)
    if not (D.Has("stack") and D.Has("itemicon")) then
        V.broken = true
        V.meta:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        return
    end

    V.chars, V.ranges = {}, {}
    V.menu = Kit.Chip(page, "", function(self) Kit.CharMenu(self, self.list, state.char, pick) end,
        "Click to pick a character.", "overview character")
    V.menu:Hide()
    for i, r in ipairs(Kit.RANGES) do
        V.ranges[i] = Kit.Chip(page, r.text, function()
            state.days = r.days
            paint()
        end, r.tip, "overview range")
        V.ranges[i].days = r.days
    end
    makeTiles(page)

    local right = CreateFrame("Frame", nil, page)
    right:SetWidth(RIGHT_W)
    right:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -EDGE, 12)
    local left = CreateFrame("Frame", nil, page)
    left:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", -GAP, 0)
    V.leftSide, V.rightSide = left, right
    V.goal = Goal.Strip(page)
    V.goal.window = page.win
    V.goal:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -GOAL_Y)
    V.goal:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -GOAL_Y)
    V.setGoal = API.Link(page)
    V.setGoal:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -12)
    V.setGoal:SetScript("OnClick", guard(function() Goal.Open(page.win) end, "savings goal link"))
    ns.HookScript(V.setGoal, "OnEnter", function(self)
        Kit.Tip(self, "Set a savings goal", "Pick an amount to save up for. This page then shows how far along you are and about how long it still takes.")
    end, "overview savings goal link")
    ns.HookScript(V.setGoal, "OnLeave", Kit.HideTip, "overview savings goal link")
    V.left = D.Stack(left, { top = 0, bottom = 0, side = 0 })
    V.right = D.Stack(right, { top = 0, bottom = 0, side = 0 })

    -- Crafts, deals and your gold are only watched while someone looks.
    ns.HookScript(page, "OnHide", function()
        Maths.WatchMoves(false)
        Goal.Close()
        ns.Off("PLAYER_MONEY", moneyChanged)
    end, "overview hidden")
end

Window.AddPage("overview", {
    build = build,
    fill = function()
        if not V.broken then
            Maths.WatchMoves(true)
            ns.On("PLAYER_MONEY", moneyChanged, "overview gold")
        end
        paint()
    end,
    signals = { "LedgerChanged", "AuctionsChanged", "SettingsChanged", "GoalChanged" },
})
