-- EmberSoul Coffers: the Ledger page of the Coffers window (GPL-3.0, see Core.lua).
--
-- The page around the ledger's views (List, Graph, Days, Items, Characters): the
-- title with the totals and how they compare with before, the buttons for the views,
-- the chips for what is counted, and the bottom line. Each view is a file of its own.
-- What the player picked is kept here and lasts for the session; only the smallest
-- amount and the grouping are saved, as options.
--
-- Window.Open("ledger", { char, view = "all" | "in" | "out", source, zone, days, span, search, tab })
--     char nil: every character. source: a key of Ledger.SOURCES; zone: a zone's name.
--     days: 7, 14, 30 or 0 for all time; with neither days nor span the range stays as it
--     was. tab: which view, the List without one. Without arguments nothing changes.
--
--   LP.AddView(id, spec) -> bool   at file load. id: "list", "graph", "days", "items", "chars".
--       spec = { text, tip,
--           build = fn(host)      once, before the first fill
--           fill = fn(host, s)    each time it shows or something changed; s = LP.State()
--           leave = fn()          another view, another page, or the window closed
--           bottom = fn() -> buttons for the footer, as D.Footer takes them; tip may be a text
--           words = fn() -> text for the bottom left | nil, its tooltip (text or lines) | nil
--           signals = { "ArchiveChanged", ... }   fill again after these, besides LedgerChanged
--                                                 and SettingsChanged, which always do }
--       bottom and words are asked after each fill. host is the full width of the page and
--       reaches from under the chips to the footer: keep LP.EDGE free at both sides (D.Table
--       has that inside it). An error in build or fill turns off that view and no other.
--   LP.State() -> s   the live table: read it, change it with LP.Set.
--       { view, char | nil, days (0 = all time), span = { from, to, text } | nil, show = "all" |
--         "in" | "out", only = { source = key } | { zone = name } | nil, search = "", least = 0, group }
--   LP.Set(changes)   merges them and fills the page again. false clears a field. show and only
--       replace each other, days replaces span. span.text may be left out; one written on a day
--       that is in the span becomes its dates once that day is over.
--   LP.Range()     what the Ledger functions take: { from, to } | a number of days | nil for all time
--   LP.Filter()    what the Ledger functions filter by
--   LP.Refresh()   fills it again if it is the shown page; lists stay where they were scrolled
--   LP.EmptyText() -> why nothing passes the range and the filter
--   LP.EDGE        px kept free at each side
--
--   LP.Kit, with everything of Window.Kit as well:
--     Row(host, chips, x, y) -> x    the shown chips side by side, from (x, y) down the host's
--         top left corner. A chip's .before is more room in front of it. -> where the last ends
--     Chips(host, { { id, text, tip }, ... }, onPick(id), where) -> r     r.chips, r.Pick(id | nil)
--         lights one, r.Lay(x, y) -> x sizes and places them, r.Show(on)
--     CrossChip(parent, onClick, tip, where) -> chip      chip.Put(text, most) writes it with an x
--         behind it, which stays when the text is cut to most px
--     Wide(text, size) -> px it takes at the player's text size. size: "small" | "body" | ...
--     MoneyWide(copper, size, opts) -> px for any amount up to this one
--     Least(cols, { [id] = px })     the least width of columns, for before table:SetRows
--     Lay(b, cols, ids)              puts the texts b[id] of a row in its columns, hides the others
--     Amount(fs, copper, opts)       writes it, green for in and red for out. opts: D.Money's
--     Who(fs, char)                  a name in its class color. char: one of Kit.Chars()
--     Count(n) -> "3,400"
--     DayText(from, to) -> "Today", "Dec 20", "Dec 14 to Dec 20"
--     Hover(parent, title) -> f      a line of small text with a tooltip. f.Put(text, role) sizes
--         it; f.title, f.tip (text, lines, or fn() -> lines)

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Window = ns.API, ns.D, ns.Data, ns.Ledger, ns.Window
local LP = ns.LedgerPage
local Kit = setmetatable({}, { __index = Window.Kit })
LP.Kit = Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = 16
local CHIPS_Y = 60
local TOP, FOOT = 94, 52       -- above and below a view
local VIEWS_Y = 9              -- the view buttons, level with the title
local CHAR_W, CHAR_LEAST = 170, 110
local GROUP = 12               -- more room in front of a group of chips
local NEXT = 20                -- between the texts at the bottom
local TICK = 60                -- seconds between two looks at the gold per hour
local SEP = "  \194\183  "
local ROOM = 1.08              -- the game draws a text a little wider than it measures
local CROSS = "  \195\151"

