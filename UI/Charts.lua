-- EmberSoul Coffers: charts (GPL-3.0, see Core.lua).
--
-- Two charts and a list of bars in DaylightUI's fonts and colors. Each is a plain
-- frame: anchor it and give it a width; it draws again when its size or the player's
-- style changes.
--
--   local chart = Charts.Line(parent, opts)
--   chart:Set(series, opts)    series = { { points = { { day, value }, ... },
--       role = "accent", label = "Lowest", area = bool, dashed = bool, thick = 2 }, ... }
--       The first series is drawn on top, with a soft fill below it unless area = false.
--       Days are Data.Day() numbers, in any order. { day } or a value that isn't a plain
--       number is a gap. A day left out is not: the line runs straight across it.
--       No values: the empty text. A value with nothing next to it: a dot.
--
--   local chart = Charts.Bars(parent, opts)
--   chart:Set(bars, opts)      bars = { { day, up, down, label = text }, ... }, left to
--       right as given. up is drawn above the line, down below it; both are sizes, so
--       down is positive. label (optional) is used instead of the date. Fields of your own
--       (from, to, ...) stay on the bar that xText and onClick get, next to its day, up and
--       down. picked = true: a light band stands behind it, and it can always be clicked.
--       opts.up, opts.down = { role = "GOOD", label = "Earned" }, { role = "BAD", label = "Spent" }
--
-- opts for both, given when the chart is made or with any Set (then kept):
--   height   frame height (120), used when the chart is made; width: the same (else anchor it)
--   empty    text shown without data ("No data yet")
--   frame    true, bars only: without any amount the value lines and the days still show, with
--            the empty text between them
--   note     text in the middle of a line chart that has data; false takes it away
--   format   fn(value) -> text for the values (default: money)
--   xText    fn(day, bar | nil, full) -> text for the days (default: "Dec 10", "Today").
--            full = true: for the readout, where there is room for more words than below
--            the chart
--   legend   true or false (default: shown from two named series)
--   gap      least px between two value lines (32); more makes the chart calmer
--   axis     false hides the value labels and their lines
--   dates    false hides the day labels under the chart
--   zero     true starts a line chart's scale at 0 (bars always do)
--   onHover  fn(day | nil)
--   onClick  fn(day) on a line chart, fn(day, bar) on bars: a left click on what the readout
--            shows. The bar under the mouse lights up. A day with nothing on it can't be
--            clicked. Without onClick, clicks go to what lies under the chart.
--   hint     the readout's last line ("Click to see its entries"), or fn(day, bar) -> text;
--            left out where a click does nothing
-- A chart draws from 100 to 460 px high and 300 to 930 wide: how many value lines and dates
-- it shows follows its size and the text size, and no two labels touch.
-- role: "accent", a name from API.Colors() ("LABEL", "GOOD", ...), or { r, g, b }.
-- chart:Clear() empties it, chart:Redraw() draws again.
--
--   local list = Charts.HBars(parent, opts)     a row for each thing: words, a bar, an amount
--   list:Set(rows, words)   rows = { { label, value, text, tip, key }, ... }, as sorted by you.
--       text: the words on the right (default: value as gold). tip: another line for the
--       tooltip, which has the whole label and the share of the total. picked = true: the
--       row has a wash of the accent. Without a value it is grey, and can't be clicked unless
--       it is picked. Your own fields stay. words (optional): px the labels get at least,
--       so that the bars of two lists begin at the same place.
--   opts = { role = "GOOD", row = 24, max = 8, onClick = fn(row), empty = "Nothing yet", pad = 0 }
--       empty: text or fn() -> text.
--       pad: px kept free at both sides of the words; the light behind a row has them too.
--       More rows than max: the last line says "and N more", its tooltip names them.
--   list:Height() -> px. The frame sets its own height; anchor its top, left and right.
--
-- The readout under the mouse follows the cursor in an OnUpdate that is only set
-- while the mouse is over the chart.

local ADDON, ns = ...
if ns.idle then return end

local Charts, API, D, Data = ns.Charts, ns.API, ns.D, ns.Data

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local LEGEND_H, DATES_H, TOP_PAD = 18, 15, 6
local TICK_GAP, TICKS = 32, 10           -- least room between two value lines (opts.gap); most steps between them
local DATE_ROOM, DATE_GAP = 120, 8       -- a line chart's room for each date; least gap between two dates
local FRAME = 5000                       -- the value line an empty bar chart shows: 50 silver
local MARK = 8                           -- the dot on a line under the mouse; the line ends half of it from the sides
local BAR_W = 26                         -- widest bar; a high chart's bars may be wider
local DASH, DASH_GAP = 5, 3
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"   -- the game's own white disc

local all = setmetatable({}, { __mode = "k" })   -- every chart, for repaints

-- Secret values are asked about first: nothing may compare one.
local function valid(v)
    if ns.IsSecret(v) then return false end
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

---------------------------------------------------------------------------
-- Colors and words
---------------------------------------------------------------------------

local function colorOf(role)
    if type(role) == "table" and valid(role[1]) then return role[1], role[2], role[3] end
    if role == nil or role == "accent" then return API.Accent() end
    local c = API.Colors()[role]
    if c then return c[1], c[2], c[3] end
    return API.Accent()
end

local function ink(fs, role)
    local r, g, b = colorOf(role)
    fs:SetTextColor(r, g, b)
end

local function newText(parent, size, justify)
    local fs = D.Text(parent, size, justify)
    fs:SetWordWrap(false)
    return fs
end

local function dayText(day)
    if day == Data.Day() then return "Today" end
    -- day * 86400 is that date at 0:00 in UTC, whatever the player's clock says.
    if day > 10000 then return date("!%b ", day * 86400) .. tonumber((date("!%d", day * 86400))) end
    return tostring(day)
