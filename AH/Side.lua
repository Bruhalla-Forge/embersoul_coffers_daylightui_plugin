-- EmberSoul Coffers: the window beside the auction house (GPL-3.0, see Core.lua).
--
-- Docked to the right of DaylightUI's auction window, on every tab, with six views:
--   shopping  what is left to buy, in the groups of the Shopping page
--   price     one item: what to do with it, its price history and the numbers for it
--   deals     items under the player's Deal price that sell every day
--   watch     DaylightUI's favorites from the Buy tab with their prices
--   craft     the best things to make
--   today     what needs the player now, and today's auction gold
-- Each view is built the first time it shows and guarded by itself: an error in one leaves
-- the others working.
--
-- Buy, Sell and My auctions each remember their view (side.buy, side.sell, side.auctions).
-- Other tabs keep the one on screen. On the Shopping tab Price stands in for Shopping, as the
-- list is there already. The x closes the window, a small button left of the Coffers button
-- opens it again (side.open), and side.on = false takes both away. The price history's range
-- is side.days.
--
-- Nothing in here buys, posts or cancels. A click on an item opens it on Buy.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Kit = ns.API, ns.D, ns.Data, ns.Kit
local Shopping, Maths, Todo, Window = ns.Shopping, ns.Maths, ns.Todo, ns.Window

if not (D.Has("stack") and D.Has("itemicon")) then return end

local WIDTH, EDGE = 300, Kit.EDGE
local INSIDE = WIDTH - 2 * EDGE
local CHIP_W, CHIP_GAP = 86, 5
local TOP = 112                  -- the first line under the views
local FOOT = 48                  -- from the bottom to the line over the footer
local SAID_H = 18
local WASH = 6                   -- how far a row reaches past its words at both sides
local ICON = 28
local MAIN_W = 153               -- the green button, wider for a longer name
local MOST = 10                  -- deals and crafts
local LIST_TAB = "cofferslist"
local PICTURE = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\side.png"
local SEP, DOT = "  \194\183  ", " \194\183 "
local TIMES = "\195\151"
local WHERE = "side window"
local OFF_ROLE = "OFF"

local ORDER = { "shopping", "price", "deals", "watch", "craft", "today" }
local NAMES = { shopping = "Shopping", price = "Price", deals = "Deals", watch = "Watchlist", craft = "Craft", today = "Today" }
local SLOTS = { buy = true, sell = true, auctions = true }      -- the tabs with a view of their own

local views = {}                 -- key -> V: { key, build = fn(V), fill = fn(V), live = true: it looks for deals and crafts }
local side, icon                 -- D.Side and D.HeaderIcon
local panel                      -- { frame, chips, title, close, rule, error }
local current                    -- the view on screen
local atTab                      -- the tab it was chosen for
local stale = true               -- the window was shut since the last fill
local noRoom                     -- why there is no room for it | nil

local ink = Kit.Ink

local function num(v)
    if ns.IsSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

-- Below 1,000 as it is: 4.5 sold a day keeps its half.
local function many(n) return n >= 1000 and Kit.Count(n) or tostring(n) end

-- Money, its smaller coins with two digits so that the rows line up.
local function coins(copper, opts)
    opts = opts or {}
    opts.pad = true
    return D.Money(copper, opts)
end

local function plain(copper) return coins(copper, { color = false }) end

local soon                       -- fills the shown view again in a moment

---------------------------------------------------------------------------
-- Which view
---------------------------------------------------------------------------

local function viewFor(tab)
    local v = current
    if SLOTS[tab] then v = ns.Opt("side." .. tab) end
    if not NAMES[v] then v = SLOTS[tab] and ns.DEFAULTS.side[tab] or "shopping" end
    if tab == LIST_TAB and v == "shopping" then v = "price" end
    return v
end

local function pick(key)
    local tab = D.Tab()
    if tab == LIST_TAB and key == "shopping" then return end
    current = key
    if SLOTS[tab] and ns.Opt("side." .. tab) ~= key then ns.SetOpt("side." .. tab, key) end
    side.Fill()
end

---------------------------------------------------------------------------
-- The item Price is about
---------------------------------------------------------------------------

local last = {}                  -- { id, key }: the last item looked at here, on Buy or on Sell

local function look(itemID, key)
    itemID = num(itemID)
    if not itemID or last.id == itemID and last.key == key then return end
    last.id, last.key = itemID, key
    if current == "price" or current == "shopping" then soon() end
end

local function openOnBuy()
    local open = D.Tab() == "buy" and D.Buy.Open()
    return open and num(open.itemID) or nil, open and open.key or nil
end

local function priceItem()
    local id, key = openOnBuy()
    if id then return id, key end
    local r = D.Tab() == "sell" and D.Sell.Picked()
    if type(r) == "table" and num(r.itemID) then return r.itemID, r.key end
    return last.id, last.key
end

-- Opens an item on Buy; what went wrong stands above the footer.
local function openItem(V, itemID)
    look(itemID)
    local ok, why = D.OpenOnBuy(itemID)
    V.Say(not ok and why or nil)
end

---------------------------------------------------------------------------
-- Rows. One kind for every list: { icon, quality, name, sub, brief = { shorter subs }, subRole, news, value, valueRole,
-- under, underRole, middle = true: the value stands in the middle of the row (for a list whose subs are all short),
-- picked, tip = fn(b), onClick = fn(b), onRight = fn(b),
-- cross = { fn, tip }, plus = { fn, title, tip } }
---------------------------------------------------------------------------

local NEWS_H = 14
local BAND_H, BAND_LEFT, BAND_RIGHT = 36, WASH + 32, 24      -- a recipe's header, and what is free beside its words

local function holdsItem() return GetCursorInfo() ~= nil end

local function rowScripts(b)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.hi = b:CreateTexture(nil, "BACKGROUND", nil, 2)
    b.hi:SetColorTexture(1, 1, 1, 0.06)
    b.hi:SetAlpha(0)
    b.hi:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.hi:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", WASH, 0)
    b:SetScript("OnEnter", ns.Guard(function(self)
        local d = self.data
        if d.onClick or d.onRight then API.Light(self.hi, true) end
        if d.tip then d.tip(self) end
    end, WHERE .. " row"))
    b:SetScript("OnLeave", ns.Guard(function(self)
        API.Light(self.hi, false)
        Kit.HideTip(self)
    end, WHERE .. " row"))
    -- An item let go over a row is for DaylightUI's Sell tab, not a click on the row.
    b:SetScript("OnMouseDown", function(self) self.dropped = holdsItem() end)
    b:SetScript("OnClick", ns.Guard(function(self, button)
        local d = self.data
        if self.dropped then return end
        local fn = button == "RightButton" and d.onRight or button ~= "RightButton" and d.onClick
        if fn then fn(self) end
    end, WHERE .. " row click"))
end

