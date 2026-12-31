-- EmberSoul Coffers: how long ago the last full scan was, in the auction window (GPL-3.0, see Core.lua).
--
-- DaylightUI's header says how old its newest price is, and a search for one item makes that
-- "just now". So right of its Full scan link stands when the whole auction house was last
-- read, on every tab, in a color that fades from the player's first to the second with the
-- time (Todo.ScanColor). With no room before the tabs it stands beside the window's title.

local ADDON, ns = ...
if ns.idle then return end

local D, Kit, Todo, Maths = ns.D, ns.Kit, ns.Todo, ns.Maths

local SEP = "  \194\183  "
local WORDS = { "", "last full scan ", "scanned ", "" }   -- beside the link, beside the title, and there with less and less room

local function tip()
    local scan = Todo.Scan()
    if not scan then return nil end
    local n, unit = Todo.Age()
    return {
        scan.at and Maths.When(scan.at) or "None yet.",
        "A full scan reads the price of everything at once. A search for one item doesn't count.",
        string.format("Prices count as old after %d %s. You can change that and the colors in DaylightUI's options, under EmberSoul Coffers, Auction house.",
            n, n == 1 and unit:sub(1, -2) or unit),
    }
end

local note = D.HeaderNote(function(window)
    local f = Kit.Hover(window, "Last full scan")
    f:SetHeight(20)   -- as the link's
    f:SetMouseClickEnabled(false)   -- the window is dragged by its header
    f.tip = tip
    return f
end, function(f, try)
    local scan = ns.Opt("ah.scanAge") and Todo.Scan()
    if not scan then return false end
    local c = Todo.ScanColor(scan)
    local ago = string.format("|cff%02x%02x%02x%s|r", c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5, scan.ago)
    f.Put(SEP .. WORDS[try] .. ago, "LABEL")
    return true
end)

if note then
    ns.Listen("SettingsChanged", function(path)
        if type(path) == "string" and (path == "ah" or path == "ah.scanAge" or path:find("^todo") or path:find("^scanColor")) then note.Paint() end
    end, "last scan setting")
end
