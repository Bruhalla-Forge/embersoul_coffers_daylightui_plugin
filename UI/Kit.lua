-- EmberSoul Coffers: the pieces the pages share (GPL-3.0, see Core.lua).
--
-- ns.Kit, also there as ns.Window.Kit. No page of its own. Every piece repaints itself on a
-- style change; a page calls Paint or Put again when what it shows changed. `where` names a
-- piece in error lines. tip is a text, a list of lines, or a function that gives either;
-- a line is a text or { left, right }.
--
-- SIZES, in px of the window
--   Kit.EDGE 16 kept free at both sides, Kit.TOP 12 from the header to the first row of
--   controls, Kit.ROW 34 to the next row, Kit.H 24 a control's height, Kit.SLOT 136 the width
--   of a dropdown in one of the two shared columns, Kit.GAP 8 between two controls.
--   Kit.Size(page) -> w, h      also before the game has laid it out
--   Kit.Wide(text, size) -> px it takes at the player's text size. size: "small" | "body" | ...
--   Kit.MoneyWide(copper, size, opts) -> px for any amount up to this one. opts: D.Money's
--
-- DROPDOWNS, the only kind the addon has
--   Kit.Pick(parent, { items, current, onPick, label, checked, tip, w, most, menuW, rows, where }) -> b
--       items = fn() -> { { key, text, title, hint, off, ink }, ... }   asked at each Paint and
--           as the menu opens. title: a heading. hint: a quiet line. off: a choice that can't be
--           picked now. ink: a role of API.Colors(). key is anything but nil.
--       current = fn() -> key | nil. label = fn() -> text, else the current entry's text.
--       onPick = fn(key), then b.Paint() by itself.
--       checked = fn(key) -> bool   a tick for each choice, and the menu stays open. The rows are
--           read again after each click, so their words may change.
--       w: its width. Without one it is as wide as its text, up to `most` (320). rows: how many
--           the menu shows before it scrolls.
--       b.Paint() writes the label, cut to the width; the tooltip then has it whole. Never lit.
--       b.SetOff(off, why)   why shows in the tooltip. b.tip and b.w may be changed.
--   Kit.Slot(b, page, column, row, dy)   puts b in one of the two shared columns at the right:
--       column 1 or 2 (2 is rightmost), row 1 or 2, dy px further down. A b without a width of
--       its own gets Kit.SLOT.
--   Kit.RangePick(parent, { get, set, where, w }) -> b   the ranges below. Without get and set
--       it is the range Overview and Ledger share, and the page on screen is filled again.
--       get = fn() -> days | nil (nil: none is ticked; b.words, a text, is then its label).
--   Kit.CharPick(parent, { chars, get, set, where, w }) -> b   "All characters" and each of them.
--       get = fn() -> charKey | nil, set = fn(charKey | nil); without them the shared one.
--       b.Paint() also shows it, or hides it while there is only one character. A page that
--       doesn't want it hides it after that.
--   Kit.RANGES = { { days, name = "Last 7 days" }, ... }   7, 14, 30, 90 and 0, which is all time
--   Kit.Shared.char, Kit.SharedDays() -> days, Kit.SetSharedDays(days)   saved as view.days
--   Kit.SharedChar() -> charKey | nil, Kit.SetSharedChar(charKey | nil)  until you log out. nil
--       once that character is gone or on another auction house.
--
-- SMALL PIECES
--   Kit.Link(parent, text, onClick, tip, where) -> l   words you can click, 20 px tall.
--       l.Put(text) sizes it, l.SetOff(off, why), l.tip
--   Kit.Tag(parent, onClick, tip, where) -> t   a filter that is on, with its x. A click anywhere
--       on it takes it off. t.Put(text, most) writes it, cut to most px; the tooltip then has it
--       whole. t.tip, t.tipTitle
--   Kit.Cross(parent, onClick, tip, where) -> x   the x on a row, always there, 20 px
--   Kit.Section(parent) -> f   the heading of a group outside a D.Stack, f.HEIGHT px tall: blue
--       capitals, a thin line under it, its total at the right. You anchor both its sides.
--       f.Put(text, value | nil, { link = { text, onClick, tip }, ink = role of the value } | nil)
--   Kit.NoteCard(parent) -> n   the grey box with a blue bar. Give it a width, then n:Set(text)
--       sizes its height.
--   Kit.Hover(parent, title) -> f   a line of small text with a tooltip. f.Put(text, role) sizes
--       it; f.title, f.tip
--   Kit.Chip(parent, text, onClick, tip, where) -> chip; chip.tip. For a row of buttons that
--       switches the list beside it. Kit.Fit(chip, text, most) writes it, cut short past most px.
--
-- BOXES
--   Kit.Box(window, { w, h, title, where, onOpen, onClose, onEnter }) -> f   made hidden. A small
--       box in the middle of the window, on solid ground, with the page behind it darkened.
--       window: page.win, or any frame. In the Coffers window the tabs stay in reach. Only one
--       box is open at a time. The x, Escape, another page and closing the window close it; in a
--       fight Escape closes it only while the cursor is in one of its text boxes.
--       f.Open(window | nil), f.Close(), f.IsOpen(), f.SetTitle(text)
--       f.body                 the room between the title and the buttons. Put your pieces on it.
--       f.Label(text, y) -> fs a label at the left of the body, for a control 26 px tall at y
--       f.Input(opts) -> edit, f.Number(letters) -> edit   text boxes on the body; you size and
--           place them. They are in f.edits: Tab goes through these, Enter calls onEnter(edit).
--       f.Button(text, onClick, { main, left, ink }) -> b   at the bottom, from the right edge in,
--           or from the left one. Hide or show them, then f.Paint(). main: the green one.
--       f.Say(text | nil, role)   a line right above the buttons, WARN without a role
--       f.OnPaint = fn(f)      on each Open, each f.Paint() and on a style change
--   Kit.CloseBox()
--   Kit.CopyBox(window, title, text, { w, h }) -> f | nil without a text   the box to copy text
--       from. text: a text, or fn(part) -> text, words, parts when there may be more than fits at
--       once: part counts from 1, words stand behind the hint, parts is how many there are. With
--       more than one, Newer and Older go through them. f.Refill() asks again while it is open.
--   Kit.Finder(parent, { onPick, onEnter, hint, tip, tab, limit, w, align, where }) -> edit   a text box
--       that suggests items while you type. onPick = fn(itemID, name) after a click on one, the
--       arrow keys and Enter, a Shift-clicked item or a pasted link. Without onEnter, Enter picks
--       the item of just that name, else the first found. onEnter = fn(text) gets the text
--       instead when no suggestion is lit. The name stays in the box: edit.itemID is the picked
--       item until the text changes. edit.Put(text, itemID) writes without a search; "" clears
--       it. Escape clears the text, then leaves the box. tab: the auction window's tab it is on.
--       align = "RIGHT": the list under it ends where the box ends (else it starts where it does).
--
-- WORDS AND COLORS
--   Kit.Ink(text, role), Kit.Text(parent, size, justify) -> a text on one line
--   Kit.Rounded(copper) -> copper: no copper from one gold up, no silver from a hundred
--   Kit.Short(copper, sign) -> that as money, for headlines and narrow spots
--   Kit.Amount(fs, copper, opts)   writes it, green for in and red for out. opts: D.Money's
--   Kit.Percent(n) -> "+15%", "-8%", "0%", "-" without a number
--   Kit.Count(n) -> "3,400"
--   Kit.Until(seconds) -> "40 min", "3 h", "2 days": never more than there is left
--   Kit.Names({ "you", "Bankof", "Malefis" }, most) -> "you, Bankof and Malefis". Past most
--       names: "you, Bankof and 3 more"
--   Kit.DayText(from, to) -> "Today", "Dec 20", "Dec 14 to Dec 20"
--   Kit.Days(days) -> days | nil, as the engines want it. Kit.Range(days) -> "last 14 days"
--   Kit.Source(key) -> a source's name, short enough for a column
--   Kit.What(entry) -> "Silk Cloth x20" | nil, what a ledger entry was about
--   Kit.WhatParts(entry) -> "Silk Cloth" | nil, "x20" | nil     the same in two
--   Kit.TRACKING_OFF
--
-- CHARACTERS
--   Kit.Chars() -> { { charKey, label, class, isMe }, ... } on this market, you first
--   Kit.Known(charKey, chars) -> charKey, or nil when it isn't one of them
--   Kit.Who(fs, char)   a name in its class color. char: one of Kit.Chars()
--
-- TOOLTIPS AND TABLE ROWS
--   Kit.Tip(owner, title, lines, anchor), Kit.HideTip(owner), Kit.AddLines(lines) to a tooltip
--       that is already being written
--   Kit.AddTip(frame, title, tip, where)   on a frame of yours. title: a text or fn() -> text
--   Kit.EntryTip(owner, entry, last line, anchor)
--   Kit.Least(cols, { [id] = px })   the least width of columns, for before table:SetRows
--   Kit.Lay(b, cols, ids)            puts the texts b[id] of a row in its columns, hides the others

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger = ns.API, ns.D, ns.Data, ns.Ledger
local Maths, Shopping, Window, Kit = ns.Maths, ns.Shopping, ns.Window, ns.Kit

