-- EmberSoul Coffers: the Overview page of the Coffers window (GPL-3.0, see Core.lua).
--
-- On top the savings goal (Goal.lua), the range and the character that this page shares with
-- the Ledger, then three numbers. Left: gold over time, where it came from and what it went
-- to; a click on a bar opens the Ledger with that source. Right: what to do now (Todo.lua),
-- a full row for each thing to do and a small grey line for each kind with nothing right now,
-- and under it as many of the newest entries as there is room for. The right side is laid out
-- again only when its set of rows changes. Without any data every part keeps its place, in
-- grey. The box "Choose what shows" has a switch for each kind of thing to do.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Charts, Maths, Window = ns.Charts, ns.Maths, ns.Window
local Goal, Todo, Kit = ns.Goal, ns.Todo, ns.Kit
local ink, newText = Kit.Ink, Kit.Text

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local EDGE = Kit.EDGE
local SEP = "  \194\183  "

local TILE_Y, TILE_H = 46, 48
local HEAD_Y, HEAD_H = 104, 22        -- the headings under the numbers
local BOTTOM = 12                     -- kept free under both sides
local RIGHT_W, BETWEEN, GAP = 384, 24, 20   -- the right side; between the sides; between the two bar lists
local BARS, BARS_USUAL, BAR_ROW = 7, 6, 24  -- most rows of a bar list, what is kept free for one, one's height
local TODO_H, TODO_LEAST = 41, 40     -- one thing to do, and when it gets tight
local TODO_ICON, RECENT_ICON = 30, 28
local QUIET_H, QUIET_X, MARK_W = 21, 200, 16   -- a small grey line; where the second of two begins
local RECENT_H, RECENT_LEAST, RECENT_MOST = 38, 2, 6
local NOTE_H = 26

local ICONS = "Interface\\Icons\\"
local COINS, NOTE = ICONS .. "inv_misc_coin_02", ICONS .. "INV_Misc_Note_02"
local PLAIN = {                       -- for a row that isn't about one item
    undercut = COINS, expired = COINS, ending = COINS, ended = COINS, mail = NOTE,
    scan = ICONS .. "INV_Misc_Spyglass_03", prices = ICONS .. "INV_Misc_Spyglass_03",
    recipes = ICONS .. "INV_Scroll_04", entry = ICONS .. "inv_misc_coin_01",
}

-- What stands in grey where there is nothing to list yet.
local USUAL = { ["in"] = { "ahSale", "vendorSale", "loot", "quest", "mailPlayer" },
                out = { "ahBuy", "repair", "ahDeposit", "travel", "training" } }
local EXAMPLES = { "loot", "vendorSale", "repair", "quest" }

local V = {}                          -- the page's pieces
local layRight, openChoose

local function guard(fn, where) return ns.Guard(fn, "overview " .. where) end

local function tracking() return ns.Opt("ledger.on") ~= false end

-- What the Ledger page opens with from here: this character and range.
local function ledger(more)
    local arg = { char = Kit.SharedChar(), days = Kit.SharedDays() }
    for k, v in pairs(more or {}) do arg[k] = v end
    Window.Open("ledger", arg)
end

local function nameOf(charKey, chars)
    for _, c in ipairs(chars) do
        if c.charKey == charKey then return c.label end
    end
end

---------------------------------------------------------------------------
-- The first row, and the three numbers
---------------------------------------------------------------------------

-- With one character the range stands at the right edge by itself.
local function paintTop()
    V.char.Paint()
    local two = V.char:IsShown()
    Kit.Slot(V.char, V.page, 2, 1)
    Kit.Slot(V.range, V.page, two and 1 or 2, 1)
    V.range.Paint()
    V.goal:SetWidth((Kit.Size(V.page)) - 2 * EDGE - (two and 2 or 1) * (Kit.SLOT + Kit.GAP) - Kit.GAP)
    V.goal.Paint(Goal.Progress())
end

