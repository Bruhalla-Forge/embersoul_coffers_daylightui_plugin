-- EmberSoul Coffers: the Coffers window (GPL-3.0, see Core.lua).
--
-- One window with a tab for each page. This file owns the tabs, what opens it, the gold in
-- its header, the gear to the options and when a page is filled again; the pages themselves
-- come from their own files. The frame is DaylightUI's kind, made by D.Window
-- the first time it opens. It holds no secure frames, so it works in a fight.
--
--   Window.AddPage(id, { build = fn(page), fill = fn(page, arg), signals = { "LedgerChanged", ... } })
--       At file load, for one of the ids in TABS. page: a frame under the header, about
--       960 x 585; anchor to it. build runs once, right before the first fill. fill runs
--       each time the page shows, after its signals (0.3 s later, and only while it
--       is the shown page) and on a style change. arg is what Window.Open passed, nil on
--       any other fill. A new market and a reset of saved data fill every page again.
--       fill never runs before the market is known: the window shows a text until then.
--   Window.Open(id | nil, arg) -> bool   nil: the last tab of this session, first Overview.
--   Window.Close(), Window.Toggle(), Window.IsOpen() -> bool, Window.Tab() -> id | nil while closed
--   Window.Refresh(id | nil)   fills that page again now if it is the shown one (nil: whichever is)
--   Window.Frame() -> the window's frame | nil before its first Open
--   Window.Page(id | nil) -> the frame AddPage's build got | nil when it wasn't built yet.
--       nil: the page on screen
--   Signals out: WindowOpened(), WindowClosed().

local ADDON, ns = ...
if ns.idle then return end

local D, Data, Ledger = ns.D, ns.Data, ns.Ledger
local Window, Kit = ns.Window, ns.Kit

local NAME = "EmberSoulCoffersDaylightWindow"
local ICON = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\logo.png"
local GEAR = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\gear.png"
local W, H = 960, 642
local WAIT = 0.3          -- seconds a page waits for more changes before it is filled again

local TABS = {
    { id = "overview", text = "Overview", options = "window" },
    { id = "ledger", text = "Ledger", options = "data" },
    { id = "prices", text = "Prices", options = "tooltips" },
    { id = "make", text = "What to make", options = "professions" },
    { id = "shopping", text = "Shopping", options = "auctions" },
}   -- options: the page of the options the gear opens from there
local isTab = {}
for _, t in ipairs(TABS) do isTab[t.id] = t end

local pages = {}          -- id -> what AddPage was given
local frames = {}         -- id -> its frame, once built
local win                 -- D.Window's, from the first Open
local tried = false       -- D.Window was asked

---------------------------------------------------------------------------
-- Filling again
---------------------------------------------------------------------------

function Window.IsOpen() return win ~= nil and win.IsOpen() end
function Window.Tab() return win and win.Tab() or nil end
function Window.Frame() return win and win.frame or nil end
function Window.Page(id)
    id = id or Window.Tab()
    return id and frames[id] or nil
end

local due = {}            -- a page's id, or "any": it waits to be filled again

function Window.Refresh(id)
    if not Window.IsOpen() or (id ~= nil and id ~= win.Tab()) then return end
    due.any, due[win.Tab()] = nil, nil
    win.Refill()
end

local function refreshSoon(id)
    if not Window.IsOpen() or (id and id ~= win.Tab()) then return end
    local key = id or "any"
    due[key] = true
    ns.Debounce("window." .. key, WAIT, function()
        if due[key] then Window.Refresh(id) end
    end, "window refill")
end

function Window.AddPage(id, spec)
    if not isTab[id] or pages[id] or type(spec) ~= "table" then return false end
    pages[id] = spec
    for _, signal in ipairs(spec.signals or {}) do
        ns.Listen(signal, function() refreshSoon(id) end, "window refill")
    end
    return true
end

