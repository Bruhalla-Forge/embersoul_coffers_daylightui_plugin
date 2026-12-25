-- EmberSoul Coffers: the Graph view of the Ledger page (GPL-3.0, see Core.lua).
--
-- One large chart: gold earned and spent by day, week or month, or the gold you had at
-- the end of each of them. A click on it opens those days in the List.
--
-- Also what this view shares with the Days view: whether they go by day, week or month.
-- It is one choice for both and lasts for the session.
--   LP.Units.Get() -> "day" | "week" | "month"
--   LP.Units.Chips(host) -> r            the three chips, as Kit.Chips makes them
--   LP.Units.Text(from, to) -> "Today", "Dec 14 to Dec 20", "November 2026", "December so far"
--   LP.Units.Open(from, to)              the List with only these days, all of their entries

local ADDON, ns = ...
if ns.idle then return end

local Data, Ledger, Charts, LP = ns.Data, ns.Ledger, ns.Charts, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local TOP = 34                 -- the chart begins here, under the chips
local BETWEEN = 18             -- between the two groups of chips
local MOST_BARS = 430          -- more days than this would be bars too thin to see or click
local MOST_POINTS = 370        -- the line takes every 2nd day, 3rd, ... past this
local HINT = "Click to see these entries."

local Units = {}
LP.Units = Units
local unit = "day"

---------------------------------------------------------------------------
-- By day, week or month
---------------------------------------------------------------------------

function Units.Get() return unit end

function Units.Chips(host)
    return Kit.Chips(host, {
        { id = "day", text = "Day" },
        { id = "week", text = "Week", tip = "Weeks start on Monday." },
        { id = "month", text = "Month" },
    }, function(id)
        unit = id
        LP.Set({})
    end, "ledger units")
end

local function isFirst(day) return date("!*t", day * 86400).day == 1 end

function Units.Text(from, to)
    if unit == "month" and isFirst(from) then
        if isFirst(to + 1) then return (date("!%B %Y", from * 86400)) end
        if to == Data.Day() then return date("!%B", from * 86400) .. " so far" end
    end
    return Kit.DayText(from, to)
end

function Units.Open(from, to)
    -- an old search would hide what was clicked for, and only the List shows there is one
    LP.Set({ view = "list", span = { from = from, to = to, text = Units.Text(from, to) }, search = "" })
end

---------------------------------------------------------------------------
-- The chart
---------------------------------------------------------------------------

local WHAT = {
    { id = "flow", text = "Earned and spent" },
    { id = "gold", text = "Gold over time", tip = "The gold you had at the end of each day, week or month." },
}
local what = "flow"
local V = {}

-- The same for every day of a week (Monday first) or a month.
local function groupOf(day, by)
    if by == "week" then return math.floor((day + 3) / 7) end   -- day 0 was a Thursday
    if by == "month" then
        local t = date("!*t", day * 86400)
        return t.year * 12 + t.month
    end
    return day
end

-- Also the days with nothing in them, so the bars stand where they belong in time.
local function paintFlow(s)
    local points = Ledger.DayPoints(s.char, LP.Range(), LP.Filter())
    local by = unit
    if by == "day" and #points > MOST_BARS then by = "week" end
    local bars, group, any = {}, nil, false
    for _, p in ipairs(points) do
        local g = groupOf(p.x, by)
        local bar = bars[#bars]
        if g ~= group then
            group = g
            bar = { p.x, 0, 0, from = p.x }
            bars[#bars + 1] = bar
        end
        bar[2], bar[3], bar.to = bar[2] + p.inn, bar[3] + p.out, p.x
        any = any or p.inn > 0 or p.out > 0
    end
    for _, bar in ipairs(bars) do
        if s.show == "out" then bar[2] = nil end
        if s.show == "in" then bar[3] = nil end
    end
    V.flow:Set(bars, { empty = LP.EmptyText() })
    return any, by ~= unit and "Too many days for a bar each, so these are weeks." or ""
end

-- Each point is the last day of its week, month or few days: the gold you had by then.
local function paintGold(s)
    local days = Ledger.Series(s.char, LP.Range())
    local step = unit == "day" and math.max(1, math.ceil(#days / MOST_POINTS)) or nil
    local points, any, group = {}, false, nil
    V.from = {}                  -- a point's day -> the first day it stands for
    local last
    for i = #days, 1, -1 do      -- counted back, so today is always there
        local day = days[i].x
        local g = step and math.floor((#days - i) / step) or groupOf(day, unit)
        if g ~= group then
            group, last = g, day
            points[#points + 1] = { day, days[i].gold }
            any = any or days[i].gold ~= nil
        end
        V.from[last] = day
    end
    V.gold:Set({ { points = points, role = "accent", label = "Gold on hand" } }, {
        empty = ns.Opt("ledger.on") == false and Kit.TRACKING_OFF or "How much gold you had on these days wasn't recorded." })
    return any, (s.only or s.show ~= "all") and "Counts all gold, not only what's picked above." or ""
end

local function build(host)
    V.what = Kit.Chips(host, WHAT, function(id)
        what = id
        LP.Set({})
    end, "ledger graph chips")
    V.units = Units.Chips(host)
    V.note = newText(host, "small")
    V.flow = Charts.Bars(host, {
        up = { role = "GOOD", label = "Earned" }, down = { role = "BAD", label = "Spent" }, hint = HINT,
        xText = function(day, bar, full)
            if full then return Units.Text(bar.from, bar.to) end
            if unit == "month" then return (date(Data.Day() - day > 330 and "!%b %Y" or "!%b", day * 86400)) end
            return Kit.DayText(day)
        end,
        onClick = function(_, bar) Units.Open(bar.from, bar.to) end,
    })
    V.gold = Charts.Line(host, {
        hint = HINT,
        xText = function(day, _, full)
            if full and unit ~= "day" and V.from[day] then return Units.Text(V.from[day], day) end
            return Kit.DayText(day)
        end,
        onClick = function(day) Units.Open(V.from[day] or day, day) end,
    })
    for _, chart in ipairs({ V.flow, V.gold }) do
        chart:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, -TOP)
        chart:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, 8)
    end
end

local function fill(host, s)
    local flow = what == "flow"
    V.what.Pick(what)
    local x = V.what.Lay(EDGE, 0)
    V.units.Pick(unit)
    x = V.units.Lay(x + BETWEEN, 0)
    V.flow:SetShown(flow)
    V.gold:SetShown(not flow)
    local note
    V.any, note = (flow and paintFlow or paintGold)(s)
    V.note:ClearAllPoints()
    V.note:SetPoint("LEFT", host, "TOPLEFT", x + 14, -12)
    V.note:SetPoint("RIGHT", host, "TOPRIGHT", -EDGE, -12)
    V.note:SetText(note)
    ink(V.note, "LABEL")
end

LP.AddView("graph", {
    text = "Graph", tip = "One large chart of your gold.",
    build = build, fill = fill,
    words = function()
        if not V.any then return nil end
        return what == "flow" and "Click a bar to see its entries" or "Click a " .. unit .. " to see its entries"
    end,
})
