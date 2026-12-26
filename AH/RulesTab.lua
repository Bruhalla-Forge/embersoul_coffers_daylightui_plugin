-- EmberSoul Coffers: the Rules tab in DaylightUI's auction window (GPL-3.0, see Core.lua).
--
-- Two views, picked with the chips at the top:
--   Rules    left: the player's rules and which rule each item type follows. New rule has
--            the ready-made ones; they are listed on the page while there is no rule yet.
--            Middle: the editor. Right: the items with the picked rule, added by typing a
--            name, Shift-clicking or dropping an item.
--   Expired  what came back unsold (ns.Auctions keeps the list), what can go up again
--            first, and what each would be posted at now. A click picks the row Repost
--            posts, else it is the next one: one item for each press. The x takes a line off.
-- The tab is there with selling rules switched off too: rules then set no prices, and
-- the bar says so and offers to switch them on.
--
-- The editor works on a copy (S.draft, and S.types: the item types the rule is for).
-- Nothing changes until Save, which makes the Sell tab decide again (RulesChanged,
-- AH/SellRules.lua).
--
-- My auctions gets the link "Repost 3 expired" while there is something to repost.
--
--   ns.RulesTab.Ready() -> bool     the tab is in the window and can be shown
--   ns.RulesTab.Open(ruleID)        shows a rule in the editor
--   ns.RulesTab.New(itemID)         starts a new rule; itemID follows it once it's saved
--   ns.RulesTab.ShowExpired()       the Expired view
--   ns.RulesTab.Refresh()           paints again if the tab is showing
-- Listens to AuctionsChanged for the Expired view.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Rules, Kit = ns.API, ns.D, ns.Rules, ns.Kit
local Tab = ns.RulesTab

local floor, max, min = math.floor, math.max, math.min

local EDGE = Kit.EDGE
local BAR_H = 44            -- the chips' row
local LEFT_W, RIGHT_W = 270, 270
local LABEL_W = 118         -- the editor's labels
local PICK_W, WIDE_W = 176, 270
local UNIT_X = LABEL_W + PICK_W + Kit.GAP   -- the number beside a dropdown

local V = {}                -- the page's pieces, once built
local S = {                 -- what the page shows
    view = "rules",
    group = nil,            -- the saved rule group in the editor (the saved table itself)
    draft = nil,            -- the copy being edited, nil = there is no rule
    name = "",
    types = {},             -- { [item type or "default"] = true }: what the copy is used for
    savedTypes = {},        -- the same as it is saved
    touched = false,        -- the copy differs from what is saved
    forItem = nil,          -- itemID that takes a new rule once it is saved
    before = nil,           -- the group shown before a new rule was started
    added = nil,            -- a line about the item added last
    pick = nil,             -- Expired: the saved entry of the row picked for Repost
    said = nil,             -- { text, role }: the last answer on the Expired view
}

local paint                 -- defined under Painting

local function coins(copper) return D.Money(copper, { pad = true }) end
local function visible() return V.body ~= nil and V.body:IsVisible() end

---------------------------------------------------------------------------
-- Text and colors
---------------------------------------------------------------------------

local inks = {}             -- font string -> role, or ACCENT
local ACCENT = "accent"

local function ink(fs, role)
    inks[fs] = role
    if role == ACCENT then return fs:SetTextColor(API.Accent()) end
    Kit.Ink(fs, role)
end

local function text(parent, size, role, words, justify)
    local fs = Kit.Text(parent, size, justify)
    ink(fs, role)
    if words then fs:SetText(words) end
    return fs
end

-- Words in one color inside a text. Money in them goes back to it after its own color.
local function tint(role, words)
    local c = API.Colors()[role]
    local code = string.format("|cff%02x%02x%02x", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5))
    return code .. words:gsub("|r", "|r" .. code) .. "|r"
end