Window.Kit = Kit

Kit.EDGE, Kit.TOP, Kit.ROW, Kit.H, Kit.SLOT, Kit.GAP = 16, 12, 34, 24, 136, 8
Kit.TRACKING_OFF = "Gold tracking is off. Turn it on in the Coffers options."

local ROOM = 1.08               -- the game draws a text a little wider than it measures
local PICK_MOST = 320
local LABEL_X, ARROW_W = 12, 22 -- a dropdown's text from its left edge, and what its arrow takes

local function guard(fn, where) return ns.Guard(fn, where) end
local function px(v) return type(v) == "number" and not ns.IsSecret(v) and v or 0 end

-- What repaints itself on a style change, before the window fills its page again.
local pieces = {}
local function onStyle(paint, where) pieces[#pieces + 1] = guard(paint, where or "kit style") end
D.Style(function()
    for i = 1, #pieces do pieces[i]() end
end, "kit style")

---------------------------------------------------------------------------
-- Words and colors
---------------------------------------------------------------------------

function Kit.Ink(fs, role)
    local c = API.Colors()[role]
    if c then fs:SetTextColor(c[1], c[2], c[3]) end
end
local ink = Kit.Ink

function Kit.Text(parent, size, justify)
    local fs = D.Text(parent, size, justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end
local newText = Kit.Text

function Kit.Rounded(copper)
    local size = math.abs(copper)
    local step = size >= 1000000 and 10000 or size >= 10000 and 100 or 1
    local n = math.floor(size / step) * step
    return copper < 0 and -n or n
end

function Kit.Short(copper, sign)
    return D.Money(Kit.Rounded(copper), { sign = sign, pad = true, color = false })
end

function Kit.Amount(fs, copper, opts)
    fs:SetText(D.Money(copper, { sign = opts and opts.sign, pad = opts and opts.pad, all = opts and opts.all, color = false }))
    ink(fs, copper > 0 and "GOOD" or copper < 0 and "BAD" or "LABEL")
end

function Kit.Percent(n)
    if ns.IsSecret(n) or type(n) ~= "number" or n ~= n then return "-" end
    local whole = math.floor(math.abs(n) + 0.5)
    return (whole == 0 and "" or n > 0 and "+" or "-") .. whole .. "%"
end

function Kit.Count(n)
    local text, more = string.format("%.0f", n), nil
    repeat
        text, more = text:gsub("^(%-?%d+)(%d%d%d)", "%1,%2")
    until more == 0
    return text
end

function Kit.Until(seconds)
    local minutes = math.floor(math.max(0, seconds) / 60)
    if minutes < 60 then return math.max(1, minutes) .. " min" end
    local hours = math.floor(minutes / 60)
    if hours < 48 then return hours .. " h" end
    return math.floor(hours / 24) .. " days"
end

function Kit.Names(names, most)
    local n = #names
    if n == 0 then return "" end
    if n == 1 then return names[1] end
    if most and n > most then
        most = math.max(1, most)
        return table.concat(names, ", ", 1, most) .. " and " .. (n - most) .. " more"
    end
    return table.concat(names, ", ", 1, n - 1) .. " and " .. names[n]
end

-- day * 86400 is that date at 0:00 in UTC, whatever the player's clock says.
local function dayWords(day)
    local t = day * 86400
    local text = date("!%b ", t) .. tonumber((date("!%d", t)))
    if Data.Day() - day > 330 then text = text .. ", " .. date("!%Y", t) end
    return text
end

function Kit.DayText(from, to)
    to = to or from
    if from ~= to then return dayWords(from) .. " to " .. dayWords(to) end
    return from == Data.Day() and "Today" or dayWords(from)
end

Kit.RANGES = {}
for i, days in ipairs({ 7, 14, 30, 90, 0 }) do
    Kit.RANGES[i] = {
        days = days, name = days > 0 and "Last " .. days .. " days" or "All time",
        tip = days == 0 and "Everything since Coffers started counting." or nil,
    }
end

function Kit.Days(days) return days > 0 and days or nil end

function Kit.Range(days) return days > 0 and "last " .. days .. " days" or "all time" end

local SHORT = { ahBuy = "Auction buys", ahCancel = "Cancel fees", mailPlayer = "Player mail", mailOwn = "Own characters" }
function Kit.Source(key) return SHORT[key] or Ledger.SourceLabel(key) end

local nameless = {}   -- items shown by number until the game has loaded their names

local function gameName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if not ns.IsSecret(name) and type(name) == "string" and name ~= "" then return name end
end

function Kit.WhatParts(e)
    local name = e.itemID and gameName(e.itemID)
    if not name and type(e.detail) == "string" and e.detail ~= "" then name = e.detail end
    if not name and e.itemID then
        name = (Shopping.ItemInfo(e.itemID))   -- asks the game for it; ShoppingChanged when it has it
        nameless[e.itemID] = true
    end
    return name, name and type(e.qty) == "number" and e.qty > 1 and "x" .. e.qty or nil
end

function Kit.What(e)
    local name, times = Kit.WhatParts(e)
    return times and name .. " " .. times or name
end

ns.Listen("ShoppingChanged", function()
    local came = false
    for itemID in pairs(nameless) do
        if gameName(itemID) then
            nameless[itemID] = nil
            came = true
        end
    end
    if came then
        Window.Refresh("overview")
        Window.Refresh("ledger")
    end
end, "ledger item names")

---------------------------------------------------------------------------
-- Sizes
---------------------------------------------------------------------------

function Kit.Size(page)
    local w, h = page:GetSize()
    return w and w > 0 and w or 960, h and h > 0 and h or 585
end

-- Texts only to measure with, at the scale of the page on screen.
local rulerHost
local rulers = {}
function Kit.Wide(text, size)
    size = size or "small"
    if not rulerHost then
        rulerHost = CreateFrame("Frame", nil, UIParent)
        rulerHost:SetSize(1, 1)
        rulerHost:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        rulerHost:SetAlpha(0)
    end
    local page = Window.Page and Window.Page()
    local scale = page and page:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1
    if math.abs(rulerHost:GetScale() - scale) > 0.001 then rulerHost:SetScale(scale) end
    local ruler = rulers[size]
    if not ruler then
        ruler = newText(rulerHost, size)
        ruler:SetPoint("TOPLEFT", rulerHost, "TOPLEFT", 0, 0)
        rulers[size] = ruler
    end
    ruler:SetText(text)
    local w = math.ceil(px(ruler:GetUnboundedStringWidth()) * ROOM)
    ruler:SetText("")
    return w
end

function Kit.MoneyWide(copper, size, opts)
    -- no amount up to this one is wider than one of only eights
    local most = tonumber((string.format("%.0f", math.abs(copper)):gsub("%d", "8")))
    return Kit.Wide(D.Right(D.Money(most, { sign = opts and opts.sign, pad = opts and opts.pad, all = opts and opts.all, color = false })), size)
end

-- Writes text on fs and cuts it to `most` px, where the game then ends it with "...".
-- -> px it needs, whether it was cut
local function writeCut(fs, text, most)
    fs:SetWidth(0)
    fs:SetText(text)
    local need = px(fs:GetUnboundedStringWidth())
    local cut = most ~= nil and need > most
    if cut then fs:SetWidth(math.max(10, most)) end
    return math.ceil(need), cut
end

---------------------------------------------------------------------------
-- Characters
---------------------------------------------------------------------------

function Kit.Chars()
    local out, named = {}, {}
    for i, c in ipairs(Data.CharsOnMarket()) do
        out[i] = { charKey = c.charKey, label = c.name, class = c.class, isMe = c.isMe }
        named[c.name] = (named[c.name] or 0) + 1
    end
    -- the same name on two realms: with the realm
    for _, c in ipairs(out) do
        if named[c.label] > 1 then c.label = c.charKey end
    end
    return out
end

function Kit.Known(charKey, chars)
    for _, c in ipairs(chars) do
        if c.charKey == charKey then return charKey end
    end
    return nil
end

function Kit.Who(fs, char)
    fs:SetText(char and char.label or "?")
    if char and char.class then
        fs:SetTextColor(API.ClassColor(char.class))
    else
        ink(fs, "TEXT")
    end
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------

function Kit.AddLines(lines)
    local c = API.Colors()
    local a, v = c.TEXT, c.VALUE
    if type(lines) == "string" then lines = { lines } end
    for _, line in ipairs(lines or {}) do
        if type(line) == "table" then
            GameTooltip:AddDoubleLine(line[1], line[2], a[1], a[2], a[3], v[1], v[2], v[3])
        else
            GameTooltip:AddLine(D.TipLine(line), a[1], a[2], a[3], true)
        end
    end
end
local addLines = Kit.AddLines

function Kit.Tip(owner, title, lines, anchor)
    local c = API.Colors().TITLE
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_TOP")
    GameTooltip:SetText(title, c[1], c[2], c[3], 1, true)
    addLines(lines)
    GameTooltip:Show()
end

function Kit.HideTip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

local function valueOf(v)
    if type(v) == "function" then return v() end
    return v
end

function Kit.AddTip(frame, title, tip, where)
    where = where or "tooltip"
    ns.HookScript(frame, "OnEnter", function(self)
        local head, lines = valueOf(title), valueOf(tip)
        if head or lines then Kit.Tip(self, head or "", lines) end
    end, where)
    ns.HookScript(frame, "OnLeave", Kit.HideTip, where)
end

local WHY = { notSeen = "Gold that came or went while Coffers wasn't watching.",
              mailOwn = "Gold you mailed between your own characters. All together, it is neither earned nor spent." }

function Kit.EntryTip(owner, e, last, anchor)
    local who = Data.db and Data.db.chars[e.charKey]
    local lines = {
        { Ledger.SourceLabel(e.source), D.Money(e.copper, { sign = true }) },
        { type(who) == "table" and who.name or tostring(e.charKey or "?"), Maths.When(e.t) },
    }
    lines[#lines + 1] = WHY[e.source]
    lines[#lines + 1] = last
    if not e.itemID then
        return Kit.Tip(owner, Kit.What(e) or Ledger.SourceLabel(e.source), lines, anchor or "ANCHOR_RIGHT")
    end
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(e.itemID)
    addLines(lines)
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Chips, and the texts of a table's row
---------------------------------------------------------------------------

function Kit.Chip(parent, text, onClick, tip, where)
    local chip = API.Chip(parent, text)
    chip.tip = tip
    chip.FitWidth()
    chip:SetScript("OnClick", guard(onClick, where))
    ns.HookScript(chip, "OnEnter", function(self)
        local lines = valueOf(self.tip)
        if lines then Kit.Tip(self, self.tipTitle or self.text:GetText(), lines) end
    end, "chip tooltip")
    ns.HookScript(chip, "OnLeave", Kit.HideTip, "chip tooltip")
    return chip
end

function Kit.Fit(chip, text, most)
    chip.text:SetWidth(0)
    chip.text:SetWordWrap(false)
    chip.text:SetText(text)
    chip.FitWidth()
    if chip:GetWidth() > most then
        chip:SetWidth(most)
        chip.text:SetWidth(math.max(10, most - 16))
    end
end

function Kit.Least(cols, least)
    for _, col in ipairs(cols) do col.min = least[col.id] end
end

function Kit.Lay(b, cols, ids)
    for _, id in ipairs(ids) do
        local col = cols[id]
        b[id]:SetShown(col ~= nil)
        if col then
            b[id]:ClearAllPoints()
            b[id]:SetPoint("LEFT", b, "LEFT", col.x, 0)
            b[id]:SetWidth(col.w)
        end
    end
end

function Kit.Hover(parent, title)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(28)
    f:EnableMouse(true)
    f.title = title
    f.text = newText(f, "small")
    f.text:SetPoint("LEFT", f, "LEFT", 0, 0)
    f:SetScript("OnEnter", guard(function(self)
        local tip = valueOf(self.tip)
        if tip then Kit.Tip(self, self.title or self.text:GetText(), tip) end
    end, "line tooltip"))
    f:SetScript("OnLeave", guard(Kit.HideTip, "line tooltip"))
    function f.Put(text, role)
        f.text:SetText(text)
        f.role = role or "LABEL"
        ink(f.text, f.role)
        f:SetWidth(math.max(1, math.ceil(px(f.text:GetUnboundedStringWidth())) + 2))
    end
    onStyle(function() if f.role then f.Put(f.text:GetText(), f.role) end end)
    return f
end

---------------------------------------------------------------------------
-- Dropdowns
---------------------------------------------------------------------------

local box                -- the open one of Kit.Box
local finderList         -- Kit.Finder's suggestions, and the box they are for

-- With the cursor in a text box Escape would go to that box, not to the menu.
local function leaveTexts()
    for _, edit in ipairs(box and box.edits or {}) do edit:ClearFocus() end
    if finderList and finderList.edit then finderList.edit:ClearFocus() end
end

function Kit.Pick(parent, spec)
    local where = spec.where or "dropdown"
    local b = D.MenuButton(parent, "", Kit.H)
    local inset, native = LABEL_X + ARROW_W, b ~= nil
    if not b then
        b = API.Button(parent, "", Kit.H)
        b.text:ClearAllPoints()
        b.text:SetPoint("LEFT", b, "LEFT", LABEL_X, 0)
        inset = 2 * LABEL_X
    end
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    b.w, b.most, b.tip = spec.w, spec.most or PICK_MOST, spec.tip
    b:SetMotionScriptsWhileDisabled(true)   -- its tooltip says why it is off

    local function currentKey()
        if spec.current then return spec.current() end
    end

    local function labelNow()
        if spec.label then
            local text = spec.label()
            if text then return text end
        end
        local key = currentKey()
        for _, e in ipairs(key ~= nil and spec.items() or {}) do
            if e.key == key and not e.title and not e.hint then return e.text end
        end
        return ""
    end

    local look = b.Paint                    -- DaylightUI's: its colors, dimmed while it is off
    b.Paint = guard(function()
        if look then look() end
        local whole = labelNow()
        b.text:SetWidth(0)
        if native then b.SetLabel(whole) else b.text:SetText(whole) end
        local need = px(b.text:GetUnboundedStringWidth())
        local w = b.w or math.min(b.most, math.max(60, math.ceil(need * ROOM) + inset))
        b:SetWidth(w)
        b.whole, b.cut = whole, need > w - inset
        b.text:SetWidth(math.max(10, w - inset))
    end, where)

    -- The menu's rows are known by their number, so a key can be anything.
    local list, keys, words, opts = {}, {}, {}, { titles = {}, hints = {}, inks = {}, rows = spec.rows }
    local function readRows()
        list = spec.items()
        for _, t in ipairs({ keys, words, opts.titles, opts.hints, opts.inks }) do wipe(t) end
        for i, e in ipairs(list) do
            keys[i], words[i] = i, e.text
            opts.titles[i] = e.title and true or nil
            opts.hints[i] = not e.title and (e.hint or e.off) and true or nil
            opts.inks[i] = e.ink and API.Colors()[e.ink] or nil
        end
    end
    if spec.checked then
        opts.keepOpen = true
        opts.checked = function(i)
            local e = list[i]
            return e ~= nil and ns.Call(spec.checked, where, e.key) == true
        end
    end

    local picked = guard(function(i)
        local e = list[i]
        if not e or e.title or e.hint or e.off then return end
        spec.onPick(e.key)
        if spec.checked then readRows() end
        b.Paint()
    end, where)

    b:SetScript("OnClick", guard(function()
        Kit.HideTip(b)
        leaveTexts()
        readRows()
        if #list == 0 then return end
        local key, at = currentKey(), nil
        for i, e in ipairs(list) do
            if key ~= nil and e.key == key and not opts.titles[i] and not opts.hints[i] then at = i end
        end
        API.Menu(b, keys, words, at, picked, spec.menuW, opts)
    end, where))

    local setOff = b.SetOff
    function b.SetOff(off, why)
        b.why = off and why or nil
        if setOff then setOff(off and true or false) else b:SetEnabled(not off) end
    end
    ns.HookScript(b, "OnEnter", function()
        local lines = b.why or valueOf(b.tip)
        if lines or b.cut then Kit.Tip(b, b.whole or "", lines) end
    end, "dropdown tooltip")
    ns.HookScript(b, "OnLeave", Kit.HideTip, "dropdown tooltip")
    onStyle(function() if b.whole then b.Paint() end end)
    return b
end

function Kit.Slot(b, page, column, row, dy)
    b:ClearAllPoints()
    b:SetPoint("TOPRIGHT", page, "TOPRIGHT", -(Kit.EDGE + (2 - column) * (Kit.SLOT + Kit.GAP)),
        -(Kit.TOP + ((row or 1) - 1) * Kit.ROW + (dy or 0)))
    if not b.w then b.w = Kit.SLOT end
    b:SetWidth(b.w)
end

---------------------------------------------------------------------------
-- The range and the character two pages share
---------------------------------------------------------------------------

Kit.Shared = { char = nil }

function Kit.SharedDays()
    local days = tonumber(ns.Opt("view.days"))
    for _, r in ipairs(Kit.RANGES) do
        if r.days == days then return days end
    end
    return ns.DEFAULTS.view.days
end

function Kit.SetSharedDays(days) return ns.SetOpt("view.days", days) end

function Kit.SharedChar()
    local char = Kit.Shared.char
    return char and Kit.Known(char, Data.CharsOnMarket()) or nil
end

function Kit.SetSharedChar(charKey) Kit.Shared.char = charKey end

ns.Listen("CharForgotten", function(charKey)
    if Kit.Shared.char == charKey then Kit.Shared.char = nil end
end, "shared character")

function Kit.RangePick(parent, spec)
    spec = spec or {}
    local get = spec.get or Kit.SharedDays
    local set = spec.set or function(days)
        Kit.SetSharedDays(days)
        Window.Refresh()
    end
    local items = {}
    for i, r in ipairs(Kit.RANGES) do items[i] = { key = r.days, text = r.name } end
    local b
    b = Kit.Pick(parent, {
        w = spec.w, where = spec.where or "range", items = function() return items end, current = get, onPick = set, tip = spec.tip,
        label = function() if get() == nil then return b.words end end,
    })
    return b
end

function Kit.CharPick(parent, spec)
    spec = spec or {}
    local chars, get = spec.chars or Kit.Chars, spec.get or Kit.SharedChar
    local set = spec.set or function(charKey)
        Kit.SetSharedChar(charKey)
        Window.Refresh()
    end
    local b = Kit.Pick(parent, {
        w = spec.w, where = spec.where or "character", tip = spec.tip,
        items = function()
            local out = { { key = false, text = "All characters" } }
            for i, c in ipairs(chars()) do out[i + 1] = { key = c.charKey, text = c.label .. (c.isMe and " (you)" or "") } end
            return out
        end,
        label = function()
            local char = get()
            for _, c in ipairs(char and chars() or {}) do
                if c.charKey == char then return c.label end
            end
            return "All characters"
        end,
        current = function() return get() or false end,
        onPick = function(key) set(key or nil) end,
    })
    local paint = b.Paint
    function b.Paint()
        b:SetShown(#chars() > 1)
        paint()
    end
    return b
end

---------------------------------------------------------------------------
-- Words you can click, tags, the x on a row, headings, notes
---------------------------------------------------------------------------

function Kit.Link(parent, text, onClick, tip, where)
    where = where or "link"
    local l = API.Link(parent)          -- its click sound; the colors are ours
    l.tip = tip
    l:SetMotionScriptsWhileDisabled(true)
    l.text:SetText("")                  -- a text of ours follows the player's text size
    l.text = newText(l, "small")
    l.text:SetPoint("LEFT", l, "LEFT", 0, 0)
    local over = false
    local function paint()
        if l.off then
            ink(l.text, "OFF")
        elseif over then
            ink(l.text, "VALUE")
        else
            l.text:SetTextColor(API.Accent())
        end
    end
    l:SetScript("OnEnter", guard(function(self)
        over = true
        paint()
        local lines = self.off and self.why or valueOf(self.tip)
        if lines then Kit.Tip(self, self.words, lines) end
    end, where))
    l:SetScript("OnLeave", guard(function(self)
        over = false
        paint()
        Kit.HideTip(self)
    end, where))
    -- Hidden under the mouse it gets no OnLeave.
    l:SetScript("OnHide", guard(function()
        over = false
        paint()
    end, where))
    if onClick then l:SetScript("OnClick", guard(onClick, where)) end
    function l.Put(words)
        l.words = words or ""
        l.text:SetText(l.words)
        l:SetWidth(math.max(1, math.ceil(px(l.text:GetUnboundedStringWidth()))))
        paint()
    end
    function l.SetOff(off, why)
        l.off, l.why = off and true or false, off and why or nil
        l:SetEnabled(not l.off)
        paint()
    end
    onStyle(function() l.Put(l.words) end)
    l.Put(text)
    return l
end

local TAG_PAD, TAG_X, TAG_GAP = 10, 8, 7

function Kit.Tag(parent, onClick, tip, where)
    local t = Kit.Chip(parent, "", onClick, nil, where)
    t.text:SetWordWrap(false)
    t.text:SetJustifyH("LEFT")
    t.text:ClearAllPoints()
    t.text:SetPoint("LEFT", t, "LEFT", TAG_PAD, 0)
    t.cross = API.Icon(t, "ui-close.png", TAG_X, API.Colors().TEXT)
    t.cross:SetPoint("RIGHT", t, "RIGHT", -TAG_PAD, 0)
    -- On, but softer than a button that is on: the accent as a wash, white words.
    if t.bg and t.lit and type(t.Paint) == "function" then
        function t.Paint()
            local over = t.glow or 0
            API.PaintAccent(t.bg, 0.15 + 0.12 * over)
            API.PaintAccent(t.lit, 0.5 + 0.4 * over)
            ink(t.text, "VALUE")
            t.cross:SetVertexColor(1, 1, 1, 0.75 + 0.25 * over)
        end
        t.Paint()
    else
        t.SetOn(true)
    end
    local whole, cut, most = "", false, nil
    function t.Put(text, room)
        whole, most = text, room
        local around = 2 * TAG_PAD + TAG_GAP + TAG_X
        local need
        need, cut = writeCut(t.text, text, most and most - around or nil)
        t:SetWidth(cut and most or need + around)
    end
    t.tip = function()
        local lines = valueOf(tip)
        t.tipTitle = whole
        if lines or cut then return lines or {} end
    end
    onStyle(function() t.Put(whole, most) end)
    return t
end

function Kit.Cross(parent, onClick, tip, where)
    where = where or "row x"
    local x = API.Close(parent, guard(onClick, where), 20)
    x:SetHitRectInsets(0, 0, 0, 0)      -- in a list the next row's x is right below
    x.tip = tip
    ns.HookScript(x, "OnEnter", function(self)
        local lines = valueOf(self.tip)
        if type(lines) == "string" then
            Kit.Tip(self, lines)
        elseif lines then
            Kit.Tip(self, lines[1], { unpack(lines, 2) })
        end
    end, where)
    ns.HookScript(x, "OnLeave", Kit.HideTip, where)
    ns.HookScript(x, "OnHide", Kit.HideTip, where)
    return x
end

function Kit.Section(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.HEIGHT = 22
    f:SetHeight(f.HEIGHT)
    f.text = newText(f, "small")
    f.value = newText(f, "small", "RIGHT")
    f.value:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 4)
    f.line = API.Rule(f)
    f.line:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    f.line:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    f.link = Kit.Link(f, "", function(self) if f.onLink then f.onLink(self) end end, nil, "heading link")
    local role = "LABEL"
    local function paint()
        f.text:SetTextColor(API.Accent())
        ink(f.value, role)
    end
    function f.Put(text, value, opts)
        local link = opts and opts.link
        role = opts and opts.ink or "LABEL"
        f.text:SetText(string.upper(text or ""))
        f.value:SetText(value or "")
        f.value:SetShown(value ~= nil)
        f.link:SetShown(link ~= nil)
        f.onLink = link and (link.onClick or link[2]) or nil
        f.link.tip = link and link.tip or nil
        if link then f.link.Put(link.text or link[1]) end
        f.link:ClearAllPoints()
        if value then
            f.link:SetPoint("RIGHT", f.value, "LEFT", -10, 0)
        else
            f.link:SetPoint("RIGHT", f, "BOTTOMRIGHT", 0, 11)
        end
        -- a long heading stops short of what is at the right
        f.text:ClearAllPoints()
        f.text:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 4)
        if link then
            f.text:SetPoint("RIGHT", f.link, "LEFT", -8, 0)
        elseif value then
            f.text:SetPoint("RIGHT", f.value, "LEFT", -8, 0)
        else
            f.text:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        end
        paint()
    end
    onStyle(paint)
    return f
end

function Kit.NoteCard(parent)
    local card = D.Why(parent)
    if card then return card end
    card = CreateFrame("Frame", nil, parent)
    local ground = card:CreateTexture(nil, "BACKGROUND")
    ground:SetColorTexture(1, 1, 1, 0.03)
    ground:SetAllPoints(card)
    local bar = card:CreateTexture(nil, "ARTWORK")
    bar:SetColorTexture(1, 1, 1, 1)
    bar:SetWidth(2)
    bar:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    card.text = D.Text(card, "small", "LEFT")
    card.text:SetWordWrap(true)
    card.text:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)
    local function paint()
        bar:SetVertexColor(API.Accent())
        ink(card.text, "TEXT")
    end
    function card:Set(text)
        local w = px(self:GetWidth())
        self.text:SetWidth(math.max(1, (w > 0 and w or 300) - 20))
        self.text:SetText(text or "")
        self:SetHeight(math.ceil(px(self.text:GetStringHeight())) + 16)
        paint()
        return self
    end
    onStyle(paint)
    return card
end

---------------------------------------------------------------------------
-- The box over a page
---------------------------------------------------------------------------

local BOX_PAD, BOX_HEAD = 20, 52          -- its edge, and from its top to the body
local BOX_FOOT, BOX_BOTTOM = 62, 18       -- under the body with buttons, and without
local SAID_H = 18
local LIFT = 60                           -- frame levels over anything on the page
local SHADE = 0.6

function Kit.CloseBox()
    if box then box.Close() end
end

-- The Coffers window is only darkened under its header, so the tabs stay in reach.
local function hostOf(window)
    if window and Window.Frame and window == Window.Frame() then return Window.Page() or window, true end
    return window or UIParent, window ~= nil
end

function Kit.Box(window, spec)
    local where = spec.where or "box"
    local shade = CreateFrame("Frame", nil, window or UIParent)
    shade:Hide()
    shade.dark = shade:CreateTexture(nil, "BACKGROUND")
    shade.dark:SetColorTexture(0, 0, 0, SHADE)
    shade.dark:SetAllPoints(shade)

    local f = CreateFrame("Frame", nil, shade)
    f.window, f.edits, f.buttons, f.labels, f.OnPaint = window, {}, {}, {}, false
    f:SetSize(spec.w or 380, spec.h or 220)
    f:SetPoint("CENTER", shade, "CENTER", 0, 0)
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    API.Skin(f, { bgAlpha = 1 })
    f.title = newText(f, "head")
    f.title:SetPoint("TOPLEFT", f, "TOPLEFT", BOX_PAD, -18)
    f.title:SetPoint("RIGHT", f, "RIGHT", -BOX_PAD - 24, 0)
    f.title:SetText(spec.title or "")
    f.close = API.Close(f, guard(function() f.Close() end, where))
    f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -BOX_PAD + 6, -14)
    f.body = CreateFrame("Frame", nil, f)
    f.body:SetPoint("TOPLEFT", f, "TOPLEFT", BOX_PAD, -BOX_HEAD)
    f.body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -BOX_PAD, BOX_BOTTOM)
    f.said = newText(f, "small")
    f.said:SetPoint("LEFT", f, "BOTTOMLEFT", BOX_PAD, BOX_FOOT - 10)
    f.said:SetPoint("RIGHT", f, "BOTTOMRIGHT", -BOX_PAD, BOX_FOOT - 10)

    function f.SetTitle(text) f.title:SetText(text or "") end

    function f.Say(text, role)
        f.saidRole = role or "WARN"
        f.said:SetText(text or "")
        ink(f.said, f.saidRole)
    end

    function f.Label(text, y)
        local fs = newText(f.body, "body")
        fs:SetPoint("LEFT", f.body, "TOPLEFT", 0, -y - 13)
        fs:SetText(text)
        ink(fs, "LABEL")
        f.labels[#f.labels + 1] = fs
        return fs
    end

    function f.Input(opts)
        local edit = API.Input(f.body, opts)
        f.edits[#f.edits + 1] = edit
        return edit
    end

    function f.Number(letters) return f.Input({ numeric = true, maxLetters = letters }) end

    function f.Button(text, onClick, opts)
        opts = opts or {}
        local b = API.Button(f, text, 26)
        b.left, b.ink = opts.left, opts.ink
        b:SetScript("OnClick", guard(onClick, where .. " button"))
        if opts.main then API.MainButton(b, true) end
        f.buttons[#f.buttons + 1] = b
        f.body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -BOX_PAD, BOX_FOOT + SAID_H - 10)
        return b
    end

    -- Tab, Enter and Escape of the text boxes, also of those added to f.edits by hand.
    local wired = {}
    local function wire()
        for _, edit in ipairs(f.edits) do
            if not wired[edit] then
                wired[edit] = true
                edit:SetScript("OnEscapePressed", guard(function() f.Close() end, where))
                edit:SetScript("OnTabPressed", guard(function()
                    local n, at = #f.edits, 1
                    for i, e in ipairs(f.edits) do if e == edit then at = i end end
                    local step = IsShiftKeyDown() and -1 or 1
                    for _ = 1, n do
                        at = (at - 1 + step) % n + 1
                        if f.edits[at]:IsVisible() then break end
                    end
                    f.edits[at]:SetFocus()
                    f.edits[at]:HighlightText()
                end, where))
                if spec.onEnter then
                    edit:SetScript("OnEnterPressed", guard(function(self) spec.onEnter(self) end, where))
                end
            end
        end
    end

    function f.Paint()
        wire()
        ink(f.title, "TITLE")
        ink(f.said, f.saidRole or "WARN")
        for _, fs in ipairs(f.labels) do ink(fs, "LABEL") end
        local left, right = BOX_PAD, -BOX_PAD
        for _, b in ipairs(f.buttons) do
            if b:IsShown() then
                b.FitWidth(86)          -- the player's text size may have changed
                if b.ink then ink(b.text, b.ink) end
                b:ClearAllPoints()
                if b.left then
                    b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", left, BOX_BOTTOM)
                    left = left + b:GetWidth() + Kit.GAP
                else
                    b:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", right, BOX_BOTTOM)
                    right = right - b:GetWidth() - Kit.GAP
                end
            end
        end
        if f.OnPaint then ns.Call(f.OnPaint, where, f) end
    end

    function f.IsOpen() return box == f end

    local function closed()
        if box ~= f then return end
        box = nil
        if spec.onClose then ns.Call(spec.onClose, where, f) end
    end
    function f.Close()
        shade:Hide()
        closed()
    end

    -- Escape while no text box has the cursor. During a fight the game doesn't let an addon
    -- hold a key back, so there it closes the whole window.
    f:SetScript("OnShow", guard(function(self)
        if InCombatLockdown() then return self:EnableKeyboard(false) end
        self:SetPropagateKeyboardInput(true)
        self:EnableKeyboard(true)
    end, where))
    f:SetScript("OnKeyDown", guard(function(self, key)
        if InCombatLockdown() then return end
        self:SetPropagateKeyboardInput(key ~= "ESCAPE")
        if key == "ESCAPE" then f.Close() end
    end, where))

    -- Closed by itself, or gone with its page or window: it doesn't come back with them.
    f:SetScript("OnHide", guard(function()
        shade:Hide()
        closed()
    end, where))

    function f.Open(to)
        f.window = to or f.window
        if box and box ~= f then box.Close() end
        local host, dark = hostOf(f.window)
        shade:SetParent(host)
        shade:ClearAllPoints()
        shade:SetPoint("TOPLEFT", host, "TOPLEFT", 3, host == f.window and -3 or 0)
        shade:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -3, 3)
        shade:SetFrameLevel(host:GetFrameLevel() + LIFT)
        shade.dark:SetShown(dark)
        shade:EnableMouse(dark)         -- a click beside the box does nothing
        shade:EnableMouseWheel(dark)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(shade:GetFrameLevel() + 5)
        local new = box ~= f
        box = f
        shade:Show()
        f:Show()
        if new then
            f.Say(nil)
            if spec.onOpen then ns.Call(spec.onOpen, where, f) end
        end
        f.Paint()
    end

    onStyle(function() if box == f then f.Paint() end end, where)
    return f
end

-- A window that closes slowly still shows its page for a moment.
ns.Listen("WindowClosed", function()
    if box and Window.Frame and box.window == Window.Frame() then box.Close() end
end, "box of a closed window")

---------------------------------------------------------------------------
-- The box to copy text from
---------------------------------------------------------------------------

local COPY_W, COPY_H = 620, 420
local copy                                -- made on first use

local function makeCopy(window)
    local f = Kit.Box(window, { where = "copy box", onClose = function(self) self.ask = nil end })
    copy = f
    f.hint = newText(f.body, "small")
    f.hint:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, 6)
    f.older = Kit.Link(f.body, "Older", function()
        f.part = f.part + 1
        f.Refill(true)
    end, nil, "copy box")
    f.older:SetPoint("RIGHT", f.body, "TOPRIGHT", 0, 0)
    f.newer = Kit.Link(f.body, "Newer", function()
        f.part = f.part - 1
        f.Refill(true)
    end, nil, "copy box")
    f.newer:SetPoint("RIGHT", f.older, "LEFT", -14, 0)
    f.hint:SetPoint("RIGHT", f.newer, "LEFT", -10, 0)

    local scroll = CreateFrame("ScrollFrame", nil, f.body)
    scroll:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, -20)
    scroll:SetPoint("BOTTOMRIGHT", f.body, "BOTTOMRIGHT", -10, 0)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetScript("OnTextChanged", guard(function(self, byPlayer)
        if byPlayer and f.words then      -- only to copy from
            self:SetText(f.words)
            self:HighlightText()
        end
        f.bar.Update()
    end, "copy box"))
    scroll:SetScrollChild(edit)
    f.edits[1] = edit
    f.edit, f.bar = edit, API.Scroll(scroll)

    function f.OnPaint()
        local _, size = f.hint:GetFont()
        edit:SetFont(API.Font(), px(size) > 0 and size or 12, "")
        edit:SetWidth(f:GetWidth() - 2 * BOX_PAD - 12)
        ink(edit, "TEXT")
        ink(f.hint, "LABEL")
    end

    -- take: the box gets the cursor, with everything in it selected
    function f.Refill(take)
        if not f.IsOpen() or not f.ask then return end
        local words, more, parts = f.ask(f.part)
        parts = parts or 1
        if f.part > parts then
            f.part = math.max(1, parts)
            words, more = f.ask(f.part)
        end
        if type(words) ~= "string" or words == "" then return f.Close() end
        f.hint:SetText("Press Ctrl+C, then Escape." .. (more and " " .. more or ""))
        f.newer:SetShown(parts > 1)
        f.older:SetShown(parts > 1)
        f.newer.SetOff(f.part <= 1, "These are the newest.")
        f.older.SetOff(f.part >= parts, "These are the oldest.")
        if words ~= f.words then
            f.words = words
            edit:SetText(words)
            if edit:HasFocus() then edit:HighlightText() end
        end
        if take then
            edit:SetFocus()
            edit:HighlightText()
        end
    end
    return f
