-- EmberSoul Coffers: the List view of the Ledger page (GPL-3.0, see Core.lua).
--
-- Every coin that came or went: bars by day, the entries, and at the right the totals by
-- source or by zone. A click on a bar shows only its days, a click on a source or zone only
-- its entries, a click on an entry with an item opens that item's prices. A right-click has
-- the rest: put the item on your own list (Items), move the entry to another source, give it a note.
--
-- The bars keep the whole range and light the picked days; the entries and the totals are of
-- those days. The search box and the smallest amount only hide entries, and the bottom line
-- says how many are left. Loot of one character, hour and zone is one line that opens up,
-- and so are vendor sales and expenses of one kind made close together. Archived entries are
-- loaded by the link in the bottom line. Also the boxes for a note and with the entries as
-- text to copy.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Charts, Maths, Window, LP = ns.Charts, ns.Maths, ns.Window, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local CHART_H = 121
local TABLE_Y, TAGS_Y = 126, 127   -- the table's heading, and above it the names of what is picked
local SEARCH_Y, SPLIT_Y, TOTALS_Y = 1, 36, 72   -- the right column: the search, its dropdown, the totals
local ROW_H = 28
local BAR_ROW = 24
local OUT = 4                  -- a picked row's light reaches this far out
local INDENT = 12              -- how far the entries of an opened group are set in
local SIGN_W = 14              -- the plus or minus of a group
local MOST_BARS = 92           -- more days than this: a bar stands for a week or more
local COPY_MOST = 1000         -- entries at a time in the copy box; more would stall the game
local TYPING = 0.25            -- seconds without a key before the search starts
local ASK_MOST = 50            -- item names asked from the game in one go
local SAID = 6                 -- seconds an answer stays in the bottom line
local MONEY = { sign = true, pad = true }
local SEP = "  \194\183  "

-- What the smallest amount can be, in copper.
local LEAST = { { 0, "Any" }, { 1000, "10 silver" }, { 10000, "1 gold" }, { 100000, "10 gold" }, { 1000000, "100 gold" },
    { 10000000, "1,000 gold" } }
-- What gold mostly comes from and goes to: listed in grey while a side has nothing.
local USUAL = { ["in"] = { "ahSale", "vendorSale", "loot", "quest", "mailPlayer" },
    out = { "ahBuy", "repair", "ahDeposit", "travel", "training" } }

local NOT_RECORDED = "Entries from before zones were recorded, and gold that came or went while Coffers wasn't watching."

local state                    -- LP.State(), from the last fill
local V = { list = {}, seen = 0, by = "source" }   -- the pieces; by: what the totals are split by
local open = {}                -- the entries whose group is open, by markKey
local CLOSE = 300               -- sales and expenses at most this many seconds apart are one line

local loading = false          -- archived entries are being loaded
local said                     -- an answer for the bottom line

local function guard(fn, where) return ns.Guard(fn, "ledger list " .. where) end

---------------------------------------------------------------------------
-- Bars by day
---------------------------------------------------------------------------

local function paintBars()
    local points = Ledger.DayPoints(state.char, LP.Whole() or Maths.Days(state.char, nil), LP.Filter())
    local per, span = 1, state.span
    if #points > MOST_BARS then per = math.ceil(#points / MOST_BARS / 7) * 7 end
    local bars = {}
    -- Counted back from the last day, so only the oldest bar can be short of days.
    for last = #points, 1, -per do
        local first = math.max(1, last - per + 1)
        local inn, out = 0, 0
        for i = first, last do inn, out = inn + points[i].inn, out + points[i].out end
        local from, to = points[first].x, points[last].x
        table.insert(bars, 1, { from, state.show ~= "out" and inn or nil, state.show ~= "in" and out or nil, from = from, to = to,
            picked = span ~= nil and from <= span.to and to >= span.from })
    end
    V.per = per
    V.chart:Set(bars, { empty = per == 1 and "One bar for each day" or "One bar for " .. (per == 7 and "each week" or "every " .. per / 7 .. " weeks") })
end

local function isLit(bar)
    local span = state.span
    return bar.picked and span and bar.from <= span.from and bar.to >= span.to
end

local function barHint(_, bar)
    if isLit(bar) then return "Click to show everything again" end
    return V.per == 1 and "Click to see its entries" or "Click to see the entries of these days"
end

local function pickBar(_, bar)
    LP.Set({ span = not isLit(bar) and { from = bar.from, to = bar.to } or false })
end

---------------------------------------------------------------------------
-- Totals by source or by zone
---------------------------------------------------------------------------

local function isPicked(key)
    local only = state.only
    if not only then return false end
    if V.by == "zone" then return only.zone == key end
    return only.source == key
end

-- A heading as wide as the words of the rows under it.
local function makeHead(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.head = Kit.Section(f)
    f.head:SetPoint("TOPLEFT", f, "TOPLEFT", OUT, 0)
    f.head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -OUT, 0)
    -- The game draws the 2nd and 3rd coin 0.3 of the text size wider each than it says; past
    -- the heading there are 6 px before the edge that cuts.
    function f.Fit()
        local _, size = f.head.value:GetFont()
        f.head.value:SetPoint("BOTTOMRIGHT", f.head, "BOTTOMRIGHT", -math.max(0, math.ceil(0.6 * (size or 12) - 6)), 4)
    end
    return f
