-- EmberSoul Coffers: the Prices page (GPL-3.0, see Core.lua).
--
-- Left: a search box and a list of items, either what the search found or one of
-- Recent, Owned and Shopping. Right: the picked item with its price history, how many
-- were listed, a few numbers at a glance, what you have and sold of it, and its days
-- of the week. With nothing picked the right side shows your best earners.
-- Opens on an item with Window.Open("prices", { itemID = }). All numbers come from
-- Maths.lua. Nothing here is saved.

local ADDON, ns = ...
if ns.idle then return end

local Window = ns.Window
if not Window.AddPage then return end

local API, D, Data, Maths, Charts = ns.API, ns.D, ns.Data, ns.Maths, ns.Charts
local Prices, Inv, Shopping = ns.Prices, ns.Inv, ns.Shopping

local floor, max, abs = math.floor, math.max, math.abs

local EDGE = 16
local LIST_W = 268               -- the left side, its edges included
local CHIP_GAP = 6
local LIST_TOP = 82              -- above the list's caption line
local CARD_TOP = 100             -- above the item's scrolling part
local ROW_H, ROW_ICON = 38, 26
local RECENT_MAX, FIND_MAX, EARNERS = 40, 60, 10
local TYPING = 0.25              -- seconds without a key before a search starts
local SALE_DAYS = 30
local SEP = "  \194\183  "
local NO_ICON = 134400           -- the game's question mark

local MODES = {
    { id = "recent", text = "Recent" },
    { id = "owned", text = "Owned" },
    { id = "shopping", text = "Shopping" },
}
local RANGES = { 14, 30, 90 }

local EMPTY = {
    recent = "Nothing yet. Items you look at, buy or sell show here.",
    owned = "Nothing yet. Your bags are read as you play, the bank when you visit it.",
    shopping = "Your shopping list is empty.",
    found = "No match. By name, only items you own, have looked at or have a price for can be found. Try part of the name, or the item's ID.",
    searching = "Searching...",
}

local V = {}                     -- the page's pieces
local mode = "recent"
local days = 30
local picked                     -- itemID | nil
local said                       -- { text, role }: the answer to the last button
local query = ""                 -- what is searched for; "" shows the list of `mode`
local hits                       -- the search's answer, nil while it runs
local takeFirst = false          -- the running search picks its best match by itself
local entered = false            -- Enter started it: with no best match it picks the first
local recentIDs                  -- Recent as it was when it opened, so a click moves no rows
local ownedIDs                   -- nil after a change
local rowOf = {}                 -- itemID -> its table row, the same one at each fill

---------------------------------------------------------------------------
-- Text, colors, tooltips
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

local function inkItem(fs, quality)
    if quality then fs:SetTextColor(D.QualityColor(quality)) else ink(fs, "VALUE") end
end

-- 12345 -> "12,345"
local function count(n)
    local text = tostring(floor(n + 0.5))
    local more
    repeat
        text, more = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
    until more == 0
    return text
end

local function hideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

local function itemTip(owner, itemID, line)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(itemID)
    if line then
        local c = API.Colors().LABEL
        GameTooltip:AddLine(line, c[1], c[2], c[3], true)
    end
    GameTooltip:Show()
end