---------------------------------------------------------------------------
-- The header, and what stands in for the pages
---------------------------------------------------------------------------

local TIP_MOST = 12       -- characters named in the gold's tooltip
local hover               -- over the line with the gold: it has the tooltip

local function goldLine()
    local text = ""
    if Data.MarketKey() then
        local n = #Data.CharsOnMarket()
        text = "Gold on hand: " .. D.Money(Kit.Rounded(Ledger.TotalMoney(nil)), { pad = true }) .. (n > 1 and (" on " .. n .. " characters") or "")
    end
    if hover then
        hover:SetShown(text ~= "")
        hover:SetWidth(math.max(1, Kit.Wide(text)))
    end
    return text
end

-- To the copper: the line itself is rounded.
local function goldTip()
    local chars, lines = Kit.Chars(), {}
    for i, c in ipairs(chars) do
        if i > TIP_MOST then break end
        local copper = Ledger.Money(c.charKey)
        lines[i] = { c.label, copper and D.Money(copper) or "not seen yet" }
    end
    if #chars > TIP_MOST then lines[#lines + 1] = "and " .. (#chars - TIP_MOST) .. " more" end
    if #chars > 1 then lines[#lines + 1] = { "Together", D.Money(Ledger.TotalMoney(nil)) } end
    return lines
end

-- Only under the mouse, never in its way: the window is dragged by its header.
local function makeHover(frame)
    hover = CreateFrame("Frame", nil, frame)
    hover:SetPoint("TOPLEFT", frame, "TOPLEFT", 60, -28)      -- right of the logo, under the title
    hover:SetSize(1, 26)
    hover:EnableMouse(true)
    hover:SetMouseClickEnabled(false)
    Kit.AddTip(hover, "Gold on hand", goldTip, "window sub line")
end

local function subSoon()
    if not Window.IsOpen() then return end
    ns.Debounce("window.sub", WAIT, function() if Window.IsOpen() then win.Sub() end end, "window sub line")
end

local function waiting()
    if Data.MarketKey() then return nil end
    return "Waiting for the game to say which auction house you're on."
end

local function everything()
    subSoon()
    refreshSoon()
end
for _, signal in ipairs({ "PlayerReady", "MarketChanged", "DataReset" }) do ns.Listen(signal, everything, "window refill") end
ns.Listen("LedgerChanged", subSoon, "window sub line")

---------------------------------------------------------------------------
-- Open and close
---------------------------------------------------------------------------

local function make()
    if tried then return end
    tried = true
    local tabs = {}
    for i, t in ipairs(TABS) do
        local page = pages[t.id] or {}
        local build = page.build
        tabs[i] = { id = t.id, text = t.text, fill = page.fill, build = build and function(frame)
            frames[t.id] = frame
            return build(frame)
        end }
    end
    win = D.Window({
        name = NAME, w = W, h = H, title = "Coffers", icon = ICON,
        sub = goldLine, spot = D.Settings, wait = waiting, tabs = tabs,
        icons = { {
            key = "options", icon = GEAR, tip = "Coffers options",
            onClick = function()
                local tab = isTab[Window.Tab()]
                ns.OpenOptions(tab and tab.options)
            end,
        } },
        onOpen = function()
            if not hover then
                makeHover(win.frame)
                win.Sub()
            end
            ns.On("PLAYER_MONEY", subSoon, "window sub line")   -- also with gold tracking off
            ns.Fire("WindowOpened")
        end,
        onClose = function()
            ns.Off("PLAYER_MONEY", subSoon)
            ns.Fire("WindowClosed")
        end,
    })
end

function Window.Open(id, arg)
    if ns.dead then return false end
    make()
    if win and win.Open(id, arg) then return true end
    ns.OpenOptions()      -- no window with this DaylightUI; chat has said why
    return false
end

function Window.Close() if win then win.Close() end end

function Window.Toggle()
    if Window.IsOpen() then return Window.Close() end
    Window.Open()
end
