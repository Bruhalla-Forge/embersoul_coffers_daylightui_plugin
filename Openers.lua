-- EmberSoul Coffers: the ways to open the window (GPL-3.0, see Core.lua).
--
--   * a button on the minimap, dragged round its edge (saved: open.angle, degrees)
--   * a button in the auction window's header and an icon in the bag window's icon row
--   * a text for DaylightUI's info bar with today's gold; the player picks its slot
--     (its tooltip and the minimap button's also have what to do now, from Todo.lua, and what
--     is still to buy)
--   * the "Open or close Coffers" key
-- The first three have a switch each (open.minimap, open.auction, open.bags) that
-- works at once. The slash commands are in Core.lua.
-- Signal out: DayTurned(), when the player's day has changed.

local ADDON, ns = ...
if ns.idle then return end

local API, D, Data, Ledger, Maths, Window = ns.API, ns.D, ns.Data, ns.Ledger, ns.Maths, ns.Window
local Todo, Shopping, Kit = ns.Todo, ns.Shopping, ns.Kit
local me = ns.me

local COIN = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\coin.png"
local LOGO = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\logo.png"
local KEY = "emberSoulCoffers"      -- our icon's name in DaylightUI's icon rows
local TEXT = "today"                -- our text's name in the info bar
local LINE = "Open or close the Coffers window."

local function clicked(button)
    if button == "RightButton" then return ns.OpenOptions() end
    ns.ToggleMain()
end

---------------------------------------------------------------------------
-- Today's gold
---------------------------------------------------------------------------

-- Every character on this market together. nil while there is nothing to go by.
local function today()
    if not Data.MarketKey() or not ns.Opt("ledger.on") then return nil end
    return Ledger.Totals(nil, 1)
end

local function whyNone()
    return ns.Opt("ledger.on") and "Waiting for the game to say which auction house you're on."
        or "Gold tracking is off. Turn it on in the Coffers options."
end

-- A gain in the good color, a loss in the bad one, nothing for neither.
local function netColor(net)
    local c = net ~= 0 and API.Colors()[net > 0 and "GOOD" or "BAD"]
    if c then return c[1], c[2], c[3] end
end

-- What needs the player, one line each: put(words, words at the right | nil). Crafts and deals
-- are left out: they are only worked out while someone looks at them.
local TO_DO = { undercut = true, expired = true, ending = true, ended = true, mail = true, scan = true }
local function toDo(put)
    if not Data.MarketKey() then return end
    for _, r in ipairs(ns.Call(Todo.List, "to do in a tooltip", TO_DO) or {}) do
        if r.state == "ok" then put(r.brief, r.right) end
    end
    local items = 0
    for _, r in ipairs(ns.Call(Shopping.GetList, "to buy in a tooltip") or {}) do
        if r.missing > 0 then items = items + 1 end
    end
    if items > 0 then
        local copper = ns.Call(Shopping.Total, "to buy in a tooltip") or 0
        put(items .. (items == 1 and " item" or " items") .. " still to buy", copper > 0 and "about " .. Kit.Short(copper) or nil)
    end
end

-- For a narrow slot: no copper from one gold up, no silver from a hundred.
local function short(copper)
    local size = math.abs(copper)
    local step = size >= 1000000 and 10000 or size >= 10000 and 100 or 1
    local n = math.floor(size / step) * step
    return D.Money(copper < 0 and -n or n, { sign = true, color = false })
end

---------------------------------------------------------------------------
-- The minimap button
---------------------------------------------------------------------------

local NAME = "EmberSoulCoffersDaylightMinimapButton"
local SIZE = 31
local OUT = 5              -- how far past the map's edge its middle sits
local button

-- DaylightUI's button drawer may have taken it: then its place is the drawer's.
local function onMap() return button ~= nil and button:GetParent() == Minimap end

local dragAngle            -- while it is dragged; saved as it is let go

-- DaylightUI's info panel, loaded before us, answers for the map's shape even while
-- it leaves the game's round map alone. Its map, once on, stays until a reload.
local panelShape = C_AddOns.IsAddOnLoaded("DaylightUI_InfoPanel") and _G.GetMinimapShape or nil
local panelMap = false

local function square()
    panelMap = panelMap or API.IsModuleEnabled("InfoPanel") and API.GetSetting("InfoPanel", "map.enabled") == true
    local shape = _G.GetMinimapShape     -- made by addons that change the map's shape
    if type(shape) ~= "function" or shape == panelShape and not panelMap then return false end
    return shape() == "SQUARE"
end

local function placeButton()
    if not onMap() then return end
    local a = math.rad(dragAngle or tonumber(ns.Opt("open.angle")) or ns.DEFAULTS.open.angle)
    local x, y = math.cos(a), math.sin(a)
    local rx, ry = Minimap:GetWidth() / 2 + OUT, Minimap:GetHeight() / 2 + OUT
    if square() then
        -- out along the same line until it meets the square's edge
        local far = math.max(math.abs(x), math.abs(y))
        x, y = x / far, y / far
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x * rx, y * ry)
end