local ORDER = { "list", "graph", "days", "items", "chars" }
local SHOW = {
    { id = "all", text = "Everything" },
    { id = "in", text = "Earned", tip = "Only gold that came in." },
    { id = "out", text = "Spent", tip = "Only gold that went out." },
}
local isShow = { all = true, ["in"] = true, out = true }
local THEIRS = "DaylightUI's own ledger counts only mail and auctions, so its totals differ."

LP.EDGE = EDGE

local state = { view = "list", char = nil, days = 14, span = nil, show = "all", only = nil, search = "", least = 0, group = true }
local views = {}               -- id -> what AddView was given, with id, part, host, built
local on                       -- the view on screen
local missed = false           -- the page went out of sight, or something changed while it was
local V = {}
local paint

local function guard(fn, where) return ns.Guard(fn, "ledger page " .. where) end

local function number(v) return not ns.IsSecret(v) and type(v) == "number" and v == v end

---------------------------------------------------------------------------
-- What is picked
---------------------------------------------------------------------------

function LP.State()
    state.group = ns.Opt("ledger.group") ~= false
    state.least = math.max(0, tonumber(ns.Opt("ledger.least")) or 0)
    local span, today = state.span, Data.Day()
    if span and span.day ~= today then
        -- "Today" and "December so far" are over
        if span.to >= span.day then span.text = Kit.DayText(span.from, span.to) end
        span.day = today
    end
    return state
end

function LP.Range()
    if state.span then return { from = state.span.from, to = state.span.to } end
    return Kit.Days(state.days)
end

function LP.Filter()
    local only = state.only
    if only then return only.source or { zone = only.zone } end
    return state.show
end

-- A span with a text, or nil when it isn't one.
local function goodSpan(span)
    if type(span) ~= "table" or not number(span.from) or not number(span.to) then return nil end
    local from, to = math.min(span.from, span.to), math.max(span.from, span.to)
    local text = type(span.text) == "string" and span.text ~= "" and span.text or Kit.DayText(from, to)
    return { from = from, to = to, text = text, day = Data.Day() }   -- day: when the text was written
end

local function goodOnly(only)
    if type(only) ~= "table" then return nil end
    if type(only.source) == "string" then return { source = only.source } end
    if type(only.zone) == "string" then return { zone = only.zone } end
end

-- Takes over what the changes name. The rest stays.
local function merge(c)
    if views[c.view] then state.view = c.view end
    if c.char ~= nil then state.char = c.char or nil end
    if c.days ~= nil then
        state.days = number(c.days) and c.days > 0 and math.floor(c.days) or 0
        state.span = nil
    end
    if c.span ~= nil then state.span = goodSpan(c.span) end
    if c.show ~= nil then
        state.show = isShow[c.show] and c.show or "all"
        state.only = nil
    end
    if c.only ~= nil then
        state.only = goodOnly(c.only)
        if state.only then state.show = "all" end
    end
    if c.search ~= nil then state.search = type(c.search) == "string" and c.search or "" end
    if c.group ~= nil then ns.SetOpt("ledger.group", c.group and true or false) end
    if c.least ~= nil then ns.SetOpt("ledger.least", number(c.least) and math.max(0, math.floor(c.least)) or 0) end
end

function LP.Set(changes)
    if type(changes) ~= "table" then return end
    merge(changes)
    if V.page and V.page:IsVisible() then paint() end
end

function LP.Refresh() Window.Refresh("ledger") end

