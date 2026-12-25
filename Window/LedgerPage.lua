-- EmberSoul Coffers: the Ledger page of the Coffers window (GPL-3.0, see Core.lua).
--
-- Every coin that came or went: bars by day, totals by source, and the entries. A
-- click on a source shows only its entries, a click on an entry with an item opens
-- that item's prices. Bottom: whether the ledger adds up to your real gold, and the
-- entries as text to copy.
--
-- Window.Open("ledger", { char, view = "all" | "in" | "out", source, days })
--     char nil: every character. source: a key of Ledger.SOURCES; view is "all" with
--     one. days: 7, 14, 30 or 0 for all time; left out, the range stays as it was.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Charts, Maths, Window = ns.Charts, ns.Maths, ns.Window
local Kit = Window.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = 16
local TOP, FOOT = 94, 52
local SIDE_W = 280             -- the totals' column
local CHART_H = 142
local ROW_H = 28
local BAR_ROW = 24
local MOST_BARS = 92           -- more days than this: a bar stands for a week or more
local SEP = "  \194\183  "
local ROOM = 1.08              -- the game draws a text a little wider than it measures

local VIEWS = {
    { id = "all", text = "Everything" },
    { id = "in", text = "Earned", tip = "Only gold that came in." },
    { id = "out", text = "Spent", tip = "Only gold that went out." },
}

local state = { char = nil, view = "all", source = nil, days = 14 }   -- this session's choice
local V = {}
local paint

local function guard(fn, where) return ns.Guard(fn, "ledger page " .. where) end

-- What the ledger engine filters by.
local function filter()
    return state.source or (state.view ~= "all" and state.view or nil)
end

local function change(field, value)
    state[field] = value
    if field == "view" then state.source = nil end
    if field == "source" then state.view = "all" end
    paint()
end

---------------------------------------------------------------------------
-- Chips
---------------------------------------------------------------------------

