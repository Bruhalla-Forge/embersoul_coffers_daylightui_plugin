-- EmberSoul Coffers: the Prices page (GPL-3.0, see Core.lua).
--
-- Left: a search box and a list of items, either what the search found or one of
-- Recent, Owned and Shopping. Right: the picked item with the suggestion of its tooltip,
-- four numbers, what you have, paid and sold of it, its price history, how many were
-- listed and its days of the week. With nothing picked the right side shows your best earners.
-- Opens on an item with Window.Open("prices", { itemID = }). All numbers come from
-- Maths.lua. Only the time span is saved (view.prices).

local ADDON, ns = ...
if ns.idle then return end

local Window = ns.Window
if not Window.AddPage then return end

local API, D, Data, Maths, Charts, Kit = ns.API, ns.D, ns.Data, ns.Maths, ns.Charts, ns.Kit
local Prices, Inv, Shopping, Recipes = ns.Prices, ns.Inv, ns.Shopping, ns.Recipes
local ink, newText, count, hideTip = Kit.Ink, Kit.Text, Kit.Count, Kit.HideTip

local floor, max, min = math.floor, math.max, math.min

local EDGE = Kit.EDGE
local LIST_W = 268               -- the left side, its edges included
local CHIPS_Y = 48
local LIST_TOP = 58              -- the list's own heading is hidden, so its rows start lower
local CARD_TOP = 64              -- above the item's scrolling part
local ROW_H, ROW_ICON = 38, 26
local EARNER_H, EARNER_ICON = 36, 28
local TILE_GAP, TILE_PAD, TILE_LEAST = 8, 8, 70
local LINES_H, LISTED_H, WEEK_H, MARK_H = 128, 62, 88, 14
local RECENT_MAX, FIND_MAX, EARNERS = 40, 60, 10
local TYPING = 0.25              -- seconds without a key before a search starts
local SALE_DAYS = 30
local FRESH = 86400              -- a price older than this isn't called "now"
local ALL_DAYS = 3650            -- more than is ever kept
local SEP = "  \194\183  "
local NO_ICON = 134400           -- the game's question mark

local MODES = {
    { id = "recent", text = "Recent", tip = "What you looked at, bought or sold." },
    { id = "owned", text = "Owned", tip = "What is in your bags and bank, and on your other characters here." },
    { id = "shopping", text = "Shopping", tip = "What is on your shopping list." },
}

local EMPTY = {
    recent = "Nothing yet. Items you look at, buy or sell show here.",
    owned = "Nothing yet. Your bags are read as you play, the bank when you visit it.",
    shopping = "Your shopping list is empty.",
    found = "No match. By name, only items you own, have looked at or have a price for can be found. Try part of the name, or the item's ID.",
    searching = "Searching...",
}

local V = {}                     -- the page's pieces
local mode = "recent"
local picked                     -- itemID | nil
local said                       -- the last button's trouble, in words
local query = ""                 -- what is searched for; "" shows the list of `mode`
local hits                       -- the search's answer, nil while it runs
local takeFirst = false          -- the running search picks its best match by itself
local entered = false            -- Enter started it: with no best match it picks the first
local recentIDs                  -- Recent as it was when it opened, so a click moves no rows
local ownedIDs                   -- nil after a change
local rowOf = {}                 -- itemID -> its table row, the same one at each fill

---------------------------------------------------------------------------
-- Text, tooltips, the time span
---------------------------------------------------------------------------

local function inkItem(fs, quality)
    if quality then fs:SetTextColor(D.QualityColor(quality)) else ink(fs, "VALUE") end
end

local function colored(text, role)
    local r, g, b = API.Accent()
    if role ~= "accent" then
        local c = API.Colors()[role] or API.Colors().VALUE
        r, g, b = c[1], c[2], c[3]
    end
    return string.format("|cff%02x%02x%02x%s|r", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5), text)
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

local function money(copper, color) return D.Money(copper, { pad = true, color = color }) end

-- The size a text has now, which follows the player's text size.
local function high(fs, usual)
    local _, size = fs:GetFont()
    return type(size) == "number" and size > 0 and size or usual
end

