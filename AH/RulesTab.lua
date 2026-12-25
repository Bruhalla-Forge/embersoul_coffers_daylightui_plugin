-- EmberSoul Coffers: the Rules tab in DaylightUI's auction window (GPL-3.0, see Core.lua).
--
-- Two views, picked with the chips at the top:
--   Rules    left: the player's rules, the ready-made ones and which rule each item
--            type follows. Middle: the editor. Right: the items with the picked rule,
--            added by typing a name, Shift-clicking or dropping an item.
--   Expired  what came back unsold (ns.Auctions keeps the list), what each would be
--            posted at now, and Repost next: one item for each click. The x takes a line off.
-- The tab is there with selling rules switched off too: rules then set no prices, and
-- the bar says so and offers to switch them on.
--
-- The editor works on a copy (S.draft). Nothing changes until Save, which makes the
-- Sell tab decide again (RulesChanged, AH/SellRules.lua).
--
--   ns.RulesTab.Ready() -> bool     the tab is in the window and can be shown
--   ns.RulesTab.Open(ruleID)        shows a rule in the editor
--   ns.RulesTab.New(itemID)         starts a new rule; itemID follows it once it's saved
--   ns.RulesTab.ShowExpired()       the Expired view
--   ns.RulesTab.Refresh()           paints again if the tab is showing
-- Listens to AuctionsChanged for the Expired view.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Rules = ns.API, ns.D, ns.Data, ns.Rules
local Tab = ns.RulesTab

local floor, max, min = math.floor, math.max, math.min
local SEP = "  \194\183  "

local EDGE = 16
local BAR_H = 44            -- the chips' row
local LEFT_W, RIGHT_W = 250, 290
local ROW_H = 32            -- one line of the editor
local LABEL_W = 108
local MAX_FOUND = 8         -- item names offered while typing

local V = {}                -- the page's pieces, once built
local S = {                 -- what the page shows
    view = "rules",
    group = nil,            -- the saved rule group in the editor (the saved table itself)
    draft = nil,            -- the copy being edited, nil = nothing picked
    name = "",
    touched = false,        -- the copy differs from what is saved
    forItem = nil,          -- itemID that takes a new rule once it is saved
    find = "",              -- typed in the item box
    said = nil,             -- { text, role }: the last answer on the Expired view
}

local paint                 -- defined under Painting

local function visible() return V.body ~= nil and V.body:IsVisible() end

---------------------------------------------------------------------------
-- Text and colors
---------------------------------------------------------------------------

local inks = {}             -- font string -> role

local function ink(fs, role)
    inks[fs] = role
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function text(parent, size, role, words, justify)
    local fs = D.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    ink(fs, role)
    if words then fs:SetText(words) end
    return fs
end

local function itemName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if ns.IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
    return name
end

local function itemQuality(itemID)
    local q = C_Item.GetItemQualityByID(itemID)
    if ns.IsSecret(q) or type(q) ~= "number" then return nil end
    return q
end

local asked = {}            -- itemID -> true: a name was asked for

local function onItemData(_, itemID)
    if not asked[itemID] then return end
    asked[itemID] = nil
    if next(asked) == nil then ns.Off("ITEM_DATA_LOAD_RESULT", onItemData) end
    ns.Debounce("rules tab names", 0.2, function() Tab.Refresh() end, "rules tab names")
end

local tried = {}            -- asked for once already, so a missing item isn't asked for again and again
local function nameOf(itemID)
    local name = itemName(itemID)
    if name then return name end
    if not tried[itemID] then
        tried[itemID], asked[itemID] = true, true
        ns.On("ITEM_DATA_LOAD_RESULT", onItemData, "rules tab names")
        C_Item.RequestLoadItemDataByID(itemID)
    end
    return "Item " .. itemID
end

local function hideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

---------------------------------------------------------------------------
-- The rule in the editor
---------------------------------------------------------------------------

local function indexOf(group)
    for i, g in ipairs(Rules.Groups()) do
        if g == group then return i end
    end
    return nil
end

-- A box keeps the cursor when a button is clicked. Letting go of it before the
-- editor gets another rule keeps its text from landing in that one.
local function letGo()
    for _, box in ipairs(V.boxes or {}) do
        if box:HasFocus() then box:ClearFocus() end
    end
end

local function load(group)
    letGo()
    S.group, S.forItem, S.touched = group, nil, false
    S.draft = Rules.Normalize(Rules.Get(group.ruleID))
    S.name = group.name or ""
end

local function clear()
    letGo()
    S.group, S.draft, S.name, S.touched, S.forItem = nil, nil, "", false, nil
end

local function start(templateKey, itemID)
    letGo()
    S.group, S.forItem = nil, itemID
    S.draft = Rules.FromTemplate(templateKey)
    local t = Rules.GetTemplate(templateKey)
    S.name = Rules.NextName(not itemID and t and t.name or nil)
    S.touched = false
end

local function differs()
    if not S.group then return true end
    if S.name ~= (S.group.name or "") then return true end
    local saved = Rules.Normalize(Rules.Get(S.group.ruleID))
    for k in pairs(Rules.BASE) do
        if k ~= "name" and saved[k] ~= S.draft[k] then return true end
    end
    return false
end

-- After the saved rules changed: the editor follows, unless it holds unsaved work.
local function follow()
    if S.group and not indexOf(S.group) then clear() end
    if S.group and not S.touched then load(S.group) end
end

local function save()
    if not S.draft then return false end
    local gi = S.group and indexOf(S.group)
    local forItem = S.forItem
    S.touched = false
    if gi then
        if not Rules.SaveGroup(gi, S.name, S.draft) then
            S.touched = true
            ns.Print("rules can't be saved right now.")
            return false
        end
    else
        gi = Rules.CreateGroup(S.name, S.draft)
        if not gi then
            S.touched = true
            ns.Print("rules can't be saved right now.")
            return false
        end
        S.group = Rules.Groups()[gi]
        if forItem then Rules.SetItemGroup(forItem, gi) end
    end
    if S.group then load(S.group) end
    return true
end

