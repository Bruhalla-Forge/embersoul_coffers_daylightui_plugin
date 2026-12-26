-- EmberSoul Coffers: the Items view of the Ledger page (GPL-3.0, see Core.lua).
--
-- What items earned and cost: how many were bought and sold on the auction house, the gold in,
-- the gold out, and the net. "My items" are the ones the player put on the list: by name, by
-- number or with a Shift-click into the box, or from a right-click on an entry of the List. The
-- engine counts the past entries of a new one (Ledger.Follow) and keeps its totals for good.
-- "All items" is every item with gold in or out in the range (Ledger.AllItems); a right-click
-- puts one on the player's own list.
-- An item taken off is only let go for real once Undo is no longer offered: at the next
-- change, when the view goes away, or at logout. Its totals are untouched until then, so
-- Undo brings back everything.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Shopping, Window, LP = ns.Shopping, ns.Window, ns.LedgerPage
local Kit = LP.Kit
local ink, newText = Kit.Ink, Kit.Text

local ROW_H, ICON = 32, 22
local NAME_X = ICON + 13       -- an item's name begins here in its column
local NAME_LEAST = 190         -- the least room for a name and its icon before amounts get shorter
local SAID_W = 330             -- px for the answer to a change at the bottom left
local NO_ICON = 134400         -- the game's question mark
local COUNTING = "Counting..."
local READ_ONLY = "Nothing can be saved right now."

local SOURCES = "Bought and sold are from the auction house. Earned and spent are from every source."
local ONLY = "Only what's picked above is counted here."
local EVERY_ZONE = "Zones aren't saved for the items on your list, so every zone counts here. \"All items\" has only the picked one."
local KEPT = "Their totals are kept for good, also when the entries are archived or gone."
local SHORT = "Some archived entries couldn't be read, so these totals are too low. Coffers tries again at your next login."

local COLS = {
    { id = "name", text = "Item", fill = true, sort = true },
    { id = "bought", text = "Bought", width = 1, wish = 72, justify = "RIGHT", sort = true, highFirst = true },
    { id = "sold", text = "Sold", width = 1, wish = 72, justify = "RIGHT", sort = true, highFirst = true },
    { id = "earned", text = "Earned", width = 1, wish = 120, justify = "RIGHT", sort = true, highFirst = true },
    { id = "spent", text = "Spent", width = 1, wish = 120, justify = "RIGHT", sort = true, highFirst = true },
    { id = "net", text = "Net", width = 1, wish = 120, justify = "RIGHT", sort = true, highFirst = true },
    { id = "gap", text = "", width = 1, wish = 12 },
    { id = "off", text = "", width = 20 },
}
local NUMBERS = { "bought", "sold", "earned", "spent", "net" }

local V = {}
local which = "mine"           -- "mine" or "all", until you log out
local sorts = { mine = { id = "name", desc = false }, all = { id = "net", desc = true } }
local money = D.Money
local gone                     -- { id, name }: taken off the list, still followed until settle()
local said                     -- { text, short }: the answer to the last change
local loading = false          -- older entries are coming from the archive

local function guard(fn, where) return ns.Guard(fn, "ledger items " .. where) end

---------------------------------------------------------------------------
-- The player's own list
---------------------------------------------------------------------------

local function isMine(itemID) return Ledger.IsFollowed(itemID) and not (gone and gone.id == itemID) end

-- Lets go of the item that was taken off. Undo is over.
local function settle()
    if not gone then return end
    local id = gone.id
    gone = nil
    Ledger.Unfollow(id)
end

local function undo()
    said = gone and { gone.name .. " is back", "It's back" } or nil
    gone = nil
    LP.Refresh()
end

local function add(itemID)
    local name = Shopping.ItemInfo(itemID)
    if gone and gone.id == itemID then return undo() end
    settle()
    if Ledger.IsFollowed(itemID) then
        said = { name .. " is on your list already", "It's on your list already" }
    elseif Ledger.Follow(itemID) then
        said = { "Added " .. name, "Added to your items" }
    else
        said = { READ_ONLY, READ_ONLY }
    end
    LP.Refresh()
