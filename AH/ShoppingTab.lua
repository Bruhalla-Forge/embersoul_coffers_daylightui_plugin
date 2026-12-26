-- EmberSoul Coffers: the shopping list on screen (GPL-3.0, see Core.lua).
--
-- One view, shown in two places: the Shopping tab in DaylightUI's auction window
-- (added below) and the Shopping page of the Coffers window (Window/ShoppingPage.lua).
-- On top: the total, how the list is grouped, whose materials count, and a box to add an
-- item by hand. Below: what is still to buy. Grouped by where to buy it, or not at all, the
-- recipes stand at the right; grouped by recipe, each one is a heading over its materials.
-- At the bottom: Next (opens the next item on DaylightUI's Buy tab with the amount filled
-- in), Update prices and More; away from the auction house Copy as text and Clear list.
-- The list itself is ShoppingList.lua.
--
--   ns.ShopTab.View(page, opts) -> view
--       Builds the list on page, a frame about 960 x 585. Call it once per page. Each
--       view has its own sorting, add box and answers, and repaints itself while
--       it is on screen, when the list, the prices or DaylightUI's style change.
--       opts.away     the page also shows away from the auction house: Next and
--                     Update prices are only there while they can work
--       opts.linkTab  the auction window's tab the page is on, for Shift-clicked items;
--                     nil outside that window
--       view.Paint()  paints it now. Call it each time the page shows.
--
-- For other places that show the list (row: one of Shopping's rows or a recipe's share of
-- one; e: an entry of Shopping.Recipes()):
--   ns.ShopTab.Copy(owner) -> bool     the list as text in a box to copy from, in the middle of
--                                      the window owner (any frame) is on
--   ns.ShopTab.Clear(owner, say)       asks, then empties the list
--   ns.ShopTab.RecipeMenu(owner, e)    more, fewer or none of a listed recipe
--   ns.ShopTab.RecipeLines(e, room) -> { text, ... }   who makes it and what is wrong or ready, in
--                                      small lines at most room px wide, colors in the text
--   ns.ShopTab.RecipeTip(owner, e, anchor)   its materials, what is still to buy, and the sum
--                                      when it would lose money
--   ns.ShopTab.ItemMenu(owner, row, say)
--   ns.ShopTab.ItemTip(owner, row, anchor)   the item, its price, where you have it, what it is for
-- say(text, role): shows a short answer to the player.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Shopping, Kit = ns.API, ns.D, ns.Shopping, ns.Kit
local Tab = ns.ShopTab
local ink, newText = Kit.Ink, Kit.Text
local function padded(copper) return D.Money(copper, { pad = true }) end

local EDGE = Kit.EDGE
local TOP, FOOT = 50, 50         -- the column headings under the page's top, and room under the lists
local SIDE_W, SIDE_GAP = 230, 24 -- the recipes' column, and what is free beside it
local PICK_W = 158               -- the two dropdowns, when their words need no more
local FIND_W, FIND_LEAST = 246, 170
local SEP = "  \194\183  "
local TIMES = "\195\151"
local NO_ICON = 134400           -- the question mark
local SAID_FOR = 15              -- seconds an answer stays at the bottom

-- Every view built. A view V holds its page and pieces, how its list is sorted
-- (sort, desc), its last answer (said = { text, role }), V.Say(text, role) and the
-- V.Guard its handlers go through.
local views = {}

-- Paints every view on screen. One that fails doesn't stop the other.
local function repaint()
    for _, V in ipairs(views) do V.Repaint() end
end

---------------------------------------------------------------------------
-- Words, some of them in a color of their own
---------------------------------------------------------------------------

local function tint(role, text)
    local c = API.Colors()[role]
    if not c then return text end
    local function part(v) return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5) end
    return string.format("|cff%02x%02x%02x%s|r", part(c[1]), part(c[2]), part(c[3]), text)
end