-- What Window.Open was given.
local function takeArgs(arg)
    merge({
        view = views[arg.tab] and arg.tab or "list",
        char = arg.char or false,
        days = number(arg.days) and arg.days or nil,
        span = arg.span,
        show = isShow[arg.view] and arg.view or "all",
        only = goodOnly(arg),
        search = arg.search or "",
    })
end

---------------------------------------------------------------------------
-- Pieces the views share
---------------------------------------------------------------------------

function Kit.Row(host, chips, x, y)
    local first = true
    for _, chip in ipairs(chips) do
        if chip:IsShown() then
            x = x + (first and 0 or 6 + (chip.before or 0))
            chip:ClearAllPoints()
            chip:SetPoint("TOPLEFT", host, "TOPLEFT", x, -y)
            x = x + chip:GetWidth()
            first = false
        end
    end
    return x
end

function Kit.Chips(host, list, onPick, where)
    local r = { chips = {} }
    for i, def in ipairs(list) do
        local chip = Kit.Chip(host, def.text, function() onPick(def.id) end, def.tip, where)
        chip.id = def.id
        r.chips[i] = chip
    end
    function r.Pick(id)
        for _, chip in ipairs(r.chips) do chip.SetOn(chip.id == id) end
    end
    function r.Lay(x, y)
        for _, chip in ipairs(r.chips) do chip.FitWidth() end   -- the player's text size may have changed
        return Kit.Row(host, r.chips, x, y)
    end
    function r.Show(shown)
        for _, chip in ipairs(r.chips) do chip:SetShown(shown and true or false) end
    end
    return r
end

-- The text without its last letter, which may be several bytes long.
local function shorter(text)
    return (text:gsub("[^\128-\191][\128-\191]*$", ""))
end

function Kit.CrossChip(parent, onClick, tip, where)
    local chip = Kit.Chip(parent, "", onClick, tip, where)
    function chip.Put(text, most)
        chip.text:SetWidth(0)
        chip.text:SetWordWrap(false)
        chip.text:SetText(text .. CROSS)
        chip.FitWidth()
        while most and chip:GetWidth() > most and text ~= "" do
            text = shorter(text)
            chip.text:SetText(text:gsub("%s+$", "") .. "..." .. CROSS)
            chip.FitWidth()
        end
    end
    return chip
end

function Kit.Wide(text, size)
    size = size or "small"
    local ruler = V.rulers[size]
    if not ruler then
        ruler = newText(V.page, size)   -- only to measure with
        ruler:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, 0)
        ruler:SetAlpha(0)
        V.rulers[size] = ruler
    end
    ruler:SetText(text)
    local w = math.ceil(ruler:GetUnboundedStringWidth() * ROOM)
    ruler:SetText("")
    return w
end

function Kit.MoneyWide(copper, size, opts)
    -- no amount up to this one is wider than one of only eights
    local most = tonumber((string.format("%.0f", math.abs(copper)):gsub("%d", "8")))
    return Kit.Wide(D.Right(D.Money(most, { sign = opts and opts.sign, pad = opts and opts.pad, color = false })), size)
end

function Kit.Least(cols, least)
    for _, col in ipairs(cols) do col.min = least[col.id] end
end

function Kit.Lay(b, cols, ids)
    for _, id in ipairs(ids) do
        local col = cols[id]
        b[id]:SetShown(col ~= nil)
        if col then
            b[id]:ClearAllPoints()
            b[id]:SetPoint("LEFT", b, "LEFT", col.x, 0)
            b[id]:SetWidth(col.w)
        end
    end
end

function Kit.Amount(fs, copper, opts)
    fs:SetText(D.Money(copper, { sign = opts and opts.sign, pad = opts and opts.pad, color = false }))
    ink(fs, copper > 0 and "GOOD" or copper < 0 and "BAD" or "LABEL")
end

function Kit.Who(fs, char)
    fs:SetText(char and char.label or "?")
    if char and char.class then
        fs:SetTextColor(API.ClassColor(char.class))
    else
        ink(fs, "TEXT")
    end
end

function Kit.Count(n)
    local text, more = string.format("%.0f", n), nil
    repeat
        text, more = text:gsub("^(%-?%d+)(%d%d%d)", "%1,%2")
    until more == 0
    return text
