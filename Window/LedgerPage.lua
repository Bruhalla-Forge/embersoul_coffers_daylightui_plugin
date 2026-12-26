-- EmberSoul Coffers: the Ledger page of the Coffers window (GPL-3.0, see Core.lua).
--
-- The page around the ledger's views (List, Graph, Days, Items, Characters): the views as
-- text tabs, the range and the character it shares with the Overview, the answer in one
-- line, the names of what is picked with an x on each, and the line at the bottom. Each
-- view is a file of its own and gives its own dropdowns for the second row.
-- The range, the last view, day/week/month, the smallest amount and the grouping are saved
-- as settings. The character, the search and what is picked last until you log out.
--
-- Window.Open("ledger", { char, view = "all" | "in" | "out", source, zone, days, span, search, tab })
--     char: a charKey, or false for every character; without one it stays as it is.
--     source: a key of Ledger.SOURCES; zone: a zone's name. days: how many up to today, 0 for
--     all time; span: just these days. Without either the range stays as it is. tab: which
--     view, the List without one. Without arguments nothing changes.
--
--   LP.VERSION = 4
--   LP.AddView(id, spec) -> bool   at file load. id: "list", "graph", "days", "items", "chars".
--       spec = { text, tip,
--           build = fn(host)      once, before the first fill
--           controls = fn(host) -> a, b    once, after build: up to two dropdowns (Kit.Pick) for
--                                 the second row, under the range and the character. A single one
--                                 stands at the right. The page places them and calls their Paint.
--           fill = fn(host, s)    each time it shows or something changed; s = LP.State()
--           leave = fn()          another view, another page, or the window closed
--           extra = px            keeps this much more free above host, for a row of its own
--           filter = false        what was earned or spent, a source and a zone don't count here:
--                                 LP.Filter() is "all" then, and nothing of them shows.
--                                 "only": a source or zone counts, earned or spent doesn't. A
--                                 function: asked each time
--           days = true           a picked day counts here. Else the view has the whole range
--           tags = true           the view places the names of what is picked itself, with LP.Tags.
--                                 Else they stand above host, which then begins lower
--           sum = fn() -> { inn, out, net } | nil     what the answer says instead of the totals
--           words = fn() -> text for the bottom left | nil, its tooltip | nil, a shorter text | nil
--           more = fn() -> { text, onClick, tip, off } | nil     a blue link right behind it
--           hint = text | fn() -> text     quiet words at the end, left out without the room
--           session = true        this session's gold stands in the bottom line
--           bottom = fn() -> { { text, onClick, tip, off }, ... }     blue links at the bottom right
--           signals = { "ArchiveChanged", ... }   fill again after these, besides LedgerChanged
--                                                 and SettingsChanged, which always do }
--       All but text are optional; words and the ones after it are asked after each fill. host is
--       the full width of the page, from under the answer to above the bottom line: keep LP.EDGE
--       free at both sides (D.Table has that inside it). An error in build, controls or fill
--       turns off that view and no other.
--   LP.State() -> s   the live table: read it, change it with LP.Set.
--       { view, char | nil, days (0 = all time), span = { from, to, text } | nil, show = "all" |
--         "in" | "out", only = { source = key } | { zone = name } | nil, search = "", least = 0,
--         group, by = "day" | "week" | "month", kind = "flow" | "gold" (the Graph's) }
--   LP.Set(changes)   merges them and fills the page again. false clears a field. show and only
--       replace each other. days lets go of span. A span may do without a text; "Today" and
--       "December so far" become their dates once that day is over.
--   LP.Range()     what the Ledger functions take, for the view on screen: { from, to } | a number
--                  of days | nil for all time
--   LP.Whole()     the same without the picked day: what the dropdown says, longer when the
--                  picked day lies outside of it
--   LP.Filter()    what the Ledger functions filter by, for the view on screen
--   LP.Refresh()   fills it again if it is the shown page; lists stay where they were scrolled
--   LP.EmptyText() -> why nothing passes the range and the filter
--   LP.Tags(y) -> px   puts the names of what is picked at y px in host; how much height they
--                  take, 0 without any
--   LP.ShowPick(host, gold) -> b   the dropdown "Earned and spent", shared by List, Graph and Days.
--                  gold: with "Gold over time"
--   LP.ByPick(host) -> b           the dropdown "By day", shared by Graph and Days
--   LP.EDGE        px kept free at each side. LP.RIGHT: the width of the List's right column,
--                  LP.BETWEEN: the room left of it
--
--   LP.Units, days as one line or bar of the Graph and Days views:
--     Get() -> "day" | "week" | "month"
--     Text(from, to) -> "Today", "Dec 20", "Dec 14 to Dec 20", "November 2026", "December so far"
--     Name(from, to) -> the same, a single day with its weekday: "Sun Dec 20"
--     Open(from, to)    the List with only these days picked, all of their entries
--
--   LP.Kit: everything of ns.Kit, and what the views add for each other.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Window = ns.API, ns.D, ns.Data, ns.Ledger, ns.Window
local LP = ns.LedgerPage
local Kit = setmetatable({}, { __index = ns.Kit })
LP.Kit = Kit
local ink, newText = Kit.Ink, Kit.Text

LP.VERSION = 4
LP.EDGE, LP.BETWEEN, LP.RIGHT = Kit.EDGE, 24, 2 * Kit.SLOT + Kit.GAP

local EDGE = Kit.EDGE
local TABS_Y, TAB_GAP = 10, 16
local ANSWER_Y = 58            -- the middle of the answer, level with the second row of dropdowns
local TOP, FOOT = 78, 44       -- above and below a view
local TAGS_Y, TAGS_H = 82, 30  -- the names of what is picked, where the page places them
local TAG_MOST, TAG_LEAST = 240, 90
local WORDS_Y = 26           -- the middle of the bottom line
local DOT = 9                  -- beside the dots of the bottom line
local TICK = 60                -- seconds between two looks at the gold per hour
local SEP = "  \194\183  "

local ORDER = { "list", "graph", "days", "items", "chars" }
local isShow = { all = true, ["in"] = true, out = true }
local isBy = { day = true, week = true, month = true }
local isKind = { flow = true, gold = true }
local THEIRS = "DaylightUI's own ledger counts only mail and auctions, so its totals differ."

local state = { view = "list", char = nil, days = 14, span = nil, show = "all", only = nil, search = "", least = 0, group = true,
                by = "day", kind = "flow" }
local views = {}               -- id -> what AddView was given, with id, part, host, built
local on                       -- the view on screen
local missed = false           -- the page went out of sight, or something changed while it was
local saving = false           -- a setting changes from here
local V = {}
local paint

local function guard(fn, where) return ns.Guard(fn, "ledger page " .. where) end

local function number(v) return not ns.IsSecret(v) and type(v) == "number" and v == v end

local function save(path, value)
    saving = true
    ns.SetOpt(path, value)
    saving = false
end

---------------------------------------------------------------------------
-- Days in words
---------------------------------------------------------------------------

local Units = {}
LP.Units = Units

function Units.Get() return state.by end

local function isFirst(day) return date("!*t", day * 86400).day == 1 end

-- "November 2026", "December so far", or nil when it isn't a month.
local function monthText(from, to)
    if not isFirst(from) then return nil end
    if isFirst(to + 1) then return (date("!%B %Y", from * 86400)) end
    if to == Data.Day() then return date("!%B", from * 86400) .. " so far" end
end

function Units.Text(from, to)
    return state.by == "month" and monthText(from, to) or Kit.DayText(from, to)
end

function Units.Name(from, to)
    local text = Units.Text(from, to)
    if from ~= to or from == Data.Day() then return text end
    return date("!%a ", from * 86400) .. text
end

function Units.Open(from, to)
    -- an old search would hide what was clicked for
    LP.Set({ view = "list", span = { from = from, to = to, text = Units.Name(from, to) }, search = "" })
end

---------------------------------------------------------------------------
-- What is picked
---------------------------------------------------------------------------

function LP.State()
    local view, by = ns.Opt("view.ledger"), ns.Opt("view.by")
    if views[view] then state.view = view end
    state.by = isBy[by] and by or "day"
    state.days, state.char = Kit.SharedDays(), Kit.SharedChar()
    state.group = ns.Opt("ledger.group") ~= false
    state.least = math.max(0, tonumber(ns.Opt("ledger.least")) or 0)
    local span, today = state.span, Data.Day()
    if span and span.day ~= today then
        -- "Today" and "December so far" are over
        if span.to >= span.day then span.text = Units.Name(span.from, span.to) end
        span.day = today
    end
    return state
end

local function shown() return on or views[state.view] end

-- Whether "show" (what was earned or spent) or "only" (a source or a zone) counts in the
-- view on screen.
local function filters(what)
    local view = shown()
    local f = view and view.filter
    if type(f) == "function" then f = ns.Call(f, "ledger " .. view.id .. " filter") end
    if type(f) == "string" then return f == what end
    return f ~= false
end

local function pickedDays()
    local view = shown()
    return view and view.days and state.span or nil
end

function LP.Range()
    local span = pickedDays()
    if span then return { from = span.from, to = span.to } end
    return Kit.Days(state.days)
end

function LP.Whole()
    local span, today = pickedDays(), Data.Day()
    if span and state.days > 0 and span.from <= today - state.days then return { from = span.from, to = math.max(today, span.to) } end
    return Kit.Days(state.days)
end

function LP.Filter()
    local only = filters("only") and state.only
    if only then return only.source or { zone = only.zone } end
    return filters("show") and state.show or "all"
end

-- A span with a text, or nil when it isn't one.
local function goodSpan(span)
    if type(span) ~= "table" or not number(span.from) or not number(span.to) then return nil end
    local from, to = math.min(span.from, span.to), math.max(span.from, span.to)
    local text = type(span.text) == "string" and span.text ~= "" and span.text or Units.Name(from, to)
    return { from = from, to = to, text = text, day = Data.Day() }   -- day: when the text was written
end

local function goodOnly(only)
    if type(only) ~= "table" then return nil end
    if type(only.source) == "string" then return { source = only.source } end
    if type(only.zone) == "string" then return { zone = only.zone } end
end

local function setDays(days)
    if not number(days) or days < 0 then return end
    days = math.floor(days)
    state.span = nil
    for _, r in ipairs(Kit.RANGES) do
        if r.days == days then
            saving = true
            Kit.SetSharedDays(days)
            saving = false
            return
        end
    end
    state.span = goodSpan({ from = Data.Day() - days + 1, to = Data.Day() })
end

-- Takes over what the changes name. The rest stays.
local function merge(c)
    if views[c.view] then
        state.view = c.view
        save("view.ledger", c.view)
    end
    if c.char ~= nil then Kit.SetSharedChar(c.char or nil) end
    if isBy[c.by] then
        state.by = c.by
        save("view.by", c.by)
    end
    if isKind[c.kind] then state.kind = c.kind end
    if c.days ~= nil then setDays(c.days or 0) end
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
    if c.group ~= nil then save("ledger.group", c.group and true or false) end
    if c.least ~= nil then save("ledger.least", number(c.least) and math.max(0, math.floor(c.least)) or 0) end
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
        char = arg.char,
        days = number(arg.days) and arg.days or nil,
        span = arg.span or false,
        show = isShow[arg.view] and arg.view or "all",
        only = goodOnly(arg),
        search = arg.search or "",
    })
