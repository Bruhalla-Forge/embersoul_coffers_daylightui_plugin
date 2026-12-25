-- EmberSoul Coffers: the shopping list on screen (GPL-3.0, see Core.lua).
--
-- One view, shown in two places: the Shopping tab in DaylightUI's auction window
-- (added below) and the Shopping page of the Coffers window (Window/ShoppingPage.lua).
-- Left: what is still to buy, what a vendor sells in a group of its own. Right: the
-- recipes it is for. Top right: a box to add an item by hand. Bottom: Buy next
-- (opens the next item on DaylightUI's Buy tab with the amount filled in), Search
-- all, copy as text and clear. The list itself is ShoppingList.lua.
--
--   ns.ShopTab.View(page, opts) -> view
--       Builds the list on page, a frame about 960 x 585. Call it once per page. Each
--       view has its own sorting, add box and status line, and repaints itself while
--       it is on screen, when the list, the prices or DaylightUI's style change.
--       opts.away     the page also shows away from the auction house: Buy next and
--                     Search all are off there, with the reason in their tooltips
--       opts.linkTab  the auction window's tab the page is on, for Shift-clicked items;
--                     nil outside that window
--       view.Paint()  paints it now. Call it each time the page shows.
--
-- Also used by the profession panel (Craft/Pane.lua):
--   ns.ShopTab.Copy()                  the list as text in a box to copy from
--   ns.ShopTab.Clear(owner, say)       asks, then empties the list
--   ns.ShopTab.RecipeMenu(owner, e)    more, fewer or none of a listed recipe
--   ns.ShopTab.ItemMenu(owner, row, say)
--   ns.ShopTab.ItemTip(owner, row, anchor)
-- say(text, role): shows a short answer to the player.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Shopping = ns.API, ns.D, ns.Data, ns.Shopping
local Tab = ns.ShopTab

local EDGE = 16
local TOP, FOOT = 64, 64         -- room above and below the lists
local SIDE_W = 250               -- the recipes' column
local SEP = "  \194\183  "
local TIMES = "\195\151"

-- Every view built. A view V holds its page and pieces, how its table is sorted
-- (sort, desc), its status words (said = { text, role }), V.Say(text, role) and the
-- V.Guard its handlers go through.
local views = {}

-- Paints every view on screen. One that fails doesn't stop the other.
local function repaint()
    for _, V in ipairs(views) do V.Repaint() end
end

---------------------------------------------------------------------------
-- Text and colors
---------------------------------------------------------------------------

local function ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function newText(parent, size, justify)
    local fs = D.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

---------------------------------------------------------------------------
-- Pieces shared with the profession panel
---------------------------------------------------------------------------

local SOURCES = {
    vendor = "Price at a vendor.",
    now = "Lowest price, seen within the hour.",
    usual = "Usual price. Search all gets today's.",
}

function Tab.ItemTip(owner, row, anchor)
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.itemID)
    local c = API.Colors()
    local function line(text)
        GameTooltip:AddLine(text, c.LABEL[1], c.LABEL[2], c.LABEL[3], true)
    end
    line(SOURCES[row.source] or "No price seen yet.")
    for i, r in ipairs(row.recipes or {}) do
        if i > 5 then line("and more") break end
        line(string.format("For %s %s %d", r.name, TIMES, r.count))
    end
    GameTooltip:Show()
end

local function hideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

-- The box to copy from. Made on first use.
local copy
local function makeCopy()
    local f = CreateFrame("Frame", nil, UIParent)
    f:Hide()
    f:SetSize(340, 320)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    API.Skin(f, {})
    f.title = newText(f, "head")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -14)
    f.title:SetText("Shopping list")
    f.hint = newText(f, "small")
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -36)
    f.hint:SetText("Press Ctrl+C to copy it, then Escape.")
    local close = API.Close(f, function() f:Hide() end)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)

    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE, -60)
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -EDGE - 6, EDGE)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetWidth(296)
    box:SetScript("OnEscapePressed", function() f:Hide() end)
    box:SetScript("OnTextChanged", ns.Guard(function(self, byPlayer)
        if byPlayer and f.words then   -- only to copy from
            self:SetText(f.words)
            self:HighlightText()
        end
        f.bar.Update()
    end, "shopping copy box"))
    scroll:SetScrollChild(box)
    f.box, f.bar = box, API.Scroll(scroll)

    function f.Paint()
        box:SetFont(API.Font(), 13, "")
        ink(box, "TEXT")
        ink(f.title, "TITLE")
        ink(f.hint, "LABEL")
    end
    f.Paint()
    D.Style(f.Paint, "shopping copy box")
    return f