end

local function xText(s, x, bar, full)
    if s.opts.xText then return tostring(s.opts.xText(x, bar, full) or "") end
    if bar and bar.label then return tostring(bar.label) end
    return dayText(x)
end

local function valueText(s, v)
    if s.opts.format then return tostring(s.opts.format(v) or "") end
    return D.Money(v, { color = false })
end

-- step: from one value line to the next. A scale in gold starts at 0 gold, not 0 copper.
local function axisText(s, v, step)
    if s.opts.format then return tostring(s.opts.format(v) or "") end
    if v == 0 and step >= 10000 then return (D.Money(10000, { color = false }):gsub("1", "0", 1)) end
    return D.Money(v, { color = false })
end

---------------------------------------------------------------------------
-- Regions, reused from draw to draw
---------------------------------------------------------------------------

local MAKE = {
    pick = function(s) return s.plot:CreateTexture(nil, "BACKGROUND", nil, -2) end,
    grid = function(s) return s.plot:CreateTexture(nil, "BACKGROUND") end,
    area = function(s)
        local t = s.plot:CreateTexture(nil, "BORDER")
        t:SetColorTexture(1, 1, 1, 1)
        return t
    end,
    bar = function(s) return s.plot:CreateTexture(nil, "ARTWORK") end,
    dot = function(s)
        local t = s.plot:CreateTexture(nil, "OVERLAY")
        t:SetTexture(CIRCLE)
        return t
    end,
    value = function(s) return newText(s.frame, "tiny", "RIGHT") end,
    date = function(s) return newText(s.frame, "tiny", "CENTER") end,
}

-- sub: the draw order of a line within its layer, with a pool for each.
local function take(s, kind, sub)
    local key = sub and (kind .. sub) or kind
    local pool = s.pools[key]
    if not pool then
        pool = {}
        s.pools[key] = pool
    end
    local n = (s.used[key] or 0) + 1
    s.used[key] = n
    local r = pool[n]
    if not r then
        if kind == "line" then
            r = s.plot:CreateLine(nil, "ARTWORK", nil, sub)
        else
            r = MAKE[kind](s)
        end
        pool[n] = r
    end
    r:Show()
    return r
end

local function hideRest(s)
    for key, pool in pairs(s.pools) do
        for i = (s.used[key] or 0) + 1, #pool do pool[i]:Hide() end
    end
end

---------------------------------------------------------------------------
-- The readout
---------------------------------------------------------------------------

local function makeBox(s)
    local box = CreateFrame("Frame", nil, s.frame)
    box:SetFrameLevel(s.frame:GetFrameLevel() + 20)
    box:Hide()
    box.edge = box:CreateTexture(nil, "BACKGROUND", nil, 0)
    box.edge:SetAllPoints(box)
    box.back = box:CreateTexture(nil, "BACKGROUND", nil, 1)
    box.back:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
    box.back:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
    box.title = newText(box, "small", "LEFT")
    box.title:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -6)
    box.hint = newText(box, "small", "LEFT")
    box.rows = {}
    return box
end

local function paintBox(box)
    local cards = API.CardColors()
    local back = cards.window or { 0.07, 0.06, 0.05 }
    local edge = cards.cardEdge or { 0.3, 0.27, 0.22 }
    box.back:SetColorTexture(back[1], back[2], back[3], 1)
    box.edge:SetColorTexture(edge[1], edge[2], edge[3], 1)
end

-- rows = { { role, label, value }, ... }, the label in its role's color; x: the guide's spot in the plot; clear: how
-- far to stay from it; hint: a last line, or nil.
local function showBox(s, title, rows, x, clear, hint)
    local box = s.box
    if not box then
        box = makeBox(s)
        s.box = box
    end
    paintBox(box)
    box.title:SetText(title)
    ink(box.title, "TITLE")
    local width, labels, values = box.title:GetUnboundedStringWidth(), 0, 0
    local pitch = max(15, math.ceil(s.small) + 3)
    local y = -(pitch + 7)
    for i, row in ipairs(rows) do
        local r = box.rows[i]
        if not r then
            r = { label = newText(box, "small", "LEFT"), value = newText(box, "small", "LEFT") }
            box.rows[i] = r
        end
        r.mid = y - floor(pitch / 2)
        r.label:SetPoint("LEFT", box, "TOPLEFT", 8, r.mid)
        r.label:SetText(row.label)
        ink(r.label, row.role)
        r.value:SetText(row.value)
        ink(r.value, "VALUE")
        r.label:Show()
        r.value:Show()
        labels = max(labels, r.label:GetUnboundedStringWidth())
        values = max(values, r.value:GetUnboundedStringWidth())
        y = y - pitch
    end
    for i = 1, #rows do
        box.rows[i].value:SetPoint("LEFT", box, "TOPLEFT", 8 + math.ceil(labels) + 8, box.rows[i].mid)
    end
    if #rows > 0 then width = max(width, labels + 8 + values) end
    for i = #rows + 1, #box.rows do
        local r = box.rows[i]
        r.label:Hide()
        r.value:Hide()
    end
    box.hint:SetShown(hint ~= nil)
    if hint then
        box.hint:SetText(hint)
        ink(box.hint, "OFF")
        box.hint:SetPoint("LEFT", box, "TOPLEFT", 8, y - floor(pitch / 2))
        width = max(width, box.hint:GetUnboundedStringWidth())
        y = y - pitch
    end
    width = math.ceil(width) + 16
    local height = -y + 5
    box:SetSize(width, height)
    -- Beside the guide where there is room, and never past the chart's edge.
    local at = s.left + x + clear
    if at + width > s.W then at = s.left + x - clear - width end
    at = max(0, min(at, s.W - width))
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", s.frame, "TOPLEFT", at, -max(0, min(s.top, s.H - height)))
    box:Show()