local function follow()
    local cx, cy = GetCursorPosition()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    if ns.AnySecret(cx, cy, mx, my, scale) or not mx or scale <= 0 then return end
    local angle = math.floor(math.deg(math.atan2(cy / scale - my, cx / scale - mx)) + 0.5) % 360
    if angle == dragAngle then return end
    dragAngle = angle
    placeButton()
end

local function stopDrag()
    if not dragAngle then return end
    local angle = dragAngle
    dragAngle = nil
    button:SetScript("OnUpdate", nil)
    ns.SetOpt("open.angle", angle)
    placeButton()
end

local function buttonTip(self)
    if dragAngle then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Coffers")
    local t = today()
    if t then
        local r, g, b = netColor(t.net)
        if not r then r, g, b = 1, 1, 1 end
        GameTooltip:AddDoubleLine("Today", D.Money(t.net, { sign = true, color = false }), nil, nil, nil, r, g, b)
    else
        GameTooltip:AddLine(whyNone(), 1, 1, 1, true)
    end
    local text, value = API.Colors().TEXT, API.Colors().VALUE
    toDo(function(left, right)
        GameTooltip:AddDoubleLine(left, right or " ", text[1], text[2], text[3], value[1], value[2], value[3])
    end)
    GameTooltip:AddLine("Click to open or close it. Right-click for the options.", 0.7, 0.7, 0.7, true)
    if onMap() then GameTooltip:AddLine("Drag to move it around the minimap.", 0.7, 0.7, 0.7, true) end
    GameTooltip:Show()
end

local function makeButton()
    local b = CreateFrame("Button", NAME, Minimap)
    button = b
    b:SetSize(SIZE, SIZE)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    -- background, icon and border are the names DaylightUI's drawer dresses by
    b.background = b:CreateTexture(nil, "BACKGROUND")
    b.background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    b.background:SetSize(24, 24)
    b.background:SetPoint("CENTER", b, "CENTER", 0, 1)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetTexture(LOGO)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.icon:SetSize(22, 22)
    b.icon:SetPoint("CENTER", b, "CENTER", 0, 1)
    b.border = b:CreateTexture(nil, "OVERLAY")
    b.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    b.border:SetSize(53, 53)
    b.border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnClick", ns.Guard(function(_, which) clicked(which) end, "minimap button"))
    b:SetScript("OnDragStart", ns.Guard(function(self)
        if not onMap() then return end
        dragAngle = tonumber(ns.Opt("open.angle")) or ns.DEFAULTS.open.angle
        GameTooltip:Hide()
        self:SetScript("OnUpdate", ns.Guard(follow, "dragging the minimap button"))
    end, "dragging the minimap button"))
    b:SetScript("OnDragStop", ns.Guard(stopDrag, "dragging the minimap button"))
    b:SetScript("OnHide", ns.Guard(stopDrag, "dragging the minimap button"))
    b:SetScript("OnEnter", ns.Guard(buttonTip, "minimap button tip"))
    b:SetScript("OnLeave", ns.Guard(function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end, "minimap button tip"))
    ns.HookScript(Minimap, "OnSizeChanged", placeButton, "minimap button place")
end

local function paintButton()
    local on = ns.Opt("open.minimap") and Minimap ~= nil
    if on and not button then makeButton() end
    if not button then return end
    button:SetShown(on)
    if on then placeButton() end
end

local function placeSoon() ns.Debounce("openers.map", 0.1, placeButton, "minimap button place") end

-- At login, once more when DaylightUI has set up its map, on that map's settings, and
-- on the game's "rotate minimap", which makes that map round.
ns.Once("PLAYER_LOGIN", function()
    paintButton()
    ns.After(2, placeButton, "minimap button place")
end, "minimap button")
me.On("SettingChanged", ns.Guard(function(scope)
    if scope == "InfoPanel" then placeSoon() end
end, "minimap button place"))
ns.On("CVAR_UPDATE", function(_, name)
    if name == "rotateMinimap" then placeSoon() end
end, "minimap button place")

---------------------------------------------------------------------------
-- The button and the icon in DaylightUI's windows
---------------------------------------------------------------------------

local function icon(make, path, picture)
    if type(make) ~= "function" then return nil end
    return make({ key = KEY, icon = picture, text = "Coffers", tip = "Coffers", line = LINE, onClick = clicked,
        wanted = function() return ns.Opt(path) end })
end
local auctionIcon = icon(D.HeaderButton, "open.auction", LOGO)
local bagIcon = icon(D.BagIcon, "open.bags", COIN)

local function paintAll()
    paintButton()
    if auctionIcon then auctionIcon.Layout() end
    if bagIcon then bagIcon.Layout() end
end

---------------------------------------------------------------------------
-- The info bar text
---------------------------------------------------------------------------