local function paintChips(chars)
    for _, chip in ipairs(V.chips) do chip.FitWidth() end   -- the player's text size may have changed
    for _, chip in ipairs(V.views) do chip.SetOn(not state.source and chip.id == state.view) end
    for _, chip in ipairs(V.ranges) do chip.SetOn(chip.days == state.days) end
    V.char:SetShown(#chars > 0)
    V.char.tip = Kit.OnlyOne(chars) or "Click to pick a character."
    local label = "All characters"
    for _, c in ipairs(chars) do
        if c.charKey == state.char then label = c.label end
    end
    Kit.Fit(V.char, label, 170)
    V.char.list, V.char.tipTitle = chars, label
    V.char.SetOn(state.char ~= nil)

    V.source:Hide()
    local x = Kit.Row(V.page, V.chips, EDGE)
    if not state.source then return end
    -- What is left of the row is its; the tooltip has the whole name.
    V.source:Show()
    V.source.tipTitle = "Only " .. Ledger.SourceLabel(state.source)
    Kit.Fit(V.source, "Only: " .. Kit.Source(state.source), math.max(60, Kit.Size(V.page) - EDGE - x - 18))
    V.source.SetOn(true)
    Kit.Row(V.page, V.chips, EDGE)
end

---------------------------------------------------------------------------
-- Bars by day
---------------------------------------------------------------------------

local function paintBars()
    local points = Ledger.DayPoints(state.char, state.days > 0 and state.days or Maths.Days(state.char, nil))
    local per = 1
    if #points > MOST_BARS then per = math.ceil(#points / MOST_BARS / 7) * 7 end
    local bars = {}
    -- Counted back from today, so only the oldest bar can be short of days.
    for last = #points, 1, -per do
        local first = math.max(1, last - per + 1)
        local inn, out = 0, 0
        for i = first, last do inn, out = inn + points[i].inn, out + points[i].out end
        table.insert(bars, 1, { points[first].x, state.view ~= "out" and inn or nil, state.view ~= "in" and out or nil })
    end
    V.chart:Set(bars)
    V.per:SetText(per == 1 and "" or per == 7 and "Each bar is one week, starting on the date shown"
        or "Each bar is " .. per / 7 .. " weeks, starting on the date shown")
    ink(V.per, "LABEL")
end

---------------------------------------------------------------------------
-- Totals by source
---------------------------------------------------------------------------

local function makeList(role, empty)
    return function(parent)
        return Charts.HBars(parent, { role = role, row = BAR_ROW, max = 40, empty = empty,
            onClick = guard(function(row) change("source", state.source ~= row.key and row.key or nil) end, "source") })
    end
end
local makeIn = makeList("GOOD", "Nothing earned in this range yet.")
local makeOut = makeList("BAD", "Nothing spent in this range yet.")

local function paintTotals()
    local s = V.stack
    local at = s:Scrolled()
    s:Begin()
    for _, side in ipairs({ { "in", "Earned from", makeIn }, { "out", "Spent on", makeOut } }) do
        local rows, total = Maths.Sources(state.char, Kit.Days(state.days), side[1], { all = true })
        s:Section(side[2], { value = D.Money(total) })
        for _, r in ipairs(rows) do
            local short = Kit.Source(r.key)
            r.tip = (short ~= r.label and r.label .. ". " or "") .. (r.value > 0 and "Exactly " .. D.Money(r.value) .. ". " or "")
                .. (state.source == r.key and "Click to show every source again." or "Click to show only these.")
            r.label = short
            if r.value > 0 then r.text = Kit.Short(r.value) end
        end
        local h = math.max(1, #rows) * BAR_ROW
        local list = s:Piece(side[1], side[3], h)
        list:Set(rows)
        s:Gap(math.max(0, list:Height() - h))   -- the empty text on two lines
    end
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- The entries
---------------------------------------------------------------------------

local function columns(several)
    local cols = {
        { id = "when", text = "When", width = 104 },
        { id = "source", text = "Source", width = 112 },
        { id = "detail", text = "Detail", fill = true },
        { id = "amount", text = "Amount", width = 128, justify = "RIGHT" },
    }
    if several then table.insert(cols, 2, { id = "who", text = "Character", width = 90 }) end
    return cols
end

local function makeRow(b)
    for _, id in ipairs({ "when", "who", "source" }) do b[id] = newText(b, "small") end
    b.detail = newText(b, "body")
    b.amount = newText(b, "body", "RIGHT")
end

local function fillRow(b, row, cols)
    local e = row.entry
    for _, id in ipairs({ "when", "who", "source", "detail", "amount" }) do
        local col = cols[id]
        b[id]:SetShown(col ~= nil)
        if col then
            b[id]:ClearAllPoints()
            b[id]:SetPoint("LEFT", b, "LEFT", col.x, 0)
            b[id]:SetWidth(col.w)
        end
    end
    b.when:SetText(Maths.When(e.t))
    ink(b.when, "LABEL")
    local who = V.who[e.charKey]
    b.who:SetText(who and who.label or tostring(e.charKey or "?"))
    if who and who.class then
        b.who:SetTextColor(API.ClassColor(who.class))
    else
        ink(b.who, "TEXT")
    end
    b.source:SetText(Kit.Source(e.source))
    ink(b.source, "TEXT")
    local what = Kit.What(e)
    b.detail:SetText(what or "-")
    ink(b.detail, what and "VALUE" or "OFF")
    b.amount:SetText(D.Money(e.copper, { sign = true, pad = true, color = false }))
    ink(b.amount, e.copper < 0 and "BAD" or "GOOD")
end

local function wide(ruler, text)
    ruler:SetText(text)
    return math.ceil(ruler:GetUnboundedStringWidth() * ROOM)
end

-- Times and amounts are whole at every text size; the Detail column gives up the room.
local function fitColumns(cols, rows)
    local most = 0
    for _, row in ipairs(rows) do most = math.max(most, math.abs(row.entry.copper)) end
    most = tonumber((string.format("%.0f", most):gsub("%d", "8")))   -- no amount here is wider
    local least = {
        when = wide(V.smallRuler, "Yesterday 08:08"),
        amount = wide(V.bodyRuler, D.Money(most, { sign = true, pad = true, color = false })),
    }
    for _, col in ipairs(cols) do col.min = least[col.id] end
end

-- Two tables, with and without the Character column. Only one shows, and each is
-- made when it is first wanted.
local function tableFor(several)
    local key = several and "several" or "one"
    local other = V.tables[several and "one" or "several"]
    if other then other.box:Hide() end
    local t = V.tables[key]
    if not t then
        local box = CreateFrame("Frame", nil, V.page)
        box:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, -(TOP + CHART_H + 8))
        box:SetPoint("BOTTOMRIGHT", V.page, "BOTTOMRIGHT", -(SIDE_W + EDGE), FOOT)
        t = { box = box, cols = columns(several) }
        t.list = D.Table(box, {
            head = t.cols, top = 0, bottom = 0,
            rowHeight = { line = ROW_H }, make = { line = makeRow }, fill = { line = fillRow },
            onClick = guard(function(_, row, _, button)
                if button ~= "RightButton" and row.entry.itemID then
                    Window.Open("prices", { itemID = row.entry.itemID })
                end
            end, "row"),
            onEnter = guard(function(b, row)
                Kit.EntryTip(b, row.entry, row.entry.itemID and "Click to see its prices." or nil)
            end, "row tooltip"),
            onLeave = guard(Kit.HideTip, "row tooltip"),
        })
        t.empty = API.Text(t.list.view, "body", "CENTER")
        t.empty:SetPoint("LEFT", t.list.view, "LEFT", 30, 0)
        t.empty:SetPoint("RIGHT", t.list.view, "RIGHT", -30, 0)
        V.tables[key] = t
    end
    t.box:Show()
    return t
end

local function emptyText()
    if #Ledger.Recent(state.char, 1) == 0 then
        if ns.Opt("ledger.on") == false then return Kit.TRACKING_OFF end
        return "No entries yet. Gold you loot, earn or spend shows here from now on."
    end
    local t = Ledger.Totals(state.char, Kit.Days(state.days))
    local sum = state.source and t.bySource[state.source] or not state.source and t or { inn = 0, out = 0 }
    if state.view ~= "out" and sum.inn > 0 or state.view ~= "in" and sum.out > 0 then
        return "These entries are too old to be listed. Only the newest " .. Data.LEDGER_RING
            .. " of each character are kept; the bars and the totals count everything."
    end
    if state.source then return "No entries from this source in this range. Click the chip above to show every source." end
    if state.days > 0 then return "No entries in this range. Try All, or another view." end
    return "No entries of this kind yet. Try Everything."
end

local function paintTable(chars)
    V.who = {}
    for _, c in ipairs(chars) do V.who[c.charKey] = c end
    local rows = {}
    for i, e in ipairs(Ledger.Recent(state.char, math.huge, filter(), Kit.Days(state.days))) do
        rows[i] = { kind = "line", entry = e, dim = not e.itemID }
    end
    local t = tableFor(#chars > 1 and not state.char)
    fitColumns(t.cols, rows)
    t.list:SetRows(rows)
    t.empty:SetShown(#rows == 0)
    if #rows == 0 then
        t.empty:SetText(emptyText())
        ink(t.empty, "LABEL")
    end
    return #rows
end

---------------------------------------------------------------------------
-- The entries as text
---------------------------------------------------------------------------

local copy   -- made on first use

local function makeCopy()
    local f = CreateFrame("Frame", nil, UIParent)
    f:Hide()
    f:SetSize(620, 420)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    API.Skin(f, {})
    f.title = newText(f, "head")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -14)
    f.title:SetText("Ledger as text")
    f.hint = newText(f, "small")
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -36)
    f.hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -EDGE, -36)
    local close = API.Close(f, function() f:Hide() end)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)

    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -60)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -EDGE - 6, EDGE)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetWidth(620 - 2 * EDGE - 12)
    box:SetScript("OnEscapePressed", function() f:Hide() end)
    box:SetScript("OnTextChanged", guard(function(self, byPlayer)
        if byPlayer and f.words then   -- only to copy from
            self:SetText(f.words)
            self:HighlightText()
        end
        f.bar.Update()
    end, "copy box"))
    scroll:SetScrollChild(box)
    f.box, f.bar = box, API.Scroll(scroll)

    function f.Paint()
        box:SetFont(API.Font(), 12, "")
        ink(box, "TEXT")
        ink(f.title, "TITLE")
        ink(f.hint, "LABEL")
    end
    f.Paint()
    D.Style(f.Paint, "ledger copy box")
    return f