end

-- The lit bar goes back to its own color.
local function unlight(s)
    for _, t in ipairs(s.lit or {}) do t.tex:SetColorTexture(t.r, t.g, t.b, 0.9) end
    s.lit = nil
    s.band:Hide()
end

local function hideHover(s)
    s.over = nil
    s.cursor = nil
    unlight(s)
    s.guide:Hide()
    for _, d in pairs(s.marks) do d:Hide() end
    if s.box then s.box:Hide() end
end

-- The point nearest to the cursor. Does something only when that changes.
local function follow(s)
    if not s.nearest then return end
    local left = s.plot:GetLeft()
    if not left then return end
    local cx = GetCursorPosition() / s.plot:GetEffectiveScale() - left
    if cx == s.cursor then return end
    s.cursor = cx
    local i = s.nearest(cx)
    if i == s.over then return end
    s.over = i
    s.hover(i)
end

---------------------------------------------------------------------------
-- What both charts share
---------------------------------------------------------------------------

local function hintText(s, day, bar)
    local hint = s.opts.hint
    if type(hint) == "function" then hint = hint(day, bar) end
    return hint and tostring(hint) or nil
end

local function setOpts(s, opts)
    if type(opts) ~= "table" then return end
    for k, v in pairs(opts) do s.opts[k] = v end
end

local function redraw(s) ns.Call(s.draw, "chart", s) end

local function newChart(parent, opts, draw)
    local c = CreateFrame("Frame", nil, parent)
    local s = { frame = c, opts = {}, pools = {}, used = {}, marks = {}, legend = {}, draw = draw,
                W = 0, H = 0, left = 0, top = 0 }
    setOpts(s, opts)
    c:SetHeight(s.opts.height or 120)
    if s.opts.width then c:SetWidth(s.opts.width) end

    s.plot = CreateFrame("Button", nil, c)
    s.plot:SetMouseClickEnabled(false)    -- begin() turns clicks on for a chart with onClick
    s.plot:SetMouseMotionEnabled(true)
    s.band = s.plot:CreateTexture(nil, "BACKGROUND", nil, -1)
    s.band:Hide()
    s.guide = s.plot:CreateTexture(nil, "OVERLAY", nil, 1)
    s.guide:Hide()
    s.empty = newText(c, "small", "CENTER")
    s.empty:SetWordWrap(true)
    s.empty:Hide()

    local update = ns.Guard(function() follow(s) end, "chart readout")
    local function stop()
        s.plot:SetScript("OnUpdate", nil)
        local was = s.over
        hideHover(s)
        if was and s.opts.onHover then s.opts.onHover(nil) end
    end
    s.plot:SetScript("OnEnter", function() s.plot:SetScript("OnUpdate", update) end)
    s.plot:SetScript("OnLeave", ns.Guard(stop, "chart readout"))
    s.plot:SetScript("OnHide", ns.Guard(stop, "chart readout"))
    s.plot:SetScript("OnClick", ns.Guard(function()
        follow(s)   -- the chart may have been drawn again since the last frame
        if s.over and s.click and s.opts.onClick then s.click(s.over) end
    end, "chart click"))
    c:SetScript("OnSizeChanged", function() redraw(s) end)

    function c:Redraw() redraw(s) end
    all[c] = s
    return c, s
end