end

local function takeOff(itemID)
    local name = Shopping.ItemInfo(itemID)
    settle()
    if Data.CanWrite() then
        gone = { id = itemID, name = name }
        said = { "Took off " .. name, "Took it off" }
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

local function show(what)
    if which == what then return end
    which, said = what, nil
    LP.Refresh()
    V.list:Scroll(0)
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------

-- The names of all items would all be asked from the game at once, so a row gets its own
-- when it comes into sight, or when the list is sorted by name.
local function named(row)
    if not row.name then row.name, row.icon, row.quality = Shopping.ItemInfo(row.itemID) end
    return row
end

-- The player's own items are kept without their zones: a picked zone doesn't count there.
local function everyZone()
    return which == "mine" and type(LP.Filter()) == "table"
end

local function openPrices(itemID) Window.Open("prices", { itemID = itemID }) end

local function rowMenu(b, row)
    local mine = isMine(row.itemID)
    API.Menu(b, { "prices", "entries", "list" }, {
        prices = "See its prices", entries = "Show its entries", list = mine and "Take off my items" or "Add to my items",
    }, nil, guard(function(key)
        if key == "prices" then return openPrices(row.itemID) end
        if key == "entries" then
            -- `show` lets go of a picked source or zone, which stays where it counted here
            local keep = LP.State().only and not everyZone()
            return LP.Set({ view = "list", show = not keep and "all" or nil, search = named(row).name })
        end
        if mine then takeOff(row.itemID) else add(row.itemID) end
    end, "menu"), 150, { atCursor = true })
end

local function makeRow(b)
    if D.Has("itemicon") then D.ItemIcon(b, ICON) end
    b.name = newText(b, "body")
    for _, id in ipairs(NUMBERS) do b[id] = newText(b, "body", "RIGHT") end
    b.off = Kit.Cross(b, function() if b.row then takeOff(b.row.itemID) end end,
        { "Take off my items", "Undo then stands at the bottom of the page." }, "ledger items remove")
end

-- The numbers of an item, or of the total line.
local function putNumbers(b, cols, t)
    Kit.Lay(b, cols, NUMBERS)
    if t.busy then
        for _, id in ipairs(NUMBERS) do b[id]:SetText("") end
        b.net:SetText(COUNTING)
        return ink(b.net, "LABEL")
    end
    for _, id in ipairs({ "bought", "sold" }) do
        b[id]:SetText(t[id] > 0 and Kit.Count(t[id]) or "-")
        ink(b[id], t[id] > 0 and "VALUE" or "OFF")
    end
    Kit.Gold(b.earned, t.earned > 0 and t.earned or nil, money, "VALUE")
    Kit.Gold(b.spent, t.spent > 0 and t.spent or nil, money, "VALUE")
    Kit.Net(b.net, (t.earned > 0 or t.spent > 0) and t.net or nil, money)
end

local function fillRow(b, row, cols)
    b.row = named(row)
    local x, inset = cols.name.x, 0
    if b.edge then
        D.SetItemIcon(b, row.icon or NO_ICON, row.quality)
        b.edge:ClearAllPoints()
        b.edge:SetPoint("LEFT", b, "LEFT", x + 2, 0)
        inset = NAME_X
    end
    b.name:ClearAllPoints()
    b.name:SetPoint("LEFT", b, "LEFT", x + inset, 0)
    b.name:SetWidth(math.max(1, cols.name.w - inset))
    b.name:SetText(row.name)
    if row.quality then b.name:SetTextColor(D.QualityColor(row.quality)) else ink(b.name, "VALUE") end
    putNumbers(b, cols, row.totals)
    b.off:ClearAllPoints()
    b.off:SetPoint("LEFT", b, "LEFT", cols.off.x, 0)
    b.off:SetShown(which == "mine")
end