end

function Tab.Copy()
    local words = Shopping.CopyText()
    if words == "" then return false end
    copy = copy or makeCopy()
    copy.words = words
    copy:Show()
    copy:Raise()
    copy.box:SetText(words)
    copy.box:SetFocus()
    copy.box:HighlightText()
    return true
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
        if key == "copy" then return Tab.Copy() end
        local ok, why = Shopping.BuyItem(row.itemID)
        if not ok and tell then tell(why, "WARN") end
    end, "shopping item menu"), 180, { atCursor = true })
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------

local COLS = {
    { id = "name", text = "Item", fill = true, sort = true },
    { id = "have", text = "Have", width = 76, justify = "RIGHT", sort = true, highFirst = true },
    { id = "missing", text = "To get", width = 64, justify = "RIGHT", sort = true, highFirst = true },
    { id = "unit", text = "Each", width = 116, justify = "RIGHT", sort = true, highFirst = true },
    { id = "cost", text = "Total", width = 126, justify = "RIGHT", sort = true, highFirst = true },
    { id = "off", text = "", width = 24 },
}

local function makeLine(b)
    D.ItemIcon(b, 26)
    b.name = newText(b, "body")
    b.sub = newText(b, "small")
    for _, id in ipairs({ "have", "missing", "unit", "cost" }) do b[id] = newText(b, "body", "RIGHT") end
    b.x = API.Close(b, ns.Guard(function()
        if b.data then Shopping.Remove(b.data.itemID) end
    end, "shopping remove"), 20)
    b.x:SetHitRectInsets(0, 0, 0, 0)   -- only its own row
    b.x:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Take it off the list")
        GameTooltip:Show()
    end)
    b.x:HookScript("OnLeave", hideTip)
end

