-- EmberSoul Coffers: the What to make page (GPL-3.0, see Core.lua).
--
-- Every saved recipe of every character on this market, one row each, with what one
-- item costs to make, sells for and earns. Filters, two menus and sortable headings
-- above. Right: the picked recipe with who knows it, its materials for as many as you
-- want to make, the sum for one item, and buttons for the shopping list and the
-- profession window. Opens on a recipe with Window.Open("make", { recipeID =, char = }).
-- The figures come from Maths.lua, which works them out over a few seconds the first
-- time. Saved: the three filters (make.profit, make.now, make.busy).

local ADDON, ns = ...
if ns.idle then return end

local Window = ns.Window
if not Window.AddPage then return end

local API, D, Data, Maths = ns.API, ns.D, ns.Data, ns.Maths
local Cost, Recipes, Shopping = ns.Cost, ns.Recipes, ns.Shopping

local floor, max, min = math.floor, math.max, math.min

local EDGE = 16
local SIDE_W = 316               -- the picked recipe, with the edge on its left
local TOP = 96                   -- above the table
local ROW_H, ROW_ICON = 40, 28
local CHIP_GAP = 6
local MENU_MIN, MENU_MAX = 120, 170
local FOOT = 122                 -- the amount and the buttons under the recipe
local MOST = 9999
local SEP = "  \194\183  "
local TIMES = "\195\151"
local NO_ICON = 134400           -- the game's question mark

local FILTERS = {
    { id = "profit", text = "Profitable only", tip = "Only recipes that sell for more than they cost to make." },
    { id = "now", text = "I can craft now", tip = "Only recipes a character can make right now: the materials are in their bags or bank, and it isn't on cooldown." },
    { id = "busy", text = "Sells at least 10 a day", tip = "Only items that sell about 10 a day or more." },
}

local COLS = {
    { id = "name", text = "Recipe", fill = true, sort = true },
    { id = "cost", text = "Cost", width = 78, justify = "RIGHT", sort = true, highFirst = true },
    { id = "sell", text = "Sells for", width = 78, justify = "RIGHT", sort = true, highFirst = true },
    { id = "profit", text = "Profit", width = 78, justify = "RIGHT", sort = true, highFirst = true },
    { id = "margin", text = "Margin", width = 58, justify = "RIGHT", sort = true, highFirst = true },
    { id = "perDay", text = "Per day", width = 54, justify = "RIGHT", sort = true, highFirst = true },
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
local said                       -- { text, role }: the answer to the last button
local shownRow                   -- the picked recipe's row, as last painted
local rowOf = {}                 -- recipeID -> its table row, the same one at each fill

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

local function colored(text, role)
    local c = API.Colors()[role]
    if not c then return text end
    return string.format("|cff%02x%02x%02x%s|r", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5), text)
end

local function plural(n, one, many) return n == 1 and ("1 " .. one) or (n .. " " .. many) end

-- For the narrow columns: no copper from one gold on. The tooltip has it all.
local function short(copper)
    if not copper then return "-" end
    local size = math.abs(copper)
    if size >= 10000 then
        size = floor(size / 100 + 0.5) * 100
        copper = copper < 0 and -size or size
    end
    return D.Money(copper)
end

local function profitRole(copper)
    if not copper then return "LABEL" end
    return copper > 0 and "GOOD" or copper < 0 and "BAD" or "VALUE"
end

local function leftText(seconds)
    if seconds >= 86400 then return plural(floor(seconds / 86400), "day", "days") end
    if seconds >= 3600 then return floor(seconds / 3600) .. " h" end
    return max(1, floor(seconds / 60)) .. " min"
end

local function hideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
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

local function whoName(w) return w.isMe and "You" or w.name end

-- What one of the row's characters can do with it right now, and the color for it.
local function whoState(w)
    if (w.cdLeft or 0) > 0 then return "ready in " .. leftText(w.cdLeft), "WARN" end
    if (w.canMake or 0) >= 1 then return "can make " .. w.canMake, "GOOD" end
    return w.canMake and "missing materials" or "knows it", "LABEL"
end

