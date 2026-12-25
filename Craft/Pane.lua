-- EmberSoul Coffers: the panel on DaylightUI's profession window (GPL-3.0, see Core.lua).
--
-- Docked to the window's right edge through DaylightUI's promised AttachCraftPane.
-- Top: the picked recipe, how many to make, and Add to shopping list. Below, in
-- one scrolling column: what those need (need, have, missing, price), then the whole
-- shopping list with its recipes, total, remove and clear. The button in the corner
-- folds it to a thin strip; that is remembered (pane.folded). An error in here turns
-- off this panel only.
--
--   ns.Pane.Refresh()   paints again if the panel shows

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Shopping, ShopTab = ns.API, ns.D, ns.Data, ns.Shopping, ns.ShopTab
local Inv = ns.Inv
local Pane = ns.Pane
local part = ns.Part("craft.pane", "The shopping panel")

local WIDTH, FOLDED, HIDDEN = 240, 34, 1
local EDGE = 12
local TOP = 116                   -- the fixed pieces above the column
local MOST = 9999
local LINE_H, GAP = 36, 2
local TIMES = "\195\151"

local pane                        -- DaylightUI's frame, nil until the panel is wanted
local V = {}                      -- our pieces on it
local recipeID                    -- the picked recipe
local count = 1
local said                        -- { text, role }: the last answer, until something changes

local function wanted() return ns.Opt("pane.on") ~= false and not part.off end
local function folded() return ns.Opt("pane.folded") == true end

local function ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function newText(parent, size, justify)
    local fs = D.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local paint

local function say(text, role)
    said = text and { text = text, role = role or "LABEL" } or nil
    paint()
end

---------------------------------------------------------------------------
-- One line of the column: icon, name, words under it, two values and an X
---------------------------------------------------------------------------

-- Under a material's tooltip: its price and where the ones you have are.
local function addWhere(r)
    local bags, bank, alts = 0, 0, 0
    for _, id in ipairs(r.ids) do
        local _, where = Inv.GetOwned(id)
        bags, bank = bags + where.bags, bank + where.bank
        for _, n in pairs(where.alts) do alts = alts + n end
    end
    local c, v = API.Colors().LABEL, API.Colors().VALUE
    if r.unit then GameTooltip:AddDoubleLine("Price each", D.Money(r.unit), c[1], c[2], c[3], v[1], v[2], v[3]) end
    GameTooltip:AddLine(string.format("In your bags %d, bank %d, other characters %d", bags, bank, alts), c[1], c[2], c[3], true)
    GameTooltip:Show()
end