end

function Kit.CopyBox(window, title, text, opts)
    local ask = type(text) == "function" and text or function() return text end
    local first = ask(1)
    if type(first) ~= "string" or first == "" then return nil end
    local f = copy or makeCopy(window)
    f.Close()
    f:SetSize(opts and opts.w or COPY_W, opts and opts.h or COPY_H)
    f.SetTitle(title)
    f.ask, f.part, f.words = ask, 1, nil
    f.Open(window)
    f.Refill(true)
    return f
end

---------------------------------------------------------------------------
-- A text box that suggests items
---------------------------------------------------------------------------

local FOUND_MOST, FOUND_ROW, FOUND_PAD, FOUND_LEAST = 8, 26, 5, 210
local TYPING = 0.2                        -- seconds without a key before it searches
local LINK_LIFE = 1                       -- seconds a Shift-clicked item is waited for
local NO_ICON = 134400                    -- the question mark
local NOTHING = "Nothing found. Shift-click the item, or type its number."
local finders = 0
local linked = {}                         -- the last Shift-clicked item: id, name, at

-- By its link: one name may stand for several items, or for one a search can't find.
ns.HookSecure(nil, "HandleModifiedItemClick", function(link)
    if finders == 0 or ns.IsSecret(link) or type(link) ~= "string" or not IsModifiedClick("CHATLINK") then return end
    local id = tonumber(link:match("item:(%d+)"))
    local name = id and C_Item.GetItemInfo(link)
    if ns.IsSecret(name) or type(name) ~= "string" then return end
    linked.id, linked.name, linked.at = id, strtrim(name), GetTime()
end, "item box link")

