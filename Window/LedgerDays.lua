-- EmberSoul Coffers: the Days view of the Ledger page (GPL-3.0, see Core.lua).
--
-- A line for each day, week or month with gold in or out: earned, spent, net and the
-- biggest source. A click opens its entries in the List. The last line is the total.
--
-- Also what this view shares with the Items and Characters views:
--   Kit.LedgerTable(host, opts) -> t   a D.Table whose columns end at the page's edge, right
--       under the dropdowns. Its rows reach a little further, which is room for a coin that is
--       drawn wider than the game says, and for the scroll bar. It ends Kit.TOTAL_H above the
--       host's bottom.
--   Kit.LedgerCols(t, host) -> cols    lays its headings out: where the columns are
--   Kit.GoldCols(cols, most, least, room) -> money(copper, opts)
--       Makes the columns of a D.Table wide enough, before SetRows. most = { [id] = largest
--       amount in that column }, least = { [id] = px } for the others, room = the px for all
--       of them. A column's `wish` is the width it gets while there is room. money writes
--       whole amounts while those fit, else short ones.
--   Kit.Gold(fs, copper | nil, money, role)   an amount in a role's color; none is a dash
--   Kit.Net(fs, copper | nil, money)          the same with its sign, green or red
--   Kit.TotalLine(host, make) -> b      the line under a table that ends Kit.TOTAL_H above
--       the host's bottom. make(b) creates its texts, the same as for a row of the table.
--       b.SetOn(shown) also shows or hides the thin line above it.
--   Kit.EmptyNote(t) -> fs              the words in the middle of an empty table

local ADDON, ns = ...
if ns.idle then return end

local API, D, Ledger, LP = ns.API, ns.D, ns.Ledger, ns.LedgerPage
local Kit, Units = LP.Kit, LP.Units
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local TOP = 2                  -- the headings begin here
local ROW_H = 28
local COL_GAP, ARROW = 8, 14   -- between two columns; room for the arrow beside a heading
local UNDER = 6                -- between the total and the bottom line
Kit.TOTAL_H = ROW_H + 6 + UNDER

---------------------------------------------------------------------------
-- Shared with the Items and Characters views
---------------------------------------------------------------------------

function Kit.LedgerTable(host, opts)
    opts.top, opts.bottom, opts.right = TOP, Kit.TOTAL_H, -D.EDGE_ROOM
    local t = D.Table(host, opts)
    t.head:SetPoint("TOPRIGHT", host, "TOPRIGHT", -EDGE, -TOP)      -- its thin line ends at the edge
    if t.bar then
        t.bar:ClearAllPoints()
        t.bar:SetPoint("TOPRIGHT", t.view, "TOPRIGHT", -2, 0)
        t.bar:SetPoint("BOTTOMRIGHT", t.view, "BOTTOMRIGHT", -2, 0)
    end
    return t
end

local function room(host) return Kit.Size(host) - 2 * EDGE end

function Kit.LedgerCols(t, host) return t.head:Layout(room(host) + D.EDGE_ROOM) end

-- "99 00 67" keeps its silver, so the coins of a column stay below each other.
local function whole(copper, opts)
    local rest = math.abs(copper) % 10000
    return D.Money(copper, { sign = opts and opts.sign, pad = true, color = false, all = rest > 0 and rest < 100 and math.abs(copper) > rest })
end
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
    for _, try in ipairs({ { whole, true }, { whole }, { short } }) do
        local money, wishes = try[1], try[2]
        local wide, all = {}, COL_GAP * (#cols - 1)
        for _, col in ipairs(cols) do
            local w = least[col.id] or 0
            if most[col.id] then w = math.max(w, goldWide(most[col.id], money)) end
            if col.text ~= "" then w = math.max(w, Kit.Wide(col.text) + (col.sort and ARROW or 0)) end
            if wishes then w = math.max(w, col.wish or 0) end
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

function Kit.Net(fs, copper, money)
    fs:SetText(copper and money(copper, { sign = true }) or "-")
    ink(fs, not copper and "OFF" or copper > 0 and "GOOD" or copper < 0 and "BAD" or "LABEL")
end

function Kit.TotalLine(host, make)
    local b = CreateFrame("Frame", nil, host)
    b:SetHeight(ROW_H)
    b:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", EDGE, UNDER)
    b:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, UNDER)
    local rule = API.Rule(host)
    rule:SetPoint("BOTTOMLEFT", b, "TOPLEFT", 0, 1)
    rule:SetPoint("BOTTOMRIGHT", b, "TOPRIGHT", 0, 1)
    function b.SetOn(shown)
        b:SetShown(shown)
        rule:SetShown(shown)
    end
    make(b)
    return b