local function makeLine(parent)
    local b = CreateFrame("Button", nil, parent)
    rowScripts(b)
    b.wash = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.wash:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.wash:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.wash:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", WASH, 0)
    D.ItemIcon(b, ICON)
    b.name = Kit.Text(b, "body")
    b.sub = Kit.Text(b, "small")
    b.news = Kit.Text(b, "small")
    b.value = Kit.Text(b, "body", "RIGHT")
    b.under = Kit.Text(b, "small", "RIGHT")
    b.cross = Kit.Cross(b, function() b.data.cross.fn() end, function() return b.data.cross.tip end, WHERE .. " x")
    b.plus = API.Button(b, "+", 23)
    b.plus:SetWidth(24)
    b.plus:SetScript("OnClick", ns.Guard(function() b.data.plus.fn() end, WHERE .. " plus"))
    Kit.AddTip(b.plus, function() return b.data.plus.title end, function() return b.data.plus.tip end, WHERE .. " plus")
    return b
end

local function wide(fs) return math.ceil(num(fs:GetUnboundedStringWidth()) or 0) end

local function addLine(s, d)
    local b = s:Piece("line", makeLine, 37 + (d.news and NEWS_H or 0), d.gap or 2, d.key)
    b.data = d
    local w = b:GetWidth()
    local right = d.cross and 24 or d.plus and 29 or 0
    local left = WASH + ICON + 8
    b.wash:SetShown(d.picked == true)
    if d.picked then API.PaintAccent(b.wash, 0.18) end
    API.Light(b.hi, false, true)
    b.edge:ClearAllPoints()
    b.edge:SetPoint("TOPLEFT", b, "TOPLEFT", WASH, -5)
    D.SetItemIcon(b, d.icon, d.quality)
    b.name:SetText(d.name)
    b.sub:SetText(d.sub or "")
    b.value:SetText(d.value or "")
    b.under:SetText(d.under or "")
    b.news:SetText(d.news or "")
    ink(b.name, "VALUE")
    ink(b.sub, d.subRole or "LABEL")
    ink(b.news, d.newsRole or "LABEL")
    ink(b.value, d.valueRole or "VALUE")
    ink(b.under, d.underRole or "LABEL")

    local money = wide(b.value)
    for _, fs in ipairs({ b.name, b.sub, b.value, b.under, b.news }) do fs:ClearAllPoints() end
    b.value:SetPoint("RIGHT", b, "TOPRIGHT", -right, d.middle and -19 or -11)
    b.under:SetPoint("RIGHT", b, "TOPRIGHT", -right, -27)
    b.name:SetPoint("LEFT", b, "TOPLEFT", left, -11)
    b.name:SetPoint("RIGHT", b, "TOPRIGHT", -right - money - 8, -11)
    b.sub:SetPoint("LEFT", b, "TOPLEFT", left, -27)
    local room = right + (d.under and wide(b.under) + 8 or d.middle and money + 8 or 0)
    b.sub:SetPoint("RIGHT", b, "TOPRIGHT", -room, -27)
    for _, brief in ipairs(d.brief or {}) do
        if wide(b.sub) <= w - left - room then break end
        b.sub:SetText(brief)
    end
    b.news:SetPoint("LEFT", b, "TOPLEFT", left, -41)
    b.news:SetPoint("RIGHT", b, "TOPRIGHT", -right, -41)

    b.cross:SetShown(d.cross ~= nil)
    b.cross:ClearAllPoints()
    b.cross:SetPoint("RIGHT", b, "TOPRIGHT", 4, -19)
    b.plus:SetShown(d.plus ~= nil)
    b.plus:ClearAllPoints()
    b.plus:SetPoint("RIGHT", b, "TOPRIGHT", 0, -19)
    return b
end

-- A recipe's header: a faint band with its number, what is still to buy, and what there is to
-- say about it: { icon, name, lines = { text, ... }, value, cross, tip, onClick, onRight }
local function makeBand(parent)
    local b = CreateFrame("Button", nil, parent)
    rowScripts(b)
    b.ground = b:CreateTexture(nil, "BACKGROUND")
    b.ground:SetColorTexture(1, 1, 1, 0.06)
    b.ground:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.ground:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", WASH, 0)
    D.ItemIcon(b, 24)
    b.edge:SetPoint("LEFT", b, "LEFT", WASH, 0)
    b.name = Kit.Text(b, "body")
    b.name:SetMaxLines(2)
    b.subs = {}
    b.value = Kit.Text(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "TOPRIGHT", -BAND_RIGHT, -11)
    b.cross = Kit.Cross(b, function() b.data.cross.fn() end, function() return b.data.cross.tip end, WHERE .. " x")
    b.cross:SetPoint("RIGHT", b, "RIGHT", 4, 0)
    return b
end

local function sizeOf(fs, else_)
    local _, size = fs:GetFont()
    return num(size) or else_
end

local function bandRoom(s) return s:Width() - BAND_LEFT - BAND_RIGHT end