-- Cuts the longest widths, evenly, until all of them fit in room.
local function squeeze(wide, room)
    local order = {}
    for i = 1, #wide do order[i] = i end
    table.sort(order, function(a, b) return wide[a] < wide[b] end)
    for k, i in ipairs(order) do
        wide[i] = max(1, min(wide[i], room / (#order - k + 1)))
        room = room - wide[i]
    end
end

local function layoutLegend(s, entries)
    local named = 0
    for _, e in ipairs(entries) do if e.label then named = named + 1 end end
    local on = s.opts.legend
    if on == nil then on = named >= 2 end
    if not on then named = 0 end
    local n, prev, wide = 0, nil, {}
    for _, e in ipairs(entries) do
        if named > 0 and e.label then
            n = n + 1
            local item = s.legend[n]
            if not item then
                item = { mark = s.frame:CreateTexture(nil, "ARTWORK"), text = newText(s.frame, "small", "LEFT") }
                item.mark:SetSize(10, 2)
                if prev then item.mark:SetPoint("LEFT", prev, "RIGHT", 12, 0) end
                item.text:SetPoint("LEFT", item.mark, "RIGHT", 5, 0)
                s.legend[n] = item
            end
            if not prev then item.mark:SetPoint("LEFT", s.frame, "TOPLEFT", 0, -(floor(s.small / 2) + 1)) end
            item.mark:SetColorTexture(colorOf(e.role))
            item.text:SetWidth(0)     -- as wide as its words
            item.text:SetText(tostring(e.label))
            wide[n] = item.text:GetUnboundedStringWidth()
            ink(item.text, "LABEL")
            item.mark:Show()
            item.text:Show()
            prev = item.text
        end
    end
    local room, total = s.W - n * 15 - max(0, n - 1) * 12, 0
    for i = 1, n do total = total + wide[i] end
    if total > room then
        squeeze(wide, room)
        for i = 1, n do s.legend[i].text:SetWidth(wide[i]) end
    end
    for i = n + 1, #s.legend do
        s.legend[i].mark:Hide()
        s.legend[i].text:Hide()
    end
    return n > 0 and max(LEGEND_H, math.ceil(s.small) + 6) or 0
end

-- 1, 2 or 5 times a power of ten, at or above v.
local function niceStep(v)
    if v <= 1 then return 1 end
    local size = 10 ^ floor(math.log10(v))
    local n = v / size
    return (n <= 1 and 1 or n <= 2 and 2 or n <= 5 and 5 or 10) * size
end

-- The next smaller one.
local function finerStep(step)
    local size = 10 ^ floor(math.log10(step))
    local n = step / size
    return (n > 5.5 and 5 or n > 2.5 and 2 or n > 1.5 and 1 or 0.5) * size
end

-- Starts a draw: measures, hides the last one's readout. False: no size yet.
local function begin(s)
    s.used = {}
    s.nearest, s.hover, s.click = nil, nil, nil
    hideHover(s)
    s.plot:SetMouseClickEnabled(s.opts.onClick and true or false)
    local _, size = s.empty:GetFont()
    s.small = valid(size) and size or 12      -- how high the two text sizes are now
    s.tiny = s.small * 10 / 12
    local W, H = s.frame:GetWidth(), s.frame:GetHeight()
    if not (valid(W) and valid(H)) or W < 20 or H < 20 then
        s.empty:Hide()
        hideRest(s)
        return false
    end
    s.W, s.H = W, H
    s.scale = s.frame:GetEffectiveScale()
    return true
end

local function snap(s, v) return PixelUtil.GetNearestPixelSize(v, s.scale) end
local function pixels(s, n) return PixelUtil.GetNearestPixelSize(n, s.scale, n) end

-- A sentence in the middle, or with its middle y px up the plot.
local function say(s, text, y)
    s.empty:SetText(text)
    s.empty:SetWidth(max(1, (y and s.PW or s.W) - 8))
    s.empty:ClearAllPoints()
    if y then
        s.empty:SetPoint("CENTER", s.plot, "BOTTOM", 0, y)
    else
        s.empty:SetPoint("CENTER", s.frame, "CENTER", 0, 0)
    end
    ink(s.empty, "LABEL")
    s.empty:Show()
end

local function showEmpty(s)
    layoutLegend(s, {})
    say(s, s.opts.empty or "No data yet")
    hideRest(s)
end

-- Places the plot for the values lo..hi, with labels and faint lines. Sets s.PW,
-- s.PH and returns Y(value) -> height in the plot.
local function layoutPlot(s, lo, hi, legendH)
    s.empty:Hide()
    s.top = legendH + max(TOP_PAD, math.ceil(s.tiny / 2) + 1)
    local bottom = s.opts.dates == false and 1 or max(DATES_H, math.ceil(s.tiny) + 5)
    s.PH = max(4, s.H - s.top - bottom)
    local function Y(v) return (v - lo) / (hi - lo) * s.PH end

    local labels, left = {}, 0
    if s.opts.axis ~= false then
        local gap = max(s.opts.gap or TICK_GAP, s.tiny * 2 + 8, s.PH / TICKS)
        local step = niceStep((hi - lo) / max(1, floor(s.PH / gap + 0.001)))
        -- One line says nothing about the scale. Where a round step is too coarse for a
        -- second one, take as many of a finer step as the text is high.
        local finer = step
        for _ = 1, 4 do
            if finer <= 1 or floor(hi / step) > math.ceil(lo / step) then break end
            finer = finerStep(finer)
            step = finer * max(1, math.ceil((s.tiny + 2) / (finer / (hi - lo) * s.PH)))
        end
        local v = math.ceil(lo / step) * step
        while v <= hi and #labels < 12 do
            local fs = take(s, "value")
            fs:SetText(axisText(s, v, step))
            ink(fs, "LABEL")
            labels[#labels + 1] = { fs = fs, v = v }
            left = max(left, fs:GetUnboundedStringWidth())
            v = v + step
        end
        left = min(math.ceil(left) + 7, floor(s.W * 0.45))
    end
    s.left = snap(s, left)
    s.PW = max(4, s.W - s.left)
    s.plot:ClearAllPoints()
    s.plot:SetPoint("TOPLEFT", s.frame, "TOPLEFT", s.left, -s.top)
    s.plot:SetSize(s.PW, s.PH)

    local lr, lg, lb = colorOf("LABEL")
    for _, l in ipairs(labels) do
        local y = snap(s, Y(l.v))
        l.fs:ClearAllPoints()
        l.fs:SetPoint("RIGHT", s.plot, "BOTTOMLEFT", -7, y)
        local line = take(s, "grid")
        line:SetColorTexture(lr, lg, lb, l.v == 0 and 0.35 or 0.12)
        line:ClearAllPoints()
        line:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", 0, y)
        line:SetSize(s.PW, pixels(s, 1))
    end
    return Y
end

-- A day label with its middle at x, or as near as the plot's sides allow; stray: how
-- far it may be moved for that. Returns its width, and whether it was placed: not where
-- it would touch one placed before it in this draw (s.dates).
local function placeDate(s, text, x, stray)
    local fs = take(s, "date")
    fs:SetText(text)
    local wide = fs:GetUnboundedStringWidth()
    local at = max(wide / 2, min(x, s.PW - wide / 2))
    local fits = not stray or abs(at - x) <= stray
    for _, d in ipairs(s.dates) do
        if abs(at - d.x) < (wide + d.wide) / 2 + DATE_GAP then fits = false end
    end
    if not fits then
        s.used.date = s.used.date - 1
        fs:Hide()
        return wide, false
    end
    s.dates[#s.dates + 1] = { x = at, wide = wide }
    ink(fs, "LABEL")
    fs:ClearAllPoints()
    fs:SetPoint("TOP", s.plot, "BOTTOMLEFT", at, -4)
    return wide, true
end

local function showGuide(s, x)
    local r, g, b = colorOf("TEXT")
    s.guide:SetColorTexture(r, g, b, 0.35)
    s.guide:ClearAllPoints()
    local wide = pixels(s, 1)
    s.guide:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", min(snap(s, x), s.PW - wide), 0)
    s.guide:SetSize(wide, s.PH)
    s.guide:Show()
end

local function showMark(s, i, role, x, y)
    local d = s.marks[i]
    if not d then
        d = s.plot:CreateTexture(nil, "OVERLAY", nil, 2)
        d:SetTexture(CIRCLE)
        d:SetSize(MARK, MARK)
        s.marks[i] = d
    end
    d:SetVertexColor(colorOf(role))
    d:ClearAllPoints()
    d:SetPoint("CENTER", s.plot, "BOTTOMLEFT", x, y)
    d:Show()
end

---------------------------------------------------------------------------
-- Line chart
---------------------------------------------------------------------------

local function byDay(a, b) return a[1] < b[1] end

-- Our own copy of a series: sorted days, false for a gap.
local function readSeries(e)
    local out = { role = e.role, label = e.label, area = e.area, dashed = e.dashed, thick = e.thick,
                  points = {}, at = {} }
    for _, p in ipairs(type(e.points) == "table" and e.points or {}) do
        if type(p) == "table" and valid(p[1]) then
            out.points[#out.points + 1] = { p[1], valid(p[2]) and p[2] or false }
        end
    end
    table.sort(out.points, byDay)
    for _, p in ipairs(out.points) do out.at[p[1]] = p[2] end
    return out
end

local function drawSegment(s, e, sub, x0, y0, x1, y1, phase)
    local thick = pixels(s, e.thick or 2)
    local function piece(ax, ay, bx, by)
        local line = take(s, "line", sub)
        line:SetThickness(thick)
        line:SetColorTexture(e.r, e.g, e.b, 1)
        line:SetStartPoint("BOTTOMLEFT", s.plot, ax, ay)
        line:SetEndPoint("BOTTOMLEFT", s.plot, bx, by)
    end
    if not e.dashed then
        piece(x0, y0, x1, y1)
        return phase
    end
    -- phase: how far into a dash and its gap the line is, carried over the points.
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    local t = 0
    while t < len - 0.01 do
        local on = phase < DASH
        local go = min(len - t, max(0.01, (on and DASH or DASH + DASH_GAP) - phase))
        if on then
            piece(x0 + dx * t / len, y0 + dy * t / len, x0 + dx * (t + go) / len, y0 + dy * (t + go) / len)
        end
        t = t + go
        phase = phase + go
        if phase >= DASH + DASH_GAP - 0.01 then phase = 0 end
    end
    return phase
end

-- The soft fill under one segment: upright strips on whole pixels, so no two overlap.
local function fillUnder(s, x0, y0, x1, y1, low, high)
    local wide = max(pixels(s, 1), min(4, s.PW / 120))
    local a, stop = snap(s, x0), snap(s, x1)
    while a < stop - 0.001 do
        local b = min(stop, snap(s, a + wide))
        if b <= a then b = stop end
        local h = y0 + (y1 - y0) * ((a + b) / 2 - x0) / max(0.001, x1 - x0)
        h = max(min(y0, y1), min(max(y0, y1), h))
        if h >= 0.5 then
            local t = take(s, "area")
            t:SetGradient("VERTICAL", low, high)
            t:ClearAllPoints()
            t:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", a, 0)
            t:SetSize(b - a, h)
        end
        a = b
    end
end

local function drawLine(s)
    if not begin(s) then return end
    local series = s.series or {}
    local lo, hi
    for _, e in ipairs(series) do
        for _, p in ipairs(e.points) do
            local v = p[2]
            if v then
                lo = lo and min(lo, v) or v
                hi = hi and max(hi, v) or v
            end
        end
    end
    if not lo then return showEmpty(s) end

    local least = lo
    local pad = (hi - lo) * 0.08
    if pad <= 0 then pad = max(1, abs(hi) * 0.1) end
    lo, hi = lo - pad, hi + pad
    if s.opts.zero then lo, hi = min(lo, 0), max(hi, 0) end
    if least >= 0 and (lo < 0 or s.opts.zero) then lo = 0 end
    local Y = layoutPlot(s, lo, hi, layoutLegend(s, series))

    -- The days any series has, oldest first.
    local days, seen = {}, {}
    for _, e in ipairs(series) do
        for _, p in ipairs(e.points) do
            if not seen[p[1]] then
                seen[p[1]] = true
                days[#days + 1] = p[1]
            end
        end
    end
    table.sort(days)
    local first, last = days[1], days[#days]
    local function X(day)
        if last == first then return s.PW / 2 end
        return MARK / 2 + (day - first) / (last - first) * (s.PW - MARK)
    end

    for i = #series, 1, -1 do
        local e = series[i]
        local r, g, b = colorOf(e.role)
        e.r, e.g, e.b = r, g, b
        local sub = max(0, 7 - i)
        local area = e.area
        if area == nil then area = i == 1 end
        local low, high = CreateColor(r, g, b, 0.02), CreateColor(r, g, b, 0.20)
        local phase = 0
        for k, p in ipairs(e.points) do
            local v = p[2]
            if v then
                local after, before = e.points[k + 1], e.points[k - 1]
                if after and after[2] then
                    local x0, y0, x1, y1 = X(p[1]), Y(v), X(after[1]), Y(after[2])
                    if area then fillUnder(s, x0, y0, x1, y1, low, high) end
                    phase = drawSegment(s, e, sub, x0, y0, x1, y1, phase)
                elseif not (before and before[2]) then
                    local d = take(s, "dot")
                    d:SetSize(6, 6)
                    d:SetVertexColor(r, g, b)
                    d:ClearAllPoints()
                    d:SetPoint("CENTER", s.plot, "BOTTOMLEFT", X(p[1]), Y(v))
                end
            end
        end
    end

    if s.opts.dates ~= false then
        -- The newest and the oldest day, then as many whole steps between as have room,
        -- none of them right beside the oldest.
        s.dates = {}
        local wide = placeDate(s, xText(s, last), X(last))
        if first < last then
            wide = max(wide, (placeDate(s, xText(s, first), 0)))
            local steps = max(1, floor(s.PW / max(DATE_ROOM, wide + 24)))
            local step = max(1, math.ceil((last - first) / steps))
            for day = last - step, first + math.ceil(step / 2), -step do placeDate(s, xText(s, day), X(day)) end
        end
    end
    if s.opts.note then say(s, s.opts.note, s.PH / 2) end
    hideRest(s)

    s.nearest = function(cx)
        local best, gap
        for i = 1, #days do
            local d = abs(X(days[i]) - cx)
            if not gap or d < gap then best, gap = i, d end
        end
        return best
    end
    s.click = function(i)
        for _, e in ipairs(series) do
            if e.at[days[i]] then return s.opts.onClick(days[i]) end
        end
    end
    s.hover = function(i)
        local day = days[i]
        local x = X(day)
        showGuide(s, x)
        local rows, any = {}, false
        for k, e in ipairs(series) do
            local v = e.at[day]
            if v then
                any = true
                showMark(s, k, e.role, x, Y(v))
            elseif s.marks[k] then
                s.marks[k]:Hide()
            end
            rows[k] = { role = e.role, label = tostring(e.label or ""), value = v and valueText(s, v) or "-" }
        end
        showBox(s, xText(s, day, nil, true), rows, x, 10, (any or not s.opts.onClick) and hintText(s, day) or nil)
        if s.opts.onHover then s.opts.onHover(day) end
    end
end

function Charts.Line(parent, opts)
    local c, s = newChart(parent, opts, drawLine)
    function c:Set(series, more)
        setOpts(s, more)
        local list = {}
        for _, e in ipairs(type(series) == "table" and series or {}) do list[#list + 1] = readSeries(e) end
        s.series = list
        redraw(s)
    end
    function c:Clear() self:Set({}) end
    return c
end

---------------------------------------------------------------------------
-- Bar chart
---------------------------------------------------------------------------

local function clickable(b) return b.picked or (b.up or 0) > 0 or (b.down or 0) > 0 end

local function drawBars(s)
    if not begin(s) then return end
    local bars = s.bars or {}
    local n = #bars
    local up = s.opts.up or { role = "GOOD", label = "In" }
    local down = s.opts.down or { role = "BAD", label = "Out" }
    local upMax, downMax = 0, 0
    for _, b in ipairs(bars) do
        upMax, downMax = max(upMax, b.up or 0), max(downMax, b.down or 0)
    end
    local none = upMax <= 0 and downMax <= 0
    if none and not (s.opts.frame and n > 0) then return showEmpty(s) end

    local entries = { up }
    if s.opts.down or downMax > 0 then entries[2] = down end
    -- One scale both ways: the same amount is the same height up or down.
    local lo, hi = -downMax * 1.05, upMax * 1.05
    if none then lo, hi = -FRAME * 0.4, FRAME * 1.2 end
    local Y = layoutPlot(s, lo, hi, layoutLegend(s, entries))
    local base = snap(s, Y(0))
    local slot = s.PW / n
    local wide = max(pixels(s, 1), snap(s, min(BAR_W + max(0, s.PH - 200) * 0.1, slot * 0.7)))
    local function center(i) return (i - 0.5) * slot end

    local drawn = {}
    local function bar(i, color, amount, below)
        local t = take(s, "bar")
        drawn[i] = drawn[i] or {}
        table.insert(drawn[i], { tex = t, r = color[1], g = color[2], b = color[3] })
        t:SetColorTexture(color[1], color[2], color[3], 0.9)
        t:ClearAllPoints()
        t:SetPoint(below and "TOPLEFT" or "BOTTOMLEFT", s.plot, "BOTTOMLEFT", snap(s, center(i) - wide / 2), base)
        t:SetSize(wide, max(pixels(s, 1), abs(Y(amount) - Y(0))))
    end
    local upColor, downColor = { colorOf(up.role or "GOOD") }, { colorOf(down.role or "BAD") }
    for i, b in ipairs(bars) do
        if b.up and b.up > 0 then bar(i, upColor, b.up) end
        if b.down and b.down > 0 then bar(i, downColor, b.down, true) end
    end
    for i, b in ipairs(bars) do
        if b.picked then
            local t = take(s, "pick")
            local from, to = snap(s, (i - 1) * slot), snap(s, i * slot)
            t:SetColorTexture(1, 1, 1, 0.09)
            t:ClearAllPoints()
            t:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", from, 0)
            t:SetSize(max(pixels(s, 1), to - from), s.PH)
        end
    end
    if none then say(s, s.opts.empty or "No data yet", (Y(0) + Y(FRAME)) / 2) end
    if s.opts.axis == false then
        local line = take(s, "grid")
        local r, g, b = colorOf("LABEL")
        line:SetColorTexture(r, g, b, 0.35)
        line:ClearAllPoints()
        line:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", 0, base)
        line:SetSize(s.PW, pixels(s, 1))
    end

    if s.opts.dates ~= false then
        -- As many as fit, counted back from the newest.
        local every, widest = max(1, math.ceil(46 / slot)), 0
        local again
        repeat
            s.dates, s.used.date = {}, 0
            again = false
            for i = n, 1, -every do
                -- Only the newest may stand beside its bar when bars are thin.
                widest = max(widest, (placeDate(s, xText(s, bars[i].day, bars[i]), center(i), i < n and max(1, slot / 4) or nil)))
                if n > 1 and every < n and widest + DATE_GAP > every * slot then
                    every = min(n, math.ceil((widest + DATE_GAP) / slot))
                    again = true
                    break
                end
            end
        until not again
    end
    hideRest(s)

    s.nearest = function(cx) return max(1, min(n, floor(cx / slot) + 1)) end
    s.click = function(i)
        if clickable(bars[i]) then s.opts.onClick(bars[i].day, bars[i]) end
    end
    s.hover = function(i)
        local b = bars[i]
        local open = s.opts.onClick and clickable(b)
        unlight(s)
        if open then
            s.guide:Hide()
            local r, g, b3 = colorOf("TEXT")
            local w = max(slot, wide, 3)
            local x = max(0, min(center(i) - w / 2, s.PW - w))
            s.band:SetColorTexture(r, g, b3, 0.10)
            s.band:ClearAllPoints()
            s.band:SetPoint("BOTTOMLEFT", s.plot, "BOTTOMLEFT", x, 0)
            s.band:SetSize(min(w, s.PW), s.PH)
            s.band:Show()
            s.lit = drawn[i]
            for _, t in ipairs(s.lit or {}) do
                t.tex:SetColorTexture(t.r + (1 - t.r) * 0.35, t.g + (1 - t.g) * 0.35, t.b + (1 - t.b) * 0.35, 1)
            end
        else
            showGuide(s, center(i))
        end
        local rows = { { role = up.role or "GOOD", label = up.label or "In", value = b.up and valueText(s, b.up) or "-" } }
        if entries[2] then
            rows[2] = { role = down.role or "BAD", label = down.label or "Out", value = b.down and valueText(s, b.down) or "-" }
        end
        showBox(s, xText(s, b.day, b, true), rows, center(i), max(10, wide / 2 + 6),
            (open or not s.opts.onClick) and hintText(s, b.day, b) or nil)
        if s.opts.onHover then s.opts.onHover(b.day) end
    end
end

function Charts.Bars(parent, opts)
    local c, s = newChart(parent, opts, drawBars)
    function c:Set(bars, more)
        setOpts(s, more)
        local list = {}
        for _, b in ipairs(type(bars) == "table" and bars or {}) do
            if type(b) == "table" and valid(b[1]) then
                local copy = {}
                for k, v in pairs(b) do
                    if type(k) == "string" then copy[k] = v end
                end
                copy.day, copy.up, copy.down = b[1], valid(b[2]) and b[2] or nil, valid(b[3]) and b[3] or nil
                list[#list + 1] = copy
            end
        end
        s.bars = list
        redraw(s)
    end
    function c:Clear() self:Set({}) end
    return c
end

---------------------------------------------------------------------------
-- Bars lying down, one a row
---------------------------------------------------------------------------

local lists = setmetatable({}, { __mode = "k" })   -- every one, for repaints
local ROW_GAP, BAR_H, MIN_BAR = 10, 8, 24
local PICKED, PICKED_OVER = 0.18, 0.28              -- how strong the accent is behind a picked row

local function rowValue(r)
    if r.text ~= nil then return tostring(r.text) end
    return valid(r.value) and D.Money(r.value) or "-"
end

local function some(r) return r ~= nil and valid(r.value) and r.value > 0 end

local function rowOpen(s, r) return s.opts.onClick ~= nil and r ~= nil and (r.picked or some(r)) end

-- The light behind a row: the accent on a picked one, a grey under the mouse.
local function light(b, over)
    local r = b.data
    if r and r.picked then
        API.PaintAccent(b.lit, over and PICKED_OVER or PICKED)
    elseif over then
        local lr, lg, lb = colorOf("LABEL")
        b.lit:SetVertexColor(lr, lg, lb, 0.10)
    end
    b.lit:SetShown(r ~= nil and (r.picked or over and rowOpen(b.list, r)) and true or false)
end

local function showRowTip(b)
    local s = b.list
    local c = API.Colors()
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if b.rest then
        GameTooltip:SetText(b.label:GetText(), c.TITLE[1], c.TITLE[2], c.TITLE[3])
        for i = b.rest, #s.rows do
            local r = s.rows[i]
            GameTooltip:AddDoubleLine(tostring(r.label or ""), rowValue(r), c.TEXT[1], c.TEXT[2], c.TEXT[3],
                c.VALUE[1], c.VALUE[2], c.VALUE[3])
        end
    else
        local r = b.data
        GameTooltip:SetText(tostring(r.label or ""), c.TITLE[1], c.TITLE[2], c.TITLE[3], 1, true)
        local words = rowValue(r)
        if s.total > 0 and valid(r.value) and r.value > 0 then
            local pct = floor(r.value * 100 / s.total + 0.5)
            words = words .. " (" .. (pct < 1 and "under 1" or pct) .. "% of the total)"
        end
        GameTooltip:AddLine(D.TipLine(words), c.VALUE[1], c.VALUE[2], c.VALUE[3])
        if r.tip then GameTooltip:AddLine(D.TipLine(tostring(r.tip)), c.LABEL[1], c.LABEL[2], c.LABEL[3], true) end
    end
    GameTooltip:Show()
end

local function hideRowTip(b)
    light(b, false)
    if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
end

local function makeRow(s, i)
    local b = CreateFrame("Button", nil, s.frame)
    b.list = s
    b:SetHeight(s.rowH)
    b:SetPoint("TOPLEFT", s.frame, "TOPLEFT", 0, -(i - 1) * s.rowH)
    b:SetPoint("RIGHT", s.frame, "RIGHT", 0, 0)
    b.lit = b:CreateTexture(nil, "BACKGROUND")
    b.lit:SetTexture("Interface\\Buttons\\WHITE8X8")
    b.lit:SetAllPoints(b)
    b.lit:Hide()
    b.label = newText(b, "small", "LEFT")
    b.label:SetPoint("LEFT", b, "LEFT", s.pad, 0)
    b.value = newText(b, "small", "RIGHT")
    b.value:SetPoint("RIGHT", b, "RIGHT", -s.pad, 0)
    b.track = b:CreateTexture(nil, "ARTWORK", nil, 0)
    b.bar = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.bar:SetPoint("LEFT", b.track, "LEFT", 0, 0)
    b:SetScript("OnEnter", ns.Guard(function(self)
        light(self, true)
        showRowTip(self)
    end, "bar list tooltip"))
    b:SetScript("OnLeave", ns.Guard(hideRowTip, "bar list tooltip"))
    b:SetScript("OnHide", ns.Guard(hideRowTip, "bar list tooltip"))
    b:SetScript("OnClick", ns.Guard(function(self)
        if rowOpen(s, self.data) then s.opts.onClick(self.data) end
    end, "bar list click"))
    s.lines[i] = b
    return b
end

local function drawList(s)
    local W, n = s.frame:GetWidth(), #s.rows
    if valid(W) then W = W - 2 * s.pad end
    local cut = n > s.max
    local whole = cut and s.max - 1 or n   -- rows with a bar; a cut list ends on "and N more"
    s.empty:SetShown(n == 0)
    local words = s.opts.empty
    s.empty:SetText(type(words) == "function" and words() or words or "Nothing yet")
    ink(s.empty, "LABEL")

    local labelW, valueW, top = s.words, 0, 0
    s.total = 0
    for i, r in ipairs(s.rows) do
        if valid(r.value) and r.value > 0 then
            s.total = s.total + r.value
            if i <= whole then top = max(top, r.value) end
        end
    end
    for i = 1, cut and whole + 1 or whole do
        local b, r = s.lines[i] or makeRow(s, i), s.rows[i]
        b.rest = i > whole and i or nil
        b.data = not b.rest and r or nil
        b.label:SetText(b.rest and ("and " .. (n - whole) .. " more") or tostring(r.label or ""))
        b.value:SetText(b.rest and "" or rowValue(r))
        ink(b.label, b.rest and "LABEL" or some(r) and "TEXT" or "OFF")
        ink(b.value, some(r) and "VALUE" or "OFF")
        if not b.rest then
            labelW = max(labelW, math.ceil(b.label:GetUnboundedStringWidth()) + 1)
            valueW = max(valueW, math.ceil(b.value:GetUnboundedStringWidth()) + 1)
        end
        b:Show()
    end
    for i = (cut and whole + 1 or whole) + 1, #s.lines do
        s.lines[i].data, s.lines[i].rest = nil, nil
        s.lines[i]:Hide()
    end
    if not valid(W) or W < 20 then return end   -- no size yet: OnSizeChanged draws again

    -- The amount is always whole; long words are cut short before the bar goes.
    valueW = min(valueW, W)
    labelW = min(labelW, max(floor(W * 0.4), W - valueW - ROW_GAP * 2 - floor(W * 0.35)))
    local room = W - labelW - valueW - ROW_GAP * 2
    local bars = room >= MIN_BAR
    if not bars then labelW = max(1, W - valueW - ROW_GAP) end
    local scale = s.frame:GetEffectiveScale()
    local r, g, b3 = colorOf(s.opts.role or "GOOD")
    local lr, lg, lb = colorOf("LABEL")
    for i = 1, cut and whole + 1 or whole do
        local b = s.lines[i]
        local value = b.data and b.data.value
        light(b, b:IsMouseOver())
        b.label:SetWidth(b.rest and W or labelW)
        b.track:SetShown(bars and not b.rest)
        b.track:SetColorTexture(lr, lg, lb, 0.12)
        b.track:ClearAllPoints()
        b.track:SetPoint("LEFT", b, "LEFT", s.pad + labelW + ROW_GAP, 0)
        b.track:SetSize(max(1, room), BAR_H)
        local on = bars and valid(value) and value > 0
        b.bar:SetShown(on and true or false)
        if on then
            b.bar:SetColorTexture(r, g, b3, 0.9)
            b.bar:SetSize(PixelUtil.GetNearestPixelSize(room * value / top, scale, 2), BAR_H)
        end
    end
end

function Charts.HBars(parent, opts)
    local c = CreateFrame("Frame", nil, parent)
    local s = { frame = c, opts = type(opts) == "table" and opts or {}, rows = {}, lines = {}, total = 0, words = 0 }
    s.rowH = s.opts.row or 24
    s.max = max(2, s.opts.max or 8)
    s.pad = s.opts.pad or 0
    s.empty = newText(c, "small", "LEFT")
    s.empty:SetWordWrap(true)
    s.empty:SetPoint("TOPLEFT", c, "TOPLEFT", s.pad, -5)
    s.empty:SetPoint("RIGHT", c, "RIGHT", -s.pad, 0)
    s.draw = function()
        drawList(s)
        c:SetHeight(c:Height())
    end
    c:SetHeight(s.rowH)
    c:SetScript("OnSizeChanged", ns.Guard(function(_, w)
        if w == s.width then return end   -- only the height, which is ours
        s.width = w
        s.draw()
    end, "bar list"))

    function c:Height()
        local n = min(#s.rows, s.max)
        if n > 0 then return n * s.rowH end
        return max(s.rowH, math.ceil(s.empty:GetStringHeight() or 0) + 10)
    end
    function c:Set(rows, words)
        s.words = valid(words) and words or 0
        s.rows = {}
        for _, r in ipairs(type(rows) == "table" and rows or {}) do
            if type(r) == "table" then s.rows[#s.rows + 1] = r end
        end
        ns.Call(s.draw, "bar list")
    end
    lists[c] = s
    ns.Call(s.draw, "bar list")
    return c
end

D.Style(function()
    for _, s in pairs(all) do redraw(s) end
    for _, s in pairs(lists) do ns.Call(s.draw, "bar list") end
end, "chart style")