local function sources(tip, dir)
    if type(Maths.Sources) ~= "function" then return end
    for _, row in ipairs(ns.Call(Maths.Sources, "info bar tooltip", nil, 1, dir, { limit = 3 }) or {}) do
        tip.Line("   " .. tostring(row.label), D.Money(row.value))
    end
end

local function textTip(tip)
    local t = today()
    if Data.MarketKey() then tip.Line("Gold on hand", D.Money(Ledger.TotalMoney(nil))) end
    if t then
        tip.Line("Earned today", D.Money(t.inn))
        if t.inn > 0 then sources(tip, "in") end
        tip.Line("Spent today", D.Money(t.out))
        if t.out > 0 then sources(tip, "out") end
    else
        tip.Text(whyNone())
    end
    toDo(function(left, right) tip.Line(left, right or " ") end)
    tip.Hint("Click: open or close Coffers. Right-click: options.")
end

me.AddDataText(TEXT, {
    label = "Coffers: gold today",
    text = function()
        local t = today()
        if not t then return "Today", ns.Opt("ledger.on") and "-" or "off" end
        return "Today", short(t.net), netColor(t.net)
    end,
    tooltip = textTip,
    click = function(which) clicked(which) end,
    icon = LOGO,
    sample = "+12g 50s",
})

local function redraw() me.UpdateDataText(TEXT) end
local function redrawSoon() ns.Debounce("openers.text", 0.3, redraw, "info bar text") end
for _, signal in ipairs({ "LedgerChanged", "PlayerReady", "MarketChanged", "DataReset" }) do
    ns.Listen(signal, redrawSoon, "info bar text")
end

-- Looks at least once an hour, so a change of the clock is noticed too.
local day
local function watchDay()
    local now = Data.Day()
    if day and now ~= day then
        redraw()
        ns.Fire("DayTurned")
        if Window.Refresh then Window.Refresh() end
    end
    day = now
    local c = date("*t")
    local left = 86400 - (c.hour * 3600 + c.min * 60 + c.sec) + 1
    ns.After(math.max(1, math.min(left, 3600)), watchDay, "the day's turn")
end
ns.Once("PLAYER_LOGIN", watchDay, "the day's turn")

---------------------------------------------------------------------------
-- The key and the switches
---------------------------------------------------------------------------

ns.KeyButton("toggle", function() ns.ToggleMain() end)

ns.Listen("SettingsChanged", function(path)
    path = tostring(path)
    if path == "open.angle" then return placeButton() end
    if path == "ledger.on" then return redrawSoon() end
    if path:find("^open") then paintAll() end
end, "ways to open the window")
D.Style(paintAll, "ways to open the window")     -- another profile has other switches

ns.Probe.Register("window", function(add)
    add("window: %s, tab %s", Window.IsOpen and Window.IsOpen() and "open" or "closed",
        tostring(Window.Tab and Window.Tab()))
    local spot = D.Settings and D.Settings()
    spot = spot and spot.spot
    add("window place: %s", type(spot) == "table" and (tostring(spot[1]) .. ", " .. tostring(spot[2])) or "the default")
    if not button then
        add("minimap button: %s", ns.Opt("open.minimap") and (Minimap and "not made yet" or "the game has no minimap") or "switched off")
    else
        local parent = button:GetParent()
        add("minimap button: %s, %s, angle %s, shape %s", button:IsShown() and "shown" or "switched off",
            onMap() and "on the map" or ("held by " .. tostring(parent and parent:GetDebugName())),
            tostring(ns.Opt("open.angle")), type(_G.GetMinimapShape) == "function" and tostring(_G.GetMinimapShape()) or "not said")
    end
    local function say(name, i, path, partName)
        local part = ns.Part(partName)
        local shown = i and i.Shown()
        add("%s: %s", name, part.off and ("off, " .. tostring(part.reason)) or not i and "not available"
            or shown == nil and "its window isn't made" or shown and "shown"
            or ns.Opt(path) and "missing" or "switched off")
    end
    say("auction window button", auctionIcon, "open.auction", "daylight.headericon")
    say("bag window icon", bagIcon, "open.bags", "daylight.bags")
    local slots = {}
    local full = ADDON .. ":" .. TEXT
    for _, where in ipairs({ { "data.slot", 5 }, { "databar.left", 4 }, { "databar.right", 4 } }) do
        for i = 1, where[2] do
            if API.GetSetting("InfoPanel", where[1] .. i) == full then slots[#slots + 1] = where[1] .. i end
        end
    end
    if API.GetSetting("InfoPanel", "databar.center") == full then slots[#slots + 1] = "databar.center" end
    add("data text: module %s, in %s", API.IsModuleEnabled("InfoPanel") and "on" or "off",
        #slots > 0 and table.concat(slots, ", ") or "no slot")
    local key = GetBindingKey("CLICK " .. ns.KEY_BUTTONS.toggle .. ":LeftButton")
    add("key: %s", key and tostring(key) or "none set")
end)