-- The amount is always on the first line. A name that doesn't fit beside it goes on below.
local function addBand(s, d)
    local b = s:Piece("band", makeBand, BAND_H, 8, d.key)
    b.data = d
    API.Light(b.hi, false, true)
    D.SetItemIcon(b, d.icon, nil)
    b.name:SetText(d.name)
    b.value:SetText(d.value or "")
    ink(b.name, "VALUE")
    ink(b.value, "VALUE")

    local body, more = sizeOf(b.name, 13), 0
    local room = bandRoom(s) - (d.value and wide(b.value) + 8 or 0)
    local wrap = wide(b.name) > room
    b.name:SetWordWrap(wrap)
    b.name:SetWidth(room)
    b.name:SetPoint("TOPLEFT", b, "TOPLEFT", BAND_LEFT, -11 + body / 2)
    if wrap then more = math.max(0, math.ceil((num(b.name:GetStringHeight()) or body) - body)) end

    local step
    for i = 1, math.max(#d.lines, #b.subs) do
        local fs = b.subs[i] or Kit.Text(b, "small")
        b.subs[i] = fs
        step = step or math.max(NEWS_H, sizeOf(fs, 12) + 2)
        fs:SetShown(d.lines[i] ~= nil)
        fs:SetText(d.lines[i] or "")
        ink(fs, "LABEL")
        local y = -26 - more - (i - 1) * step
        fs:SetPoint("LEFT", b, "TOPLEFT", BAND_LEFT, y)
        fs:SetPoint("RIGHT", b, "TOPRIGHT", -BAND_RIGHT, y)
    end
    more = more + math.max(0, #d.lines - 1) * (step or 0)
    b:SetHeight(BAND_H + more)
    s:Gap(more)
end

local function makeHead(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.section = Kit.Section(b)
    b.section:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", WASH, 0)
    b.section:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    return b
end

local function addHead(s, text, value, gap, grey)
    local b = s:Piece("head", makeHead, 22, gap or 10, "head:" .. text)
    b.section.Put(text, value, { ink = grey and OFF_ROLE or "LABEL" })
    if grey then ink(b.section.text, OFF_ROLE) end
end

-- A label with something at its right: { name, value, valueRole, link = fn, tip = fn(b), big, line, key }
local function makeFact(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:EnableMouse(true)
    b:SetScript("OnEnter", ns.Guard(function(self)
        if self.data.tip then self.data.tip(self) end
    end, WHERE .. " line"))
    b:SetScript("OnLeave", ns.Guard(Kit.HideTip, WHERE .. " line"))
    b.line = API.Rule(b)
    b.line:SetPoint("TOPLEFT", b, "TOPLEFT", WASH, 0)
    b.line:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
    b.name = Kit.Text(b, "body")
    b.name:SetPoint("LEFT", b, "LEFT", WASH, 0)
    b.value = Kit.Text(b, "body", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.small = Kit.Text(b, "small", "RIGHT")
    b.small:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.link = Kit.Link(b, "", function() b.data.link() end, nil, WHERE .. " link")
    b.link:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    return b
end

local function addFact(s, d)
    local b = s:Piece("fact", makeFact, d.line and 30 or 23, d.gap or 2, d.key or d.name)
    b.data = d
    b.line:SetShown(d.line == true)
    b.name:SetText(d.name)
    ink(b.name, d.nameRole or "LABEL")
    local at = d.link and b.link or d.money and b.value or b.small
    b.link:SetShown(at == b.link)
    b.value:SetShown(at == b.value)
    b.small:SetShown(at == b.small)
    if at == b.link then
        b.link.Put(d.value)
    else
        at:SetText(d.value or "")
        ink(at, d.valueRole or "LABEL")
    end
    b.name:SetPoint("RIGHT", at, "LEFT", -8, 0)
end

local function makeWords(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.text = D.Text(b, "small", "LEFT")
    b.text:SetWordWrap(true)
    b.text:SetJustifyV("TOP")
    b.text:SetSpacing(3)
    b.text:SetPoint("TOPLEFT", b, "TOPLEFT", WASH, 0)
    return b
end

local function addWords(s, text, role, gap)
    local b = s:Piece("words", makeWords, 14, gap or 4, "words")
    b.text:SetWidth(b:GetWidth() - WASH)
    b.text:SetText(D.TipLine(text))
    ink(b.text, role or "LABEL")
    local h = math.ceil(num(b.text:GetStringHeight()) or 14)
    b:SetHeight(h)
    s:Gap(h - 14)
end

-- Puts a view's list: above the footer and the line that may stand there, and with a scroll
-- bar (long) a little further in, so that the bar stays inside the window.
local function placeList(V)
    V.body:SetPoint("BOTTOMRIGHT", V.host, "BOTTOMRIGHT", -EDGE + (V.long and 0 or D.EDGE_ROOM), FOOT + 4 + (V.raised and SAID_H or 0))
end

-- Fills a view's list. It counts as long as soon as the line above the footer would make it so:
-- that line comes and goes without a fill.
local function fillList(V, fn)
    D.FillStack(V.stack, function(long)
        V.long = long
        placeList(V)
    end, fn, V.raised and 0 or SAID_H)
end

---------------------------------------------------------------------------
-- What the views have in common: a line on top, a list, a footer
---------------------------------------------------------------------------

-- opts: from = y of the list, link = { text, fn, tip } at the bottom right, main = { fn, tip } a
-- green button at the bottom left
local function frameView(V, opts)
    local h = V.host
    V.title = Kit.Text(h, "body")
    V.title:SetPoint("TOPLEFT", h, "TOPLEFT", EDGE, -TOP)
    V.right = Kit.Text(h, "small", "RIGHT")
    V.right:SetPoint("RIGHT", h, "TOPLEFT", WIDTH - EDGE, -TOP - 7)
    V.title:SetPoint("RIGHT", V.right, "LEFT", -8, 0)

    local rule = API.Rule(h)
    rule:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", EDGE, FOOT)
    rule:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -EDGE, FOOT)
    V.said = Kit.Text(h, "small")
    V.said:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", EDGE, FOOT + 5)
    V.said:SetPoint("RIGHT", h, "RIGHT", -EDGE, 0)
    V.note = Kit.Text(h, "small")
    V.note:SetPoint("LEFT", h, "BOTTOMLEFT", EDGE, 23)
    if opts.link then
        V.link = Kit.Link(h, opts.link.text, opts.link.fn, opts.link.tip, WHERE .. " link")
        V.link:SetPoint("RIGHT", h, "BOTTOMRIGHT", -EDGE, 23)
        V.note:SetPoint("RIGHT", V.link, "LEFT", -8, 0)
    else
        V.note:SetPoint("RIGHT", h, "BOTTOMRIGHT", -EDGE, 23)
    end
    if opts.main then
        local b = API.Button(h, "", 27)
        b:SetPoint("LEFT", h, "BOTTOMLEFT", EDGE, 23)
        b.text:SetWordWrap(false)
        b.text:ClearAllPoints()
        b.text:SetPoint("LEFT", b, "LEFT", 8, 0)
        b.text:SetPoint("RIGHT", b, "RIGHT", -8, 0)
        b.text:SetJustifyH("CENTER")
        b:SetMotionScriptsWhileDisabled(true)     -- its tooltip says why it is off
        API.MainButton(b, true)
        b:SetScript("OnClick", ns.Guard(function() if not V.why then opts.main.fn() end end, WHERE .. " button"))
        Kit.AddTip(b, function() return b.text:GetText() end, function() return V.why or opts.main.tip end, WHERE .. " button")
        V.main = b
    end
    if opts.from then
        local body = CreateFrame("Frame", nil, h)
        body:SetPoint("TOPLEFT", h, "TOPLEFT", EDGE - WASH, -opts.from)
        V.body = body
        placeList(V)
        V.stack = D.Stack(body, { top = 0, bottom = 0, side = 0 })
    end

    -- what: the button's words, or nil to leave them; why: it is off for this reason
    function V.PutMain(text, why)
        V.why = why
        V.main.text:SetText(text)
        V.main:SetWidth(math.max(MAIN_W, math.min(wide(V.main.text) + 24, INSIDE - V.link:GetWidth() - 14)))
        V.main.SetOff(why ~= nil)
    end
    -- One line above the footer: an answer to the last click, until the next one.
    function V.PutSaid(text, role)
        V.said:SetText(text or "")
        ink(V.said, role or "WARN")
        V.raised = text ~= nil
        if V.body then placeList(V) end
    end
    function V.Say(text)
        V.answer = text
        V.PutSaid(text)
    end
end

local function paintFrame(V, title, right, note)
    V.title:SetText(title or "")
    ink(V.title, "VALUE")
    V.right:SetText(right or "")
    ink(V.right, OFF_ROLE)
    V.note:SetText(note or "")
    ink(V.note, OFF_ROLE)
    V.PutSaid(V.answer)
end

---------------------------------------------------------------------------
-- Tooltips and menus of items
---------------------------------------------------------------------------

-- The game's tooltip of an item with lines of ours, at the left: the window is at the screen's right.
local function itemTip(b, itemID, lines)
    GameTooltip:SetOwner(b, "ANCHOR_LEFT")
    GameTooltip:SetItemByID(itemID)
    if #lines > 0 then
        GameTooltip:AddLine(" ")
        Kit.AddLines(lines)
    end
    GameTooltip:Show()
end

local function addToList(V, itemID)
    V.Say(not Shopping.Add(itemID, 1) and "Nothing can be saved right now." or nil)
end

local ITEM_WORDS = { buy = "Open it on Buy", add = "Add to shopping list", prices = "Open it on Prices" }

local function itemMenu(V, b, itemID)
    Kit.HideTip(b)
    API.Menu(b, { "buy", "add", "prices" }, ITEM_WORDS, nil, ns.Guard(function(key)
        if key == "buy" then return openItem(V, itemID) end
        if key == "add" then return addToList(V, itemID) end
        Window.Open("prices", { itemID = itemID })
    end, WHERE .. " item menu"), 190, { atCursor = true })
end

---------------------------------------------------------------------------
-- Shopping
---------------------------------------------------------------------------

local function shoppingSub(r)
    local sub = r.missing .. " to get"
    if r.none then return sub .. ", nobody is selling it", "WARN" end
    if not r.unit then return sub .. ", no price yet" end
    if r.source == "usual" then return sub .. ", usual " .. plain(r.unit) end
    local over = ""
    if r.over then
        local c, floor = API.Colors().WARN, math.floor
        over = string.format("  |cff%02x%02x%02x+%d%%|r", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5), r.over)
    end
    return sub .. ", " .. plain(r.unit) .. " each" .. over
end

-- What is on its way, and what there is that doesn't count for the list.
local function shoppingNews(r)
    local bits = {}
    if (r.coming or 0) > 0 then bits[1] = r.coming .. " in the mail" end
    for _, n in ipairs(r.notCounted or {}) do
        bits[#bits + 1] = n.count .. (n.bought and " bought by " or " on ") .. n.name .. ", not counted"
    end
    return bits[1] and table.concat(bits, SEP) or nil
end

local function addRecipe(V, s, e)
    addBand(s, { key = "recipe" .. e.index, icon = e.icon or 134400, name = e.name .. " " .. TIMES .. e.count,
        lines = ns.ShopTab.RecipeLines(e, bandRoom(s)),
        value = e.cost and coins(e.cost) or nil,
        cross = { fn = function() Shopping.RemoveRecipe(e.index) end, tip = "Take the recipe off the list" },
        tip = function(b)
            if ns.ShopTab.RecipeTip then ns.ShopTab.RecipeTip(b, e, "ANCHOR_LEFT") end
        end,
        onClick = function(b) ns.ShopTab.RecipeMenu(b, e) end,
        onRight = function(b) ns.ShopTab.RecipeMenu(b, e) end })
end

local function buyClick(V, r)
    look(r.itemID)
    if r.vendor then return V.Say("A vendor sells " .. r.name .. ".") end
    local ok, why = Shopping.BuyItem(r.itemID)
    V.Say(not ok and why or nil)
    soon()
end

local function addShopping(V, s, r, open, shared)
    local whole = r.row or r
    local sub, role = shoppingSub(r)
    local brief
    if whole.vendor and Shopping.Group() ~= "where" then       -- there the heading says it
        sub, brief = sub .. ", from a vendor", { r.missing .. " to get, from a vendor" }
    end
    addLine(s, { key = "item" .. whole.itemID .. (shared or ""), icon = whole.icon, quality = whole.quality, name = whole.name,
        sub = sub, brief = brief, subRole = role, news = shoppingNews(whole), value = r.cost and coins(r.cost) or "-", picked = whole.itemID == open,
        cross = { fn = function() Shopping.Remove(whole.itemID) end,
                  tip = #whole.recipes > 1 and { "Take it off the list", "For every recipe that needs it." } or "Take it off the list" },
        tip = function(b) ns.ShopTab.ItemTip(b, whole, "ANCHOR_LEFT") end,
        onClick = function() buyClick(V, whole) end,
        onRight = function(b) ns.ShopTab.ItemMenu(b, whole, V.Say) end })
end

local function groupTotal(g)
    if g.total <= 0 and g.unpriced > 0 then return "no price yet" end
    return coins(g.total)
end

views.shopping = {
    build = function(V)
        frameView(V, { from = TOP + 20,
            main = { tip = "Opens it on the Buy tab with the amount filled in. You buy it there.",
                fn = function()
                    local ok, why = Shopping.BuyNext()
                    V.Say(not ok and why or nil)
                    look((openOnBuy()))
                    soon()
                end },
            link = { text = "Full list", tip = "The Shopping tab", fn = function()
                if not D.ShowTab(LIST_TAB) then Window.Open("shopping") end
            end } })
        V.update = Kit.Link(V.host, "Update prices", function()
            local ok, why = Shopping.SearchAll(ns.Guard(function() soon() end, WHERE .. " search"))
            V.Say(not ok and why or nil)
            soon()
        end, "Looks up today's lowest price for everything on the list.", WHERE .. " update")
        V.update:SetPoint("RIGHT", V.host, "TOPLEFT", WIDTH - EDGE, -TOP - 7)
        V.title:SetPoint("RIGHT", V.update, "LEFT", -8, 0)
        V.pick = API.Button(V.host, "Pick a recipe in What to make", 26)
        API.MainButton(V.pick, true)
        V.pick:SetScript("OnClick", ns.Guard(function() Window.Open("make") end, WHERE .. " pick a recipe"))
        V.pick:SetPoint("TOPLEFT", V.host, "TOPLEFT", EDGE, -TOP - 24)
    end,
    fill = function(V)
        local copper, count, unpriced = Shopping.Total()
        local recipes = Shopping.Recipes()
        local empty = count == 0 and #recipes == 0
        paintFrame(V, empty and "Nothing on your list yet" or count == 0 and "Nothing left to buy" or nil)
        V.pick:SetShown(empty)
        V.pick.FitWidth(120)
        V.body:SetPoint("TOPLEFT", V.host, "TOPLEFT", EDGE - WASH, -TOP - (empty and 60 or 20))

        local done, total = Shopping.Searching()
        V.update:SetShown(count > 0)
        V.update.Put(done and done .. " of " .. total or "Update prices")
        V.update.SetOff(done ~= nil, "Looking up the prices.")
        if count > 0 then
            -- With a large text or a large amount the words give way first, then silver and copper.
            local items = count .. (count == 1 and " item, " or " items, ")
            for _, words in ipairs({ items .. "about " .. coins(copper), items .. coins(copper), items .. coins(copper - copper % 10000) }) do
                V.title:SetText(words)
                if wide(V.title) <= INSIDE - V.update:GetWidth() - 8 then break end
            end
        end

        local open = openOnBuy()
        fillList(V, function(s)
            if empty then
                addHead(s, "Auction house", "-", 0, true)
                addHead(s, "From a vendor", "-", 24, true)
                return
            end
            if count == 0 then
                local all = true
                for _, e in ipairs(recipes) do all = all and e.state ~= "unread" and e.state ~= "removed" end
                if all then addWords(s, "You have it all, or it's in the mail.", nil, 0) end
                for _, e in ipairs(recipes) do addRecipe(V, s, e) end
                return
            end
            local first = true
            for _, g in ipairs(Shopping.Groups()) do
                local left, e = false, g.recipe
                for _, r in ipairs(g.rows) do left = left or r.missing > 0 end
                -- A recipe with everything there has nothing to buy; one that can't be read says why.
                if left or e and (e.state == "unread" or e.state == "removed") then
                    if e then addRecipe(V, s, e) else addHead(s, g.title, groupTotal(g), first and 0 or 10) end
                    first = false
                    for _, r in ipairs(g.rows) do
                        if r.missing > 0 then addShopping(V, s, r, open, e and "for" .. e.index) end
                    end
                end
            end
        end)

        if not V.answer then
            local unread
            for _, e in ipairs(recipes) do unread = unread or e.state == "unread" and e.name end
            if unread and Shopping.Group() ~= "recipe" and count > 0 then
                V.PutSaid(unread .. ": open its profession once", "LABEL")
            elseif unpriced > 0 and not done then
                V.PutSaid(unpriced .. " without a price", "LABEL")
            end
        end
        local r, why = Shopping.Upcoming()
        V.PutMain(r and "Next: " .. r.name or "Next", not r and why or nil)
    end,
}

---------------------------------------------------------------------------
-- Price
---------------------------------------------------------------------------

local RANGES = { 14, 30, 90 }
local FACT_H = 24
local FACTS = { "Lowest now", "Usual price", "This week", "Listed", "Sold a day", "You own", "On your shopping list", "Your cost",
                "Usually cheapest on" }

local function onList(itemID)
    for _, r in ipairs(Shopping.GetList()) do
        if r.itemID == itemID then return r.missing end
    end
    return nil
end

local function ownWords(itemID)
    local all, mine, tip = ns.Inv.Where(itemID), 0, {}
    local own = num((ns.Inv.GetOwned(itemID))) or 0
    for _, c in ipairs(all.chars) do
        if c.isMe then
            mine = c.count
            if c.bags > 0 then tip[#tip + 1] = { "In your bags", Kit.Count(c.bags) } end
            if c.bank > 0 then tip[#tip + 1] = { "In your bank", Kit.Count(c.bank) } end
        elseif c.count > 0 then
            tip[#tip + 1] = { "On " .. c.name, Kit.Count(c.count) }
        end
    end
    if own < 1 then return "none", { "None on any character." } end
    return Kit.Count(own) .. (own > mine and ", " .. (mine > 0 and Kit.Count(own - mine) .. " on others" or "on others") or ""), tip
end

local function rangeDays()
    local days = tonumber(ns.Opt("side.days"))
    for _, n in ipairs(RANGES) do if n == days then return n end end
    return ns.DEFAULTS.side.days
end

local function fillFacts(V, id)
    local values, tips, roles = {}, {}, {}
    if id then
        local g = Maths.Glance(id)
        local need = onList(id)
        local cost, how = ns.Cost.FloorCost(id)       -- as the selling rules and the warning on Sell take it
        local _, text, why, cheap = Maths.Weekdays(id)
        local days = Maths.Weekdays(id)
        values[1], values[2] = g.lowest and coins(g.lowest), g.usual and coins(g.usual)
        tips[1] = g.seenAt and "Seen " .. Maths.Ago(g.seenAt) .. "." or "No price seen yet."
        tips[2] = g.usual and "What it usually costs, from the prices seen before." or "Not enough prices yet."
        values[3] = g.trend and Kit.Percent(g.trend)
        tips[3] = g.trend and "How the usual price moved over the last 7 days." or "Needs a week of prices first."
        values[4], tips[4] = g.listed and Kit.Count(g.listed), g.listed and g.seenAt and "Seen " .. Maths.Ago(g.seenAt) .. "."
        values[5] = g.perDay and "~" .. many(g.perDay)
        tips[5] = g.perDay and "About how many sell each day." or "Needs a few days of prices first."
        values[6], tips[6] = ownWords(id)
        values[7] = need and Kit.Count(need) .. " to get" or "no"
        values[8] = cost and coins(cost)
        tips[8] = how == "craft" and "What its materials cost now. You haven't bought or made any yet."
            or cost and "What you paid for one, on average." or "You haven't bought any yet."
        values[9] = cheap and days[cheap].name
        tips[9] = text or why
    end
    for i, f in ipairs(V.facts) do
        f.value:SetText(values[i] or "-")
        f.tip = tips[i]
        ink(f.label, id and "LABEL" or OFF_ROLE)
        ink(f.value, id and "VALUE" or OFF_ROLE)
    end
end

-- What to do with it, in two lines | nil
local function advice(id, key)
    local a = ns.Tooltip.Suggest(id)
    local versions = key ~= nil and string.match(tostring(key), "^%d+$") == nil
    local first, role = a and a.text or "", a and a.role or "LABEL"
    local second = a and (a.sell and "If you sell it: " .. a.sell.text or a.why) or ""
    local tip = {}
    if a then
        tip = { a.text, a.why, a.note }
        if not a.why then tip = { a.text, a.note } end
        if a.sell then tip[#tip + 1] = "If you sell it: " .. a.sell.text .. (a.sell.why and ". " .. a.sell.why or "") end
    end
    if versions then
        second = "Counts every version of this item"
        tip[#tip + 1] = second .. "."
    end
    return first, role, second, #tip > 0 and tip or nil
end

views.price = {
    build = function(V)
        frameView(V, {
            main = { tip = "Puts one on your shopping list. Press again for one more.", fn = function()
                local id = priceItem()
                if id then addToList(V, id) end
            end },
            link = { text = "All prices", tip = "Opens the Prices page of the Coffers window.", fn = function()
                local id = priceItem()
                Window.Open("prices", id and { itemID = id } or nil)
            end } })
        local h = V.host
        local head = CreateFrame("Frame", nil, h)
        head:SetPoint("TOPLEFT", h, "TOPLEFT", EDGE, -TOP + 1)
        head:SetSize(INSIDE, 52)
        head:EnableMouse(true)
        ns.HookScript(head, "OnEnter", function(self)
            if V.item then itemTip(self, V.item, V.tip or {}) end
        end, WHERE .. " item")
        ns.HookScript(head, "OnLeave", Kit.HideTip, WHERE .. " item")
        D.ItemIcon(head, 30)
        head.edge:SetPoint("TOPLEFT", head, "TOPLEFT", 0, 0)
        head.name, head.first, head.second = Kit.Text(head, "body"), Kit.Text(head, "small"), Kit.Text(head, "small")
        V.head = head

        V.chart = ns.Charts.Line(h, { height = 190, legend = true, empty = "No prices seen yet" })
        V.chart:SetPoint("TOPLEFT", h, "TOPLEFT", EDGE, -168)
        V.chart:SetPoint("RIGHT", h, "RIGHT", -EDGE, 0)
        V.short = Kit.Text(h, "small", "CENTER")
        V.short:SetPoint("BOTTOM", V.chart, "BOTTOM", 0, 26)
        V.short:SetText("It grows each day this item is seen.")
        V.range = Kit.Pick(h, { w = 128, where = WHERE .. " range", current = rangeDays,
            items = function()
                local out = {}
                for i, n in ipairs(RANGES) do out[i] = { key = n, text = "Last " .. n .. " days" } end
                return out
            end,
            onPick = function(days)
                ns.SetOpt("side.days", days)
                side.Fill()
            end })
        V.range:SetPoint("TOPRIGHT", h, "TOPRIGHT", -EDGE, -165)
        V.range:SetFrameLevel(V.chart:GetFrameLevel() + 10)

        V.numbers = CreateFrame("Frame", nil, h)
        V.numbers:SetSize(INSIDE, #FACTS * FACT_H)
        V.facts = {}
        for i, words in ipairs(FACTS) do
            local f = CreateFrame("Frame", nil, V.numbers)
            f:SetPoint("TOPLEFT", V.numbers, "TOPLEFT", 0, -(i - 1) * FACT_H)
            f:SetSize(INSIDE, FACT_H)
            f:EnableMouse(true)
            f.label, f.value = Kit.Text(f, "body"), Kit.Text(f, "body", "RIGHT")
            f.label:SetPoint("LEFT", f, "LEFT", 0, 0)
            f.label:SetText(words)
            f.value:SetPoint("RIGHT", f, "RIGHT", 0, 0)
            f.value:SetPoint("LEFT", f.label, "RIGHT", 10, 0)
            Kit.AddTip(f, words, function() return f.tip or {} end, WHERE .. " number")
            V.facts[i] = f
        end
    end,
    fill = function(V)
        local id, key = priceItem()
        if V.item ~= id then V.answer = nil end
        V.item = id
        paintFrame(V)
        V.range.Paint()
        local h = V.head
        local name, icon2, quality
        if id then name, icon2, quality = Shopping.ItemInfo(id) end
        h.edge:SetShown(id ~= nil)
        h.icon:SetShown(id ~= nil)
        h.well:SetShown(id ~= nil)
        if id then D.SetItemIcon(h, icon2, quality) end
        local first, role, second = "Open an item on Buy, or pick one on Sell.", "LABEL", ""
        if id then first, role, second, V.tip = advice(id, key) end
        h.name:SetText(name or "No item yet")
        h.first:SetText(first)
        h.second:SetText(second)
        ink(h.name, id and "VALUE" or "LABEL")
        if role == "accent" then h.first:SetTextColor(API.Accent()) else ink(h.first, role) end
        ink(h.second, "LABEL")
        local above
        for _, fs in ipairs({ h.name, h.first, h.second }) do
            fs:ClearAllPoints()
            if above then
                fs:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -1)
            else
                fs:SetPoint("TOPLEFT", h, "TOPLEFT", id and 40 or 0, 1)
            end
            fs:SetPoint("RIGHT", h, "RIGHT", 0, 0)
            above = fs
        end

        V.chart:SetShown(id ~= nil)
        V.range:SetShown(id ~= nil)
        V.short:SetShown(false)
        V.numbers:SetPoint("TOPLEFT", V.host, "TOPLEFT", EDGE, id and -362 or -168)
        if id then
            local low, usual = Maths.PriceLines(id, rangeDays())
            V.chart:Set({
                { points = low, role = "accent", label = "Lowest" },
                { points = usual, role = "LABEL", label = "Usual", dashed = true, area = false },
            })
            V.short:SetShown(#low < 2)
            ink(V.short, "LABEL")
        end
        fillFacts(V, id)
        V.PutMain("Add to shopping list", not id and "Open an item on Buy, or pick one on Sell." or nil)
    end,
}

---------------------------------------------------------------------------
-- Deals
---------------------------------------------------------------------------

views.deals = {
    live = true,
    build = function(V) frameView(V, { from = TOP + 24 }) end,
    fill = function(V)
        local share = D.DealShare()
        local rows, state = Maths.Deals(MOST)
        paintFrame(V, "Under " .. share .. "% of the usual price", nil, "A full scan finds more")
        fillList(V, function(s)
            if state == "wait" then
                return addWords(s, "Looking through the prices.")
            elseif state == "early" then
                return addWords(s, "Deals show up after about three days of prices.")
            elseif #rows == 0 then
                return addWords(s, "Nothing that sells every day is this cheap right now.")
            end
            for _, d in ipairs(rows) do
                local sold, seen = "~" .. many(d.perDay) .. " a day", Maths.Ago(d.seenAt)
                addLine(s, { key = "deal" .. d.itemID, icon = d.icon, quality = d.quality, name = d.name, gap = 4,
                    sub = sold .. (d.listed and ", " .. many(d.listed) .. " listed" or "") .. ", " .. seen, brief = { sold .. ", " .. seen },
                    value = coins(d.low), under = d.pct .. "% of usual", underRole = "GOOD",
                    picked = d.itemID == openOnBuy(),
                    tip = function(b)
                        local lines = { { "Lowest now", coins(d.low) }, { "Usual price", coins(d.usual) }, { "Sold a day", "~" .. many(d.perDay) } }
                        if d.listed then lines[#lines + 1] = { "Listed", Kit.Count(d.listed) } end
                        lines[#lines + 1] = { "Seen", seen }
                        itemTip(b, d.itemID, lines)
                    end,
                    onClick = function() openItem(V, d.itemID) end,
                    onRight = function(b) itemMenu(V, b, d.itemID) end })
            end
        end)
    end,
}

---------------------------------------------------------------------------
-- Watchlist
---------------------------------------------------------------------------

views.watch = {
    build = function(V)
        frameView(V, { from = TOP + 24, link = { text = "All prices", tip = "Opens the Prices page of the Coffers window.",
            fn = function() Window.Open("prices") end } })
    end,
    fill = function(V)
        local list = D.Favorites() or {}
        paintFrame(V, "Your favorites", #list > 0 and "Price now" or nil, "Right-click an item on Buy to add it")
        fillList(V, function(s)
            if #list == 0 then return addWords(s, "No favorites yet.") end
            local open = openOnBuy()
            for _, id in ipairs(list) do
                local name, look2, quality = Shopping.ItemInfo(id)
                local g = Maths.Glance(id)
                addLine(s, { key = "watch" .. id, icon = look2, quality = quality, name = name, gap = 4,
                    sub = g.usual and "usual " .. plain(g.usual) or "no usual price yet",
                    value = g.listed == 0 and "none listed" or g.lowest and coins(g.lowest) or "-", valueRole = g.listed == 0 and "LABEL" or nil,
                    under = g.trend and Kit.Percent(g.trend) .. " this week" or nil, picked = id == open,
                    tip = function(b)
                        local lines = {}
                        if g.lowest then lines[1] = { "Lowest now", coins(g.lowest) } end
                        if g.usual then lines[#lines + 1] = { "Usual price", coins(g.usual) } end
                        if g.perDay then lines[#lines + 1] = { "Sold a day", "~" .. many(g.perDay) } end
                        if g.seenAt then lines[#lines + 1] = { "Seen", Maths.Ago(g.seenAt) } end
                        if not g.trend then lines[#lines + 1] = "The change this week needs a week of prices first." end
                        itemTip(b, id, lines)
                    end,
                    onClick = function() openItem(V, id) end,
                    onRight = function(b) itemMenu(V, b, id) end })
            end
        end)
    end,
}

---------------------------------------------------------------------------
-- Craft
---------------------------------------------------------------------------

local EARLY = { recipes = "Open each of your professions once, so Coffers knows your recipes.",
                prices = "No recipe has all of its prices yet. A full scan gets them.", days = "Needs a few days of prices first." }

local function makerOf(r)
    if r.charKey == Data.CharKey() then return "You" end
    for _, w in ipairs(r.who) do
        if w.charKey == r.charKey then return w.name end
    end
    return "?"
end

local function marginWords(share)
    local pct = share and math.floor(share * 100 + 0.5)
    return pct and (pct > 999 and ">999%" or pct .. "%") or nil
end

local function craftMenu(V, b, r)
    Kit.HideTip(b)
    local count, index = Shopping.OnList(r.recipeID, r.charKey)
    local keys = { "five", "make" }
    if index then table.insert(keys, 2, "off") end
    if r.itemID then
        keys[#keys + 1] = "buy"
        keys[#keys + 1] = "prices"
    end
    API.Menu(b, keys, { five = "Add the materials for 5", off = "Take it off the list (" .. count .. ")", make = "Open it in What to make",
                        buy = ITEM_WORDS.buy, prices = ITEM_WORDS.prices }, nil, ns.Guard(function(key)
        if key == "five" then
            V.Say(not Shopping.AddRecipe(r.recipeID, r.charKey, 5) and "Nothing can be saved right now." or nil)
        elseif key == "off" then
            local _, at = Shopping.OnList(r.recipeID, r.charKey)
            if at then Shopping.RemoveRecipe(at) end
        elseif key == "make" then
            Window.Open("make", { recipeID = r.recipeID, char = r.charKey })
        elseif key == "buy" then
            openItem(V, r.itemID)
        else
            Window.Open("prices", { itemID = r.itemID })
        end
    end, WHERE .. " craft menu"), 210, { atCursor = true })
end

local function craftTip(b, r, count)
    local lines = { { "Made by", makerOf(r) }, { "Materials", coins(r.cost) }, { "Sells for", coins(r.sell) },
                    { "Auction house cut", coins(r.cut) }, { "Profit each", coins(r.profit, { sign = true }) },
                    { "Sold a day", "~" .. many(r.perDay) } }
    if r.have > 0 then lines[#lines + 1] = { "You have", Kit.Count(r.have) } end
    if r.listed > 0 then lines[#lines + 1] = { "You have listed", Kit.Count(r.listed) } end
    if count > 0 then lines[#lines + 1] = { "On your shopping list", Kit.Count(count) } end
    if r.itemID then return itemTip(b, r.itemID, lines) end
    Kit.Tip(b, r.name, lines, "ANCHOR_LEFT")
end

views.craft = {
    live = true,
    build = function(V)
        frameView(V, { from = TOP + 24, link = { text = "What to make", tip = "Opens the page of the Coffers window.",
            fn = function() Window.Open("make") end } })
    end,
    fill = function(V)
        local rows, state, why = Maths.Crafts(MOST)
        paintFrame(V, "Best things to make", #rows > 0 and "Profit each" or nil, "+ adds its materials to your list")
        fillList(V, function(s)
            if state == "wait" then
                return addWords(s, "Working out your crafts.")
            elseif state == "early" then
                return addWords(s, EARLY[why] or EARLY.days)
            elseif #rows == 0 then
                return addWords(s, "Nothing you can make brings a profit right now.")
            end
            for _, r in ipairs(rows) do
                local count = Shopping.OnList(r.recipeID, r.charKey)
                local bits = { makerOf(r), "~" .. many(r.perDay) .. " a day",
                               count > 0 and count .. " on list" or r.have > 0 and "have " .. Kit.Count(r.have) or nil }
                addLine(s, { key = "craft" .. r.recipeID, icon = r.icon, quality = r.quality, name = r.name, gap = 4,
                    sub = table.concat(bits, SEP), brief = { table.concat(bits, DOT), table.concat(bits, DOT, 2) },
                    value = coins(r.profit, { sign = true, all = true, color = false }), valueRole = "GOOD",
                    under = marginWords(r.margin),
                    plus = { title = "Add the materials for one", tip = "They go on your shopping list. Right-click the row for more.",
                             fn = function()
                                 V.Say(not Shopping.AddRecipe(r.recipeID, r.charKey, 1) and "Nothing can be saved right now." or nil)
                             end },
                    tip = function(b) craftTip(b, r, count) end,
                    onClick = function() Window.Open("make", { recipeID = r.recipeID, char = r.charKey }) end,
                    onRight = function(b) craftMenu(V, b, r) end })
            end
        end)
    end,
}

---------------------------------------------------------------------------
-- Today
---------------------------------------------------------------------------

local TODO = { "undercut", "expired", "ending", "ended", "scan", "mail" }
local DUE = "Sold, gold not collected yet"
local GOLD = {                   -- today's gold at the auction house, by source
    { name = "Collected from sales", source = "ahSale" }, { name = "Spent on buys", source = "ahBuy" },
    { name = "Deposits", source = "ahDeposit" }, { name = "Cancel fees", source = "ahCancel", rare = true },
}

local function todoLink(row)
    if row.key == "undercut" and D.Tab() ~= "auctions" then
        return "My auctions", function() D.ShowTab("auctions") end
    elseif row.key == "expired" and ns.RulesTab.ShowExpired then
        return "Repost", function() ns.RulesTab.ShowExpired() end
    end
end

local function fillTodo(s)
    local only, by = {}, {}
    for _, key in ipairs(TODO) do only[key] = true end
    for _, row in ipairs(Todo.List(only)) do
        if row.state == "ok" then by[row.key] = row end
    end
    for _, step in ipairs(Todo.Steps()) do
        if step.key == "prices" then by.scan = { key = "scan", brief = "Get prices", right = "press Full scan", tip = step.tip } end
    end
    local any = false
    for _, key in ipairs(TODO) do
        local row = by[key]
        if row then
            any = true
            local text, fn = todoLink(row)
            local copper = key == "mail" and (row.copper or 0) > 0 and row.copper or nil
            addFact(s, { key = key, name = row.brief, nameRole = "VALUE", value = text or copper and coins(copper) or row.right, link = fn,
                money = copper ~= nil, tip = row.tip and function(b) Kit.Tip(b, row.brief, row.tip, "ANCHOR_LEFT") end })
        end
    end
    local due = ns.Auctions.GetCounts().due or 0
    if due > 0 then
        any = true
        addFact(s, { key = "due", name = DUE, nameRole = "VALUE", value = coins(due), money = true,
            tip = function(b)
                Kit.Tip(b, DUE, { "After the auction house cut. The gold comes about an hour after a sale." }, "ANCHOR_LEFT")
            end })
    end
    if not any then addWords(s, "Nothing needs you right now.", nil, 6) end
end

local function fillGold(s)
    addHead(s, "Auction gold today", #Data.CharsOnMarket() > 1 and "All characters" or nil, 14)
    if not ns.Opt("ledger.on") then return addWords(s, Kit.TRACKING_OFF, nil, 6) end
    local by, total = ns.Ledger.Totals(nil, 1).bySource, 0
    for _, g in ipairs(GOLD) do
        local t = by[g.source]
        local net = t and t.inn - t.out or 0
        total = total + net
        if net ~= 0 or not g.rare then
            addFact(s, { name = g.name, value = coins(net, { sign = true, color = false }), money = true,
                valueRole = net > 0 and "GOOD" or net < 0 and "BAD" or "LABEL" })
        end
    end
    addFact(s, { name = "Total", nameRole = "VALUE", value = coins(total, { sign = true, color = false }), money = true, line = true, gap = 4,
        valueRole = total > 0 and "GOOD" or total < 0 and "BAD" or "LABEL" })
    addHead(s, "Collected today", nil, 8)
    local sales = Maths.Sales(1, MOST)
    if #sales == 0 then return addWords(s, "Nothing collected yet.", OFF_ROLE, 6) end
    for _, r in ipairs(sales) do
        local name, look2, quality = Shopping.ItemInfo(r.itemID)
        addLine(s, { key = "sale" .. r.itemID, icon = look2, quality = quality, name = r.name or name, sub = Kit.Count(r.qty), value = coins(r.copper),
            middle = true, gap = 3, tip = function(b) itemTip(b, r.itemID, { { "Sold", Kit.Count(r.qty) }, { "Collected", coins(r.copper) } }) end })
    end
end

views.today = {
    live = true,
    build = function(V)
        frameView(V, { from = TOP - 7, link = { text = "Ledger", tip = "Opens the page of the Coffers window.",
            fn = function() Window.Open("ledger") end } })
    end,
    fill = function(V)
        paintFrame(V)
        fillList(V, function(s)
            addHead(s, "To do", nil, 0)
            fillTodo(s)
            fillGold(s)
        end)
    end,
}

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local function build(p)
    panel = { frame = p, chips = {} }
    panel.title = Kit.Text(p, "head")
    panel.title:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -14)
    panel.title:SetText("Coffers")
    panel.close = API.Close(p, ns.Guard(function() ns.SetOpt("side.open", false) end, WHERE .. " close"))
    panel.close:SetPoint("CENTER", p, "TOPRIGHT", -EDGE - 5, -23)
    Kit.AddTip(panel.close, "Close", "The small button beside Coffers at the top opens it again.", WHERE .. " close")
    for i, key in ipairs(ORDER) do
        local chip = Kit.Chip(p, NAMES[key], function() pick(key) end, nil, WHERE .. " views")
        chip:SetWidth(CHIP_W)
        chip:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE + (i - 1) % 3 * (CHIP_W + CHIP_GAP), -40 - math.floor((i - 1) / 3) * 29)
        panel.chips[key] = chip
    end
    local rule = API.Rule(p)
    rule:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -102)
    rule:SetPoint("TOPRIGHT", p, "TOPRIGHT", -EDGE, -102)
    panel.error = D.Text(p, "small", "LEFT")
    panel.error:SetWordWrap(true)
    panel.error:SetPoint("TOPLEFT", p, "TOPLEFT", EDGE, -TOP)
    panel.error:SetWidth(INSIDE)
end

local function paintChips(tab)
    for key, chip in pairs(panel.chips) do
        local off = key == "shopping" and tab == LIST_TAB
        chip.ink = off and API.Colors()[OFF_ROLE] or nil
        chip.tip = off and "The list is on this tab already." or nil
        chip.SetOn(key == current)
        chip.Paint()
    end
end

-- Makes the shown view when it is new and fills it -> true, or nothing after an error.
local function fillView(key)
    local V = views[key]
    if not V.host then
        local host = CreateFrame("Frame", nil, panel.frame)
        host:Hide()
        host:SetAllPoints(panel.frame)
        V.host, V.key = host, key
        if V.live then
            -- Deals and crafts are worked out only while someone looks.
            ns.HookScript(host, "OnShow", function() Todo.Watch(true, WHERE .. " " .. key) end, WHERE)
            ns.HookScript(host, "OnHide", function() Todo.Watch(false, WHERE .. " " .. key) end, WHERE)
        end
    end
    if not V.built then
        V.build(V)
        V.built = true
    end
    V.host:Show()
    V.fill(V)
    return true
end

local function fill()
    local tab = D.Tab()
    if tab ~= atTab or not current then
        atTab, current = tab, viewFor(tab)
    end
    stale = false
    ink(panel.title, "TITLE")
    paintChips(tab)
    for key, V in pairs(views) do
        if V.host and key ~= current then
            V.host:Hide()
            V.answer = nil
        end
    end
    local fine = ns.Call(fillView, WHERE .. ", " .. NAMES[current], current)
    local V = views[current]
    if not fine and V.host then V.host:Hide() end
    panel.error:SetShown(not fine)
    panel.error:SetText("This view had an error. The others still work.")
    ink(panel.error, "WARN")
end

soon = function() ns.Debounce(WHERE, 0.15, function() if side then side.Fill() end end, WHERE) end

local function wanted() return ns.Opt("side.on") ~= false end

local function apply()
    side.Show(wanted() and ns.Opt("side.open") ~= false)
    if icon then icon.Layout() end
end

side = D.Side({ w = WIDTH, build = build, fill = fill, changed = function(_, why)
    noRoom = why
    if icon then icon.Paint() end
end })
if not side then return end

icon = D.HeaderIcon({
    key = "emberSoulCoffersSide", icon = PICTURE, wanted = wanted, lit = function() return side.Shown() end,
    tip = function() return "Coffers side window" end,
    line = function()
        if side.Shown() then return "Click to close it." end
        if noRoom then return noRoom end
        return "Opens your shopping list, prices, deals, favorites, crafts and today's gold beside the auction house."
    end,
    onClick = function()
        local open = not side.Shown()
        if ns.Opt("side.open") ~= open then ns.SetOpt("side.open", open) else apply() end
    end,
})

apply()

---------------------------------------------------------------------------
-- What changes it
---------------------------------------------------------------------------

local function tabShown(tab)
    if stale or tab ~= atTab then side.Fill() end
end
D.OnAuction("Tab", tabShown, WHERE .. " tab")
D.OnAuction("WindowOpened", function() tabShown(D.Tab()) end, WHERE .. " tab")
D.OnAuction("WindowClosed", function()
    stale = true
    for _, V in pairs(views) do V.answer = nil end
end, WHERE .. " closed")

D.Buy.OnChange(function(open)
    if open then look(open.itemID, open.key) end
    soon()
end, WHERE .. " item on Buy")
D.Sell.OnChange(function(r)
    if D.Tab() == "sell" and type(r) == "table" then look(r.itemID, r.key) end
end, WHERE .. " item on Sell")
D.OnFavorites(soon, WHERE .. " favorites")

for _, signal in ipairs({ "ShoppingChanged", "InventoryChanged", "TodoChanged", "MovesChanged", "LedgerChanged", "AuctionsChanged",
                          "DayTurned", "MarketChanged", "DataReset", "CharForgotten" }) do
    ns.Listen(signal, function() soon() end, WHERE)
end
ns.Listen("PricesUpdated", function(_, set)
    if current ~= "price" or set == nil or set[(priceItem())] then soon() end
end, WHERE .. " prices")
ns.Listen("CraftCostsChanged", function() if current == "price" then soon() end end, WHERE .. " costs")
ns.me.On("SettingChanged", ns.Guard(function(scope) if scope == "AuctionHouse" then soon() end end, WHERE .. " deal price"))
D.Style(function() side.Fill() end, WHERE .. " colors")

ns.Listen("SettingsChanged", function(path)
    path = type(path) == "string" and path or "side"
    if path == "side" then current = nil end      -- another profile, with views of its own
    if path == "side" or path == "side.on" or path == "side.open" then apply() end
    if path == "side" or path == "ledger.on" or path == "tooltip" or path == "tooltip.disenchant" then soon() end
end, WHERE .. " settings")

ns.Probe.Register("side", function(add)
    add("side window: %s, %s, view %s on tab %s", wanted() and "on" or "switched off", side.Shown() and "open" or noRoom and "no room" or "closed",
        tostring(current), tostring(atTab))
    add("views: buy %s, sell %s, auctions %s", tostring(ns.Opt("side.buy")), tostring(ns.Opt("side.sell")), tostring(ns.Opt("side.auctions")))
end)
