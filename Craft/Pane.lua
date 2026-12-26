-- EmberSoul Coffers: the panel on DaylightUI's profession window (GPL-3.0, see Core.lua).
--
-- Docked to the window's right edge through DaylightUI's promised AttachCraftPane.
-- Top: the picked recipe, how many to make, and Add to shopping list. Below, in
-- one scrolling column: what those need (need, have, missing, price), then the whole
-- shopping list: its recipes with who makes them and where the materials are, the items,
-- what a vendor sells, and a link to clear it. The button in the corner folds it to a
-- thin strip; that is remembered (pane.folded). An error in here turns off this panel only.
--
--   ns.Pane.Refresh()   paints again if the panel shows

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Shopping, ShopTab = ns.API, ns.D, ns.Data, ns.Shopping, ns.ShopTab
local Kit, Pane = ns.Kit, ns.Pane
local part = ns.Part("craft.pane", "The shopping panel")

local WIDTH, FOLDED, HIDDEN = 240, 34, 1
local EDGE = 14
local INNER = WIDTH - 2 * EDGE
local inner = INNER               -- the same right now: a little less beside a scroll bar
local TOP = 128                   -- the fixed pieces above the column
local FOOT = 12
local BAR_ROOM = 0                -- how far the column reaches past its lines with a scroll bar
local MOST = 9999
local X_ROOM = 22                 -- an x at a line's right edge, with the gap before it
local TIMES = "\195\151"

local pane                        -- DaylightUI's frame, nil until the panel is wanted
local V = {}                      -- our pieces on it
local recipeID                    -- the picked recipe
local count = 1
local said                        -- { text, role }: the last answer, until something changes

local function wanted() return ns.Opt("pane.on") ~= false and not part.off end
local function folded() return ns.Opt("pane.folded") == true end

local ink, newText = Kit.Ink, Kit.Text
local function money(copper, color) return D.Money(copper, { pad = true, color = color }) end

local paint

local function say(text, role)
    said = text and { text = text, role = role or "LABEL" } or nil
    paint()
end

---------------------------------------------------------------------------
-- One line of the column: icon, name, words under it, two values and an x
---------------------------------------------------------------------------

local function piece(s, kind, make, h, gap)
    local b = s:Piece(kind, make, h, gap)
    b:SetWidth(inner)
    return b
end

local function heading(s, text, copper, unpriced, gap)
    piece(s, "heading", Kit.Section, 22, gap or 8).Put(text, copper > 0 and money(copper) .. (unpriced and " +" or "") or nil)
end

