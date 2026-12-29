-- EmberSoul Coffers: the What to make page (GPL-3.0, see Core.lua).
--
-- Every saved recipe of every character on this market, one row each, with what one
-- item costs to make, sells for and earns. Above it the profession, the character and the
-- filters as dropdowns; a filter that is on stands under them with an x and how much it hides.
-- Right: the picked recipe with who knows it, its materials for as many as you want to make,
-- what one and all of them earn, and the button for the shopping list. While there is nothing
-- to show both sides keep their places, in grey.
--
-- Opens on a recipe with Window.Open("make", { recipeID =, char = }).
-- The figures come from Maths.lua, which works them out over a few seconds the first time.
-- Saved: the filters (make.losses, make.now, make.busy).

local ADDON, ns = ...
if ns.idle then return end

local Window, Kit = ns.Window, ns.Kit
if not Window.AddPage then return end

local API, D, Data, Maths = ns.API, ns.D, ns.Data, ns.Maths
local Cost, Recipes, Shopping, Inv = ns.Cost, ns.Recipes, ns.Shopping, ns.Inv

local floor, max, min = math.floor, math.max, math.min

local EDGE = Kit.EDGE
local SIDE_W = 316               -- the picked recipe, with the edge on its left
local LIST_OVER = 8              -- the list reaches this far into the gap before the side
local LIST_END = SIDE_W + 20     -- the last column's right edge, from the page's right
local TAGS_Y = 46                -- the filters that are on
local LIST_Y, LIST_Y_TAGS = 44, 78   -- the list's top without and with that row
local ROW_H, ROW_ICON, NAME_X = 40, 28, 42
local SIDE_TOP = 58              -- under the picked recipe's name
local INNER = SIDE_W - 2 * EDGE  -- what is on the side is this wide
local inner = INNER              -- the same right now: a little less beside a scroll bar
local FOOT, FOOT_SAID = 91, 113  -- the amount and the button; with a message above them
local EARN_GAP, EARN_TIGHT = 11, 6   -- between the columns "One" and "For 10", and where room is short
local EARN_LEAST = 95            -- the least width of the right one of them
local MOST = 9999
local SOON = 6                   -- seconds the game may take to open a profession
local SEP = "  \194\183  "
local NO_ICON = 134400           -- the game's question mark
local LONG_NAME = "Elixir of Greater Firepower"   -- a name this wide should fit in the list

local FILTERS = {
    { id = "losses", text = "Hide recipes that lose money", tag = "Losses hidden",
      tip = "Recipes that cost more than they sell for are left out. Those without a price stay, at the end." },
    { id = "now", text = "Only what I can craft now", tag = "Can craft now",
      tip = "Only recipes a character has the materials for, in the bags or the bank, and no cooldown on." },
    { id = "busy", text = "Only what sells 10 or more a day", tag = "Sells 10 a day",
      tip = "Only items that sell about 10 a day or more." },
}

local COLS = {
    { id = "name", text = "Recipe", fill = true, sort = true },
    { id = "cost", text = "Cost", width = 60, justify = "RIGHT", sort = true, highFirst = true },
    { id = "sell", text = "Sells for", width = 60, justify = "RIGHT", sort = true, highFirst = true },
    { id = "profit", text = "Profit", width = 60, justify = "RIGHT", sort = true, highFirst = true },
    { id = "margin", text = "Margin", width = 46, justify = "RIGHT", sort = true, highFirst = true },
    { id = "perDay", text = "Sold a day", width = 50, justify = "RIGHT", sort = true, highFirst = true },
}
local NUMBERS = { "cost", "sell", "profit", "margin", "perDay" }

local V = {}                     -- the page's pieces
local char, line                 -- the two menus: charKey, skillLineID, nil for all
local sortID, desc               -- nil: best first
local picked                     -- recipeID | nil
local byHand = false             -- the player picked or used it, or the page was opened on it
local goTo                       -- a recipe to scroll to once its row is there
local wantChar                   -- the character the page was opened on that recipe for; one in the menu goes first
local count = 1
local said                       -- { text, role, list }: the answer to the last click; list: with the link to the shopping list
local shownRow                   -- the picked recipe's row, as last painted
local rowOf = {}                 -- recipeID -> its table row, the same one at each fill
local level = 1                  -- how short the list writes gold, one of WRITE
local opening                    -- { id, line }: a recipe to show once the game has opened its profession
local cantOpen = false           -- the game didn't open a profession for us this session

---------------------------------------------------------------------------
-- Text, colors, tooltips
---------------------------------------------------------------------------

local ink, newText = Kit.Ink, Kit.Text

local function colored(text, role)
    local c = API.Colors()[role]
    if not c then return text end
    return string.format("|cff%02x%02x%02x%s|r", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5), text)
end

local function plural(n, one, many) return n == 1 and ("1 " .. one) or (Kit.Count(n) .. " " .. many) end

local function whole(copper, opts)
    return D.Money(copper, { all = true, sign = opts and opts.sign, color = opts and opts.color })
end

-- Without the copper from one gold up: that is the last coin then.
local function noCopper(copper, opts)
    local size = math.abs(copper)
    if size < 10000 then return whole(copper, opts) end
    size = floor(size / 100 + 0.5) * 100
    local text = whole(copper < 0 and -size or size, opts)
    return text:match("^(.+) [^ ]+$") or text
end

local function rounded(copper, opts)
    if math.abs(copper) < 1000000 then return noCopper(copper, opts) end
    return D.Money(Kit.Rounded(copper), opts)
end

-- From the longest to the shortest way to write gold. The list uses the first two.
local WRITE = { whole, noCopper, rounded }

local function money(copper, short, opts)
    if not copper then return "-" end
    return WRITE[short](copper, opts)
end

local function profitRole(copper)
    if not copper then return "LABEL" end
    return copper > 0 and "GOOD" or copper < 0 and "BAD" or "VALUE"
end

local function marginText(margin)
    local pct = margin and floor(margin * 100 + 0.5)
    return not pct and "-" or pct > 999 and ">999%" or pct .. "%", pct and pct < 0 and "BAD" or "LABEL"