-- Runs go() at once, or after asking what to do with unsaved changes.
local function leave(go)
    if not (S.draft and S.touched) then return go() end
    local shown = D.Ask({
        key = "coffers rule unsaved", owner = V.body,
        text = "Save your changes to " .. (S.name ~= "" and S.name or "this rule") .. " first?",
        yes = "Save", no = "Don't save",
        onYes = function() if save() then go() end paint() end,
        onNo = function() S.touched = false go() paint() end,
        onClose = function() end,   -- Escape or the X: back to the edits
    })
    if not shown then go() end
end

local function pick(group)
    leave(function()
        load(group)
        S.find = ""
        if V.find then V.find:SetText("") end
        paint()
    end)
end

local function begin(templateKey, itemID)
    leave(function()
        start(templateKey, itemID)
        S.find = ""
        if V.find then V.find:SetText("") end
        paint()
    end)
end

local deleteArmed           -- GetTime() of a first press, when no question box is there
local function delete()
    local group = S.group
    if not group then return end
    local function go()
        local gi = indexOf(group)
        if gi then
            S.touched = false
            Rules.DeleteGroup(gi)
        end
        paint()
    end
    local n = type(group.items) == "table" and #group.items or 0
    local question = "Delete the rule " .. tostring(group.name) .. "?"
    if n > 0 then question = question .. " " .. (n == 1 and "1 item loses it." or (n .. " items lose it.")) end
    if D.Ask({ key = "coffers rule delete", owner = V.body, text = question, yes = "Delete", no = "Keep it", onYes = go }) then
        return
    end
    local now = GetTime()
    if deleteArmed and now - deleteArmed > 0.5 and now - deleteArmed < 8 then
        deleteArmed = nil
        return go()
    end
    deleteArmed = now
    ns.Print("%s Press Delete again to do it.", question)
end

local paintEditor, paintItems   -- defined below

-- A change in the editor. The item list shows what the unsaved copy would do.
local function change(field, value)
    if not S.draft or S.draft[field] == value then return end
    S.draft[field] = value
    S.touched = differs()
    paintEditor()
    ns.Debounce("rules tab items", 0.2, function() if visible() then paintItems() end end, "rules tab items")
end

---------------------------------------------------------------------------
-- Lines of the two side lists
---------------------------------------------------------------------------