local hideFound

-- A click anywhere else shuts the list; the cursor stays in the box.
local function clickedAway()
    local f = finderList
    if f and f.edit and not f:IsMouseOver() and not f.edit:IsMouseOver() then hideFound() end
end

hideFound = function()
    local f = finderList
    if not f or not f.edit then return end
    f.edit = nil
    f:Hide()
    ns.Off("GLOBAL_MOUSE_DOWN", clickedAway)
end

local function lightFound(at)
    local f = finderList
    f.at = at
    for i, b in ipairs(f.rows) do b.hi:SetShown(i == at) end
end

local function foundRow(i)
    local f = finderList
    local b = CreateFrame("Button", nil, f)
    b:SetHeight(FOUND_ROW)
    b:SetPoint("TOPLEFT", f, "TOPLEFT", FOUND_PAD, -FOUND_PAD - (i - 1) * FOUND_ROW)
    b:SetPoint("RIGHT", f, "RIGHT", -FOUND_PAD, 0)
    b.hi = b:CreateTexture(nil, "BACKGROUND")
    b.hi:SetAllPoints(b)
    b.hi:SetColorTexture(1, 1, 1, 0.08)
    b.hi:Hide()
    b.name = newText(b, "body")
    if D.Has("itemicon") then
        D.ItemIcon(b, 18)
        b.edge:SetPoint("LEFT", b, "LEFT", 5, 0)
        b.name:SetPoint("LEFT", b.edge, "RIGHT", 7, 0)
    else
        b.name:SetPoint("LEFT", b, "LEFT", 6, 0)
    end
    b.name:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    b:SetScript("OnEnter", guard(function() lightFound(i) end, "item box list"))
    b:SetScript("OnClick", guard(function(self)
        if finderList.edit and self.hit then finderList.edit.Take(self.hit.itemID, self.hit.name) end
    end, "item box list"))
    f.rows[i] = b
    return b