end

local function leftText(seconds)
    if seconds >= 86400 then return plural(floor(seconds / 86400), "day", "days") end
    if seconds >= 3600 then return floor(seconds / 3600) .. " h" end
    return max(1, floor(seconds / 60)) .. " min"
end

local function whoName(w) return w.isMe and "You" or w.name end

-- What one of the row's characters can do with it right now, and the color for it.
local function whoState(w)
    if (w.cdLeft or 0) > 0 then return "ready in " .. leftText(w.cdLeft), "WARN" end
    if (w.canMake or 0) >= 1 then return "can make " .. w.canMake, "GOOD" end
    return w.canMake and "missing materials" or "knows it", "LABEL"
end

-- "12, and 20 listed"
local function haveText(row)
    local have, listed = row.have or 0, row.listed or 0
    if listed <= 0 then return have > 0 and Kit.Count(have) or "none" end
    if have <= 0 then return Kit.Count(listed) .. " listed" end
    return Kit.Count(have) .. ", and " .. Kit.Count(listed) .. " listed"
end

local function rowTip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local c = API.Colors()
    if row.itemID then
        GameTooltip:SetItemByID(row.itemID)
    else
        GameTooltip:SetText(row.name, c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
    end
    GameTooltip:AddLine(" ")
    local lines = {}
    if row.cost then lines[#lines + 1] = { "Costs to make", whole(row.cost) } end
    if row.sell then lines[#lines + 1] = { "Sells for", whole(row.sell) } end
    if row.profit then lines[#lines + 1] = { "Profit after the cut", whole(row.profit, { sign = true }) } end
    if row.itemID and row.have + row.listed > 0 then lines[#lines + 1] = { "You have", haveText(row) } end
    for i, w in ipairs(row.who) do
        if i > 6 then
            lines[#lines + 1] = "and " .. (#row.who - 6) .. " more"
            break
        end
        lines[#lines + 1] = { whoName(w), (whoState(w)) }
    end
    Kit.AddLines(lines)
    if row.why then GameTooltip:AddLine(row.why, c.WARN[1], c.WARN[2], c.WARN[3], true) end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------

local paint, paintSide

local wides = {}                 -- size .. text -> px, until the text size changes
local function wide(text, size)
    local key = size .. text
    local w = wides[key]
    if not w then
        w = Kit.Wide(text, size)
        wides[key] = w
    end
    return w
end
D.Style(function() wipe(wides) end, "what to make widths")

-- An amount in a right-aligned column. Kit.Wide adds a little to what a text measures, so
-- that none is cut. These have no width of their own, so nothing cuts them.
local ROOM = 1.08
local function moneyWide(text)
    local _, high = V.many:GetFont()
    return math.ceil(wide(D.Right(text, high), "body") / ROOM)
end

local function makeLine(b)
    D.ItemIcon(b, ROW_ICON)
    b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.name = newText(b, "body")
    b.sub = newText(b, "small")
    for _, id in ipairs(NUMBERS) do b[id] = newText(b, "body", "RIGHT") end
end

local function place(b, fs, x, w, y)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "LEFT", x, y or 0)
    fs:SetWidth(max(1, w))
end

-- "You, Alty", or with more of them "You and 2 more"
local function knownBy(who)
    if #who == 0 then return "" end
    if #who == 2 then return whoName(who[1]) .. ", " .. whoName(who[2]) end
    return whoName(who[1]) .. (#who > 2 and " and " .. (#who - 1) .. " more" or "")
end

-- The words under a recipe's name. plain: without colors, to measure them.
local function subText(row, plain)
    local bits = {}
    if V.several and not char then bits[1] = knownBy(row.who) end
    if row.noteShort then bits[#bits + 1] = plain and row.noteShort or colored(row.noteShort, row.noteRole) end
    local n = (row.have or 0) + (row.listed or 0)
    if n > 0 then bits[#bits + 1] = "have " .. Kit.Count(n) end
    return table.concat(bits, SEP)
end

local PLAIN = { color = false }
local GAIN = { color = false, sign = true }

local function fillLine(b, data, cols)
    local row = data.row
    D.SetItemIcon(b, row.icon or NO_ICON, row.quality)
    b.cost:SetText(money(row.cost, level, PLAIN))
    b.sell:SetText(money(row.sell, level, PLAIN))
    b.profit:SetText(money(row.profit, level, GAIN))
    local text, role = marginText(row.profit and row.margin)
    b.margin:SetText(text)
    b.perDay:SetText(row.perDay and "~" .. row.perDay or "-")
    ink(b.cost, "LABEL")
    ink(b.sell, "LABEL")
    ink(b.profit, profitRole(row.profit))
    ink(b.margin, role)
    ink(b.perDay, "LABEL")
    for _, id in ipairs(NUMBERS) do
        b[id]:ClearAllPoints()
        b[id]:SetPoint("RIGHT", b, "LEFT", cols[id].x + cols[id].w, 0)
    end

    -- The name also takes what this row's cost leaves free of its column.
    local spare = max(0, cols.cost.w - moneyWide(money(row.cost, level, PLAIN)))
    local x, w = cols.name.x + NAME_X, cols.name.w - NAME_X + spare
    local sub = subText(row)
    place(b, b.name, x, w, sub ~= "" and 8 or 0)
    place(b, b.sub, x, w, -8)
    b.name:SetText(row.name)
    if row.quality then b.name:SetTextColor(D.QualityColor(row.quality)) else ink(b.name, "VALUE") end
    b.sub:SetText(sub)
    ink(b.sub, "LABEL")
end

-- Sets the money columns' widths and `level`: with copper, unless names have no room then.
local function measure(rows)
    local width = Kit.Size(V.page) - SIDE_W + LIST_OVER - 2 * EDGE
    local enough = wide(LONG_NAME, "body")
    for try = 1, 2 do
        level = try
        local most = { cost = 0, sell = 0, profit = 0 }
        for _, r in ipairs(rows) do
            for id, w in pairs(most) do
                if r[id] then most[id] = max(w, moneyWide(money(r[id], try, id == "profit" and GAIN or PLAIN))) end
            end
        end
        for _, col in ipairs(COLS) do col.min = most[col.id] end
        local cols, fits = V.table.head:Layout(width), true
        for _, r in ipairs(rows) do
            local room = cols.name.w - NAME_X + max(0, cols.cost.w - moneyWide(money(r.cost, try, PLAIN)))
            if room < enough and room < max(wide(r.name, "body"), wide(subText(r, true), "small")) then
                fits = false
                break
            end
        end
        if fits then return end
    end
end

local function pick(recipeID, hand)
    if recipeID ~= picked then
        count = 1
        V.amount:SetText("1")
        V.amount:ClearFocus()
        V.stack:ScrollTo(0)
    end
    picked, byHand, said = recipeID, hand, nil
end

---------------------------------------------------------------------------
-- The picked recipe: its pieces
---------------------------------------------------------------------------

local function piece(s, kind, make, h, gap)
    local b = s:Piece(kind, make, h, gap)
    b:SetWidth(inner)
    return b
end

local function heading(s, text, value, opts)
    local b = piece(s, "heading", Kit.Section, 22, 8)
    b.Put(text, value, opts)
end

-- A name on the left, words on the right.
local function makePair(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.value = newText(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.label = newText(b, "body")
    b.label:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.label:SetPoint("RIGHT", b.value, "LEFT", -8, 0)
    return b
end

local function pair(s, label, value, role, labelRole)
    local b = piece(s, "pair", makePair, 20, 4)
    b.label:SetText(label)
    ink(b.label, labelRole or "VALUE")
    b.value:SetText(value)
    ink(b.value, role)
end

local function makeMaterial(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:EnableMouse(true)
    D.ItemIcon(b, 28)
    b.edge:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.value = newText(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", 0, 8)
    b.name = newText(b, "body")
    b.name:SetPoint("LEFT", b, "LEFT", 36, 8)
    b.name:SetPoint("RIGHT", b.value, "LEFT", -8, 0)
    b.sub = newText(b, "small")
    b.sub:SetPoint("LEFT", b, "LEFT", 36, -8)
    b.sub:SetPoint("RIGHT", b, "RIGHT", 0, -8)
    b:SetScript("OnEnter", ns.Guard(function(self) if self.tip then self.tip(self) end end, "what to make tooltip"))
    b:SetScript("OnLeave", Kit.HideTip)
    return b
end

-- A row of "What it earns": for one and for all of them.
local function makeEarn(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:EnableMouse(true)
    b.all = newText(b, "body", "RIGHT")
    b.all:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.one = newText(b, "body", "RIGHT")
    b.label = newText(b, "body")
    b.label:SetPoint("LEFT", b, "LEFT", 0, 0)
    -- only where the page has no room for the whole amount
    Kit.AddTip(b, function() return b.tipTitle end, function() return b.tipLines end, "what to make tooltip")
    return b
end

-- "What it earns" with the names of the two columns.
local function makeEarnHead(parent)
    local b = Kit.Section(parent)
    b.one = newText(b, "small", "RIGHT")
    return b
end

---------------------------------------------------------------------------
-- The picked recipe: its content
---------------------------------------------------------------------------

local function nameOf(charKey)
    for _, c in ipairs(Kit.Chars()) do
        if c.charKey == charKey then return c.label end
    end
    return "that character"
end

-- Everyone who has some of what a slot takes: { { name, isMe, charKey, bags, bank, count }, ... }
local function holders(ids)
    local out, known = {}, {}
    for _, id in ipairs(ids) do
        for _, w in ipairs(Inv.Where(id).chars) do
            local e = known[w.charKey]
            if not e then
                e = { charKey = w.charKey, name = w.name, isMe = w.isMe, bags = 0, bank = 0, count = 0 }
                known[w.charKey] = e
                out[#out + 1] = e
            end
            e.bags, e.bank, e.count = e.bags + w.bags, e.bank + w.bank, e.count + w.count
        end
    end
    return out
end

local function materialTip(b, r)
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:SetItemByID(r.itemID)
    local lines = {}
    if r.unit then
        if r.need > 1 then lines[2] = { "All " .. Kit.Count(r.need), whole(r.unit * r.need) } end
        local from = Cost.SourceLabel(r.source)
        lines[1] = { "Price each" .. (from and SEP .. from or ""), whole(r.unit) }
    else
        lines[1] = "No price yet."
    end
    for _, w in ipairs(holders(r.ids)) do
        if w.isMe then
            if w.bags > 0 then lines[#lines + 1] = { "In your bags", Kit.Count(w.bags) } end
            if w.bank > 0 then lines[#lines + 1] = { "In your bank", Kit.Count(w.bank) } end
        else
            lines[#lines + 1] = { "On " .. w.name, Kit.Count(w.count) }
        end
    end
    if #r.ids > 1 then lines[#lines + 1] = "The cheapest of " .. #r.ids .. " items that work here." end
    Kit.AddLines(lines)
    GameTooltip:Show()
end

-- What is still to get for `count`, in words. Who counts for it is what the Shopping page
-- says, so it matches the list; the materials above it are those of the maker, and it goes
-- by their prices.
local function missingWords(row, info)
    local units = {}
    for _, r in ipairs(info.reagents) do units[r.ids[1]] = r.unit end
    local n, copper, unpriced = Shopping.Missing(row.recipeID, row.charKey, count, units)
    if not n then return nil end
    local from = Shopping.FromKey()
    if n > 0 then
        local text = plural(n, "material", "materials") .. " missing"
        if from and from ~= row.charKey then text = text .. " on " .. nameOf(from) end
        if copper <= 0 then return text, "WARN" end
        local tail = unpriced > 0 and ", over " or ", about "
        for try = 1, #WRITE do   -- on one line if there is a way
            local line = text .. tail .. money(copper, try)
            if try == #WRITE or wide(line, "body") <= V.stack:Width() then return line, "WARN" end
        end
    end
    local all = true
    for _, r in ipairs(info.reagents) do all = all and (r.have or 0) >= r.need end
    if all then
        return (ns.IsMe(row.charKey) and "You have" or nameOf(row.charKey) .. " has") .. " everything for this", "GOOD"
    end
    for _, r in ipairs(Shopping.Materials(row.recipeID, row.charKey, count) or {}) do
        if r.have < r.need then return "Nothing to buy, the rest is in the mail", "LABEL" end
    end
    if from and from ~= row.charKey then return nameOf(from) .. " has everything for this", "LABEL" end
    return "Nothing to buy, the rest is on another character", "LABEL"
end

-- How many items `count` crafts of a recipe make, as a number and in words.
local function made(row)
    local n = row and row.yield * count or 1
    return n, n % 1 == 0 and Kit.Count(n) or "about " .. Kit.Count(floor(n + 0.5))
end

local function paintMaterials(s, c, row, info)
    local reagents = info and info.reagents or {}
    local n, words = made(row)
    heading(s, n == 1 and "Materials" or "Materials for " .. words,
        info and info.cost and whole(info.cost * count) or nil)
    if #reagents == 0 then
        s:Text("Its materials aren't saved yet. Open the profession window once.", { color = c.LABEL, size = 12 })
        return
    end
    -- without copper when a name has no room beside it
    local mine, short = ns.IsMe(row.charKey), 1
    for _, r in ipairs(reagents) do
        local need = r.unit and 36 + wide((Shopping.ItemInfo(r.itemID)), "body") + 8 + moneyWide(whole(r.unit * r.need)) or 0
        if need > inner then short = 2 end
    end
    for _, r in ipairs(reagents) do
        local name, icon, quality = Shopping.ItemInfo(r.itemID)
        local have, others = r.have or 0, 0
        for _, w in ipairs(holders(r.ids)) do
            if w.charKey ~= row.charKey then others = others + w.count end
        end
        local b = piece(s, "material", makeMaterial, 34, 3)
        b.tip = function(self) materialTip(self, r) end
        D.SetItemIcon(b, icon or NO_ICON, quality)
        b.name:SetText(name)
        if quality then b.name:SetTextColor(D.QualityColor(quality)) else ink(b.name, "VALUE") end
        b.value:SetText(r.unit and money(r.unit * r.need, short) or "")
        local text = (mine and "have " or "has ") .. Kit.Count(have) .. " of " .. Kit.Count(r.need)
        if have >= r.need then text = colored(text, "GOOD") end
        if others > 0 then text = text .. ", " .. Kit.Count(others) .. " elsewhere" end
        local price = r.unit and D.Money(r.unit, { pad = true, color = false }) or colored("no price yet", "WARN")
        local tail = (r.unit and " each" or "") .. (r.source == "vendor" and ", vendor" or "")
        text = text .. SEP .. price
        if wide(text .. tail, "small") <= inner - 36 then text = text .. tail end   -- the tooltip says it too
        b.sub:SetText(text)
        ink(b.sub, "LABEL")
    end
    local words, role = missingWords(row, info)
    if words then s:Text(words, { color = c[role], gap = 8 }) end
end

-- The columns "One" and, for more than one item, "For 10". Without a recipe: only dashes.
local function paintEarns(s, c, row, info)
    local n, words = made(row)
    local two = n ~= 1 and info ~= nil
    local one, all = {}, {}
    if row then one = { cost = row.cost, sell = row.sell, cut = row.profit and -row.cut, profit = row.profit } end
    if two then
        all.cost = info.cost and info.cost * count
        all.sell = info.sell and floor(info.sell * count + 0.5)
        if info.profit then
            all.profit = floor(info.profit * count + 0.5)
            all.cut = -(all.sell - all.cost - all.profit)
        end
    end

    local lines = { { "Materials", "cost" } }
    if not (row and row.enchant) then
        lines[2], lines[3] = { "Sells for", "sell" }, { "Auction house cut", "cut" }
        lines[4] = { "Profit", "profit" }
    end
    local function text(copper, key, short)
        return money(copper, short, key == "profit" and { sign = true, color = false } or nil)
    end
    -- the longest way to write them that leaves room for the words
    local short, second = 1, 0         -- second: the right column with the gap before it
    for try = 1, #WRITE do
        local left, w = 0, 0
        for _, l in ipairs(lines) do
            left = max(left, math.ceil(wide(l[1], "body") / ROOM) + EARN_TIGHT + moneyWide(text(one[l[2]], l[2], try)))
            if two then w = max(w, moneyWide(text(all[l[2]], l[2], try)) + EARN_TIGHT) end
        end
        local room = inner - left
        short, second = try, two and max(w, min(room, max(w - EARN_TIGHT, EARN_LEAST) + EARN_GAP)) or 0
        if w <= room then break end
    end
    local shift = -second

    local head = piece(s, "earnhead", makeEarnHead, 22, 8)
    local forAll = "For " .. words
    head.Put(row and row.enchant and "What it costs" or "What it earns", two and forAll or "One")
    head.one:ClearAllPoints()
    head.one:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", shift, 4)
    head.one:SetText(two and "One" or "")
    ink(head.one, "LABEL")
    if two then head.text:SetPoint("RIGHT", head.one, "LEFT", -8, 0) end

    local gap = 6
    local function add(label, first, second, role, labelRole, tip)
        local b = piece(s, "earn", makeEarn, 20, gap)
        gap = 3
        b.label:SetText(label)
        ink(b.label, labelRole)
        b.one:ClearAllPoints()
        b.one:SetPoint("RIGHT", b, "RIGHT", shift, 0)
        b.one:SetText(first)
        ink(b.one, role)
        b.all:SetText(second or "")
        ink(b.all, role)
        b.tipTitle, b.tipLines = tip and label or nil, tip
    end
    local plain = row and "LABEL" or "OFF"
    for _, l in ipairs(lines) do
        local label, key = l[1], l[2]
        local tip
        if short > 1 and one[key] then
            tip = { { "One", text(one[key], key, 1) } }
            if two then tip[2] = { forAll, text(all[key], key, 1) } end
        end
        add(label, text(one[key], key, short), two and text(all[key], key, short) or nil,
            row and key == "profit" and profitRole(row.profit) or plain, row and key == "profit" and "VALUE" or plain, tip)
    end
    if row and row.enchant then return end
    local margin, role = marginText(row and row.profit and row.margin)
    add("Margin", margin, nil, row and role or "OFF", plain)
    add("Sold a day", row and row.perDay and "~" .. row.perDay or "-", nil, plain, plain)
    add("You have", row and row.itemID and haveText(row) or "-", nil, plain, plain)
end

---------------------------------------------------------------------------
-- Opening the recipe in the profession window
---------------------------------------------------------------------------

local function showInProfession(recipeID)
    return API.SelectCraftRecipe(recipeID) or (pcall(C_TradeSkillUI.OpenRecipe, recipeID))   -- or in the game's own window
end

-- Whether "Open the recipe" does something: this character knows it, and its profession is
-- open or the game opens it for us.
local function canOpen(row)
    if not Recipes.Recipe(Data.CharKey(), row.recipeID) then return false end
    return Recipes.IsLive(row.line) or not cantOpen and type(C_TradeSkillUI.OpenTradeSkill) == "function"
end

local function notOpened(prof)
    opening, cantOpen = nil, true
    said = { text = "The game didn't open it. Open your " .. prof .. " window yourself.", role = "WARN" }
end

local function openRecipe()
    local row = shownRow
    if not row or not canOpen(row) then return end
    byHand, said, opening = true, nil, nil
    if Recipes.IsLive(row.line) then
        if not showInProfession(row.recipeID) then said = { text = "The recipe didn't open.", role = "WARN" } end
        return paintSide()
    end
    local prof = row.prof or "profession"
    if D.OpenProfession(row.line) then
        local job = { id = row.recipeID, line = row.line }
        opening = job
        ns.After(SOON, function()
            if opening ~= job then return end
            notOpened(prof)
            if V.page:IsVisible() then paintSide() end
        end, "what to make open")
    else
        notOpened(prof)
    end
    paintSide()
end

-- The profession the player asked for is open and read: on to the recipe.
local function openedNow()
    local job = opening
    if not job or not Recipes.IsLive(job.line) then return end
    opening = nil
    showInProfession(job.id)
end

---------------------------------------------------------------------------
-- The picked recipe: painting
---------------------------------------------------------------------------

local function paintFoot()
    local row = shownRow
    local on = row ~= nil
    V.less.SetOff(not on or count <= 1)
    V.more.SetOff(not on or count >= MOST)
    V.amount:SetEnabled(on)
    V.amount:SetAlpha(on and 1 or 0.5)
    V.many:SetText(on and row.yield ~= 1 and "How many crafts" or "How many")
    ink(V.many, on and "LABEL" or "OFF")
    local listed = on and Shopping.OnList(row.recipeID, row.charKey) or 0
    V.add.text:SetText(listed > 0 and string.format("Add %s more (%s listed)", Kit.Count(count), Kit.Count(listed)) or "Add to shopping list")
    V.add.SetOff(not on)

    -- A message moves the line above the amount up, and what scrolls ends there.
    local foot = said and FOOT_SAID or FOOT
    V.foot:ClearAllPoints()
    V.foot:SetPoint("BOTTOMLEFT", V.side, "BOTTOMLEFT", EDGE, foot)
    V.foot:SetPoint("BOTTOMRIGHT", V.side, "BOTTOMRIGHT", -EDGE, foot)
    V.footTop = foot + 4
    V.said:SetWidth(0)
    V.said:SetText(said and said.text or "")
    ink(V.said, said and said.role or "LABEL")
    local link = said ~= nil and said.list == true
    V.toList:SetShown(link)
    if said and not link then V.said:SetWidth(INNER) end
end

local function makesWords(yield)
    if yield <= 1 then return nil end
    return "makes " .. (yield % 1 == 0 and yield or string.format("about %.1f", yield))
end

-- Without a recipe: the same places, in grey.
local function paintNoRecipe(s)
    D.SetItemIcon(V.item, nil, nil)
    V.item:SetAlpha(0.35)
    V.name:SetText("Recipe")
    ink(V.name, "OFF")
    V.line:SetText("Profession")
    ink(V.line, "OFF")
    heading(s, "Who can make it")
    pair(s, "Your characters who know it", "-", "OFF", "OFF")
    heading(s, "Materials")
    pair(s, "Each one with what you have and its price", "-", "OFF", "OFF")
    paintEarns(s, API.Colors())
end

-- Coins at a right edge can hang over by more than half the text's height (see D.Right), and
-- a scrolling frame cuts them off there. So it reaches past the lines. With a scroll bar
-- there is no room for that, and the lines end a little earlier instead.
local function setWidth(long)
    local _, high = V.many:GetFont()
    local coins = math.ceil(0.6 * (type(high) == "number" and high > 0 and high or 13))
    V.long, inner = long, long and INNER - coins or INNER
    V.scroll:SetPoint("BOTTOMRIGHT", V.side, "BOTTOMRIGHT", -EDGE + (long and 0 or D.EDGE_ROOM), V.footTop)
end

-- Whether what D.Stack drew is longer than what is seen of it.
local function isLong(pieces)
    local first, last = pieces[1], pieces[#pieces]
    local top, bottom = first and first:GetTop(), last and last:GetBottom()
    return top ~= nil and bottom ~= nil and top - bottom > (V.scroll:GetHeight() or 0) + 0.5
end

-- fill() draws the lines and returns what D.Stack's End did.
local function draw(fill)
    local was = V.long == true
    setWidth(was)
    if isLong(fill()) == was then return end
    setWidth(not was)
    if isLong(fill()) and was then   -- only the narrow way fits its scroll bar
        setWidth(true)
        fill()
    end
end

local function fillSide()
    local row, s, c = shownRow, V.stack, API.Colors()
    s:Begin()
    if not row then
        paintNoRecipe(s)
        return s:End()
    end
    D.SetItemIcon(V.item, row.icon or NO_ICON, row.quality)
    V.item:SetAlpha(1)
    V.name:SetText(row.name)
    if row.quality then V.name:SetTextColor(D.QualityColor(row.quality)) else ink(V.name, "VALUE") end
    local bits = { row.prof or "Profession" }
    bits[#bits + 1] = makesWords(row.yield)
    if row.note then bits[#bits + 1] = colored(row.note, row.noteRole) end
    V.line:SetText(table.concat(bits, SEP))
    ink(V.line, "LABEL")

    if V.hiddenRow then s:Text("The filters hide this recipe in the list.", { color = c.LABEL, size = 12 }) end
    local info = Cost.Recipe(row.charKey, row.recipeID, count)
    heading(s, "Who can make it", nil, canOpen(row) and { link = {
        text = opening and opening.id == row.recipeID and "Opening it" or "Open the recipe", onClick = openRecipe,
        tip = "Shows it in your " .. (row.prof or "profession") .. " window." } } or nil)
    for _, w in ipairs(row.who) do
        local words, role = whoState(w)
        pair(s, whoName(w), words, role)
    end
    paintMaterials(s, c, row, info)
    paintEarns(s, c, row, info)
    if row.why then s:Text(row.why, { color = c.LABEL, size = 12, gap = 8 }) end
    return s:End()
end

paintSide = function(hidden)
    if hidden ~= nil then V.hiddenRow = hidden end
    paintFoot()
    local at = V.stack:Scrolled()
    draw(fillSide)
    V.stack:ScrollTo(shownRow and at or 0)
end

local function setCount(n, typing)
    byHand = true
    count = max(1, min(MOST, floor(tonumber(n) or 1)))
    said = nil
    if not typing then V.amount:SetText(tostring(count)) end
    paintSide()
end

local function addToList()
    if not shownRow then return end
    byHand = true
    if Shopping.AddRecipe(shownRow.recipeID, shownRow.charKey, count) then
        said = { text = "Added " .. Kit.Count(count) .. ".", role = "LABEL", list = true }
        count = 1
        V.amount:SetText("1")
        V.amount:ClearFocus()
    else
        said = { text = "Nothing can be saved right now.", role = "WARN" }
    end
    paintSide()
end

---------------------------------------------------------------------------
-- The row of dropdowns, and the filters that are on
---------------------------------------------------------------------------

local function filterOn(id) return ns.Opt("make." .. id) == true end

local function anyFilter()
    for _, f in ipairs(FILTERS) do
        if filterOn(f.id) then return true end
    end
    return false
end

local function changed()
    V.table:Scroll(0)
    paint()
end

local function setFilter(id, on)
    ns.SetOpt("make." .. id, on)
    changed()
end

local function menuChars()
    local out = {}
    for i, c in ipairs(Maths.MakeChars()) do out[i] = { charKey = c.charKey, label = c.name, isMe = c.isMe } end
    return out
end

-- Makes a dropdown as wide as its text needs, but at least `least` px.
local function fit(b, least)
    b.w = nil
    b.Paint()
    if b:GetWidth() < least then
        b.w = least
        b.Paint()
    end
end

-- A character or profession that is gone (another market, data reset) counts as all.
-- -> the x behind the last dropdown
local function paintMenus()
    if char and not Kit.Known(char, Maths.MakeChars()) then char = nil end
    local lines, known = Maths.MakeLines(char), false
    for _, l in ipairs(lines) do known = known or l.line == line end
    if not known then line = nil end
    V.several = #Maths.MakeChars() > 1
    local none = #lines == 0
    fit(V.lineMenu, 130)
    fit(V.charMenu, 126)
    fit(V.filter, 78)
    V.lineMenu:SetShown(#lines ~= 1 or line ~= nil)
    V.lineMenu.SetOff(none, "There are no recipes to choose from yet.")
    V.filter.SetOff(none, "There are no recipes to choose from yet.")
    local x = EDGE
    for _, b in ipairs({ V.lineMenu, V.charMenu, V.filter }) do
        if b:IsShown() then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -Kit.TOP)
            x = x + b:GetWidth() + Kit.GAP
        end
    end
    return x
end

-- The first of these that fits in `room` px.
local function longest(texts, room)
    for _, text in ipairs(texts) do
        if wide(text, "small") <= room then return text end
    end
    return ""
end

-- state, n rows on show, all of them without a filter, how many lose money and are hidden
local function paintTop(x, state, n, all, losses, done, total)
    local tags = state ~= "none" and anyFilter()
    local right = Kit.Size(V.page) - LIST_END
    local forOne = "gold is for one item"

    V.best:SetShown(state == "ready" and sortID ~= nil)
    local room = right - x - (V.best:IsShown() and V.best:GetWidth() + 14 or 0)
    local words = {}
    if state == "wait" then
        if total > 0 then
            words = { string.format("Working out %s of %s recipes", Kit.Count(done), Kit.Count(total)),
                      string.format("%s of %s", Kit.Count(done), Kit.Count(total)) }
        end
    elseif state == "ready" then
        local text = n < all and Kit.Count(n) .. " of " .. plural(all, "recipe", "recipes") or plural(n, "recipe", "recipes")
        local order = sortID == nil and ", best first" or ""
        words = { text .. order, text }
        if not tags then table.insert(words, 1, text .. order .. ", " .. forOne) end
    end
    V.meta:SetText(longest(words, room))
    ink(V.meta, "LABEL")
    V.meta:ClearAllPoints()
    if V.best:IsShown() then
        V.meta:SetPoint("RIGHT", V.best, "LEFT", -14, 0)
    else
        V.meta:SetPoint("RIGHT", V.page, "TOPLEFT", right, -(Kit.TOP + Kit.H / 2))
    end

    x = EDGE
    for _, f in ipairs(FILTERS) do
        local tag = V.tags[f.id]
        tag:SetShown(tags and filterOn(f.id))
        if tag:IsShown() then
            tag.Put(f.tag)
            tag:ClearAllPoints()
            tag:SetPoint("TOPLEFT", V.page, "TOPLEFT", x, -TAGS_Y)
            x = x + tag:GetWidth() + Kit.GAP
        end
    end
    V.note:SetShown(tags)
    V.unit:SetShown(tags)
    if tags then
        local text = ""
        if state == "ready" then
            if losses == all - n and filterOn("losses") then
                text = losses == 0 and "no recipe loses money" or losses == 1 and "1 recipe that loses money"
                    or Kit.Count(losses) .. " recipes that lose money"
            else
                text = plural(all - n, "recipe hidden", "recipes hidden")
            end
        end
        x = x + 8
        V.note:SetText(longest({ text }, right - x))
        V.note:ClearAllPoints()
        V.note:SetPoint("LEFT", V.page, "TOPLEFT", x, -(TAGS_Y + 12))
        V.unit:SetText(longest({ forOne }, right - x - wide(text, "small") - 14))
        ink(V.note, "OFF")
        ink(V.unit, "OFF")
    end
    V.list:SetPoint("TOPLEFT", V.page, "TOPLEFT", 0, -(tags and LIST_Y_TAGS or LIST_Y))
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------

local function rowIn(rows, recipeID)
    for i, r in ipairs(rows) do
        if r.recipeID == recipeID then return r, i end
    end
    return nil
end

-- The names of this character's crafting professions, for "Open your ... window".
local function myProfessions()
    local names = {}
    for _, p in ipairs(Data.CharKey() and Recipes.Professions(Data.CharKey()) or {}) do
        if p.craftUI == true then names[#names + 1] = p.name end
    end
    return names
end

-- What stands in an empty list: what is so, and what to do.
local function emptyWords(state, done, total)
    if state == "wait" then
        return "Working out what your recipes earn",
            total > 0 and string.format("%s of %s", Kit.Count(done), Kit.Count(total)) or "One moment"
    end
    if state == "ready" then return "No recipe matches", "Take off a filter above to see more" end
    local names = myProfessions()
    if #names == 0 then
        return "No recipes yet", "Learn a profession, or log on to a character who has one"
    end
    return "No recipes yet", "Open your " .. Kit.Names(names) .. (#names > 1 and " windows" or " window") .. " once"
end

paint = function()
    if V.broken or not V.table then return end
    local x = paintMenus()
    local rows, state, done, total, losses = Maths.MakeRows({ char = char, line = line, losses = filterOn("losses"),
        now = filterOn("now"), busy = filterOn("busy"), fresh = picked }, sortID, desc)
    local all = #rows + (losses or 0)
    if filterOn("now") or filterOn("busy") then all = #(Maths.MakeRows({ char = char, line = line })) end

    local row, at = rowIn(rows, picked)
    local hidden = false
    if not row and picked and byHand then
        row = rowIn((Maths.MakeRows({ char = char })), picked) or char and rowIn((Maths.MakeRows({})), picked) or nil
        hidden = row ~= nil
    end
    -- The best row picks itself until the player picks or uses one, or when nobody knows that
    -- recipe any more.
    if not row and state ~= "wait" then
        row, at = rows[1], rows[1] and 1
        pick(row and row.recipeID, false)
    end
    if row and wantChar and not char and row.charKey ~= wantChar then
        local his = rowIn((Maths.MakeRows({ char = wantChar })), picked)
        if his then his.who, row = row.who, his end
    end
    shownRow = row

    local list = {}
    for i, r in ipairs(rows) do
        local data = rowOf[r.recipeID]
        if not data then
            data = { kind = "line" }
            rowOf[r.recipeID] = data
        end
        data.row = r
        list[i] = data
    end
    paintTop(x, state, #rows, all, losses or 0, done, total)
    measure(rows)
    V.table:SetRows(list, true)
    V.table:Pick(at)
    if goTo and row then
        if at then V.table:Scroll(max(0, (at - 3) * ROW_H)) end
        goTo = nil
    end
    V.empty:SetShown(#rows == 0)
    if #rows == 0 then
        local title, words = emptyWords(state, done, total)
        V.empty.title:SetText(title)
        V.empty.words:SetText(words)
        ink(V.empty.title, "VALUE")
        ink(V.empty.words, "LABEL")
    end
    paintSide(hidden)
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local function buildSide(page)
    local side = CreateFrame("Frame", nil, page)
    V.side = side
    side:SetWidth(SIDE_W)
    side:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, 0)
    side:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    local rule = API.Rule(side, true)
    rule:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -12)
    rule:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 0, 14)

    V.item = CreateFrame("Frame", nil, side)
    V.item:SetSize(38, 38)
    V.item:SetPoint("TOPLEFT", side, "TOPLEFT", EDGE, -11)
    D.ItemIcon(V.item, 36)
    V.item.edge:SetPoint("TOPLEFT", V.item, "TOPLEFT", 0, 0)
    V.item:EnableMouse(true)
    V.item:SetScript("OnEnter", ns.Guard(function(self) if shownRow then rowTip(self, shownRow) end end, "what to make tooltip"))
    V.item:SetScript("OnLeave", Kit.HideTip)
    V.name = newText(side, "head")
    V.name:SetPoint("LEFT", side, "TOPLEFT", EDGE + 46, -20)
    V.name:SetPoint("RIGHT", side, "TOPRIGHT", -EDGE, -20)
    V.line = newText(side, "small")
    V.line:SetPoint("LEFT", side, "TOPLEFT", EDGE + 46, -39)
    V.line:SetPoint("RIGHT", side, "TOPRIGHT", -EDGE, -39)

    V.scroll = CreateFrame("Frame", nil, side)
    V.scroll.win = page.win
    V.scroll:SetPoint("TOPLEFT", side, "TOPLEFT", EDGE, -SIDE_TOP)
    V.scroll:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE + D.EDGE_ROOM, FOOT + 4)
    V.stack = D.Stack(V.scroll, { top = 0, bottom = 0, side = 0 })

    V.foot = API.Rule(side)
    V.said = newText(side, "small")
    V.said:SetPoint("TOPLEFT", V.foot, "BOTTOMLEFT", 0, -8)
    V.toList = Kit.Link(side, "Open the shopping list", function() Window.Open("shopping") end, nil, "what to make link")
    V.toList:SetPoint("LEFT", V.said, "RIGHT", 5, 0)

    V.add = API.Button(side, "Add to shopping list", 28)
    V.add:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", EDGE, 14)
    V.add:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, 14)
    V.add:SetScript("OnClick", ns.Guard(addToList, "what to make add"))
    API.MainButton(V.add, true)
    Kit.AddTip(V.add, "Add to shopping list", "Adds the materials for this many. What you already own is subtracted.", "what to make tooltip")

    V.many = newText(side, "body")
    V.more = API.Button(side, "+", 24)
    V.more:SetWidth(26)
    V.more:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, 56)
    V.more:SetScript("OnClick", ns.Guard(function() setCount(count + 1) end, "what to make amount"))
    V.amount = API.Input(side, { numeric = true, justify = "CENTER", height = 24, maxLetters = 4,
        onChange = ns.Guard(function(text, byPlayer)
            if byPlayer then setCount(text, true) end
        end, "what to make amount") })
    V.amount:SetWidth(56)
    V.amount:SetPoint("RIGHT", V.more, "LEFT", -6, 0)
    V.amount:SetText("1")
    V.amount:HookScript("OnEditFocusLost", ns.Guard(function(self) self:SetText(tostring(count)) end, "what to make amount"))
    V.less = API.Button(side, "-", 24)
    V.less:SetWidth(26)
    V.less:SetPoint("RIGHT", V.amount, "LEFT", -6, 0)
    V.less:SetScript("OnClick", ns.Guard(function() setCount(count - 1) end, "what to make amount"))
    V.many:SetPoint("LEFT", side, "BOTTOMLEFT", EDGE, 68)
    V.many:SetPoint("RIGHT", V.less, "LEFT", -8, 0)
end

local function buildTop(page)
    V.lineMenu = Kit.Pick(page, {
        where = "what to make menu", most = 170,
        items = function()
            local out = { { key = false, text = "All professions" } }
            for i, l in ipairs(Maths.MakeLines(char)) do out[i + 1] = { key = l.line, text = l.name } end
            return out
        end,
        current = function() return line or false end,
        onPick = function(key)
            line = key or nil
            changed()
        end,
    })
    V.charMenu = Kit.CharPick(page, {
        where = "what to make menu", chars = menuChars, get = function() return char end,
        set = function(key)
            char = key
            changed()
        end,
    })
    V.charMenu.most = 150
    V.filter = Kit.Pick(page, {
        where = "what to make filter", menuW = 230,
        label = function() return "Filter" end,
        items = function()
            local out = {}
            for i, f in ipairs(FILTERS) do out[i] = { key = f.id, text = f.text } end
            return out
        end,
        checked = filterOn,
        onPick = function(id) setFilter(id, not filterOn(id)) end,
    })
    V.tags = {}
    for _, f in ipairs(FILTERS) do
        V.tags[f.id] = Kit.Tag(page, function() setFilter(f.id, false) end, f.tip, "what to make filter")
    end
    V.meta = newText(page, "small", "RIGHT")
    V.note = newText(page, "small")
    V.unit = newText(page, "small", "RIGHT")
    V.unit:SetPoint("RIGHT", page, "TOPRIGHT", -LIST_END, -(TAGS_Y + 12))
    V.best = Kit.Link(page, "Best first", function()
        sortID, desc = nil, nil
        V.table.head:SetSort(nil, false)
        changed()
    end, "Sorts by profit times how many sell a day, as at first.", "what to make sort")
    V.best:SetPoint("RIGHT", page, "TOPRIGHT", -LIST_END, -(Kit.TOP + Kit.H / 2))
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
    buildTop(page)
    V.list = CreateFrame("Frame", nil, page)   -- its top moves with the row of filters
    V.list.win = page.win
    V.list:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -LIST_Y)
    V.list:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", LIST_OVER - SIDE_W, 0)
    V.table = D.Table(V.list, {
        head = COLS, top = 0, bottom = 14, rowHeight = { line = ROW_H },
        make = { line = makeLine }, fill = { line = ns.Guard(fillLine, "what to make row") },
        onSort = ns.Guard(function(id, down)
            sortID, desc = id, down
            paint()
        end, "what to make sort"),
        onClick = ns.Guard(function(_, data)
            wantChar, goTo = nil, nil
            pick(data.row.recipeID, true)
            paint()
        end, "what to make row"),
        onEnter = ns.Guard(function(b, data) rowTip(b, data.row) end, "what to make tooltip"),
        onLeave = Kit.HideTip,
        link = function(data) return data.row.itemID and (select(2, C_Item.GetItemInfo(data.row.itemID))) or nil end,
    })
    V.empty = CreateFrame("Frame", nil, V.table.view)
    V.empty:SetSize(1, 1)
    V.empty:SetPoint("CENTER", V.table.view, "CENTER", 0, 20)
    V.empty.title = newText(V.empty, "head", "CENTER")
    V.empty.title:SetPoint("BOTTOM", V.empty, "CENTER", 0, 4)
    V.empty.words = API.Text(V.empty, "body", "CENTER")
    V.empty.words:SetWordWrap(true)
    V.empty.words:SetWidth(420)
    V.empty.words:SetPoint("TOP", V.empty, "CENTER", 0, -6)
    buildSide(page)
    ns.HookScript(page, "OnHide", function() said = nil end, "what to make hidden")
end

Window.AddPage("make", {
    build = build,
    fill = function(_, arg)
        if V.broken then return end
        if type(arg) == "table" then
            local id = tonumber(arg.recipeID)
            if id then
                pick(id, true)
                goTo, wantChar, char, line = id, arg.char, nil, nil
            elseif arg.char then
                char, line = arg.char, nil
            end
        end
        paint()
    end,
    signals = { "MakeChanged", "ShoppingChanged", "SettingsChanged" },
})

-- Which profession is open is known a moment after the window shows it.
local function professionChanged(event)
    ns.Debounce("what to make profession", event == "TRADE_SKILL_CLOSE" and 0 or 0.6, function()
        openedNow()
        if V.stack and V.page:IsVisible() then paintSide() end
    end, "what to make profession")
end
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE" }) do
    ns.On(event, professionChanged, "what to make profession")
end
