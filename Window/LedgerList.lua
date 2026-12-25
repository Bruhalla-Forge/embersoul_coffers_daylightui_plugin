-- EmberSoul Coffers: the List view of the Ledger page (GPL-3.0, see Core.lua).
--
-- Every coin that came or went: bars by day, totals by source or by zone, and the
-- entries. A click on a source or zone shows only its entries, a click on an entry
-- with an item opens that item's prices, a right-click has the rest: follow the item,
-- move the entry to another source, give it a note.
--
-- The bars and totals follow the chips at the top of the page. The search box and the
-- smallest amount only hide entries, and the bottom line says how many. Small loot of
-- one character, hour and zone is one line that opens up. Archived entries are loaded
-- by the last line of the list. Also the box with the entries as text to copy, and the
-- box for a note.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Charts, Maths, Window, LP = ns.Charts, ns.Maths, ns.Window, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local SIDE_W = 280             -- the totals' column
local SIDE_TOP = 32            -- the two chips over the totals
local CHART_H = 118
local TOOLS_Y = CHART_H + 8    -- the search box and its chips
local TABLE_Y = TOOLS_Y + 32
local SEARCH_W, SEARCH_LEAST = 240, 120
local ROW_H = 28
local BAR_ROW = 24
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
local LEAST = { 0, 10, 100, 1000, 10000, 100000 }
local LEAST_TEXT = { [0] = "Any amount", [10] = "10 copper", [100] = "1 silver", [1000] = "10 silver",
    [10000] = "1 gold", [100000] = "10 gold" }

local NOT_RECORDED = "Entries from before zones were recorded, and gold that came or went while Coffers wasn't watching."

local state                    -- LP.State(), from the last fill
local V = { list = {}, seen = 0, by = "source" }   -- the pieces; by: what the totals are split by
local open = {}                -- the groups of loot that are open, by their key
local loading = false          -- archived entries are being loaded
local said                     -- an answer for the bottom line

local function guard(fn, where) return ns.Guard(fn, "ledger list " .. where) end

---------------------------------------------------------------------------
-- Bars by day
---------------------------------------------------------------------------

local function paintBars()
    local points = Ledger.DayPoints(state.char, LP.Range() or Maths.Days(state.char, nil), LP.Filter())
    local per = 1
    if #points > MOST_BARS then per = math.ceil(#points / MOST_BARS / 7) * 7 end
    local bars = {}
    -- Counted back from the last day, so only the oldest bar can be short of days.
    for last = #points, 1, -per do
        local first = math.max(1, last - per + 1)
        local inn, out = 0, 0
        for i = first, last do inn, out = inn + points[i].inn, out + points[i].out end
        table.insert(bars, 1, { points[first].x, state.show ~= "out" and inn or nil, state.show ~= "in" and out or nil })
    end
    V.chart:Set(bars)
    V.per:SetText(per == 1 and "" or per == 7 and "Each bar is one week, starting on the date shown"
        or "Each bar is " .. per / 7 .. " weeks, starting on the date shown")
    ink(V.per, "LABEL")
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

local function makeList(role, empty)
    return function(parent)
        return Charts.HBars(parent, { role = role, row = BAR_ROW, max = 40, empty = empty,
            onClick = guard(function(row)
                if isPicked(row.key) then return LP.Set({ only = false }) end
                LP.Set({ only = V.by == "zone" and { zone = row.key } or { source = row.key } })
            end, "source") })
    end
end
local makeIn = makeList("GOOD", "Nothing earned in this range yet.")
local makeOut = makeList("BAD", "Nothing spent in this range yet.")

-- What a list shows -> rows, their sum. The sources of a picked zone and the zones of a
-- picked source are only that one's; what is picked in the list itself leaves out nothing,
-- so another row can be clicked.
local function amounts(dir)
    local zones, only = V.by == "zone", state.only
    if not zones and not (only and only.zone) then
        return Maths.Sources(state.char, LP.Range(), dir, { all = true })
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