end

function Kit.EmptyNote(t)
    local fs = API.Text(t.view, "body", "CENTER")
    fs:SetPoint("LEFT", t.view, "LEFT", 60, 0)
    fs:SetPoint("RIGHT", t.view, "RIGHT", -60 - D.EDGE_ROOM, 0)
    fs:SetWordWrap(true)
    return fs
end

---------------------------------------------------------------------------
-- The lines
---------------------------------------------------------------------------

local COLS = {
    { id = "when", text = "When", fill = true, wish = 170, sort = true, highFirst = true },
    { id = "inn", text = "Earned", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "out", text = "Spent", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Net", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "gap", text = "", width = 12, wish = 64 },
    { id = "top", text = "Biggest source", fill = true, wish = 134, sort = true },
    { id = "amount", text = "Its amount", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
}
local CELLS = { "when", "inn", "out", "net", "top", "amount" }

local V = {}
local sortID, desc = "when", true
local money = whole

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

local function fillLine(b, p, cols, role)
    Kit.Lay(b, cols, CELLS)
    b.when:SetText(p.label)
    ink(b.when, "VALUE")
    Kit.Gold(b.inn, some(p.inn), money, "VALUE")
    Kit.Gold(b.out, some(p.out), money, "VALUE")
    Kit.Net(b.net, p.net, money)
    b.top:SetText(p.top and Kit.Source(p.top) or "-")
    ink(b.top, p.top and (role or "LABEL") or "OFF")
    b.amount:SetText(p.top and money(p.topValue, { sign = true }) or "-")
    ink(b.amount, p.top and (role or "LABEL") or "OFF")
end

local function rowTip(b, row)
    local p = row.p
    Kit.Tip(b, Units.Name(p.from, p.to), {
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
    V.table = Kit.LedgerTable(host, {
        head = COLS, rowHeight = { line = ROW_H },
        make = { line = makeRow },
        fill = { line = ns.Guard(function(b, row, cols) fillLine(b, row.p, cols) end, "ledger days row") },
        key = function(row) return row.p and row.p.from end,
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
    V.empty = Kit.EmptyNote(V.table)
end

local function fill(host, s)
    V.rows = {}
    local sum = total(s)
    local most, longest, sources = { inn = sum.inn, out = sum.out, net = math.max(sum.inn, sum.out), amount = sum.topValue }, "", 0
    local seen = {}
    for i, p in ipairs(Ledger.Periods(s.char, LP.Range(), LP.Filter(), Units.Get())) do
        p.label = Units.Name(p.from, p.to)
        if #p.label > #longest then longest = p.label end
        if p.top and not seen[p.top] then
            seen[p.top] = true
            sources = math.max(sources, Kit.Wide(Kit.Source(p.top)))
        end
        V.rows[i] = { kind = "line", p = p }
    end
    if sum.top then sources = math.max(sources, Kit.Wide(Kit.Source(sum.top))) end
    money = Kit.GoldCols(COLS, most, { when = Kit.Wide(longest:gsub("%d", "8"), "body"), top = sources, gap = 12 }, room(host))
    sortRows()
    V.table:SetRows(V.rows)
    local any = #V.rows > 0
    V.total.SetOn(any)
    if any then fillLine(V.total, sum, Kit.LedgerCols(V.table, host), "VALUE") end
    V.empty:SetShown(not any)
    if not any then
        V.empty:SetText(LP.EmptyText())
        ink(V.empty, "LABEL")
    end
end

LP.AddView("days", {
    text = "Days", tip = "Each day, week or month on one line.",
    build = build, fill = fill,
    controls = function(host) return LP.ShowPick(host), LP.ByPick(host) end,
    words = function()
        local n, one = #V.rows, Units.Get()
        return n == 0 and "No " .. one .. "s" or n == 1 and "1 " .. one or Kit.Count(n) .. " " .. one .. "s", "Only the ones with gold in or out."
    end,
    hint = function() return #V.rows > 0 and "Click a " .. Units.Get() .. " to see its entries" or nil end,
})