local function makeLine(parent)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetAllPoints(b)
    b.lit:SetColorTexture(1, 1, 1, 0.06)
    b.lit:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(26, 26)
    b.icon:SetPoint("LEFT", b, "LEFT", 2, 0)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.value = newText(b, "body", "RIGHT")
    b.cost = newText(b, "small", "RIGHT")
    b.name = newText(b, "body")
    b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 8, 2)
    b.name:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
    b.sub = newText(b, "small")
    b.sub:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 8, -2)
    b.sub:SetPoint("RIGHT", b.cost, "LEFT", -6, 0)
    b.x = API.Close(b, part.Guard(function()
        if b.spec and b.spec.remove then b.spec.remove() end
    end, "panel remove"), 18)
    b.x:SetHitRectInsets(0, 0, 0, 0)
    b.x:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b:SetScript("OnEnter", part.Guard(function(self)
        self.lit:Show()
        local item = self.spec and self.spec.item
        if not item then return end
        ShopTab.ItemTip(self, item, "ANCHOR_RIGHT")
        if self.spec.where then addWhere(item) end
    end, "panel tooltip"))
    b:SetScript("OnLeave", function(self)
        self.lit:Hide()
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    b:SetScript("OnClick", part.Guard(function(self, button)
        local spec = self.spec
        local fn = spec and (button == "RightButton" and spec.menu or spec.click)
        if fn then fn(self) end
    end, "panel click"))
    return b
end

-- spec: icon, name, quality, sub, subRole, value, valueRole, cost, item (for the
-- tooltip), where (the tooltip also says where you have it), click(b), menu(b), remove().
local function addLine(s, spec)
    local b = s:Piece("coffersline", makeLine, LINE_H, GAP)
    b.spec = spec
    b.lit:SetShown(b:IsMouseOver() == true)
    b.icon:SetTexture(spec.icon or 134400)
    local right = spec.remove and -22 or -2
    b.value:ClearAllPoints()
    b.value:SetPoint("TOPRIGHT", b, "TOPRIGHT", right, -4)
    b.cost:ClearAllPoints()
    b.cost:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", right, 4)
    b.x:SetShown(spec.remove ~= nil)
    b.x.Paint(false)
    b.name:SetText(spec.name)
    if spec.quality then b.name:SetTextColor(D.QualityColor(spec.quality)) else ink(b.name, "VALUE") end
    b.sub:SetText(spec.sub or "")
    ink(b.sub, spec.subRole or "LABEL")
    b.value:SetText(spec.value or "")
    ink(b.value, spec.valueRole or "VALUE")
    b.cost:SetText(spec.cost or "")
    ink(b.cost, "LABEL")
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
    s:Section("Materials", { value = total > 0 and (D.Money(total) .. (unpriced and " +" or "")) or nil })
    for _, r in ipairs(rows) do
        local need = r.missing > 0
        addLine(s, {
            icon = r.icon, name = r.name, quality = r.quality, item = r, where = true,
            sub = string.format("have %d of %d%s", r.have, r.need, r.vendor and ", vendor" or ""),
            value = need and tostring(r.missing) or "ok", valueRole = need and "WARN" or "GOOD",
            cost = need and D.Money(r.cost) or r.unit and D.Money(r.unit) .. " each" or "",
        })
    end
    if info and info.unpriceable then
        s:Text("It also takes something that isn't an item.", { color = c.LABEL, size = 12 })
    end
end

local function paintList(s, c)
    local list, recipes = Shopping.GetList(), Shopping.Recipes()
    local copper, _, unpriced = Shopping.Total()
    local any = #list > 0 or #recipes > 0
    s:Gap(8)
    s:Section("Shopping list", {
        value = copper > 0 and (D.Money(copper) .. (unpriced > 0 and " +" or "")) or nil,
        action = any and { text = "Clear", onClick = part.Guard(function(b) ShopTab.Clear(b, say) end, "panel clear") } or nil,
    })
    if not any then
        s:Text("Nothing on it yet.", { color = c.LABEL, size = 12 })
        return
    end
    for _, e in ipairs(recipes) do
        local sub, role = "recipe", "LABEL"
        if e.unread then sub, role = "materials not read", "WARN"
        elseif e.ready then sub, role = "all materials here", "GOOD" end
        addLine(s, {
            icon = e.icon, name = e.name, sub = sub, subRole = role, value = TIMES .. e.count,
            click = function() clickRecipe(e) end,
            menu = function(b) ShopTab.RecipeMenu(b, e) end,
            remove = function()
                local _, index = Shopping.OnList(e.recipeID, e.charKey)
                if index then Shopping.RemoveRecipe(index) end
            end,
        })
    end
    local vendor = false
    if #list > 0 then s:Gap(6) end
    for _, r in ipairs(list) do
        if r.vendor and not vendor then
            vendor = true
            s:Text("From a vendor", { color = c.LABEL, size = 12, gap = 10 })
        end
        local sub = r.none and "nobody is selling it" or r.coming > 0 and (r.coming .. " in the mail")
            or r.recipes[1] and string.format("have %d of %d", r.have, r.need) or "added by hand"
        addLine(s, {
            icon = r.icon, name = r.name, quality = r.quality, item = r, sub = sub, subRole = r.none and "WARN" or "LABEL",
            value = tostring(r.missing), cost = D.Money(r.cost),
            click = function() clickItem(r) end,
            menu = function(b) ShopTab.ItemMenu(b, r, say) end,
            remove = function() Shopping.Remove(r.itemID) end,
        })
    end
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
    V.add.text:SetText(listed > 0 and string.format("Add %d more (%d listed)", count, listed) or "Add to shopping list")
    V.add.SetOff(recipeID == nil)
    V.less.SetOff(count <= 1)
end

paint = part.Guard(function()
    if not V.stack or folded() or not pane:IsVisible() then return end
    paintTop()
    local s, c = V.stack, API.Colors()
    local at = s:Scrolled()
    s:Begin()
    if said then s:Text(said.text, { color = c[said.role] or c.LABEL, size = 12 }) end
    paintMaterials(s, c)
    paintList(s, c)
    s:End()
    s:ScrollTo(at)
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

    V.fold = API.Button(pane, "", 22)
    V.fold:SetWidth(22)
    V.fold:SetFrameLevel(body:GetFrameLevel() + 10)
    V.fold:SetScript("OnClick", part.Guard(function() ns.SetOpt("pane.folded", not folded()) end, "folding"))
    V.fold:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(folded() and "Show the shopping panel" or "Fold the shopping panel")
        GameTooltip:Show()
    end)
    V.fold:HookScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)

    V.title = newText(body, "head")
    V.title:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -14)
    V.title:SetWidth(WIDTH - 2 * EDGE - 26)

    V.many = newText(body, "body")
    V.many:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -49)
    V.many:SetText("How many")
    local more = API.Button(body, "+", 24)
    more:SetWidth(26)
    more:SetPoint("TOPRIGHT", body, "TOPRIGHT", -EDGE, -44)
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

    V.add = API.Button(body, "Add to shopping list", 26)
    V.add:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -78)
    V.add:SetPoint("TOPRIGHT", body, "TOPRIGHT", -EDGE, -78)
    V.add:SetScript("OnClick", part.Guard(function()
        if not recipeID then return end
        said = nil
        if not Shopping.AddRecipe(recipeID, nil, count) then say("Nothing can be saved right now.", "WARN") end
    end, "add to list"))

    V.stack = D.Stack(body, { top = TOP, bottom = 12, side = EDGE })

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
        V.fold:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -8, -12)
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