-- In the look of DaylightUI's tiles, with a larger number.
local function makeTile(page)
    local t = CreateFrame("Frame", nil, page)
    t:SetHeight(TILE_H)
    t.ground = t:CreateTexture(nil, "BACKGROUND")
    t.ground:SetColorTexture(1, 1, 1, 0.035)
    t.ground:SetAllPoints(t)
    for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT", true },
                            { "TOPRIGHT", "BOTTOMRIGHT", true } }) do
        local line = API.Rule(t, side[3])
        line:SetPoint(side[1], t, side[1], 0, 0)
        line:SetPoint(side[2], t, side[2], 0, 0)
    end
    t.value = newText(t, "title")
    t.value:SetPoint("TOPLEFT", t, "TOPLEFT", 9, -6)
    t.value:SetPoint("RIGHT", t, "RIGHT", -9, 0)
    t.caption = newText(t, "tiny")
    t.caption:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", 9, 6)
    t.caption:SetPoint("RIGHT", t, "RIGHT", -9, 0)
    t:EnableMouse(true)
    Kit.AddTip(t, function() return t.title end, function() return t.tip end, "overview number")
    return t
end

local function setTile(t, copper, caption, tip, sign)
    t.title, t.tip = caption, tip
    t.value:SetText(Kit.Short(copper, sign))
    ink(t.value, sign and copper ~= 0 and (copper > 0 and "GOOD" or "BAD") or "VALUE")
    t.caption:SetText(string.upper(caption))
    ink(t.caption, "LABEL")
end

-- What stands behind a net amount, to the copper.
local function netTip(t, first)
    local lines = { first, { "Earned", D.Money(t.inn) }, { "Spent", D.Money(t.out) }, { "Net", D.Money(t.net, { sign = true }) } }
    if t.notSeen ~= 0 then
        lines[#lines + 1] = "Includes " .. D.Money(t.notSeen, { sign = true }) .. " that changed while Coffers was off."
    end
    return lines
end

local function paintTiles(char, days)
    local range = Kit.Days(days)
    local t = Ledger.Totals(char, range)
    local tip = netTip(t, "What came in, less what went out.")
    local each, covered = Maths.Average(char, range)
    tip[#tip + 1] = { "Average a day" .. ((days == 0 or covered < days) and " (" .. covered .. (covered == 1 and " day" or " days")
        .. " so far)" or ""), D.Money(each, { sign = true }) }
    setTile(V.tiles[1], t.net, days > 0 and "Last " .. days .. " days" or "All time", tip, true)
    local today = Ledger.Totals(char, 1)
    setTile(V.tiles[2], today.net, "Today", netTip(today, "Since midnight."), true)
    local market = Ledger.OnMarket(char)
    setTile(V.tiles[3], market, "On the market", { { "Asking price", D.Money(market) },
        "What your active auctions ask for together, before the auction house's cut." })
end

---------------------------------------------------------------------------
-- The left side
---------------------------------------------------------------------------

local function paintSources(side, char, days)
    local rows, total = Maths.Sources(char, Kit.Days(days), side.dir)
    for _, r in ipairs(rows) do
        local short = Kit.Source(r.key)
        r.tip = (short ~= r.label and r.label .. ". " or "") .. "Exactly " .. D.Money(r.value) .. ". Click to see it in the Ledger."
        r.label, r.text = short, D.Money(Kit.Rounded(r.value), { pad = true, color = false })
    end
    side.head.Put(side.title, total > 0 and Kit.Short(total) or nil)
    if #rows == 0 then
        -- the usual ones, in grey
        local _, ever = Maths.Sources(char, nil, side.dir)
        for n, key in ipairs(USUAL[side.dir]) do
            rows[n] = { key = key, value = 0, label = Kit.Source(key), text = ever > 0 and "none" or "none yet" }
        end
    end
    side.list:Set(rows)
    return #rows
end

