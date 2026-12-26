-- EmberSoul Coffers: the Graph view of the Ledger page (GPL-3.0, see Core.lua).
--
-- One large chart: gold earned and spent by day, week or month, or the gold you had at
-- the end of each of them. A click on it opens those days in the List.

local ADDON, ns = ...
if ns.idle then return end

local Data, Ledger, Charts, LP = ns.Data, ns.Ledger, ns.Charts, ns.LedgerPage
local Kit, Units = LP.Kit, LP.Units

local EDGE = LP.EDGE
local TOP, BOTTOM = 4, 17      -- around the chart
local MOST_BARS = 430          -- more days than this would be bars too thin to see or click
local MOST_POINTS = 370        -- the line takes every 2nd day, 3rd, ... past this
local HINT = "Click to see its entries"

local state                    -- LP.State(), from the last fill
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
local function paintFlow()
    local points = Ledger.DayPoints(state.char, LP.Range(), LP.Filter())
    local by = state.by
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
        if state.show == "out" then bar[2] = nil end
        if state.show == "in" then bar[3] = nil end
    end
    V.note = by ~= state.by and "Too many days for a bar each, so these are weeks" or nil
    V.flow:Set(bars, { empty = LP.EmptyText() })
    return any
end

-- Each point is the last day of its week, month or few days: the gold you had by then.
local function paintGold()
    local days = Ledger.Series(state.char, LP.Range())
    local step = state.by == "day" and math.max(1, math.ceil(#days / MOST_POINTS)) or nil
    local points, known, group = {}, 0, nil
    V.from = {}                  -- a point's day -> the first day it stands for
    local last
    for i = #days, 1, -1 do      -- counted back, so today is always there
        local day = days[i].x
        local g = step and math.floor((#days - i) / step) or groupOf(day, state.by)
        if g ~= group then
            group, last = g, day
            points[#points + 1] = { day, days[i].gold }
            if days[i].gold then known = known + 1 end
        end
        V.from[last] = day
    end
    V.note = step and step > 1 and "One point for every " .. step .. " days" or nil
    V.gold:Set({ { points = points, role = "accent", label = "Gold on hand" } }, {
        note = known == 1 and "Your gold, day by day. It starts here." or false,
        empty = ns.Opt("ledger.on") == false and Kit.TRACKING_OFF or "How much gold you had on these days wasn't recorded." })
    return known > 0
end

local function build(host)
    V.flow = Charts.Bars(host, {
        up = { role = "GOOD", label = "Earned" }, down = { role = "BAD", label = "Spent" }, hint = HINT, legend = false, frame = true,
        xText = function(day, bar, full)
            if full then return Units.Name(bar.from, bar.to) end
            if state.by == "month" then return (date(Data.Day() - day > 330 and "!%b %Y" or "!%b", day * 86400)) end
            return Kit.DayText(day)
        end,
        onClick = function(_, bar) Units.Open(bar.from, bar.to) end,
    })
    V.gold = Charts.Line(host, {
        hint = HINT,
        xText = function(day, _, full)
            if full then return state.by == "day" and Units.Name(day, day) or Units.Text(V.from[day] or day, day) end
            return Kit.DayText(day)
        end,
        onClick = function(day) Units.Open(V.from[day] or day, day) end,
    })
    for _, chart in ipairs({ V.flow, V.gold }) do
        chart:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, -TOP)
        chart:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, BOTTOM)
    end
end

local function fill(_, s)
    state = s
    local flow = s.kind ~= "gold"
    V.flow:SetShown(flow)
    V.gold:SetShown(not flow)
    V.any = (flow and paintFlow or paintGold)()
end

local function clickWords()
    if not V.any then return nil end
    return state.kind == "gold" and "Click a " .. state.by .. " to see its entries" or "Click a bar to see its entries"
end

LP.AddView("graph", {
    text = "Graph", tip = "One large chart of your gold.",
    build = build, fill = fill, session = true,
    controls = function(host) return LP.ShowPick(host, true), LP.ByPick(host) end,
    filter = function() return LP.State().kind ~= "gold" end,   -- the gold you had counts everything
    words = function()
        if not V.any then return state.kind == "gold" and "Nothing recorded" or "No entries" end
        return V.note or clickWords()
    end,
    hint = function() return V.note and clickWords() end,
})