-- A clickable line: name, a smaller line under it, a value on the right, and for
-- items an icon and an X. Pooled by D.Stack, one kind with an icon and one without.
local function makeCell(parent, withIcon)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.wash = b:CreateTexture(nil, "BACKGROUND")
    b.wash:SetAllPoints(b)
    b.wash:SetColorTexture(1, 1, 1, 0.08)
    b.hi = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.hi:SetAllPoints(b)
    b.hi:SetColorTexture(1, 1, 1, 0.06)
    b.hi:Hide()
    b.mark = b:CreateTexture(nil, "ARTWORK")
    b.mark:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.mark:SetWidth(2)
    b.mark:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.mark:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    b.value = text(b, "small", "LABEL", nil, "RIGHT")
    b.name = text(b, "body", "VALUE")
    b.sub = text(b, "small", "LABEL")
    local x = 10
    if withIcon and D.ItemIcon(b, 26) then
        b.edge:SetPoint("LEFT", b, "LEFT", 4, 0)
        x = 42
    end
    b.x = x
    if withIcon then
        b.remove = API.Close(b, ns.Guard(function()
            if b.spec and b.spec.onRemove then b.spec.onRemove() end
        end, "rules tab remove"), 20)
        b.remove:SetPoint("RIGHT", b, "RIGHT", -2, 0)
    end
    b:SetScript("OnEnter", ns.Guard(function(self)
        local spec = self.spec
        if not spec then return end
        if spec.onClick then API.Light(self.hi, true) end
        if spec.itemID then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(spec.itemID)
            GameTooltip:Show()
        elseif spec.tip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local c = API.Colors()
            GameTooltip:SetText(spec.name, c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
            GameTooltip:AddLine(D.TipLine(spec.tip), c.TEXT[1], c.TEXT[2], c.TEXT[3], true)
            GameTooltip:Show()
        end
    end, "rules tab line"))
    b:SetScript("OnLeave", ns.Guard(function(self)
        API.Light(self.hi, false)
        hideTip(self)
    end, "rules tab line"))
    b:SetScript("OnClick", ns.Guard(function(self)
        if self.spec and self.spec.onClick then self.spec.onClick(self) end
    end, "rules tab line click"))
    return b
end
local function makePlain(parent) return makeCell(parent, false) end
local function makeItem(parent) return makeCell(parent, true) end

-- spec: name, sub, value, picked, onClick(line), tip; items: itemID, onRemove, quality
local function cell(stack, spec, key)
    local isItem = spec.itemID ~= nil
    local b = stack:Piece(isItem and "coffersItem" or "coffersLine", isItem and makeItem or makePlain,
        spec.sub and 38 or 26, 2, key)
    b.spec = spec
    b.wash:SetShown(spec.picked == true)
    b.mark:SetShown(spec.picked == true)
    if spec.picked then API.PaintAccent(b.mark, 1) end
    API.Light(b.hi, spec.onClick ~= nil and b:IsMouseOver() == true, true)
    local right = -8
    if b.remove then
        b.remove:SetShown(spec.onRemove ~= nil)
        if spec.onRemove then right = -26 end
    end
    b.value:ClearAllPoints()
    b.value:SetPoint("RIGHT", b, "RIGHT", right, 0)
    b.value:SetText(spec.value or "")
    ink(b.value, spec.valueRole or "LABEL")
    b.name:ClearAllPoints()
    b.sub:ClearAllPoints()
    if spec.sub then
        b.name:SetPoint("TOPLEFT", b, "TOPLEFT", b.x, -5)
        b.sub:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", b.x, 5)
        b.sub:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
    else
        b.name:SetPoint("LEFT", b, "LEFT", b.x, 0)
    end
    b.name:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
    b.name:SetText(spec.name or "")
    b.sub:SetText(spec.sub or "")
    b.sub:SetShown(spec.sub ~= nil)
    ink(b.sub, spec.subRole or "LABEL")
    ink(b.name, spec.nameRole or "VALUE")
    if isItem then
        local quality = itemQuality(spec.itemID)
        if b.icon then D.SetItemIcon(b, C_Item.GetItemIconByID(spec.itemID), quality) end
        if quality then b.name:SetTextColor(D.QualityColor(quality)) end
    end
    return b
end

---------------------------------------------------------------------------
-- Left: rules, ready-made rules, item types
---------------------------------------------------------------------------

local function ruleNameOf(id)
    local g = Rules.Groups()[Rules.GroupOfRule(id) or 0]
    return g and g.name or nil
end

-- The menu of an item type, or of everything else (cat = nil).
local function pickFor(owner, cat)
    local defName = ruleNameOf(Rules.DefaultRuleID())
    local keys, words = { "none" }, {}
    if cat == nil then
        words.none = "No rule: DaylightUI's price"
    else
        words.none = defName and ("As everything else (" .. defName .. ")") or "As everything else (no rule)"
    end
    for _, g in ipairs(Rules.Groups()) do
        if g.ruleID and Rules.Get(g.ruleID) and not words[g.ruleID] then
            keys[#keys + 1] = g.ruleID
            words[g.ruleID] = g.name
        end
    end
    local current
    if cat == nil then current = Rules.DefaultRuleID() else current = Rules.CategoryRuleID(cat) end
    API.Menu(owner, keys, words, current or "none", ns.Guard(function(key)
        local id = key ~= "none" and key or nil
        local ok
        if cat == nil then ok = Rules.SetDefault(id or false) else ok = Rules.SetCategoryRule(cat, id) end
        if not ok then ns.Print("rules can't be changed right now.") end
    end, "rules tab type pick"), 200)
end

local function newMenu(owner)
    local keys, words = {}, {}
    for _, t in ipairs(Rules.TEMPLATES) do
        keys[#keys + 1] = t.key
        words[t.key] = t.name
    end
    API.Menu(owner, keys, words, nil, ns.Guard(function(key) begin(key) end, "rules tab new"), 170)
end

local function paintList()
    local s = V.list
    local at = s:Scrolled()
    s:Begin()
    local groups = Rules.Groups()
    s:Section("Your rules", { action = { text = "New rule", onClick = ns.Guard(newMenu, "rules tab new") } })
    if #groups == 0 then
        s:Text("None yet, so every item keeps DaylightUI's price. Start from a ready-made rule below.",
            { size = 12, color = API.Colors().LABEL })
    end
    for _, g in ipairs(groups) do
        local rule = Rules.Get(g.ruleID)
        local n = type(g.items) == "table" and #g.items or 0
        cell(s, {
            name = g.name, sub = rule and Rules.UnderText(Rules.Normalize(rule)) or "Its settings are missing. Save it again.",
            subRole = not rule and "WARN" or nil,
            value = n > 0 and (n == 1 and "1 item" or (n .. " items")) or nil,
            picked = S.group == g, tip = rule and Rules.Sentence(rule) or nil,
            onClick = function() if S.group ~= g then pick(g) end end,
        }, g.ruleID)
    end
    s:Section("Ready-made rules")
    for _, t in ipairs(Rules.TEMPLATES) do
        cell(s, {
            name = t.name, sub = Rules.TemplateLine(t), tip = Rules.Sentence(t.fields) .. " Click to make a rule from it.",
            onClick = function() begin(t.key) end,
        }, "t:" .. t.key)
    end
    s:Section("Which rule applies")
    s:Text("An item's own rule comes first, then its type's, then the one for everything else.",
        { size = 12, color = API.Colors().LABEL })
    local def = ruleNameOf(Rules.DefaultRuleID())
    cell(s, { name = "Everything else", value = def or "No rule", valueRole = def and "VALUE" or "LABEL",
        onClick = function(b) pickFor(b, nil) end }, "c:all")
    for _, c in ipairs(Rules.CATEGORIES) do
        local own = ruleNameOf(Rules.CategoryRuleID(c.key))
        cell(s, { name = c.name, value = own or "As everything else", valueRole = own and "VALUE" or "LABEL",
            onClick = function(b) pickFor(b, c.key) end }, "c:" .. c.key)
    end
    s:End()
    s:ScrollTo(at)
end

---------------------------------------------------------------------------
-- Middle: the editor
---------------------------------------------------------------------------

local function editorRow(label)
    local row = CreateFrame("Frame", nil, V.form)
    row:SetHeight(ROW_H)
    row.label = text(row, "small", "LABEL", label)
    row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.shown = true
    V.rows[#V.rows + 1] = row
    return row
end

-- choices: { { value, text }, ... } as chips. row.SetValue(v) lights one.
local function chipRow(label, field, choices)
    local row = editorRow(label)
    local chips, x = {}, LABEL_W
    for _, c in ipairs(choices) do
        local chip = API.Chip(row, c[2])
        chip.FitWidth()
        chip:SetPoint("LEFT", row, "LEFT", x, 0)
        chip:SetScript("OnClick", ns.Guard(function() change(field, c[1]) end, "rules tab " .. field))
        x = x + (chip:GetWidth() or 60) + 6
        chips[c[1]] = chip
    end
    function row.SetValue(v)
        for value, chip in pairs(chips) do chip.SetOn(value == v) end
    end
    return row
end

-- A percent box with words after it. Out-of-range numbers are brought in when the
-- player leaves the box.
local function percentBox(row, field, most)
    local box = API.Input(row, { numeric = true, justify = "CENTER", maxLetters = 3, onChange = function(typed)
        ns.Call(function()
            local n = tonumber(typed)
            if n and S.draft then change(field, max(0, min(most, floor(n)))) end
        end, "rules tab percent")
    end })
    box:SetWidth(52)
    box:SetPoint("LEFT", row, "LEFT", LABEL_W, 0)
    box.after = text(row, "small", "LABEL")
    box.after:SetPoint("LEFT", box, "RIGHT", 8, 0)
    box.after:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    V.boxes[#V.boxes + 1] = box
    box:HookScript("OnEditFocusLost", ns.Guard(function()
        if S.draft then box:SetText(tostring(S.draft[field])) end
    end, "rules tab percent"))
    function box.Paint(show, words)
        box:SetShown(show)
        box.after:SetShown(show)
        box.after:SetText(words or "")
        if show and not box:HasFocus() then box:SetText(tostring(S.draft[field])) end
    end
    return box
end

-- Gold, silver and copper boxes. DaylightUI's money field has no change callback,
-- so its edit boxes are listened to.
local function moneyBox(row, field)
    local money = API.Money(row)
    money:SetPoint("LEFT", row, "LEFT", LABEL_W, 0)
    local filling, boxes = false, {}
    local typed = ns.Guard(function()
        if filling or not S.draft or not money:IsShown() then return end
        change(field, money.Copper())
    end, "rules tab money")
    for _, child in ipairs({ money:GetChildren() }) do
        if child:IsObjectType("EditBox") then
            child:HookScript("OnTextChanged", typed)
            boxes[#boxes + 1] = child
            V.boxes[#V.boxes + 1] = child
        end
    end
    function money.Paint(show)
        money:SetShown(show)
        if not show or money.Copper() == S.draft[field] then return end
        for _, box in ipairs(boxes) do
            if box:HasFocus() then return end
        end
        filling = true
        money.Set(S.draft[field])
        filling = false
    end
    return money
end

local FLOORS = { "none", "usual", "fixed", "cost", "vendor" }
local FLOOR_WORDS = {
    none = "No floor", usual = "Part of the usual price", fixed = "A price you set",
    cost = "What it cost you", vendor = "What a vendor pays",
}

local function buildEditor(panel)
    V.rows, V.boxes = {}, {}
    local form = CreateFrame("Frame", nil, panel)
    form:SetPoint("TOPLEFT", panel, "TOPLEFT", EDGE, -8)
    form:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -EDGE, 56)
    V.form = form

    V.rName = editorRow("Name")
    V.name = API.Input(V.rName, { maxLetters = 40, hint = "My rule", onChange = function(typed)
        ns.Call(function()
            local name = string.match(typed or "", "^%s*(.-)%s*$")
            if not S.draft or name == S.name then return end
            S.name = name
            S.touched = differs()
            paintEditor()
        end, "rules tab name")
    end })
    V.boxes[#V.boxes + 1] = V.name
    V.name:SetPoint("LEFT", V.rName, "LEFT", LABEL_W, 0)
    V.name:SetPoint("RIGHT", V.rName, "RIGHT", 0, 0)

    V.rMode = chipRow("Price", "mode", { { "pct", "% under" }, { "amt", "Amount under" }, { "match", "Usual price" } })
    V.rUnder = editorRow("How far under")
    V.pct = percentBox(V.rUnder, "pct", 50)
    V.amt = moneyBox(V.rUnder, "amt")

    V.rFloor = editorRow("Never below")
    V.floor = API.Button(V.rFloor, "", 24)
    V.floor:SetSize(190, 24)
    V.floor:SetPoint("LEFT", V.rFloor, "LEFT", LABEL_W, 0)
    V.floor:SetScript("OnClick", ns.Guard(function(b)
        if not S.draft then return end
        API.Menu(b, FLOORS, FLOOR_WORDS, S.draft.floor, ns.Guard(function(key) change("floor", key) end, "rules tab floor"), 190)
    end, "rules tab floor"))
    V.rFloorAt = editorRow("")
    V.floorPct = percentBox(V.rFloorAt, "floorPct", 500)
    V.floorFixed = moneyBox(V.rFloorAt, "floorFixed")
    V.rBelow = chipRow("If it would be", "below", { { "hold", "Hold it" }, { "floor", "Post at the floor" } })
    V.rEmpty = chipRow("No other sellers", "empty", { { "usual", "Usual price" }, { "usual120", "Usual + 20%" } })
    local hours = {}
    for i = 1, 3 do hours[i] = { i, Rules.DurationShort(i) } end
    V.rDur = chipRow("How long", "dur", hours)

    V.why = D.Why(form)
    V.foot = D.Footer(panel, {})

    V.pickOne = API.Text(panel, "body", "CENTER")
    ink(V.pickOne, "LABEL")
    V.pickOne:SetPoint("LEFT", panel, "LEFT", 40, 0)
    V.pickOne:SetPoint("RIGHT", panel, "RIGHT", -40, 0)
    V.pickOne:SetText("Pick a rule on the left, or click a ready-made one to start from it.")
end

-- Rows that don't apply are left out, and the rest move up.
local function placeRows()
    local y = 0
    for _, row in ipairs(V.rows) do
        row:SetShown(row.shown)
        if row.shown then
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", V.form, "TOPLEFT", 0, -y)
            row:SetPoint("TOPRIGHT", V.form, "TOPRIGHT", 0, -y)
            y = y + ROW_H
        end
    end
    V.why:ClearAllPoints()
    V.why:SetPoint("TOPLEFT", V.form, "TOPLEFT", 0, -(y + 8))
    V.why:SetPoint("TOPRIGHT", V.form, "TOPRIGHT", 0, -(y + 8))
end

-- Prices of an item that follows the rule, for the example.
local function sample()
    for _, id in ipairs(S.group and S.group.items or {}) do
        local info = Rules.Facts(id)
        if info.usual or info.lowest then
            info.name = nameOf(id)
            return info
        end
    end
    return nil
end

paintEditor = function()
    local d = S.draft
    V.form:SetShown(d ~= nil)
    V.pickOne:SetShown(d == nil)
    if not d then
        V.foot:Set({})
        return
    end
    if not V.name:HasFocus() and V.name:GetText() ~= S.name then V.name:SetText(S.name) end
    V.rMode.SetValue(d.mode)
    V.rUnder.shown = d.mode ~= "match"
    V.pct.Paint(d.mode == "pct", "% under the cheapest")
    V.amt.Paint(d.mode == "amt")
    V.floor.text:SetText(FLOOR_WORDS[d.floor])
    V.rFloorAt.shown = d.floor == "usual" or d.floor == "cost" or d.floor == "fixed"
    V.floorPct.Paint(d.floor == "usual" or d.floor == "cost",
        d.floor == "cost" and "% more than that" or "% of the usual price")
    V.floorFixed.Paint(d.floor == "fixed")
    V.rBelow.shown = d.floor ~= "none"
    V.rBelow.SetValue(d.below)
    V.rEmpty.SetValue(d.empty)
    V.rDur.SetValue(d.dur)
    placeRows()
    V.why:Set(Rules.Sentence(d) .. "\n\n" .. Rules.Example(d, sample()))

    local can = Rules.CanEdit()
    if S.group then
        V.foot:Set({
            { text = S.touched and "Save" or "Saved", primary = true, off = not (S.touched and can) or S.name == "",
              onClick = ns.Guard(function() save() paint() end, "rules tab save") },
            { text = "Undo changes", beside = true, off = not S.touched,
              onClick = ns.Guard(function() if S.group then load(S.group) end paint() end, "rules tab undo") },
            { text = "Delete", tone = "no", off = not can, onClick = ns.Guard(delete, "rules tab delete") },
        })
    else
        V.foot:Set({
            { text = "Create rule", primary = true, off = not can or S.name == "",
              onClick = ns.Guard(function() save() paint() end, "rules tab save") },
            { text = "Cancel", onClick = ns.Guard(function() clear() paint() end, "rules tab cancel") },
        })
    end
end

---------------------------------------------------------------------------
-- Right: the items with the picked rule
---------------------------------------------------------------------------

-- Names to look typed words up in: the bags, read again whenever they changed, and
-- every item with a price here, kept for five minutes.
local names, namesAt = {}, nil
local bagNames             -- nil: to be read

-- -> fn(id) that puts an item's name in list, once.
local function namer(list)
    local seen = {}
    return function(id)
        if type(id) ~= "number" or seen[id] then return end
        local name = itemName(id)
        if not name then return end
        seen[id] = true
        list[#list + 1] = { id = id, name = name, lower = string.lower(name) }
    end
end

local function readBagNames()
    bagNames = {}
    local add = namer(bagNames)
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local id = C_Container.GetContainerItemID(bag, slot)
            if not ns.IsSecret(id) then add(id) end
        end
    end
end

local function gatherNames()
    if namesAt and GetTime() - namesAt < 300 then return end
    local market = Data.Market(false)
    if not market then return end
    namesAt = GetTime()
    names = {}
    ns.SpreadPairs(market.items, 300, namer(names), function()
        if visible() and S.find ~= "" then paintItems() end
    end, "rules tab item names")
end

-- The item a typed text names by itself: a link, a number, or a full name the game knows.
local function exactItem(words)
    if words == "" then return nil end
    local ok, id = pcall(C_Item.GetItemInfoInstant, tonumber(words) or words)
    if ok and type(id) == "number" and not ns.IsSecret(id) then return id end
    return nil
end

local function findItems(words)
    local first, rest, seen = {}, {}, {}
    local exact = exactItem(words)
    if exact then first[1], seen[exact] = exact, true end
    local want = string.lower(words)
    if not bagNames then readBagNames() end
    for _, list in ipairs({ bagNames, names }) do
        for _, e in ipairs(list) do
            if #first >= MAX_FOUND then break end
            if not seen[e.id] then
                local at = string.find(e.lower, want, 1, true)
                if at == 1 then
                    first[#first + 1], seen[e.id] = e.id, true
                elseif at and #rest < MAX_FOUND then
                    rest[#rest + 1], seen[e.id] = e.id, true
                end
            end
        end
    end
    for i = 1, #rest do
        if #first >= MAX_FOUND then break end
        first[#first + 1] = rest[i]
    end
    return first
end

local function addItem(itemID)
    local gi = S.group and indexOf(S.group)
    if not gi or type(itemID) ~= "number" then return end
    S.find = ""
    V.find:SetText("")
    if Rules.GroupIndexOf(itemID) == gi then return paintItems() end
    if not Rules.SetItemGroup(itemID, gi) then ns.Print("rules can't be changed right now.") end
end

paintItems = function()
    local s = V.items
    local at = s:Scrolled()
    local label = API.Colors().LABEL
    V.find:SetShown(S.group ~= nil)
    s:Begin()
    if not S.draft then
        s:Text("The items with a rule are listed here.", { size = 12, color = label })
    elseif not S.group then
        local words = S.forItem and (nameOf(S.forItem) .. " follows this rule once you create it.")
            or "Create the rule first. Then add items here, or pick it for a whole item type on the left."
        s:Text(words, { size = 12, color = label })
    else
        if S.find ~= "" then
            local found = findItems(S.find)
            s:Section("Click to add")
            if #found == 0 then
                s:Text("No item by that name in your bags or your prices.", { size = 12, color = label })
            end
            for _, id in ipairs(found) do
                local gi = Rules.GroupIndexOf(id)
                local g = gi and Rules.Groups()[gi]
                local sub = g == S.group and "has this rule already" or g and ("moves here from " .. tostring(g.name)) or "add to this rule"
                cell(s, { itemID = id, name = nameOf(id), sub = sub, onClick = function() addItem(id) end }, "f:" .. id)
            end
        end
        local items = {}
        for _, id in ipairs(S.group.items or {}) do
            if type(id) == "number" then items[#items + 1] = { id = id, name = nameOf(id) } end
        end
        table.sort(items, function(a, b)
            if a.name ~= b.name then return a.name < b.name end
            return a.id < b.id
        end)
        s:Section("Items with this rule", { value = tostring(#items) })
        local roles = Rules.RolesText(S.group.ruleID)
        if roles then s:Text("Also used for " .. roles .. ".", { size = 12, color = label }) end
        if #items == 0 then
            s:Text(roles and "No single items. Type a name above, or drag an item here."
                or "None yet. Type a name above, drag an item here, or pick the rule on the Sell tab.", { size = 12, color = label })
        end
        for _, e in ipairs(items) do
            local res = Rules.Price(S.draft, Rules.Facts(e.id))
            local id = e.id
            cell(s, { itemID = id, name = e.name, sub = Rules.StatusText(res),
                subRole = (res.status == "hold" or res.status == "check") and "WARN" or "LABEL",
                onRemove = function()
                    if not Rules.SetItemGroup(id, nil) then ns.Print("rules can't be changed right now.") end
                end }, "i:" .. id)
        end
    end
    s:End()
    s:ScrollTo(at)
end

-- The drop zone lies over the item list while an item is on the cursor. It isn't
-- part of DaylightUI's window: that window sends an item let go anywhere on itself
-- to the Sell tab.
-- UNVERIFIED (Tdrop): that the drop lands here and DaylightUI leaves it alone.
local function heldItem()
    local kind, id = GetCursorInfo()
    if ns.AnySecret(kind, id) or kind ~= "item" or type(id) ~= "number" then return nil end
    return id
end

local function takeDrop()
    local id = heldItem()
    if not id or not (S.group and indexOf(S.group)) then return end
    ClearCursor()
    addItem(id)
end

local function syncDrop()
    local show = V.right ~= nil and S.view == "rules" and S.draft ~= nil and V.right:IsVisible() and heldItem() ~= nil
    if not show then
        if V.drop then V.drop:Hide() end
        return
    end
    local z = V.drop
    if not z then
        z = CreateFrame("Button", nil, UIParent)
        z:Hide()
        z:RegisterForClicks("LeftButtonUp")
        z:SetPoint("TOPLEFT", V.right, "TOPLEFT", 6, -6)
        z:SetPoint("BOTTOMRIGHT", V.right, "BOTTOMRIGHT", -6, 6)
        z.words = API.Text(z, "body", "CENTER")
        z.words:SetPoint("LEFT", z, "LEFT", 16, 0)
        z.words:SetPoint("RIGHT", z, "RIGHT", -16, 0)
        z:SetScript("OnReceiveDrag", ns.Guard(takeDrop, "rules tab drop"))
        z:SetScript("OnClick", ns.Guard(takeDrop, "rules tab drop"))
        V.drop = z
    end
    local scale = UIParent:GetEffectiveScale()
    if scale and scale > 0 then z:SetScale(V.right:GetEffectiveScale() / scale) end
    z:SetFrameStrata(V.right:GetFrameStrata())
    z:SetFrameLevel(min(9000, V.right:GetFrameLevel() + 50))
    API.Skin(z, {})
    ink(z.words, "VALUE")
    z.words:SetText(S.group and ("Drop it here to use " .. tostring(S.group.name)) or "Create the rule first, then drop items here.")
    z:Show()
end

local function onCursor() syncDrop() end

---------------------------------------------------------------------------
-- The Expired view
---------------------------------------------------------------------------

local EXPIRED_COLS = {
    { id = "item", text = "Item", fill = true },
    { id = "qty", text = "How many", width = 80, justify = "RIGHT" },
    { id = "was", text = "Was listed at", width = 130, justify = "RIGHT" },
    { id = "now", text = "Repost at", width = 130, justify = "RIGHT" },
    { id = "state", text = "Where it is", width = 250 },
}

local X_ROOM = 26           -- for the x at the end of a line

local function auctionCall(name, ...)
    local fn = ns.Auctions[name]
    if type(fn) ~= "function" then return nil end
    return ns.Call(fn, "expired auctions " .. name, ...)
end

local function expiredRows()
    local rows = auctionCall("Expired")
    return type(rows) == "table" and rows or {}
end

local function number(v)
    if type(v) ~= "number" or ns.IsSecret(v) then return nil end
    return v
end

-- One line of the view from a row of ns.Auctions.Expired(). The price is asked for the
-- row's own key, as the repost does: gear with a suffix has one for each.
local function expiredLine(r)
    local id = number(r.itemID)
    if not id then return nil end
    local open = D.AuctionOpen()
    local found = open and r.inBags and type(r.key) == "string"
    local price = found and D.Sell.Price(r.key) or nil
    local line = { kind = "line", row = r, itemID = id, name = r.name or nameOf(id), qty = number(r.qty),
        was = number(r.unit) or number(r.each), now = price and number(price.about) or nil,
        ready = price ~= nil and price.unit ~= nil }
    if not open then
        line.state, line.role = "", "LABEL"
    elseif r.away then
        line.state, line.role = r.guess and "May have sold: check your mail" or "Still in your mail", r.guess and "WARN" or "LABEL"
    elseif not found then
        line.state, line.role = "In your mailbox, or gone", "LABEL"
    elseif r.unsure then
        line.state, line.role = "Its last post had no answer yet", "WARN"
    elseif price and price.held then
        line.state, line.role = "Held: " .. tostring(price.held), "WARN"
    elseif r.guess and price and price.reason ~= "none" then
        line.state, line.role = "In your bags, may have sold", "WARN"
    elseif line.ready then
        line.state, line.role = "In your bags", "GOOD"
    elseif price and price.reason ~= "none" then
        line.state, line.role = "In your bags, price to be checked", "LABEL"
    else
        line.state, line.role = "In your bags, no price to go by", "WARN"
    end
    return line
end

local function makeExpired(b)
    if D.ItemIcon(b, 26) then b.edge:SetPoint("LEFT", b, "LEFT", 4, 0) end
    b.name = text(b, "body", "VALUE")
    b.qty = text(b, "body", "VALUE", nil, "RIGHT")
    b.was = text(b, "body", "LABEL", nil, "RIGHT")
    b.now = text(b, "body", "VALUE", nil, "RIGHT")
    b.state = text(b, "small", "LABEL")
    b.x = API.Close(b, ns.Guard(function()
        if b.data and b.data.row then auctionCall("Forget", b.data.row) end
    end, "rules tab expired remove"), 18)
    b.x:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    ns.HookScript(b.x, "OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Take it off this list")
        GameTooltip:Show()
    end, "rules tab expired remove")
    ns.HookScript(b.x, "OnLeave", hideTip, "rules tab expired remove")
end

local function put(fs, b, col, inset)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", b, "LEFT", col.x + (inset or 0), 0)
    fs:SetWidth(max(1, col.w - (inset or 0)))
end

local function fillExpired(b, d, cols)
    local quality = itemQuality(d.itemID)
    if b.icon then D.SetItemIcon(b, C_Item.GetItemIconByID(d.itemID), quality) end
    put(b.name, b, cols.item, 42)
    b.name:SetText(d.name)
    ink(b.name, "VALUE")
    if quality then b.name:SetTextColor(D.QualityColor(quality)) end
    put(b.qty, b, cols.qty)
    b.qty:SetText(d.qty and tostring(d.qty) or "-")
    put(b.was, b, cols.was)
    b.was:SetText(d.was and D.Money(d.was) or "-")
    put(b.now, b, cols.now)
    b.now:SetText(d.now and D.Money(d.now) or "-")
    ink(b.now, d.ready and "VALUE" or "LABEL")
    put(b.state, b, cols.state, 12)
    b.state:SetWidth(max(1, cols.state.w - 12 - X_ROOM))
    b.state:SetText(d.state)
    ink(b.state, d.role)
end

local function repostKey()
    local name = ns.KEY_BUTTONS and ns.KEY_BUTTONS.repostNext
    local key = name and GetBindingKey("CLICK " .. name .. ":LeftButton")
    return type(key) == "string" and key ~= "" and key or nil
end

local foot = { count = 0 }  -- what the footer is painted for: how many lines, the next row, a post without an answer
local function paintExpiredFoot()
    local count, nextRow = foot.count, foot.next
    local id = type(nextRow) == "table" and number(nextRow.itemID) or nil
    V.expFoot:Set({ {
        text = id and ("Repost " .. (nextRow.name or nameOf(id))) or "Repost next", primary = true,
        -- a press would be refused while another request holds the line
        off = not (id and D.AuctionOpen() and D.Post.Ready()),
        -- posts inside this click, at most one item
        onClick = ns.Guard(function()
            local ok, words = auctionCall("RepostNext")
            S.said = type(words) == "string" and { text = words, role = ok and "GOOD" or "WARN" } or nil
            Tab.Refresh()
            ns.Debounce("rules tab expired", 1, function() Tab.Refresh() end, "rules tab expired")
        end, "rules tab repost"),
    } })
    local words, role = "", "LABEL"
    if S.said then
        words, role = S.said.text, S.said.role
    elseif id then
        local key = repostKey()
        words = "One item for each click" .. (key and (", or press " .. key) or "") .. "."
    elseif foot.unsure then
        words = "The last post had no answer. Your auctions are being read to see if it went up."
    elseif count > 0 then
        words = "Nothing to repost right now. Collect your mail, or check the items being held."
    end
    -- The button is as wide as its item's name, so the words start where it ends.
    local b = V.expFoot.buttons and V.expFoot.buttons[1]
    if b then
        V.expHint:ClearAllPoints()
        V.expHint:SetPoint("LEFT", b, "RIGHT", 14, 0)
        V.expHint:SetPoint("RIGHT", V.expired, "RIGHT", -EDGE, 0)
    end
    V.expHint:SetText(words)
    ink(V.expHint, role)
end

local function paintExpired(rows)
    local list, was, now = {}, 0, 0
    foot.unsure = false
    for _, r in ipairs(rows) do
        local line = type(r) == "table" and expiredLine(r) or nil
        if line then
            list[#list + 1] = line
            was, now = max(was, line.was or 0), max(now, line.now or 0)
            foot.unsure = foot.unsure or r.unsure == true
        end
    end
    for _, col in ipairs(EXPIRED_COLS) do
        if col.id == "was" then col.min = D.MoneyWide(V.expired, was, D.Money) end
        if col.id == "now" then col.min = D.MoneyWide(V.expired, now, D.Money) end
    end
    V.expTable:SetRows(list, true)
    V.expEmpty:SetShown(#list == 0)
    foot.count, foot.next = #list, #list > 0 and auctionCall("NextExpired") or nil
    paintExpiredFoot()
end

D.OnAuction("Line", function()
    if visible() and S.view == "expired" and not V.missing then paintExpiredFoot() end
end, "rules tab repost line")

local function buildExpired(body)
    local view = CreateFrame("Frame", nil, body)
    view:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -BAR_H)
    view:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    view:Hide()
    V.expired = view
    V.expTable = D.Table(view, {
        head = EXPIRED_COLS, top = 8, bottom = 56,
        rowHeight = { line = 36 },
        make = { line = ns.Guard(makeExpired, "rules tab expired line") },
        fill = { line = ns.Guard(fillExpired, "rules tab expired line") },
        onEnter = ns.Guard(function(b, d)
            if type(d) ~= "table" or not d.itemID then return end
            GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(d.itemID)
            GameTooltip:Show()
        end, "rules tab expired tip"),
        onLeave = function(b) hideTip(b) end,
    })
    V.expEmpty = API.Text(view, "body", "CENTER")
    ink(V.expEmpty, "LABEL")
    V.expEmpty:SetPoint("CENTER", V.expTable.view, "CENTER", 0, 0)
    V.expEmpty:SetText("Nothing has expired. Auctions that end unsold are listed here, so you can post them again.")
    V.expFoot = D.Footer(view, {})
    V.expHint = text(view, "small", "LABEL")
    V.expHint:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 320, 20)
    V.expHint:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -EDGE, 20)
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------

local function paintBar(expired)
    V.chipRules.SetOn(S.view == "rules")
    V.chipExpired.SetOn(S.view == "expired")
    V.chipExpired.text:SetText(expired > 0 and ("Expired " .. expired) or "Expired")
    V.chipExpired.FitWidth()
    local on, why = true, nil
    if ns.Sell.Active then on, why = ns.Sell.Active() end
    local off = ns.Opt("ah.rules") == false
    V.turnOn:SetShown(off)
    V.state:ClearAllPoints()
    if off then
        V.state:SetPoint("RIGHT", V.turnOn, "LEFT", -12, 0)
    else
        V.state:SetPoint("TOPRIGHT", V.body, "TOPRIGHT", -EDGE, -18)
    end
    if not on then
        V.state:SetText(why or "Rules don't set prices right now.")
        ink(V.state, "WARN")
    elseif S.view == "rules" then
        V.state:SetText("Rules set the price on the Sell tab. A price you type always wins.")
        ink(V.state, "LABEL")
    else
        V.state:SetText("")
    end
end

paint = function()
    if not V.body or V.missing then return end
    local rows = expiredRows()
    paintBar(#rows)
    V.rulesView:SetShown(S.view == "rules")
    V.expired:SetShown(S.view == "expired")
    if S.view == "expired" then
        paintExpired(rows)
    else
        paintList()
        paintEditor()
        paintItems()
    end
    syncDrop()
end

function Tab.Refresh()
    if visible() then paint() end
end

local function show(view)
    if S.view == view then return end
    S.view, S.said = view, nil
    paint()
end

local function build(page)
    local body = CreateFrame("Frame", nil, page)
    body:SetAllPoints(page)
    V.body = body
    if not (D.Has("stack") and D.Has("table") and D.Has("footer") and D.Has("why")) then
        V.missing = true
        local fs = API.Text(body, "body", "CENTER")
        fs:SetPoint("CENTER", body, "CENTER", 0, 0)
        fs:SetText("This DaylightUI version is missing pieces the Rules tab needs.")
        ink(fs, "LABEL")
        return
    end

    V.chipRules = API.Chip(body, "Rules")
    V.chipRules.FitWidth()
    V.chipRules:SetPoint("TOPLEFT", body, "TOPLEFT", EDGE, -12)
    V.chipRules:SetScript("OnClick", ns.Guard(function() show("rules") end, "rules tab view"))
    V.chipExpired = API.Chip(body, "Expired")
    V.chipExpired.FitWidth()
    V.chipExpired:SetPoint("LEFT", V.chipRules, "RIGHT", 6, 0)
    V.chipExpired:SetScript("OnClick", ns.Guard(function() show("expired") end, "rules tab view"))
    V.state = text(body, "small", "LABEL", nil, "RIGHT")
    V.turnOn = API.Button(body, "Switch rules on", 24)
    V.turnOn.FitWidth()
    V.turnOn:SetPoint("TOPRIGHT", body, "TOPRIGHT", -EDGE, -11)
    V.turnOn:SetScript("OnClick", ns.Guard(function()
        if not ns.SetOpt("ah.rules", true) then ns.Print("that can't be changed right now.") end
        Tab.Refresh()
    end, "rules tab switch on"))

    local rulesView = CreateFrame("Frame", nil, body)
    rulesView:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -BAR_H)
    rulesView:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    V.rulesView = rulesView
    local left = CreateFrame("Frame", nil, rulesView)
    left:SetPoint("TOPLEFT", rulesView, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", rulesView, "BOTTOMLEFT", 0, 0)
    left:SetWidth(LEFT_W)
    V.list = D.Stack(left, { top = 0, bottom = 12 })
    local right = CreateFrame("Frame", nil, rulesView)
    right:SetPoint("TOPRIGHT", rulesView, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", rulesView, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(RIGHT_W)
    V.right = right
    local mid = CreateFrame("Frame", nil, rulesView)
    mid:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
    mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
    for _, side in ipairs({ "LEFT", "RIGHT" }) do
        local rule = API.Rule(mid, true)
        rule:SetPoint("TOP" .. side, mid, "TOP" .. side, 0, -4)
        rule:SetPoint("BOTTOM" .. side, mid, "BOTTOM" .. side, 0, 12)
    end
    buildEditor(mid)

    V.find = API.Input(right, { search = true, hint = "Add an item by name", itemNames = true, onChange = function(typed)
        ns.Call(function()
            local words = string.match(typed or "", "^%s*(.-)%s*$")
            if words == S.find then return end
            if S.find == "" then bagNames = nil end
            S.find = words
            if words ~= "" then gatherNames() end
            if visible() then paintItems() end
        end, "rules tab find")
    end })
    D.LinkBox(V.find, "rules")
    V.find:SetPoint("TOPLEFT", right, "TOPLEFT", EDGE, -8)
    V.find:SetPoint("TOPRIGHT", right, "TOPRIGHT", -EDGE, -8)
    V.find:SetScript("OnEnterPressed", ns.Guard(function()
        local first = S.find ~= "" and findItems(S.find)[1]
        if first then addItem(first) else V.find:ClearFocus() end
    end, "rules tab find"))
    V.items = D.Stack(right, { top = 42, bottom = 12 })

    buildExpired(body)

    -- The cursor is only watched while the tab shows.
    body:SetScript("OnShow", ns.Guard(function()
        ns.On("CURSOR_CHANGED", onCursor, "rules tab cursor")
        syncDrop()
    end, "rules tab shown"))
    body:SetScript("OnHide", ns.Guard(function()
        ns.Off("CURSOR_CHANGED", onCursor)
        if V.drop then V.drop:Hide() end
        S.said = nil
    end, "rules tab hidden"))
end

local function fill()
    if V.missing then return end
    follow()
    if not S.draft and Rules.Groups()[1] then load(Rules.Groups()[1]) end
    paint()
end

local added = D.AddTab("rules", "Rules", { build = build, fill = fill })

---------------------------------------------------------------------------
-- For the other files
---------------------------------------------------------------------------

function Tab.Ready()
    return added and V.body ~= nil and not V.missing and D.AuctionOpen()
end

local function open(go)
    if not Tab.Ready() then return false end
    S.view = "rules"
    if not D.ShowTab("rules") then return false end
    paint()
    go()
    return true
end

function Tab.Open(ruleID)
    local g = Rules.Groups()[Rules.GroupOfRule(ruleID) or 0]
    if not g then return false end
    return open(function() if S.group ~= g then pick(g) end end)
end

function Tab.New(itemID)
    return open(function() begin("copper", itemID) end)
end

function Tab.ShowExpired()
    if not Tab.Ready() then return false end
    S.view = "expired"
    if not D.ShowTab("rules") then return false end
    paint()
    return true
end

---------------------------------------------------------------------------
-- Staying current
---------------------------------------------------------------------------

ns.Listen("RulesChanged", function()
    follow()
    Tab.Refresh()
end, "rules tab rules")

ns.Listen("InventoryChanged", function() bagNames = nil end, "rules tab bag names")

local function soon()
    if not visible() then return end
    ns.Debounce("rules tab refresh", 0.5, function() Tab.Refresh() end, "rules tab refresh")
end
for _, signal in ipairs({ "PricesUpdated", "CraftCostsChanged", "InventoryChanged", "AuctionsChanged", "RuleItemLoaded" }) do
    ns.Listen(signal, soon, "rules tab " .. signal)
end
ns.Listen("SettingsChanged", function(path) if path == "ah.rules" then soon() end end, "rules tab setting")
D.OnAuction("Owned", soon, "rules tab auctions")
D.OnAuction("WindowClosed", function() S.said = nil end, "rules tab closed")

D.Style(function()
    if not V.body then return end
    for fs, role in pairs(inks) do ink(fs, role) end
    Tab.Refresh()
end, "rules tab style")

ns.Probe.Register("rulestab", function(add)
    add("added: %s, built: %s, showing: %s, view: %s", tostring(added), tostring(V.body ~= nil), tostring(visible()), S.view)
    add("editing: %s, unsaved: %s; names known for typing: %d; expired rows: %d", tostring(S.name), tostring(S.touched),
        #names + #(bagNames or {}), #expiredRows())
end)