local function paintLeft(char, days, chars)
    local w, h = Kit.Size(V.page)
    local wide = w - 2 * EDGE - RIGHT_W - BETWEEN
    local half = floor((wide - GAP) / 2)

    local gold = char and Ledger.Money(char)
    V.chartHead:SetWidth(wide)
    V.chartHead.Put("Gold over time", char and nameOf(char, chars) .. (gold and " has " .. D.Money(gold, { pad = true }) or " wasn't seen yet") or nil)

    local rows = BARS_USUAL
    for i, side in ipairs(V.sides) do rows = max(rows, min(BARS, paintSources(side, char, days))) end
    local headY = h - BOTTOM - rows * BAR_ROW - 6 - HEAD_H
    for i, side in ipairs(V.sides) do
        local x = EDGE + (i - 1) * (half + GAP)
        side.head:SetWidth(half)
        side.head:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -headY)
        side.list:SetWidth(half)
        side.list:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -headY - HEAD_H - 6)
    end

    local points, known = {}, 0
    for i, p in ipairs(Ledger.Series(char, Kit.Days(days))) do
        points[i] = { p.x, p.gold }
        if p.gold then known = known + 1 end
    end
    local first = tracking() and "Your gold, day by day. It starts today." or "Your gold, day by day, while gold tracking is on."
    V.chart:SetSize(wide, headY - 14 - HEAD_Y - HEAD_H - 4)
    V.chart:Set({ { points = points, role = "accent", label = "Gold" } }, { zero = known < 2, empty = first, note = known == 1 and first or false })
end

---------------------------------------------------------------------------
-- What to do now
---------------------------------------------------------------------------

-- What the words at a row's right do: { text, tip, go = fn() -> ok, why } | nil when there is
-- nothing to do from here.
local function linkOf(r)
    if r.key == "craft" then
        return { text = "Show", tip = "Shows its materials and profit.",
                 go = function() Window.Open("make", { recipeID = r.recipeID, char = r.charKey }) end }
    elseif r.key == "deal" then
        if D.AuctionOpen() and D.Has("buy") then
            return { text = "Buy", tip = "Opens it on the auction house's Buy tab. You buy it there.",
                     go = function() return D.OpenOnBuy(r.itemID) end }
        end
        return { text = "Prices", tip = "Shows its price history.",
                 go = function() Window.Open("prices", { itemID = r.itemID }) end }
    elseif r.key == "undercut" or r.key == "ending" and r.mine > 0 then
        return D.AuctionOpen() and { text = "My auctions", tip = "Opens My auctions.",
                 go = function() return D.ShowTab("auctions"), "The tab didn't open." end } or nil
    elseif r.key == "expired" then
        local tab = ns.RulesTab
        return tab.Ready and tab.Ready() and { text = "Repost", tip = "Opens your expired auctions on the Rules tab.",
                 go = function() return tab.ShowExpired(), "The tab didn't open." end } or nil
    end
end

local function todoTip(b)
    local r = b.row
    if not r then return end
    if not r.itemID then return Kit.Tip(b, r.title, r.tip or r.line, "ANCHOR_RIGHT") end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(r.itemID)
    Kit.AddLines({ " ", r.title })
    Kit.AddLines(r.tip)
    GameTooltip:Show()
end

-- An icon with two lines of text beside it.
local function makeRow(parent, icon, size)
    local b = CreateFrame("Button", nil, parent)
    D.ItemIcon(b, icon)
    b.edge:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.textX = icon + 12
    b.title = newText(b, size)
    b.line = newText(b, "small")
    -- stop: what the texts end at, or nil for the row's right edge
    function b.Lay(stop)
        local _, high = b.title:GetFont()
        local _, low = b.line:GetFont()
        local apart = floor((high + low) / 4 + 2.5)
        for fs, y in pairs({ [b.title] = apart, [b.line] = -apart }) do
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", b, "LEFT", b.textX, y)
            if stop then
                fs:SetPoint("RIGHT", stop, "LEFT", -8, y)
            else
                fs:SetPoint("RIGHT", b, "RIGHT", 0, y)
            end
        end
    end
    return b