local function paintTotals()
    local zones = V.by == "zone"
    V.split.Pick(V.by)
    V.split.Lay(0, 0)
    local every = zones and "Click to show every zone again." or "Click to show every source again."
    -- A source and a zone can't be picked together: the click lets the other one go.
    local only = state.only
    local these = zones and only and only.source and "Click to show only these, with every source."
        or not zones and only and only.zone and "Click to show only these, from every zone."
        or "Click to show only these."
    local s = V.stack
    local at = s:Scrolled()
    s:Begin()
    for _, side in ipairs({ { "in", zones and "Earned in" or "Earned from", makeIn },
            { "out", zones and "Spent in" or "Spent on", makeOut } }) do
        local rows, total = amounts(side[1])
        s:Section(side[2], { value = D.Money(total) })
        for _, r in ipairs(rows) do
            local short = zones and r.label or Kit.Source(r.key)
            r.tip = (short ~= r.label and r.label .. ". " or "") .. (r.key == "" and NOT_RECORDED .. " " or "")
                .. (r.value > 0 and "Exactly " .. D.Money(r.value) .. ". " or "")
                .. (isPicked(r.key) and every or these)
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
-- gets every entry's amount.
local function tester(count)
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
        if count then count(x.copper) end
        if least > 0 and math.abs(x.copper) < least then return false end
        return want == "" or x.itemID and named(x.itemID) or has(x.detail) or has(x.note) or has(x.zone)
    end
end

local function runSearch()
    V.typing = false
    local want = cleanSearch(V.box:GetText())
    if want ~= LP.State().search then LP.Set({ search = want }) end
end

local function typed(text, byPlayer)
    if not V.typing and cleanSearch(text) == LP.State().search then return end   -- put there by paintTools
    V.typing = true
    ns.Debounce("ledger list search", byPlayer and text ~= "" and TYPING or 0, runSearch, "ledger list search")
end

local function leastMenu(owner)
    API.Menu(owner, LEAST, LEAST_TEXT, state.least, guard(function(copper) LP.Set({ least = copper }) end, "least menu"), 130)
end

local function leastWords() return LEAST_TEXT[state.least] or D.Money(state.least, { color = false }) end

local function paintTools()
    if not V.typing and cleanSearch(V.box:GetText()) ~= state.search then V.box:SetText(state.search) end
    V.least.text:SetText((state.least > 0 and "At least " or "") .. leastWords())
    V.least.FitWidth()
    V.least.SetOn(state.least > 0)
    V.group.FitWidth()
    V.group.SetOn(state.group)
    local room = Kit.Size(V.host) - SIDE_W - 3 * EDGE - V.least:GetWidth() - V.group:GetWidth() - 12
    local wide = math.max(SEARCH_LEAST, math.min(SEARCH_W, room))
    V.box:SetWidth(wide)
    Kit.Row(V.host, { V.least, V.group }, EDGE + wide + 6, TOOLS_Y)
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
-- A small box over the window, in its size
---------------------------------------------------------------------------

local function makeBox(w, h, title)
    local f = CreateFrame("Frame", nil, UIParent)
    f:Hide()
    f:SetSize(w, h)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    API.Skin(f, {})
    f.title = newText(f, "head")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -14)
    f.title:SetText(title)
    f.hint = newText(f, "small")
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -36)
    f.hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -EDGE, -36)
    f.close = API.Close(f, function() f:Hide() end)
    f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
    function f.Open()
        f:SetScale(V.host:GetEffectiveScale() / UIParent:GetEffectiveScale())
        f:Show()
        f:Raise()
    end
    return f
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
    if ok then return note:Hide() end
    note.hint:SetText(why or "That didn't work.")
    ink(note.hint, "WARN")
end

local function makeNote()
    local f = makeBox(380, 142, "Note")
    f.box = API.Input(f, { hint = "What was it for?", maxLetters = 80 })
    f.box:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -60)
    f.box:SetPoint("TOPRIGHT", f, "TOPRIGHT", -EDGE, -60)
    f.box:SetScript("OnEnterPressed", guard(function(self) saveNote(self:GetText()) end, "save note"))
    f.box:SetScript("OnEscapePressed", function() f:Hide() end)
    f.buttons = {}
    for i, def in ipairs({
        { "Save", function() saveNote(f.box:GetText()) end },
        { "Remove", function() saveNote("") end },
        { "Cancel", function() f:Hide() end },
    }) do
        local b = API.Button(f, def[1], 28)
        b:SetScript("OnClick", guard(def[2], "note button"))
        b.words = def[1]
        f.buttons[i] = b
    end
    function f.Paint()
        ink(f.title, "TITLE")
        ink(f.hint, "LABEL")
    end
    D.Style(f.Paint, "ledger note box")
    return f
