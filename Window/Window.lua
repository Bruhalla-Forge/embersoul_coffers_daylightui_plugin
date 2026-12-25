-- EmberSoul Coffers: the Coffers window (GPL-3.0, see Core.lua).
--
-- One window with a tab for each page. This file owns the tabs, what opens it,
-- the gold in its header and when a page is filled again; the pages themselves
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
--   Signals out: WindowOpened(), WindowClosed().

local ADDON, ns = ...
if ns.idle then return end

local D, Data, Ledger = ns.D, ns.Data, ns.Ledger
local Window = ns.Window

local NAME = "EmberSoulCoffersDaylightWindow"
local ICON = "Interface\\AddOns\\EmberSoul_Coffers_Daylight\\Media\\logo.png"
local W, H = 960, 642
local WAIT = 0.3          -- seconds a page waits for more changes before it is filled again

local TABS = {
    { id = "overview", text = "Overview" },
    { id = "ledger", text = "Ledger" },
    { id = "prices", text = "Prices" },
    { id = "make", text = "What to make" },
    { id = "shopping", text = "Shopping" },
}
local isTab = {}
for _, t in ipairs(TABS) do isTab[t.id] = true end

local pages = {}          -- id -> what AddPage was given
local win                 -- D.Window's, from the first Open
local tried = false       -- D.Window was asked

---------------------------------------------------------------------------
-- Filling again
---------------------------------------------------------------------------

function Window.IsOpen() return win ~= nil and win.IsOpen() end
function Window.Tab() return win and win.Tab() or nil end

function Window.Refresh(id)
    if not Window.IsOpen() or (id ~= nil and id ~= win.Tab()) then return end
    win.Refill()
end

local function refreshSoon(id)
    if not Window.IsOpen() or (id and id ~= win.Tab()) then return end
    ns.Debounce("window." .. (id or "any"), WAIT, function() Window.Refresh(id) end, "window refill")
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

local function goldLine()
    if not Data.MarketKey() then return "" end
    local n = #Data.CharsOnMarket()
    return "Gold on hand: " .. D.Money(Ledger.TotalMoney(nil)) .. (n > 1 and (" on " .. n .. " characters") or "")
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
        tabs[i] = { id = t.id, text = t.text, build = page.build, fill = page.fill }
    end
    win = D.Window({
        name = NAME, w = W, h = H, title = "Coffers", icon = ICON,
        sub = goldLine, spot = D.Settings, wait = waiting, tabs = tabs,
        onOpen = function()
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