end

local function makeTodo(parent)
    local b = makeRow(parent, TODO_ICON, "body")
    b:SetScript("OnEnter", guard(todoTip, "row tooltip"))
    b:SetScript("OnLeave", guard(Kit.HideTip, "row tooltip"))
    b:SetScript("OnHide", guard(Kit.HideTip, "row tooltip"))
    b.go = Kit.Link(b, "", function()
        if not b.link then return end
        local ok, why = b.link.go()
        if ok == false and why then
            b.line:SetText(why)
            ink(b.line, "WARN")
        end
    end, function() return b.link and b.link.tip end, "overview row link")
    b.go:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    return b
end

local function fillTodo(b, r)
    b.row, b.link = r, linkOf(r)
    D.SetItemIcon(b, r.icon or PLAIN[r.key], r.quality)
    b.title:SetText(r.title)
    b.line:SetText(r.line)
    ink(b.title, "VALUE")
    ink(b.line, "LABEL")
    b.go:SetShown(b.link ~= nil)
    if b.link then b.go.Put(b.link.text) end
    b.Lay(b.link and b.go or nil)
    -- an open tooltip follows what is under the mouse
    if GameTooltip:IsShown() and GameTooltip:IsOwned(b) then todoTip(b) end
end

-- One line with one or two kinds that have nothing to do right now.
local function makeQuiet(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.cells = {}
    for i = 1, 2 do
        local c = CreateFrame("Frame", nil, f)
        c:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * QUIET_X, 0)
        c:SetHeight(QUIET_H)
        c:EnableMouse(true)
        c.tick = API.Icon(c, "ui-check.png", 9, API.Colors().OFF)
        c.tick:SetPoint("LEFT", c, "LEFT", 2, 0)
        c.dash = c:CreateTexture(nil, "ARTWORK")
        c.dash:SetSize(7, 1.5)
        c.dash:SetPoint("LEFT", c, "LEFT", 3, 0)
        c.text = newText(c, "small")
        c.text:SetPoint("LEFT", c, "LEFT", MARK_W, 0)
        c.text:SetPoint("RIGHT", c, "RIGHT", 0, 0)
        Kit.AddTip(c, function() return c.row and c.row.tip and c.row.short end, function() return c.row and c.row.tip end,
            "overview small line")
        f.cells[i] = c
    end
    return f
end