end

-- day * 86400 is that date at 0:00 in UTC, whatever the player's clock says.
local function dayWords(day)
    local t = day * 86400
    local text = date("!%b ", t) .. tonumber((date("!%d", t)))
    if Data.Day() - day > 330 then text = text .. ", " .. date("!%Y", t) end
    return text
end

function Kit.DayText(from, to)
    to = to or from
    if from ~= to then return dayWords(from) .. " to " .. dayWords(to) end
    return from == Data.Day() and "Today" or dayWords(from)
end

function Kit.Hover(parent, title)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(28)
    f:EnableMouse(true)
    f.title = title
    f.text = newText(f, "small")
    f.text:SetPoint("LEFT", f, "LEFT", 0, 0)
    f:SetScript("OnEnter", guard(function(self)
        local tip = self.tip
        if type(tip) == "function" then tip = tip() end
        if tip then Kit.Tip(self, self.title or self.text:GetText(), tip) end
    end, "tooltip"))
    f:SetScript("OnLeave", guard(Kit.HideTip, "tooltip"))
    function f.Put(text, role)
        f.text:SetText(text)
        ink(f.text, role or "LABEL")
        f:SetWidth(math.max(1, math.ceil(f.text:GetUnboundedStringWidth()) + 2))
    end
    return f
end

---------------------------------------------------------------------------
-- The line under the title
---------------------------------------------------------------------------

local function rangeWords()
    if state.span then return state.span.text end
    local text = Kit.Range(state.days)
    return text:sub(1, 1):upper() .. text:sub(2)
end

-- "the 7 days before", or nil without a range
local function beforeWords()
    local n = state.span and state.span.to - state.span.from + 1 or state.days
    if n <= 0 then return nil end
    return n == 1 and "the day before" or "the " .. n .. " days before"
end

-- The number the line ends with, which is the one compared.
local function mainOf(t)
    return state.show == "in" and t.inn or state.show == "out" and t.out or t.net
end