end

local function makeList(role, empty)
    return function(parent)
        return Charts.HBars(parent, { role = role, row = BAR_ROW, max = 40, pad = OUT, empty = empty,
            onClick = guard(function(row)
                if row.picked then return LP.Set({ only = false }) end
                LP.Set({ only = V.by == "zone" and { zone = row.key } or { source = row.key } })
            end, "source") })
    end
end
local makeIn = makeList("GOOD", function()
    local only = state.only
    return "No gold earned" .. (only and only.zone and " in this zone" or only and only.source and " from this source" or " yet") .. "."
end)
local makeOut = makeList("BAD", function()
    local only = state.only
    return "No gold spent" .. (only and only.zone and " in this zone" or only and only.source and " on this" or " yet") .. "."
end)

-- What a list shows -> rows, their sum. The sources of a picked zone and the zones of a
-- picked source are only that one's; what is picked in the list itself leaves out nothing,
-- so another row can be clicked.
local function amounts(dir)
    local zones, only = V.by == "zone", state.only
    if not zones and not (only and only.zone) then
        local rows, total = Maths.Sources(state.char, LP.Range(), dir, { all = true })
        if total <= 0 then
            rows, total = {}, 0
            for i, key in ipairs(USUAL[dir]) do rows[i] = { key = key, value = 0, label = Ledger.SourceLabel(key) } end
        end
        local ever
        for _, r in ipairs(rows) do
            if r.value <= 0 then
                ever = ever or Ledger.Totals(state.char, nil).bySource
                local e = ever[r.key]
                r.text = e and (dir == "in" and e.inn or e.out) > 0 and "none" or "none yet"
            end
        end
        return rows, total
    end
    local filter = only and (zones and only.source or not zones and { zone = only.zone }) or nil
    local t = Ledger.Totals(state.char, LP.Range(), filter)
    local rows, total = {}, 0
    for key, x in pairs(zones and t.byZone or t.bySource) do
        local value = dir == "in" and x.inn or x.out
        if value > 0 then
            total = total + value
            rows[#rows + 1] = { key = key, value = value,
                label = not zones and Ledger.SourceLabel(key) or key ~= "" and key or "Not recorded" }
        end
    end
    table.sort(rows, function(a, b)
        if (a.key == "") ~= (b.key == "") then return b.key == "" end   -- without a zone: last
        if a.value ~= b.value then return a.value > b.value end
        return a.label < b.label
    end)
    return rows, total
end

-- Silver always shows, copper only below one gold; the tooltip has all of it.
local function rowMoney(copper)
    return D.Money(copper >= 10000 and copper - copper % 100 or copper, { pad = true, color = false })
end

