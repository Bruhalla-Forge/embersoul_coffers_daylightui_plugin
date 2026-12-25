-- EmberSoul Coffers: the Shopping page of the Coffers window (GPL-3.0, see Core.lua).
--
-- The same list as the auction window's Shopping tab, with its own sorting and
-- status line. AH/ShoppingTab.lua draws it and keeps it up to date.

local ADDON, ns = ...
if ns.idle then return end

local Window, ShopTab = ns.Window, ns.ShopTab
if not (Window and Window.AddPage and ShopTab.View) then return end

local view

Window.AddPage("shopping", {
    build = function(page) view = ShopTab.View(page, { away = true }) end,
    fill = function() if view then view.Paint() end end,
})
