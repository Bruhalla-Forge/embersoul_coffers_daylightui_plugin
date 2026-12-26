-- EmberSoul Coffers: the Characters view of the Ledger page (GPL-3.0, see Core.lua).
--
-- A line for every character on this auction house, whichever one is picked: gold on hand, and
-- what it earned and spent, only from the source or in the zone that is picked. A click opens
-- that character's entries in the List, a right-click can forget one that no longer exists.
-- The last line is the total.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Maths, LP = ns.API, ns.D, ns.Data, ns.Ledger, ns.Maths, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local ROW_H = 30
local COLS = {
    { id = "name", text = "Character", fill = true, sort = true },
    { id = "gold", text = "Gold on hand", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "inn", text = "Earned", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "out", text = "Spent", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Net", width = 1, wish = 128, justify = "RIGHT", sort = true, highFirst = true },
    { id = "seen", text = "Last seen", width = 1, wish = 124, justify = "RIGHT", sort = true, highFirst = true },
}
local CELLS = { "name", "gold", "inn", "out", "net", "seen" }

local V = {}
local sortID, desc             -- nil: you first, then by name
local money = D.Money

local function guard(fn, where) return ns.Guard(fn, "ledger characters " .. where) end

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
    Kit.Gold(b.inn, some(c.inn), money, "VALUE")
    Kit.Gold(b.out, some(c.out), money, "VALUE")
    Kit.Net(b.net, (c.inn ~= 0 or c.out ~= 0) and c.net or nil, money)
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
        { "Last seen", c.isMe and "now" or c.lastSeen and Maths.When(c.lastSeen) or "not known yet" },
    }
    if V.picked == c.charKey then lines[#lines + 1] = "This is the character picked above." end
    lines[#lines + 1] = "Click to see only their gold, right-click for more."
    Kit.Tip(b, c.label, lines, "ANCHOR_RIGHT")
end

-- The rows in their order, and the picked one marked.
local function show(keep)
    sortRows()
    V.table:SetRows(V.rows, keep)
    local at
    for i, row in ipairs(V.rows) do
        if row.c.charKey == V.picked then at = i end
    end
    V.table:Pick(at)
end

---------------------------------------------------------------------------
-- A character
---------------------------------------------------------------------------

-- A source or zone that is picked counts here too, so it stays; `show` would let go of it.
local function openEntries(c)
    LP.Set({ view = "list", char = c.charKey, show = not LP.State().only and "all" or nil, search = "" })
end

local function forget(owner, c)
    local goal = Data.db and Data.db.goal
    local saves = type(goal) == "table" and goal.char == c.charKey
    local shown = D.Ask({
        key = "coffers forget character", owner = owner, title = "Forget " .. c.name .. "?",
        text = "Their gold, items and entries then no longer count anywhere in Coffers. This can't be undone."
            .. (saves and " Your savings goal then counts all characters." or "")
            .. " If you log in on " .. c.name .. " again, Coffers starts over with them.",
        yes = "Forget", no = "Keep",
        onYes = function()
            -- LedgerChanged fills the page again
            local ok, why = Data.ForgetChar(c.charKey)
            if not ok then ns.Print("%s", why) end
        end,
    })
    if not shown then ns.Print("Nothing was forgotten. This version of DaylightUI can't ask you first.") end
end

local function rowMenu(b, c)
    local keys = { "entries", "forget" }
    local words = { entries = "See only their gold", forget = c.isMe and "The one you're on can't be forgotten" or "Forget this character..." }
    API.Menu(b, keys, words, nil, guard(function(key)
        if key == "entries" then return openEntries(c) end
        if not c.isMe then forget(b, c) end
    end, "menu"), 200, { atCursor = true, hints = c.isMe and { forget = true } or nil })
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.table = Kit.LedgerTable(host, {
        head = COLS, rowHeight = { line = ROW_H },
        make = { line = makeRow },
        fill = { line = guard(function(b, row, cols) fillLine(b, row.c, cols) end, "row") },
        key = function(row) return row.c.charKey end,
        onSort = guard(function(id, down)
            sortID, desc = id, down
            show(true)
        end, "sort"),
        onClick = guard(function(b, row, _, button)
            if button == "RightButton" then return rowMenu(b, row.c) end
            openEntries(row.c)
        end, "click"),
        onEnter = guard(rowTip, "tooltip"),
        onLeave = guard(Kit.HideTip, "tooltip"),
    })
    V.total = Kit.TotalLine(host, makeRow)
    V.total:EnableMouse(true)
    Kit.AddTip(V.total, function() return V.between and "Total" end, function() return V.between end, "ledger characters total")
    V.empty = Kit.EmptyNote(V.table)
    V.alone = Kit.NoteCard(host)
    V.alone:SetPoint("TOPLEFT", V.table.view, "TOPLEFT", 0, -ROW_H - 6)
end

local function fill(host, s)
    V.picked = s.char
    local chars, labels = Kit.Chars(), {}
    for _, c in ipairs(chars) do labels[c.charKey] = c.label end
    local range, room = LP.Range(), Kit.Size(host) - 2 * LP.EDGE
    -- Not the sum of the rows: gold between them counts for each, and not for all together.
    local all = Ledger.Totals(nil, range, LP.Filter())
    local sum = { total = true, label = "Total", gold = 0, inn = all.inn, out = all.out, net = all.net, seen = "" }
    local named, seen, inn, out = Kit.Wide("Total", "body"), 0, 0, 0
    local most = { inn = all.inn, out = all.out }
    V.rows = {}
    for i, c in ipairs(Ledger.PerChar(range, LP.Filter())) do
        c.label = (labels[c.charKey] or c.name) .. (c.isMe and " (you)" or "")
        c.seen = c.isMe and "Now" or c.lastSeen and Maths.Ago(c.lastSeen) or "-"
        named, seen = math.max(named, Kit.Wide(c.label, "body")), math.max(seen, Kit.Wide(c.seen))
        sum.gold, inn, out = sum.gold + (c.gold or 0), inn + c.inn, out + c.out
        most.inn, most.out = math.max(most.inn, c.inn), math.max(most.out, c.out)
        V.rows[i] = { kind = "line", c = c, nr = i }
    end
    -- Gold on its way is spent already and not earned yet, so either side can differ.
    V.between = (inn ~= sum.inn or out ~= sum.out)
        and "Gold you mailed from one to the other counts for each of them, but not in the total." or nil
    money = Kit.GoldCols(COLS, { gold = sum.gold, inn = most.inn, out = most.out, net = math.max(most.inn, most.out) },
        { name = named, seen = seen }, room)
    show()
    local alone = #V.rows == 1
    V.alone:SetShown(alone)
    if alone then
        V.alone:SetWidth(room)
        V.alone:Set("Your other characters show up here once you've logged in on each of them with Coffers on.")
    end
    local any = #V.rows > 0
    V.total.SetOn(any)
    if any then fillLine(V.total, sum, Kit.LedgerCols(V.table, host)) end
    V.empty:SetShown(not any)
    if not any then
        V.empty:SetText("No characters here yet.")
        ink(V.empty, "LABEL")
    end
end

LP.AddView("chars", {
    text = "Characters", tip = "Each of your characters on one line.",
    build = build, fill = fill, filter = "only", days = true,
    words = function()
        local n = #V.rows
        return n == 1 and "1 character" or Kit.Count(n) .. " characters", { "Every character on this auction house.",
            LP.State().only and "Earned, spent and net are only of what's picked above." or nil }
    end,
    hint = function() return #V.rows > 1 and "Click a character to see only their gold" or nil end,
})