local function fillQuiet(f, pair, wide)
    local off = API.Colors().OFF
    for i, c in ipairs(f.cells) do
        local r = pair[i]
        c.row = r
        c:SetShown(r ~= nil)
        if r then
            c:SetWidth((#pair == 2 and i == 1 and QUIET_X or wide - (i - 1) * QUIET_X) - 2)
            c.text:SetText(r.short)
            ink(c.text, "OFF")
            c.tick:SetShown(r.state == "none")
            c.tick:SetVertexColor(off[1], off[2], off[3])
            c.dash:SetShown(r.state ~= "none")
            c.dash:SetColorTexture(off[1], off[2], off[3], 1)
        end
    end
end

-- Two beside each other where both fit, else each on its own line.
local function pairUp(list, wide)
    local out, i = {}, 1
    local function fits(r, room) return r and Kit.Wide(r.short) <= room - MARK_W end
    while list[i] do
        if fits(list[i], QUIET_X - 2) and fits(list[i + 1], wide - QUIET_X - 2) then
            out[#out + 1] = { list[i], list[i + 1] }
            i = i + 2
        else
            out[#out + 1] = { list[i] }
            i = i + 1
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Recent activity
---------------------------------------------------------------------------

local function makeRecent(parent)
    local b = makeRow(parent, RECENT_ICON, "small")
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetAllPoints(b)
    b.lit:Hide()
    b.value = newText(b, "small", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    local function tip(self) Kit.EntryTip(self, self.entry, "Click to see entries like it in the Ledger.") end
    b.Tip = tip
    b:SetScript("OnEnter", guard(function(self)
        if not self.entry then return end
        self.lit:Show()
        tip(self)
    end, "entry tooltip"))
    local function leave(self)
        self.lit:Hide()
        Kit.HideTip(self)
    end
    b:SetScript("OnLeave", guard(leave, "entry tooltip"))
    b:SetScript("OnHide", guard(leave, "entry tooltip"))
    b:SetScript("OnClick", guard(function(self)
        local e = self.entry
        if not e then return end
        -- an entry older than the range would not be in the list
        local days = Kit.SharedDays()
        local inside = days == 0 or Data.Day() - Data.Day(e.t) < days
        ledger({ source = e.source, view = "all", days = inside and days or 0 })
    end, "entry"))
    return b
end

-- who: the entry's character by name, when it could be any of several
local function fillRecent(b, e, named)
    local tan = API.Colors().LABEL
    b.entry = e
    b.lit:SetColorTexture(tan[1], tan[2], tan[3], 0.10)
    local what, source = Kit.What(e), Kit.Source(e.source)
    local sub = Maths.Ago(e.t)
    local who = named and Data.db and Data.db.chars[e.charKey]
    if type(who) == "table" and who.name then sub = who.name .. SEP .. sub end
    if what then sub = source .. SEP .. sub end
    local icon = e.itemID and C_Item.GetItemIconByID(e.itemID)
    if ns.IsSecret(icon) then icon = nil end
    D.SetItemIcon(b, icon or PLAIN.entry)
    b.title:SetText(what or source)
    b.line:SetText(sub)
    b.value:SetText(D.Money(e.copper, { sign = true, pad = true, color = false }))
    ink(b.title, "VALUE")
    ink(b.line, "LABEL")
    ink(b.value, e.copper < 0 and "BAD" or "GOOD")
    b.Lay(b.value)
    if GameTooltip:IsShown() and GameTooltip:IsOwned(b) then b.Tip(b) end
end

local function makeExample(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.box = b:CreateTexture(nil, "ARTWORK")
    b.box:SetSize(RECENT_ICON + 2, RECENT_ICON + 2)
    b.box:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.box:SetColorTexture(1, 1, 1, 0.05)
    b.title = newText(b, "small")
    b.title:SetPoint("LEFT", b, "LEFT", RECENT_ICON + 12, 0)
    b.value = newText(b, "small", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    return b
end

local function fillExample(b, source)
    b.title:SetText(Kit.Source(source))
    b.value:SetText("none yet")
    ink(b.title, "OFF")
    ink(b.value, "OFF")
end

-- A sentence, with words to click behind it when that helps.
local function makeNote(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.text = newText(f, "small")
    f.text:SetPoint("LEFT", f, "LEFT", 0, 0)
    f.go = Kit.Link(f, "Turn it on", function() ns.SetOpt("ledger.on", true) end,
        "Every gold change is then recorded again, with where it came from.", "overview tracking link")
    f.go:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
    return f
end

local function fillNote(f, note)
    f.text:SetText(note.text)
    ink(f.text, note.off and "WARN" or "LABEL")
    f.go:SetShown(note.off == true)
end

---------------------------------------------------------------------------
-- The right side: what is on it, and where
---------------------------------------------------------------------------

local function notes(char, empty)
    local out = {}
    if not tracking() then out[1] = { text = "Gold tracking is off.", off = true } end
    if empty and Ledger.ArchiveInfo(char).archived > 0 then
        out[#out + 1] = { text = "These entries are archived. You can load them in the Ledger." }
    elseif empty and tracking() then
        out[#out + 1] = { text = "Loot, sell or buy something and it shows here." }
    end
    return out
end

layRight = function()
    local s, char, chars = V.right, Kit.SharedChar(), Kit.Chars()
    local _, h = Kit.Size(V.page)
    local room = h - HEAD_Y - BOTTOM

    local full, quiet = Todo.Steps(), {}
    for _, r in ipairs(Todo.List()) do
        local list = r.state == "ok" and full or quiet
        list[#list + 1] = r
    end
    quiet = pairUp(quiet, RIGHT_W)
    local list = Ledger.Recent(char, RECENT_MOST)
    local said = notes(char, #list == 0)
    local examples = #list == 0 and Ledger.ArchiveInfo(char).archived == 0

    -- Recent activity gets the room that is left.
    local rowH = TODO_H
    local around = HEAD_H + 4 + (#quiet > 0 and 4 or 0) + #quiet * QUIET_H + 12 + HEAD_H + 4 + #said * NOTE_H
    if around + #full * rowH + RECENT_LEAST * RECENT_H > room then rowH = TODO_LEAST end
    local fits = floor((room - around - #full * rowH) / RECENT_H)
    local n = min(examples and #EXAMPLES or #list, max(RECENT_LEAST, min(RECENT_MOST, fits)))

    -- What D.Stack keeps free at its right lies outside the column, so the rows end where the
    -- numbers above do. Only with a scroll bar they make room for it.
    local long = around + #full * rowH + n * RECENT_H > room
    V.rightHost:SetWidth(RIGHT_W + (long and 0 or D.EDGE_ROOM))

    -- The same rows as before are written again where they are.
    local _, size = V.tiles[1].caption:GetFont()
    local plan = { size, rowH, n, #said, examples and "examples" or "entries", long and "long" or "" }
    for _, r in ipairs(full) do plan[#plan + 1] = r.key end
    for _, pair in ipairs(quiet) do plan[#plan + 1] = "/" .. pair[1].key .. (pair[2] and "+" .. pair[2].key or "") end
    plan = table.concat(plan, " ")
    if plan ~= V.plan then
        V.plan = plan
        V.full, V.quiet, V.said, V.recent = {}, {}, {}, {}
        local at = s:Scrolled()
        s:Begin()
        V.todoHead = s:Piece("head", Kit.Section, HEAD_H, 0, "todo")
        s:Gap(4)
        for i, r in ipairs(full) do V.full[i] = s:Piece("todo", makeTodo, rowH, 0, r.key) end
        if #quiet > 0 then s:Gap(4) end
        for i in ipairs(quiet) do V.quiet[i] = s:Piece("quiet", makeQuiet, QUIET_H, 0) end
        V.recentHead = s:Piece("head", Kit.Section, HEAD_H, 12, "recent")
        s:Gap(4)
        for i in ipairs(said) do V.said[i] = s:Piece("note", makeNote, NOTE_H, 0) end
        for i = 1, n do
            V.recent[i] = s:Piece(examples and "example" or "entry", examples and makeExample or makeRecent, RECENT_H, 0)
        end
        s:End()
        s:ScrollTo(at)
        V.todoHead.Put("What to do now", nil, { link = { "Choose what shows", function() openChoose() end } })
        V.recentHead.Put("Recent activity", nil, { link = { "Open the ledger", function() ledger() end } })
    end
    for i, r in ipairs(full) do fillTodo(V.full[i], r) end
    for i, pair in ipairs(quiet) do fillQuiet(V.quiet[i], pair, RIGHT_W) end
    for i, note in ipairs(said) do fillNote(V.said[i], note) end
    for i = 1, n do
        if examples then fillExample(V.recent[i], EXAMPLES[i]) else fillRecent(V.recent[i], list[i], not char and #chars > 1) end
    end
end

local function rightChanged()
    if V.right and V.page:IsVisible() then layRight() end
end
ns.Listen("TodoChanged", rightChanged, "overview what to do now")

-- The links follow the auction house. A frame later: by then it and its window both know
-- whether they're open.
for _, signal in ipairs({ "Opened", "Closed", "WindowOpened", "WindowClosed" }) do
    D.OnAuction(signal, function()
        ns.Debounce("overview auction house", 0, rightChanged, "overview auction house")
    end, "overview auction house")
end

---------------------------------------------------------------------------
-- The box "Choose what shows"
---------------------------------------------------------------------------

local BOX_W, SWITCH_ROW = 420, 33
local NUMBER_W, UNIT_W, UNIT_RIGHT = 40, 84, 48   -- UNIT_RIGHT: from the row's end to the unit's
local KINDS = {
    undercut = "Undercut auctions", expired = "Expired auctions to repost", ending = "Auctions ending soon",
    ended = "Ended auctions to collect", mail = "Mail waiting", scan = "Old prices", craft = "Best thing to craft",
    deal = "Best deal to buy",
}
local box                             -- made on first use

local function paintSwitches(f)
    -- Large text needs a wider box.
    local most = 0
    for _, row in ipairs(f.rows) do
        row.sw.SetOn(Todo.On(row.key))
        ink(row.name, "TEXT")
        if row.word then
            ink(row.word, "LABEL")
            most = max(most, row.name:GetUnboundedStringWidth() + row.word:GetUnboundedStringWidth())
        end
        if row.unit then ink(row.unit, "LABEL") end
        if row.number and not row.number:HasFocus() then row.number:SetText(tostring((row.get()))) end
    end
    f:SetWidth(max(BOX_W, ceil(most) + 40 + UNIT_RIGHT + UNIT_W + NUMBER_W + 36))
    f.age.Paint()
end

-- A number that counts while it is typed. What isn't one goes back to the last that counted.
local function numberFor(f, row, word, get, set, tip)
    local edit = f.Input({ numeric = true, maxLetters = 2, onChange = guard(function(text, byPlayer)
        local n = byPlayer and tonumber(text)
        if n and n >= 1 then set(n) end
    end, "number") })
    row.number, row.get = edit, get
    edit:SetSize(NUMBER_W, 26)
    edit:SetPoint("RIGHT", row, "RIGHT", -(UNIT_RIGHT + UNIT_W + 8), 0)
    edit:SetFrameLevel(row:GetFrameLevel() + 2)
    ns.HookScript(edit, "OnEditFocusLost", function() edit:SetText(tostring((get()))) end, "overview number")
    Kit.AddTip(edit, tip, nil, "overview number")
    row.word = newText(row, "small", "RIGHT")
    row.word:SetPoint("RIGHT", edit, "LEFT", -8, 0)
    row.word:SetText(word)
end

local function makeSwitches(window)
    local f = Kit.Box(window, { w = BOX_W, h = 64 + #Todo.KINDS * SWITCH_ROW, title = "Choose what shows", where = "overview choose box",
                                onEnter = function(edit) edit:ClearFocus() end })
    f.rows = {}
    for i, key in ipairs(Todo.KINDS) do
        local row = CreateFrame("Button", nil, f.body)
        f.rows[i], row.key = row, key
        row:SetHeight(SWITCH_ROW)
        row:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, -(i - 1) * SWITCH_ROW)
        row:SetPoint("RIGHT", f.body, "RIGHT", 0, 0)
        if i > 1 then
            local line = API.Rule(row)
            line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
            line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
        end
        row.name = newText(row, "small")
        row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.name:SetText(KINDS[key])
        row.sw = API.Switch(row)
        row.sw:SetPoint("RIGHT", row, "RIGHT", 0, 0)
        row.sw:SetScript("OnClick", guard(function()
            Todo.SetOn(key, not Todo.On(key))
            row.sw.SetOn(Todo.On(key))
        end, "switch"))
        -- the whole row works as its switch
        row:SetScript("OnClick", guard(function() row.sw:Click() end, "switch"))
        if key == "ending" then
            numberFor(f, row, "within", Todo.Hours, Todo.SetHours, "From 1 to 24 hours")
            row.unit = newText(row, "small")
            row.unit:SetPoint("LEFT", row, "RIGHT", -(UNIT_RIGHT + UNIT_W), 0)
            row.unit:SetText("hours")
        elseif key == "scan" then
            numberFor(f, row, "after", Todo.Age, function(n) Todo.SetAge(n) end, "From 1 to 99")
            f.age = Kit.Pick(row, {
                w = UNIT_W, where = "overview old prices",
                items = function() return { { key = "hours", text = "Hours" }, { key = "days", text = "Days" } } end,
                current = function() return (select(2, Todo.Age())) end,
                onPick = function(unit) Todo.SetAge(nil, unit) end,
            })
            f.age:SetPoint("RIGHT", row, "RIGHT", -UNIT_RIGHT, 0)
        end
    end
    f.OnPaint = paintSwitches
    return f
end

openChoose = function()
    box = box or makeSwitches(V.page.win)
    box.Open(V.page.win)
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local function paint()
    if V.broken then return end
    local char, days, chars = Kit.SharedChar(), Kit.SharedDays(), Kit.Chars()
    paintTop()
    paintTiles(char, days)
    paintLeft(char, days, chars)
    layRight()
end

-- Without tracking no LedgerChanged follows when your gold changes.
local function moneyChanged()
    if Ledger.IsTracking() then return end
    ns.Debounce("overview money", 0.3, function() Window.Refresh("overview") end, "overview gold")
end

local function build(page)
    V.page = page
    if not (D.Has("stack") and D.Has("itemicon")) then
        V.broken = true
        local text = newText(page, "small")
        text:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -16)
        text:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        ink(text, "LABEL")
        return
    end
    local w = Kit.Size(page)
    local wide = w - 2 * EDGE - RIGHT_W - BETWEEN
    local half, rightX = floor((wide - GAP) / 2), EDGE + wide + BETWEEN

    V.goal = Goal.Strip(page)
    V.goal.window = page.win
    V.goal:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -Kit.TOP)
    V.range = Kit.RangePick(page, { where = "overview range" })
    V.char = Kit.CharPick(page, { where = "overview character" })

    V.tiles = {}
    for i, at in ipairs({ { EDGE, half }, { EDGE + half + GAP, half }, { rightX, RIGHT_W } }) do
        local t = makeTile(page)
        t:SetPoint("TOPLEFT", page, "TOPLEFT", at[1], -TILE_Y)
        t:SetWidth(at[2])
        V.tiles[i] = t
    end

    V.chartHead = Kit.Section(page)
    V.chartHead:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -HEAD_Y)
    V.chart = Charts.Line(page, { legend = false, gap = 50 })
    V.chart:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -HEAD_Y - HEAD_H - 4)
    V.sides = {}
    for i, side in ipairs({ { dir = "in", title = "Where it came from", role = "GOOD" }, { dir = "out", title = "Spent on", role = "BAD" } }) do
        side.head = Kit.Section(page)
        side.list = Charts.HBars(page, { role = side.role, row = BAR_ROW, max = BARS,
            onClick = guard(function(row) ledger({ source = row.key, view = "all" }) end, side.dir .. " bar") })
        V.sides[i] = side
    end

    -- Its width follows in layRight.
    V.rightHost = CreateFrame("Frame", nil, page)
    V.rightHost:SetPoint("TOPLEFT", page, "TOPLEFT", rightX, -HEAD_Y)
    V.rightHost:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", rightX, BOTTOM)
    V.rightHost:SetWidth(RIGHT_W + D.EDGE_ROOM)
    V.right = D.Stack(V.rightHost, { top = 0, bottom = 0, side = 0 })

    -- Crafts, deals and your gold are only watched while someone looks.
    ns.HookScript(page, "OnHide", function()
        Todo.Watch(false, "overview")
        ns.Off("PLAYER_MONEY", moneyChanged)
    end, "overview hidden")
end

Window.AddPage("overview", {
    build = build,
    fill = function()
        if not V.broken then
            Todo.Watch(true, "overview")
            ns.On("PLAYER_MONEY", moneyChanged, "overview gold")
        end
        paint()
    end,
    signals = { "LedgerChanged", "AuctionsChanged", "SettingsChanged", "GoalChanged", "CharForgotten" },
})