end

---------------------------------------------------------------------------
-- The dropdowns views share
---------------------------------------------------------------------------

function LP.ShowPick(host, gold)
    local items = { { key = "all", text = "Earned and spent" }, { key = "in", text = "Only earned" }, { key = "out", text = "Only spent" } }
    if gold then items[4] = { key = "gold", text = "Gold over time" } end
    return Kit.Pick(host, {
        where = "ledger page show", w = Kit.SLOT, items = function() return items end,
        current = function() return gold and state.kind == "gold" and "gold" or state.show end,
        onPick = function(key)
            if key == "gold" then return LP.Set({ kind = "gold" }) end
            LP.Set({ show = key, kind = gold and "flow" or nil })
        end,
    })
end

local BY = { { key = "day", text = "By day" }, { key = "week", text = "By week" }, { key = "month", text = "By month" } }

function LP.ByPick(host)
    return Kit.Pick(host, {
        where = "ledger page by", w = Kit.SLOT, items = function() return BY end, current = Units.Get,
        onPick = function(key) LP.Set({ by = key }) end,
        tip = function() return state.by == "week" and "Weeks start on Monday." or nil end,
    })
end

---------------------------------------------------------------------------
-- The answer
---------------------------------------------------------------------------

local function tint(role, text)
    local c = API.Colors()[role]
    return ("|cff%02x%02x%02x%s|r"):format(c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5, text)
