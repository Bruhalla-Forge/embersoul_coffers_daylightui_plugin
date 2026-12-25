-- EmberSoul Coffers: the Days view of the Ledger page (GPL-3.0, see Core.lua).
--
-- A line for each day, week or month with gold in or out: earned, spent, net and the
-- biggest source. A click opens its entries in the List. The last line is the total.
--
-- Also what this view shares with the Characters view:
--   Kit.GoldCols(cols, most, least, room) -> money(copper, opts)
--       Makes the columns of a D.Table wide enough, before SetRows. most = { [id] = largest
--       amount in that column }, least = { [id] = px } for the others, room = the px for
--       all of them. money writes whole amounts while those fit, else short ones.
--   Kit.Gold(fs, copper | nil, money, role)   an amount in a role's color; none is a dash
--   Kit.TotalLine(host, make) -> b      the line under a table that ends Kit.TOTAL_H above
--       the host's bottom. make(b) creates its texts, the same as for a row of the table.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, LP = ns.API, ns.D, ns.Data, ns.Ledger, ns.LedgerPage
local Kit, Units = LP.Kit, LP.Units
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local TOP = 32                 -- the table begins here, under the chips
local ROW_H = 28
local COL_GAP, ARROW = 8, 14   -- between two columns; room for the arrow beside a heading
Kit.TOTAL_H = ROW_H + 6

---------------------------------------------------------------------------
-- Shared with the Characters view
---------------------------------------------------------------------------

local function whole(copper, opts) return D.Money(copper, { sign = opts and opts.sign, pad = true, color = false }) end
local function short(copper, opts) return Kit.Short(copper, opts and opts.sign) end

-- No amount up to this one is wider: only eights, also with fewer digits, because a
-- short amount leaves out its small coins.
local function goldWide(copper, money)
    local digits = #string.format("%.0f", math.abs(copper))
    local wide = 0
    for _, n in ipairs({ digits, math.min(digits, 6), math.min(digits, 4) }) do
        wide = math.max(wide, Kit.Wide(D.Right(money(tonumber(("8"):rep(n)), { sign = true })), "body"))
    end
    return wide
end

function Kit.GoldCols(cols, most, least, room)
    local wide
    for _, money in ipairs({ whole, short }) do
        local all = COL_GAP * (#cols - 1)
        wide = {}
        for _, col in ipairs(cols) do
            local w = math.max(col.width or 0, least[col.id] or 0)
            if most[col.id] then w = math.max(w, goldWide(most[col.id], money)) end
            if col.text ~= "" then w = math.max(w, Kit.Wide(col.text) + ARROW) end
            wide[col.id] = w
            all = all + w
        end
        if all <= room or money == short then
            Kit.Least(cols, wide)
            -- What is left over is shared by need, so none of these gets less than its own.
            for _, col in ipairs(cols) do
                if col.fill then col.fill = math.max(1, wide[col.id]) end
            end
            return money
        end
    end
end

function Kit.Gold(fs, copper, money, role)
    fs:SetText(copper and money(copper) or "-")
    ink(fs, copper and role or "OFF")
end

function Kit.TotalLine(host, make)
    local b = CreateFrame("Frame", nil, host)
    b:SetHeight(ROW_H)
    b:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", EDGE, 0)
    b:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, 0)
    local rule = API.Rule(host)
    rule:SetPoint("BOTTOMLEFT", b, "TOPLEFT", 0, 1)
    rule:SetPoint("BOTTOMRIGHT", b, "TOPRIGHT", 0, 1)
    b.rule = rule
    make(b)
    return b
end

---------------------------------------------------------------------------
-- The lines
---------------------------------------------------------------------------