-- The small arrow of words that open a menu.
local arrows = {}
local function arrow(parent)
    local a = API.Icon(parent, "ui-chevron.png", 9, API.Colors().LABEL)
    arrows[#arrows + 1] = a
    a:SetVertexColor(API.Accent())
    return a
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
-- Item types
---------------------------------------------------------------------------

-- Every choice of Use it for, in its order.
local TYPES = {}
for i, c in ipairs(Rules.CATEGORIES) do TYPES[i] = c end
TYPES[#TYPES + 1] = { key = "default", name = "Everything else" }

local function copyOf(set)
    local out = {}
    for k in pairs(set) do out[k] = true end
    return out
end

local function sameSet(a, b)
    for _, t in ipairs(TYPES) do
        if (a[t.key] == true) ~= (b[t.key] == true) then return false end
    end
    return true
end

-- The names in a set, "Everything else" last. plain: without it.
local function typeNames(set, plain)
    local out = {}
    for _, t in ipairs(TYPES) do
        if set[t.key] and not (plain and t.key == "default") then out[#out + 1] = t.name end
    end
    return out
end

local function typeRuleID(key)
    if key == "default" then return Rules.DefaultRuleID() end
    return Rules.CategoryRuleID(key)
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
    if S.group ~= group then S.added = nil end
    S.group, S.forItem, S.before, S.touched = group, nil, nil, false
    S.draft = Rules.Normalize(Rules.Get(group.ruleID))
    S.name = group.name or ""
    S.types, S.savedTypes = Rules.TypesOf(group.ruleID), Rules.TypesOf(group.ruleID)
end

-- Back to a rule that is there, or to the empty page.
local function backTo(group)
    group = group and indexOf(group) and group or Rules.Groups()[1]
    if group then return load(group) end
    letGo()
    S.group, S.draft, S.name, S.touched, S.forItem, S.before, S.added = nil, nil, "", false, nil, nil, nil
    S.types, S.savedTypes = {}, {}
end

local function start(templateKey, itemID)
    letGo()
    S.before = S.group or S.before
    S.group, S.forItem, S.added = nil, itemID, nil
    S.draft = Rules.FromTemplate(templateKey)
    local t = Rules.GetTemplate(templateKey)
    S.name = Rules.NextName(not itemID and t and t.name or nil)
    S.types, S.savedTypes = {}, {}
    S.touched = false
end

local function differs()
    if not S.group then return true end
    if S.name ~= (S.group.name or "") or not sameSet(S.types, S.savedTypes) then return true end
    local saved = Rules.Normalize(Rules.Get(S.group.ruleID))
    for k in pairs(Rules.BASE) do
        if k ~= "name" and saved[k] ~= S.draft[k] then return true end
    end
    return false
end

-- After the saved rules changed: the editor follows, unless it holds unsaved work. Item
-- types given elsewhere are taken over even then, where the copy didn't change them.
local function follow()
    if S.group and not indexOf(S.group) then return backTo() end
    if not S.group then return end
    if not S.touched then return load(S.group) end
    local now = Rules.TypesOf(S.group.ruleID)
    for _, t in ipairs(TYPES) do
        if (S.types[t.key] == true) == (S.savedTypes[t.key] == true) then S.types[t.key] = now[t.key] end
    end
    S.savedTypes = now
    S.touched = differs()
end

local function save()
    if not S.draft then return false end
    local gi = S.group and indexOf(S.group)
    -- each step below signals RulesChanged, and follow() then loads what is saved
    local forItem, types = S.forItem, copyOf(S.types)
    S.touched = false
    local ok
    if gi then
        ok = Rules.SaveGroup(gi, S.name, S.draft)
    else
        gi = Rules.CreateGroup(S.name, S.draft)
        ok = gi ~= nil
    end
    if not ok then
        S.touched = true
        ns.Print("rules can't be saved right now.")
        return false
    end
    S.group = Rules.Groups()[gi]
    if forItem then Rules.SetItemGroup(forItem, gi) end
    Rules.SetTypes(S.group.ruleID, types)
    load(S.group)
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
        V.find.Put("")
        paint()
    end)
end

local function begin(templateKey, itemID)
    leave(function()
        start(templateKey, itemID)
        V.find.Put("")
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

-- After a change in the editor. The item list shows what the unsaved copy would do.
local function changed()
    S.touched = differs()
    paintEditor()
    ns.Debounce("rules tab items", 0.2, function() if visible() then paintItems() end end, "rules tab items")
end

local function change(field, value)
    if not S.draft or S.draft[field] == value then return end
    S.draft[field] = value
    changed()
end

---------------------------------------------------------------------------
-- Lines of the two side lists
---------------------------------------------------------------------------

local function fontSize(fs)
    local _, high = fs:GetFont()
    return type(high) == "number" and high > 0 and high or 13
end

-- A clickable line: name, a smaller line under it, up to two values on the right or one
-- with the arrow of a menu, and for items an icon and an x. Pooled by D.Stack, one kind
-- with an icon and one without.
local function makeCell(parent, withIcon)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.wash = b:CreateTexture(nil, "BACKGROUND")
    b.wash:SetAllPoints(b)
    b.wash:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.hi = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.hi:SetAllPoints(b)
    b.hi:SetColorTexture(1, 1, 1, 0.06)
    b.hi:Hide()
    b.value = text(b, "body", "LABEL", nil, "RIGHT")
    b.value2 = text(b, "small", "LABEL", nil, "RIGHT")
    b.name = text(b, "body", "VALUE")
    b.sub = text(b, "small", "LABEL")
    b.x = 10
    if withIcon and D.ItemIcon(b, 28) then
        b.edge:SetPoint("LEFT", b, "LEFT", 0, 0)
        b.x = 38
    end
    if withIcon then
        b.remove = Kit.Cross(b, function()
            if b.spec and b.spec.onRemove then b.spec.onRemove() end
        end, "Take it off this rule", "rules tab remove")
        b.remove:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    else
        b.arrow = arrow(b)
        b.arrow:SetPoint("RIGHT", b, "RIGHT", -6, 0)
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
            Kit.Tip(self, spec.name, spec.tip)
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

-- spec: name, sub, value, value2, picked, onClick(line), menu (value has the arrow), tip;
-- items: itemID, onRemove
local function cell(stack, spec, key)
    local isItem = spec.itemID ~= nil
    local high, low = fontSize(V.ruler.body), fontSize(V.ruler.small)
    local b = stack:Piece(isItem and "coffersItem" or "coffersLine", isItem and makeItem or makePlain,
        spec.sub and max(40, floor(high + low) + 14) or max(26, floor(high) + 12), spec.sub and 2 or 0, key)
    b.spec = spec
    b.wash:SetShown(spec.picked == true)
    if spec.picked then API.PaintAccent(b.wash, 0.22) end
    API.Light(b.hi, spec.onClick ~= nil and b:IsMouseOver() == true, true)
    local right = isItem and (spec.onRemove and -24 or 0) or spec.menu and -20 or -8
    if b.remove then b.remove:SetShown(spec.onRemove ~= nil) end
    if b.arrow then b.arrow:SetShown(spec.menu == true) end
    local up, down = floor(low / 2) + 2, -floor(high / 2) - 2     -- the middles of two lines
    b.value:ClearAllPoints()
    b.value:SetPoint("RIGHT", b, "RIGHT", right, spec.value2 and up or 0)
    b.value:SetText(spec.value or "")
    ink(b.value, spec.valueRole or "LABEL")
    b.value2:SetShown(spec.value2 ~= nil)
    b.value2:SetText(spec.value2 or "")
    ink(b.value2, "LABEL")
    b.value2:ClearAllPoints()
    b.value2:SetPoint("RIGHT", b, "RIGHT", right, down)
    -- The name keeps at least half of the line.
    b.value:SetWidth(0)
    local most = floor(stack:Width() / 2)
    if b.value:GetUnboundedStringWidth() > most then b.value:SetWidth(most) end
    b.name:ClearAllPoints()
    b.sub:ClearAllPoints()
    b.name:SetPoint("LEFT", b, "LEFT", b.x, spec.sub and up or 0)
    b.name:SetPoint("RIGHT", b, "RIGHT", right - (spec.value and (min(most, b.value:GetUnboundedStringWidth()) + 8) or 0), spec.sub and up or 0)
    b.sub:SetPoint("LEFT", b, "LEFT", b.x, down)
    b.sub:SetPoint("RIGHT", b, "RIGHT", right - (spec.value2 and (b.value2:GetUnboundedStringWidth() + 8)
        or spec.value and spec.sub and not isItem and (min(most, b.value:GetUnboundedStringWidth()) + 8) or 0), down)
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

-- What D.Stack keeps free at its right lies past the column, so the lines end where
-- everything else in it does. Only a scroll bar gets that room.
local function setLong(list, long)
    list.long = long
    list.host:SetPoint("BOTTOMRIGHT", list.host:GetParent(), "BOTTOMRIGHT", long and -4 or D.EDGE_ROOM - (EDGE - 10), 0)
end

-- A side list in its column.
local function sideList(column, top)
    local host = CreateFrame("Frame", nil, column)
    host:SetPoint("TOPLEFT", column, "TOPLEFT", EDGE - 10, 0)
    local list = D.Stack(host, { top = top, bottom = 12, side = 10 })
    list.host, list.around = host, top + 12
    setLong(list, false)
    return list
end

-- Whether the drawn lines are longer than what is seen of them.
local function isLong(list, pieces)
    local first, last = pieces[1], pieces[#pieces]
    local top, bottom = first and first:GetTop(), last and last:GetBottom()
    return top ~= nil and bottom ~= nil and top - bottom > list.host:GetHeight() - list.around + 0.5
end

-- fill(list) draws the lines, and again when a scroll bar came or went.
local function draw(list, fill)
    local at, was = list:Scrolled(), list.long == true
    local function once(long)
        setLong(list, long)
        list:Begin()
        fill(list)
        return isLong(list, list:End())
    end
    if once(was) ~= was and once(not was) and was then once(true) end   -- only the narrow way fits its scroll bar
    list:ScrollTo(at)
end

-- A few small words under a list, in line with the names above them.
local function makeNote(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.text = text(f, "small", "LABEL")
    f.text:SetWordWrap(true)
    f.text:SetSpacing(2)
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 10, 0)
    return f
end
local function note(stack, words, key)
    local w, ruler = max(1, stack:Width() - 20), V.ruler.wrap
    ruler:SetWidth(w)
    ruler:SetText(words)
    local high = ruler:GetStringHeight()
    ruler:SetText("")
    local f = stack:Piece("coffersNote", makeNote, max(14, math.ceil(high or 0)), 8, key)
    f.text:SetWidth(w)
    f.text:SetText(words)
end

---------------------------------------------------------------------------
-- Left: the rules, and which one an item type follows
---------------------------------------------------------------------------

local function ruleNameOf(id)
    local g = Rules.Groups()[Rules.GroupOfRule(id) or 0]
    return g and g.name or nil
end

-- The menu of an item type, or of everything else.
local function pickFor(owner, key)
    local isDefault = key == "default"
    local keys, words = { "none" }, {}
    if isDefault then
        words.none = "No rule: DaylightUI's price"
    else
        words.none = "As everything else (" .. (ruleNameOf(Rules.DefaultRuleID()) or "no rule") .. ")"
    end
    for _, g in ipairs(Rules.Groups()) do
        if g.ruleID and Rules.Get(g.ruleID) and not words[g.ruleID] then
            keys[#keys + 1] = g.ruleID
            words[g.ruleID] = g.name
        end
    end
    API.Menu(owner, keys, words, typeRuleID(key) or "none", ns.Guard(function(chosen)
        local id = chosen ~= "none" and chosen or nil
        local ok
        if isDefault then ok = Rules.SetDefault(id or false) else ok = Rules.SetCategoryRule(key, id) end
        if not ok then ns.Print("rules can't be changed right now.") end
    end, "rules tab type pick"), 220)
end

local function newMenu(owner)
    local keys, words = { "head" }, { head = "Start from a ready-made rule" }
    for _, t in ipairs(Rules.TEMPLATES) do
        keys[#keys + 1] = t.key
        words[t.key] = t.name .. "   " .. tint("LABEL", Rules.TemplateLine(t))
    end
    API.Menu(owner, keys, words, nil, ns.Guard(function(key) begin(key) end, "rules tab new"), 340, { titles = { head = true } })
end

-- The heading Your rules, with the words that open the menu above.
local function makeHead(parent)
    local f = Kit.Section(parent)
    f.arrow = arrow(f)
    f.arrow:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 6)
    f.Put("Your rules", nil, { link = { text = "New rule", onClick = newMenu } })
    f.link:ClearAllPoints()
    f.link:SetPoint("RIGHT", f.arrow, "LEFT", -5, 0)
    return f
end

local function underWords(rule)
    return (Rules.UnderText(Rules.Normalize(rule)):gsub("^Go ", ""))
end

-- What a rule is used for, at the right of its line, and the same as a sentence.
local function usedFor(g)
    local names, n = typeNames(Rules.TypesOf(g.ruleID)), type(g.items) == "table" and #g.items or 0
    local items = n > 0 and (n == 1 and "1 item" or n .. " items") or nil
    if #names == 0 then return items or "Not used yet", nil, nil end
    return #names == 1 and names[1] or #names .. " types", items and "+ " .. items,
        #names > 1 and "Used for " .. Kit.Names(names) .. "." or nil
end

local function fillList(s)
    local groups = Rules.Groups()
    s:Piece("coffersHead", makeHead, 22, 12, "head")
    for _, g in ipairs(groups) do
        local rule = Rules.Get(g.ruleID)
        local value, value2, uses = usedFor(g)
        cell(s, {
            name = g.name, sub = rule and underWords(rule) or "Its settings are missing. Save it again.",
            subRole = not rule and "WARN" or nil, value = value, value2 = value2,
            picked = S.group == g, tip = rule and { Rules.Sentence(rule), uses } or nil,
            onClick = function() if S.group ~= g then pick(g) end end,
        }, g.ruleID)
    end
    if #groups == 0 then
        note(s, "None yet, so every item keeps DaylightUI's price.", "none")
        s:Section("Ready-made rules")
        for _, t in ipairs(Rules.TEMPLATES) do
            cell(s, {
                name = t.name, sub = Rules.TemplateLine(t), tip = { Rules.Sentence(t.fields), "Click to make a rule from it." },
                onClick = function() begin(t.key) end,
            }, "t:" .. t.key)
        end
    end
    s:Section("Which rule applies")
    for _, t in ipairs(TYPES) do
        local own = ruleNameOf(typeRuleID(t.key))
        if own or t.key == "default" then
            cell(s, { name = t.name, value = own or "DaylightUI's price", valueRole = own and ACCENT or "LABEL",
                menu = #groups > 0, onClick = #groups > 0 and function(b) pickFor(b, t.key) end or nil }, "c:" .. t.key)
        end
    end
    note(s, "An item's own rule comes first, then its type's, then the one for everything else.", "order")
end

---------------------------------------------------------------------------
-- Middle: the editor
---------------------------------------------------------------------------

local EMPTY = Rules.FromTemplate("quick")     -- what the grey editor shows while there is no rule
local NO_RULE = "Start with a ready-made rule on the left."

local function editorRow(label)
    local row = CreateFrame("Frame", nil, V.form)
    row:SetHeight(Kit.H)
    row.label = text(row, "body", "LABEL", label)
    row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.shown = true
    V.rows[#V.rows + 1] = row
    return row
end

local function place(piece, row, x, w)
    piece:SetPoint("LEFT", row, "LEFT", x, 0)
    if w then piece:SetWidth(w) end
end

-- choices: { { value, text }, ... } of one field of the rule as a dropdown.
local function choiceRow(label, field, choices)
    local row = editorRow(label)
    local items = {}
    for i, c in ipairs(choices) do items[i] = { key = c[1], text = c[2] } end
    row.pick = Kit.Pick(row, { w = PICK_W, menuW = PICK_W, where = "rules tab " .. field,
        items = function() return items end,
        current = function() return (S.draft or EMPTY)[field] end,
        onPick = function(value) change(field, value) end })
    place(row.pick, row, LABEL_W)
    return row
end

-- A percent box beside a dropdown. Out-of-range numbers are brought in when the player
-- leaves the box.
local function percentBox(row, field, most)
    local box = API.Input(row, { numeric = true, justify = "CENTER", maxLetters = 3, onChange = function(typed)
        ns.Call(function()
            local n = tonumber(typed)
            if n and S.draft then change(field, max(0, min(most, floor(n)))) end
        end, "rules tab percent")
    end })
    place(box, row, UNIT_X, 52)
    box.after = text(row, "body", "LABEL", "%")
    box.after:SetPoint("LEFT", box, "RIGHT", 8, 0)
    V.boxes[#V.boxes + 1] = box
    box:HookScript("OnEditFocusLost", ns.Guard(function()
        if S.draft then box:SetText(tostring(S.draft[field])) end
    end, "rules tab percent"))
    function box.Paint(show, d)
        box:SetShown(show)
        box.after:SetShown(show)
        if show and not box:HasFocus() then box:SetText(tostring(d[field])) end
    end
    return box
end

-- Gold, silver and copper boxes. DaylightUI's money field has no change callback,
-- so its edit boxes are listened to.
local function moneyBox(row, field)
    local money = API.Money(row)
    place(money, row, LABEL_W)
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
    function money.Paint(show, d)
        money:SetShown(show)
        if not show or money.Copper() == d[field] then return end
        for _, box in ipairs(boxes) do
            if box:HasFocus() then return end
        end
        filling = true
        money.Set(d[field])
        filling = false
    end
    return money
end

local function typeItems()
    local out, mine = {}, S.group and S.group.ruleID
    for i, t in ipairs(TYPES) do
        local id = typeRuleID(t.key)
        local other = id and id ~= mine and Rules.TypeRuleName(t.key)
        out[i] = { key = t.key, text = other and t.name .. "   " .. tint("LABEL", "now " .. other) or t.name }
    end
    return out
end

local function buildEditor(panel)
    V.rows, V.boxes = {}, {}
    local form = CreateFrame("Frame", nil, panel)
    form:SetPoint("TOPLEFT", panel, "TOPLEFT", EDGE, -11)
    form:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -EDGE, 56)
    V.form = form
    V.lead = text(form, "body", "VALUE", "No rule yet. Pick a ready-made one on the left to start.")
    V.lead:SetWordWrap(true)
    V.lead:SetPoint("TOPLEFT", form, "TOPLEFT", 0, -4)
    V.lead:SetPoint("RIGHT", form, "RIGHT", 0, 0)

    local row = editorRow("Name")
    V.name = API.Input(row, { maxLetters = 40, hint = "My rule", onChange = function(typed)
        ns.Call(function()
            local name = string.match(typed or "", "^%s*(.-)%s*$")
            if not S.draft or name == S.name then return end
            S.name = name
            S.touched = differs()
            paintEditor()
        end, "rules tab name")
    end })
    V.boxes[#V.boxes + 1] = V.name
    place(V.name, row, LABEL_W, WIDE_W)

    row = editorRow("Use it for")
    V.types = Kit.Pick(row, { w = WIDE_W, menuW = WIDE_W, where = "rules tab types", items = typeItems,
        checked = function(key) return S.types[key] == true end,
        label = function()
            local names = typeNames(S.types)
            return #names > 0 and table.concat(names, ", ") or "Only the items on the right"
        end,
        onPick = function(key)
            if not S.draft then return end
            S.types[key] = not S.types[key] or nil
            changed()
        end })
    place(V.types, row, LABEL_W)

    V.rMode = choiceRow("Price", "mode", { { "pct", "% under the cheapest" }, { "amt", "Under the cheapest by" }, { "match", "Usual price" } })
    V.pct = percentBox(V.rMode, "pct", 50)
    V.rAmount = editorRow("")
    V.amt = moneyBox(V.rAmount, "amt")

    V.rFloor = choiceRow("Never below", "floor", { { "none", "No floor" }, { "usual", "Part of the usual price" },
        { "fixed", "A price you set" }, { "cost", "Your cost, plus" }, { "vendor", "What a vendor pays" } })
    V.floorPct = percentBox(V.rFloor, "floorPct", 500)
    V.rFixed = editorRow("")
    V.floorFixed = moneyBox(V.rFixed, "floorFixed")
    V.rBelow = choiceRow("If below that", "below", { { "hold", "Hold it" }, { "floor", "Post at the floor" } })
    V.rEmpty = choiceRow("If nobody else sells", "empty", { { "usual", "Usual price" }, { "usual120", "Usual price + 20%" } })
    local hours = {}
    for i = 1, 3 do hours[i] = { i, Rules.Hours(i) .. " hours" } end
    V.rDur = choiceRow("How long", "dur", hours)

    V.why = Kit.NoteCard(form)
    V.foot = D.Footer(panel, {})
end

-- Rows that don't apply are left out, and the rest move up. -> px they take
local function placeRows(y)
    for _, row in ipairs(V.rows) do
        row:SetShown(row.shown)
        if row.shown then
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", V.form, "TOPLEFT", 0, -y)
            row:SetPoint("TOPRIGHT", V.form, "TOPRIGHT", 0, -y)
            y = y + Kit.ROW
        end
    end
    return y
end

-- What we know about an item the rule is for, for the example: one of its own, else one
-- in your bags of a type it has.
local bagIDs                -- nil: to be read
local function readBags()
    local seen = {}
    bagIDs = {}
    for _, slot in ipairs(ns.Inv.BagSlots() or {}) do
        if slot.itemID and not slot.bound and not seen[slot.itemID] then
            seen[slot.itemID] = true
            bagIDs[#bagIDs + 1] = slot.itemID
        end
    end
end
local function known(itemID)
    local info = Rules.Facts(itemID)
    if not (info.usual or info.lowest) then return nil end
    info.name = nameOf(itemID)
    return info
end
local function sample()
    for _, id in ipairs(S.group and S.group.items or {}) do
        local info = known(id)
        if info then return info end
    end
    if next(S.types) == nil then return nil end
    if not bagIDs then readBags() end
    for _, id in ipairs(bagIDs) do
        local cat = Rules.CategoryOf(id)
        if not Rules.GroupIndexOf(id) and (S.types[cat] or S.types.default and not Rules.CategoryRuleID(cat)) then
            local info = known(id)
            if info then return info end
        end
    end
    return nil
end

-- "Runecloth: cheapest 7s 80c, usual 8s 09c, it asks 7s 64c"
local function example(d)
    local at = sample() or { usual = 120000, lowest = 100000, cost = 95000, vendor = 20000 }
    local res = Rules.Price(d, at)
    local parts = { at.lowest and at.lowest > 0 and "cheapest " .. coins(at.lowest) or "nobody else sells it" }
    if at.usual then parts[#parts + 1] = "usual " .. coins(at.usual) end
    if d.floor == "cost" then parts[#parts + 1] = at.cost and "your cost " .. coins(at.cost) or "your cost isn't known" end
    if d.floor == "vendor" and at.vendor and at.vendor > 0 then parts[#parts + 1] = "a vendor pays " .. coins(at.vendor) end
    if res.status == "none" then
        parts[#parts + 1] = "no price yet"
    elseif res.hold then
        parts[#parts + 1] = "held, as it would ask " .. coins(res.price)
    else
        parts[#parts + 1] = "it asks " .. coins(res.price)
    end
    return (at.name or "For example") .. ": " .. table.concat(parts, ", ")
end

local function setOff(box, off)
    if box.SetOff then box.SetOff(off) else box:SetEnabled(not off) end
end

paintEditor = function()
    local empty = S.draft == nil
    local d = S.draft or EMPTY
    if not V.name:HasFocus() and V.name:GetText() ~= S.name then V.name:SetText(S.name) end
    V.pct.Paint(d.mode == "pct", d)
    V.rAmount.shown = d.mode == "amt"
    V.amt.Paint(d.mode == "amt", d)
    V.floorPct.Paint(d.floor == "usual" or d.floor == "cost", d)
    V.rFixed.shown = d.floor == "fixed"
    V.floorFixed.Paint(d.floor == "fixed", d)
    V.types.Paint()
    V.types.SetOff(empty, NO_RULE)
    for _, row in ipairs({ V.rMode, V.rFloor, V.rBelow, V.rEmpty, V.rDur }) do
        row.pick.Paint()
        row.pick.SetOff(empty, NO_RULE)
    end
    if not empty and d.floor == "none" then
        V.rBelow.pick.SetOff(true, "There is no floor, so nothing is below it.")
    end
    setOff(V.name, empty)
    setOff(V.pct, empty)
    setOff(V.floorPct, empty)
    for _, row in ipairs(V.rows) do ink(row.label, empty and "OFF" or "LABEL") end

    V.lead:SetShown(empty)
    local y = placeRows(empty and math.ceil(V.lead:GetStringHeight() or 16) + 20 or 0)
    V.why:SetShown(not empty)
    V.why:ClearAllPoints()
    V.why:SetPoint("TOPLEFT", V.form, "TOPLEFT", 0, -(y + 12))
    V.why:SetPoint("TOPRIGHT", V.form, "TOPRIGHT", 0, -(y + 12))
    if not empty then V.why:Set(Rules.Sentence(d) .. "\n\n" .. example(d)) end

    local can = Rules.CanEdit()
    if S.group or empty then
        V.foot:Set({
            { text = S.touched and "Save" or empty and "Save" or "Saved", primary = true, off = not (S.touched and can) or S.name == "",
              onClick = ns.Guard(function() save() paint() end, "rules tab save") },
            { text = "Undo changes", beside = true, off = not S.touched,
              onClick = ns.Guard(function() if S.group then load(S.group) end paint() end, "rules tab undo") },
            { text = "Delete", tone = "no", off = empty or not can, onClick = ns.Guard(delete, "rules tab delete") },
        })
    else
        V.foot:Set({
            { text = "Create rule", primary = true, off = not can or S.name == "",
              onClick = ns.Guard(function() save() paint() end, "rules tab save") },
            { text = "Cancel", onClick = ns.Guard(function() backTo(S.before) paint() end, "rules tab cancel") },
        })
    end
end

---------------------------------------------------------------------------
-- Right: the items with the picked rule
---------------------------------------------------------------------------

local function addItem(itemID)
    local gi = S.group and indexOf(S.group)
    if not gi or type(itemID) ~= "number" then return end
    V.find.Put("")
    local was = Rules.GroupIndexOf(itemID)
    if was == gi then
        S.added = nameOf(itemID) .. " has this rule already."
        return paintItems()
    end
    S.added = was and nameOf(itemID) .. " moved here from " .. tostring(Rules.Groups()[was].name) .. "." or nil
    if not Rules.SetItemGroup(itemID, gi) then
        S.added = nil
        ns.Print("rules can't be changed right now.")
    end
end

-- "and every item of the type Trade goods"
local function alsoWords(alone)
    local names = typeNames(S.types, true)
    local words
    if #names > 0 then words = "every item of the type" .. (#names > 1 and "s " or " ") .. Kit.Names(names) end
    if S.types.default then words = (words and words .. ", and " or "") .. "everything else without a rule" end
    if not words then return nil end
    return alone and words:gsub("^%l", string.upper) or "and " .. words
end

local function fillItems(s)
    local small = { size = 12, color = API.Colors().LABEL }
    local items = {}
    for _, id in ipairs(S.group and S.group.items or {}) do
        if type(id) == "number" then items[#items + 1] = { id = id, name = nameOf(id) } end
    end
    table.sort(items, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    if S.added then s:Text(S.added, small) end
    s:Section("Items with this rule", { value = tostring(#items) })
    for _, e in ipairs(items) do
        local res = Rules.Price(S.draft, Rules.Facts(e.id))
        local id = e.id
        cell(s, { itemID = id, name = e.name, sub = Rules.StatusText(res),
            subRole = (res.status == "hold" or res.status == "check") and "WARN" or "LABEL",
            onRemove = function()
                S.added = nil
                if not Rules.SetItemGroup(id, nil) then ns.Print("rules can't be changed right now.") end
            end }, "i:" .. id)
    end
    local also = alsoWords(#items == 0)
    if also then s:Text(also, small) end
    if not S.draft then
        s:Text("None yet.", small)
    elseif not S.group then
        s:Text(S.forItem and (nameOf(S.forItem) .. " follows this rule once you create it.")
            or "Create the rule first, then add items here.", small)
    elseif #items == 0 then
        s:Text((also and "No single items yet." or "None yet.") .. " Type a name above or drag an item here.", small)
    end
end

paintItems = function()
    V.find.SetOff(S.group == nil)
    draw(V.items, fillItems)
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
    { id = "gap", text = "", width = 12 },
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

-- What stands in the last column: where it is, and what else there is to know. rank orders the list; up to CAN_GO it can be posted.
-- more says it in full, for the tooltip and beside the grey button.
local CAN_GO = 3
local STATES = {
    ready = { rank = 1, text = "In your bags", role = "GOOD" },
    guess = { rank = 2, text = "In your bags, may have sold", role = "WARN",
        more = "It ended without a word on whether it sold. What you carry may be other ones." },
    check = { rank = 3, text = "In your bags, price to be checked", role = "LABEL", more = "Its price is checked before it goes up." },
    none = { rank = 4, text = "In your bags, no price", role = "WARN",
        more = "Nobody sells it and it has no usual price. Post it from Sell with a price of your own." },
    held = { rank = 5, role = "WARN" },
    unsure = { rank = 6, text = "In your bags, no answer yet", role = "WARN",
        more = "Its last post had no answer. Your auctions are being read to see if it went up." },
    mail = { rank = 7, text = "In your mail", role = "LABEL", more = "It's still in your mail. Collect it first." },
    cancelled = { rank = 7, text = "Cancelled, in your mail", role = "LABEL",
        more = "You cancelled it after it was undercut. Collect it from your mail first." },
    sold = { rank = 8, text = "Check your mail", role = "WARN", more = "It may have sold. Your mail has the gold or the item." },
    gone = { rank = 9, text = "Not in your bags", role = "LABEL", more = "It's in your mail, or gone." },
    closed = { rank = 9, text = "", role = "LABEL" },
}

local function stateOf(r, price)
    if not D.AuctionOpen() then return STATES.closed end
    if r.away then return r.guess and STATES.sold or r.cancelled and STATES.cancelled or STATES.mail end
    if not (r.inBags and type(r.key) == "string") then return STATES.gone end
    if r.unsure then return STATES.unsure end
    if price and price.held then return STATES.held end
    if not price or price.reason == "none" then return STATES.none end
    if r.guess then return STATES.guess end
    return price.unit and STATES.ready or STATES.check
end

-- One line of the view from a row of ns.Auctions.Expired(). The price is asked for the
-- row's own key, as the repost does: gear with a suffix has one for each.
local function expiredLine(r)
    local id = number(r.itemID)
    if not id then return nil end
    local price = D.AuctionOpen() and r.inBags and type(r.key) == "string" and D.Sell.Price(r.key) or nil
    local state = stateOf(r, price)
    local held = state == STATES.held and tostring(price.held)
    return { kind = "line", row = r, itemID = id, name = r.name or nameOf(id), qty = number(r.qty),
        was = number(r.unit) or number(r.each), now = price and number(price.about) or nil,
        ready = price ~= nil and price.unit ~= nil, rank = state.rank, role = state.role,
        state = held and "In your bags, held: " .. held or state.text,
        more = held and "Its rule holds it: " .. held .. "." or state.more }
end

local function makeExpired(b)
    if D.ItemIcon(b, 28) then b.edge:SetPoint("LEFT", b, "LEFT", 4, 0) end
    b.name = text(b, "body", "VALUE")
    b.qty = text(b, "body", "VALUE", nil, "RIGHT")
    b.was = text(b, "body", "LABEL", nil, "RIGHT")
    b.now = text(b, "body", "VALUE", nil, "RIGHT")
    b.state = text(b, "small", "LABEL")
    b.x = Kit.Cross(b, function()
        if b.data and b.data.row then auctionCall("Forget", b.data.row) end
    end, "Take it off this list", "rules tab expired remove")
    b.x:SetPoint("RIGHT", b, "RIGHT", -4, 0)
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
    b.was:SetText(d.was and coins(d.was) or "-")
    put(b.now, b, cols.now)
    b.now:SetText(d.now and coins(d.now) or "-")
    ink(b.now, d.ready and "VALUE" or "LABEL")
    put(b.state, b, cols.state)
    b.state:SetWidth(max(1, cols.state.w - X_ROOM))
    b.state:SetText(d.state)
    ink(b.state, d.role)
end

local function repostKey()
    local name = ns.KEY_BUTTONS and ns.KEY_BUTTONS.repostNext
    local key = name and GetBindingKey("CLICK " .. name .. ":LeftButton")
    return type(key) == "string" and key ~= "" and key or nil
end

-- The picked row with what is known now | nil.
local function pickedRow()
    if not S.pick then return nil end
    for _, r in ipairs(expiredRows()) do
        if r.entry == S.pick then return r end
    end
end

-- Posts inside this press, at most one item.
local function repost()
    local ok, words
    local row = pickedRow()
    if row then ok, words = auctionCall("Repost", row) else ok, words = auctionCall("RepostNext") end
    S.said = type(words) == "string" and { text = words, role = ok and "GOOD" or "WARN" } or nil
    Tab.Refresh()
    ns.Debounce("rules tab expired", 1, function() Tab.Refresh() end, "rules tab expired")
end

local BUTTON_GAP = 14       -- from the button to the words beside it

-- What the footer is painted for: how many lines, the picked line, the next row, and
-- whether a post is without an answer.
local foot = { count = 0 }
local function paintExpiredFoot()
    local picked, nextRow = foot.picked, foot.next
    local target = picked or type(nextRow) == "table" and number(nextRow.itemID) and nextRow or nil
    local stuck = picked ~= nil and picked.rank > CAN_GO
    V.expFoot:Set({ {
        text = target and "Repost " .. (target.name or nameOf(target.itemID)) or "Repost next", primary = true,
        -- a press would be refused while another request holds the line
        off = not (target and not stuck and D.AuctionOpen() and D.Post.Ready()),
        onClick = ns.Guard(repost, "rules tab repost"),
    } })
    local words, role = "", "LABEL"
    if S.said then
        words, role = S.said.text, S.said.role
    elseif stuck then
        words = picked.more or ""
    elseif target and D.AuctionOpen() and not D.Post.Ready() then
        words = "Waiting for the auction house..."
    elseif target then
        local key = not picked and repostKey()
        words = "One item for each press" .. (key and ", or press " .. key or "")
    elseif foot.unsure then
        words = "The last post had no answer. Your auctions are being read to see if it went up."
    elseif foot.count > 0 then
        words = "Nothing to repost right now. Collect your mail, or check the items being held."
    end
    -- The button is as wide as its item's name, so the words start where it ends, level
    -- with it.
    local b = V.expFoot.buttons and V.expFoot.buttons[1]
    V.expHint:ClearAllPoints()
    if b then
        V.expHint:SetPoint("LEFT", b, "RIGHT", BUTTON_GAP, 0)
        V.expHint:SetWidth(max(1, V.expired:GetWidth() - 2 * EDGE - b:GetWidth() - BUTTON_GAP))
    else
        V.expHint:SetPoint("BOTTOMLEFT", V.expired, "BOTTOMLEFT", 320, 20)
    end
    V.expHint:SetText(words)
    ink(V.expHint, role)
end

local function paintPick()
    foot.picked = nil
    local at
    for i, line in ipairs(V.expTable.rows) do
        if S.pick and line.row and line.row.entry == S.pick then at, foot.picked = i, line end
    end
    if not at then S.pick = nil end
    V.expTable:Pick(at)
    paintExpiredFoot()
end

local function paintExpired(rows)
    local list, was, now, where = {}, 0, 0, 0
    foot.unsure = false
    for i, r in ipairs(rows) do
        local line = type(r) == "table" and expiredLine(r) or nil
        if line then
            line.at = i
            list[#list + 1] = line
            was, now = max(was, line.was or 0), max(now, line.now or 0)
            where = max(where, Kit.Wide(line.state) + X_ROOM)
            foot.unsure = foot.unsure or r.unsure == true
        end
    end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.at < b.at
    end)
    for _, col in ipairs(EXPIRED_COLS) do
        if col.id == "was" then col.min = D.MoneyWide(V.expired, was, coins) end
        if col.id == "now" then col.min = D.MoneyWide(V.expired, now, coins) end
        if col.id == "state" then col.min = where end
    end
    V.expTable:SetRows(list, true)
    V.expEmpty:SetShown(#list == 0)
    foot.count, foot.next = #list, #list > 0 and auctionCall("NextExpired") or nil
    paintPick()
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
        onClick = ns.Guard(function(_, d)
            if type(d) ~= "table" or not d.row then return end
            S.pick, S.said = S.pick ~= d.row.entry and d.row.entry or nil, nil
            paintPick()
        end, "rules tab expired pick"),
        onEnter = ns.Guard(function(b, d)
            if type(d) ~= "table" or not d.itemID then return end
            GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(d.itemID)
            if d.more then
                local c = API.Colors()[d.role] or API.Colors().TEXT
                GameTooltip:AddLine(D.TipLine(d.more), c[1], c[2], c[3], true)
            end
            GameTooltip:Show()
        end, "rules tab expired tip"),
        onLeave = function(b) hideTip(b) end,
    })
    V.expEmpty = API.Text(view, "body", "CENTER")
    ink(V.expEmpty, "LABEL")
    V.expEmpty:SetPoint("LEFT", V.expTable.view, "LEFT", 60, 0)
    V.expEmpty:SetPoint("RIGHT", V.expTable.view, "RIGHT", -60, 0)
    V.expEmpty:SetText("Nothing has expired. Auctions that end unsold are listed here, so you can post them again.")
    V.expFoot = D.Footer(view, {})
    V.expHint = text(view, "small", "LABEL")
    V.expHint:SetWordWrap(true)
end

---------------------------------------------------------------------------
-- The link on My auctions
---------------------------------------------------------------------------

local mineLink = D.MineLink({
    text = function()
        local rows = auctionCall("ToRepost")
        local n = type(rows) == "table" and #rows or 0
        return n > 0 and "Repost " .. n .. " expired" or nil
    end,
    onClick = function() Tab.ShowExpired() end,
    tip = "They are back in your bags. Choose what goes up again, one item for each press.",
})

local function mineSoon()
    if not mineLink or D.Tab() ~= "auctions" then return end
    ns.Debounce("repost link", 0.3, mineLink.Paint, "repost link")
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
        draw(V.list, fillList)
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
    S.view, S.said, S.pick = view, nil, nil
    paint()
end

local function build(page)
    local body = CreateFrame("Frame", nil, page)
    body:SetAllPoints(page)
    V.body = body
    if not (D.Has("stack") and D.Has("table") and D.Has("footer")) then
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
    V.ruler = { body = Kit.Text(left, "body"), small = Kit.Text(left, "small"), wrap = Kit.Text(left, "small") }
    V.ruler.wrap:SetPoint("TOPLEFT", left, "TOPLEFT", 0, 0)
    V.ruler.wrap:SetWordWrap(true)
    V.ruler.wrap:SetSpacing(2)
    V.ruler.wrap:SetAlpha(0)
    V.list = sideList(left, 0)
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

    V.find = Kit.Finder(right, { hint = "Add an item by name", tab = "rules", where = "rules tab find", onPick = addItem })
    V.find:SetPoint("TOPLEFT", right, "TOPLEFT", EDGE, -11)
    V.find:SetPoint("TOPRIGHT", right, "TOPRIGHT", -EDGE, -11)
    V.items = sideList(right, 42)

    buildExpired(body)

    -- The cursor is only watched while the tab shows.
    body:SetScript("OnShow", ns.Guard(function()
        ns.On("CURSOR_CHANGED", onCursor, "rules tab cursor")
        syncDrop()
    end, "rules tab shown"))
    body:SetScript("OnHide", ns.Guard(function()
        ns.Off("CURSOR_CHANGED", onCursor)
        if V.drop then V.drop:Hide() end
        S.said, S.pick, S.added = nil, nil, nil
    end, "rules tab hidden"))
end

local function fill()
    if V.missing then return end
    follow()
    if not S.draft then backTo() end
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
    S.view, S.pick = "expired", nil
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

ns.Listen("InventoryChanged", function() bagIDs = nil end, "rules tab bags")

local function soon()
    mineSoon()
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
    for _, a in ipairs(arrows) do a:SetVertexColor(API.Accent()) end
    Tab.Refresh()
end, "rules tab style")

ns.Probe.Register("rulestab", function(add)
    add("added: %s, built: %s, showing: %s, view: %s", tostring(added), tostring(V.body ~= nil), tostring(visible()), S.view)
    add("editing: %s, unsaved: %s; expired rows: %d; link on My auctions: %s", tostring(S.name), tostring(S.touched),
        #expiredRows(), tostring(mineLink ~= nil))
end)