end

local function goldRole(copper) return copper > 0 and "GOOD" or copper < 0 and "BAD" or "VALUE" end

-- "Last 14 days", "Sun Dec 20"
local function rangeName()
    local span = pickedDays()
    if span then return span.text end
    local text = Kit.Range(state.days)
    return text:sub(1, 1):upper() .. text:sub(2)
end

-- "in the last 14 days", "on Sun Dec 20"
local function whenWords()
    local span = pickedDays()
    if not span then return state.days > 0 and "in the " .. Kit.Range(state.days) or "in total" end
    if span.from == span.to then
        return span.from == Data.Day() and "today" or "on " .. Units.Name(span.from, span.to)
    end
    local month = monthText(span.from, span.to)
    if month and month == span.text then return "in " .. month end
    return "from " .. Kit.DayText(span.from, span.to)
end

-- "the 7 days before", or nil without a range
local function beforeWords()
    local span = pickedDays()
    local n = span and span.to - span.from + 1 or state.days
    if n <= 0 then return nil end
    return n == 1 and "the day before" or "the " .. n .. " days before"
end

local function lower(text) return text:sub(1, 1):lower() .. text:sub(2) end

-- What only entries of a source or a zone are called in the answer, or nil.
local function onlyWords()
    local only = filters("only") and state.only
    if not only then return nil end
    if only.source then return lower(Kit.Source(only.source)) end
    return only.zone ~= "" and only.zone or "zone not recorded"
