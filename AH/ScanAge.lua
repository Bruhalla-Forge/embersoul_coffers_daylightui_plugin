-- EmberSoul Coffers: how long ago the last full scan was, in the auction window (GPL-3.0, see Core.lua).
--
-- DaylightUI's header says how old its newest price is, and a search for one item makes that
-- "just now". So right of its Full scan link stands when the whole auction house was last
-- read, on every tab, in the warning color once prices count as old (Todo.Age).

local ADDON, ns = ...
if ns.idle then return end

local D, Kit, Todo, Maths = ns.D, ns.Kit, ns.Todo, ns.Maths

local SEP = "  \194\183  "

local function tip()
    local scan = Todo.Scan()
    if not scan then return nil end
    local n, unit = Todo.Age()
    return {
        scan.at and Maths.When(scan.at) or "None yet.",
        "A full scan reads the price of everything at once. A search for one item doesn't count.",
        string.format("Prices count as old after %d %s. You can change that in the Coffers window, on the Overview page, under Choose what shows.",
            n, n == 1 and unit:sub(1, -2) or unit),
    }
end

local note = D.HeaderNote(function(window)
    local f = Kit.Hover(window, "Last full scan")
    f:SetHeight(20)   -- as the link's
    f:SetMouseClickEnabled(false)   -- the window is dragged by its header
    f.tip = tip
    return f
end, function(f)
    local scan = ns.Opt("ah.scanAge") and Todo.Scan()
    if not scan then return false end
    f.Put(SEP .. (scan.at and "last one " or "") .. scan.ago, scan.old and "WARN" or "LABEL")
    return true
end)

if note then
    ns.Listen("SettingsChanged", function(path)
        if path == "ah" or path == "ah.scanAge" or path == "todo" or path == "todo.age" or path == "todo.unit" then note.Paint() end
    end, "last scan setting")
end