local function metaText(t, before, money)
    local out = { rangeWords() }
    if state.show ~= "out" then out[#out + 1] = "earned " .. money(t.inn) end
    if state.show ~= "in" then out[#out + 1] = "spent " .. money(t.out) end
    if state.show == "all" then out[#out + 1] = "net " .. money(t.net, true) end
    if before then
        local more = mainOf(t) - mainOf(before)
        out[#out + 1] = more == 0 and "the same as " .. beforeWords()
            or (more > 0 and "up " or "down ") .. money(math.abs(more)) .. " from " .. beforeWords()
    end
    return table.concat(out, SEP)
end

local function metaTip(t, before, noZones)
    local lines = {}
    local function add(x)
        if state.show ~= "out" then lines[#lines + 1] = { "Earned", D.Money(x.inn) } end
        if state.show ~= "in" then lines[#lines + 1] = { "Spent", D.Money(x.out) } end
        if state.show == "all" then lines[#lines + 1] = { "Net", D.Money(x.net, { sign = true }) } end
    end
    add(t)
    local words = beforeWords()
    if words then lines[#lines + 1] = " " end
    if before then
        lines[#lines + 1] = words:sub(1, 1):upper() .. words:sub(2) .. ":"
        add(before)
    elseif noZones then
        lines[#lines + 1] = "Nothing to compare with: zones weren't recorded yet on some of these days or " .. words .. "."
    elseif words then
        lines[#lines + 1] = "Nothing to compare with: the ledger doesn't cover " .. words .. " yet."
    end
    return lines
end

-- Whether zones were recorded on all of these days. A ledger that is older than its zones
-- has gold without one up to the first day with one; that would compare as gains and losses.
local function zonesCover(from, to)
    for _, c in ipairs(state.char and { { charKey = state.char } } or Kit.Chars()) do
        local l = (Data.db.chars[c.charKey] or {}).ledger
        local first = to
        for day in pairs(type(l) == "table" and type(l.zones) == "table" and l.zones or {}) do
            if number(day) then first = math.min(first, day) end
        end
        if first >= from then
            for source in pairs(Ledger.Totals(c.charKey, { from = from, to = first }, { zone = "" }).bySource) do
                if source ~= "notSeen" then return false end   -- that one never has a zone
            end
        end
    end
    return true
end

local function paintMeta()
    local range, filter = LP.Range(), LP.Filter()
    local t = Ledger.Totals(state.char, range, filter)
    local before = range and Ledger.Before(state.char, range, filter) or nil
    local noZones = before and state.only and state.only.zone and not zonesCover(before.from, select(2, Ledger.Span(range)))
    if noZones then before = nil end
    local room = Kit.Size(V.page) - 2 * EDGE
    local text
    for _, try in ipairs({
        { before, function(copper, sign) return D.Money(copper, { sign = sign }) end },
        { before, Kit.Short },
        { nil, Kit.Short },
    }) do
        text = metaText(t, try[1], try[2])
        if Kit.Wide(text) <= room then break end
    end
    V.meta.Put(text)
    V.meta.title, V.meta.tip = rangeWords(), metaTip(t, before, noZones)
end

---------------------------------------------------------------------------
-- Chips
---------------------------------------------------------------------------

local function paintViews()
    local x = Kit.Size(V.page) - EDGE
    for i = #V.views, 1, -1 do
        local chip = V.views[i]
        chip.FitWidth()
        chip.SetOn(chip.id == on.id)
        x = x - chip:GetWidth()
        chip:ClearAllPoints()
        chip:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -VIEWS_Y)
        x = x - 6
    end
end

local function rangeMenu(owner)
    local keys, words = {}, {}
    for i, r in ipairs(Kit.RANGES) do
        keys[i], words[r.days] = r.days, r.days > 0 and "Last " .. r.text or "All time"
    end
    API.Menu(owner, keys, words, not state.span and state.days or nil, guard(function(days) LP.Set({ days = days }) end, "range menu"), 120)
end

local function onlyWords()
    local only = state.only
    if only.source then return Kit.Source(only.source), Ledger.SourceLabel(only.source) end
    local zone = only.zone ~= "" and only.zone or "Not recorded"
    return zone, zone
end

-- Everything on one row. What doesn't fit: the ranges become one chip with a menu, then
-- the names on the last chips are cut; their tooltips have them whole.
local function paintChips(chars)
    local span, only = state.span, state.only
    V.show.Pick(not only and state.show or nil)
    for _, chip in ipairs(V.show.chips) do chip.FitWidth() end
    local rangeText = "Range"
    for _, chip in ipairs(V.ranges.chips) do
        chip.FitWidth()
        chip:Show()
        if chip.id == state.days and not span then rangeText = chip.text:GetText() end
    end
    V.ranges.Pick(not span and state.days or nil)
    V.range:Hide()

    V.span:SetShown(span ~= nil)
    if span then
        V.span.Put(span.text)
        V.span.SetOn(true)
        V.span.tipTitle = span.text
    end

    V.char:SetShown(#chars > 0)
    V.char.tip = Kit.OnlyOne(chars) or "Click to pick a character."
    local label = "All characters"
    for _, c in ipairs(chars) do
        if c.charKey == state.char then label = c.label end
    end
    Kit.Fit(V.char, label, CHAR_W)
    V.char.list, V.char.tipTitle = chars, label
    V.char.SetOn(state.char ~= nil)

    V.only:SetShown(only ~= nil)
    local short, whole
    if only then
        short, whole = onlyWords()
        V.only.Put("Only: " .. short)
        V.only.SetOn(true)
        V.only.tipTitle = "Only " .. whole
        V.only.tip = only.source and "Click to show every source again." or "Click to show every zone again."
    end

    local function over() return Kit.Row(V.page, V.chips, EDGE, CHIPS_Y) - (Kit.Size(V.page) - EDGE) end
    if over() <= 0 then return end
    V.ranges.Show(false)
    V.range:Show()
    Kit.Fit(V.range, rangeText, 200)
    V.range.SetOn(not span)
    if over() <= 0 then return end
    if only then V.only.Put("Only: " .. short, math.max(CHAR_LEAST, V.only:GetWidth() - over())) end
    if over() > 0 then Kit.Fit(V.char, label, math.max(CHAR_LEAST, V.char:GetWidth() - over())) end
    if span and over() > 0 then V.span.Put(span.text, math.max(CHAR_LEAST, V.span:GetWidth() - over())) end
    over()
end

---------------------------------------------------------------------------
-- The bottom line
---------------------------------------------------------------------------

-- Whether the entries add up to the gold you really have -> text, role, tooltip lines | nil
local function balance(chars)
    if ns.Opt("ledger.on") == false then return "Gold tracking is off", "WARN", { Kit.TRACKING_OFF } end
    local off, checked, diff = {}, 0, nil
    for _, c in ipairs(chars) do
        if not state.char or c.charKey == state.char then
            local b = Ledger.Balance(c.charKey)
            if b then
                checked = checked + 1
                if not b.ok then
                    diff = b.diff
                    off[#off + 1] = { c.label, D.Money(math.abs(b.diff)) .. (b.diff > 0 and " more than recorded" or " less than recorded") }
                end
            end
        end
    end
    if checked == 0 then return nil end
    local n = #off
    if n == 0 then
        return "Balanced", "GOOD", { "Your gold matches what you started with plus everything recorded since.", THEIRS }
    end
    off[#off + 1] = "Gold that changes while Coffers isn't running is recorded as \"Not seen\" at that character's next login."
    off[#off + 1] = THEIRS
    if n == 1 then return "Off by " .. D.Money(math.abs(diff), { color = false }), "WARN", off end
    return n .. " characters are off", "WARN", off
end

local function sessionTip()
    local x = Ledger.Session()
    if not x then return nil end
    local lines = {
        { "Since", ns.Maths.When(x.t) },
        { "Earned", D.Money(x.inn) },
        { "Spent", D.Money(x.out) },
        { "Net", D.Money(x.net, { sign = true }) },
    }
    if x.perHour then
        lines[#lines + 1] = { "Net an hour", D.Money(x.perHour) }
    else
        lines[#lines + 1] = "The gold an hour shows after 5 minutes."
    end
    lines[#lines + 1] = "Only the character you are on. A /reload carries on, a new login starts again."
    lines[#lines + 1] = "Gold that changed while Coffers wasn't running isn't counted."
    return lines
end

-- As much of it as there is room for: shorter amounts first, then without the hour.
local function paintSession()
    local x = Ledger.Session()
    local at = EDGE
    for _, f in ipairs({ V.words, V.balance }) do
        if f:IsShown() then
            f:ClearAllPoints()
            f:SetPoint("BOTTOMLEFT", V.page, "BOTTOMLEFT", at, 12)
            at = at + f:GetWidth() + NEXT
        end
    end
    local room = Kit.Size(V.page) - EDGE - V.buttonsWide - NEXT - at
    local text
    if x then
        local function words(money, hour)
            if x.inn == 0 and x.out == 0 then return "This session: nothing yet" end
            return "This session " .. money(x.net, true) .. (hour and x.perHour and ", " .. money(x.perHour) .. " an hour" or "")
        end
        for _, try in ipairs({ words(function(copper, sign) return D.Money(copper, { sign = sign }) end, true),
                words(Kit.Short, true), words(Kit.Short, false) }) do
            if Kit.Wide(try) <= room then
                text = try
                break
            end
        end
    end
    V.session:SetShown(text ~= nil)
    if not text then return end
    V.session.Put(text)
    V.session:ClearAllPoints()
    V.session:SetPoint("BOTTOMLEFT", V.page, "BOTTOMLEFT", at, 12)
end

-- The gold per hour falls while nothing happens.
local ticking = false
local function tick()
    if ticking then return end
    ticking = true
    ns.After(TICK, function()
        ticking = false
        if not V.page:IsVisible() then return end
        paintSession()
        tick()
    end, "ledger page session")
end

local function lineTip(text)
    return function()
        local c = API.Colors().TEXT
        GameTooltip:AddLine(text, c[1], c[2], c[3], true)
    end
end

-- What the view on screen answers, or nothing when it has no such function or is off.
local function ask(name)
    if on.part.off or type(on[name]) ~= "function" then return nil end
    return ns.Call(on[name], "ledger " .. on.id .. " " .. name)
end

local function paintBottom(chars)
    local words, tip
    if not on.part.off and on.words then words, tip = ns.Call(on.words, "ledger " .. on.id .. " words") end
    V.words:SetShown(type(words) == "string" and words ~= "")
    if V.words:IsShown() then
        V.words.Put(words)
        V.words.tip = tip
    end
    local text, role, lines = balance(chars)
    V.balance:SetShown(text ~= nil)
    if text then
        V.balance.Put(text, role)
        V.balance.tip = lines
    end

    local buttons = ask("bottom") or {}
    V.buttonsWide = 0
    for _, b in ipairs(buttons) do
        if type(b.tip) == "string" then b.tip = lineTip(b.tip) end
        if b.onClick then b.onClick = guard(b.onClick, "button") end
        -- no narrower than the footer makes them
        V.buttonsWide = V.buttonsWide + math.max(120, Kit.Wide(b.text or "", "body") + 40) + 8
    end
    V.foot:Set(buttons)
    paintSession()
    tick()
end

---------------------------------------------------------------------------
-- The views
---------------------------------------------------------------------------

function LP.AddView(id, spec)
    local known = false
    for _, x in ipairs(ORDER) do known = known or x == id end
    if not known or views[id] or type(spec) ~= "table" then return false end
    local view = { id = id, part = ns.Part("ledger." .. id, "The Ledger's " .. tostring(spec.text) .. " view") }
    for k, v in pairs(spec) do view[k] = v end
    views[id] = view
    for _, signal in ipairs(spec.signals or {}) do
        ns.Listen(signal, function()
            if state.view ~= id then return end
            if on ~= view or not V.page:IsVisible() then
                missed = true
                return
            end
            ns.Debounce("ledger.view", 0.3, function()
                if on == view then LP.Refresh() end
            end, "ledger view refill")
        end, "ledger view refill")
    end
    return true
end

local function leave()
    local view = on
    on = nil
    if view and view.leave and view.built and not view.part.off then
        ns.Call(view.leave, "ledger " .. view.id .. " leave")
    end
end

-- The view's frame, and its text once it is off.
local function hostOf(view)
    if view.host then return view.host end
    local host = CreateFrame("Frame", nil, V.page)
    host:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, -TOP)
    host:SetPoint("BOTTOMRIGHT", V.page, "BOTTOMRIGHT", 0, FOOT)
    host.win = V.page.win          -- DaylightUI's lists ask their parent for its window
    view.host = host
    view.note = API.Text(V.page, "body", "CENTER")
    view.note:SetPoint("LEFT", host, "LEFT", 60, 0)
    view.note:SetPoint("RIGHT", host, "RIGHT", -60, 0)
    view.note:SetWordWrap(true)
    view.note:SetText("This view had an error and is off until you /reload. The others still work.")
    view.note:Hide()
    return host
end

local function paintView()
    for _, id in ipairs(ORDER) do
        if views[state.view] then break end
        state.view = id
    end
    local view = views[state.view]
    if on ~= view then
        leave()
        on = view
    end
    for _, other in pairs(views) do
        if other ~= view and other.host then
            other.host:Hide()
            other.note:Hide()
        end
    end
    local host = hostOf(view)
    if not view.part.off then
        host:Show()
        if not view.built then
            view.built = true
            if view.build then view.part.Guard(view.build, "ledger " .. view.id .. " build")(host) end
        end
        if view.fill then view.part.Guard(view.fill, "ledger " .. view.id)(host, LP.State()) end
    end
    host:SetShown(not view.part.off)
    view.note:SetShown(view.part.off)
    ink(view.note, "LABEL")
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

function LP.EmptyText()
    local all = Ledger.Totals(state.char, nil)
    if all.inn == 0 and all.out == 0 then
        if ns.Opt("ledger.on") == false then return Kit.TRACKING_OFF end
        return "No entries yet. Gold you loot, earn or spend shows here from now on."
    end
    local when = state.span and " on these days" or state.days > 0 and " in this range" or ""
    if state.only then
        local what = state.only.source and "source" or "zone"
        return "No entries from this " .. what .. when .. ". Click the chip above to show every " .. what .. "."
    end
    if state.span then return "No entries on these days. Click the chip with the date to go back." end
    if state.days > 0 then
        return "No entries in this range. Try All" .. (state.show ~= "all" and ", or Everything." or ".")
    end
    return "No entries of this kind yet. Try Everything."
end

paint = function()
    if V.broken then return end
    missed = false
    local chars = Kit.Chars()
    state.char = Kit.Known(state.char, chars)
    LP.State()
    ink(V.title, "TITLE")
    paintMeta()
    paintChips(chars)
    paintView()
    paintViews()
    paintBottom(chars)
end

local function build(page)
    V.page, V.rulers = page, {}
    V.title = newText(page, "head")
    V.title:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
    V.title:SetText("Ledger")
    if not (D.Has("stack") and D.Has("table") and D.Has("footer")) then
        V.broken = true
        ink(V.title, "TITLE")
        local sorry = newText(page, "small")
        sorry:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -36)
        sorry:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -36)
        sorry:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        return
    end
    V.meta = Kit.Hover(page)
    V.meta:SetHeight(20)
    V.meta:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -34)

    V.views = {}
    for _, id in ipairs(ORDER) do
        local view = views[id]
        if view then
            local chip = Kit.Chip(page, view.text, function() LP.Set({ view = id }) end, view.tip, "ledger page views")
            chip.id = id
            V.views[#V.views + 1] = chip
        end
    end

    V.show = Kit.Chips(page, SHOW, function(id) LP.Set({ show = id }) end, "ledger page chips")
    local ranges = {}
    for i, r in ipairs(Kit.RANGES) do ranges[i] = { id = r.days, text = r.text, tip = r.tip } end
    V.ranges = Kit.Chips(page, ranges, function(days) LP.Set({ days = days }) end, "ledger page chips")
    V.range = Kit.Chip(page, "", rangeMenu, "Click to pick a range.", "ledger page chips")
    V.span = Kit.CrossChip(page, function() LP.Set({ span = false }) end, "Click to go back to the range from before.", "ledger page chips")
    V.char = Kit.Chip(page, "", function(self)
        Kit.CharMenu(self, self.list, state.char, function(key) LP.Set({ char = key or false }) end)
    end, "Click to pick a character.", "ledger page chips")
    V.only = Kit.CrossChip(page, function() LP.Set({ only = false }) end, nil, "ledger page chips")
    V.chips = {}
    for _, group in ipairs({ V.show.chips, V.ranges.chips, { V.range }, { V.span }, { V.char }, { V.only } }) do
        for i, chip in ipairs(group) do
            chip.before = i == 1 and GROUP or nil
            V.chips[#V.chips + 1] = chip
        end
    end

    V.foot, V.buttonsWide = D.Footer(page), 0
    V.words = Kit.Hover(page)
    V.balance = Kit.Hover(page, "Does it add up?")
    V.session = Kit.Hover(page, "This session")
    V.session.tip = sessionTip

    ns.HookScript(page, "OnHide", function()
        missed = true
        leave()
    end, "ledger page hidden")
    -- Back in sight without a fill: the game's interface was hidden and is shown again.
    -- A page that opens is filled by then.
    ns.HookScript(page, "OnShow", function()
        ns.After(0, function()
            if missed and page:IsVisible() then LP.Refresh() end
        end, "ledger page shown")
    end, "ledger page shown")
end

Window.AddPage("ledger", {
    build = build,
    fill = function(_, arg)
        if type(arg) == "table" then takeArgs(arg) end
        paint()
    end,
    signals = { "LedgerChanged", "SettingsChanged" },
})

ns.Listen("WindowClosed", function() Ledger.DropLoaded() end, "ledger page closed")