-- Puts bits side by side and starts a new line where one doesn't fit any more. One that is
-- wider than a whole line goes on in the next.
--   bit = { text, role | nil, link = true | nil }   a link keeps room for words to click
--   -> { { text, link = x of the link | nil }, ... }   first, room: px of the first and of
--      the other lines. Past `most` lines the last one takes the rest and gets cut.
local function flow(bits, first, room, most)
    local lines, gap, parts = { { text = "", w = 0 } }, Kit.Wide(SEP), {}
    for _, bit in ipairs(bits) do
        local rest = bit.text
        while not bit.link and Kit.Wide(rest) > room do
            local head = rest
            repeat head = head:match("^(.+) ") until not head or Kit.Wide(head) <= room
            if not head then break end          -- one long word
            parts[#parts + 1] = { text = head, role = bit.role }
            rest = rest:sub(#head + 2)
        end
        parts[#parts + 1] = { text = rest, role = bit.role, link = bit.link }
    end
    for _, bit in ipairs(parts) do
        local line, wide = lines[#lines], Kit.Wide(bit.text)
        local before = line.w == 0 and 0 or bit.link and 8 or gap
        if line.w + before + wide > (#lines == 1 and first or room) and #lines < most then
            line, before = { text = "", w = 0 }, 0
            lines[#lines + 1] = line
        end
        if bit.link then
            line.link = line.w + before
        else
            line.text = line.text .. (before > 0 and SEP or "") .. (bit.role and tint(bit.role, bit.text) or bit.text)
        end
        line.w = line.w + before + wide
    end
    if #lines == 1 and lines[1].w == 0 then return {} end
    return lines
end

local function putBackWords(e) return e.removed == 1 and "Put it back" or "Put them back" end

-- What there is to say about a recipe: who makes it, what is wrong or ready.
local STATE = { unread = "WARN", carried = "GOOD" }
local function recipeBits(e)
    local bits = { { text = e.who } }
    if e.loses then bits[#bits + 1] = { text = "loses money at these prices", role = "BAD" } end
    if e.words then bits[#bits + 1] = { text = e.words, role = STATE[e.state] } end
    if e.state == "removed" then bits[#bits + 1] = { text = putBackWords(e), link = true } end
    return bits
end

function Tab.RecipeLines(e, room)
    local bits, out = {}, {}
    for _, bit in ipairs(recipeBits(e)) do
        if not bit.link then bits[#bits + 1] = bit end
    end
    for i, line in ipairs(flow(bits, room, room, 3)) do out[i] = line.text end
    return out
end

-- The same for an item. kind: the group it stands in.
local function itemBits(d, kind)
    local bits = {}
    if d.none then bits[1] = { text = "nobody is selling it", role = "WARN" } end
    if d.coming > 0 then bits[#bits + 1] = { text = Kit.Count(d.coming) .. " in the mail" } end
    for _, n in ipairs(d.notCounted) do
        bits[#bits + 1] = { text = Kit.Count(n.count) .. (n.bought and " bought by " or " on ") .. n.name .. ", not counted" }
    end
    if kind ~= "recipe" and kind ~= "hand" then
        if d.recipes[1] then
            local more = #d.recipes - 1
            bits[#bits + 1] = { text = "for " .. d.recipes[1].name .. (more > 0 and " and " .. more .. " more" or "") }
        end
        if d.manual then bits[#bits + 1] = { text = d.recipes[1] and "some added by hand" or "added by hand" } end
    end
    if d.vendor and kind ~= "vendor" then bits[#bits + 1] = { text = "from a vendor" } end
    return bits
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------

local function tipLine(text, role)
    local c = API.Colors()[role or "LABEL"]
    GameTooltip:AddLine(D.TipLine(text), c[1], c[2], c[3], true)
end

local function tipPair(left, right, role)
    local c, v = API.Colors().LABEL, API.Colors()[role or "VALUE"]
    GameTooltip:AddDoubleLine(left, right, c[1], c[2], c[3], v[1], v[2], v[3])
end

local function ago(age) return age < 60 and "just now" or Kit.Until(age) .. " ago" end

local function priceWords(row)
    if row.source == "vendor" then return "Price at a vendor" end
    if row.source == "now" then return "Lowest now, seen " .. ago(row.age or 0) end
    return "Usual price" .. (row.age and ", last seen " .. ago(row.age) or "")
end

function Tab.ItemTip(owner, row, anchor)
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.itemID)
    if row.unit then tipPair(priceWords(row), padded(row.unit)) else tipLine("No price seen yet.") end
    if row.over then tipLine(row.over .. "% above the usual price.", "WARN") end
    if row.none then tipLine("Nobody is selling it.", "WARN") end
    if row.source == "usual" and D.AtAuction() then tipLine("Update prices gets today's.") end

    if (row.bags or 0) > 0 then tipPair("In your bags", Kit.Count(row.bags)) end
    if (row.bank or 0) > 0 then tipPair("In your bank", Kit.Count(row.bank)) end
    for _, a in ipairs(row.alts or {}) do tipPair("On " .. a.name, Kit.Count(a.count)) end
    if (row.coming or 0) > 0 then tipPair("In the mail", Kit.Count(row.coming)) end
    for _, n in ipairs(row.notCounted or {}) do
        tipPair((n.bought and "Bought by " or "On ") .. n.name .. ", not counted", Kit.Count(n.count))
    end

    local all = row.row or row
    for i, r in ipairs(all.recipes or {}) do
        if i > 5 then tipLine("and " .. (#all.recipes - 5) .. " more") break end
        tipLine(string.format("For %s %s %d", r.name, TIMES, r.count))
    end
    if all.manual and all.recipes and all.recipes[1] then tipLine("Some added by hand") end
    GameTooltip:Show()
end

local TIP_MOST = 12              -- materials named in a recipe's tooltip

function Tab.RecipeTip(owner, e, anchor)
    local lines = {}
    local rows = Shopping.Materials(e.recipeID, e.charKey, e.count) or {}
    for i, r in ipairs(rows) do
        if i > TIP_MOST then
            lines[#lines + 1] = "and " .. (#rows - TIP_MOST) .. " more"
            break
        end
        lines[#lines + 1] = { r.name, string.format("%s / %s", Kit.Count(r.have), Kit.Count(r.need)) }
    end
    if e.cost then lines[#lines + 1] = { "Still to buy", padded(e.cost) } end
    if e.unpriced > 0 then lines[#lines + 1] = e.unpriced == 1 and "1 material has no price yet." or e.unpriced .. " materials have no price yet." end
    if e.loses then
        lines[#lines + 1] = { "All materials", padded(e.sell.cost) }
        lines[#lines + 1] = { "Sale", padded(e.sell.sell) }
        lines[#lines + 1] = { "Auction house cut", padded(-e.sell.cut) }
    end
    Kit.Tip(owner, string.format("%s %s %d", e.name, TIMES, e.count), lines, anchor or "ANCHOR_RIGHT")
    if e.loses then tipPair("Loss", D.Money(e.sell.profit, { pad = true, color = false }), "BAD") end
    if e.words then tipLine(string.upper(e.words:sub(1, 1)) .. e.words:sub(2) .. ".", STATE[e.state]) end
    tipLine("Click for more or fewer.")
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Copy, clear and the menus
---------------------------------------------------------------------------

-- The window a frame is on.
local function windowOf(frame)
    while frame do
        local up = frame:GetParent()
        if up == nil or up == UIParent then return frame end
        frame = up
    end
end

function Tab.Copy(owner)
    return Kit.CopyBox(windowOf(owner), "Shopping list", Shopping.CopyText, { w = 380, h = 340 }) ~= nil
end

local clearedAt   -- the first press, when there is no question box
function Tab.Clear(owner, tell)
    local function clear()
        clearedAt = nil
        if not Shopping.ClearAll() and tell then tell("Nothing could be cleared.") end
    end
    if D.Ask({ key = "coffers clear list", text = "Take everything off your shopping list?",
               yes = "Clear it", no = "Keep it", owner = owner, onYes = clear }) then return end
    if clearedAt and GetTime() - clearedAt < 6 then return clear() end
    clearedAt = GetTime()
    if tell then tell("Press it again to clear the whole list.", "WARN") end
end

function Tab.RecipeMenu(owner, e)
    API.Menu(owner, { "more", "five", "less", "off" },
        { more = "One more", five = "Five more", less = "One fewer", off = "Take it off the list" }, nil,
        ns.Guard(function(key)
            local count, index = Shopping.OnList(e.recipeID, e.charKey)
            if not index then return end
            local step = key == "more" and 1 or key == "five" and 5 or key == "less" and -1 or -count
            Shopping.SetRecipe(index, count + step)
        end, "shopping recipe menu"), 160, { atCursor = true })
end

function Tab.ItemMenu(owner, row, tell)
    local keys, words = {}, { buy = "Open it on Buy", off = "Take it off the list", copy = "Copy the list as text" }
    if D.AuctionOpen() and not row.vendor then keys[1] = "buy" end
    keys[#keys + 1] = "off"
    keys[#keys + 1] = "copy"
    API.Menu(owner, keys, words, nil, ns.Guard(function(key)
        if key == "off" then return Shopping.Remove(row.itemID) end
        if key == "copy" then return Tab.Copy(owner) end
        local ok, why = Shopping.BuyItem(row.itemID)
        if not ok and tell then tell(why, "WARN") end
    end, "shopping item menu"), 180, { atCursor = true })
end

-- For what the player pressed on a recipe's own row. The list may have changed under it.
local function withRecipe(e, fn)
    local _, index = Shopping.OnList(e.recipeID, e.charKey)
    if index then fn(index) end
end

---------------------------------------------------------------------------
-- The list's rows
---------------------------------------------------------------------------

-- The recipes beside it leave less room than the whole page. Both have the same columns.
local function columns(have, missing, unit, cost)
    return {
        { id = "name", text = "Item", fill = true, sort = true },
        { id = "have", text = "Have", width = have, justify = "RIGHT", sort = true, highFirst = true },
        { id = "missing", text = "To get", width = missing, justify = "RIGHT", sort = true, highFirst = true },
        { id = "unit", text = "Each", width = unit, justify = "RIGHT", sort = true, highFirst = true },
        { id = "cost", text = "Total", width = cost, justify = "RIGHT", sort = true, highFirst = true },
        { id = "off", text = "", width = 16 },
    }
end
local NUMBERS = { "have", "missing", "unit", "cost" }

local ICON, BAND_ICON = 26, 20   -- an item's picture, and a recipe's on its band
local NAME_X = 42                -- a name from the left edge of its row's pieces
local INSET = 12                 -- materials under their recipe stand this much further in
local BAND_X = 38                -- a recipe's name on its band
local LINE_ROOM = 3              -- between a name and the words under it
local MOST_LINES = 3

local function place(b, fs, x, w, y)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "LEFT", x, y or 0)
    fs:SetWidth(math.max(10, w))
end

local function textOf(b, i)
    b.subs = b.subs or {}
    b.subs[i] = b.subs[i] or newText(b, "small")
    return b.subs[i]
end

-- Writes a name with the lines under it, in the middle of the row's height.
-- size = { body, small } in px
local function writeLines(b, x, w, lines, size)
    local step = size.small + LINE_ROOM
    local y = (#lines * step) / 2
    place(b, b.name, x, w, y)
    y = y - (size.body + size.small) / 2 - LINE_ROOM
    for i, line in ipairs(lines) do
        local fs = textOf(b, i)
        place(b, fs, x, w, y)
        fs:SetText(line.text)
        ink(fs, "LABEL")
        fs:Show()
        y = y - step
    end
    for i = #lines + 1, #(b.subs or {}) do b.subs[i]:Hide() end
end

local function heightOf(lines, size, least)
    return math.max(least, math.ceil(size.body + lines * (size.small + LINE_ROOM) + 9))
end

local function makeLine(b)
    D.ItemIcon(b, ICON)
    b.name = newText(b, "body")
    for _, id in ipairs(NUMBERS) do b[id] = newText(b, "body", "RIGHT") end
    b.x = Kit.Cross(b, function()
        if b.data then Shopping.Remove(b.data.itemID) end
    end, function()
        local d = b.data and b.data.item
        d = d and d.row or d
        return { "Take it off the list", d and d.recipes[1] and "For every recipe that needs it." or nil }
    end, "shopping remove")
    b.x:SetPoint("RIGHT", b, "RIGHT", 0, 0)
end

-- What stands in front of a price that isn't a plain one of the last hour.
local function priceNote(d)
    if d.source == "usual" then return "usual ", "LABEL" end
    if d.over then return "+" .. d.over .. "% ", "WARN" end
end

local function haveText(d)
    if d.recipes[1] then return Kit.Count(d.have) .. " / " .. Kit.Count(d.need) end
    return Kit.Count(d.owned)
end

local function fillLine(b, row, cols)
    local d = row.item
    b.edge:ClearAllPoints()
    b.edge:SetPoint("LEFT", b, "LEFT", 4 + row.inset, 0)
    D.SetItemIcon(b, d.icon or NO_ICON, d.quality)
    b.name:SetText(d.name)
    if d.quality then b.name:SetTextColor(D.QualityColor(d.quality)) else ink(b.name, "VALUE") end
    writeLines(b, NAME_X + row.inset, cols.name.w - NAME_X - row.inset, row.lines, row.size)

    local note, role = priceNote(d)
    b.have:SetText(haveText(d))
    b.missing:SetText(Kit.Count(d.missing))
    b.unit:SetText((note and tint(role, note) or "") .. padded(d.unit))
    b.cost:SetText(padded(d.cost))
    ink(b.have, "LABEL")
    ink(b.missing, "VALUE")
    ink(b.unit, "LABEL")
    ink(b.cost, "VALUE")
    for _, id in ipairs(NUMBERS) do place(b, b[id], cols[id].x, cols[id].w) end
end

-- A group's heading: blue capitals, a thin line, its total under the Total column.
local function makeGroup(b)
    b.words = newText(b, "small")
    b.cost = newText(b, "body", "RIGHT")
    b.rule = API.Rule(b)
    b.rule:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 1)
    b.rule:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 1)
end

local function groupValue(g)
    local bits = {}
    if g.unpriced > 0 then bits[1] = tint("LABEL", g.unpriced .. " without a price") end
    if g.total > 0 then bits[#bits + 1] = padded(g.total) end
    return table.concat(bits, "   ")
end

local function fillGroup(b, row, cols)
    local right = cols.cost.x + cols.cost.w
    b.words:SetText(string.upper(row.group.title))
    b.words:SetTextColor(API.Accent())
    b.cost:SetText(groupValue(row.group))
    ink(b.cost, "VALUE")
    place(b, b.words, 0, right / 2, 1)
    place(b, b.cost, right / 2, right / 2, 1)
end

local function putBackLink(b)
    local link = Kit.Link(b, "", function()
        local e = b.recipe
        if e then withRecipe(e, Shopping.PutBack) end
    end, "On the list again, for every recipe that needs it.", "shopping put back")
    link:Hide()
    return link
end

-- The link beside the words of the line it belongs to. texts: the text of each line.
local function placeLink(b, lines, texts)
    b.link:Hide()
    for i, line in ipairs(lines) do
        if line.link then
            b.link.Put(putBackWords(b.recipe))
            b.link:ClearAllPoints()
            b.link:SetPoint("LEFT", texts[i], "LEFT", line.link, 0)
            b.link:Show()
        end
    end
end

local function recipeCross(b)
    return Kit.Cross(b, function()
        local e = b.recipe
        if e then withRecipe(e, Shopping.RemoveRecipe) end
    end, { "Take it off the list", "Its materials go with it." }, "shopping recipe remove")
end

-- A recipe as the heading of its materials: a faint band.
local function makeBand(b)
    b.band = b:CreateTexture(nil, "BACKGROUND", nil, -1)
    b.band:SetAllPoints(b)
    b.band:SetColorTexture(1, 1, 1, 0.06)
    D.ItemIcon(b, BAND_ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 8, 0)
    b.name = newText(b, "body")
    b.beside = newText(b, "small")
    b.cost = newText(b, "body", "RIGHT")
    b.link = putBackLink(b)
    b.x = recipeCross(b)
    b.x:SetPoint("RIGHT", b, "RIGHT", 0, 0)
end

local function fillBand(b, row, cols)
    local e = row.recipe
    b.recipe = e
    D.SetItemIcon(b, e.icon or NO_ICON, 1)
    b.name:SetText(row.title)
    ink(b.name, "VALUE")
    local below = {}
    for i = 2, #row.lines do below[i - 1] = row.lines[i] end
    writeLines(b, BAND_X, row.room, below, row.size)
    local y = select(5, b.name:GetPoint(1)) or 0
    b.name:SetWidth(row.nameW)
    b.beside:SetText(row.lines[1] and row.lines[1].text or "")
    ink(b.beside, "LABEL")
    place(b, b.beside, BAND_X + row.nameW + 12, row.room - row.nameW - 12, y)
    local at = { b.beside }
    for i = 1, #below do at[i + 1] = b.subs[i] end
    placeLink(b, row.lines, at)
    b.cost:SetText(groupValue(row.group))
    ink(b.cost, "VALUE")
    place(b, b.cost, cols.cost.x + cols.cost.w - row.costW, row.costW)
end

-- Two rows by name; the item's number settles two of the same name.
local function byName(a, b)
    return a.name < b.name or (a.name == b.name and a.itemID < b.itemID)
end

-- What is still to buy, by the column the player picked. Rows without a value there are
-- kept apart and go below the others, whichever way the column is sorted.
local function sorted(V, list)
    local column, down = V.sort, V.desc and true or false
    local filled, blank = {}, {}
    for _, r in ipairs(list) do
        if r.missing > 0 then
            local part = r[column] == nil and blank or filled
            part[#part + 1] = r
        end
    end
    table.sort(filled, function(a, b)
        if a[column] == b[column] then return byName(a, b) end
        return (a[column] > b[column]) == down
    end)
    table.sort(blank, byName)
    for _, r in ipairs(blank) do filled[#filled + 1] = r end
    return filled
end

-- The least the columns take for these groups, at any text size.
local function setLeast(cols, groups)
    local least = { have = 0, missing = 0, unit = 0, cost = 0 }
    local function need(id, text) least[id] = math.max(least[id], Kit.Wide(D.Right(text), "body")) end
    for _, g in ipairs(groups) do
        need("cost", padded(g.total))
        for _, d in ipairs(g.rows) do
            if d.missing > 0 then
                need("have", haveText(d))
                need("missing", Kit.Count(d.missing))
                need("unit", (priceNote(d) or "") .. padded(d.unit))
                need("cost", padded(d.cost))
            end
        end
    end
    Kit.Least(cols, least)
end

local function bandRow(g, cols, size)
    local e, costW = g.recipe, 0
    local value = groupValue(g)
    if value ~= "" then costW = Kit.Wide(D.Right(value), "body") end
    local room = cols.cost.x + cols.cost.w - costW - 14 - BAND_X
    local row = { recipe = e, group = g, size = size, costW = costW, room = room,
                  title = e.name .. " " .. TIMES .. Kit.Count(e.count) }
    row.nameW = math.min(Kit.Wide(row.title, "body"), math.floor(room * 0.6))
    row.lines = flow(recipeBits(e), room - row.nameW - 12, room, MOST_LINES)
    row.kind = "band" .. math.max(1, #row.lines)
    return row
end

-- The rows of the table t for these groups.
local function tableRows(V, t, groups)
    local rows, size = {}, V.size
    local function gap() rows[#rows + 1] = { kind = "gap", dim = true } end
    setLeast(t.cols, groups)
    local cols = t.list.head:Layout(t.Width())
    for _, g in ipairs(groups) do
        gap()
        if g.kind == "recipe" then
            rows[#rows + 1] = bandRow(g, cols, size)
        elseif g.kind ~= "all" then
            rows[#rows + 1] = { kind = "group", dim = true, group = g }
        end
        local inset = (g.kind == "recipe" or g.kind == "hand") and INSET or 0
        local room = cols.name.w - NAME_X - inset
        for _, d in ipairs(sorted(V, g.rows)) do
            local lines = flow(itemBits(d, g.kind), room, room, MOST_LINES)
            -- the row carries its item one level down: kind and dim are the table's
            rows[#rows + 1] = { kind = "line" .. #lines, item = d, itemID = d.itemID, inset = inset, lines = lines, size = size }
        end
    end
    return rows
end

local function onRowClick(V, b, row, button)
    if row.recipe then return Tab.RecipeMenu(b, row.recipe) end
    if not row.item then return end
    if button == "RightButton" then return Tab.ItemMenu(b, row.item, V.Say) end
    if row.item.vendor then return V.Say("A vendor sells " .. row.item.name .. ".") end
    local ok, why = nil, Shopping.WhyClosed()
    if not why then ok, why = Shopping.BuyItem(row.itemID) end
    V.Say(not ok and why or nil, "WARN")
end

local function onRowEnter(b, row)
    if row.item then return Tab.ItemTip(b, row.item) end
    if row.recipe then Tab.RecipeTip(b, row.recipe) end
end

-- right: what stays free at the page's right. -> { host, list, cols, heights, Width() }
-- It stands on a frame of its own, so that hiding it takes its scroll bar along.
local function makeTable(V, cols, right)
    local t = { cols = cols, heights = { group = 25, gap = 6 }, host = CreateFrame("Frame", nil, V.page) }
    t.host:SetAllPoints(V.page)
    t.host.win = V.page.win
    local make, fill = { group = makeGroup, gap = function() end }, { group = fillGroup, gap = function() end }
    for i = 0, MOST_LINES do make["line" .. i], fill["line" .. i] = makeLine, fillLine end
    for i = 1, MOST_LINES do make["band" .. i], fill["band" .. i] = makeBand, fillBand end
    t.list = D.Table(t.host, {
        head = cols, top = TOP, bottom = FOOT, right = right, rowHeight = t.heights, make = make, fill = fill,
        onSort = V.Guard(function(id, desc)
            V.sort, V.desc = id, desc
            V.Repaint()
        end, "shopping sort"),
        onClick = V.Guard(function(b, row, _, button) onRowClick(V, b, row, button) end, "shopping row"),
        onEnter = V.Guard(onRowEnter, "shopping tooltip"),
        onLeave = Kit.HideTip,
    })
    function t.Width() return (Kit.Size(V.page)) - 2 * EDGE - right end
    return t
end

local function sizeOf(fs, else_)
    local _, size = fs:GetFont()
    return type(size) == "number" and not ns.IsSecret(size) and size > 0 and size or else_
end

local function paintList(V, groups)
    V.size = { body = sizeOf(V.bodyText, 13), small = sizeOf(V.status, 12) }
    local wide = #groups > 0 and Shopping.Group() == "recipe"
    local t, other = wide and V.whole or V.beside, wide and V.beside or V.whole
    for i = 0, MOST_LINES do t.heights["line" .. i] = heightOf(i, V.size, 37) end
    for i = 1, MOST_LINES do t.heights["band" .. i] = heightOf(i - 1, V.size, 30) end
    t.heights.group = math.max(25, math.ceil(V.size.small) + 13)
    other.host:Hide()
    t.host:Show()
    V.table = t.list
    t.list.head:SetSort(V.sort, V.desc)
    t.list:SetRows(tableRows(V, t, groups), true)
    return wide
end

---------------------------------------------------------------------------
-- The recipes at the right
---------------------------------------------------------------------------

local SIDE_NAME = 40             -- a recipe's name there
local SIDE_X = 26                -- its x, and the number left of that

local function makeSideRow(parent)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.lit:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    b.lit:SetColorTexture(1, 1, 1, 0.06)
    b.lit:Hide()
    D.ItemIcon(b, ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 2, 0)
    b.name = newText(b, "body")
    b.count = newText(b, "small", "RIGHT")
    b.count:SetPoint("RIGHT", b, "RIGHT", -SIDE_X, 0)
    b.link = putBackLink(b)
    b.x = recipeCross(b)
    b.x:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b:SetScript("OnEnter", ns.Guard(function(self)
        self.lit:Show()
        if self.recipe then Tab.RecipeTip(self, self.recipe, "ANCHOR_LEFT") end
    end, "shopping recipe tooltip"))
    b:SetScript("OnLeave", ns.Guard(function(self)
        self.lit:Hide()
        Kit.HideTip(self)
    end, "shopping recipe tooltip"))
    b:SetScript("OnClick", ns.Guard(function(self)
        if self.recipe then Tab.RecipeMenu(self, self.recipe) end
    end, "shopping recipe"))
    return b
end

-- The column reaches past its rows for the coins; with a scroll bar it ends with them, so
-- that the bar stays inside the window.
local function placeSide(V, long)
    V.side:SetPoint("TOPRIGHT", V.page, "TOPRIGHT", -EDGE + (long and 0 or D.EDGE_ROOM), -TOP - V.sideHead.HEIGHT)
end

-- The words of a heading in the middle of its height, as the table has them.
local function levelHead(head)
    head.text:ClearAllPoints()
    head.value:ClearAllPoints()
    head.value:SetPoint("RIGHT", head, "RIGHT", 0, 0)
    head.text:SetPoint("LEFT", head, "LEFT", 0, 0)
    head.text:SetPoint("RIGHT", head.value, "LEFT", -8, 0)
end

local function paintSide(V, shown)
    V.sideHead:SetShown(shown)
    V.side:SetShown(shown)
    if not shown then return end
    local recipes, s, size = Shopping.Recipes(), V.stack, V.size
    V.sideHead.Put("Recipes", tostring(#recipes))
    levelHead(V.sideHead)
    if not s then return end
    D.FillStack(s, function(long) placeSide(V, long) end, function()
        if #recipes == 0 then
            s:Text("Each recipe you add shows here, and its materials in the list.", { color = API.Colors().LABEL, size = 12 })
        end
        for _, e in ipairs(recipes) do
            local count = TIMES .. Kit.Count(e.count)
            local room = s:Width() - SIDE_NAME - SIDE_X - Kit.Wide(count) - 8
            local lines = flow(recipeBits(e), room, room, MOST_LINES + 1)
            local b = s:Piece("coffersrecipe", makeSideRow, heightOf(#lines, size, 38), 2)
            b.recipe = e
            b.lit:SetShown(b:IsMouseOver() == true)
            D.SetItemIcon(b, e.icon or NO_ICON, 1)
            b.name:SetText(e.name)
            ink(b.name, "VALUE")
            writeLines(b, SIDE_NAME, room, lines, size)
            placeLink(b, lines, b.subs or {})
            b.count:SetText(count)
            ink(b.count, "VALUE")
        end
    end)
end

---------------------------------------------------------------------------
-- Adding an item by hand
---------------------------------------------------------------------------

-- The item a text names: a link, a number, or a name the game has loaded.
local function itemOf(words)
    local ok, id = pcall(C_Item.GetItemInfoInstant, tonumber(words) or words)
    if ok and not ns.IsSecret(id) and type(id) == "number" then return id end
    return nil
end

local function add(V, itemID)
    local qty = math.max(1, tonumber(V.qty:GetText()) or 1)
    if not Shopping.Add(itemID, qty) then return V.Say("Nothing can be saved right now.", "WARN") end
    V.item.Put("")
    V.qty:SetText("")
    V.item:ClearFocus()
    V.qty:ClearFocus()
    V.Say(string.format("Added %s %s %s.", Kit.Count(qty), TIMES, (Shopping.ItemInfo(itemID))), "LABEL")
end

-- The cursor goes on to the amount once an item is picked. Enter there adds it.
local function onPicked(V)
    V.qty:SetFocus()
    V.qty:HighlightText()
end

-- Part of a name fills in the item it finds first, so nothing is added by mistake.
local function addTyped(V)
    local words = strtrim(V.item:GetText() or "")
    if words == "" then
        V.item:SetFocus()
        return V.Say("Type an item's name first, or Shift-click one into the box.")
    end
    local itemID = V.item.itemID or itemOf(words)
    if itemID then return add(V, itemID) end
    ns.Maths.Find(words, 8, function(hits)
        if strtrim(V.item:GetText() or "") ~= words then return end
        local hit = hits and hits[1]
        for _, h in ipairs(hits or {}) do
            if h.name and h.name:lower() == words:lower() then return add(V, h.itemID) end
        end
        if hit then return V.item.Take(hit.itemID, hit.name) end
        V.Say("Nothing is called that here. Shift-click the item, or type its number.", "WARN")
    end)
end

---------------------------------------------------------------------------
-- The row on top
---------------------------------------------------------------------------

local GROUPS = {
    { key = "where", text = "Where to buy it", label = "Group: where to buy it" },
    { key = "recipe", text = "Recipe", label = "Group: recipe" },
    { key = "none", text = "No groups", label = "Group: none" },
}

local function groupLabel(short)
    for _, g in ipairs(GROUPS) do
        if g.key == Shopping.Group() then return short and g.text or g.label end
    end
end

local function countItems()
    local out = { { key = false, text = "All characters" }, { key = "me", text = "Only the one you're on" } }
    for _, c in ipairs(Kit.Chars()) do out[#out + 1] = { key = c.charKey, text = c.label } end
    return out
end

local function countLabel(short)
    local from = Shopping.From()
    if not from then return short and "All characters" or "Count: all characters" end
    if from == "me" then return short and "The one you're on" or "Count: the one you're on" end
    for _, c in ipairs(Kit.Chars()) do
        if c.charKey == from then return (short and "Only " or "Count: ") .. c.label end
    end
    return ""
end

-- Finds the width a dropdown's words need. -> it
local function fitPick(b, short)
    b.short, b.w = short, nil
    b.Paint()
    b.w = math.max(PICK_W, math.ceil(b:GetWidth()))
    return b.w
end

local function sumWords(copper, count)
    local items = Kit.Count(count) .. (count == 1 and " item" or " items")
    if copper <= 0 then return { items } end
    return { items .. ", about " .. padded(copper), items .. ", " .. padded(copper), padded(copper) }
end

-- From the right edge in: Add, the amount, the item, whose materials count, the groups, and
-- the total in what is left. Short of room the item's box gives way first, then the words
-- in front of the choices go, then the dropdowns get narrower.
local function paintTop(V, copper, count)
    local picks = { V.group }
    V.count:SetShown(#Kit.Chars() > 1)
    if V.count:IsShown() then picks[2] = V.count end

    V.add.FitWidth(66)
    local qtyW = math.max(44, Kit.Wide("0000", "body") + 14)
    local fixed = V.add:GetWidth() + 6 + qtyW + 6 + 16 + #picks * Kit.GAP + 8
    local words = sumWords(copper, count)
    local room = Kit.Size(V.page) - 2 * EDGE - fixed
    local sum, find = Kit.Wide(D.Right(words[1]), "head"), FIND_W
    local function picksW(short)
        local w = 0
        for _, b in ipairs(picks) do w = w + fitPick(b, short) end
        return w
    end
    local wide = picksW(false)
    find = math.max(FIND_LEAST, math.min(FIND_W, room - sum - wide))
    if room - sum - wide - find < 0 then wide = picksW(true) end
    local short = room - sum - wide - find
    if short < 0 then
        local each = math.min(math.ceil(-short / #picks), 48)
        for _, b in ipairs(picks) do b.w = b.w - each end
        wide = wide - each * #picks
    end
    for _, b in ipairs(picks) do b.Paint() end
    find = math.max(FIND_LEAST, math.min(FIND_W, room - sum - wide))
    local left = math.max(60, room - wide - find)
    local text = words[#words]
    for _, w in ipairs(words) do
        if Kit.Wide(D.Right(w), "head") <= left then
            text = w
            break
        end
    end
    V.sum:SetText(text)
    V.sum:SetWidth(left)
    ink(V.sum, "TITLE")

    V.qty:SetWidth(qtyW)
    V.item:SetWidth(find)
    local anchor, gap = V.item, 16
    for i = #picks, 1, -1 do
        picks[i]:ClearAllPoints()
        picks[i]:SetPoint("RIGHT", anchor, "LEFT", -gap, 0)
        anchor, gap = picks[i], Kit.GAP
    end
end

---------------------------------------------------------------------------
-- The row at the bottom
---------------------------------------------------------------------------

-- Whether prices can be asked for right now.
local function canSearch() return D.AtAuction() and D.Has("requests") end

local function updatePrices(V)
    local ok, why = Shopping.SearchAll(V.Guard(function(done, total, finished)
        if not finished then return repaint() end
        V.Say(done >= total and "Prices updated." or string.format("The search ended after %d of %d.", done, total))
        repaint()
    end, "shopping search progress"))
    V.Say(not ok and why or nil, "WARN")
    repaint()   -- the other view counts along
end

local function openNext(V)
    local ok, why = Shopping.BuyNext()
    V.Say(not ok and why or nil, "WARN")
end

-- What stands at the bottom when there is nothing to answer, the fullest words first.
local function hints(V, count, unpriced)
    local done, total = Shopping.Searching()
    if done then return { string.format("Searching %d of %d", done, total) } end
    if count == 0 then return { "" } end
    local closed = Shopping.WhyClosed()
    local what = not closed and "Click an item to open it on Buy. Right-click for more."
        or (D.AtAuction() and closed or "Open the auction house to update prices and buy.") .. " Right-click an item for more."
    if unpriced == 0 then return { what } end
    local missing = unpriced == 1 and "1 item has no price yet" or unpriced .. " items have no price yet"
    if canSearch() then return { missing .. ": press Update prices. " .. what, missing .. ": press Update prices." } end
    return { missing .. ". " .. what, missing .. (D.AtAuction() and "." or ". Open the auction house to get it.") }
end

local function paintFoot(V, count, unpriced)
    local any = count > 0 or #Shopping.Recipes() > 0
    local open, search = Shopping.WhyClosed() == nil, canSearch()
    local house = not V.away or open or search   -- the buttons of the auction house
    V.next:SetShown(house and (not V.away or open))
    V.search:SetShown(house and (not V.away or search))
    V.more:SetShown(house)
    V.copy:SetShown(not house)
    V.clear:SetShown(not house)

    local left = EDGE
    if V.next:IsShown() then
        local row, why = Shopping.Upcoming()
        V.next.item, V.next.why = row, why
        local words = row and "Next: " .. row.name or "Next"
        local w = math.max(160, math.min(240, Kit.Wide(words, "body") + 24))
        V.next.text:SetWidth(0)
        V.next.text:SetText(words)
        V.next:SetWidth(w)
        V.next.text:SetWidth(w - 16)
        V.next.SetOff(row == nil)
        API.MainButton(V.next, row ~= nil)
        left = left + w + 14
    end

    local right = EDGE
    local function put(b)
        if not b:IsShown() then return end
        b:ClearAllPoints()
        b:SetPoint("BOTTOMRIGHT", V.page, "BOTTOMRIGHT", -right, 12)
        right = right + b:GetWidth() + Kit.GAP
    end
    V.more.w = math.max(88, Kit.Wide("More", "body") + 40)
    V.more.Paint()
    V.more.SetOff(not any, "Your shopping list is empty.")
    V.clear.FitWidth(88)
    V.clear.SetOff(not any)
    put(V.more)
    put(V.clear)
    V.search.why = not search and "DaylightUI's auction house is off." or count == 0 and "There is nothing left to buy." or nil
    V.search.FitWidth(110)
    V.search.SetOff(V.search.why ~= nil or Shopping.Searching() ~= nil)
    V.copy.FitWidth(110)
    V.copy.SetOff(count == 0)
    put(V.search)
    put(V.copy)

    local room = Kit.Size(V.page) - left - right - 8
    local said = V.said
    local words = said and { said.text } or hints(V, count, unpriced)
    local text = words[#words]
    for _, w in ipairs(words) do
        if Kit.Wide(w) <= room then
            text = w
            break
        end
    end
    V.status:ClearAllPoints()
    V.status:SetPoint("LEFT", V.page, "BOTTOMLEFT", left, 26)
    V.status:SetWidth(math.max(20, room))
    V.status:SetText(text)
    ink(V.status, said and said.role or "LABEL")
end

---------------------------------------------------------------------------
-- Nothing to show
---------------------------------------------------------------------------

local function paintEmpty(V, shown)
    V.empty:SetShown(shown)
    if not shown then return end
    local recipes = Shopping.Recipes()
    local new, title, words = #recipes == 0, "Nothing left to buy", "You have it all, or it's in the mail."
    for _, e in ipairs(recipes) do
        if e.state == "unread" then
            words = "Open the professions of the recipes at the right once, so their materials can be read."
            break
        elseif e.state == "removed" then
            words = "You took materials off. The recipes at the right put them back."
        end
    end
    if new then title, words = "Nothing on your list yet", "or add an item by name above" end
    V.empty.title:SetText(title)
    V.empty.words:SetText(words)
    ink(V.empty.title, "TITLE")
    ink(V.empty.words, "LABEL")
    V.empty.go:SetShown(new)
    V.empty.go.FitWidth(213)
    V.empty.words:ClearAllPoints()
    V.empty.words:SetPoint("TOP", new and V.empty.go or V.empty.title, "BOTTOM", 0, new and -12 or -8)
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function paint(V)
    if V.broken then return end
    local copper, count, unpriced = Shopping.Total()
    local groups = Shopping.Groups()
    paintTop(V, copper, count)
    local wide = paintList(V, groups)
    paintSide(V, not wide)
    paintEmpty(V, #groups == 0)
    paintFoot(V, count, unpriced)
end

local function button(V, text, onClick, where)
    local b = API.Button(V.page, text, 28)
    b:SetMotionScriptsWhileDisabled(true)   -- its tooltip says why it is off
    b:SetScript("OnClick", V.Guard(onClick, where))
    return b
end

local function buildTop(V)
    local page = V.page
    V.sum = newText(page, "head")
    V.sum:SetPoint("LEFT", page, "TOPLEFT", EDGE, -Kit.TOP - Kit.H / 2)
    V.bodyText = newText(page, "body")      -- only to read its size
    V.bodyText:Hide()

    V.add = API.Button(page, "Add", Kit.H)
    V.add:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -Kit.TOP)
    V.add:SetScript("OnClick", V.Guard(function() addTyped(V) end, "shopping add"))
    V.qty = API.Input(page, { numeric = true, justify = "CENTER", maxLetters = 4, hint = "1", height = Kit.H })
    V.qty:SetPoint("RIGHT", V.add, "LEFT", -6, 0)
    V.item = Kit.Finder(page, {
        hint = "Add an item by name", tab = V.linkTab, where = "shopping add box", onPick = function() onPicked(V) end,
        onEnter = V.Guard(function() addTyped(V) end, "shopping add"),
    })
    V.item:SetPoint("RIGHT", V.qty, "LEFT", -6, 0)
    V.qty:SetScript("OnEnterPressed", V.Guard(function() addTyped(V) end, "shopping add"))
    V.qty:SetScript("OnTabPressed", V.Guard(function() V.item:SetFocus() end, "shopping add"))
    V.item:SetScript("OnTabPressed", V.Guard(function() onPicked(V) end, "shopping add"))
    Kit.AddTip(V.qty, "How many", nil, "shopping add")

    V.group = Kit.Pick(page, {
        where = "shopping group", items = function() return GROUPS end, current = Shopping.Group,
        label = function() return groupLabel(V.group and V.group.short) end, tip = "How the list is grouped.",
        onPick = function(key)
            if not Shopping.SetGroup(key) then V.Say("Nothing can be saved right now.", "WARN") end
        end,
    })
    V.count = Kit.Pick(page, {
        where = "shopping count", items = countItems, current = function() return Shopping.From() or false end,
        label = function() return countLabel(V.count and V.count.short) end,
        tip = "Whose bags and bank count as what you have.",
        onPick = function(key)
            if not Shopping.SetFrom(key or nil) then V.Say("Nothing can be saved right now.", "WARN") end
        end,
    })
end

local function buildFoot(V)
    local page = V.page
    local rule = API.Rule(page)
    rule:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", EDGE, 49)
    rule:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -EDGE, 49)
    V.status = newText(page, "small")

    V.next = button(V, "Next", function() openNext(V) end, "shopping next")
    V.next:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", EDGE, 12)
    V.next.text:SetWordWrap(false)
    Kit.AddTip(V.next, function() return V.next.item and V.next.item.name or "Next" end, function()
        if not V.next.item then return V.next.why end
        return "Opens it on the Buy tab with the amount filled in. You buy it there. Press again to skip to the one after."
    end, "shopping next")
    V.search = button(V, "Update prices", function() updatePrices(V) end, "shopping update prices")
    Kit.AddTip(V.search, "Update prices", function()
        local lines = { "Looks up today's lowest price for everything on the list." }
        lines[2] = V.search.why or Shopping.Searching() and "It is running." or nil
        return lines
    end, "shopping update prices")
    V.copy = button(V, "Copy as text", function(b) Tab.Copy(b) end, "shopping copy")
    V.clear = button(V, "Clear list", function(b) Tab.Clear(b, V.Say) end, "shopping clear")
    V.more = Kit.Pick(page, {
        w = 88, where = "shopping more", label = function() return "More" end,
        items = function()
            local _, count = Shopping.Total()
            return { { key = "copy", text = "Copy as text", off = count == 0 }, { key = "clear", text = "Clear list" } }
        end,
        onPick = function(key)
            if key == "copy" then Tab.Copy(V.more) else Tab.Clear(V.more, V.Say) end
        end,
    })
    V.more:SetHeight(28)
end

local function buildEmpty(V)
    local view = V.beside.list.view
    local f = CreateFrame("Frame", nil, V.page)
    f:SetFrameLevel(view:GetFrameLevel() + 5)
    f:SetSize(420, 90)
    f:SetPoint("TOP", view, "TOP", 0, -132)
    f.title = newText(f, "head", "CENTER")
    f.title:SetPoint("TOP", f, "TOP", 0, 0)
    f.go = API.Button(f, "Pick a recipe in What to make", 28)
    f.go:SetPoint("TOP", f.title, "BOTTOM", 0, -13)
    f.go:SetScript("OnClick", V.Guard(function() ns.Window.Open("make") end, "shopping to What to make"))
    API.MainButton(f.go, true)
    f.words = API.Text(f, "small", "CENTER")
    f.words:SetWidth(420)
    f:Hide()
    V.empty = f
end

local function build(V)
    local page = V.page
    if not (D.Has("table") and D.Has("itemicon")) then
        V.sum = newText(page, "head")
        V.sum:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
        V.sum:SetText("This DaylightUI can't draw the list here.")
        V.status = newText(page, "small")
        V.status:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -38)
        V.status:SetText("It still shows in the profession window, and with /coffers list.")
        V.broken = true
        return
    end
    buildTop(V)
    buildFoot(V)
    -- the recipes' heading stands on the same line as the columns'
    V.sideHead = Kit.Section(page)
    V.sideHead:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -TOP)
    V.sideHead:SetWidth(SIDE_W)
    V.side = CreateFrame("Frame", nil, page)
    placeSide(V, false)
    V.side:SetPoint("BOTTOMLEFT", page, "BOTTOMRIGHT", -EDGE - SIDE_W, FOOT)
    if D.Has("stack") then V.stack = D.Stack(V.side, { top = 8, bottom = 0, side = 0 }) end

    V.beside = makeTable(V, columns(44, 62, 92, 106), SIDE_W + SIDE_GAP)
    V.whole = makeTable(V, columns(80, 102, 142, 162), 0)
    buildEmpty(V)
end

function Tab.View(page, opts)
    opts = opts or {}
    local V = { page = page, away = opts.away == true, linkTab = opts.linkTab, sort = "cost", desc = true }
    -- errors count apart for each place, so one can't switch off the other
    function V.Guard(fn, where) return ns.Guard(fn, V.away and where .. ", Coffers window" or where) end
    function V.Paint() paint(V) end
    V.Repaint = V.Guard(function()
        if page:IsVisible() then paint(V) end
    end, "shopping view")
    function V.Say(text, role)
        local said = text and { text = text, role = role or "LABEL" } or nil
        V.said = said
        V.Repaint()
        if said then
            ns.After(SAID_FOR, function()
                if V.said ~= said then return end
                V.said = nil
                V.Repaint()
            end, "shopping answer")
        end
    end
    build(V)
    -- an answer from an earlier look says nothing about now
    if V.away then ns.HookScript(page, "OnHide", function() V.said = nil end, "shopping view hidden") end
    views[#views + 1] = V
    return V
end

ns.Listen("ShoppingChanged", repaint, "shopping views")
D.Style(repaint, "shopping view colors")

---------------------------------------------------------------------------
-- The auction house: the tab there, and the buttons elsewhere that need it
---------------------------------------------------------------------------

local tab   -- the view on the auction window's tab
D.AddTab("cofferslist", "Shopping", {
    build = function(page) tab = Tab.View(page, { linkTab = "cofferslist" }) end,
    fill = function() if tab then tab.Paint() end end,
    shown = function() return ns.Opt("ah.shopping") ~= false end,
})
D.OnAuction("WindowClosed", function()
    if tab then tab.said = nil end
end, "shopping tab closed")

-- A frame later: by then the auction house and its window both know they're open or shut.
local function houseChanged()
    ns.Debounce("shopping auction house", 0, function()
        for _, V in ipairs(views) do
            if V.away then
                V.said = nil
                V.Repaint()
            end
        end
    end)
end
for _, signal in ipairs({ "Opened", "Closed", "WindowOpened", "WindowClosed" }) do
    D.OnAuction(signal, houseChanged, "shopping auction house")
end