local function subText(d)
    local bits = {}
    if d.none then bits[1] = "nobody is selling it" end
    if d.coming > 0 then bits[#bits + 1] = d.coming .. " in the mail" end
    if d.recipes[1] then
        bits[#bits + 1] = "for " .. d.recipes[1].name .. (d.recipes[2] and (" and " .. (#d.recipes - 1) .. " more") or "")
    end
    if d.manual then bits[#bits + 1] = d.recipes[1] and "some added by hand" or "added by hand" end
    return table.concat(bits, SEP)
end

local function place(b, fs, col, y)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "LEFT", col.x, y or 0)
    fs:SetWidth(col.w)
end

local function fillLine(b, row, cols)
    local d = row.item
    b.edge:ClearAllPoints()
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    D.SetItemIcon(b, d.icon, d.quality)
    local at = { x = cols.name.x + 42, w = math.max(20, cols.name.w - 42) }
    local sub = subText(d)
    place(b, b.name, at, sub ~= "" and 7 or 0)
    place(b, b.sub, at, -8)
    b.name:SetText(d.name)
    if d.quality then b.name:SetTextColor(D.QualityColor(d.quality)) else ink(b.name, "VALUE") end
    b.sub:SetText(sub)
    ink(b.sub, d.none and "WARN" or "LABEL")

    b.have:SetText(d.recipes[1] and string.format("%d / %d", d.have, d.need) or tostring(d.owned))
    b.missing:SetText(tostring(d.missing))
    b.unit:SetText(D.Money(d.unit, { pad = true }))
    b.cost:SetText(D.Money(d.cost, { pad = true }))
    ink(b.have, "LABEL")
    ink(b.missing, "VALUE")
    ink(b.unit, "LABEL")
    ink(b.cost, "VALUE")
    for _, id in ipairs({ "have", "missing", "unit", "cost" }) do place(b, b[id], cols[id]) end
    b.x:ClearAllPoints()
    b.x:SetPoint("LEFT", b, "LEFT", cols.off.x + 2, 0)
    b.x.Paint(false)
end

local function makeGroup(b)
    b.words = newText(b, "small")
    b.words:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 4, 5)
end

local function fillGroup(b, row)
    b.words:SetText(row.text)
    b.words:SetTextColor(API.Accent())
end

local function sorted(V, list)
    local id, desc = V.sort, V.desc
    table.sort(list, function(a, b)
        a, b = a.item, b.item
        local x, y = a[id], b[id]
        if x ~= y then
            if x == nil then return false end   -- no price: last either way
            if y == nil then return true end
            if desc then return x > y end
            return x < y
        end
        if a.name ~= b.name then return a.name < b.name end
        return a.itemID < b.itemID
    end)
    return list
end

local function tableRows(V)
    local buy, vendor = {}, {}
    for _, r in ipairs(Shopping.GetList()) do
        local to = r.vendor and vendor or buy
        -- the rows carry their items one level down: kind and dim are the table's
        to[#to + 1] = { kind = "line", item = r, itemID = r.itemID }
    end
    sorted(V, buy)
    if #vendor > 0 then
        buy[#buy + 1] = { kind = "group", dim = true, text = "From a vendor" .. SEP .. "not searched here" }
        for _, r in ipairs(sorted(V, vendor)) do buy[#buy + 1] = r end
    end
    return buy
end

local function padded(copper) return D.Money(copper, { pad = true }) end

-- Room for the widest amounts of these rows, at any text size.
local function setRows(V)
    local rows, unit, cost = tableRows(V), 0, 0
    for _, row in ipairs(rows) do
        if row.item then unit, cost = math.max(unit, row.item.unit or 0), math.max(cost, row.item.cost or 0) end
    end
    for _, col in ipairs(COLS) do
        if col.id == "unit" then col.min = D.MoneyWide(V.page, unit, padded) end
        if col.id == "cost" then col.min = D.MoneyWide(V.page, cost, padded) end
    end
    V.table:SetRows(rows, true)
end

local function onRowClick(V, b, row, button)
    if not row.item then return end
    if button == "RightButton" then return Tab.ItemMenu(b, row.item, V.Say) end
    if row.item.vendor then return V.Say("A vendor sells " .. row.item.name .. ".") end
    local ok, why = nil, Shopping.WhyClosed()
    if not why then ok, why = Shopping.BuyItem(row.itemID) end
    V.Say(not ok and why or nil, "WARN")
end

---------------------------------------------------------------------------
-- Adding an item by hand
---------------------------------------------------------------------------

-- The item a text names: a link, a number, or a name the game has loaded.
local function itemOf(words)
    if words == "" then return nil end
    local ok, id = pcall(C_Item.GetItemInfoInstant, tonumber(words) or words)
    if ok and not ns.IsSecret(id) and type(id) == "number" then return id end
    return nil
end

local function addTyped(V)
    local words = strtrim(V.item:GetText() or "")
    if words == "" then return V.Say("Type an item's name first, or Shift-click one into the box.") end
    local id = itemOf(words)
    if not id then return V.Say("The game doesn't know that name yet. Shift-click the item, or type its number.", "WARN") end
    local qty = tonumber(V.qty:GetText()) or 1
    if qty < 1 then qty = 1 end
    if not Shopping.Add(id, qty) then return V.Say("Nothing can be saved right now.", "WARN") end
    V.item:SetText("")
    V.qty:SetText("")
    V.item:ClearFocus()
    V.qty:ClearFocus()
    local name = Shopping.ItemInfo(id)
    V.Say(string.format("Added %d %s %s.", qty, TIMES, name))
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------

local function charName(key)
    local c = Data.db and Data.db.chars[key]
    return type(c) == "table" and type(c.name) == "string" and c.name or tostring(key or "?")
end

local function paintRecipes(V)
    local s = V.stack
    if not s then return end
    local c = API.Colors()
    local at = s:Scrolled()
    s:Begin()
    local list = Shopping.Recipes()
    s:Section("Recipes", { value = #list > 0 and tostring(#list) or nil })
    if #list == 0 then
        s:Text("Pick a recipe in your profession window and press Add to shopping list there.", { color = c.LABEL, size = 12 })
    end
    for _, e in ipairs(list) do
        local sub, color = charName(e.charKey), c.LABEL
        if e.unread then sub, color = "open its profession once", c.WARN
        elseif e.ready then sub, color = "all materials here", c.GOOD end
        s:Line({ icon = e.icon or 134400, text = e.name, sub = sub, subColor = color,
                 value = TIMES .. e.count, id = "recipe" .. e.index,
                 onClick = V.Guard(function(b) Tab.RecipeMenu(b, e) end, "shopping recipe"),
                 onRightClick = V.Guard(function(b) Tab.RecipeMenu(b, e) end, "shopping recipe") })
    end
    s:End()
    s:ScrollTo(at)
end

-- Why a button that needs the auction house is off right now | nil.
local function whyNoBuy(V)
    return V.away and Shopping.WhyClosed() or nil
end
local function whyNoSearch(V)
    if not V.away then return nil end
    if not D.AtAuction() then return "Open the auction house first." end
    return not D.Has("requests") and "DaylightUI's auction house is off." or nil
end

-- What a button does, and why it is off when the auction house is missing.
local function buttonTip(text, why)
    return function()
        local c = API.Colors()
        GameTooltip:AddLine(text, c.TEXT[1], c.TEXT[2], c.TEXT[3], true)
        if why then GameTooltip:AddLine(why, c.WARN[1], c.WARN[2], c.WARN[3], true) end
    end
end
local TIPS = {
    next = "Opens the next item on the Buy tab with the amount filled in. You buy it there. Press again to skip to the one after.",
    search = "Looks up today's lowest price for everything on the list.",
}

local function searchAll(V)
    local ok, why = Shopping.SearchAll(V.Guard(function(_, _, finished)
        if finished then V.said = { text = "Search done.", role = "LABEL" } end
        repaint()
    end, "shopping search progress"))
    V.said = not ok and why and { text = why, role = "WARN" } or nil
    repaint()   -- the other view's button counts along
end

local function buyNext(V)
    local ok, why = Shopping.BuyNext()
    V.Say(not ok and why or nil, "WARN")
end

local function paintFooter(V, count)
    if not V.foot then return end
    local done, total = Shopping.Searching()
    local noBuy, noSearch = whyNoBuy(V), whyNoSearch(V)
    V.foot:Set({
        { text = "Buy next", primary = count > 0 and not noBuy, off = count == 0 or noBuy ~= nil,
          onClick = V.Guard(function() buyNext(V) end, "shopping buy next"), tip = buttonTip(TIPS.next, noBuy) },
        { text = done and string.format("Searching %d of %d", done, total) or "Search all",
          off = count == 0 or done ~= nil or noSearch ~= nil,
          onClick = V.Guard(function() searchAll(V) end, "shopping search all"), tip = buttonTip(TIPS.search, noSearch) },
        { text = "Copy as text", off = count == 0, onClick = V.Guard(function() Tab.Copy() end, "shopping copy") },
        { text = "Clear list", off = count == 0 and #Shopping.Recipes() == 0,
          onClick = V.Guard(function(b) Tab.Clear(b, V.Say) end, "shopping clear") },
    })
end

-- The line under the total when there is nothing to answer.
local function hint(V, count, unpriced)
    if count == 0 then return "" end
    local noBuy, noSearch = whyNoBuy(V), whyNoSearch(V)
    if unpriced > 0 then
        return string.format(noSearch and "%d without a price: Search all gets them at the auction house."
            or "%d without a price: press Search all.", unpriced)
    end
    if not noBuy then return "Click an item to open it on Buy. Right-click for more." end
    return (D.AtAuction() and noBuy or "Open the auction house to search and buy.") .. " Right-click an item for more."
end

local function paint(V)
    if V.broken then return end
    local copper, count, unpriced = Shopping.Total()
    if count == 0 then
        V.sum:SetText("Your shopping list is empty")
    else
        V.sum:SetText(string.format("%d %s, about %s", count, count == 1 and "item" or "items", D.Money(copper)))
    end
    ink(V.sum, "TITLE")
    local said = V.said
    V.status:SetText(said and said.text or hint(V, count, unpriced))
    ink(V.status, said and said.role or "LABEL")

    setRows(V)
    V.empty:SetShown(count == 0)
    ink(V.empty, "LABEL")
    V.empty:SetText(#Shopping.Recipes() > 0 and "Nothing left to buy: you have it all, or it's in the mail."
        or "Add recipes from your profession window, or an item with the box above.")
    paintRecipes(V)
    paintFooter(V, count)
end

---------------------------------------------------------------------------
-- The view
---------------------------------------------------------------------------

local function build(V, page)
    local addNow = V.Guard(function() addTyped(V) end, "shopping add")
    V.sum = newText(page, "head")
    V.sum:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
    V.status = newText(page, "small")
    V.status:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -38)
    V.status:SetWidth(520)

    local add = API.Button(page, "Add", 26)
    add:SetWidth(60)
    add:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -14)
    add:SetScript("OnClick", addNow)
    V.qty = API.Input(page, { numeric = true, justify = "CENTER", maxLetters = 4, hint = "1" })
    V.qty:SetWidth(50)
    V.qty:SetPoint("RIGHT", add, "LEFT", -6, 0)
    -- itemNames: a Shift-clicked item's name lands in the box while it has the cursor
    V.item = API.Input(page, { hint = "Add an item by name", itemNames = true })
    V.item:SetWidth(220)
    V.item:SetPoint("RIGHT", V.qty, "LEFT", -6, 0)
    D.LinkBox(V.item, V.linkTab)
    for _, box in ipairs({ V.item, V.qty }) do
        box:SetScript("OnEnterPressed", addNow)
    end

    if not (D.Has("table") and D.Has("itemicon")) then
        V.sum:SetText("This DaylightUI can't draw the list here.")
        V.status:SetText("It still shows in the profession window, and with /coffers list.")
        V.broken = true
        return
    end
    V.table = D.Table(page, {
        head = COLS, top = TOP, bottom = FOOT, right = SIDE_W + EDGE,
        rowHeight = { line = 38, group = 30 },
        make = { line = makeLine, group = makeGroup },
        fill = { line = fillLine, group = fillGroup },
        onSort = V.Guard(function(id, desc)
            V.sort, V.desc = id, desc
            setRows(V)
        end, "shopping sort"),
        onClick = V.Guard(function(b, row, _, button) onRowClick(V, b, row, button) end, "shopping row"),
        onEnter = function(b, row) if row.item then Tab.ItemTip(b, row.item) end end,
        onLeave = hideTip,
    })
    V.table.head:SetSort(V.sort, V.desc)
    V.empty = API.Text(V.table.view, "body", "CENTER")
    V.empty:SetPoint("CENTER", V.table.view, "CENTER", 0, 0)
    V.empty:SetWidth(420)

    if D.Has("stack") then
        local side = CreateFrame("Frame", nil, page)
        side:SetWidth(SIDE_W)
        side:SetPoint("TOPRIGHT", page, "TOPRIGHT", -EDGE, -TOP)
        side:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -EDGE, FOOT)
        V.stack = D.Stack(side, { top = 0, bottom = 0, side = 0 })
    end
    V.foot = D.Footer(page)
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
        V.said = text and { text = text, role = role or "LABEL" } or nil
        V.Repaint()
    end
    build(V, page)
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
