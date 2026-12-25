-- EmberSoul Coffers: the Characters view of the Ledger page (GPL-3.0, see Core.lua).
--
-- A line for every character on this auction house, whichever one is picked: gold on hand, and
-- what it earned and spent. A click opens that character's entries in the List. The last
-- line is the total.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Ledger, Maths, LP = ns.API, ns.D, ns.Ledger, ns.Maths, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local ROW_H = 28
local COLS = {
    { id = "name", text = "Character", fill = true, sort = true },
    { id = "gold", text = "Gold on hand", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "inn", text = "Earned", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "out", text = "Spent", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Net", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "seen", text = "Last seen", width = 90, justify = "RIGHT", sort = true, highFirst = true },
}
local CELLS = { "name", "gold", "inn", "out", "net", "seen" }

local V = {}
local sortID, desc             -- nil: you first, then by name
local money = D.Money

local SORT = {
    name = function(c) return c.label end,
    gold = function(c) return c.gold end,
    inn = function(c) return c.inn end,
    out = function(c) return c.out end,
    net = function(c) return c.net end,
    seen = function(c) return c.isMe and math.huge or c.lastSeen end,
}

local function sortRows()
    local value = sortID and SORT[sortID]
    table.sort(V.rows, function(a, b)
        if value then
            local x, y = value(a.c), value(b.c)
            if x ~= y then
                if x == nil or y == nil then return y == nil end   -- unknown ones last, both ways
                if desc then return x > y end
                return x < y
            end
        end
        return a.nr < b.nr
    end)
end

local function makeRow(b)
    b.name = newText(b, "body")
    b.seen = newText(b, "small", "RIGHT")
    for _, id in ipairs({ "gold", "inn", "out", "net" }) do b[id] = newText(b, "body", "RIGHT") end
end

local function some(copper) return copper ~= 0 and copper or nil end

local function fillLine(b, c, cols)
    Kit.Lay(b, cols, CELLS)
    if c.total then
        b.name:SetText(c.label)
        ink(b.name, "VALUE")
    else
        Kit.Who(b.name, c)
    end
    Kit.Gold(b.gold, c.gold, money, "VALUE")
    Kit.Gold(b.inn, some(c.inn), money, "GOOD")
    Kit.Gold(b.out, some(c.out), money, "BAD")
    local moved = c.inn ~= 0 or c.out ~= 0
    b.net:SetText(moved and money(c.net, { sign = true }) or "-")
    ink(b.net, not moved and "OFF" or c.net > 0 and "GOOD" or c.net < 0 and "BAD" or "LABEL")
    b.seen:SetText(c.seen)
    ink(b.seen, "LABEL")
end

local function rowTip(b, row)
    local c = row.c
    local lines = {
        { "Gold on hand", c.gold and D.Money(c.gold) or "not known yet" },
        { "Earned", D.Money(c.inn) },
        { "Spent", D.Money(c.out) },
        { "Net", D.Money(c.net, { sign = true }) },
        { "Last seen", c.seen },
    }
    if V.picked == c.charKey then lines[#lines + 1] = "This is the character picked above." end
    lines[#lines + 1] = "Click to see its entries."
    Kit.Tip(b, c.label, lines, "ANCHOR_RIGHT")
end

-- The rows in their order, below them why there is only one, and the picked one marked.
local function show(keep)
    sortRows()
    local list = {}
    for i, row in ipairs(V.rows) do list[i] = row end
    if V.why then list[#list + 1] = { kind = "why", text = V.why } end
    V.table:SetRows(list, keep)
    local at
    for i, row in ipairs(V.rows) do
        if row.c.charKey == V.picked then at = i end
    end
    V.table:Pick(at)
end

local function build(host)
    V.table = D.Table(host, {
        head = COLS, top = 0, bottom = Kit.TOTAL_H, rowHeight = { line = ROW_H },
        make = { line = makeRow },
        fill = { line = ns.Guard(function(b, row, cols) fillLine(b, row.c, cols) end, "ledger characters row") },
        onSort = ns.Guard(function(id, down)
            sortID, desc = id, down
            show(true)
        end, "ledger characters sort"),
        onClick = ns.Guard(function(_, row, _, button)
            if button ~= "RightButton" then LP.Set({ view = "list", char = row.c.charKey, search = "" }) end
        end, "ledger characters click"),
        onEnter = ns.Guard(rowTip, "ledger characters tooltip"),
        onLeave = ns.Guard(Kit.HideTip, "ledger characters tooltip"),
    })
    V.total = Kit.TotalLine(host, makeRow)
    V.empty = API.Text(V.table.view, "body", "CENTER")
    V.empty:SetPoint("LEFT", V.table.view, "LEFT", 60, 0)
    V.empty:SetPoint("RIGHT", V.table.view, "RIGHT", -60, 0)
    V.empty:SetText("No characters here yet.")
end

local function fill(host, s)
    V.picked = s.char
    local chars, labels = Kit.Chars(), {}
    for _, c in ipairs(chars) do labels[c.charKey] = c.label end
    local sum = { total = true, label = "Total", gold = 0, inn = 0, out = 0, net = 0, seen = "" }
    local named, seen = Kit.Wide("Total", "body"), 0
    V.rows = {}
    for i, c in ipairs(Ledger.PerChar(LP.Range(), LP.Filter())) do
        c.label = (labels[c.charKey] or c.name) .. (c.isMe and " (you)" or "")
        c.seen = c.isMe and "Now" or c.lastSeen and Maths.When(c.lastSeen) or "-"
        named, seen = math.max(named, Kit.Wide(c.label, "body")), math.max(seen, Kit.Wide(c.seen))
        sum.gold, sum.inn, sum.out = sum.gold + (c.gold or 0), sum.inn + c.inn, sum.out + c.out
        V.rows[i] = { kind = "line", c = c, nr = i }
    end
    sum.net = sum.inn - sum.out
    V.why = #V.rows == 1 and Kit.OnlyOne(chars) or nil
    local room = Kit.Size(host) - 2 * EDGE
    money = Kit.GoldCols(COLS, { gold = sum.gold, inn = sum.inn, out = sum.out, net = math.max(sum.inn, sum.out) },
        { name = named, seen = seen }, room - D.EDGE_ROOM)
    show()
    local any = #V.rows > 0
    V.total:SetShown(any)
    V.total.rule:SetShown(any)
    if any then fillLine(V.total, sum, V.table.head:Layout(room)) end
    V.empty:SetShown(not any)
    ink(V.empty, "LABEL")
end

LP.AddView("chars", {
    text = "Characters", tip = "Each of your characters on one line.",
    build = build, fill = fill,
    words = function()
        local n = #V.rows
        return n == 1 and "1 character" or Kit.Count(n) .. " characters",
            "Always every character on this auction house. The gold you earned and spent follows what's picked above."
    end,
})