local function paintTotals()
    local zones = V.by == "zone"
    V.split.Paint()
    local every = zones and "Click to show every zone again." or "Click to show every source again."
    -- A source and a zone can't be picked together: the click lets the other one go.
    local only = state.only
    local these = zones and only and only.source and "Click to show only these, with every source."
        or not zones and only and only.zone and "Click to show only these, from every zone."
        or "Click to show only these."
    local s = V.stack
    local at = s:Scrolled()
    s:Begin()
    local sides, wide = { { "in", zones and "Earned in" or "Earned from", makeIn },
        { "out", zones and "Spent in" or "Spent on", makeOut } }, 0
    for _, side in ipairs(sides) do
        side.rows, side.total = amounts(side[1])
        for _, r in ipairs(side.rows) do wide = math.max(wide, Kit.Wide(zones and r.label or Kit.Source(r.key))) end
    end
    for _, side in ipairs(sides) do
        local rows, total = side.rows, side.total
        local head = s:Piece("head", makeHead, 22, 18)
        head.head.Put(side[2], total > 0 and D.Money(total, { pad = true, color = false }) or nil, { ink = "VALUE" })
        head.Fit()
        for _, r in ipairs(rows) do
            local short = zones and r.label or Kit.Source(r.key)
            r.picked = isPicked(r.key)
            r.tip = (short ~= r.label and r.label .. ". " or "") .. (r.key == "" and NOT_RECORDED .. " " or "")
                .. (r.value > 0 and "Exactly " .. D.Money(r.value) .. ". " or "")
                .. (r.picked and every or r.value > 0 and these or "")
            r.label = short
            if r.value > 0 then r.text = rowMoney(r.value) end
        end
        local h = math.max(1, #rows) * BAR_ROW
        local list = s:Piece(side[1], side[3], h, 4)
        head:SetWidth(LP.RIGHT + 2 * OUT)      -- the whole column: the light keeps the coins off its edge
        list:SetWidth(LP.RIGHT + 2 * OUT)
        list:Set(rows, wide)
        s:Gap(math.max(0, list:Height() - h))   -- the empty text on two lines
    end
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- What the search and the smallest amount let through
---------------------------------------------------------------------------

-- Small letters, also of the Latin and Cyrillic ones that take two bytes.
local function fold(text)
    text = text:lower()
    if not text:find("[\195\208]") then return text end
    return (text:gsub("\195([\128-\158])", function(c) return "\195" .. string.char(c:byte() + 32) end)
        :gsub("\208([\144-\175])", function(c)
            local b = c:byte()
            return b < 160 and "\208" .. string.char(b + 32) or "\209" .. string.char(b - 32)
        end))
end

-- The words to look for. A pasted item link counts as its name.
local function cleanSearch(text)
    text = type(text) == "string" and text or ""
    return strtrim(text:match("|h%[(.-)%]|h") or text)
end

local asked = {}   -- items whose names were asked for

-- A test for Ledger.Entries, or nil when everything passes. count(copper), if given,
-- gets every entry's amount, and found(copper, source) those of the entries that pass.
local function tester(count, found)
    local least, want = state.least, fold(cleanSearch(state.search))
    if least <= 0 and want == "" and not count then return nil end
    local hits, names, asks = {}, {}, 0
    local function has(text)
        if type(text) ~= "string" then return false end
        local hit = hits[text]
        if hit == nil then
            hit = fold(text):find(want, 1, true) ~= nil
            hits[text] = hit
        end
        return hit
    end
    local function named(itemID)
        local hit = names[itemID]
        if hit ~= nil then return hit end
        local name = C_Item.GetItemNameByID(itemID)
        if ns.IsSecret(name) or type(name) ~= "string" then
            name = nil
            if not asked[itemID] and asks < ASK_MOST then
                asked[itemID], asks = true, asks + 1
                Kit.What({ itemID = itemID })   -- the page is filled again when it has come
            end
        end
        hit = has(name)
        names[itemID] = hit
        return hit
    end
    return function(x)
        if count then count(x.copper, x.source) end
        if least > 0 and math.abs(x.copper) < least then return false end
        local hit = want == "" or x.itemID and named(x.itemID) or has(x.detail) or has(x.note) or has(x.zone)
        if hit and found then found(x.copper, x.source) end
        return hit
    end
end

local function runSearch()
    V.typing = false
    local want = cleanSearch(V.box:GetText())
    if want ~= LP.State().search then LP.Set({ search = want }) end
end

local function typed(text, byPlayer)
    if not V.typing and cleanSearch(text) == LP.State().search then return end   -- put there by paintSearch
    V.typing = true
    ns.Debounce("ledger list search", byPlayer and text ~= "" and TYPING or 0, runSearch, "ledger list search")
end

local function leastWords()
    for _, l in ipairs(LEAST) do
        if l[1] == state.least then return l[2] end
    end
    return D.Money(state.least, { color = false })
end

local function filterPick(host)
    local items = { { key = "least", title = true, text = "SMALLEST AMOUNT" } }
    for _, l in ipairs(LEAST) do items[#items + 1] = { key = l[1], text = l[2] } end
    items[#items + 1] = { key = "lines", title = true, text = "LINES" }
    items[#items + 1] = { key = "group", text = "Group similar entries" }
    return Kit.Pick(host, {
        where = "ledger list filter", w = Kit.SLOT, items = function() return items end, label = function() return "Filter" end,
        checked = function(key)
            if key == "group" then return state.group end
            return key == state.least
        end,
        onPick = function(key)
            if key == "group" then return LP.Set({ group = not state.group }) end
            LP.Set({ least = key })
        end,
        tip = { "The smallest amount hides entries from the list. The graph and the totals still count them.",
            "Grouping puts loot from the same hour and zone on one line. Vendor sales and expenses of the same kind share a line when they were made close together. Auction expenses also have to be for the same item. Click a line to see each entry. While you search, every entry has its own line." },
    })
end

local function paintSearch()
    if not V.typing and cleanSearch(V.box:GetText()) ~= state.search then V.box:SetText(state.search) end
end

---------------------------------------------------------------------------
-- The answer to a click, in the bottom line
---------------------------------------------------------------------------

local function say(text)
    said = text
    LP.Refresh()
    ns.Debounce("ledger list said", SAID, function()
        if not said then return end
        said = nil
        LP.Refresh()
    end, "ledger list answer")
end

local function refuse(owner, why)
    why = why or "That didn't work."
    if not D.Ask({ key = "coffers ledger entry", text = why, yes = "OK", no = false, owner = owner }) then ns.Print("%s", why) end
end

---------------------------------------------------------------------------
-- A note
---------------------------------------------------------------------------

local note   -- made on first use

local function entryWords(e)
    local words = { Maths.When(e.t), Kit.Source(e.source), D.Money(e.copper, { sign = true }) }
    words[#words + 1] = Kit.What(e)
    return table.concat(words, SEP)
end

local function saveNote(text)
    local e = note.entry
    local ok, why = Ledger.Edit(e.charKey, e.ref, { note = text })
    if ok then return note.Close() end
    note.Say(why or "That didn't work.")
end

local function openNote(e)
    if not note then
        note = Kit.Box(V.host.win, { w = 420, h = 184, where = "ledger list note", onEnter = function(edit) saveNote(edit:GetText()) end })
        note.about = newText(note.body, "small")
        note.about:SetPoint("TOPLEFT", note.body, "TOPLEFT", 0, 4)
        note.about:SetPoint("TOPRIGHT", note.body, "TOPRIGHT", 0, 4)
        note.input = note.Input({ hint = "What was it for?", maxLetters = 80 })
        note.input:SetPoint("TOPLEFT", note.body, "TOPLEFT", 0, -20)
        note.input:SetPoint("TOPRIGHT", note.body, "TOPRIGHT", 0, -20)
        note.Button("Save", function() saveNote(note.input:GetText()) end, { main = true })
        note.Button("Cancel", function() note.Close() end)
        note.remove = note.Button("Remove the note", function() saveNote("") end, { left = true })
        note.OnPaint = function() ink(note.about, "LABEL") end
    end
    note.entry = e
    note.SetTitle(e.note and "Change the note" or "Add a note")
    note.about:SetText(entryWords(e))
    note.remove:SetShown(e.note ~= nil)
    note.Open(V.host.win)
    note.input:SetText(e.note or "")
    note.input:SetFocus()
    note.input:HighlightText()
end

---------------------------------------------------------------------------
-- The menu of an entry
---------------------------------------------------------------------------

local function moveTo(owner, e, source)
    if source == e.source then return end
    local ok, why = Ledger.Edit(e.charKey, e.ref, { source = source })
    if not ok then refuse(owner, why) end
end

local function moveMenu(owner, e)
    local keys, words = {}, {}
    for _, s in ipairs(Ledger.SOURCES) do
        if s.key == e.source or s.key == e.was or Ledger.CanMove(s.key, e.copper) then
            keys[#keys + 1], words[s.key] = s.key, s.label
        end
    end
    API.Menu(owner, keys, words, e.source, guard(function(source) moveTo(owner, e, source) end, "move menu"), 180,
        { atCursor = true })
end

local function follow(owner, e)
    local on = Ledger.IsFollowed(e.itemID)
    local name = Kit.What({ itemID = e.itemID })
    local ok
    if on then ok = Ledger.Unfollow(e.itemID) else ok = Ledger.Follow(e.itemID) end
    if ok == false then return refuse(owner, "Nothing can be saved right now.") end
    say(on and "Took off " .. name or "Added " .. name .. ". See Items.")
end

local function entryMenu(owner, e)
    local keys, words = {}, {}
    local function add(key, text) keys[#keys + 1], words[key] = key, text end
    if e.itemID then
        add("prices", "See its prices")
        add("follow", Ledger.IsFollowed(e.itemID) and "Take off my items" or "Add to my items")
    end
    if not e.archived then
        add("move", "Move to another source...")
        if e.was then add("back", "Back to \"" .. Ledger.SourceLabel(e.was) .. "\"") end
        add("note", e.note and "Change the note..." or "Add a note...")
    end
    if #keys == 0 then return end
    API.Menu(owner, keys, words, nil, guard(function(key)
        if key == "prices" then return Window.Open("prices", { itemID = e.itemID }) end
        if key == "follow" then return follow(owner, e) end
        if key == "move" then return moveMenu(owner, e) end
        if key == "back" then return moveTo(owner, e, e.was) end
        openNote(e)
    end, "entry menu"), 180, { atCursor = true })
end

---------------------------------------------------------------------------
-- The rows: entries, groups, and what the list ends with
---------------------------------------------------------------------------

local hours = {}   -- a quarter of an hour -> the player's hour it is in

local function hourOf(t)
    local quarter = math.floor(t / 900)
    local hour = hours[quarter]
    if not hour then
        hour = date("%Y-%m-%d %H", t)
        hours[quarter] = hour
    end
    return hour
end

local function under(t, key)
    local v = t[key]
    if not v then
        v = {}
        t[key] = v
    end
    return v
end

-- One visit to a vendor: every entry soon after the one before, whatever the clock says.
local function isClose(g, e) return math.abs(g.last - e.t) <= CLOSE end

-- What may be grouped -> whether entry e, the next older one, still belongs to group g.
-- Of what goes both ways (mail, trades) every entry keeps its own line.
local GROUPS = { loot = function(g, e) return g.hour == hourOf(e.t) end, vendorSale = isClose }
for _, s in ipairs(Ledger.SOURCES) do
    if s.dir == "out" then GROUPS[s.key] = isClose end
end

-- A group stays open while any entry it was opened with is in it: its oldest one can be
-- moved to another source, and older ones can be loaded.
local function markKey(e)
    return table.concat({ e.charKey, e.source, e.zone or "", e.itemID or e.detail or "", e.t }, "|")
end

local function isOpen(g)
    if next(open) == nil then return false end
    for _, e in ipairs(g.members) do
        if open[markKey(e)] then return true end
    end
    return false
end

-- The rows of V.list, newest first. A row is the entry itself, or a group { members,
-- copper, ... } of one character, zone and source, in the place of its newest entry. What an
-- entry was about (its item, or who the mail went to) is the same in all of a group.
local function entryRows()
    local rows = {}
    V.grouped = false
    local list, by = V.list, {}
    local group = state.group and state.search == ""
    for _, e in ipairs(list) do
        e.inside = nil
        local belongs = group and GROUPS[e.source]
        if belongs then
            local newest = under(under(under(by, e.charKey), e.source), e.zone or "")
            local about = e.itemID or e.detail or ""
            local g = newest[about]
            if not g or not belongs(g, e) then
                g = { members = {}, copper = 0, t = e.t, charKey = e.charKey, zone = e.zone, source = e.source, hour = hourOf(e.t),
                    about = { itemID = e.itemID, detail = e.detail, qty = 0 } }
                newest[about] = g
            end
            g.members[#g.members + 1] = e
            g.copper = g.copper + e.copper
            -- How many in all, unless one of them doesn't say.
            g.about.qty = g.about.qty and e.qty and g.about.qty + e.qty or nil
            g.last = e.t
            e.inside = g
        end
    end
    for _, e in ipairs(list) do
        local g = e.inside
        if g and #g.members < 2 then e.inside, g = nil, nil end
        if not g then
            e.dim = e.archived and not e.itemID or nil   -- nothing a click could do
            rows[#rows + 1] = e
        elseif g.members[1] == e then
            V.grouped = true
            g.open = isOpen(g)
            -- By the oldest entry, which stays the same while more come in.
            g.key = table.concat({ g.charKey, g.source, g.source == "loot" and g.hour or g.last, g.zone or "",
                g.about.itemID or g.about.detail or "" }, "|")
            rows[#rows + 1] = g
            if g.open then
                for _, x in ipairs(g.members) do
                    x.dim = x.archived and not x.itemID or nil
                    rows[#rows + 1] = x
                end
            end
        end
    end
    return rows
end

-- What comes under the last entry.
local function addTail(rows)
    local info = V.info
    if info.bad > 0 then
        rows[#rows + 1] = { kind = "tail", dim = true,
            text = Kit.Count(info.bad) .. " archived entries can't be read. They are kept as they are." }
    elseif V.gone and #V.list > 0 then
        rows[#rows + 1] = { kind = "tail", dim = true, text = "Older entries are no longer kept, but the bars and totals still count them." }
    end
    if V.stuck and #V.list > 0 then
        rows[#rows + 1] = { kind = "tail", dim = true, text = "Older entries can't be archived right now, so they all stay here." }
    end
end

-- What a row is known by after the list was read again.
local function rowKey(row)
    if row.members then return row.key end
    if row.kind == "tail" then return nil end
    return table.concat({ row.charKey, row.t, row.was or row.source, row.copper, row.itemID or "", row.detail or "" }, "|")
end

local paintRows

local function loadOlder()
    if loading then return end
    -- ArchiveChanged fills the page again when it is done.
    loading = Ledger.LoadOlder(state.char, LP.Range(), nil, function() loading = false end)
    LP.Refresh()
end

local function toggle(g)
    local mark = not g.open or nil
    for _, e in ipairs(g.members) do open[markKey(e)] = mark end
    paintRows(true)
end

---------------------------------------------------------------------------
-- The table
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

local CELLS = { "when", "who", "source", "detail", "amount" }

local function makeRow(b)
    for _, id in ipairs({ "when", "who", "source" }) do b[id] = newText(b, "small") end
    b.detail = newText(b, "body")
    b.amount = newText(b, "body", "RIGHT")
    b.times = newText(b, "body", "RIGHT")
    b.mark = newText(b, "small", "RIGHT")
    b.sign = newText(b, "body")
    b.thread = b:CreateTexture(nil, "ARTWORK")   -- joins the entries of an opened group
    b.thread:SetWidth(2)
end

local function put(fs, b, x, w)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "LEFT", x, 0)
    fs:SetWidth(math.max(1, w))
end

-- What was done to an entry, in a word or two.
local function markOf(row)
    if row.members then
        local n = 0
        for _, x in ipairs(row.members) do
            if x.note then n = n + 1 end
        end
        return n > 0 and n .. (n == 1 and " note" or " notes") or nil
    end
    if row.was and row.note then return "moved, note" end
    return row.was and "moved" or row.note and "note" or nil
end

local function fillRow(b, row, cols)
    Kit.Lay(b, cols, CELLS)
    b.when:SetText(Maths.When(row.t))
    ink(b.when, "LABEL")
    b.thread:SetShown(row.inside ~= nil)
    if row.inside then
        put(b.when, b, cols.when.x + INDENT, cols.when.w - INDENT)
        local c = API.Colors().LABEL
        b.thread:SetColorTexture(c[1], c[2], c[3], 0.35)
        b.thread:ClearAllPoints()
        b.thread:SetPoint("TOPLEFT", b, "TOPLEFT", cols.when.x + 3, 0)
        b.thread:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", cols.when.x + 3, 0)
    end
    Kit.Who(b.who, V.who[row.charKey])
    b.source:SetText(Kit.Source(row.source))
    ink(b.source, "TEXT")

    local x, w = cols.detail.x, cols.detail.w
    local mark = markOf(row)
    local wide
    -- Without room for all of it only the first word stays, then nothing: the tooltip has it all.
    for _, try in ipairs(mark and { mark, mark:match("^%a+") or mark } or {}) do
        mark, wide = try, Kit.Wide(try) + 1
        if w - wide - 8 >= 2 * SIGN_W then break end
        mark = nil
    end
    b.mark:SetShown(mark ~= nil)
    if mark then
        b.mark:SetText(mark)
        ink(b.mark, "LABEL")
        put(b.mark, b, x + w - wide, wide)
        w = w - wide - 8
    end
    b.sign:SetShown(row.members ~= nil)
    b.times:Hide()
    local name, times = Kit.WhatParts(row.about or row)
    local what = Kit.What(row.about or row)
    if row.members then
        b.sign:SetText(row.open and "\226\128\147" or "+")
        ink(b.sign, "TEXT")
        put(b.sign, b, x, SIGN_W)
        x, w = x + SIGN_W, w - SIGN_W
        local count = #row.members .. " times"
        name = name and count .. ", " .. name
        what = what and count .. ", " .. what or row.zone and count .. ", " .. row.zone or count
    else
        what = what or row.note
    end
    -- Too long: the name is cut, and how many there were stays behind it.
    if times and Kit.Wide(what, "body") > w then
        wide = Kit.Wide(times, "body")
        what = name
        b.times:SetText(times)
        ink(b.times, "VALUE")
        put(b.times, b, x + w - wide, wide)
        b.times:Show()
        w = w - wide - 4
    end
    b.detail:SetText(what or row.zone or "-")
    ink(b.detail, what and "VALUE" or row.zone and "LABEL" or "OFF")
    put(b.detail, b, x, w)
    Kit.Amount(b.amount, row.copper, MONEY)
end

local function makeTail(b)
    b.text = newText(b, "small", "CENTER")
    b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.text:SetPoint("RIGHT", b, "RIGHT", -4, 0)
end

local function fillTail(b, row)
    b.text:SetText(row.text)
    ink(b.text, "LABEL")
end

local function addLine(text, role)
    local c = API.Colors()[role or "TEXT"]
    GameTooltip:AddLine(text, c[1], c[2], c[3], true)
end

local function groupTip(b, g)
    local most = 0
    for _, x in ipairs(g.members) do most = math.max(most, math.abs(x.copper)) end
    local lines = {
        { "Together", D.Money(g.copper, { sign = true }) },
        { "Largest", D.Money(most) },
        { "First", Maths.When(g.members[#g.members].t) },
        { "Last", Maths.When(g.t) },
        { "Character", V.who[g.charKey] and V.who[g.charKey].label or "?" },
        { "Zone", g.zone or "Not recorded" },
        g.open and "Click to put them on one line again." or "Click to see each of them.",
    }
    local what = Kit.What(g.about)
    if what then table.insert(lines, 1, { g.about.itemID and "Item" or "Detail", what }) end
    Kit.Tip(b, Ledger.SourceLabel(g.source) .. ", " .. #g.members .. " times", lines, "ANCHOR_RIGHT")
end

local function rowTip(b, row)
    if row.members then return groupTip(b, row) end
    if row.kind == "tail" then return end
    Kit.EntryTip(b, row)
    if row.zone then addLine("In " .. row.zone .. ".") end
    if row.was then addLine("Moved from " .. Ledger.SourceLabel(row.was) .. ".") end
    if row.note then addLine("Note: " .. row.note, "VALUE") end
    if row.archived then addLine("Archived entries can't be changed.", "LABEL") end
    if row.itemID then
        addLine("Click to see its prices. Right-click for more.", "LABEL")
    elseif not row.archived then
        addLine("Click to move it or add a note.", "LABEL")
    end
    GameTooltip:Show()
end

local function clicked(b, row, _, button)
    if row.members then return toggle(row) end
    if button ~= "RightButton" then
        if row.itemID and IsModifiedClick("CHATLINK") then return end   -- its name went to the search box
        if row.itemID then return Window.Open("prices", { itemID = row.itemID }) end
    end
    Kit.HideTip(b)
    entryMenu(b, row)
end

-- Two tables, with and without the Character column. Only one shows, and each is
-- made when it is first wanted.
local function tableFor(several)
    local key = several and "several" or "one"
    local other = V.tables[several and "one" or "several"]
    if other then other.box:Hide() end
    local t = V.tables[key]
    if not t then
        local box = CreateFrame("Frame", nil, V.host)
        box:SetPoint("BOTTOMRIGHT", V.host, "BOTTOMRIGHT", -(LP.RIGHT + LP.BETWEEN), 0)
        t = { box = box, cols = columns(several) }
        t.list = D.Table(box, {
            head = t.cols, top = 0, bottom = 0,
            rowHeight = { line = ROW_H, tail = ROW_H }, make = { line = makeRow, tail = makeTail },
            fill = { line = fillRow, tail = fillTail },
            link = function(row) return row.itemID and (select(2, C_Item.GetItemInfo(row.itemID))) or nil end,
            key = rowKey,
            onClick = guard(clicked, "row"),
            onEnter = guard(rowTip, "row tooltip"),
            onLeave = guard(Kit.HideTip, "row tooltip"),
        })
        t.empty = API.Text(t.list.view, "body", "CENTER")
        t.empty:SetPoint("LEFT", t.list.view, "LEFT", 30, 30)
        t.empty:SetPoint("RIGHT", t.list.view, "RIGHT", -30, 30)
        t.empty:SetWordWrap(true)
        t.all = Kit.Link(t.list.view, "Search all time", function() LP.Set({ days = 0 }) end, nil, "ledger list search all")
        t.all:SetPoint("TOP", t.empty, "BOTTOM", 0, -8)
        V.tables[key] = t
    end
    if t.y ~= V.tableY then
        t.y = V.tableY
        t.box:SetPoint("TOPLEFT", V.host, "TOPLEFT", 0, -t.y)
    end
    t.box:Show()
    return t
end

local function emptyText()
    if V.seen > 0 then
        local text = state.search ~= "" and "Nothing found for \"" .. state.search .. "\"." or "No entry is as large as " .. leastWords() .. "."
        if state.search ~= "" and state.least > 0 then text = text .. " Amounts under " .. leastWords() .. " are hidden." end
        if V.waiting > 0 then text = text .. " Archived entries are looked through once you load them below." end
        return text
    end
    if V.waiting > 0 then return "These entries are archived. Load them below to see them." end
    if V.any and V.info.bad > 0 then return "These entries can't be shown, but the bars and totals still count them." end
    if V.any then return "Older entries are no longer kept, but the bars and totals still count them." end
    return LP.EmptyText()
end

-- The rows of what paintTable found. keep: the list stays where it was scrolled.
paintRows = function(keep)
    local rows, most = entryRows(), 0
    for _, row in ipairs(rows) do most = math.max(most, math.abs(row.copper)) end
    addTail(rows)
    local t = tableFor(V.several)
    -- Times and amounts are whole at every text size; the Detail column gives up the room.
    Kit.Least(t.cols, { when = Kit.Wide("Yesterday 08:08") + (V.grouped and INDENT or 0), amount = Kit.MoneyWide(most, "body", MONEY) })
    t.list:SetRows(rows, keep)
    t.empty:SetShown(#V.list == 0)
    if #V.list == 0 then
        t.empty:SetText(emptyText())
        ink(t.empty, "LABEL")
    end
    t.all:SetShown(#V.list == 0 and state.search ~= "" and (state.days > 0 or state.span ~= nil))
end

-- Whether entries over the limit had to stay because packing them doesn't work.
local function isStuck(chars)
    if V.info.works then return V.info.stuck == true end
    for _, c in ipairs(chars) do
        if (not state.char or c.charKey == state.char) and Ledger.ArchiveInfo(c.charKey).kept > Data.LedgerKeep() then return true end
    end
    return false
end

local function paintTable()
    local chars, range, filter = Kit.Chars(), LP.Range(), LP.Filter()
    V.who = {}
    for _, c in ipairs(chars) do V.who[c.charKey] = c end
    V.several = #chars > 1 and not state.char
    local t = Ledger.Totals(state.char, range, filter)
    V.any = t.inn > 0 or t.out > 0
    V.info = Ledger.ArchiveInfo(state.char, range)
    V.stuck = isStuck(chars)
    V.waiting = V.any and V.info.waiting or 0   -- nothing to find in them otherwise
    -- With all time and the whole archive on show, gold without an entry is from one that is gone.
    local whole = range == nil and V.any and V.waiting == 0 and V.info.bad == 0
    -- Gold between your own characters is listed for all of them, but isn't in their totals.
    local own = not state.char and filter ~= "mailOwn"
    local sum, inn, out, least, hits = 0, 0, 0, state.least, { inn = 0, out = 0 }
    V.list, V.seen = Ledger.Entries(state.char, range, filter, tester((whole or least > 0) and function(copper, source)
        if own and source == "mailOwn" then return end
        sum = sum + math.abs(copper)
        if copper >= least then inn = inn + copper elseif -copper >= least then out = out - copper end
    end or nil, function(copper, source)
        if own and source == "mailOwn" then return end
        if copper > 0 then hits.inn = hits.inn + copper else hits.out = hits.out - copper end
    end))
    V.hits = state.search ~= "" and hits or nil
    V.gone = whole and sum < t.inn + t.out
    V.sum = least > 0 and { inn = inn, out = out, net = inn - out } or nil
    paintRows()
end

---------------------------------------------------------------------------
-- The entries as text
---------------------------------------------------------------------------

-- The entries in the list one by one, also those of a closed group. More than fits at once:
-- a part at a time.
local function copyText(part)
    local all = #V.list
    if all == 0 then return nil end
    local first = (part - 1) * COPY_MOST + 1
    local last = math.min(all, first + COPY_MOST - 1)
    if all <= COPY_MOST then return Ledger.CopyText(state.char, LP.Range(), LP.Filter(), V.list) end
    local list = {}
    for i = first, last do list[#list + 1] = V.list[i] end
    return Ledger.CopyText(state.char, LP.Range(), LP.Filter(), list),
        "These are entries " .. Kit.Count(first) .. " to " .. Kit.Count(last) .. " of " .. Kit.Count(all) .. ", newest first.",
        math.ceil(all / COPY_MOST)
end

local copy   -- the box while it was opened from here

local function openCopy() copy = Kit.CopyBox(V.host.win, "Ledger as text", copyText) end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.host, V.tables = host, {}
    V.chart = Charts.Bars(host, { height = CHART_H, legend = false, frame = true, hint = barHint, onClick = pickBar,
        up = { role = "GOOD", label = "Earned" }, down = { role = "BAD", label = "Spent" },
        xText = function(day, bar, full)
            if full then return bar.from == bar.to and LP.Units.Name(day, day) or Kit.DayText(bar.from, bar.to) end
            return Kit.DayText(day)
        end })
    V.chart:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, 0)
    V.chart:SetPoint("TOPRIGHT", host, "TOPRIGHT", -(LP.RIGHT + LP.BETWEEN + EDGE), 0)

    V.box = API.Input(host, { search = true, itemNames = true, hint = "Search entries", height = Kit.H, onChange = guard(typed, "search box") })
    V.box:SetPoint("TOPRIGHT", host, "TOPRIGHT", -EDGE, -SEARCH_Y)
    V.box:SetWidth(LP.RIGHT)
    Kit.AddTip(V.box, "Search entries", "Finds items, players, quests, zones and notes. Shift-click an item to put its name here.", "ledger list search tooltip")
    D.LinkBox(V.box)

    V.split = Kit.Pick(host, {
        where = "ledger list totals", w = Kit.SLOT, current = function() return V.by end,
        items = function() return { { key = "source", text = "By source" }, { key = "zone", text = "By zone" } } end,
        tip = function() return V.by == "zone" and "Where you were when the gold came or went." or "What the gold came from and went to." end,
        onPick = function(by)
            V.by = by
            V.stack:ScrollTo(0)
            paintTotals()
        end,
    })
    V.split:SetPoint("TOPLEFT", host, "TOPRIGHT", -EDGE - LP.RIGHT, -SPLIT_Y)

    local side = CreateFrame("Frame", nil, host)
    side:SetPoint("TOPLEFT", host, "TOPRIGHT", -EDGE - LP.RIGHT - OUT, -TOTALS_Y)
    side:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE + OUT + 2, 4)   -- its scroll bar is right of that
    V.stack = D.Stack(side, { top = 0, bottom = 0, side = 0 })
end

local function fill(_, s)
    state = s
    if s.only ~= V.only then   -- a new pick: the list it is from
        V.only = s.only
        if s.only then V.by = s.only.zone and "zone" or "source" end
    end
    local tags = LP.Tags(TAGS_Y)
    V.tableY = TABLE_Y + tags
    paintBars()
    paintTotals()
    paintSearch()
    paintTable()
    if copy and copy.IsOpen() and copy.ask == copyText then copy.Refill() end
end

local function words()
    local info, shown = V.info, #V.list
    local tip = { "Each character keeps its newest " .. Kit.Count(Data.LedgerKeep()) .. " entries here. "
        .. (info.works and not V.stuck and "Older ones are archived." or "Older ones can't be archived right now, so they stay here too."),
        info.works and not V.stuck and "All your characters together keep up to " .. Kit.Count(Data.KEEP_ALL) .. ". Past that, the oldest of the others go first." or nil }
    if info.archived > 0 then
        tip[#tip + 1] = { "Archived", Kit.Count(info.archived) }
        if info.loaded > 0 then tip[#tip + 1] = { "Of these loaded", Kit.Count(info.loaded) } end
    end
    if shown < V.seen then
        tip[#tip + 1] = Kit.Count(V.seen - shown) .. " are hidden by " .. (state.search == "" and "the smallest amount"
            or state.least > 0 and "the search and the smallest amount" or "the search") .. "."
    end
    if V.hits and shown > 0 then
        tip[#tip + 1] = { "Earned in these entries", D.Money(V.hits.inn) }
        tip[#tip + 1] = { "Spent in these entries", D.Money(V.hits.out) }
        tip[#tip + 1] = { "Net", D.Money(V.hits.inn - V.hits.out, { sign = true }) }
    end
    tip[#tip + 1] = "The graph and the totals count everything."
    if said then return said, tip end
    local text
    if shown < V.seen then
        text = Kit.Count(shown) .. " of " .. Kit.Count(V.seen) .. (V.seen == 1 and " entry" or " entries")
    else
        text = shown == 0 and "No entries" or shown == 1 and "1 entry" or Kit.Count(shown) .. " entries"
    end
    return text .. (V.grouped and ", some grouped" or ""), tip, text
end

-- The link behind the number of entries, while the archive has some of this range.
local function older()
    if loading then return { text = "Loading older entries...", off = true } end
    if V.waiting == 0 then return nil end
    return { text = "Load older entries (" .. Kit.Count(V.waiting) .. ")", onClick = loadOlder, tip = {
        "Brings back the newest " .. Kit.Count(math.min(5000, V.waiting)) .. " of the " .. Kit.Count(V.waiting) .. " archived entries.",
        "You can read, search and copy them, not change them. They are let go when the window closes.",
    } }
end

LP.AddView("list", {
    text = "List", tip = "Every entry, with bars by day and totals by source and zone.",
    build = build, fill = fill, words = words, more = older,
    days = true, tags = true, session = true,
    controls = function(host) return LP.ShowPick(host), filterPick(host) end,
    sum = function() return V.sum end,
    hint = "Right-click an entry to move it or add a note",
    leave = function()
        said = nil
        if copy and copy.ask == copyText then copy.Close() end
        if note then note.Close() end
    end,
    bottom = function()
        if #V.list == 0 then return {} end
        return { { text = "Copy as text", onClick = openCopy,
            tip = "These entries as plain text, for a note or a spreadsheet. Grouped entries are written out one by one." } }
    end,
    signals = { "ArchiveChanged" },
})