local function rangeDays()
    local days = tonumber(ns.Opt("view.prices"))
    for _, r in ipairs(Kit.RANGES) do
        if r.days == days then return days end
    end
    return ns.DEFAULTS.view.prices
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

-- -> itemIDs, the text without any
local function listed()
    if query ~= "" then
        if not hits then return {}, EMPTY.searching end
        local ids = {}
        for i, h in ipairs(hits) do ids[i] = h.itemID end
        return ids, EMPTY.found
    end
    if mode == "owned" then return owned(), EMPTY.owned end
    if mode == "shopping" then
        local ids = {}
        for i, r in ipairs(Shopping.GetList()) do ids[i] = r.itemID end
        return ids, EMPTY.shopping
    end
    return recent(), EMPTY.recent
end

-- The name over the line under it, as far apart as the player's text size asks for.
-- x: from the row's left edge; stop: what they end at, else the row's right edge.
local function twoLines(b, x, stop)
    local apart = floor((high(b.name, 13) + high(b.sub, 12)) / 2 + 3.5) / 2
    for fs, y in pairs({ [b.name] = apart, [b.sub] = -apart }) do
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", b, "LEFT", x, y)
        if stop then fs:SetPoint("RIGHT", stop, "LEFT", -10, y) else fs:SetPoint("RIGHT", b, "RIGHT", -6, y) end
    end
end