end

local function openNote(e)
    note = note or makeNote()
    note.entry = e
    note.Paint()
    note.title:SetText(e.note and "Change the note" or "Add a note")
    note.hint:SetText(entryWords(e))
    note.buttons[2]:SetShown(e.note ~= nil)
    local x = EDGE
    for _, b in ipairs(note.buttons) do
        if b:IsShown() then
            b:SetWidth(math.max(90, Kit.Wide(b.words, "body") + 28))
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", note, "BOTTOMLEFT", x, 14)
            x = x + b:GetWidth() + 8
        end
    end
    note.Open()
    note.box:SetText(e.note or "")
    note.box:SetFocus()
    note.box:HighlightText()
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
    say(on and "Stopped following " .. name or "Following " .. name .. ". See Items.")
end

local function entryMenu(owner, e)
    local keys, words = {}, {}
    local function add(key, text) keys[#keys + 1], words[key] = key, text end
    if e.itemID then
        add("prices", "See its prices")
        add("follow", Ledger.IsFollowed(e.itemID) and "Stop following" or "Follow this item")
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
-- The rows: entries, groups of loot, and what the list ends with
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

-- The rows of V.list. A row is the entry itself, or a group { members, copper, ... } of
-- the loot of one character, hour and zone, in the place of its newest entry.
local function entryRows()
    local rows = {}
    V.grouped = false
    local list, by = V.list, {}
    local group = state.group and state.search == ""
    for _, e in ipairs(list) do
        e.inside = nil
        if group and e.source == "loot" then
            local zones = under(under(by, e.charKey), e.zone or "")
            local hour = hourOf(e.t)
            local g = zones[hour]
            if not g then
                g = { members = {}, copper = 0, t = e.t, charKey = e.charKey, zone = e.zone, source = "loot", hour = hour }
                zones[hour] = g
            end
            g.members[#g.members + 1] = e
            g.copper = g.copper + e.copper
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
            g.key = g.charKey .. "|" .. g.hour .. "|" .. (g.zone or "")
            rows[#rows + 1] = g
            if open[g.key] then
                for _, x in ipairs(g.members) do
                    x.dim = x.archived and true or nil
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
    if loading or V.waiting > 0 then
        rows[#rows + 1] = { kind = "tail", load = true, dim = loading, text = loading and "Loading older entries..."
            or "Load older entries" .. SEP .. Kit.Count(V.waiting) .. " more archived" }
    end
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
    if not loading then return LP.Refresh() end
    paintRows(true)
end

local function toggle(g)
    open[g.key] = not open[g.key] or nil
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
    if row.members then
        b.sign:SetText(open[row.key] and "\226\128\147" or "+")
        ink(b.sign, "TEXT")
        put(b.sign, b, x, SIGN_W)
        x, w = x + SIGN_W, w - SIGN_W
        b.detail:SetText(#row.members .. " times" .. (row.zone and ", " .. row.zone or ""))
        ink(b.detail, "VALUE")
    else
        local what = Kit.What(row) or row.note
        b.detail:SetText(what or row.zone or "-")
        ink(b.detail, what and "VALUE" or row.zone and "LABEL" or "OFF")
    end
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
    ink(b.text, row.dim and "LABEL" or "VALUE")
end

local function addLine(text, role)
    local c = API.Colors()[role or "TEXT"]
    GameTooltip:AddLine(text, c[1], c[2], c[3], true)
end

local function groupTip(b, g)
    local most = 0
    for _, x in ipairs(g.members) do most = math.max(most, x.copper) end
    local lines = {
        { "Together", D.Money(g.copper, { sign = true }) },
        { "Largest", D.Money(most) },
        { "First", Maths.When(g.members[#g.members].t) },
        { "Last", Maths.When(g.t) },
        { "Character", V.who[g.charKey] and V.who[g.charKey].label or "?" },
        { "Zone", g.zone or "Not recorded" },
        open[g.key] and "Click to put them on one line again." or "Click to see each of them.",
    }
    Kit.Tip(b, "Loot, " .. #g.members .. " times", lines, "ANCHOR_RIGHT")
end

local function tailTip(b, row)
    if not row.load or loading then return end
    Kit.Tip(b, "Load older entries", {
        "Brings back the newest " .. Kit.Count(math.min(5000, V.waiting)) .. " of the " .. Kit.Count(V.waiting) .. " archived entries.",
        "You can read, search and copy them, not change them. They are let go when the window closes.",
    })
end

local function rowTip(b, row)
    if row.members then return groupTip(b, row) end
    if row.kind == "tail" then return tailTip(b, row) end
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
    if row.load then return loadOlder() end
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
        box:SetPoint("TOPLEFT", V.host, "TOPLEFT", 0, -TABLE_Y)
        box:SetPoint("BOTTOMRIGHT", V.host, "BOTTOMRIGHT", -(SIDE_W + EDGE), 0)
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
        t.empty:SetPoint("LEFT", t.list.view, "LEFT", 30, 0)
        t.empty:SetPoint("RIGHT", t.list.view, "RIGHT", -30, 0)
        V.tables[key] = t
    end
    t.box:Show()
    return t
end

local function emptyText()
    if V.seen > 0 then
        local text = state.search ~= "" and "Nothing found for \"" .. state.search .. "\"." or "No entry is as large as " .. leastWords() .. "."
        if state.search ~= "" and state.least > 0 then text = text .. " Amounts under " .. leastWords() .. " are hidden." end
        if V.waiting > 0 then text = text .. " Archived entries are looked through once you load them." end
        return text
    end
    if V.waiting > 0 then return "These entries are archived. Load them with the line above to see them." end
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
    local sum = 0
    V.list, V.seen = Ledger.Entries(state.char, range, filter, tester(whole and function(copper) sum = sum + math.abs(copper) end or nil))
    V.gone = whole and sum < t.inn + t.out
    paintRows()
end

---------------------------------------------------------------------------
-- The entries as text
---------------------------------------------------------------------------

local copy   -- made on first use

local fillCopy

local function makeCopy()
    local f = makeBox(620, 420, "Ledger as text")
    f.first = 1
    -- More than fits at once: a part at a time.
    f.newer = Kit.Chip(f, "Newer", function()
        f.first = f.first - COPY_MOST
        fillCopy(true)
    end, "The " .. Kit.Count(COPY_MOST) .. " entries before these.", "ledger list copy box")
    f.older = Kit.Chip(f, "Older", function()
        f.first = f.first + COPY_MOST
        fillCopy(true)
    end, "The " .. Kit.Count(COPY_MOST) .. " entries after these.", "ledger list copy box")
    f.older:SetPoint("TOPRIGHT", f, "TOPRIGHT", -44, -8)
    f.newer:SetPoint("RIGHT", f.older, "LEFT", -6, 0)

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
        f.newer.FitWidth()
        f.older.FitWidth()
    end
    f.Paint()
    D.Style(f.Paint, "ledger copy box")
    return f
end

local function able(chip, on)
    chip:SetAlpha(on and 1 or 0.4)
    chip:EnableMouse(on)
end

-- The entries in the list one by one, also those of a closed group.
-- take: the box gets the cursor, with everything in it selected.
fillCopy = function(take)
    local all = #V.list
    if copy.first < 1 or copy.first > all then copy.first = 1 end
    local first, last = copy.first, math.min(all, copy.first + COPY_MOST - 1)
    local list = V.list
    if all > COPY_MOST then
        list = {}
        for i = first, last do list[#list + 1] = V.list[i] end
    end
    copy.newer:SetShown(all > COPY_MOST)
    copy.older:SetShown(all > COPY_MOST)
    able(copy.newer, first > 1)
    able(copy.older, last < all)
    copy.hint:SetText("Press Ctrl+C, then Escape." .. (all <= COPY_MOST and ""
        or first == 1 and " These are the newest " .. Kit.Count(COPY_MOST) .. " entries of " .. Kit.Count(all) .. "."
        or " These are entries " .. Kit.Count(first) .. " to " .. Kit.Count(last) .. " of " .. Kit.Count(all) .. "."))
    local words = Ledger.CopyText(state.char, LP.Range(), LP.Filter(), list)
    if words ~= copy.words then
        copy.words = words
        copy.box:SetText(words)
        if copy.box:HasFocus() then copy.box:HighlightText() end
    end
    if take then
        copy.box:SetFocus()
        copy.box:HighlightText()
    end
end

local function openCopy()
    copy = copy or makeCopy()
    copy.first = 1
    copy.Open()
    fillCopy(true)
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.host, V.tables = host, {}
    V.chart = Charts.Bars(host, { height = CHART_H, empty = "No gold in or out in this range yet.",
        up = { role = "GOOD", label = "Earned" }, down = { role = "BAD", label = "Spent" } })
    V.chart:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, 0)
    V.chart:SetPoint("TOPRIGHT", host, "TOPRIGHT", -(SIDE_W + 2 * EDGE), 0)
    V.per = newText(host, "small", "RIGHT")
    V.per:SetPoint("TOPRIGHT", V.chart, "TOPRIGHT", 0, 0)

    V.box = API.Input(host, { search = true, itemNames = true, hint = "Search entries", height = 24, onChange = guard(typed, "search box") })
    V.box:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, -TOOLS_Y)
    ns.HookScript(V.box, "OnEnter", function(self)
        Kit.Tip(self, "Search entries", "Finds items, players, quests, zones and notes. Shift-click an item to put its name here.")
    end, "ledger list search tooltip")
    ns.HookScript(V.box, "OnLeave", Kit.HideTip, "ledger list search tooltip")
    D.LinkBox(V.box)
    V.least = Kit.Chip(host, "", leastMenu, "Hides smaller amounts from the list. The bars and totals still count them.", "ledger list least")
    V.least.tipTitle = "Smallest amount"
    V.group = Kit.Chip(host, "Group loot", function() LP.Set({ group = not state.group }) end,
        "Loot of one hour and zone on one line that opens up. While you search, every entry has its own.", "ledger list group")

    local side = CreateFrame("Frame", nil, host)
    side:SetWidth(SIDE_W)
    side:SetPoint("TOPRIGHT", host, "TOPRIGHT", -EDGE, 0)
    side:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, 0)
    V.split = Kit.Chips(side, {
        { id = "source", text = "Sources", tip = "What the gold came from and went to." },
        { id = "zone", text = "Zones", tip = "Where you were when it came or went." },
    }, function(id)
        V.by = id
        V.stack:ScrollTo(0)
        paintTotals()
    end, "ledger list totals")
    V.stack = D.Stack(side, { top = SIDE_TOP, bottom = 0, side = 0 })
end

local function fill(_, s)
    state = s
    if s.only ~= V.only then   -- a new pick: the list it is from
        V.only = s.only
        if s.only then V.by = s.only.zone and "zone" or "source" end
    end
    paintBars()
    paintTotals()
    paintTools()
    paintTable()
    if copy and copy:IsShown() then
        if #V.list == 0 then copy:Hide() else fillCopy() end
    end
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
    tip[#tip + 1] = "The bars and the totals count everything."
    if said then return said, tip end
    if shown < V.seen then return Kit.Count(shown) .. " of " .. Kit.Count(V.seen) .. (V.seen == 1 and " entry" or " entries"), tip end
    return shown == 0 and "No entries" or shown == 1 and "1 entry" or Kit.Count(shown) .. " entries", tip
end

LP.AddView("list", {
    text = "List", tip = "Every entry, with bars by day and totals by source and zone.",
    build = build, fill = fill, words = words,
    leave = function()
        said = nil
        if copy then copy:Hide() end
        if note then note:Hide() end
    end,
    bottom = function()
        return { { text = "Copy as text", off = #V.list == 0, onClick = guard(openCopy, "copy"),
            tip = "These entries as plain text, for a note or a spreadsheet. Grouped loot is written out one by one." } }
    end,
    signals = { "ArchiveChanged" },
})