end

local function showFound(edit, hits)
    local f = finderList
    if not f then
        f = CreateFrame("Frame", nil, edit)
        f:Hide()
        f:EnableMouse(true)
        f:SetClampedToScreen(true)
        API.Skin(f, { bgAlpha = 1 })
        f.rows = {}
        f.note = D.Text(f, "small", "LEFT")
        f.note:SetWordWrap(true)
        f.note:SetPoint("TOPLEFT", f, "TOPLEFT", FOUND_PAD + 6, -FOUND_PAD - 6)
        f:SetScript("OnHide", guard(function() hideFound() end, "item box list"))   -- with its page
        finderList = f
    end
    if f.edit ~= edit then
        hideFound()
        f.edit = edit
        f:SetParent(edit)
        f:ClearAllPoints()
        f:SetPoint("TOP" .. edit.align, edit, "BOTTOM" .. edit.align, 0, -3)
        f:SetFrameStrata("DIALOG")
        f:SetFrameLevel(edit:GetFrameLevel() + LIFT)
        ns.On("GLOBAL_MOUSE_DOWN", clickedAway, "item box list")
    end
    Kit.HideTip(edit)
    local w = math.max(FOUND_LEAST, px(edit:GetWidth()))
    f:SetWidth(w)
    for i, hit in ipairs(hits) do
        local b = f.rows[i] or foundRow(i)
        b.hit = hit
        if b.edge then D.SetItemIcon(b, hit.icon or NO_ICON, hit.quality) end
        b.name:SetText(hit.name or "")
        if hit.quality then b.name:SetTextColor(D.QualityColor(hit.quality)) else ink(b.name, "VALUE") end
        b:Show()
    end
    for i = #hits + 1, #f.rows do f.rows[i]:Hide() end
    f.note:SetShown(#hits == 0)
    local h = #hits * FOUND_ROW
    if #hits == 0 then
        f.note:SetWidth(w - 2 * FOUND_PAD - 12)
        f.note:SetText(NOTHING)
        ink(f.note, "LABEL")
        h = math.ceil(px(f.note:GetStringHeight())) + 12
    end
    f:SetHeight(h + 2 * FOUND_PAD)
    lightFound(0)
    f:Show()
end

function Kit.Finder(parent, spec)
    finders = finders + 1
    local key, where = "item box " .. finders, spec.where or "item box"
    local limit = spec.limit or FOUND_MOST
    local edit
    local query, hits = "", nil           -- what is typed, and what was found for it
    local entered, writing = false, false

    local function isOpen() return finderList ~= nil and finderList.edit == edit end
    local function hide() if isOpen() then hideFound() end end

    local function forget()
        hits, entered = nil, false
        ns.Debounce(key, 0, function() end)          -- drops a search that waits
        Maths.Find("", 1, function() end)            -- and one that runs
    end

    local function write(text)
        writing = true
        edit:SetText(text)
        writing = false
    end

    local function take(itemID, name)
        forget()
        hide()
        name = name or (Shopping.ItemInfo(itemID)) or ""
        query = strtrim(name)
        write(name)
        edit.itemID = itemID
        spec.onPick(itemID, name)
    end

    -- What Enter picks: the item of just that name, else the first.
    local function best()
        local want = query:lower()
        for _, hit in ipairs(hits) do
            if hit.name and hit.name:lower() == want then return hit end
        end
        return hits[1]
    end

    local function search()
        if query == "" then return end
        local id = tonumber(query:match("item:(%d+)"))
        if id then return take(id) end
        if linked.id and linked.name == query and GetTime() - linked.at < LINK_LIFE then
            id = linked.id
            linked.id = nil
            return take(id, query)
        end
        Maths.Find(query, limit, function(rows)
            if not rows or query == "" then return end
            hits = rows
            if not edit:IsVisible() then return end
            local first = entered and best()
            entered = false
            if first then return take(first.itemID, first.name) end
            if edit:HasFocus() then showFound(edit, rows) end
        end)
    end

    local function changed(text, byPlayer)
        if writing then return end
        text = strtrim(text or "")
        if text == query then return end
        -- a Shift-clicked item can land here a second time after it was taken
        if not byPlayer and text ~= "" and not linked.id and text == linked.name and GetTime() - linked.at < LINK_LIFE then
            return write(query)
        end
        query, edit.itemID = text, nil
        forget()
        if text == "" then return hide() end
        -- a Shift-clicked item lands in the box as its name, a pasted link is one already
        local now = not byPlayer or text:find("item:%d") ~= nil
        ns.Debounce(key, now and 0 or TYPING, search, where)
    end

    edit = API.Input(parent, { search = true, itemNames = true, height = Kit.H, hint = spec.hint or "Add an item by name",
                               onChange = guard(changed, where) })
    edit.w, edit.align = spec.w, spec.align or "LEFT"
    if spec.w then edit:SetWidth(spec.w) end
    D.LinkBox(edit, spec.tab)
    edit.Take = take

    edit:SetScript("OnEnterPressed", guard(function()
        local hit = isOpen() and hits and hits[finderList.at] or nil
        if hit then return take(hit.itemID, hit.name) end
        if spec.onEnter and query ~= "" then
            hide()
            return spec.onEnter(query)
        end
        if query == "" then return edit:ClearFocus() end
        if edit.itemID then return take(edit.itemID, query) end
        if hits then
            hit = best()
            if hit then take(hit.itemID, hit.name) end
            return
        end
        entered = true
        ns.Debounce(key, 0, search, where)
    end, where))
    edit:SetScript("OnArrowPressed", guard(function(_, arrow)
        if not isOpen() or not hits or #hits == 0 then return end
        local step = arrow == "DOWN" and 1 or arrow == "UP" and -1 or 0
        if step == 0 then return end
        local at = finderList.at + step
        lightFound(at < 1 and #hits or at > #hits and 1 or at)
    end, where))
    ns.HookScript(edit, "OnEditFocusLost", hide, where)
    Kit.AddTip(edit, function() return not isOpen() and (spec.hint or "Add an item by name") or nil end, function()
        if isOpen() then return nil end
        return valueOf(spec.tip) or "Part of a name, an item's number, or Shift-click an item while the cursor is in the box."
    end, where)

    function edit.Put(text, itemID)
        forget()
        hide()
        text = text or ""
        query = strtrim(text)
        write(text)
        edit.itemID = itemID
    end
    onStyle(hide)
    return edit
end