local function makeLine(b)
    D.ItemIcon(b, ROW_ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.name, b.sub = newText(b, "body"), newText(b, "small")
end

local function fillLine(b, row)
    local name, icon, quality = Shopping.ItemInfo(row.itemID)
    D.SetItemIcon(b, icon or NO_ICON, quality)
    b.name:SetText(name)
    inkItem(b.name, quality)
    local usual = Prices.GetUsual(row.itemID)
    b.sub:SetText(usual and money(usual) or "no price yet")
    ink(b.sub, "LABEL")
    twoLines(b, ROW_ICON + 14)
end

local found = { kind = "found", dim = true }     -- how many the search found, over them

local function makeFound(b)
    b.text = newText(b, "small")
    b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
end

local function fillFound(b, row)
    b.text:SetText(row.text)
    ink(b.text, "LABEL")
end

paintList = function()
    local ids, empty = listed()
    local rows, at = {}, nil
    if query ~= "" and #ids > 0 then
        found.text = (#ids >= FIND_MAX and "The first " or "") .. #ids .. " found"
        rows[1] = found
    end
    for _, id in ipairs(ids) do
        local row = rowOf[id]
        if not row then
            row = { kind = "line", itemID = id }
            rowOf[id] = row
        end
        rows[#rows + 1] = row
        if id == picked then at = #rows end
    end
    V.list:SetRows(rows, true)
    V.list:Pick(at)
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

local function noIcon(icon) icon:SetColorTexture(0.12, 0.12, 0.13, 1) end

-- A best seller: a click shows its prices.
local function makeEarner(parent)
    local b = CreateFrame("Button", nil, parent)
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetAllPoints(b)
    b.lit:Hide()
    D.ItemIcon(b, EARNER_ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.name, b.sub = newText(b, "body"), newText(b, "small")
    b.value = newText(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    b:SetScript("OnEnter", ns.Guard(function(self)
        self.lit:Show()
        itemTip(self, self.itemID, "Click to see its prices.")
    end, "prices page earner"))
    local function leave(self)
        self.lit:Hide()
        hideTip(self)
    end
    b:SetScript("OnLeave", ns.Guard(leave, "prices page earner"))
    b:SetScript("OnHide", ns.Guard(leave, "prices page earner"))
    b:SetScript("OnClick", ns.Guard(function(self) pick(self.itemID) end, "prices page earner"))
    return b
end

local function fillEarner(b, e)
    local _, icon, quality = Shopping.ItemInfo(e.itemID)
    local tan = API.Colors().LABEL
    b.itemID = e.itemID
    b.lit:SetColorTexture(tan[1], tan[2], tan[3], 0.10)
    D.SetItemIcon(b, icon or NO_ICON, quality)
    b.name:SetText(e.name)
    inkItem(b.name, quality)
    b.sub:SetText(count(e.qty) .. " sold")
    ink(b.sub, "LABEL")
    b.value:SetText(money(e.copper))
    ink(b.value, "VALUE")
    twoLines(b, EARNER_ICON + 16, b.value)
end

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
        s:Text("Sell something on the auction house and collect the gold: your best sellers show here.", { color = c.TEXT })
        s:Gap(6)
        for i, text in ipairs({ "Your best seller", "The second best", "The third best" }) do
            s:Line({ text = text, color = c.OFF, value = "none yet", valueColor = c.OFF, dim = true, paint = noIcon, id = "none" .. i })
        end
    else
        local tall = max(EARNER_H, math.ceil(high(V.line.text, 12) * 25 / 12) + 8)
        for i, e in ipairs(sales) do
            fillEarner(s:Piece("earner", makeEarner, tall, 2, "earner" .. i), e)
        end
        s:Text("What your auctions paid after the auction house cut, counted when you collected the gold.", { color = c.LABEL, size = 12, gap = 10 })
    end
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- The picked item: its head
---------------------------------------------------------------------------

local function toGet(itemID)
    for _, r in ipairs(Shopping.GetList()) do
        if r.itemID == itemID then return r.missing end
    end
    return 0
end

local function lowFirst(text) return (text:gsub("^%u", string.lower)) end

-- What to do with it, as its tooltip says -> one line, and the tooltip's lines | nil.
-- "Keep for crafting, 2 recipes use it. If you sell it, sell to a vendor."
local SELL = { Hold = "hold it for now", Disenchant = "disenchant it" }
local function suggestion()
    local a = ns.Tooltip.Suggest(picked)
    if not a then return nil end
    local why = a.why
    if a.key == "keep" then
        local n = Recipes.UsedIn(picked)
        why = n == 1 and "1 recipe uses it." or n .. " recipes use it."
    end
    local text = colored(a.text, a.role) .. (why and ", " .. lowFirst(why) or ".")
    local tip = { colored(a.text, a.role) .. (why and ". " .. why or ".") }
    if a.sell then
        text = text .. " If you sell it, " .. (SELL[a.sell.text] or lowFirst(a.sell.text)) .. "."
        tip[2] = "If you sell it, " .. (SELL[a.sell.text] or lowFirst(a.sell.text)) .. "." .. (a.sell.why and " " .. a.sell.why or "")
    end
    tip[#tip + 1] = a.note
    return text, tip
end

local function paintHead()
    local name, icon, quality = Shopping.ItemInfo(picked)
    D.SetItemIcon(V.item, icon or NO_ICON, quality)
    V.name:SetText(name)
    inkItem(V.name, quality)
    -- away from DaylightUI's auction window it could do nothing
    local open = D.AuctionOpen()
    V.find:SetShown(open)
    V.name:SetPoint("RIGHT", open and V.find or V.add, "LEFT", -12, 0)
    local text, tip = suggestion()
    V.line.tip = not said and tip or nil
    V.line.text:SetText(said or text or "")
    ink(V.line.text, said and "WARN" or "LABEL")
end

---------------------------------------------------------------------------
-- The picked item: its four numbers
---------------------------------------------------------------------------

local function rounded(copper) return money(Kit.Rounded(copper)) end
local function span(g, write) return g.lo == g.hi and write(g.lo) or write(g.lo) .. " to " .. write(g.hi) end

-- short: 1 or 2 where a large text size or huge amounts leave no room for all of it: first the
-- range is rounded, then the captions are cut short. The tooltip has it whole.
local TILES = {
    { value = function(g, short)
          if not g.lowest then return "-", "Lowest now" end
          if g.listed == 0 then return money(g.lowest), short == 2 and "Nobody sells it" or "Nobody is selling it now" end
          if time() - (g.seenAt or 0) > FRESH then return money(g.lowest), "Lowest, " .. Maths.Ago(g.seenAt) end
          local share = short ~= 2 and g.usual and g.usual > 0 and floor(g.lowest * 100 / g.usual + 0.5)
          return money(g.lowest), "Lowest now" .. (share and ", " .. share .. "% of usual" or "")
      end,
      tip = function(g)
          if not g.lowest then return "Lowest now", "Not seen on the auction house yet." end
          return "Lowest now", money(g.lowest), (g.listed == 0 and "Nobody is selling it now. This was the last price. " or "")
              .. (g.usual and g.usual > 0 and floor(g.lowest * 100 / g.usual + 0.5) .. "% of the usual price. " or "")
              .. "Seen " .. Maths.Ago(g.seenAt) .. "."
      end },
    { value = function(g, short)
          return g.usual and money(g.usual) or "-",
              "Usual price" .. (g.trend and short ~= 2 and ", " .. Kit.Percent(g.trend) .. " this week" or "")
      end,
      tip = function(g)
          if not g.usual then return "Usual price", "No price yet." end
          return "Usual price", money(g.usual),
              "What it normally sells for: DaylightUI's usual price, or the middle of its recent daily lowest prices.",
              g.trend and "In the last 7 days: " .. Kit.Percent(g.trend) .. "." or "The change this week needs a week of prices first.",
              g.swing and g.swing .. ": it moves about " .. g.swingPct .. "% around its average." or "How much it swings needs 5 days of prices first."
      end },
    { value = function(g) return g.perDay and "~" .. g.perDay or "-", "Sold a day" end,
      tip = function(g)
          if not g.perDay then return "Sold a day", "Needs a few days of prices first." end
          return "Sold a day", "~" .. g.perDay, "An estimate, from how many go away between two looks at the auction house."
      end },
    { value = function(g, short)
          if not g.lo then return "-", "30-day range" end
          return span(g, short and rounded or money), "30-day range"
      end,
      tip = function(g)
          if not g.lo then return "30-day range", "No prices in 30 days." end
          return "30-day range", span(g, money),
              "The lowest and the highest of the daily lowest prices. " .. g.daysSeen .. (g.daysSeen == 1 and " day" or " days") .. " known."
      end },
}

-- All the same width, else each what it needs. -> widths | nil when they don't fit
local function tileWidths(words, room)
    local n, need, total = #words, {}, 0
    local each = floor(room / n)
    local fits = true
    for i, w in ipairs(words) do
        need[i] = max(TILE_LEAST, Kit.Wide(w[1], "body"), Kit.Wide(string.upper(w[2]), "tiny")) + 2 * TILE_PAD
        total = total + need[i]
        fits = fits and need[i] <= each
    end
    if fits then
        for i = 1, n do need[i] = each end
        return need
    end
    if total > room then return nil end
    for i = 1, n do need[i] = floor(need[i] + (room - total) / n) end
    return need
end

local function makeTiles(parent)
    local b = CreateFrame("Frame", nil, parent)
    for i, spec in ipairs(TILES) do
        local t = D.Tile(b)
        t:EnableMouse(true)
        t:SetScript("OnEnter", ns.Guard(function(self)
            local lines = { spec.tip(b.glance) }
            local c = API.Colors()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(lines[1], c.TITLE[1], c.TITLE[2], c.TITLE[3])
            GameTooltip:AddLine(D.TipLine(lines[2]), c.VALUE[1], c.VALUE[2], c.VALUE[3], true)
            for k = 3, #lines do GameTooltip:AddLine(lines[k], c.LABEL[1], c.LABEL[2], c.LABEL[3], true) end
            GameTooltip:Show()
        end, "prices page tile"))
        t:SetScript("OnLeave", hideTip)
        b[i] = t
    end
    return b
end

local function paintTiles(s, g)
    local h = max(40, math.ceil(high(V.name, 15) * 13 / 15 + high(V.line.text, 12) * 10 / 12) + 17)
    local tiles = s:Piece("tiles", makeTiles, h)
    tiles.glance = g
    local room = s:Width() - (#TILES - 1) * TILE_GAP
    local words, wide = {}, nil
    for short = 0, 2 do
        for i, spec in ipairs(TILES) do words[i] = { spec.value(g, short > 0 and short) } end
        wide = tileWidths(words, room)
        if wide then break end
    end
    local x = 0
    for i, w in ipairs(words) do
        local t, tw = tiles[i], wide and wide[i] or floor(room / #TILES)
        if i == #words then tw = s:Width() - x end   -- the px lost to rounding
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", tiles, "TOPLEFT", x, 0)
        t:SetSize(tw, h)
        t.Set(w[1], w[2])
        x = x + tw + TILE_GAP
    end
end

---------------------------------------------------------------------------
-- The picked item: what you have of it
---------------------------------------------------------------------------

local function makeYou(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:EnableMouse(true)
    b.text = D.Text(b, "small", "LEFT")
    b.text:SetWordWrap(true)
    b.text:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    Kit.AddTip(b, function() return b.title end, function() return b.lines end, "prices page tooltip")
    return b
end

local function paintYou(s)
    local you, get = Maths.You(picked), toGet(picked)
    local bits = { (you.own > 0 and "You own " .. count(you.own) or "You own none")
        .. (you.paid and ", your cost " .. money(you.paid, false) .. " each" or "") }
    if get > 0 then bits[#bits + 1] = count(get) .. " to get on your shopping list" end
    bits[#bits + 1] = you.soldQty > 0 and string.format("sold %s for %s in %d days", count(you.soldQty),
        money(you.soldCopper, false), SALE_DAYS) or "none sold in " .. SALE_DAYS .. " days"

    local b = s:Piece("you", makeYou, 14, 9)
    b.text:SetWidth(s:Width())
    b.text:SetText(table.concat(bits, SEP))
    ink(b.text, "LABEL")
    -- the piece grows with a second line, and what follows moves down with it
    local h = math.ceil(max(14, b.text:GetStringHeight() or 0))
    b:SetHeight(h)
    s:Gap(h - 14)

    local where = Inv.Where(picked)
    local lines = {}
    if where.bags > 0 then lines[#lines + 1] = { "In your bags", count(where.bags) } end
    if where.bank > 0 then lines[#lines + 1] = { "In your bank", count(where.bank) } end
    for _, c in ipairs(where.chars) do
        if not c.isMe then lines[#lines + 1] = { c.name, count(c.count) } end
    end
    if #lines == 0 then lines[1] = "None in your bags or bank, and none on your other characters." end
    if you.paid then lines[#lines + 1] = "Your cost is what you paid for one, on average." end
    if you.soldQty > 0 then lines[#lines + 1] = "Sold: what the auctions paid after the auction house cut, counted when you collected the gold." end
    b.title, b.lines = you.own > 0 and "You own " .. count(you.own) or "You own none", lines
end

---------------------------------------------------------------------------
-- The picked item: its charts
---------------------------------------------------------------------------

-- The heading over the lines: what each stands for, and the time span.
local function makeHead(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.head = Kit.Section(b)
    b.head:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    b.head:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    b.range = Kit.RangePick(b, { w = Kit.SLOT, get = rangeDays, where = "prices page range", set = function(days)
        ns.SetOpt("view.prices", days)
        paintItem()
    end })
    b.range:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 4)
    b.names = {}
    for i, name in ipairs({ "Lowest", "Usual" }) do
        local text = newText(b, "small")
        text:SetText(name)
        b.names[i] = text
        text.marks = {}
        for k = 1, i do         -- one whole line, or two dashes
            local mark = b:CreateTexture(nil, "ARTWORK")
            mark:SetSize(i == 1 and 11 or 4, 2)
            mark:SetPoint("RIGHT", text, "LEFT", i == 1 and -5 or -5 - (k - 1) * 7, 0)
            text.marks[k] = mark
        end
    end
    return b
end

local function paintLinesHead(s)
    local b = s:Piece("history", makeHead, 32, 10)
    b.head.Put("Price history")
    b.range.Paint()
    local x = Kit.Wide("PRICE HISTORY", "small") + 40
    for i, text in ipairs(b.names) do
        ink(text, "LABEL")
        text:ClearAllPoints()
        text:SetPoint("BOTTOMLEFT", b.head, "BOTTOMLEFT", x, 4)
        x = x + Kit.Wide(text:GetText(), "small") + 28
        for _, mark in ipairs(text.marks) do
            if i == 1 then
                mark:SetColorTexture(API.Accent())
            else
                local c = API.Colors().LABEL
                mark:SetColorTexture(c[1], c[2], c[3])
            end
        end
    end
end

local function holder(parent, chart, top)
    local b = CreateFrame("Frame", nil, parent)
    b.chart = chart(b)
    function b.Inset(left)
        b.chart:ClearAllPoints()
        b.chart:SetPoint("TOPLEFT", b, "TOPLEFT", left, -(top or 0))
        b.chart:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    end
    b.Inset(0)
    return b
end

local function makeLines(parent)
    return holder(parent, function(b) return Charts.Line(b, { height = LINES_H, legend = false, empty = "No prices seen in this time." }) end)
end

local function makeListed(parent)
    return holder(parent, function(b)
        return Charts.Bars(b, { height = LISTED_H, legend = false, empty = "How many were listed isn't known yet.", format = count,
                                up = { role = "LABEL", label = "Listed" } })
    end)
end

-- What a chart draws in; its left edge is where the labels of its scale end.
local function plotOf(chart) return (chart:GetChildren()) end

local function labelRoom(b)
    local plot = plotOf(b.chart)
    local a, z = plot and plot:GetLeft(), b.chart:GetLeft()
    return a and z and a - z or 0
end

local function makeWeek(parent)
    local b = holder(parent, function(f)
        return Charts.Bars(f, { height = WEEK_H, axis = false, legend = false,
            format = function(v) return string.format("%.1f%%", v) end,
            xText = function(_, bar, full) return full and bar.name or bar.label end,
            up = { role = "WARN", label = "Above its weekly average" }, down = { role = "GOOD", label = "Below it" } })
    end, MARK_H)
    b.marks = { newText(b, "tiny", "CENTER"), newText(b, "tiny", "LEFT") }
    return b
end

-- The dearest day's percentage over its bar, the cheapest one's beside it. Up and down
-- have one scale, which leaves a little room above the largest bar.
local function markWeek(b, week, cheap, dear)
    local up, down = 0, 0
    for _, w in ipairs(week) do up, down = max(up, w.pct or 0), max(down, -(w.pct or 0)) end
    local plot = plotOf(b.chart)
    local W, H = plot:GetSize()
    for i, day in ipairs({ dear, cheap }) do
        local fs, pct = b.marks[i], week[day].pct
        fs:SetText(Kit.Percent(pct))
        ink(fs, "TEXT")
        fs:ClearAllPoints()
        local x = (day - 0.5) * W / #week
        local y = H * (down + pct / 1.05) / (up + down)     -- the end of its bar
        if i == 1 then
            fs:SetPoint("BOTTOM", plot, "BOTTOMLEFT", x, y + 3)
        else
            fs:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", x + min(26, W / #week * 0.7) / 2 + 5, y - 1)
        end
    end
end

local function paintWeek(s, c)
    s:Section("Day of the week", { value = "last 12 weeks" })
    local week, text, why, cheap, dear = Maths.Weekdays(picked)
    if not text then return s:Text(why, { color = c.LABEL, size = 12 }) end
    if cheap then
        for _, day in ipairs({ cheap, dear }) do text = text:gsub(week[day].name, colored(week[day].name, "VALUE"), 1) end
    end
    s:Text(text, { color = c.TEXT, size = 12 })
    if not cheap then return end         -- without a pattern the bars would make much of nothing
    local bars = {}
    for i, w in ipairs(week) do
        local pct = w.pct
        bars[i] = { i, pct and max(0, pct) or nil, pct and max(0, -pct) or nil, label = w.short, name = w.name }
    end
    local b = s:Piece("week", makeWeek, WEEK_H + MARK_H, 2)
    b.chart:Set(bars)
    markWeek(b, week, cheap, dear)
end

local function paintListed(s, g, bars)
    local known = false
    for _, p in ipairs(bars) do known = known or (p[2] or 0) > 0 end
    local value
    if g.listed and g.seenAt then
        value = count(g.listed) .. (time() - g.seenAt > FRESH and " listed" or " now") .. ", seen " .. Maths.Ago(g.seenAt)
    end
    s:Section("How many were listed", { value = value })
    local b = s:Piece("listed", makeListed, LISTED_H, 6)
    b.chart:Set(bars)
    return b, known
end

paintItem = function()
    local g = Maths.Glance(picked)
    paintHead()
    local s, c = V.stack, API.Colors()
    local at = s:Scrolled()
    s:Begin()
    if D.Has("tile") then paintTiles(s, g) end
    paintYou(s)
    paintLinesHead(s)
    local days = rangeDays()
    local low, usual, bars = Maths.PriceLines(picked, days > 0 and days or ALL_DAYS)
    local lines = s:Piece("lines", makeLines, LINES_H, 4)
    local listed_, known = paintListed(s, g, bars)
    -- Both charts have the same days, and the lower one names them: that takes the same left
    -- edge, and a point for each day. Older weeks have one point each, so then both name them.
    local first, last = bars[1], bars[#bars]
    local daily = first and last[1] - first[1] + 1 == #bars
    lines.Inset(0)
    listed_.Inset(0)
    lines.chart:Set({
        { points = low, role = "accent", label = "Lowest" },
        { points = usual, role = "LABEL", label = "Usual", dashed = true },
    }, { dates = not (known and daily), empty = g.lowest and "No prices seen in this time." or "No prices yet." })
    if known then
        local a, b = labelRoom(lines), labelRoom(listed_)
        if a < b then lines.Inset(b - a) elseif b < a then listed_.Inset(a - b) end
    end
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

local function modeChips(parent)
    local out, before = {}, nil
    for _, m in ipairs(MODES) do
        local chip = Kit.Chip(parent, m.text, function() setMode(m.id) end, m.tip, "prices page list")
        if before then
            chip:SetPoint("LEFT", before, "RIGHT", 6, 0)
        else
            chip:SetPoint("TOPLEFT", parent, "TOPLEFT", EDGE, -CHIPS_Y)
        end
        out[m.id], before = chip, chip
    end
    return out
end

-- Widths that follow the words, which change with the player's text size.
fit = function()
    for _, chip in pairs(V.modes) do chip.FitWidth() end
    V.rowHeight.line = max(ROW_H, math.ceil(high(V.line.text, 12) * 25 / 12) + 11)
    V.add.FitWidth()
    V.find.FitWidth(76)
end

local function buildList(page)
    local left = CreateFrame("Frame", nil, page)
    left:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 0, 0)
    left:SetWidth(LIST_W)
    local rule = API.Rule(page, true)
    rule:SetPoint("TOPLEFT", page, "TOPLEFT", LIST_W, -Kit.TOP)
    rule:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", LIST_W, 12)

    -- itemNames: a Shift-clicked item's name lands in the box while it has the cursor
    V.box = API.Input(left, { search = true, hint = "Search items", itemNames = true,
                              onChange = ns.Guard(setQuery, "prices page search box") })
    V.box:SetPoint("TOPLEFT", left, "TOPLEFT", EDGE, -Kit.TOP)
    V.box:SetPoint("RIGHT", left, "RIGHT", -EDGE, 0)
    D.LinkBox(V.box)
    V.box:SetScript("OnEnterPressed", ns.Guard(searchNow, "prices page search box"))
    Kit.AddTip(V.box, "Search items", "Part of a name, an item ID, or Shift-click an item while the cursor is in the box.",
        "prices page tooltip")
    V.modes = modeChips(left)

    V.rowHeight = { line = ROW_H, found = 24 }
    V.list = D.Table(left, {
        head = { { id = "item", text = "", fill = true } },
        top = LIST_TOP, bottom = 12, rowHeight = V.rowHeight,
        make = { line = makeLine, found = makeFound },
        fill = { line = ns.Guard(fillLine, "prices page row"), found = ns.Guard(fillFound, "prices page row") },
        onClick = ns.Guard(function(_, row) if row.itemID then pick(row.itemID) end end, "prices page row"),
        onEnter = function(b, row) if row.itemID then itemTip(b, row.itemID) end end,
        onLeave = hideTip,
        link = function(row) return row.itemID and (select(2, C_Item.GetItemInfo(row.itemID))) or nil end,
    })
    V.list.head:Hide()           -- one plain column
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

-- A column as wide as the page's edges allow: the room D.Stack keeps free at its right
-- comes out of the edge, which leaves BAR px for its scroll bar.
local BAR = 13
local function stackOn(f, top)
    local host = CreateFrame("Frame", nil, f)
    host:SetPoint("TOPLEFT", f, "TOPLEFT", EDGE - BAR, 0)
    host:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    local s = D.Stack(host, { top = top, bottom = 12, side = BAR })
    local width = s.Width
    function s:Width() return width(self) + D.EDGE_ROOM + BAR - EDGE end
    return s
end

local function buildCard(card)
    V.item = CreateFrame("Frame", nil, card)
    V.item:SetSize(40, 40)
    V.item:SetPoint("TOPLEFT", card, "TOPLEFT", EDGE, -Kit.TOP)
    D.ItemIcon(V.item, 38)
    V.item.edge:SetPoint("TOPLEFT", V.item, "TOPLEFT", 0, 0)
    V.item:EnableMouse(true)
    V.item:SetScript("OnEnter", ns.Guard(function(self) if picked then itemTip(self, picked) end end, "prices page tooltip"))
    V.item:SetScript("OnLeave", hideTip)

    local close = API.Close(card, ns.Guard(function() pick(nil) end, "prices page back"), 24)
    close:SetPoint("TOPRIGHT", card, "TOPRIGHT", -EDGE + 6, -Kit.TOP)
    Kit.AddTip(close, "Back to your best earners", nil, "prices page tooltip")

    V.add = API.Button(card, "Add to shopping list", Kit.H)
    API.MainButton(V.add, true)
    V.add:SetPoint("RIGHT", close, "LEFT", -6, 0)
    V.add:SetScript("OnClick", ns.Guard(function()
        said = not Shopping.Add(picked, 1) and "Nothing can be saved right now." or nil
        paintHead()
    end, "prices page add"))
    Kit.AddTip(V.add, "Add to shopping list", "Puts one on your shopping list. Press again for one more.", "prices page tooltip")

    V.find = API.Button(card, "Find it", Kit.H)
    V.find:SetPoint("RIGHT", V.add, "LEFT", -Kit.GAP, 0)
    V.find:SetScript("OnClick", ns.Guard(function()
        local ok, why = D.OpenOnBuy(picked)
        said = not ok and why or nil
        paintHead()
    end, "prices page find"))
    Kit.AddTip(V.find, "Find it", "Opens it on the auction house's Buy tab.", "prices page tooltip")

    V.name = newText(card, "head")
    V.name:SetPoint("TOPLEFT", V.item, "TOPRIGHT", 9, -1)

    -- Under the buttons, so it has the whole width.
    V.line = CreateFrame("Frame", nil, card)
    V.line:SetPoint("BOTTOMLEFT", V.item, "BOTTOMRIGHT", 9, -3)
    V.line:SetPoint("RIGHT", card, "RIGHT", -EDGE, 0)
    V.line:SetHeight(18)
    V.line:EnableMouse(true)
    V.line.text = newText(V.line, "small")
    V.line.text:SetPoint("LEFT", V.line, "LEFT", 0, 0)
    V.line.text:SetPoint("RIGHT", V.line, "RIGHT", 0, 0)
    Kit.AddTip(V.line, function() return V.line.tip and "Suggestion" end, function() return V.line.tip end, "prices page tooltip")
    V.stack = stackOn(card, CARD_TOP)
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
    V.home = stackOn(V.homeSide, Kit.TOP)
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

ns.Listen("SettingsChanged", function(path)
    if path ~= "tooltip" and path ~= "tooltip.disenchant" then return end
    if V.card and V.card:IsVisible() and picked then paintHead() end
end, "prices page suggestion")

-- A frame later: by then the auction house and its window both know they're open or shut.
local function houseChanged()
    ns.Debounce("prices page auction house", 0, function()
        if not (V.card and V.card:IsVisible() and picked) then return end
        said = nil
        paintHead()
    end, "prices page auction house")
end
for _, signal in ipairs({ "Opened", "Closed", "WindowOpened", "WindowClosed" }) do
    D.OnAuction(signal, houseChanged, "prices page auction house")
end