local function rowTip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local c = API.Colors()
    if row.itemID then
        GameTooltip:SetItemByID(row.itemID)
    else
        GameTooltip:SetText(row.name, c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
    end
    local function pair(label, value)
        GameTooltip:AddDoubleLine(label, value, c.LABEL[1], c.LABEL[2], c.LABEL[3], c.VALUE[1], c.VALUE[2], c.VALUE[3])
    end
    GameTooltip:AddLine(" ")
    if row.cost then pair("Costs to make", D.Money(row.cost)) end
    if row.sell then pair("Sells for", D.Money(row.sell)) end
    if row.profit then pair("Profit after the cut", D.Money(row.profit)) end
    for i, w in ipairs(row.who) do
        if i > 6 then
            GameTooltip:AddLine("and " .. (#row.who - 6) .. " more", c.LABEL[1], c.LABEL[2], c.LABEL[3])
            break
        end
        pair(whoName(w), (whoState(w)))
    end
    local why = row.why
    if why then GameTooltip:AddLine(why, c.WARN[1], c.WARN[2], c.WARN[3], true) end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- The table
---------------------------------------------------------------------------

local paint, paintSide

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

local function fillLine(b, data, cols)
    local row = data.row
    D.SetItemIcon(b, row.icon or NO_ICON, row.quality)
    local bits = {}
    if V.several and not char then bits[1] = knownBy(row.who) end
    if row.note then bits[#bits + 1] = colored(row.note, row.noteRole) end
    local x, w = cols.name.x + ROW_ICON + 14, cols.name.w - ROW_ICON - 14
    place(b, b.name, x, w, bits[1] and 8 or 0)
    place(b, b.sub, x, w, -8)
    b.name:SetText(row.name)
    if row.quality then b.name:SetTextColor(D.QualityColor(row.quality)) else ink(b.name, "VALUE") end
    b.sub:SetText(table.concat(bits, SEP))
    ink(b.sub, "LABEL")

    b.cost:SetText(short(row.cost))
    b.sell:SetText(short(row.sell))
    b.profit:SetText(short(row.profit))
    local pct = row.margin and row.profit and floor(row.margin * 100 + 0.5)
    b.margin:SetText(not pct and "-" or pct > 999 and ">999%" or pct .. "%")
    b.perDay:SetText(row.perDay and "~" .. row.perDay or "-")
    ink(b.cost, "LABEL")
    ink(b.sell, "LABEL")
    ink(b.profit, profitRole(row.profit))
    ink(b.margin, not pct and "LABEL" or pct >= 20 and "GOOD" or pct < 0 and "BAD" or "VALUE")
    ink(b.perDay, "LABEL")
    for _, id in ipairs(NUMBERS) do place(b, b[id], cols[id].x, cols[id].w) end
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
-- The picked recipe
---------------------------------------------------------------------------

-- A name on the left, an amount on the right.
local function makePair(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.value = newText(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", -2, 0)
    b.label = newText(b, "body")
    b.label:SetPoint("LEFT", b, "LEFT", 2, 0)
    b.label:SetPoint("RIGHT", b.value, "LEFT", -8, 0)
    return b
end

local function pair(s, label, value, role)
    local b = s:Piece("pair", makePair, 18, 3)
    b.label:SetText(label)
    ink(b.label, "LABEL")
    b.value:SetText(value)
    ink(b.value, role or "VALUE")
end

local function reagentTip(b, r)
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:SetItemByID(r.itemID)
    local c = API.Colors()
    if r.unit then
        local from = Cost.SourceLabel(r.source)
        GameTooltip:AddDoubleLine("Price each" .. (from and SEP .. from or ""), D.Money(r.unit),
            c.LABEL[1], c.LABEL[2], c.LABEL[3], c.VALUE[1], c.VALUE[2], c.VALUE[3])
    else
        GameTooltip:AddLine("No price yet.", c.WARN[1], c.WARN[2], c.WARN[3])
    end
    if #r.ids > 1 then
        GameTooltip:AddLine("The cheapest of " .. #r.ids .. " items that work here.", c.LABEL[1], c.LABEL[2], c.LABEL[3], true)
    end
    GameTooltip:Show()
end

-- What is still to get for `count`, in words.
local function missingWords(row, info)
    local missing = Cost.Missing(row.charKey, row.recipeID, count)
    local n = #missing.rows
    if n > 0 then
        local unpriced = false
        for _, r in ipairs(missing.rows) do unpriced = unpriced or r.cost == nil end
        local text = plural(n, "material", "materials") .. " missing"
        if missing.total > 0 then text = text .. ", " .. (unpriced and "over " or "about ") .. D.Money(missing.total) end
        return text .. ".", "WARN"
    end
    local who = row.who[1]
    for _, w in ipairs(row.who) do
        if w.charKey == row.charKey then who = w end
    end
    for _, r in ipairs(info and info.reagents or {}) do
        if (r.have or 0) < r.need then return "You have all the materials, but some are on another character.", "TEXT" end
    end
    if not who or who.isMe then return "You have everything for this.", "GOOD" end
    return who.name .. " has everything for this.", "GOOD"
end

local function paintMaterials(s, c, row, info)
    local reagents = info and info.reagents or {}
    s:Section(count == 1 and "Materials" or "Materials for " .. count, { value = info and info.cost and D.Money(info.cost * count) or nil })
    for i, r in ipairs(reagents) do
        local name, icon, quality = Shopping.ItemInfo(r.itemID)
        local have, all = r.have or 0, 0
        for _, id in ipairs(r.ids) do all = all + Cost.HaveAll(id) end
        s:Line({ icon = icon or NO_ICON, text = name, color = quality and { D.QualityColor(quality) } or c.VALUE,
                 value = TIMES .. r.need, valueColor = have >= r.need and c.GOOD or c.VALUE,
                 sub = (ns.IsMe(row.charKey) and "have " or "has ") .. have .. (all > have and SEP .. (all - have) .. " elsewhere" or ""), subValue = r.unit and D.Money(r.unit * r.need) or "no price",
                 subValueColor = r.unit and c.LABEL or c.WARN, id = row.recipeID .. ":" .. i,
                 tooltip = function(b) reagentTip(b, r) end })
    end
    if #reagents == 0 then
        s:Text("Its materials aren't saved yet. Open the profession window once.", { color = c.LABEL, size = 12 })
        return
    end
    local words, role = missingWords(row, info)
    s:Text(words, { color = c[role], size = 12, gap = 8 })
end

local function paintSum(s, c, row, info)
    s:Section(row.enchant and "For one enchant" or "For one item")
    local why = row.why
    if row.cost then pair(s, "Materials", D.Money(row.cost)) end
    if row.sell then pair(s, "Sells for", D.Money(row.sell)) end
    if row.profit then
        pair(s, "Auction house cut", D.Money(-row.cut))
        pair(s, "Profit", D.Money(row.profit, { sign = true }), profitRole(row.profit))
        if row.perDay then pair(s, "Sales per day", "~" .. row.perDay) end
        if (count > 1 or row.yield > 1) and info and info.profit then
            local made = row.yield * count
            pair(s, "Profit for " .. (made % 1 == 0 and made or "about " .. floor(made + 0.5)),
                D.Money(floor(info.profit * count + 0.5), { sign = true }), profitRole(info.profit))
        end
    end
    if why then s:Text(why, { color = c.LABEL, size = 12, gap = 8 }) end
end

-- Why "Open the recipe" is off right now | nil.
local function whyNotOpen()
    if not shownRow then return "Pick a recipe first." end
    if not Recipes.Recipe(Data.CharKey(), shownRow.recipeID) then
        local who = shownRow.who[1]
        return (who and who.name or "Another character") .. " knows this recipe. This character doesn't."
    end
    if not Recipes.IsLive(shownRow.line) then
        return "Open your " .. (shownRow.prof or "profession") .. " window first."
    end
    return nil
end

local function openRecipe()
    if whyNotOpen() then return end
    byHand = true
    if API.SelectCraftRecipe(shownRow.recipeID) then
        said = nil
    elseif not pcall(C_TradeSkillUI.OpenRecipe, shownRow.recipeID) then   -- the game's own profession window
        said = { text = "The recipe didn't open.", role = "WARN" }
    end
    paintSide()
end

local function paintFoot()
    local row = shownRow
    V.less.SetOff(not row or count <= 1)
    V.more.SetOff(not row or count >= MOST)
    ink(V.many, "LABEL")
    local on = row and Shopping.OnList(row.recipeID, row.charKey) or 0
    V.add.text:SetText(on > 0 and string.format("Add %d more (%d listed)", count, on) or "Add to shopping list")
    V.add.SetOff(not row)
    V.open.SetOff(whyNotOpen() ~= nil)
end

local function makesWords(yield)
    if yield <= 1 then return nil end
    return "makes " .. (yield % 1 == 0 and yield or string.format("about %.1f", yield))
end

paintSide = function(hidden)
    local row, s, c = shownRow, V.stack, API.Colors()
    V.item:SetShown(row ~= nil)
    V.name:SetShown(row ~= nil)
    V.line:SetShown(row ~= nil)
    if hidden ~= nil then V.hiddenRow = hidden end
    local at = s:Scrolled()
    s:Begin()
    if not row then
        s:Text(picked and "One moment, its figures are being worked out." or "Pick a recipe to see what it takes and what it earns.",
            { color = c.LABEL })
        s:End()
        return paintFoot()
    end
    D.SetItemIcon(V.item, row.icon or NO_ICON, row.quality)
    V.name:SetText(row.name)
    if row.quality then V.name:SetTextColor(D.QualityColor(row.quality)) else ink(V.name, "VALUE") end
    local bits = { row.prof or "Profession" }
    bits[#bits + 1] = makesWords(row.yield)
    if row.note then bits[#bits + 1] = colored(row.note, row.noteRole) end
    V.line:SetText(table.concat(bits, SEP))
    ink(V.line, "LABEL")

    if said then s:Text(said.text, { color = c[said.role] or c.LABEL, size = 12 }) end
    if V.hiddenRow then s:Text("The filters hide this recipe in the list.", { color = c.LABEL, size = 12 }) end
    local info = Cost.Recipe(row.charKey, row.recipeID, count)
    s:Section("Who can make it")
    for _, w in ipairs(row.who) do
        local words, role = whoState(w)
        pair(s, whoName(w), words, role)
    end
    paintMaterials(s, c, row, info)
    paintSum(s, c, row, info)
    s:End()
    s:ScrollTo(at)
    paintFoot()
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
    byHand, said = true, nil
    if not Shopping.AddRecipe(shownRow.recipeID, shownRow.charKey, count) then
        said = { text = "Nothing can be saved right now.", role = "WARN" }
    end
    paintSide()
end

---------------------------------------------------------------------------
-- The two menus
---------------------------------------------------------------------------

local function setLabel(b, text)
    b.words:SetText(text)
    b:SetWidth(max(MENU_MIN, min(MENU_MAX, math.ceil(b.words:GetUnboundedStringWidth()) + 38)))
end

-- A character or profession that is gone (another market, data reset) counts as all.
local function paintMenus()
    local chars, charName = Maths.MakeChars(), nil
    for _, c in ipairs(chars) do
        if c.charKey == char then charName = c.isMe and c.name .. " (you)" or c.name end
    end
    if not charName then char = nil end
    local lines, lineName = Maths.MakeLines(char), nil
    for _, l in ipairs(lines) do
        if l.line == line then lineName = l.name end
    end
    if not lineName then line = nil end
    V.several = #chars > 1
    V.charMenu:SetShown(#chars > 1)
    V.lineMenu:SetShown(#lines > 1 or line ~= nil)
    setLabel(V.charMenu, charName or "All characters")
    setLabel(V.lineMenu, lineName or "All professions")
    V.lineMenu:ClearAllPoints()
    if #chars > 1 then
        V.lineMenu:SetPoint("RIGHT", V.charMenu, "LEFT", -CHIP_GAP, 0)
    else
        V.lineMenu:SetPoint("TOPRIGHT", V.page, "TOPRIGHT", -SIDE_W - EDGE, -14)
    end
    ink(V.charMenu.words, "TEXT")
    ink(V.lineMenu.words, "TEXT")
end

local function openCharMenu(owner)
    local keys, words = { "all" }, { all = "All characters" }
    for _, c in ipairs(Maths.MakeChars()) do
        keys[#keys + 1] = c.charKey
        words[c.charKey] = c.isMe and c.name .. " (you)" or c.name
    end
    API.Menu(owner, keys, words, char or "all", ns.Guard(function(key)
        char = key ~= "all" and key or nil
        V.table:Scroll(0)
        paint()
    end, "what to make menu"), 160)
end

local function openLineMenu(owner)
    local keys, words = { "all" }, { all = "All professions" }
    for _, l in ipairs(Maths.MakeLines(char)) do
        keys[#keys + 1] = l.line
        words[l.line] = l.name
    end
    API.Menu(owner, keys, words, line or "all", ns.Guard(function(key)
        line = key ~= "all" and key or nil
        V.table:Scroll(0)
        paint()
    end, "what to make menu"), 160)
end

local function menuButton(page, open)
    local b = API.Button(page, "", 24)
    b.words = newText(b, "small")
    b.words:SetPoint("LEFT", b, "LEFT", 12, 0)
    b.words:SetPoint("RIGHT", b, "RIGHT", -24, 0)
    local arrow = API.Icon(b, "ui-chevron.png", 10)
    arrow:SetPoint("RIGHT", b, "RIGHT", -9, 0)
    b:SetScript("OnClick", ns.Guard(open, "what to make menu"))
    return b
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

local function emptyWords(state, done, total)
    if state == "wait" then
        return total > 0 and string.format("Working out what your recipes earn: %d of %d.", done, total) or "One moment."
    end
    if state == "none" then
        return "No saved recipes yet. Open a profession window once and its recipes show here. Your other characters' recipes are saved when they do the same."
    end
    return "No recipe matches. Turn off a filter above to see more."
end

local function paintTop(state, n, done, total)
    ink(V.title, "TITLE")
    local text
    if state == "wait" then
        text = total > 0 and string.format("Working out %d of %d recipes", done, total) or ""
    elseif state == "none" then
        text = ""
    else
        text = plural(n, "recipe", "recipes") .. SEP .. "gold is for one item"
    end
    V.meta:SetText(text)
    ink(V.meta, "LABEL")
    for _, f in ipairs(FILTERS) do
        V.chips[f.id].FitWidth()   -- the player's text size can change
        V.chips[f.id].SetOn(ns.Opt("make." .. f.id) == true)
    end
    V.best.SetLabel("Best first")
    V.best:SetShown(sortID ~= nil)
end

paint = function()
    if V.broken or not V.table then return end
    paintMenus()
    local opts = { char = char, line = line, profit = ns.Opt("make.profit") == true, now = ns.Opt("make.now") == true,
                   busy = ns.Opt("make.busy") == true, fresh = picked }
    local rows, state, done, total = Maths.MakeRows(opts, sortID, desc)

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

    local list, most = {}, { cost = 0, sell = 0, profit = 0 }
    for i, r in ipairs(rows) do
        for id, n in pairs(most) do most[id] = max(n, math.abs(r[id] or 0)) end
        local data = rowOf[r.recipeID]
        if not data then
            data = { kind = "line" }
            rowOf[r.recipeID] = data
        end
        data.row = r
        list[i] = data
    end
    for _, col in ipairs(COLS) do
        if most[col.id] then
            col.min = D.MoneyWide(V.page, most[col.id], function(copper) return short(col.id == "profit" and -copper or copper) end)
        end
    end
    V.table:SetRows(list, true)
    V.table:Pick(at)
    if goTo and row then
        if at then V.table:Scroll(max(0, (at - 3) * ROW_H)) end
        goTo = nil
    end
    V.empty:SetShown(#rows == 0)
    V.empty:SetText(#rows == 0 and emptyWords(state, done, total) or "")
    ink(V.empty, "LABEL")
    paintTop(state, #rows, done, total)
    paintSide(hidden)
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local function buildSide(page)
    local side = CreateFrame("Frame", nil, page)
    side:SetWidth(SIDE_W)
    side:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, 0)
    side:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    local rule = API.Rule(side, true)
    rule:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -14)
    rule:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 0, 12)

    V.item = CreateFrame("Frame", nil, side)
    V.item:SetSize(38, 38)
    V.item:SetPoint("TOPLEFT", side, "TOPLEFT", EDGE, -14)
    D.ItemIcon(V.item, 36)
    V.item.edge:SetPoint("TOPLEFT", V.item, "TOPLEFT", 0, 0)
    V.item:EnableMouse(true)
    V.item:SetScript("OnEnter", ns.Guard(function(self) if shownRow then rowTip(self, shownRow) end end, "what to make tooltip"))
    V.item:SetScript("OnLeave", hideTip)
    V.name = newText(side, "head")
    V.name:SetPoint("TOPLEFT", V.item, "TOPRIGHT", 10, -2)
    V.name:SetPoint("RIGHT", side, "RIGHT", -EDGE, 0)
    V.line = newText(side, "small")
    V.line:SetPoint("BOTTOMLEFT", V.item, "BOTTOMRIGHT", 10, 2)
    V.line:SetPoint("RIGHT", side, "RIGHT", -EDGE, 0)
    V.stack = D.Stack(side, { top = 62, bottom = FOOT, side = EDGE })

    local line2 = API.Rule(side)
    line2:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", EDGE, FOOT - 8)
    line2:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, FOOT - 8)

    V.open = API.Button(side, "Open the recipe", 26)
    V.open:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", EDGE, 12)
    V.open:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, 12)
    V.open:SetMotionScriptsWhileDisabled(true)   -- the tooltip says why it is off
    V.open:SetScript("OnClick", ns.Guard(openRecipe, "what to make open"))
    addTip(V.open, function() return "Open the recipe", "Shows it in your profession window.", whyNotOpen() end, "what to make tooltip")

    V.add = API.Button(side, "Add to shopping list", 26)
    V.add:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", EDGE, 44)
    V.add:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, 44)
    V.add:SetScript("OnClick", ns.Guard(addToList, "what to make add"))
    addTip(V.add, function()
        return "Add to shopping list", "Adds the materials for this many. What you already own is subtracted."
    end, "what to make tooltip")

    V.many = newText(side, "body")
    V.more = API.Button(side, "+", 24)
    V.more:SetWidth(26)
    V.more:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -EDGE, 80)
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
    V.many:SetPoint("LEFT", side, "BOTTOMLEFT", EDGE, 92)
    V.many:SetPoint("RIGHT", V.less, "LEFT", -8, 0)
    V.many:SetText("How many crafts")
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
    V.charMenu = menuButton(page, openCharMenu)
    V.charMenu:SetPoint("TOPRIGHT", page, "TOPRIGHT", -SIDE_W - EDGE, -14)
    V.lineMenu = menuButton(page, openLineMenu)
    V.title = newText(page, "head")
    V.title:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -14)
    V.title:SetText("What to make")
    V.meta = newText(page, "small")
    V.meta:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -38)
    V.meta:SetWidth(270)

    V.chips = {}
    local before
    for _, f in ipairs(FILTERS) do
        local chip = API.Chip(page, f.text)
        if before then
            chip:SetPoint("LEFT", before, "RIGHT", CHIP_GAP, 0)
        else
            chip:SetPoint("TOPLEFT", page, "TOPLEFT", EDGE, -62)
        end
        before = chip
        chip:SetScript("OnClick", ns.Guard(function()
            ns.SetOpt("make." .. f.id, ns.Opt("make." .. f.id) ~= true)
            V.table:Scroll(0)
            paint()
        end, "what to make filter"))
        addTip(chip, function() return f.text, f.tip end, "what to make tooltip")
        V.chips[f.id] = chip
    end
    V.best = API.Link(page)
    V.best.SetLabel("Best first")
    V.best:SetPoint("TOPRIGHT", page, "TOPRIGHT", -SIDE_W - EDGE, -64)
    V.best:SetScript("OnClick", ns.Guard(function()
        sortID, desc = nil, nil
        V.table.head:SetSort(nil, false)
        V.table:Scroll(0)
        paint()
    end, "what to make sort"))
    addTip(V.best, function()
        return "Best first", "Sorts by profit times sales per day. This is the default order."
    end, "what to make tooltip")

    V.table = D.Table(page, {
        head = COLS, top = TOP, bottom = 12, right = SIDE_W, rowHeight = { line = ROW_H },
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
        onEnter = function(b, data) rowTip(b, data.row) end,
        onLeave = hideTip,
        link = function(data) return data.row.itemID and (select(2, C_Item.GetItemInfo(data.row.itemID))) or nil end,
    })
    V.empty = API.Text(V.table.view, "body", "CENTER")
    V.empty:SetWordWrap(true)
    V.empty:SetPoint("CENTER", V.table.view, "CENTER", 0, 0)
    V.empty:SetWidth(420)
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
        if V.open and V.page:IsVisible() then paintFoot() end
    end, "what to make profession")
end
for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE" }) do
    ns.On(event, professionChanged, "what to make profession")
end