local COLS = {
    { id = "when", text = "When", fill = true, sort = true, highFirst = true },
    { id = "inn", text = "Earned", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "out", text = "Spent", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Net", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "gap", text = "", width = 20 },
    { id = "top", text = "Biggest source", fill = true, sort = true },
    { id = "amount", text = "Its amount", width = 90, justify = "RIGHT", sort = true, highFirst = true },
}
local CELLS = { "when", "inn", "out", "net", "top", "amount" }
local ONE = { day = "day", week = "week", month = "month" }

local V = {}
local sortID, desc = "when", true
local money = whole

local function whenText(p)
    if Units.Get() ~= "day" or p.from == Data.Day() then return Units.Text(p.from, p.to) end
    return date("!%a ", p.from * 86400) .. Units.Text(p.from, p.to)
end

local SORT = {
    when = function(p) return p.from end,
    inn = function(p) return p.inn end,
    out = function(p) return p.out end,
    net = function(p) return p.net end,
    top = function(p) return p.top and Kit.Source(p.top) or "" end,
    amount = function(p) return math.abs(p.topValue or 0) end,
}

local function sortRows()
    local value = SORT[sortID]
    table.sort(V.rows, function(a, b)
        local x, y = value(a.p), value(b.p)
        if x ~= y then
            if desc then return x > y end
            return x < y
        end
        return a.p.from > b.p.from
    end)
end

local function makeRow(b)
    b.when = newText(b, "body")
    b.top = newText(b, "small")
    for _, id in ipairs({ "inn", "out", "net", "amount" }) do b[id] = newText(b, "body", "RIGHT") end
end

local function some(copper) return copper ~= 0 and copper or nil end

local function fillLine(b, p, cols)
    Kit.Lay(b, cols, CELLS)
    b.when:SetText(p.label)
    ink(b.when, "VALUE")
    Kit.Gold(b.inn, some(p.inn), money, "GOOD")
    Kit.Gold(b.out, some(p.out), money, "BAD")
    b.net:SetText(money(p.net, { sign = true }))
    ink(b.net, p.net > 0 and "GOOD" or p.net < 0 and "BAD" or "LABEL")
    b.top:SetText(p.top and Kit.Source(p.top) or "-")
    ink(b.top, p.top and "TEXT" or "OFF")
    b.amount:SetText(p.top and money(p.topValue, { sign = true }) or "-")
    ink(b.amount, p.top and "TEXT" or "OFF")
end

local function rowTip(b, row)
    local p = row.p
    Kit.Tip(b, Units.Text(p.from, p.to), {
        { "Earned", D.Money(p.inn) },
        { "Spent", D.Money(p.out) },
        { "Net", D.Money(p.net, { sign = true }) },
        { p.top and Ledger.SourceLabel(p.top) or "Biggest source", p.top and D.Money(p.topValue, { sign = true }) or "-" },
        "Click to see its entries.",
    }, "ANCHOR_RIGHT")
end

-- Everything shown, as one period.
local function total(s)
    local t = Ledger.Totals(s.char, LP.Range(), LP.Filter())
    local sum = { label = "Total", inn = t.inn, out = t.out, net = t.net, topValue = 0 }
    local function offer(source, value)
        if math.abs(value) > math.abs(sum.topValue) then sum.top, sum.topValue = source, value end
    end
    for _, x in ipairs(Ledger.SOURCES) do
        local by = t.bySource[x.key]
        if by then
            offer(x.key, by.inn)
            offer(x.key, -by.out)
        end
    end
    for key, by in pairs(t.bySource) do   -- sources this version doesn't know
        offer(key, by.inn)
        offer(key, -by.out)
    end
    return sum
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.units = Units.Chips(host)
    V.table = D.Table(host, {
        head = COLS, top = TOP, bottom = Kit.TOTAL_H, rowHeight = { line = ROW_H },
        make = { line = makeRow },
        fill = { line = ns.Guard(function(b, row, cols) fillLine(b, row.p, cols) end, "ledger days row") },
        onSort = ns.Guard(function(id, down)
            sortID, desc = id, down
            sortRows()
            V.table:SetRows(V.rows, true)
        end, "ledger days sort"),
        onClick = ns.Guard(function(_, row, _, button)
            if button ~= "RightButton" then Units.Open(row.p.from, row.p.to) end
        end, "ledger days click"),
        onEnter = ns.Guard(rowTip, "ledger days tooltip"),
        onLeave = ns.Guard(Kit.HideTip, "ledger days tooltip"),
    })
    V.table.head:SetSort(sortID, desc)
    V.total = Kit.TotalLine(host, makeRow)
    V.empty = API.Text(V.table.view, "body", "CENTER")
    V.empty:SetPoint("LEFT", V.table.view, "LEFT", 60, 0)
    V.empty:SetPoint("RIGHT", V.table.view, "RIGHT", -60, 0)
    V.empty:SetWordWrap(true)
end

local function fill(host, s)
    V.units.Pick(Units.Get())
    V.units.Lay(EDGE, 0)
    V.rows = {}
    local sum = total(s)
    local most, longest, sources = { inn = sum.inn, out = sum.out, net = math.max(sum.inn, sum.out), amount = sum.topValue }, "", 0
    local seen = {}
    for i, p in ipairs(Ledger.Periods(s.char, LP.Range(), LP.Filter(), Units.Get())) do
        p.label = whenText(p)
        if #p.label > #longest then longest = p.label end
        if p.top and not seen[p.top] then
            seen[p.top] = true
            sources = math.max(sources, Kit.Wide(Kit.Source(p.top)))
        end
        V.rows[i] = { kind = "line", p = p }
    end
    if sum.top then sources = math.max(sources, Kit.Wide(Kit.Source(sum.top))) end
    local room = Kit.Size(host) - 2 * EDGE
    money = Kit.GoldCols(COLS, most, { when = Kit.Wide(longest:gsub("%d", "8"), "body"), top = sources }, room - D.EDGE_ROOM)
    sortRows()
    V.table:SetRows(V.rows)
    local any = #V.rows > 0
    V.total:SetShown(any)
    V.total.rule:SetShown(any)
    if any then fillLine(V.total, sum, V.table.head:Layout(room)) end
    V.empty:SetShown(not any)
    if not any then
        V.empty:SetText(LP.EmptyText())
        ink(V.empty, "LABEL")
    end
end

LP.AddView("days", {
    text = "Days", tip = "Each day, week or month on one line.",
    build = build, fill = fill,
    words = function()
        local n, one = #V.rows, ONE[Units.Get()]
        if n == 0 then return nil end
        return (n == 1 and "1 " .. one or Kit.Count(n) .. " " .. one .. "s"),
            "Only the ones with gold in or out. A click on one shows its entries."
    end,
})