end

local function fillCopy(count)
    local words = Ledger.CopyText(state.char, Kit.Days(state.days), filter())
    copy.hint:SetText("Press Ctrl+C to copy it, then Escape."
        .. (count > Data.LEDGER_RING and " These are the newest " .. Data.LEDGER_RING .. " entries." or ""))
    if words == copy.words then return end
    copy.words = words
    copy.box:SetText(words)
    if copy.box:HasFocus() then copy.box:HighlightText() end
end

local function openCopy()
    copy = copy or makeCopy()
    copy:Show()
    copy:Raise()
    fillCopy(V.count)
    copy.box:SetFocus()
    copy.box:HighlightText()
end

---------------------------------------------------------------------------
-- The bottom line
---------------------------------------------------------------------------

-- Whether the entries add up to the gold you really have -> text, role, tooltip lines | nil
local function balance(chars)
    if ns.Opt("ledger.on") == false then return "Gold tracking is off", "WARN", { Kit.TRACKING_OFF } end
    local off, checked, only = {}, 0, nil
    for _, c in ipairs(chars) do
        if not state.char or c.charKey == state.char then
            local b = Ledger.Balance(c.charKey)
            if b then
                checked = checked + 1
                if not b.ok then
                    only = b.diff
                    off[#off + 1] = { c.label, D.Money(math.abs(b.diff)) .. (b.diff > 0 and " more than recorded" or " less than recorded") }
                end
            end
        end
    end
    if checked == 0 then return nil end
    if #off == 0 then
        return "Balanced", "GOOD", { "Your gold matches what you started with plus everything recorded since." }
    end
    off[#off + 1] = "Gold that changes while Coffers isn't running is recorded as \"Not seen\" at that character's next login."
    if #off == 2 then return "Off by " .. D.Money(math.abs(only), { color = false }), "WARN", off end
    return (#off - 1) .. " characters are off", "WARN", off
end

local function paintBottom(chars, count)
    V.count = count
    V.entries.text:SetText(count == 0 and "No entries" or count == 1 and "1 entry" or count .. " entries")
    ink(V.entries.text, "LABEL")
    V.entries:SetWidth(math.ceil(V.entries.text:GetUnboundedStringWidth()) + 2)
    local text, role, tip = balance(chars)
    V.balance:SetShown(text ~= nil)
    if text then
        V.balance.text:SetText(text)
        ink(V.balance.text, role)
        V.balance.tip = tip
        V.balance:SetWidth(math.ceil(V.balance.text:GetUnboundedStringWidth()) + 2)
    end
    V.foot:Set({
        { text = "Copy as text", off = count == 0, onClick = guard(openCopy, "copy"),
          tip = function()
              local c = API.Colors().TEXT
              GameTooltip:AddLine("These entries as plain text, for a note or a spreadsheet.", c[1], c[2], c[3], true)
          end },
    })
    if copy and copy:IsShown() then
        if count == 0 then copy:Hide() else fillCopy(count) end
    end
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

paint = function()
    if V.broken then return end
    local chars = Kit.Chars()
    state.char = Kit.Known(state.char, chars)
    local t = Ledger.Totals(state.char, Kit.Days(state.days))
    ink(V.title, "TITLE")
    ink(V.differs, "LABEL")
    local range = Kit.Range(state.days)
    V.meta:SetText(range:sub(1, 1):upper() .. range:sub(2) .. SEP .. "earned " .. D.Money(t.inn) .. SEP .. "spent " .. D.Money(t.out)
        .. SEP .. "net " .. D.Money(t.net, { sign = true }))
    ink(V.meta, "LABEL")
    paintChips(chars)
    paintBars()
    paintTotals()
    paintBottom(chars, paintTable(chars))
end

-- A word at the bottom with a tooltip.
local function hoverText(page, title)
    local b = CreateFrame("Frame", nil, page)
    b:SetHeight(28)
    b:EnableMouse(true)
    b.text = newText(b, "small")
    b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
    b:SetScript("OnEnter", guard(function(self) Kit.Tip(self, title or self.text:GetText(), self.tip) end, "bottom tooltip"))
    b:SetScript("OnLeave", guard(Kit.HideTip, "bottom tooltip"))
    return b
end

local function build(page)
    V.page = page
    V.title = newText(page, "head")
    V.title:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
    V.title:SetText("Ledger")
    V.meta = newText(page, "small")
    V.meta:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -36)
    V.meta:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -36)
    if not (D.Has("stack") and D.Has("table") and D.Has("footer")) then
        V.broken = true
        V.meta:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        return
    end
    V.differs = newText(page, "small", "RIGHT")
    V.differs:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -16)
    V.differs:SetPoint("TOPLEFT", V.title, "TOPRIGHT", 20, -2)
    V.differs:SetText("DaylightUI's own ledger counts only mail and auctions, so its totals differ.")

    V.smallRuler, V.bodyRuler = newText(page, "small"), newText(page, "body")   -- only to measure with
    for _, ruler in ipairs({ V.smallRuler, V.bodyRuler }) do
        ruler:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
        ruler:SetAlpha(0)
    end

    V.views, V.ranges, V.chips, V.tables = {}, {}, {}, {}
    for i, v in ipairs(VIEWS) do
        local chip = Kit.Chip(page, v.text, function() change("view", v.id) end, v.tip, "ledger page view")
        chip.id = v.id
        V.views[i], V.chips[#V.chips + 1] = chip, chip
    end
    for i, r in ipairs(Kit.RANGES) do
        local chip = Kit.Chip(page, r.text, function() change("days", r.days) end, r.tip, "ledger page range")
        chip.days, chip.before = r.days, i == 1 and 12 or nil
        V.ranges[i], V.chips[#V.chips + 1] = chip, chip
    end
    V.char = Kit.Chip(page, "", function(self)
        Kit.CharMenu(self, self.list, state.char, function(key) change("char", key) end)
    end, "Click to pick a character.", "ledger page character")
    V.source = Kit.Chip(page, "", function() change("source", nil) end, "Click to show every source again.", "ledger page source")
    V.char.before, V.source.before = 12, 12
    V.chips[#V.chips + 1] = V.char
    V.chips[#V.chips + 1] = V.source

    V.chart = Charts.Bars(page, { height = CHART_H, empty = "No gold in or out in this range yet.",
        up = { role = "GOOD", label = "Earned" }, down = { role = "BAD", label = "Spent" } })
    V.chart:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -TOP)
    V.chart:SetPoint("TOPRIGHT", page, "TOPRIGHT", -(SIDE_W + 2 * EDGE), -TOP)
    V.per = newText(page, "small", "RIGHT")
    V.per:SetPoint("TOPRIGHT", V.chart, "TOPRIGHT", 0, 0)

    local side = CreateFrame("Frame", nil, page)
    side:SetWidth(SIDE_W)
    side:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -TOP)
    side:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -EDGE, FOOT)
    V.stack = D.Stack(side, { top = 0, bottom = 0, side = 0 })

    V.foot = D.Footer(page)
    V.entries = hoverText(page)
    V.entries:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", EDGE, 12)
    V.entries.tip = "The newest " .. Data.LEDGER_RING .. " entries of each character are kept. The bars and the totals count everything."
    V.balance = hoverText(page, "Does it add up?")
    V.balance:SetPoint("LEFT", V.entries, "RIGHT", 20, 0)

    ns.HookScript(page, "OnHide", function()
        if copy then copy:Hide() end
    end, "ledger page hidden")
end

Window.AddPage("ledger", {
    build = build,
    fill = function(_, arg)
        if type(arg) == "table" then
            state.char = arg.char
            state.source = arg.source
            state.view = not arg.source and (arg.view == "in" or arg.view == "out") and arg.view or "all"
            if arg.days then state.days = arg.days end
        end
        paint()
    end,
    signals = { "LedgerChanged", "SettingsChanged" },
})
