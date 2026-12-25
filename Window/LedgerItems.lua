-- EmberSoul Coffers: the Items view of the Ledger page (GPL-3.0, see Core.lua).
--
-- The items the player follows: how many were bought and sold on the auction house, what
-- they earned and cost, and the difference. It starts empty. An item is added by name, by
-- its number, or with a Shift-click into the box; the List's menu adds one too. The engine
-- counts the past entries of a new item (Ledger.Follow) and keeps its totals for good.
-- An item taken off with its x is only let go for real once Undo is no longer offered: at
-- the next change, when the view goes away, or at logout. Its totals are untouched until
-- then, so Undo brings back everything.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Maths, Shopping, Window, LP = ns.Maths, ns.Shopping, ns.Window, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local EDGE = LP.EDGE
local BOX_W = 260
local TOP = 36                 -- above the table: the box to add an item
local FOOT_H = 28              -- the total line
local ROW_H, ICON = 28, 20
local NAME_LEAST = 200         -- the least room for an item's name before amounts get shorter
local GAPS = 6 * 8             -- between the table's columns
local FOUND_W, FOUND_MAX, FOUND_ROW, FOUND_PAD = 340, 8, 28, 6
local TYPING = 0.25            -- seconds without a key before a search starts
local LINK_LIFE = 1            -- seconds a Shift-clicked item stands for the name in the box
local SAID_W = 330             -- px for the words at the bottom left
local NO_ICON = 134400         -- the game's question mark
local COUNTING = "Counting..."
local READ_ONLY = "Nothing can be saved right now."

local NOTE = "Bought and sold are from the auction house. Earned and spent are from every source."
local NOTE_ONLY = "Only what's picked above is counted here."
local NOTE_ZONE = "Zones aren't saved for items, so every zone counts here."
local NOTE_SHORT = "Some archived entries couldn't be read, so some totals are too low."
local SHORT = "Some archived entries couldn't be read, so these totals are too low. Coffers tries again at your next login."
local EMPTY = "No items yet. Type a name in the box above, Shift-click an item into it, or right-click an entry in the List to follow its item. What you bought and sold before counts too."
local NONE = "No match. By name, only items you own, have looked at or have a price for can be found. Shift-click the item into the box, or type its ID."