-- A recipe of the list: who makes it, where its materials are and what is still to buy.
local function recipeTip(owner, e)
    local lines = {}
    if e.who then lines[1] = { "Made by", e.who } end
    if e.words then lines[#lines + 1] = e.words:sub(1, 1):upper() .. e.words:sub(2) .. "." end
    if e.cost and e.cost > 0 then lines[#lines + 1] = { "Still to buy", money(e.cost) } end
    if e.loses and e.sell then lines[#lines + 1] = { "Loss at these prices", money(-e.sell.profit) } end
    lines[#lines + 1] = "Right-click to change the number."
    Kit.Tip(owner, e.name, lines, "ANCHOR_RIGHT")
end

local function makeLine(parent)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetAllPoints(b)
    b.lit:SetColorTexture(1, 1, 1, 0.06)
    b.lit:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.value = newText(b, "body", "RIGHT")
    b.cost = newText(b, "small", "RIGHT")
    b.name = newText(b, "body")
    b.sub = newText(b, "small")
    b.x = Kit.Cross(b, part.Guard(function()
        if b.spec and b.spec.remove then b.spec.remove() end
    end, "panel remove"), function() return b.spec and b.spec.removeTip end, "panel remove")
    b.x:SetPoint("RIGHT", b, "RIGHT", 4, 0)
    b:SetScript("OnEnter", part.Guard(function(self)
        self.lit:Show()
        local spec = self.spec or {}
        if spec.recipe then return recipeTip(self, spec.recipe) end
        if not spec.item then return end
        ShopTab.ItemTip(self, spec.item, "ANCHOR_RIGHT")
    end, "panel tooltip"))
    b:SetScript("OnLeave", function(self)
        self.lit:Hide()
        Kit.HideTip(self)
    end)
    b:SetScript("OnClick", part.Guard(function(self, button)
        local spec = self.spec
        local fn = spec and (button == "RightButton" and spec.menu or spec.click)
        if fn then fn(self) end
    end, "panel click"))
    return b
end

-- spec: icon, name, quality, sub, subRole, value, valueRole, cost, item or recipe (for the
-- tooltip), click(b), menu(b), remove(), removeTip. big: the lines of the picked recipe.
local function addLine(s, spec, gap)
    local _, high = V.many:GetFont()
    high = type(high) == "number" and high > 0 and high or 13
    -- the two rows of words need more room at a large text size
    local h = math.max(spec.big and 34 or 30, math.ceil(2.2 * high))
    local b = piece(s, "coffersline", makeLine, h, gap or spec.big and 4 or 1)
    if spec.remove then b:SetWidth(INNER) end   -- no coins at its edge, the x is there
    b.spec = spec
    b.lit:SetShown(b:IsMouseOver() == true)
    b.icon:SetTexture(spec.icon or 134400)
    local size = spec.big and 28 or 24
    b.icon:SetSize(size, size)
    local left, right, up = size + 8, spec.remove and -X_ROOM or 0, math.floor(high * 0.55)
    b.value:ClearAllPoints()
    b.value:SetPoint("RIGHT", b, "RIGHT", right, up)
    b.cost:ClearAllPoints()
    b.cost:SetPoint("RIGHT", b, "RIGHT", right, -up)
    b.name:ClearAllPoints()
    b.name:SetPoint("LEFT", b, "LEFT", left, up)
    b.name:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
    b.sub:ClearAllPoints()
    b.sub:SetPoint("LEFT", b, "LEFT", left, -up)
    b.sub:SetPoint("RIGHT", b.cost, "LEFT", -6, 0)
    b.x:SetShown(spec.remove ~= nil)
    b.name:SetText(spec.name)
    if spec.quality then b.name:SetTextColor(D.QualityColor(spec.quality)) else ink(b.name, "VALUE") end
    b.sub:SetText(spec.sub or "")
    ink(b.sub, spec.subRole or "LABEL")
    b.value:SetText(spec.value or "")
    ink(b.value, spec.valueRole or "VALUE")
    b.cost:SetText(spec.cost or "")
    ink(b.cost, "LABEL")
end

-- A thin line between the recipes and the items.
local function makeRule(parent)
    local b = CreateFrame("Frame", nil, parent)
    local line = API.Rule(b)
    line:SetPoint("LEFT", b, "LEFT", 0, 0)
    line:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    return b
end

local function makeClear(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.link = Kit.Link(b, "Clear list", part.Guard(function(self) ShopTab.Clear(self, say) end, "panel clear"), nil, "panel clear")
    b.link:SetPoint("LEFT", b, "LEFT", 0, 0)
    return b
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------

local function clickItem(row)
    if row.vendor then return say("A vendor sells this.") end
    local closed = Shopping.WhyClosed()
    if closed then return say(closed) end
    local ok, why = Shopping.BuyItem(row.itemID)
    say(not ok and why or nil, "WARN")
end

-- Shows a listed recipe in the window, or says where it is.
local function clickRecipe(e)
    if API.SelectCraftRecipe(e.recipeID) then return end
    local chars = Data.db and Data.db.chars or {}
    local find = ns.Recipes.Recipe
    local known, line
    if type(find) == "function" then known, line = find(Data.CharKey(), e.recipeID) end
    if known then
        local me = chars[Data.CharKey()]
        local prof = me and type(me.prof) == "table" and me.prof[line]
        local name = type(prof) == "table" and type(prof.name) == "string" and prof.name
        return say(name and string.format("%s is in your %s list. Open that first.", e.name, name)
            or "Open that recipe's profession first.", "WARN")
    end
    local other = e.charKey ~= Data.CharKey() and chars[e.charKey]
    if type(other) == "table" and type(other.name) == "string" then
        return say(string.format("%s knows this recipe. This character doesn't.", other.name), "WARN")
    end
    say("Open that recipe's profession first.", "WARN")
end

local function paintMaterials(s, c)
    if not recipeID then
        s:Text("Pick a recipe to see what it needs.", { color = c.LABEL, size = 12 })
        return
    end
    local rows, info = Shopping.Materials(recipeID, nil, count)
    if not rows then
        s:Text("This recipe's materials can't be read yet. Pick it again in a moment.", { color = c.WARN, size = 12 })
        return
    end
    local total, unpriced = 0, false
    for _, r in ipairs(rows) do
        if r.cost then total = total + r.cost elseif r.missing > 0 then unpriced = true end
    end
    heading(s, "Materials", total, unpriced)
    for i, r in ipairs(rows) do
        local need = r.missing > 0
        local sub = string.format("have %s of %s%s", Kit.Count(r.have), Kit.Count(r.need), r.vendor and ", vendor" or "")
        local cost = need and money(r.cost) or r.unit and money(r.unit, false) or ""
        if not need and r.unit and Kit.Wide(sub, "small") + Kit.Wide(cost .. " each", "small") + 6 <= inner - 36 then
            cost = cost .. " each"          -- the tooltip says it too
        end
        addLine(s, {
            big = true, icon = r.icon, name = r.name, quality = r.quality, item = r, sub = sub, cost = cost,
            value = need and Kit.Count(r.missing) .. " to get" or "ok", valueRole = need and "WARN" or "GOOD",
        }, i == 1 and 6 or nil)
    end
    if info and info.unpriceable then
        s:Text("It also takes something that isn't an item.", { color = c.LABEL, size = 12 })
    end
end

local STATE_ROLE = { unread = "WARN", removed = "WARN", carried = "GOOD" }

-- "Bankof, rest in the bank"
local function madeBy(e)
    if not e.words then return e.who or "" end
    local words = e.words:gsub("^the rest is ", "rest ")
    return e.who and e.who .. ", " .. words or words
end

local function paintList(s, c)
    local list, recipes = Shopping.GetList(), Shopping.Recipes()
    local copper, _, unpriced = Shopping.Total()
    heading(s, "Shopping list", copper, unpriced > 0, 14)
    if #list == 0 and #recipes == 0 then
        s:Text("Nothing on it yet.", { color = c.LABEL, size = 12 })
        return
    end
    for i, e in ipairs(recipes) do
        addLine(s, {
            icon = e.icon, name = e.name, recipe = e, sub = madeBy(e), subRole = STATE_ROLE[e.state], value = TIMES .. e.count,
            removeTip = "Take it off the list",
            click = function() clickRecipe(e) end,
            menu = function(b) ShopTab.RecipeMenu(b, e) end,
            remove = function()
                local _, index = Shopping.OnList(e.recipeID, e.charKey)
                if index then Shopping.RemoveRecipe(index) end
            end,
        }, i == 1 and 6 or nil)
    end
    if #list > 0 and #recipes > 0 and not list[1].vendor then piece(s, "rule", makeRule, 7, 0) end
    local sold, unsold = 0, false        -- at a vendor
    for _, r in ipairs(list) do
        if r.vendor then
            if r.cost then sold = sold + r.cost else unsold = true end
        end
    end
    local vendor = false
    for i, r in ipairs(list) do
        local gap = i == 1 and #recipes == 0 and 6 or nil
        if r.vendor and not vendor then
            vendor, gap = true, 6
            heading(s, "From a vendor", sold, unsold)
        end
        local sub = r.none and "nobody is selling it" or r.coming > 0 and (r.coming .. " in the mail")
            or r.recipes[1] and string.format("have %s of %s", Kit.Count(r.have), Kit.Count(r.need)) or "added by hand"
        addLine(s, {
            icon = r.icon, name = r.name, quality = r.quality, item = r, sub = sub, subRole = r.none and "WARN" or "LABEL",
            value = Kit.Count(r.missing), cost = money(r.cost),
            removeTip = r.recipes[2] and { "Take it off the list", "For every recipe that needs it." } or "Take it off the list",
            click = function() clickItem(r) end,
            menu = function(b) ShopTab.ItemMenu(b, r, say) end,
            remove = function() Shopping.Remove(r.itemID) end,
        }, gap)
    end
    piece(s, "clear", makeClear, 20, 10).link.Put("Clear list")
end

local function paintTop()
    local name = "Pick a recipe"
    if recipeID then
        local _, info = Shopping.Materials(recipeID, nil, 1)
        name = info and info.name or name
    end
    V.title:SetText(name)
    ink(V.title, "TITLE")
    ink(V.many, "LABEL")
    local listed = recipeID and Shopping.OnList(recipeID) or 0
    V.add.text:SetText(listed > 0 and string.format("Add %s more (%s listed)", Kit.Count(count), Kit.Count(listed)) or "Add to shopping list")
    V.add.SetOff(recipeID == nil)
    V.less.SetOff(count <= 1)
end

-- Coins at a right edge can hang over by more than half the text's height (see D.Right), and
-- a scrolling frame cuts them off there. So it reaches past the lines. With a scroll bar
-- there is no room for that, and the lines end a little earlier instead.
local function setWidth(long)
    local _, high = V.many:GetFont()
    local coins = math.ceil(0.6 * (type(high) == "number" and high > 0 and high or 13))
    V.long, inner = long, long and INNER + BAR_ROOM - coins or INNER
    V.scroll:SetPoint("BOTTOMRIGHT", V.body, "BOTTOMRIGHT", -EDGE + (long and BAR_ROOM or D.EDGE_ROOM), FOOT)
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

local function fillColumn()
    local s, c = V.stack, API.Colors()
    s:Begin()
    if said then s:Text(said.text, { color = c[said.role] or c.LABEL, size = 12 }) end
    paintMaterials(s, c)
    paintList(s, c)
    return s:End()
end

paint = part.Guard(function()
    if not V.stack or folded() or not pane:IsVisible() then return end
    paintTop()
    local at = V.stack:Scrolled()
    draw(fillColumn)
    V.stack:ScrollTo(at)
end, "painting")

-- Once the window has given the panel its size.
local function paintSoon()
    ns.After(0, paint, "shopping panel paint")
end

function Pane.Refresh() paint() end

---------------------------------------------------------------------------
-- The amount
---------------------------------------------------------------------------

local function setCount(n, typing)
    n = tonumber(n) or 1
    count = math.max(1, math.min(MOST, math.floor(n)))
    said = nil
    if not typing then V.amount:SetText(tostring(count)) end
    paint()
end

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------

local function build()
    local body = CreateFrame("Frame", nil, pane)
    body:SetAllPoints(pane)
    V.body = body

    V.fold = API.Button(pane, "", 24)
    V.fold:SetWidth(24)
    V.fold:SetFrameLevel(body:GetFrameLevel() + 10)
    V.fold:SetScript("OnClick", part.Guard(function() ns.SetOpt("pane.folded", not folded()) end, "folding"))
    Kit.AddTip(V.fold, function() return folded() and "Show the shopping panel" or "Fold the shopping panel" end, nil, "panel tooltip")

    V.title = newText(body, "head")
    V.title:SetPoint("LEFT", body, "TOPLEFT", EDGE, -22)
    V.title:SetWidth(INNER - 32)

    V.many = newText(body, "body")
    V.many:SetPoint("LEFT", body, "TOPLEFT", EDGE, -62)
    V.many:SetText("How many")
    local more = API.Button(body, "+", 24)
    more:SetWidth(26)
    more:SetPoint("TOPRIGHT", body, "TOPRIGHT", -EDGE, -50)
    more:SetScript("OnClick", part.Guard(function() setCount(count + 1) end, "amount"))
    V.amount = API.Input(body, { numeric = true, justify = "CENTER", height = 24, maxLetters = 4,
        onChange = part.Guard(function(text, byPlayer)
            if byPlayer then setCount(text, true) end
        end, "amount") })
    V.amount:SetWidth(52)
    V.amount:SetPoint("RIGHT", more, "LEFT", -6, 0)
    V.amount:SetText("1")
    V.amount:HookScript("OnEditFocusLost", part.Guard(function(self) self:SetText(tostring(count)) end, "amount"))
    V.less = API.Button(body, "-", 24)
    V.less:SetWidth(26)
    V.less:SetPoint("RIGHT", V.amount, "LEFT", -6, 0)
    V.less:SetScript("OnClick", part.Guard(function() setCount(count - 1) end, "amount"))

    V.add = API.Button(body, "Add to shopping list", 28)
    V.add:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -86)
    V.add:SetPoint("TOPRIGHT", body, "TOPRIGHT", -EDGE, -86)
    API.MainButton(V.add, true)
    V.add:SetScript("OnClick", part.Guard(function()
        if not recipeID then return end
        said = nil
        if not Shopping.AddRecipe(recipeID, nil, count) then say("Nothing can be saved right now.", "WARN") end
    end, "add to list"))

    V.scroll = CreateFrame("Frame", nil, body)
    V.scroll:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -TOP)
    V.scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -EDGE + D.EDGE_ROOM, FOOT)
    V.stack = D.Stack(V.scroll, { top = 0, bottom = 0, side = 0 })

    pane:HookScript("OnShow", part.Guard(function()
        -- DaylightUI shows every docked panel again when it lays them out
        if not wanted() then return pane:Hide() end
        paintSoon()
    end, "showing"))
end

-- Its width, or gone: a hidden panel still keeps its place in the row, so it is
-- made one pixel wide as well.
local function layout()
    if not pane then return end
    if not wanted() then
        D.CraftPane(HIDDEN)
        pane:Hide()
        return
    end
    local small = folded()
    V.body:SetShown(not small)
    V.fold.text:SetText(small and "<" or ">")
    V.fold:ClearAllPoints()
    if small then
        V.fold:SetPoint("TOP", pane, "TOP", 0, -12)
    else
        V.fold:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -EDGE, -10)
    end
    D.CraftPane(small and FOLDED or WIDTH)
    paintSoon()
end

local function start()
    if not wanted() then return end
    if not pane then
        if not D.Has("craft") then return part:Disable("this DaylightUI has no place for it on the profession window") end
        if not D.Has("stack") then return part:Disable("this DaylightUI has no Win.Parts.Stack") end
        pane = D.CraftPane(WIDTH)
        if not pane then return part:Disable("DaylightUI gave it no place on the profession window") end
        build()
    end
    layout()
end

part:OnOff(function()
    if pane then layout() end
end)

ns.On("PLAYER_LOGIN", part.Guard(start, "making it"), "shopping panel")

ns.Listen("SettingsChanged", part.Guard(function(path)
    if type(path) ~= "string" or path == "pane.on" or path == "pane.folded" or path == "pane" then
        if pane then layout() else start() end
    end
end, "settings"), "shopping panel settings")

ns.me.On("CraftRecipeSelected", part.Guard(function(id)
    if ns.IsSecret(id) or type(id) ~= "number" then return end
    if id ~= recipeID then
        recipeID, count, said = id, 1, nil
        if V.amount then
            V.amount:ClearFocus()
            V.amount:SetText("1")
        end
        if V.stack then V.stack:ScrollTo(0) end
    end
    paint()
end, "recipe picked"))
ns.me.On("CraftProfessionChanged", part.Guard(function()
    recipeID, count, said = nil, 1, nil   -- the picked recipe is told right after
    if V.amount then V.amount:SetText("1") end
    paint()
end, "profession picked"))
ns.me.On("CraftShown", part.Guard(paintSoon, "window opened"))

ns.Listen("ShoppingChanged", function() paint() end, "shopping panel list")
D.Style(function() paint() end, "shopping panel colors")