local function rowTip(b, row)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.itemID)
    local c = API.Colors().TEXT
    if row.totals.busy then GameTooltip:AddLine("Its past entries are being counted.", c[1], c[2], c[3], true) end
    if row.totals.short then GameTooltip:AddLine(SHORT, c[1], c[2], c[3], true) end
    if which == "all" and isMine(row.itemID) then GameTooltip:AddLine("It's one of your items.", c[1], c[2], c[3], true) end
    GameTooltip:AddLine("Click to see its prices, right-click for more.", c[1], c[2], c[3], true)
    GameTooltip:Show()
end

local function sortRows()
    local by = sorts[which]
    local function value(row)
        if by.id == "name" then return named(row).name:lower() end
        return row.totals.busy and -math.huge or row.totals[by.id]
    end
    table.sort(V.rows, function(a, b)
        local x, y = value(a), value(b)
        if x ~= y then
            if by.desc then return x > y end
            return x < y
        end
        return a.nr < b.nr
    end)
end

-- -> the rows of the player's own items, by name
local function mine(s, range)
    local rows = {}
    for _, id in ipairs(Ledger.Followed()) do
        if isMine(id) then
            rows[#rows + 1] = named({ kind = "line", itemID = id, totals = Ledger.ItemTotals(id, s.char, range, LP.Filter()) })
        end
    end
    table.sort(rows, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.itemID < b.itemID
    end)
    return rows
end

-- -> the rows of every item, highest net first, and what isn't in them
local function all(s, range)
    local list, info = Ledger.AllItems(s.char, range, LP.Filter())
    local rows = {}
    for i, r in ipairs(list) do rows[i] = { kind = "line", itemID = r.itemID, totals = r } end
    return rows, info
end

local function paintTable(host, s)
    local range = LP.Range()
    if which == "all" then
        V.rows, V.info = all(s, range)
    else
        V.rows, V.info = mine(s, range), nil
    end
    local sum = { bought = 0, sold = 0, earned = 0, spent = 0, net = 0 }
    local most = 0
    for i, row in ipairs(V.rows) do
        local t = row.totals
        row.nr = i
        sum.busy, sum.short = sum.busy or t.busy, sum.short or t.short
        for _, id in ipairs(NUMBERS) do sum[id] = sum[id] + t[id] end
        most = math.max(most, math.abs(t.net))
    end
    V.short = sum.short
    money = Kit.GoldCols(COLS, { earned = sum.earned, spent = sum.spent, net = math.max(most, math.abs(sum.net)) }, {
        name = NAME_LEAST, off = 20,
        bought = Kit.Wide(Kit.Count(sum.bought), "body"), sold = Kit.Wide(Kit.Count(sum.sold), "body"),
        net = sum.busy and Kit.Wide(COUNTING, "body") or nil,
    }, Kit.Size(host) - 2 * LP.EDGE)
    sortRows()
    V.list.head:SetSort(sorts[which].id, sorts[which].desc)
    V.list:SetRows(V.rows)
    local some = #V.rows > 0
    V.total.SetOn(some)
    if some then
        local cols = Kit.LedgerCols(V.list, host)
        Kit.Lay(V.total, cols, { "name" })
        V.total.name:SetText("Total")
        ink(V.total.name, "VALUE")
        putNumbers(V.total, cols, sum)
    end
end

-- Why there is nothing in the list, and a way on.
local function paintEmpty(s)
    local none = #V.rows == 0
    V.empty:SetShown(none)
    V.toAll:SetShown(none and which == "mine")
    if not none then return end
    ink(V.empty, "LABEL")
    if which == "mine" then
        return V.empty:SetText("No items of yours yet. Add one at the top right, or right-click one in the list of all items.")
    end
    if V.info.waiting > 0 then
        return V.empty:SetText("No items in the newer entries. The older ones aren't loaded yet.")
    end
    local t = Ledger.Totals(s.char, LP.Range(), LP.Filter())
    if t.inn == 0 and t.out == 0 then return V.empty:SetText(LP.EmptyText()) end
    V.empty:SetText(s.only and "None of this gold is from an item." or "None of the gold in this time is from an item.")
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(host)
    V.list = Kit.LedgerTable(host, {
        head = COLS, rowHeight = { line = ROW_H }, make = { line = makeRow }, fill = { line = guard(fillRow, "row") },
        key = function(row) return row.itemID end,
        onSort = guard(function(id, down)
            sorts[which] = { id = id, desc = down }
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
    V.total = Kit.TotalLine(host, function(b)
        b.name = newText(b, "body")
        for _, id in ipairs(NUMBERS) do b[id] = newText(b, "body", "RIGHT") end
    end)
    V.empty = Kit.EmptyNote(V.list)
    V.toAll = Kit.Link(V.list.view, "Show all items", function() show("all") end, nil, "ledger items show all")
    V.toAll:SetPoint("TOP", V.empty, "BOTTOM", 0, -6)
end

local WHICH = { { key = "mine", text = "My items" }, { key = "all", text = "All items" } }

local function controls(host)
    local pick = Kit.Pick(host, {
        where = "ledger items which", w = Kit.SLOT, items = function() return WHICH end,
        current = function() return which end, onPick = show,
        tip = "Your own list, or everything that was bought or sold.",
    })
    V.box = Kit.Finder(host, {
        where = "ledger items box", w = Kit.SLOT, align = "RIGHT", hint = "Add an item",
        tip = { "Part of a name, an item's number, or Shift-click an item while the cursor is in the box.",
                "What you bought and sold before counts too." },
        onPick = function(itemID)
            V.box.Put("")
            which = "mine"         -- where it can be seen
            add(itemID)
        end,
    })
    V.box.Paint = V.box.Paint or function() end
    return pick, V.box
end

local function loadOlder()
    if loading then return end
    -- ArchiveChanged fills the page again when it is done.
    loading = Ledger.LoadOlder(LP.State().char, LP.Range(), nil, function() loading = false end)
    LP.Refresh()
end

local function waiting() return which == "all" and V.info.waiting or 0 end

LP.AddView("items", {
    text = "Items", tip = "What each item earned and cost you.",
    build = build, controls = controls, filter = "only", days = true,
    fill = function(host, s)
        paintTable(host, s)
        paintEmpty(s)
    end,
    signals = { "FollowChanged", "ShoppingChanged", "ArchiveChanged" },
    leave = function()
        if gone and onlyHidden() then return end
        said = nil
        settle()
        V.box.Put("")
        V.box:ClearFocus()
    end,
    words = function()
        local n = #V.rows
        local zones = everyZone()
        local counts = zones and EVERY_ZONE or LP.State().only and ONLY or SOURCES
        local tip = which == "all" and { "Every item with gold in or out in this time.", counts } or { counts, KEPT }
        if said then
            for _, text in ipairs(said) do
                if Kit.Wide(text) <= SAID_W then return text, tip end
            end
        end
        local text = n == 0 and "No items" or n == 1 and "1 item" or Kit.Count(n) .. " items"
        if zones then text = text .. ", every zone counted" end
        if V.short then return text .. ", some totals are too low", SHORT, text end
        if which == "all" and V.info.bad > 0 then
            tip[#tip + 1] = Kit.Count(V.info.bad) .. (V.info.bad == 1 and " archived entry can't be read, so it isn't counted."
                or " archived entries can't be read, so they aren't counted.")
        end
        if waiting() == 0 then return text, tip end
        return text .. ", " .. Kit.Count(waiting()) .. (waiting() == 1 and " older entry not counted" or " older entries not counted"), tip, text
    end,
    more = function()
        if gone then return { text = "Undo", onClick = undo, tip = "Puts " .. gone.name .. " back with all its totals." } end
        if waiting() == 0 then return nil end
        return { text = loading and "Loading..." or "Load older entries", onClick = loadOlder, off = loading }
    end,
    hint = function()
        if #V.rows == 0 or said then return nil end
        return which == "all" and "Right-click an item to add it to yours" or "Right-click an item for more"
    end,
})