local COLS = {
    { id = "name", text = "Item", fill = true, sort = true },
    { id = "bought", text = "Bought", width = 60, justify = "RIGHT", sort = true, highFirst = true },
    { id = "sold", text = "Sold", width = 60, justify = "RIGHT", sort = true, highFirst = true },
    { id = "earned", text = "Earned", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "spent", text = "Spent", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Difference", width = 90, justify = "RIGHT", sort = true, highFirst = true },
    { id = "off", text = "", width = 20 },
}
local NUMBERS = { "bought", "sold", "earned", "spent", "net" }

local state                    -- LP.State(), from the last fill
local V = {}
local sortID, desc = "name", false
local gone                     -- { id, name }: taken off the list, still followed until settle()
local said                     -- { text, short }: the answer to the last change
local query, hits = "", nil    -- what is typed, and what was found for it (nil while it runs)
local takeFirst = false        -- the running search adds its best match by itself
local entered = false          -- Enter asked for it: without a match of just that name, the first
local linked = {}              -- { id, name, at }: the last Shift-clicked item

local function guard(fn, where) return ns.Guard(fn, "ledger items " .. where) end

---------------------------------------------------------------------------
-- Following and letting go
---------------------------------------------------------------------------

-- Lets go of the item that was taken off. Undo is over.
local function settle()
    if not gone then return end
    local id = gone.id
    gone = nil
    Ledger.Unfollow(id)
end

local function undo()
    said = gone and { "Following " .. gone.name .. " again", "Following it again" } or nil
    gone = nil
    LP.Refresh()
end

local function follow(itemID)
    local name = Shopping.ItemInfo(itemID)
    if gone and gone.id == itemID then
        undo()
    else
        settle()
        if Ledger.IsFollowed(itemID) then
            said = { "You already follow " .. name, "You already follow it" }
        elseif Ledger.Follow(itemID) then
            said = { "Following " .. name, "Following it now" }
        else
            said = { READ_ONLY, READ_ONLY }
        end
    end
    V.box:SetText("")
    LP.Refresh()
end

local function takeOff(row)
    settle()
    if Data.CanWrite() then
        gone = { id = row.itemID, name = row.name }
        said = { "Stopped following " .. row.name, "Stopped following it" }
    else
        said = { READ_ONLY, READ_ONLY }
    end
    LP.Refresh()
end

ns.On("PLAYER_LOGOUT", settle, "ledger items logout")
ns.Listen("WindowClosed", settle, "ledger items window closed")

-- The page is also hidden when only the interface is (Alt+Z, a cinematic). The view is
-- then still open, and Undo has to work when the interface comes back.
local function onlyHidden()
    return Window.IsOpen() and Window.Tab() == "ledger" and LP.State().view == "items"
end

---------------------------------------------------------------------------
-- Finding an item to add
---------------------------------------------------------------------------

local function foundTip(b)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(b.itemID)
    GameTooltip:Show()
end

local function foundRow(i)
    local b = V.found.rows[i]
    if b then return b end
    b = CreateFrame("Button", nil, V.found)
    b:SetHeight(FOUND_ROW)
    b:SetPoint("TOPLEFT", V.found, "TOPLEFT", FOUND_PAD, -FOUND_PAD - (i - 1) * FOUND_ROW)
    b:SetPoint("TOPRIGHT", V.found, "TOPRIGHT", -FOUND_PAD, -FOUND_PAD - (i - 1) * FOUND_ROW)
    b.hi = b:CreateTexture(nil, "BACKGROUND")
    b.hi:SetColorTexture(1, 1, 1, 0.06)
    b.hi:SetAllPoints(b)
    b.hi:Hide()
    b.name = newText(b, "body")
    if D.Has("itemicon") then
        D.ItemIcon(b, ICON)
        b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    end
    b.has = newText(b, "small", "RIGHT")
    b.has:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    b.name:SetPoint("LEFT", b, "LEFT", b.edge and ICON + 14 or 6, 0)
    b.name:SetPoint("RIGHT", b.has, "LEFT", -8, 0)
    b:SetScript("OnClick", guard(function(self) follow(self.itemID) end, "found"))
    b:SetScript("OnEnter", guard(function(self)
        API.Light(self.hi, true)
        foundTip(self)
    end, "found tooltip"))
    b:SetScript("OnLeave", guard(function(self)
        API.Light(self.hi, false)
        Kit.HideTip(self)
    end, "found tooltip"))
    V.found.rows[i] = b
    return b
end

local function following(itemID)
    return Ledger.IsFollowed(itemID) and not (gone and gone.id == itemID)
end

-- What the search found, under the box and over the table while something is typed.
local function paintFound()
    local f = V.found
    f:SetShown(query ~= "")
    V.empty:SetShown(query == "" and #V.rows == 0)   -- the list would cover half of it
    if query == "" then return end
    local n = math.min(FOUND_MAX, hits and #hits or 0)
    for i = 1, math.max(n, #f.rows) do
        local b, hit = foundRow(i), hits and hits[i]
        b:SetShown(i <= n)
        if i <= n then
            b.itemID = hit.itemID
            if b.edge then D.SetItemIcon(b, hit.icon or NO_ICON, hit.quality) end
            b.name:SetText(hit.name)
            if hit.quality then b.name:SetTextColor(D.QualityColor(hit.quality)) else ink(b.name, "VALUE") end
            b.has:SetText(following(hit.itemID) and "followed" or "")
            ink(b.has, "LABEL")
        end
    end
    local text = not hits and "Searching..." or n == 0 and NONE
        or #hits > FOUND_MAX and "There are more. Type more of the name." or ""
    local y = FOUND_PAD + n * FOUND_ROW
    f.note:ClearAllPoints()
    f.note:SetPoint("TOPLEFT", f, "TOPLEFT", FOUND_PAD + 6, -y - 6)
    f.note:SetWidth(FOUND_W - 2 * FOUND_PAD - 12)
    f.note:SetText(text)
    ink(f.note, "LABEL")
    f:SetHeight(y + FOUND_PAD + (text ~= "" and math.ceil(f.note:GetStringHeight()) + 10 or 0))
end

-- The item a Shift-click just put in the box, by its link: a name may stand for several
-- items, or for one a search can't find.
local function linkedItem()
    return linked.id and linked.name == query and GetTime() - linked.at < LINK_LIFE and linked.id or nil
end

-- What is added without a click: the only item of just that name, or the first after Enter.
local function best()
    local want, exact, several = query:lower(), nil, false
    for _, h in ipairs(hits) do
        if h.name:lower() == want then
            several = exact ~= nil
            exact = exact or h.itemID
        end
    end
    if exact and (entered or not several) then return exact end
    return hits[1] and (entered or #hits == 1) and hits[1].itemID or nil
end

local function search()
    if query == "" then return end
    local id = takeFirst and linkedItem()
    if id then return follow(id) end
    hits = nil
    Maths.Find(query, FOUND_MAX + 1, function(rows)
        if not rows or query == "" then return end
        hits = rows
        local first = takeFirst and best()
        takeFirst, entered = false, false
        if not V.host:IsVisible() then return end
        if first then return follow(first) end
        paintFound()
    end)
end

local function setQuery(text, byPlayer)
    text = strtrim(text or "")
    if text == query then return end
    query, hits, entered = text, nil, false
    -- a Shift-clicked item lands in the box as its name, a pasted link is one already
    takeFirst = text ~= "" and (not byPlayer or text:find("item:%d") ~= nil)
    if text == "" then
        Maths.Find("", 1, function() end)   -- drops one that still runs
        ns.Debounce("ledger items search", 0, function() end)
    else
        ns.Debounce("ledger items search", takeFirst and 0 or TYPING, search, "ledger items search")
    end
    paintFound()
end

local function addNow()
    if query == "" then return V.box:ClearFocus() end
    takeFirst, entered = true, true
    if hits then
        local id = best()
        takeFirst, entered = false, false
        if id then follow(id) end
        return
    end
    ns.Debounce("ledger items search", 0, search, "ledger items search")
end

ns.HookSecure(nil, "HandleModifiedItemClick", function(link)
    if not V.box or ns.IsSecret(link) or type(link) ~= "string" or not IsModifiedClick("CHATLINK") then return end
    local id = tonumber(link:match("item:(%d+)"))
    local name = id and C_Item.GetItemInfo(link)
    if ns.IsSecret(name) or type(name) ~= "string" then return end
    linked.id, linked.name, linked.at = id, strtrim(name), GetTime()
end, "ledger items link")

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------

local function openPrices(itemID) Window.Open("prices", { itemID = itemID }) end

local function rowMenu(b, row)
    API.Menu(b, { "prices", "entries", "stop" }, {
        prices = "See its prices", entries = "Show its entries", stop = "Stop following",
    }, nil, guard(function(key)
        if key == "prices" then return openPrices(row.itemID) end
        if key == "stop" then return takeOff(row) end
        LP.Set({ view = "list", search = row.name })
    end, "menu"), 150, { atCursor = true })
end

local function makeRow(b)
    if D.Has("itemicon") then D.ItemIcon(b, ICON) end
    b.name = newText(b, "body")
    for _, id in ipairs(NUMBERS) do b[id] = newText(b, "body", "RIGHT") end
    b.off = API.Close(b, guard(function() if b.row then takeOff(b.row) end end, "remove"), 20)
    ns.HookScript(b.off, "OnEnter", function(self)
        Kit.Tip(self, "Stop following", "Takes it off this list and forgets its totals. You can still undo it at the bottom of the page.")
    end, "ledger items remove tooltip")
    ns.HookScript(b.off, "OnLeave", Kit.HideTip, "ledger items remove tooltip")
end

-- The numbers of an item, or of the total line.
local function putNumbers(b, cols, t)
    Kit.Lay(b, cols, NUMBERS)
    if t.busy then
        for _, id in ipairs(NUMBERS) do b[id]:SetText("") end
        b.net:SetText(COUNTING)
        return ink(b.net, "LABEL")
    end
    local function put(id, text, role)
        b[id]:SetText(t[id] > 0 and text or "-")
        ink(b[id], t[id] > 0 and role or "OFF")
    end
    local function money(copper) return V.short and Kit.Short(copper) or D.Money(copper, { color = false, pad = true }) end
    put("bought", Kit.Count(t.bought), "TEXT")
    put("sold", Kit.Count(t.sold), "TEXT")
    put("earned", money(t.earned), "GOOD")
    put("spent", money(t.spent), "BAD")
    if V.short then
        b.net:SetText(Kit.Short(t.net, true))
        ink(b.net, t.net > 0 and "GOOD" or t.net < 0 and "BAD" or "LABEL")
    else
        Kit.Amount(b.net, t.net, { sign = true, pad = true })
    end
end

local function fillRow(b, row, cols)
    b.row = row
    local x, w = cols.name.x, cols.name.w
    local inset = 0
    if b.edge then
        D.SetItemIcon(b, row.icon or NO_ICON, row.quality)
        b.edge:ClearAllPoints()
        b.edge:SetPoint("LEFT", b, "LEFT", x + 2, 0)
        inset = ICON + 12
    end
    b.name:ClearAllPoints()
    b.name:SetPoint("LEFT", b, "LEFT", x + inset, 0)
    b.name:SetWidth(math.max(1, w - inset))
    b.name:SetText(row.name)
    if row.quality then b.name:SetTextColor(D.QualityColor(row.quality)) else ink(b.name, "VALUE") end
    putNumbers(b, cols, row.totals)
    b.off:ClearAllPoints()
    b.off:SetPoint("LEFT", b, "LEFT", cols.off.x, 0)
end

local function rowTip(b, row)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.itemID)
    local c = API.Colors().TEXT
    if row.totals.busy then GameTooltip:AddLine("Its past entries are being counted.", c[1], c[2], c[3], true) end
    if row.totals.short then GameTooltip:AddLine(SHORT, c[1], c[2], c[3], true) end
    GameTooltip:AddLine("Click to see its prices, right-click for more.", c[1], c[2], c[3], true)
    GameTooltip:Show()
end

local function sortRows()
    local function value(row)
        if sortID == "name" then return row.name:lower() end
        return row.totals.busy and -math.huge or row.totals[sortID]
    end
    table.sort(V.rows, function(a, b)
        local x, y = value(a), value(b)
        if x ~= y then
            if desc then return x > y end
            return x < y
        end
        if a.name ~= b.name then return a.name < b.name end
        return a.itemID < b.itemID
    end)
end

-- Room for the widest number of each column; the item's name has the rest.
local function fitColumns(sum)
    local most = { bought = sum.bought, sold = sum.sold, earned = sum.earned, spent = sum.spent, net = 0 }
    for _, row in ipairs(V.rows) do most.net = math.max(most.net, math.abs(row.totals.net)) end
    most.net = math.max(most.net, math.abs(sum.net))
    local least, wide = {}, 0
    local function measure(short)
        wide = GAPS + 20
        for _, id in ipairs(NUMBERS) do
            local text
            if id == "bought" or id == "sold" then
                text = Kit.Wide(Kit.Count(most[id]), "body")
            elseif short then
                text = Kit.Wide(D.Right(Kit.Short(tonumber((string.format("%.0f", most[id]):gsub("%d", "8"))), id == "net")), "body")
            else
                text = Kit.MoneyWide(most[id], "body", { sign = id == "net", pad = true })
            end
            if id == "net" and sum.busy then text = math.max(text, Kit.Wide(COUNTING, "body")) end
            least[id] = text
            wide = wide + math.max(text, V.list.head:Need(id))
        end
    end
    Kit.Least(COLS, {})
    measure(false)
    V.short = Kit.Size(V.host) - 2 * EDGE - D.EDGE_ROOM - wide < NAME_LEAST
    if V.short then measure(true) end
    Kit.Least(COLS, least)
end

local function paintTable()
    V.rows = {}
    local sum = { bought = 0, sold = 0, earned = 0, spent = 0, net = 0 }
    local range, filter = LP.Range(), LP.Filter()
    for _, id in ipairs(Ledger.Followed()) do
        if not (gone and gone.id == id) then
            local name, icon, quality = Shopping.ItemInfo(id)
            local totals = Ledger.ItemTotals(id, state.char, range, filter)
            V.rows[#V.rows + 1] = { kind = "line", itemID = id, name = name, icon = icon, quality = quality, totals = totals }
            sum.busy = sum.busy or totals.busy
            sum.short = sum.short or totals.short
            for _, key in ipairs(NUMBERS) do sum[key] = sum[key] + totals[key] end
        end
    end
    V.isShort = sum.short
    sortRows()
    fitColumns(sum)
    V.list:SetRows(V.rows)
    local some = #V.rows > 0
    V.list.head:SetShown(some)
    ink(V.empty, "LABEL")
    V.foot:SetShown(some)
    if some then
        V.foot.name:SetText("Total")
        ink(V.foot.name, "LABEL")
        putNumbers(V.foot, V.list.head.at, sum)
    end
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.host = host
    -- Back after only the interface was hidden: the page fills again, with Undo on it.
    ns.HookScript(host, "OnShow", function()
        if gone then ns.After(0, LP.Refresh, "ledger items back") end
    end, "ledger items back")
    -- itemNames: a Shift-clicked item's name lands in the box while it has the cursor
    V.box = API.Input(host, { search = true, hint = "Add an item by name", itemNames = true,
                              onChange = guard(setQuery, "box") })
    V.box:SetPoint("TOPLEFT", host, "TOPLEFT", EDGE, 0)
    V.box:SetWidth(BOX_W)
    D.LinkBox(V.box)
    V.box:SetScript("OnEnterPressed", guard(addNow, "box"))
    ns.HookScript(V.box, "OnEnter", function(self)
        Kit.Tip(self, "Follow an item", "Part of a name, an item ID, or Shift-click an item while the cursor is in the box. Enter adds the first one found.")
    end, "ledger items box tooltip")
    ns.HookScript(V.box, "OnLeave", Kit.HideTip, "ledger items box tooltip")
    V.note = newText(host, "small")
    V.note:SetPoint("LEFT", host, "TOPLEFT", EDGE + BOX_W + 14, -13)   -- the middle of the box
    V.note:SetPoint("RIGHT", host, "TOPRIGHT", -EDGE, -13)

    local body = CreateFrame("Frame", nil, host)
    body:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -TOP)
    body:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, FOOT_H + 4)
    V.list = D.Table(body, {
        head = COLS, top = 0, bottom = 0,
        rowHeight = { line = ROW_H }, make = { line = makeRow }, fill = { line = guard(fillRow, "row") },
        onSort = guard(function(id, down)
            sortID, desc = id, down
            sortRows()
            V.list:SetRows(V.rows, true)
        end, "sort"),
        onClick = guard(function(b, row, _, button)
            if button == "RightButton" then return rowMenu(b, row) end
            openPrices(row.itemID)
        end, "row"),
        onEnter = guard(rowTip, "row tooltip"),
        onLeave = guard(Kit.HideTip, "row tooltip"),
        link = function(row) return (select(2, C_Item.GetItemInfo(row.itemID))) end,
    })
    V.list.head:SetSort(sortID, desc)
    V.empty = API.Text(host, "body", "CENTER")
    V.empty:SetWordWrap(true)
    V.empty:SetPoint("CENTER", host, "CENTER", 0, 0)
    V.empty:SetWidth(520)
    V.empty:SetText(EMPTY)

    V.foot = CreateFrame("Frame", nil, host)
    V.foot:SetHeight(FOOT_H)
    V.foot:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", EDGE, 2)   -- as wide as the table's rows
    V.foot:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -EDGE, 2)
    local rule = API.Rule(V.foot)
    rule:SetPoint("TOPLEFT", V.foot, "TOPLEFT", 0, 0)
    rule:SetPoint("TOPRIGHT", V.foot, "TOPRIGHT", 0, 0)
    V.foot.name = newText(V.foot, "body")
    V.foot.name:SetPoint("LEFT", V.foot, "LEFT", 2, 0)
    for _, id in ipairs(NUMBERS) do V.foot[id] = newText(V.foot, "body", "RIGHT") end

    local f = CreateFrame("Frame", nil, host)
    f:Hide()
    f:SetFrameLevel(host:GetFrameLevel() + 60)   -- over the table's rows
    f:SetSize(FOUND_W, 40)
    f:SetPoint("TOPLEFT", V.box, "BOTTOMLEFT", 0, -4)
    f:EnableMouse(true)
    API.Skin(f, {})
    f.rows = {}
    f.note = API.Text(f, "small", "LEFT")
    f.note:SetWordWrap(true)
    V.found = f
end

local function fill(_, s)
    state = s
    local filter = LP.Filter()
    local zone = type(filter) == "table"
    paintTable()
    V.note:SetText(zone and NOTE_ZONE or V.isShort and NOTE_SHORT or filter == "all" and NOTE or NOTE_ONLY)
    ink(V.note, (zone or V.isShort) and "WARN" or "LABEL")
    paintFound()
end

LP.AddView("items", {
    text = "Items", tip = "The items you follow: bought, sold, earned and spent.",
    build = build, fill = fill,
    signals = { "FollowChanged", "ShoppingChanged" },
    leave = function()
        if gone and onlyHidden() then return end
        said = nil
        settle()
        V.box:SetText("")
        V.box:ClearFocus()
    end,
    words = function()
        local n = #V.rows
        local tip = "Totals of the items you follow are kept for good, also when their entries are archived or gone."
        if said then
            for _, text in ipairs(said) do
                if Kit.Wide(text) <= SAID_W then return text, tip end
            end
        end
        return n == 0 and "No items" or n == 1 and "1 item" or Kit.Count(n) .. " items", tip
    end,
    bottom = function()
        if not gone then return {} end
        return { { text = "Undo", onClick = guard(undo, "undo"), tip = "Puts " .. gone.name .. " back with all its totals." } }
    end,
})