end

-- Which amount the answer is about: "net", "inn" or "out".
local function mainKey(t, before)
    if filters("show") and state.show ~= "all" then return state.show == "in" and "inn" or "out" end
    -- a source that only takes gold: more of it is more spent
    if filters("only") and state.only and state.only.source and t.inn == 0 and t.out > 0 and (not before or before.inn == 0) then return "out" end
    return "net"
end

-- The difference only says how it is going: whole gold from ten up.
local function about(copper)
    return Kit.Short(copper >= 100000 and math.floor(copper / 10000) * 10000 or copper)
end

local function moreWords(t, before, short)
    if not before then return nil end
    local key = mainKey(t, before)
    local more = t[key] - before[key]
    if more == 0 then return short and "same as before" or "the same as " .. beforeWords() end
    return about(math.abs(more)) .. (more > 0 and " more" or " less") .. " than " .. (short and "before" or beforeWords())
end

-- compare: "long", "short" or nil. both: earned and spent too.
local function answerText(t, before, least, compare, both)
    local key = mainKey(t)
    local main = key == "out" and -t.out or t[key]
    local words = { tint(goldRole(main), Kit.Short(main, true)) .. " " .. tint("TITLE", whenWords()) }
    words[#words + 1] = onlyWords()
    if least > 0 then words[#words + 1] = Kit.Short(least) .. " and up" end
    if both and key == "net" and (not (filters("only") and state.only) or t.inn > 0 and t.out > 0) then
        words[#words + 1] = "earned " .. Kit.Short(t.inn)
        words[#words + 1] = "spent " .. Kit.Short(t.out)
    end
    words[#words + 1] = compare and moreWords(t, before, compare == "short") or nil
    return table.concat(words, SEP)
end

local function answerTip(t, before, least, noZones)
    local lines = {}
    local function add(x)
        local show = filters("show") and state.show or "all"
        if show ~= "out" then lines[#lines + 1] = { "Earned", D.Money(x.inn) } end
        if show ~= "in" then lines[#lines + 1] = { "Spent", D.Money(x.out) } end
        if show == "all" then lines[#lines + 1] = { "Net", D.Money(x.net, { sign = true }) } end
    end
    add(t)
    if least > 0 then
        lines[#lines + 1] = "Only the entries of " .. D.Money(least) .. " and up, as in the list."
        return lines
    end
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
    lines[#lines + 1] = THEIRS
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

-- What the view on screen answers, or nothing when it has no such function or is off.
local function ask(name)
    if on.part.off then return nil end
    if type(on[name]) ~= "function" then return on[name] end
    return ns.Call(on[name], "ledger " .. on.id .. " " .. name)
end

local function paintAnswer()
    local range, filter = LP.Range(), LP.Filter()
    local sum = ask("sum")
    local least = sum and state.least or 0
    local t = sum or Ledger.Totals(state.char, range, filter)
    local before = not sum and range and Ledger.Before(state.char, range, filter) or nil
    local noZones = before and type(filter) == "table" and not zonesCover(before.from, select(2, Ledger.Span(range)))
    if noZones then before = nil end
    local n = on.part.off and 0 or #on.picks
    local room = Kit.Size(V.page) - 2 * EDGE - (n > 0 and n * (Kit.SLOT + Kit.GAP) + EDGE - Kit.GAP or 0)
    local text
    for _, try in ipairs({ { "long", true }, { "short", true }, { nil, true }, { nil, false } }) do
        text = answerText(t, before, least, try[1], try[2])
        if Kit.Wide(text) <= room then break end
    end
    V.answer.text:SetWidth(0)
    V.answer.Put(text, "LABEL")
    if V.answer:GetWidth() > room then
        V.answer.text:SetWidth(room)
        V.answer:SetWidth(room)
    end
    V.answer.title, V.answer.tip = rangeName(), answerTip(t, before, least, noZones)
end

---------------------------------------------------------------------------
-- The two rows on top, and the names of what is picked
---------------------------------------------------------------------------

local function paintTop()
    local x = EDGE
    for _, tab in ipairs(V.tabs) do
        tab.FitWidth(4, 10)        -- the player's text size may have changed
        tab.Pick(tab.id == on.id)
        tab:ClearAllPoints()
        tab:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -TABS_Y)
        x = x + tab:GetWidth() + TAB_GAP
    end
    V.char.Paint()
    Kit.Slot(V.char, V.page, 2, 1)
    Kit.Slot(V.range, V.page, V.char:IsShown() and 1 or 2, 1)
    V.range.Paint()
end

local function leastText()
    for _, coin in ipairs({ { 10000, "gold" }, { 100, "silver" }, { 1, "copper" } }) do
        if state.least % coin[1] == 0 then return Kit.Count(state.least / coin[1]) .. " " .. coin[2] end
    end
end

-- The names, side by side from y px down the page. -> whether there are any
local function layTags(y)
    local span, only, view = pickedDays(), filters("only") and state.only or nil, shown()
    local least = view.sum and state.least > 0
    local row = {}
    local function add(tag, text)
        tag.words = text
        row[#row + 1] = tag
    end
    if span then add(V.span, span.text) end
    if only then add(V.only, only.source and Kit.Source(only.source) or only.zone ~= "" and only.zone or "Zone not recorded") end
    if least then add(V.least, leastText() .. " and up") end
    for _, tag in ipairs({ V.span, V.only, V.least }) do tag:Hide() end
    local room = Kit.Size(V.page) - 2 * EDGE - (view.tags and LP.RIGHT + LP.BETWEEN or 0)
    local wide, x = 0, EDGE
    for _, tag in ipairs(row) do
        tag.Put(tag.words, TAG_MOST)
        wide = wide + tag:GetWidth() + Kit.GAP
    end
    for _, tag in ipairs(row) do
        -- a zone can have a long name; the days and the amount are short
        if tag == V.only and wide > room then tag.Put(tag.words, math.max(TAG_LEAST, tag:GetWidth() - (wide - room))) end
        tag:ClearAllPoints()
        tag:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -y)
        tag:SetFrameLevel(view.host:GetFrameLevel() + 5)
        tag:Show()
        x = x + tag:GetWidth() + Kit.GAP
    end
    return #row > 0
end

function LP.Tags(y)
    local view = shown()
    return view and view.host and layTags(TOP + (view.extra or 0) + y) and TAGS_H or 0
end

---------------------------------------------------------------------------
-- The bottom line
---------------------------------------------------------------------------

-- What the entries don't explain of the gold you really have -> text, tooltip lines | nil
local function balance()
    if ns.Opt("ledger.on") == false then return "Gold tracking is off", { Kit.TRACKING_OFF } end
    local off, sum = {}, 0
    for _, c in ipairs(Kit.Chars()) do
        if not state.char or c.charKey == state.char then
            local b = Ledger.Balance(c.charKey)
            if b and not b.ok then
                sum = sum + math.abs(b.diff)
                off[#off + 1] = { c.label, D.Money(math.abs(b.diff)) .. (b.diff > 0 and " more than recorded" or " less than recorded") }
            end
        end
    end
    if #off == 0 then return nil end
    off[#off + 1] = "Gold that changes while Coffers isn't running is recorded as \"Not seen\" at that character's next login."
    return D.Money(sum, { pad = true, color = false }) .. " not accounted for", off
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
    lines[#lines + 1] = "Gold that changed while Coffers was off, or that you mailed between your own characters, isn't counted."
    return lines
end

local function sessionText(hour)
    local x = on.session and Ledger.Session()
    if not x then return nil end
    if x.inn == 0 and x.out == 0 then
        local all = Ledger.Totals(nil, nil)     -- on an empty page the entries say so already
        return (all.inn > 0 or all.out > 0) and "this session: nothing yet" or nil
    end
    return "this session " .. tint(goldRole(x.net), Kit.Short(x.net, true))
        .. (hour and x.perHour and ", " .. Kit.Short(x.perHour) .. " an hour" or "")
end

local function shows(text) return type(text) == "string" and text ~= "" end

-- Everything in a row with dots between. What doesn't fit goes: the quiet words first,
-- then the gold an hour, then the session, then the longer words at the start.
local function layBottom()
    local right = Kit.Size(V.page) - EDGE
    for _, l in ipairs(V.links) do
        if l:IsShown() then right = right - l:GetWidth() - 2 * DOT end
    end
    local words, dot = V.words, Kit.Wide("\194\183") + 2 * DOT
    local wide = 0
    for _, f in ipairs({ V.words, V.more, V.balance }) do
        if f:IsShown() then wide = wide + f:GetWidth() + dot end
    end
    local hint = ask("hint")
    local try = { { sessionText(true), hint }, { sessionText(true) }, { sessionText(false) }, {} }
    local session, quiet
    for _, t in ipairs(try) do
        session, quiet = t[1], shows(t[2]) and t[2] or nil
        local all = wide + (session and Kit.Wide(session) + dot or 0) + (quiet and Kit.Wide(quiet) + dot or 0) - dot
        if EDGE + all <= right then break end
    end
    if EDGE + wide - dot > right and shows(words.short) then words.Put(words.short) end
    V.session:SetShown(session ~= nil)
    if session then V.session.Put(session) end
    V.hint:SetShown(quiet ~= nil)
    if quiet then V.hint.Put(quiet, "OFF") end

    local x, n = EDGE, 0
    for _, f in ipairs({ V.words, V.more, V.balance, V.session, V.hint }) do
        if f:IsShown() then
            if x > EDGE then
                n = n + 1
                local fs = V.dots[n]
                fs:SetText("\194\183")
                ink(fs, "LABEL")
                fs:ClearAllPoints()
                fs:SetPoint("LEFT", V.page, "BOTTOMLEFT", x + DOT, WORDS_Y)
                x = x + dot
            end
            f:ClearAllPoints()
            f:SetPoint("LEFT", V.page, "BOTTOMLEFT", x, WORDS_Y)
            x = x + f:GetWidth()
        end
    end
    for i, fs in ipairs(V.dots) do fs:SetShown(i <= n) end
end

-- The gold per hour falls while nothing happens.
local ticking = false
local function tick()
    if ticking then return end
    ticking = true
    ns.After(TICK, function()
        ticking = false
        if not V.page:IsVisible() or not on then return end
        layBottom()
        tick()
    end, "ledger page session")
end

local function putLink(l, spec)
    l.onClick, l.tip = spec.onClick, spec.tip
    l.Put(spec.text)
    l.SetOff(spec.off and true or false, type(spec.tip) == "string" and spec.tip or nil)
    l:Show()
end

local function newLink()
    local l
    l = Kit.Link(V.page, "", function() if l.onClick then l.onClick() end end, nil, "ledger page link")
    return l
end

local function paintBottom()
    local words, tip, short
    if not on.part.off and on.words then words, tip, short = ns.Call(on.words, "ledger " .. on.id .. " words") end
    V.words:SetShown(shows(words))
    if shows(words) then
        V.words.Put(words)
        V.words.tip, V.words.short = tip, short
    end
    local more = ask("more")
    V.more:Hide()
    if type(more) == "table" then putLink(V.more, more) end
    local text, lines = balance()
    V.balance:SetShown(text ~= nil)
    if text then
        V.balance.Put(text, "WARN")
        V.balance.tip = lines
    end
    for _, l in ipairs(V.links) do l:Hide() end
    local x = -EDGE
    for i, spec in ipairs(ask("bottom") or {}) do
        local l = V.links[i]
        if not l then
            l = newLink()
            V.links[i] = l
        end
        putLink(l, spec)
        l:ClearAllPoints()
        l:SetPoint("RIGHT", V.page, "BOTTOMRIGHT", x, WORDS_Y)
        x = x - l:GetWidth() - 2 * DOT
    end
    layBottom()
    tick()
end

---------------------------------------------------------------------------
-- The views
---------------------------------------------------------------------------

function LP.AddView(id, spec)
    local known = false
    for _, x in ipairs(ORDER) do known = known or x == id end
    if not known or views[id] or type(spec) ~= "table" then return false end
    local view = { id = id, part = ns.Part("ledger." .. id, "The Ledger's " .. tostring(spec.text) .. " view"), picks = {} }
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
    host:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, -TOP - (view.extra or 0))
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

local function buildView(view)
    view.built = true
    if view.build then view.part.Guard(view.build, "ledger " .. view.id .. " build")(view.host) end
    if view.controls then
        view.picks = { view.part.Guard(view.controls, "ledger " .. view.id .. " controls")(view.host) }
        for i, b in ipairs(view.picks) do Kit.Slot(b, V.page, 2 - #view.picks + i, 2) end
    end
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
    for _, tag in ipairs({ V.span, V.only, V.least }) do tag:Hide() end
    if not view.part.off then
        host:Show()
        if not view.built then buildView(view) end
        if not view.tags then
            local down = TOP + (view.extra or 0) + (layTags(TAGS_Y + (view.extra or 0)) and TAGS_H or 0)
            if down ~= view.down then
                view.down = down
                host:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, -down)
            end
        end
        for _, b in ipairs(view.picks) do b.Paint() end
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
        return "Nothing yet. Gold you loot, earn or spend shows here from now on."
    end
    local days, what, only = pickedDays(), "No gold in or out", onlyWords()
    if only then
        what = state.only.source and "Nothing from " .. only or state.only.zone ~= "" and "No gold in or out in " .. only or "Nothing without a zone"
    elseif filters("show") and state.show ~= "all" then
        what = state.show == "in" and "Nothing earned" or "Nothing spent"
    end
    if not days and state.days == 0 then return what .. " yet." end
    return what .. " " .. whenWords() .. "." .. (days and "" or " Pick a longer range above to see more.")
end

paint = function()
    if V.broken then return end
    missed = false
    LP.State()
    paintView()
    paintTop()
    paintAnswer()
    paintBottom()
end

local function build(page)
    V.page = page
    if not (D.Has("stack") and D.Has("table") and type(API.Tab) == "function") then
        V.broken = true
        local sorry = newText(page, "small")
        sorry:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -Kit.TOP)
        sorry:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -Kit.TOP)
        sorry:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        return
    end

    V.tabs = {}
    for _, id in ipairs(ORDER) do
        local view = views[id]
        if view then
            local tab = API.Tab(page, view.text)
            tab.id = id
            tab:SetScript("OnClick", guard(function() LP.Set({ view = id }) end, "tab"))
            if view.tip then Kit.AddTip(tab, view.text, view.tip, "ledger page tab") end
            V.tabs[#V.tabs + 1] = tab
        end
    end
    V.range = Kit.RangePick(page, { w = Kit.SLOT, where = "ledger page range", set = function(days) LP.Set({ days = days }) end })
    V.char = Kit.CharPick(page, { w = Kit.SLOT, where = "ledger page character", set = function(char) LP.Set({ char = char or false }) end })
    V.answer = Kit.Hover(page)
    V.answer:SetHeight(20)
    V.answer:SetPoint("LEFT", page, "TOPLEFT", EDGE, -ANSWER_Y)

    V.span = Kit.Tag(page, function() LP.Set({ span = false }) end, "Click to see the whole range again.", "ledger page tag")
    V.only = Kit.Tag(page, function() LP.Set({ only = false }) end, function()
        return state.only and state.only.zone and "Click to see every zone again." or "Click to see every source again."
    end, "ledger page tag")
    V.least = Kit.Tag(page, function() LP.Set({ least = 0 }) end, "Smaller amounts are hidden from the list. Click to see them again.", "ledger page tag")

    local rule = API.Rule(page)
    rule:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", EDGE, FOOT)
    rule:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -EDGE, FOOT)
    V.words = Kit.Hover(page)
    V.more = newLink()
    V.balance = Kit.Hover(page, "Does it add up?")
    V.session = Kit.Hover(page, "This session")
    V.session.tip = sessionTip
    V.hint = Kit.Hover(page)
    V.links, V.dots = {}, {}
    for i = 1, 4 do V.dots[i] = newText(page, "small") end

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
    signals = { "LedgerChanged" },
})

-- What the page saves itself is on screen already.
ns.Listen("SettingsChanged", function()
    if not saving and V.page and V.page:IsVisible() then ns.Debounce("ledger.settings", 0.3, LP.Refresh, "ledger page settings") end
end, "ledger page settings")

ns.Listen("CharForgotten", LP.Refresh, "ledger page characters")
ns.Listen("WindowClosed", function() Ledger.DropLoaded() end, "ledger page closed")