-- words() -> title, text | nil, warning | nil
local function addTip(frame, words, where)
    frame:HookScript("OnEnter", ns.Guard(function(self)
        local title, text, warning = words()
        if not title then return end
        local c = API.Colors()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(title, c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
        if text then GameTooltip:AddLine(text, c.TEXT[1], c.TEXT[2], c.TEXT[3], true) end
        if warning then GameTooltip:AddLine(warning, c.WARN[1], c.WARN[2], c.WARN[3], true) end
        GameTooltip:Show()
    end, where))
    frame:HookScript("OnLeave", hideTip)
end

---------------------------------------------------------------------------
-- The list on the left
---------------------------------------------------------------------------

local paint, paintList, paintItem

local function pick(itemID)
    picked, said = itemID, nil
    if itemID then Maths.Looked(itemID) end
    if V.stack then V.stack:ScrollTo(0) end
    paint()
end

-- The same items as before keep their order: looking at one moves it to the front.
local function recent()
    local now = Maths.Recent(RECENT_MAX)
    if recentIDs and #recentIDs == #now then
        local had = {}
        for _, id in ipairs(recentIDs) do had[id] = true end
        local same = true
        for _, id in ipairs(now) do same = same and had[id] == true end
        if same then return recentIDs end
    end
    recentIDs = now
    return now
end

-- Names the game doesn't have yet are asked for by the rows on screen, not for the
-- whole list at once.
local function owned()
    if not ownedIDs then
        ownedIDs = {}
        for id in pairs(Inv.GetOwnedSet()) do
            if Inv.GetOwned(id) > 0 then ownedIDs[#ownedIDs + 1] = id end   -- not what another market has
        end
    end
    local names = {}
    for _, id in ipairs(ownedIDs) do
        local name = C_Item.GetItemNameByID(id)
        names[id] = not ns.IsSecret(name) and type(name) == "string" and name ~= "" and name or false
    end
    table.sort(ownedIDs, function(a, b)
        local x, y = names[a], names[b]
        if x ~= y then
            if not x then return false end
            if not y then return true end
            return x < y
        end
        return a < b
    end)
    return ownedIDs
end

local function forgetOwned() ownedIDs = nil end
for _, signal in ipairs({ "InventoryChanged", "MarketChanged", "PlayerReady", "DataReset" }) do
    ns.Listen(signal, forgetOwned, "prices page, owned items")
end

-- -> itemIDs, the caption over them, the text without any
local function listed()
    if query ~= "" then
        if not hits then return {}, "Searching", EMPTY.searching end
        local ids = {}
        for i, h in ipairs(hits) do ids[i] = h.itemID end
        return ids, (#ids >= FIND_MAX and "The first " or "") .. #ids .. " found", EMPTY.found
    end
    if mode == "owned" then
        return owned(), #Data.CharsOnMarket() > 1 and "In the bags and banks of your characters" or "In your bags and bank",
            EMPTY.owned
    end
    if mode == "shopping" then
        local ids = {}
        for i, r in ipairs(Shopping.GetList()) do ids[i] = r.itemID end
        return ids, "On your shopping list", EMPTY.shopping
    end
    return recent(), "Looked at, bought or sold", EMPTY.recent
end

local function makeLine(b)
    D.ItemIcon(b, ROW_ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.name = newText(b, "body")
    b.name:SetPoint("TOPLEFT", b.edge, "TOPRIGHT", 8, 1)
    b.name:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    b.sub = newText(b, "small")
    b.sub:SetPoint("BOTTOMLEFT", b.edge, "BOTTOMRIGHT", 8, -1)
    b.sub:SetPoint("RIGHT", b, "RIGHT", -6, 0)
end

local function fillLine(b, row)
    local name, icon, quality = Shopping.ItemInfo(row.itemID)
    D.SetItemIcon(b, icon or NO_ICON, quality)
    b.name:SetText(name)
    inkItem(b.name, quality)
    local usual = Prices.GetUsual(row.itemID)
    b.sub:SetText(usual and "usual " .. D.Money(usual) or "no price yet")
    ink(b.sub, "LABEL")
end

paintList = function()
    local ids, caption, empty = listed()
    local rows, at = {}, nil
    for i, id in ipairs(ids) do
        local row = rowOf[id]
        if not row then
            row = { kind = "line", itemID = id }
            rowOf[id] = row
        end
        rows[i] = row
        if id == picked then at = i end
    end
    V.list:SetRows(rows, true)
    V.list:Pick(at)
    V.caption:SetText(#rows > 0 and caption or "")
    ink(V.caption, "LABEL")
    V.empty:SetShown(#rows == 0)
    V.empty:SetText(empty)
    ink(V.empty, "LABEL")
    for _, m in ipairs(MODES) do V.modes[m.id].SetOn(query == "" and m.id == mode) end
end

---------------------------------------------------------------------------
-- Searching
---------------------------------------------------------------------------

-- What a search picks by itself: the item of just that name, else the only one, and
-- after Enter the first.
local function best()
    local want = strtrim(query):lower()
    for _, h in ipairs(hits) do
        if h.name:lower() == want then return h.itemID end
    end
    return hits[1] and (entered or not hits[2]) and hits[1].itemID or nil
end

local function search()
    if query == "" then return end
    hits = nil
    Maths.Find(query, FIND_MAX, function(rows)
        if not rows then return end
        hits = rows
        local id = takeFirst and best()
        takeFirst, entered = false, false
        if not V.page:IsVisible() then return end
        V.list:Scroll(0)
        if id then return pick(id) end
        paintList()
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
        ns.Debounce("prices page search", 0, function() end)
    else
        ns.Debounce("prices page search", takeFirst and 0 or TYPING, search, "prices page search")
    end
    V.list:Scroll(0)
    paintList()
end

local function searchNow()
    V.box:ClearFocus()
    if query == "" then return end
    takeFirst, entered = true, true
    if hits then
        local id = best()
        takeFirst, entered = false, false
        if id then pick(id) end
        return
    end
    ns.Debounce("prices page search", 0, search, "prices page search")
end

local function setMode(id)
    mode, recentIDs = id, nil
    if query ~= "" then V.box:SetText("") end
    V.box:ClearFocus()
    V.list:Scroll(0)
    paintList()
end

---------------------------------------------------------------------------
-- Nothing picked: the best earners
---------------------------------------------------------------------------

local function paintHome()
    local s, c = V.home, API.Colors()
    local at = s:Scrolled()
    s:Begin()
    s:Text("Pick an item", { size = 15, color = c.TITLE })
    s:Text("Search by name on the left, or pick one you looked at, own or have on your shopping list. Its price history shows here.",
        { color = c.LABEL })
    s:Section("Best earners", { value = "last " .. SALE_DAYS .. " days" })
    local sales = Maths.Sales(SALE_DAYS, EARNERS)
    if #sales == 0 then
        s:Text("Sell something on the auction house and collect the gold: your best sellers show here.", { color = c.LABEL })
    else
        for i, e in ipairs(sales) do
            local _, icon, quality = Shopping.ItemInfo(e.itemID)
            s:Line({ icon = icon or NO_ICON, text = e.name, color = quality and { D.QualityColor(quality) } or c.VALUE,
                     sub = count(e.qty) .. " sold", value = D.Money(e.copper), id = "earner" .. i,
                     onClick = ns.Guard(function() pick(e.itemID) end, "prices page earner"),
                     tooltip = function(b) itemTip(b, e.itemID, "Click to see its prices.") end })
        end
        s:Text("What your auctions paid after the auction house cut, counted when you collected the gold.", { color = c.LABEL, size = 12, gap = 10 })
    end
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- The picked item: its head
---------------------------------------------------------------------------

-- Why "Find it" is off right now | nil.
local function whyNotFind()
    if D.AuctionOpen() then return nil end
    if D.AtAuction() or not D.Has("auction") then return "This needs DaylightUI's auction window." end
    return "Open the auction house first."
end

local function toGet(itemID)
    for _, r in ipairs(Shopping.GetList()) do
        if r.itemID == itemID then return r.missing end
    end
    return 0
end

local function paintButtons()
    V.find.SetOff(whyNotFind() ~= nil)
    local n = toGet(picked)
    V.status:SetText(said and said.text or n > 0 and count(n) .. " to get on your shopping list" or "")
    ink(V.status, said and said.role or "LABEL")
end

local function paintHead(g)
    local name, icon, quality = Shopping.ItemInfo(picked)
    D.SetItemIcon(V.item, icon or NO_ICON, quality)
    V.name:SetText(name)
    inkItem(V.name, quality)
    local bits = {}
    if g.lowest then
        bits[1] = g.listed == 0 and "nobody is selling it now" or "lowest " .. D.Money(g.lowest)
        if g.listed and g.listed > 0 then bits[#bits + 1] = count(g.listed) .. " listed" end
        if g.perDay then bits[#bits + 1] = "~" .. g.perDay .. " sold a day" end
        bits[#bits + 1] = "seen " .. Maths.Ago(g.seenAt)
    end
    V.line:SetText(bits[1] and table.concat(bits, SEP) or "Not seen on the auction house yet")
    ink(V.line, "LABEL")
    for _, n in ipairs(RANGES) do V.ranges[n].SetOn(n == days) end
    paintButtons()
end

---------------------------------------------------------------------------
-- The picked item: the pieces under it
---------------------------------------------------------------------------

-- "+15%", "Flat"; half a percent away from zero counts as one.
local function percent(v)
    local n = floor(abs(v) + 0.5)
    if n == 0 then return "Flat" end
    return (v < 0 and "-" or "+") .. n .. "%"
end

local TILES = {
    { w = 0.22, value = function(g) return g.usual and D.Money(g.usual) or "-", "Usual price" end,
      tip = function(g)
          return "Usual price", g.usual and D.Money(g.usual) or "No price yet.",
              "What it normally sells for: DaylightUI's usual price, or the middle of its recent daily lowest prices."
      end },
    { w = 0.17, value = function(g) return g.trend and percent(g.trend) or "-", "Past week" end,
      tip = function(g)
          return "Past week", g.trend and "How the usual price moved over the last 7 days." or "Needs a week of prices first."
      end },
    { w = 0.38, value = function(g)
          if not g.lo then return "-", "30-day range" end
          return g.lo == g.hi and D.Money(g.lo) or D.Money(g.lo) .. " to " .. D.Money(g.hi), "30-day range"
      end,
      tip = function(g)
          if not g.lo then return "30-day range", "No prices in 30 days." end
          return "30-day range", g.lo == g.hi and D.Money(g.lo) or D.Money(g.lo) .. " to " .. D.Money(g.hi),
              "The lowest and the highest of the daily lowest prices. " .. g.daysSeen .. (g.daysSeen == 1 and " day" or " days") .. " known."
      end },
    { w = 0.23, value = function(g) return g.swing or "-", "Price swings" end,
      tip = function(g)
          return "Price swings", g.swing and "Moves about " .. g.swingPct .. "% around its average." or "Needs 5 days of prices first."
      end },
}

local function makeTiles(parent)
    local b = CreateFrame("Frame", nil, parent)
    for i, spec in ipairs(TILES) do
        local t = D.Tile(b)
        t:EnableMouse(true)
        t:SetScript("OnEnter", ns.Guard(function(self)
            local title, text, more = spec.tip(b.glance)
            local c = API.Colors()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(title, c.TITLE[1], c.TITLE[2], c.TITLE[3])
            GameTooltip:AddLine(D.TipLine(text), c.VALUE[1], c.VALUE[2], c.VALUE[3], true)
            if more then GameTooltip:AddLine(more, c.LABEL[1], c.LABEL[2], c.LABEL[3], true) end
            GameTooltip:Show()
        end, "prices page tile"))
        t:SetScript("OnLeave", hideTip)
        b[i] = t
    end
    local function place()
        local w, x = b:GetWidth() - (#TILES - 1) * 8, 0
        if w <= 0 then return end
        for i, spec in ipairs(TILES) do
            local tw = floor(w * spec.w)
            b[i]:ClearAllPoints()
            b[i]:SetPoint("TOPLEFT", b, "TOPLEFT", x, 0)
            b[i]:SetWidth(tw)
            x = x + tw + 8
        end
    end
    b:SetScript("OnSizeChanged", ns.Guard(place, "prices page tiles"))
    return b
end

local function makeLines(parent)
    return Charts.Line(parent, { height = 130, empty = "No prices seen in this range yet." })
end

local function makeListed(parent)
    return Charts.Bars(parent, { height = 66, empty = "How many were listed isn't known yet.", format = count,
                                 up = { role = "LABEL", label = "Listed" } })
end

local function makeWeek(parent)
    return Charts.Bars(parent, { height = 96, axis = false, legend = true,
        format = function(v) return string.format("%.1f%%", v) end,
        up = { role = "WARN", label = "Above its weekly average" }, down = { role = "GOOD", label = "Below it" } })
end

local function youWords()
    local you = Maths.You(picked)
    local bits = {}
    if you.own > 0 then
        local where = {}
        if you.bags > 0 then where[1] = count(you.bags) .. " in your bags" end
        if you.bank > 0 then where[#where + 1] = count(you.bank) .. " in the bank" end
        if you.alts > 0 then where[#where + 1] = count(you.alts) .. " on other characters" end
        bits[1] = "You own " .. count(you.own) .. " (" .. table.concat(where, ", ") .. ")"
    else
        bits[1] = "You own none"
    end
    bits[2] = you.soldQty > 0 and string.format("sold %s for %s in %d days", count(you.soldQty), D.Money(you.soldCopper), SALE_DAYS)
        or "sold none in " .. SALE_DAYS .. " days"
    if you.paid then bits[3] = "one cost you " .. D.Money(you.paid) .. " on average" end
    return table.concat(bits, SEP)
end

local function paintWeek(s, c)
    s:Section("Day of the week", { value = "last 12 weeks" })
    local week, text, why = Maths.Weekdays(picked)
    local bars, lo, hi = {}, 0, 0
    for i, w in ipairs(week) do
        local pct = w.pct
        if pct then lo, hi = math.min(lo, pct), max(hi, pct) end
        bars[i] = { i, pct and max(0, pct) or nil, pct and max(0, -pct) or nil, label = w.name }
    end
    -- under three percent apart the bars would make much of nothing
    if text and hi - lo >= 3 then s:Piece("week", makeWeek, 96, 6):Set(bars) end
    s:Text(text or why, { color = text and c.TEXT or c.LABEL })
end

paintItem = function()
    local g = Maths.Glance(picked)
    paintHead(g)
    local s, c = V.stack, API.Colors()
    local at = s:Scrolled()
    s:Begin()
    local low, usual, bars = Maths.PriceLines(picked, days)
    s:Section("Price history", { value = "last " .. days .. " days" })
    s:Piece("lines", makeLines, 130, 6):Set({
        { points = low, role = "accent", label = "Lowest" },
        { points = usual, role = "LABEL", label = "Usual", dashed = true },
    })
    if #bars > 0 then
        s:Text("How many were listed", { color = c.LABEL, size = 12, gap = 8 })
        s:Piece("listed", makeListed, 66, 2):Set(bars)
    end
    s:Section("At a glance")
    if D.Has("tile") then
        local tiles = s:Piece("tiles", makeTiles, 40, 8)
        tiles.glance = g
        for i, spec in ipairs(TILES) do tiles[i].Set(spec.value(g)) end
    end
    s:Text(youWords(), { color = c.TEXT, gap = 8 })
    paintWeek(s, c)
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local fit                        -- set below, with what it measures

paint = function()
    if V.broken or not V.list then return end
    fit()
    paintList()
    V.homeSide:SetShown(picked == nil)
    V.card:SetShown(picked ~= nil)
    if picked then paintItem() else paintHome() end
end

-- list = { { id, text }, ... } -> { [id] = chip }
local function chips(parent, list, y, onClick, where)
    local out, before = {}, nil
    for _, e in ipairs(list) do
        local chip = API.Chip(parent, e.text)
        if before then
            chip:SetPoint("LEFT", before, "RIGHT", CHIP_GAP, 0)
        else
            chip:SetPoint("TOPLEFT", parent, "TOPLEFT", EDGE, -y)
        end
        chip:SetScript("OnClick", ns.Guard(function() onClick(e.id) end, where))
        out[e.id], before = chip, chip
    end
    return out
end

-- Widths that follow the words, which change with the player's text size.
fit = function()
    for _, chip in pairs(V.modes) do chip.FitWidth() end
    for _, chip in pairs(V.ranges) do chip.FitWidth() end
    V.add.FitWidth()
    V.find.FitWidth(76)
end

local function buildList(page)
    local left = CreateFrame("Frame", nil, page)
    left:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 0, 0)
    left:SetWidth(LIST_W)
    local rule = API.Rule(page, true)
    rule:SetPoint("TOPLEFT", page, "TOPLEFT", LIST_W, -14)
    rule:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", LIST_W, 12)

    -- itemNames: a Shift-clicked item's name lands in the box while it has the cursor
    V.box = API.Input(left, { search = true, hint = "Search items", itemNames = true,
                              onChange = ns.Guard(setQuery, "prices page search box") })
    V.box:SetPoint("TOPLEFT", left, "TOPLEFT", EDGE, -14)
    V.box:SetPoint("RIGHT", left, "RIGHT", -EDGE, 0)
    D.LinkBox(V.box)
    V.box:SetScript("OnEnterPressed", ns.Guard(searchNow, "prices page search box"))
    addTip(V.box, function()
        return "Search items", "Part of a name, an item ID, or Shift-click an item while the cursor is in the box."
    end, "prices page tooltip")
    V.modes = chips(left, MODES, 50, setMode, "prices page list")

    V.list = D.Table(left, {
        head = { { id = "item", text = "", fill = true } },
        top = LIST_TOP, bottom = 12, rowHeight = { line = ROW_H },
        make = { line = makeLine }, fill = { line = ns.Guard(fillLine, "prices page row") },
        onClick = ns.Guard(function(_, row) pick(row.itemID) end, "prices page row"),
        onEnter = function(b, row) itemTip(b, row.itemID) end,
        onLeave = hideTip,
        link = function(row) return (select(2, C_Item.GetItemInfo(row.itemID))) end,
    })
    V.list.head:Hide()           -- one plain column: the caption takes its place
    V.caption = newText(left, "small")
    V.caption:SetPoint("LEFT", left, "TOPLEFT", EDGE, -LIST_TOP - 11)
    V.caption:SetPoint("RIGHT", left, "TOPRIGHT", -EDGE, -LIST_TOP - 11)
    V.empty = API.Text(V.list.view, "body", "CENTER")
    V.empty:SetWordWrap(true)
    V.empty:SetPoint("TOP", V.list.view, "TOP", 0, -40)
    V.empty:SetWidth(LIST_W - 2 * EDGE - 12)
end

local function side(page)
    local f = CreateFrame("Frame", nil, page)
    f:SetPoint("TOPLEFT", page, "TOPLEFT", LIST_W, 0)
    f:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    f:Hide()
    return f
end

local function buildCard(card)
    V.item = CreateFrame("Frame", nil, card)
    V.item:SetSize(38, 38)
    V.item:SetPoint("TOPLEFT", card, "TOPLEFT", EDGE, -14)
    D.ItemIcon(V.item, 36)
    V.item.edge:SetPoint("TOPLEFT", V.item, "TOPLEFT", 0, 0)
    V.item:EnableMouse(true)
    V.item:SetScript("OnEnter", ns.Guard(function(self) if picked then itemTip(self, picked) end end, "prices page tooltip"))
    V.item:SetScript("OnLeave", hideTip)

    local close = API.Close(card, ns.Guard(function() pick(nil) end, "prices page back"), 24)
    close:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -14)
    addTip(close, function() return "Back to your best earners" end, "prices page tooltip")

    V.add = API.Button(card, "Add to shopping list", 26)
    V.add:SetPoint("RIGHT", close, "LEFT", -8, 0)
    V.add:SetScript("OnClick", ns.Guard(function()
        said = nil
        if not Shopping.Add(picked, 1) then said = { text = "Nothing can be saved right now.", role = "WARN" } end
        paintButtons()
    end, "prices page add"))
    addTip(V.add, function() return "Add to shopping list", "Puts one on your shopping list. Press again for one more." end,
        "prices page tooltip")

    V.find = API.Button(card, "Find it", 26)
    V.find:SetPoint("RIGHT", V.add, "LEFT", -6, 0)
    V.find:SetMotionScriptsWhileDisabled(true)   -- the tooltip says why it is off
    V.find:SetScript("OnClick", ns.Guard(function()
        local ok, why = D.OpenOnBuy(picked)
        said = not ok and { text = why, role = "WARN" } or nil
        paintButtons()
    end, "prices page find"))
    addTip(V.find, function() return "Find it", "Opens it on the auction house's Buy tab.", whyNotFind() end,
        "prices page tooltip")

    V.name = newText(card, "head")
    V.name:SetPoint("TOPLEFT", V.item, "TOPRIGHT", 10, -2)
    V.name:SetPoint("RIGHT", V.find, "LEFT", -12, 0)
    V.line = newText(card, "small")
    V.line:SetPoint("TOPLEFT", card, "TOPLEFT", EDGE + 48, -44)
    V.line:SetPoint("RIGHT", card, "RIGHT", -EDGE, 0)

    local list = {}
    for i, n in ipairs(RANGES) do list[i] = { id = n, text = n .. " days" } end
    V.ranges = chips(card, list, 66, function(n)
        days = n
        paintItem()
    end, "prices page range")
    V.status = newText(card, "small", "RIGHT")
    V.status:SetPoint("RIGHT", card, "TOPRIGHT", -EDGE, -78)
    V.status:SetPoint("LEFT", V.ranges[RANGES[#RANGES]], "RIGHT", 12, 0)
    V.stack = D.Stack(card, { top = CARD_TOP, bottom = 12, side = EDGE })
end

local function build(page)
    V.page = page
    if not (D.Has("table") and D.Has("stack") and D.Has("itemicon")) then
        V.broken = true
        local text = API.Text(page, "body", "CENTER")
        text:SetPoint("CENTER", page, "CENTER", 0, 0)
        text:SetText("This version of DaylightUI can't show this page. The other tabs may still work.")
        return
    end
    V.homeSide, V.card = side(page), side(page)
    V.home = D.Stack(V.homeSide, { top = 14, bottom = 12, side = EDGE })
    buildCard(V.card)
    buildList(page)
    ns.HookScript(page, "OnHide", function() recentIDs, said = nil, nil end, "prices page hidden")
end

Window.AddPage("prices", {
    build = build,
    fill = function(_, arg)
        local id = type(arg) == "table" and tonumber(arg.itemID)
        if id and not V.broken then return pick(id) end
        paint()
    end,
    signals = { "PricesUpdated", "LedgerChanged", "InventoryChanged", "ShoppingChanged" },
})

-- A frame later: by then the auction house and its window both know they're open or shut.
local function houseChanged()
    ns.Debounce("prices page auction house", 0, function()
        if not (V.card and V.card:IsVisible() and picked) then return end
        said = nil
        paintButtons()
    end, "prices page auction house")
end
for _, signal in ipairs({ "Opened", "Closed", "WindowOpened", "WindowClosed" }) do
    D.OnAuction(signal, houseChanged, "prices page auction house")
end
