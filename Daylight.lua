-- EmberSoul Coffers: the adapter to DaylightUI (GPL-3.0, see Core.lua).
--
-- The only file that touches DaylightUI's internals. Everything else calls ns.D.
-- Every function below exists in every start-up state (ns.idle set, the auction
-- module off, a piece missing after an update): it then returns nil or false, or
-- does nothing. Hooks and D.AddTab calls belong at file load, before login.
--
-- Callbacks: `where` (optional, last argument) names yours in error lines. A
-- callback that errors never reaches DaylightUI; at its fifth error it is dropped.
--
-- GENERAL
--   D.Has(what) -> bool, live. "ask", "table", "stack", "itemicon", "columnhead",
--       "footer", "why", "tile", "craft"; "auction" (their auction module is on and in
--       charge); "tabs", "buy", "sell", "post", "seen", "requests" (that piece works).
--   D.Money(copper, { sign, pad, all, color }) -> text. nil or secret: "-". Negative:
--       a minus in front. sign: a plus in front of a gain. pad: always two digits
--       after the first coin, for columns. all: every coin from the largest down, zeros
--       too, with two digits after the first ("70s 00c", "1g 00s 05c", "5c").
--       color = false: no color codes.
--   D.Ask{ text, yes, no, onYes, owner, title, key, onNo, onClose, reload, width } -> bool
--       (false: no box available). onYes runs inside the player's click. no = false:
--       one button. owner: a frame the box sits by. key: a second question with the
--       same key replaces the first. reload = true: Yes also reloads the UI, after
--       onYes; such a box waits for the end of a fight. Another open question: queued.
--   D.StackCount(tip) -> units | nil. How many the item a tooltip shows stands for: the
--       whole tile when DaylightUI's bags show several stacks as one.
--   D.HandedOver() -> bool. DaylightMogul runs the auction house in DaylightUI's place.
--   D.Style(fn, where)   fn() on every style change. Repaint your own textures and
--       text colors there; their widgets repaint themselves.
--   D.Feature(name, title) -> ns.Part with three more functions:
--       part.Need(tbl, {"Fn", ...}, label) -> bool. A missing one turns the part off.
--       part.Hook(tbl, "Fn", after) -> bool. after(...) gets the call's arguments.
--       part.Wrap(tbl, "Fn", wrapper) -> bool. wrapper(original, ...) returns the
--           result. An error in it turns the part off and the host's result is used.
--           original runs once; calling it again gives the first results.
--       tbl must be one of DaylightUI's own tables; frames are refused.
--
-- WIDGETS (nil when missing). Colors are role tables, { r, g, b } from API.Colors().
--   D.Stack(page, { top = 12, bottom = 12, side = 16 }) -> a scrolling column.
--       page: a frame with a size (anchors are enough). On each fill, call
--       s:Begin(), the pieces from top to bottom, then s:End(). Pieces are pooled:
--       s:Text(text, { size, color, gap, spacing })
--       s:Section(label, { value, action = { text, onClick } })
--       s:Row{ text, color, icon, atlas, key, dim, onClick, onRightClick, onEnter, onLeave, tag }   28 px
--       s:Line{ icon, text, color, sub, subColor, value, valueColor, subValue, subValueColor,
--               dim, picked, key, onClick, onRightClick, tooltip, leave, id }   36 px, two lines;
--               the functions get the row frame, whose .lineSpec is this table
--       s:Money(copper) s:Why(text) s:Gap(px) s:Piece(kind, make, height, gap, key)
--       Also s:ScrollTo(px), s:Scrolled(), s:Width(). size is a number of pixels;
--       leave it out for the usual one.
--   D.Table(page, opts) -> a list with sortable headings.
--       page: a frame with a size of its own. The table fills it between top and bottom.
--       opts: head = columns, onSort(id, desc), rowHeight = { line = 36 },
--             make = { line = fn(b) }          creates a row's pieces, once per row frame
--             fill = { line = fn(b, data, cols) }   cols[id] = { x, w } in pixels
--             onClick(b, data, index, button), onEnter(b, data), onLeave(b, data),
--             link(data) -> item link, top = 12, bottom = 12, right,
--             key(data) -> what a row is known by | nil. With it win.Refill keeps the rows
--                          in sight where they are, also when others came in above them
--       columns: { id, text, width = px | fill = true, justify, sort = bool, highFirst, min }
--       data rows: { kind = "line", ... }. kind "why" with text = "..." is a built-in text
--             card. dim = true: not clickable. One make and fill per kind.
--       t:SetRows(list, keep)  keep = true stays at the same scroll spot
--       t:Pick(index | nil), t:Row(index), t:Scroll(px), t.rows, t.view, t.head
--       The table doesn't sort. In onSort sort your list, then t:SetRows(list, true).
--       t.head:SetSort(id, desc) only paints the arrow. For an empty list, center your
--       own API.Text on t.view.
--   D.ColumnHead(parent, columns, onSort) -> head, 22 px tall. head:Layout(width) -> cols.
--   D.ItemIcon(b, size) puts b.edge, b.well and b.icon on frame b; anchor b.edge yourself.
--   D.SetItemIcon(b, texture, quality), D.QualityColor(quality) -> r, g, b
--   D.Footer(page, opts) -> f. f:Set{ { text, primary, off, onClick, tip, key }, ... }
--   D.Why(parent) -> w. w:Set(text): the soft text card under a list.
--   D.Tile(parent) -> t. t.Set(value, caption, color): a value over a caption, 40 px
--       tall. You set its width and anchors; both texts are cut to it.
--   D.MenuButton(parent, text, height) -> their button with the small arrow for a dropdown.
--       b.SetLabel(text, min) writes the text at the left and sizes the button to it, at
--       least min wide; b.text is that text. Set your own OnClick and open API.Menu there.
--       API.Menu(b, keys, values, current, onPick, width, opts) hands these opts on: checked =
--       fn(key) -> bool (a tick per row), keepOpen = true (the menu stays after a click),
--       titles and hints = { [key] = true } (a heading, a quiet line), inks = { [key] = color }.
--   D.CloseMenu()   shuts an open menu of API.Menu.
--
-- OUR OWN WINDOW
--   D.Window(spec) -> win | nil (this DaylightUI lacks a piece of it; chat says so).
--       spec: name (the frame's global name), w, h, title, icon (texture path),
--         sub = fn() -> the line under the title,
--         spot = fn() -> the saved table its place is kept in, as .spot (nil: not kept),
--         wait = fn() -> text | nil. While there is text it stands in for every page,
--         tabs = { { id, text, build = fn(page), fill = fn(page, arg) }, ... },
--         icons = { { key, icon, tip, onClick }, ... }: small icons left of the x, in this
--           order. icon: the file name of one of DaylightUI's, or the full path of a picture
--           of ours, white on a clear ground.
--           tip: text, or fn() -> title, line.
--         onOpen, onClose.
--       The frame is made at the first Open, a page the first time it shows. page fills
--       the window under its header. An error in build or fill turns that page off, with
--       a short text on it, and nothing else.
--       win.Open(id | nil, arg) -> bool   nil: the tab it had last, first the leftmost.
--         An open window goes to the tab. arg is handed to that page's fill once; while
--         spec.wait holds the page back it is kept.
--       win.Close(), win.IsOpen(), win.Tab() -> id | nil while closed, win.Sub() writes the
--         line under the title again, win.frame (nil until the first Open).
--       win.Refill()   fills the shown page again with arg nil. The D.Stack and D.Table
--         lists on it stay at their scroll spot.
--       The page is also filled again on every style change.
--       Escape closes an open menu first, then the window. No secure frames in it: it has
--       to open, move and close in a fight.
--   D.Text(parent, size, justify) -> API.Text; a "RIGHT" one keeps the coins of its money in line
--   D.Right(text, size) -> the same for a text that is only measured or handed on
--   D.TipLine(text) -> a sentence for a tooltip, its coins level with the words
--   D.MoneyWide(page, most, write) -> px for a right-aligned column of money up to most copper
--   D.EDGE_ROOM: what D.Stack and D.Table leave free at their right edge (s:Width() and t.head:Layout(w) count it in)
--   D.FillStack(stack, place, fill, spare)   draws a D.Stack again and keeps it scrolled where
--       it was. fill(stack) adds the pieces (Begin and End are called here). place(long) puts
--       the frame the stack is on: normally EDGE_ROOM past the lines, and with long = true
--       without it, as the scroll bar stands right of the frame. spare, optional: px at the
--       bottom the list may lose later without a new fill.
--   D.Settings() -> our module's live saved table in the player's profile | nil before login
--
-- BUTTONS IN DAYLIGHTUI'S WINDOWS. icon is the full path of a picture. line: a second
--   line in the tooltip. wanted() is asked at each Layout(): false takes the button out
--   and closes the gap.
--   D.HeaderButton{ key, icon, text, tip, line, onClick, wanted } -> { Layout(), Shown() } | nil
--       In the auction window's header, left of its other icons: the picture in its own
--       colors with the text beside it. At file load.
--   D.HeaderIcon{ key, icon, tip = fn() -> title, line = fn() -> text | nil, onClick, wanted,
--         lit = fn() -> bool } -> { Layout(), Shown(), Paint() } | nil
--       A small plain icon in the same header, always left of every D.HeaderButton. icon:
--       white on a clear ground. Paint() asks lit() again: true keeps it in the accent
--       color. tip and line are asked each time the tooltip opens. At file load.
--   D.HeaderNote(make, fill) -> { Paint() } | nil
--       A piece of ours right of the Full scan link in that header. make(window) -> frame,
--       once. fill(frame, try) -> bool, whether it shows: after each repaint of the header, so
--       at least once a minute while the window is open, and at Paint(). It sets the frame's
--       width. Where that would reach the tabs, fill is asked again: try 1 is beside the link,
--       2 right of the window's title instead, 3 and 4 there too, for shorter words. Where
--       even those lie over a tab it isn't shown. At file load.
--   D.BagIcon{ key, icon, tip, line, onClick, wanted } -> { Layout(), Shown() } | nil
--       icon: white on a clear ground, since DaylightUI draws it small and tints it.
--       In the bag window's icon row, beside the search box. At file load. During a fight
--       Layout waits for its end. Shown() -> bool | nil while that window isn't made.
--
-- AUCTION HOUSE
--   D.AuctionOpen() -> bool, their window is showing. D.Tab() -> the tab's id | nil.
--   D.AtAuction() -> bool, the auction house is open, in whichever window.
--   D.OnAuction(signal, fn, where)  "Opened", "Closed" (the auction house itself),
--       "WindowOpened", "WindowClosed", "Tab" (id), "Owned" (your auctions were read),
--       "Line" (D.Post.Ready() may have changed).
--       With their module off only Opened and Closed come.
--   D.AddTab(id, text, { build = fn(page), fill = fn(page), shown = fn() -> bool }) -> bool
--       At file load. shown is asked once, as the window is made (login): false leaves
--       the tab out until a /reload. build runs once then, with the auction house shut:
--       only make frames in it. fill runs each time the tab shows. The page is
--       960 px wide less the window's edges, and about 560 px high; use anchors.
--   D.ShowTab(id) -> bool. Theirs are "buy", "sell" and "auctions".
--   D.LinkBox(box, tabId)   a text box on your tab that takes the name of an item
--       Shift-clicked while it has the cursor (without this the window turns to Buy).
--   D.OnItemLink(fn(link, list), where)   an item was Shift-clicked. list: in a list of theirs.
--       When nobody took that one, the same item follows once more without list.
--   D.Side{ w, build = fn(panel), fill = fn(panel), changed = fn(shown, why) } -> side | nil
--       The panel on the auction window's right edge, on every tab. One only.
--       At file load. build is called once, when the panel first opens; fill on every opening
--       and whenever side.Fill() is called. changed, optional: it came, went or found no room.
--       side.Show(on) -> ok, why   what the player wants. It is kept, also while the window
--           is closed: the panel opens with the window, and as soon as there is room.
--       side.Shown(), side.Fill() (only while it shows), side.Fits() -> bool, why
--       why: a sentence for a tooltip, when the screen is too narrow for window and panel.
--       Where they don't fit at the window's place, the window stands further left while
--       the panel is open. The place DaylightUI saves changes only when the player drags it.
--   D.MineLink{ text = fn() -> text | nil, onClick, tip } -> { Paint() } | nil
--       Words to click on My auctions, just left of its search box. nil: not there. tip:
--       text or fn() -> text. Painted as the tab shows and on Paint(). At file load.
--   D.OpenOnBuy(itemID, count) -> ok, why. Searches it on Buy, opens it and fills in the
--       amount as the pages of sellers arrive. It never buys. The player's own filters
--       on Buy still apply. A changed amount by the player ends the filling in.
--   D.Buy.Open() -> { itemID, key, name, commodity, amount, listed, lowest, total, opening, failed } | nil
--       opening: its sellers are being read. failed: that search ended with nothing to
--       show, and only opening the item again starts another. listed: units others sell, nil without
--       sellers read. total: what amount costs, nil if unknown.
--   D.Buy.OnChange(fn(open | nil), where)
--   D.Buy.WrapWhy(fn(text, open) -> text | nil, where)   nil keeps the text
--   D.Buy.WrapRows(fn(rows), where)   take rows out of the list you get, nothing else.
--       A row has itemID, key, name, quality, unit, qty, usual, pct. The open item and
--       the one D.OpenOnBuy looks for always stay.
--   D.Buy.Refresh(rows)   the open item's text and numbers again; rows = true: the
--       row filters too, from the results already in (no new search).
--   D.Buy.AddSwitch{ text, get, set, tip } -> { Paint }   a small switch beside Max price.
--       A click calls set(not get()), then refreshes the rows.
--
--   D.Sell.Install{ decide, numbers, why, sub, low } -> bool. Once. Hand over your bare
--       functions: a guard around them would hide an error that must hold the item.
--       decide(r, d)  r: { key, itemID, name, quality, classID, have }. d: their answer,
--           { unit, hint, lowest, lowestQty, usual, saved, fresh, none }; unit may be nil.
--           Change nothing for an item without a rule. Else set d.unit (rounded here if
--           need be) and d.hint, or call D.Sell.Hold(d, why). Set d.coffers to a name
--           of your own for a rule whose price happens to equal theirs. d.mine: the cheapest
--           one up is yours or your other character's, and d.unit is that same price.
--           Not asked when their check failed.
--       numbers(r, qty, unit, hours) -> hours | nil. A duration the player clicks for the
--           item wins until the auction house closes.
--       why(r) -> text | nil, sub(r) -> text | nil, for r.d.coffers items. nil: a plain one.
--       low(r, qty, unit) -> text | nil: asks for a second click, like their own warning.
--       An error in decide, or a price that isn't one, holds the item for the session:
--       never their price. A typed price still posts. D.Sell.Retry(key | itemID | nil)
--       lets decide try again (a number: every suffix of the item; nil: all items). For
--       one item it also drops the clicked duration.
--       After a post or Skip their page goes to the next item by itself; one that turns out
--       held is passed over the same way.
--   D.Sell.Hold(d, why), D.Sell.IsHeld(d) -> bool
--   D.Sell.Round(copper, r, up) -> copper on the step the auction house takes
--   D.Sell.HOURS = { 2, 8, 24 }
--   D.Sell.OnChange(fn(r | nil), where)   after each repaint of the Sell tab, r the picked item
--   D.Sell.Picked() -> r | nil. D.Sell.Repaint(): decide again for the whole list. Call it
--       in the same click that changes a rule. Ignored from inside your own Sell functions.
--   D.Sell.Unit() -> copper each in the form right now, typed or decided | nil
--   D.Sell.Slot(build(frame), fill(frame, r)) -> bool. One frame, 220 x 58, under the
--       deposit card; hidden with it. fill runs after each repaint.
--   D.Sell.Price(key) -> { unit, reason, why, held, about, hours, low, hint, age, have, coffers } | nil
--       What a bag item goes up at right now, rules included, without picking it. nil only
--       when their Sell tab isn't available or the key names no item. It is worked out from
--       the newest whole search answer of this visit, whoever asked for it: your own and
--       your other characters' auctions are left out, a price typed on Sell is not looked at.
--       unit: post at this. Only there while that answer is at most D.Sell.FRESH seconds
--           old. Always go by unit, never by about.
--       reason, why: only when unit is nil, a code and the same in words that fit after
--           "Silk Cloth: ".
--             "unchecked"  not searched this visit    -> D.Request it, then ask again
--             "old"        the answer is too old      -> D.Request it, then ask again
--             "held"       its rule doesn't sell it now; held has the rule's reason
--             "none"       nobody sells it and there is no usual price: it has to be
--                          posted from Sell with a typed price
--       held: text, only with reason "held". From an old answer only a rule that failed
--           holds; anything else there is "old", as a new answer may change it.
--       about: the last price worked out, for showing only. It may be old, or come from a
--           saved price. nil when there is none or a rule held it.
--       hours: 2, 8 or 24, always there.
--       low: words to say before posting; post on a second press only. Set when unit is far
--           under what most others ask, under half the usual price, less than a vendor
--           pays, or when the rule's floor couldn't be checked.
--       hint: a few words on where the price comes from. age: seconds since the answer | nil.
--       have: how many can go up. coffers: "rule", "check", "hold", or nil for their price.
--   D.Sell.FRESH   seconds a search answer is good for a post (theirs, 120)
--
--   D.Post.Send(key, qty, unit, hours, onDone(ok, reason, detail)) -> ok, reason, detail
--       Only straight from a click or key. reason "confirm": the next click calls
--       D.Post.Confirm() -> ok, reason, detail. It only confirms the post Send was asked
--       about last: "nothing" when that one isn't waiting anymore (posted over on Sell, or
--       dropped), so forget it and start again. Others: "closed", "busy", "late",
--       "throttled", "nobags", "unknown", "price", "count", "silver", "failed", "off".
--   D.Post.Ready() -> bool, false while a request holds the line: Send would be refused.
--   D.Post.Name(key) -> the item's name with its suffix | nil, and whether the suffix's
--       words are known.
--   D.Post.Waits() -> bool, whether that post still waits.
--   D.Post.Forget()   drops the post that waits for D.Post.Confirm, never one of Sell's.
--   D.Post.Kind(key) -> "commodity" | "item" | nil. D.Post.Most(key) -> units at once.
--   D.Post.Round(copper, kind, up, key), D.Post.Deposit(key, qty, hours) -> copper | nil
--   D.Post.Mine() -> their list, read only: { auctionID, key, itemID, link, qty, unit,
--       buyout, bid, sold, left, bidder }. buyout is the whole auction's price.
--   D.Post.Rows() -> My auctions' rows with .status ("undercut", "lowest", "few", ...),
--       as last painted there; empty until that tab was looked at.
--   D.Post.Refresh(fn(list | nil)) asks for the list; "Owned" follows. fn, optional, also
--       hears of a read that failed (nil). D.Post.Leeway() -> units.
--   D.Post.Find(itemID) -> { key, name, have } | nil, the biggest sellable lot in the bags
--
-- PRICES AND PURCHASES
--   D.OnBought(fn(itemID, qty, copper | nil, commodity), where)  in their window or the game's
--   D.OnSeen(fn(itemID, unitMin, qty, at, exact), where)  every price they record. at: server
--       time. exact = false: qty may be a first page only.
--   D.Usual(itemID) -> copper | nil, their usual price
--   D.DealShare() -> percent of the usual price up to which something counts as a deal: their
--       Deal price setting, else ah.deals, else 70.
--   D.FullScanAt() -> at | nil, known. When DaylightUI's Full scan last finished on this
--       market, on time()'s clock. nil with known = true: never. known = false: it can't be
--       told, so say nothing about it.
--   D.Favorites() -> { itemID, ... } | nil, the favorites on their Buy tab, theirs to change
--   D.OnFavorites(fn, where)   after one was added, taken off or learned from the game
--   D.Request(ids, fn(id, price, qty, reason), where) -> ok, why. Needs the auction house open.
--       price is this search's answer, never an older one. Without one reason says why:
--       "none" (nobody sells it), "failed" (no answer), "closed", "timeout", "uncached", ...
--
-- PROFESSIONS
--   D.CraftPane(width) -> frame | nil. The same frame each call. Docked to the profession
--       window, with its look, shown and hidden with it. Don't parent, anchor or show it.
--       Their craft events come from ns.me.On("CraftShown", ...) and its like.
--   D.CraftSource() -> something that names where their profession window's prices come from,
--       their auction house or Auctionator, as the player picked there | nil: there are none.
--   D.CraftPrice(itemID) -> copper | nil, seconds | nil. What that window takes one to cost at
--       the auction house: the lowest price at the last look while that is under 12 hours ago,
--       else the usual price. seconds: how long until it changes over from one to the other.
--   D.CraftVendor(itemID) -> copper | nil, what a vendor sells one for, as that window has it
--   D.OnCraftPrices(fn, where)   after any of these changed
--   D.PriceProfession(fn(itemID) -> copper | nil)   the profits in their profession window use
--       this price for an item at the auction house. nil: theirs. Nothing else of theirs asks fn.
--   D.RepriceProfession()   what fn answers changed: that window works its profits out again
--   D.OpenProfession(skillLineID) -> ok, why   opens that profession of this character. Only
--       straight from a click or key, a fight included. nil: this game has no way to.
--       UNVERIFIED (Topen): that the game takes the click on a button of ours.

local ADDON, ns = ...

local D = ns.D
local DUI, API = ns.DUI, ns.API
local me = ns.me
local live = not ns.idle and type(DUI) == "table" and me ~= nil

local Widgets = type(DUI) == "table" and type(DUI.Widgets) == "table" and DUI.Widgets or {}
local Win = type(DUI) == "table" and type(DUI.Win) == "table" and DUI.Win or {}
local Parts = type(Win.Parts) == "table" and Win.Parts or {}

-- Their auction module's shared table, nil when that addon is off.
local module, AH
if live and type(DUI.GetModule) == "function" then
    module = DUI:GetModule("AuctionHouse")
    if type(module) == "table" and type(module.ns) == "table" then AH = module.ns end
end

local function isFn(v) return type(v) == "function" end

local function pack(...) return { n = select("#", ...), ... } end

-- A host function's results, or nothing if it errors.
local function results(ok, ...)
    if ok then return ... end
end
local function try(fn, ...)
    if not isFn(fn) then return nil end
    return results(pcall(fn, ...))
end

-- Lists of guarded callbacks.
local function addTo(list, fn, where)
    if not isFn(fn) then return false end
    list[#list + 1] = ns.Guard(fn, where)
    return true
end
local function tell(list, ...)
    for i = 1, #list do list[i](...) end
end

---------------------------------------------------------------------------
-- Features: a part whose hooks into DaylightUI come out with it
---------------------------------------------------------------------------

function D.Feature(name, title)
    local part = ns.Part(name, title)
    if part.Hook then return part end

    function part.Need(tbl, list, label)
        if part.off then return false end
        if type(tbl) ~= "table" then
            part:Disable("this DaylightUI has no " .. tostring(label or "such piece"))
            return false
        end
        for _, fn in ipairs(list) do
            if not isFn(tbl[fn]) then
                part:Disable("this DaylightUI has no " .. (label and (label .. ".") or "") .. fn)
                return false
            end
        end
        return true
    end

    local function keep(handle, fn)
        if not handle then
            part:Disable("DaylightUI didn't take the hook on " .. tostring(fn))
            return false
        end
        part:AddUndo(function() me.Unhook(handle) end)
        return true
    end

    function part.Hook(tbl, fn, after)
        if part.off or not live then return false end
        return keep(me.Hook(tbl, fn, part.Guard(after, fn)), fn)
    end

    function part.Wrap(tbl, fn, wrapper)
        if part.off or not live then return false end
        return keep(me.Wrap(tbl, fn, function(original, ...)
            if part.off or ns.dead then return original(...) end
            local out, hostFailed, hostError
            local function once(...)
                if not out then
                    local r = pack(pcall(original, ...))
                    if not r[1] then
                        hostFailed, hostError = true, r[2]
                        error(r[2], 0)
                    end
                    out = pack(unpack(r, 2, r.n))
                end
                return unpack(out, 1, out.n)
            end
            local r = pack(pcall(wrapper, once, ...))
            if hostFailed then error(hostError, 0) end   -- theirs, not ours
            if r[1] then return unpack(r, 2, r.n) end
            part.Finish(fn, false, r[2])
            if out then return unpack(out, 1, out.n) end
            return original(...)
        end), fn)
    end

    return part
end

-- A part that rests on their auction module: off without a word when there is none.
local function auctionPart(name, title)
    if not live then return nil end
    local part = D.Feature(name, title)
    if not AH then part:Disable("DaylightUI's auction house is off", true) end
    return part
end

local function works(part) return part ~= nil and not part.off and not ns.dead end

-- One addition whose piece of DaylightUI is gone: off by itself, with its chat line.
local function without(name, title, piece)
    ns.Part(name, title):Disable("this DaylightUI has no " .. piece)
end

---------------------------------------------------------------------------
-- Money, questions, style, widgets
---------------------------------------------------------------------------

local function plainCoins(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local out = {}
    if g > 0 then out[#out + 1] = g .. "g" end
    if s > 0 then out[#out + 1] = s .. "s" end
    if c > 0 or #out == 0 then out[#out + 1] = c .. "c" end
    return table.concat(out, " ")
end

-- One kind of coin with any number, a zero too. DaylightUI writes no zeros, so a single
-- coin of the kind lends its look: color, picture or letter.
local COIN_NAMES = { [10000] = "g", [100] = "s", [1] = "c" }
local function coins(digits, unit, color)
    local one = try(Widgets.Money, unit, { color = color })
    local lead, rest = "", type(one) == "string" and one or ""
    if rest:find("^|c%x%x%x%x%x%x%x%x") then lead, rest = rest:sub(1, 10), rest:sub(11) end
    if not rest:find("^1%D") then return digits .. COIN_NAMES[unit] end
    return lead .. digits .. rest:sub(2)
end

-- From the largest coin down every coin.
local function allCoins(amount, color)
    local g, s, c = math.floor(amount / 10000), math.floor(amount / 100) % 100, amount % 100
    if g == 0 and s == 0 then return coins(tostring(c), 1, color) end
    local text = coins(string.format("%02d", c), 1, color)
    if g == 0 then return coins(tostring(s), 100, color) .. " " .. text end
    local gold = try(Widgets.Money, g * 10000, { color = color })   -- with its thousands marks
    if type(gold) ~= "string" or gold == "" then gold = g .. "g" end
    return gold .. " " .. coins(string.format("%02d", s), 100, color) .. " " .. text
end

function D.Money(copper, opts)
    if ns.IsSecret(copper) or type(copper) ~= "number" or copper ~= copper then return "-" end
    local amount = math.floor(math.abs(copper) + 0.5)
    local text
    if opts and opts.all then
        text = allCoins(amount, opts.color)
    else
        text = try(Widgets.Money, amount, { pad = opts and opts.pad, color = opts and opts.color })
        if type(text) ~= "string" or text == "" then text = plainCoins(amount) end
    end
    if amount > 0 then
        if copper < 0 then return "-" .. text end
        if opts and opts.sign then return "+" .. text end
    end
    return text
end

-- The game draws a text with several coins wider than it measures it: about 0.3 of the
-- text's size for every coin after the first. Money at a right edge would hang over by
-- that much. A blank piece behind the last coin takes it up, so the coins of all rows line up.
local BLANK = "|TInterface\\Common\\spacer:1:"
function D.Right(text, size)
    if ns.IsSecret(text) or type(text) ~= "string" or text:find(BLANK, 1, true) then return text end
    local _, coins = text:gsub("|T", "")
    if coins < 2 then return text end
    return text .. BLANK .. math.floor((coins - 1) * 0.3 * (size or 13) + 0.5) .. "|t"
end

-- The game lifts a coin in a text by the room between the text's lines, so in a sentence
-- it sits too high. room: that text's SetSpacing.
local TEXT_ROOM, WHY_ROOM = 3, 2     -- DaylightUI's, for its sentences and its Why cards
local function level(text, room)
    if ns.IsSecret(text) or type(text) ~= "string" or room == 0 then return text end
    return (text:gsub("(|T[^|:]-coin%-%a+[^|:]*:0:0:0:)0:", "%1-" .. room .. ":"))
end
-- Its Rich tooltip has that room in sentences, not in the two sides of a double line. An
-- item's card writes the coins of added lines anew: money goes in a double line there.
function D.TipLine(text)
    if API.TooltipStyle() ~= "rich" then return text end
    return level(text, TEXT_ROOM)
end

function D.Text(parent, size, justify)
    local fs = API.Text(parent, size, justify)
    if justify == "RIGHT" then
        local set = fs.SetText
        fs.SetText = function(self, text)
            local _, high = self:GetFont()
            set(self, D.Right(text, type(high) == "number" and high > 0 and high or nil))
        end
    end
    return fs
end

-- The px money up to `most` copper needs in a right-aligned column on this page, for its
-- col.min. write(copper) -> text. No amount is wider than one of only eights; one with fewer
-- digits can be, because small coins are left out of large short amounts.
local rulers = setmetatable({}, { __mode = "k" })
local COLUMN_MOST = 150          -- more than this isn't taken from the names beside it
function D.MoneyWide(page, most, write)
    local ruler = rulers[page]
    if not ruler then
        ruler = API.Text(page, "body", "LEFT")
        ruler:SetWordWrap(false)
        ruler:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
        ruler:SetAlpha(0)
        rulers[page] = ruler
    end
    local _, high = ruler:GetFont()
    local digits, wide = #string.format("%.0f", math.abs(most)), 0
    for _, n in ipairs({ digits, math.min(digits, 6), math.min(digits, 4) }) do
        ruler:SetText(D.Right(write(tonumber(("8"):rep(n))), type(high) == "number" and high > 0 and high or nil))
        wide = math.max(wide, ruler:GetUnboundedStringWidth())
    end
    ruler:SetText("")
    return math.min(COLUMN_MOST, math.ceil(wide * 1.08))   -- drawn a little wider than measured
end

function D.Ask(spec)
    if type(spec) ~= "table" or not isFn(Widgets.Ask) then return false end
    local no = spec.no
    if no == nil then no = "No" end
    return (pcall(Widgets.Ask, {
        key = spec.key, title = spec.title, text = spec.text, yes = spec.yes or "Yes", no = no,
        onYes = ns.Guard(spec.onYes or function() end, "question yes"),
        onNo = spec.onNo and ns.Guard(spec.onNo, "question no") or nil,
        onClose = spec.onClose and ns.Guard(spec.onClose, "question close") or nil,
        owner = spec.owner, width = spec.width, reload = spec.reload,
    }))
end

function D.StackCount(tip)
    if type(tip) ~= "table" then return nil end
    local n = AH and AH.Items and try(AH.Items.StackCount, tip)
    if n == nil and isFn(tip.GetOwner) then
        local owner = try(tip.GetOwner, tip)
        n = type(owner) == "table" and owner.dluiCount or nil
    end
    if ns.IsSecret(n) or type(n) ~= "number" or n < 1 then return nil end
    return math.floor(n)
end

local styleFns, styleOn = {}, false
function D.Style(fn, where)
    if not addTo(styleFns, fn, where) then return false end
    if not styleOn and me and isFn(me.On) then
        styleOn = true
        me.On("StyleChanged", function() tell(styleFns) end)
    end
    return styleOn
end

-- What D.Stack and D.Table keep free at their right edge, where the game cuts off
-- everything that sticks out: enough for three coins at the largest text size.
D.EDGE_ROOM = 12
local function stackRoom(stack)
    if type(stack) ~= "table" or not isFn(stack.Width) then return stack end
    local width = stack.Width
    stack.Width = function(self) return math.max(1, width(self) - D.EDGE_ROOM) end
    return stack
end
-- A table's rows cut off at their own edge, so its columns end before it.
local function tableRoom(t)
    local head = type(t) == "table" and t.head
    if type(head) ~= "table" or not isFn(head.Layout) then return t end
    local layout = head.Layout
    head.Layout = function(self, width)
        if type(width) ~= "number" then width = self:GetWidth() or 0 end
        return layout(self, math.max(1, width - D.EDGE_ROOM))
    end
    return t
end

-- The amounts in DaylightUI's own headings and lines.
local function coinsInLine(stack)
    if type(stack) ~= "table" then return stack end
    if isFn(stack.Section) then
        local section = stack.Section
        stack.Section = function(self, label, opts)
            if type(opts) == "table" then opts.value = D.Right(opts.value) end
            return section(self, label, opts)
        end
    end
    if isFn(stack.Text) then
        local text = stack.Text
        stack.Text = function(self, words, opts)
            return text(self, level(words, type(opts) == "table" and opts.spacing or TEXT_ROOM), opts)
        end
    end
    if isFn(stack.Line) then
        local line = stack.Line
        stack.Line = function(self, spec)
            if type(spec) == "table" then spec.value, spec.subValue = D.Right(spec.value), D.Right(spec.subValue, 12) end
            return line(self, spec)
        end
    end
    return stack
end

local lists = {}         -- { parent, stack | table }: what scrolls, for win.Refill
local function scrolls(parent, kind, list)
    if type(list) == "table" then lists[#lists + 1] = { parent = parent, [kind] = list } end
    return list
end

function D.Table(parent, opts)
    if not isFn(Parts.Table) then return nil end
    local t = scrolls(parent, "table", tableRoom(Parts.Table(parent, opts or {})))
    if type(t) == "table" and opts and isFn(opts.key) then lists[#lists].key = opts.key end
    return t
end
function D.Stack(parent, opts)
    if isFn(Parts.Stack) then return scrolls(parent, "stack", coinsInLine(stackRoom(Parts.Stack(parent, opts)))) end
end
function D.FillStack(stack, place, fill, spare)
    local at, was = stack:Scrolled(), stack.coffersLong == true
    local function isLong(long)
        stack.coffersLong = long
        place(long)
        stack:Begin()
        fill(stack)
        local pieces = stack:End()
        local first, last = pieces[1], pieces[#pieces]
        local top, bottom = first and first:GetTop(), last and last:GetBottom()
        if not (top and bottom) then return false end
        return top - bottom > (stack.scroll:GetHeight() or 0) - (spare or 0) + 0.5
    end
    -- With the bar the lines are shorter and can wrap, so the list may be long only that way.
    if isLong(was) ~= was and isLong(not was) and was then isLong(true) end
    stack:ScrollTo(at)
end
function D.ColumnHead(parent, cols, onSort)
    if isFn(Widgets.ColumnHead) then return Widgets.ColumnHead(parent, cols, onSort) end
end
function D.ItemIcon(b, size) if isFn(Parts.ItemIcon) then return Parts.ItemIcon(b, size) end end
function D.SetItemIcon(b, texture, quality)
    if isFn(Parts.SetItemIcon) then return Parts.SetItemIcon(b, texture, quality) end
end
function D.QualityColor(quality)
    if isFn(Parts.QualityColor) then return Parts.QualityColor(quality) end
    return 1, 1, 1
end
function D.Footer(page, opts) if isFn(Parts.Footer) then return Parts.Footer(page, opts) end end
function D.Why(parent)
    local card = isFn(Parts.Why) and Parts.Why(parent) or nil
    if type(card) == "table" and isFn(card.Set) then
        local set = card.Set
        card.Set = function(self, text) return set(self, level(text, WHY_ROOM)) end
    end
    return card
end
function D.Tile(parent) if isFn(Widgets.Tile) then return Widgets.Tile(parent) end end
function D.MenuButton(parent, text, height)
    if not isFn(Widgets.MenuButton) then return nil end
    local b = Widgets.MenuButton(parent, text, height)
    return type(b) == "table" and isFn(b.SetLabel) and b.text and b or nil
end
function D.CloseMenu() try(Widgets.CloseMenu) end

---------------------------------------------------------------------------
-- Our own window
---------------------------------------------------------------------------

function D.Settings()
    local mod = live and isFn(DUI.GetModule) and try(DUI.GetModule, DUI, ns.MODULE)
    return type(mod) == "table" and type(mod.db) == "table" and mod.db or nil
end

local function inside(frame, page)
    while frame do
        if frame == page then return true end
        frame = frame:GetParent()
    end
    return false
end

-- The rows of a table that are in sight: { first = index, at = { [key] = px from the top edge } }.
local function rowsInSight(t, key)
    local rows, tops, sight = t.rows, t.tops, { at = {} }
    if type(rows) ~= "table" or type(tops) ~= "table" or not isFn(t.ViewHeight) then return nil end
    local bottom = t.at + t:ViewHeight()
    for i, row in ipairs(rows) do
        local top = tops[i]
        if not top or top >= bottom then break end
        if (tops[i + 1] or bottom) > t.at then
            local k = key(row)
            sight.first = sight.first or i
            if k ~= nil and not sight.at[k] then sight.at[k] = top - t.at end
        end
    end
    return sight.first and sight or nil
end

-- Where to scroll so that one of these rows stands where it stood, or nil when all are gone.
local function sameSpot(t, key, sight)
    local rows, n = t.rows, #t.rows
    local start = math.min(sight.first, n + 1)
    -- New rows mostly come in on top, so the old ones are further down.
    for step = 0, n - 1 do
        local i = (start - 1 + step) % n + 1
        local k = key(rows[i])
        local from = k ~= nil and sight.at[k]
        if from then return math.max(0, t.tops[i] - from) end
    end
end

-- Runs fn and puts every list on the page back to where it was scrolled.
local function keepScroll(page, fn)
    local was = {}
    for _, l in ipairs(lists) do
        if inside(l.parent, page) then
            local at = l.stack and try(l.stack.Scrolled, l.stack) or l.table and l.table.at
            if type(at) == "number" and at > 0 then
                was[#was + 1] = { l = l, at = at, sight = l.key and try(rowsInSight, l.table, l.key) }
            end
        end
    end
    fn()
    for _, w in ipairs(was) do
        if w.sight then w.at = try(sameSpot, w.l.table, w.l.key, w.sight) or w.at end
        if w.l.stack then
            try(w.l.stack.ScrollTo, w.l.stack, w.at)
        elseif w.l.table.at ~= w.at then
            try(w.l.table.Scroll, w.l.table, w.at)
        end
    end
end

-- DaylightUI makes an icon from a file of its own Media folder; a promised hold or our own
-- drawing then puts our picture in its place. This one only has to be there.
local STAND_IN = "ui-chevron.png"

local KIT = { "New", "SetTitle", "SetIcon", "AddPage", "ShowPage", "Tabs", "PickTab", "Open", "Shut", "IsOpen",
    "Drag", "Spot", "PlaceTop", "Scale", "Keys", "KeysOn" }

function D.Window(spec)
    if not live or type(spec) ~= "table" or type(spec.tabs) ~= "table" or not spec.tabs[1] then return nil end
    local part = D.Feature("window", "The " .. tostring(spec.title) .. " window")
    if not works(part) or not part.Need(DUI.Win, KIT, "window kit") then return nil end

    local win, f = {}, nil
    local spot, home                 -- where it stands: saved, and by default
    local shown, opening = nil, false
    local menuShutAt                 -- GetTime() when a menu last closed
    local tabOf = {}
    for _, t in ipairs(spec.tabs) do
        tabOf[t.id] = { id = t.id, text = t.text, build = t.build, fill = t.fill }
    end

    -- A text in the middle of a page, in place of what is on it.
    local function say(t, text)
        t.body:Hide()
        if not t.note then
            t.note = API.Text(t.page, "body", "CENTER")
            t.note:SetPoint("LEFT", t.page, "LEFT", 60, 0)
            t.note:SetPoint("RIGHT", t.page, "RIGHT", -60, 0)
            t.note:SetWordWrap(true)
        end
        t.note:SetText(text)
        t.note:Show()
    end

    -- Each page is a part of its own, so an error stops that page and no other.
    local function makePage(t, page)
        t.page = page
        t.body = CreateFrame("Frame", nil, page)
        t.body:SetAllPoints(page)
        t.body.win = page.win        -- their lists ask the page for its window
        t.part = ns.Part("page." .. t.id, "The " .. tostring(t.text) .. " page")
        t.part:OnOff(function() say(t, "This page had an error and is off until you /reload.") end)
    end

    local function fillPage(t, arg)
        if t.part.off or ns.dead then return end
        if arg ~= nil then t.arg = arg end
        local wait = isFn(spec.wait) and ns.Call(spec.wait, "the window's waiting text")
        if type(wait) == "string" then return say(t, wait) end
        if t.note then t.note:Hide() end
        t.body:Show()
        if not t.built then
            t.built = true
            if isFn(t.build) then t.part.Guard(t.build, t.text .. " page, build")(t.body) end
        end
        arg, t.arg = t.arg, nil
        if isFn(t.fill) then t.part.Guard(t.fill, t.text .. " page")(t.body, arg) end
    end

    local function place()
        local s = spot.Get()
        if s then return Win.PlaceTop(f, s[1], s[2]) end
        f:ClearAllPoints()
        f:SetPoint(home[1], home[2], home[3], home[4], home[5])
    end

    local function show(id, arg)
        shown = id
        Win.PickTab(f, id)
        Win.ShowPage(f, id, arg)
    end

    local tellOpen = ns.Guard(spec.onOpen or function() end, "window opened")
    local tellClose = ns.Guard(spec.onClose or function() end, "window closed")

    local function close()
        if not f or not Win.IsOpen(f) then return end
        Win.KeysOn(f, false)
        D.CloseMenu()
        Win.Shut(f)
        tellClose()
    end

    -- The X, or the game's Escape in a fight. That Escape shuts an open menu and the
    -- window's stand-in for it at once, in either order: the window then stays.
    local function closeAsked()
        local esc = f.escapeStandIn
        if esc and not esc:IsShown() and (Widgets.menuOwner or menuShutAt == GetTime()) then
            D.CloseMenu()
            ns.After(0, function() if Win.IsOpen(f) then esc:Show() end end, "window and Escape")
            return
        end
        close()
    end

    local function onKey(key)
        if key ~= "ESCAPE" then return false end
        if Widgets.menuOwner then D.CloseMenu() else close() end
        return true
    end

    local function build()
        local new = Win.New({ name = spec.name, w = spec.w, h = spec.h, portrait = spec.icon ~= nil })
        home = { new:GetPoint(1) }
        spot = Win.Spot(new, function() return isFn(spec.spot) and spec.spot() or nil end, part.Guard(place, "window place"))
        new.onClose = part.Guard(closeAsked, "closing the window")
        if spec.icon then Win.SetIcon(new, spec.icon) end
        local names = {}
        for i, t in ipairs(spec.tabs) do
            local own = tabOf[t.id]
            names[i] = { id = t.id, text = t.text }
            Win.AddPage(new, t.id, {
                Build = function(page) makePage(own, page) end,
                Fill = function(_, arg) fillPage(own, arg) end,
                -- what comes in piece by piece as the page opens
                pieces = function()
                    if not own.body:IsShown() or not (Win.Feel and isFn(Win.Feel.Pieces)) then return {} end
                    return Win.Feel.Pieces(own.body)
                end,
                w = spec.w, h = spec.h,
            })
        end
        -- Each new icon goes leftmost, and the tabs make room for the ones already there.
        for i = #(spec.icons or {}), 1, -1 do
            local icon = spec.icons[i]
            local tip, own = icon.tip, icon.icon:find("\\", 1, true) ~= nil
            if isFn(Win.HeaderIcon) and isFn(icon.onClick) and (not own or isFn(me.SetIcon)) then
                if own then me.SetIcon(spec.name, icon.key, { icon = icon.icon }) end
                Win.HeaderIcon(new, own and STAND_IN or icon.icon, isFn(tip) and ns.Guard(tip, "window icon") or tip,
                    ns.Guard(function(_, button) icon.onClick(button) end, "window icon click"), icon.key)
            end
        end
        Win.Tabs(new, names, part.Guard(function(id) show(id) end, "window tab"))
        Win.Keys(new, part.Guard(onKey, "window key"))
        Win.Drag(new, { reset = spot.Reset, save = function(x, y)
            spot.Save(x, y)
            -- a profile not saved yet is, from the player's first change on
            if type(DUI.DB) == "table" then try(DUI.DB.Keep) end
        end })
        if type(DUI.Pad) == "table" and DUI.Pad.FOOTER_KEY then new.padKeys = { DUI.Pad.FOOTER_KEY } end
        local resets = type(DUI.Movers) == "table" and DUI.Movers.onResetAll
        if type(resets) == "table" then resets[#resets + 1] = function() spot.Reset() end end   -- /dui reset
        -- DaylightUI's windows call this as they close too, with no menu open
        if isFn(Widgets.CloseMenu) then
            part.Wrap(Widgets, "CloseMenu", function(original, ...)
                if Widgets.menuOwner then menuShutAt = GetTime() end
                return original(...)
            end)
        end
        f, win.frame = new, new
        part:OnOff(function() try(Win.Shut, new) end)
    end

    function win.IsOpen() return f ~= nil and Win.IsOpen(f) == true end
    function win.Tab() return (opening or win.IsOpen()) and shown or nil end

    win.Sub = part.Guard(function()
        if f then Win.SetTitle(f, spec.title, nil, isFn(spec.sub) and ns.Call(spec.sub, "window sub line") or "") end
    end, "window sub line")

    win.Refill = part.Guard(function()
        if not win.IsOpen() then return end
        local t = tabOf[shown]
        keepScroll(t.body, function() fillPage(t) end)
    end, "window refill")

    local open = part.Guard(function(id, arg)
        if not f then build() end
        id = tabOf[id] and id or shown or spec.tabs[1].id
        if win.IsOpen() then
            f:Raise()
            if id ~= shown then
                show(id, arg)
            elseif arg ~= nil then
                fillPage(tabOf[id], arg)
            end
            return true
        end
        opening = true
        f:SetScale(Win.Scale())
        place()
        win.Sub()
        show(id, arg)
        Win.Open(f)
        f:Raise()
        Win.KeysOn(f, true)
        opening = false
        tellOpen()
        return true
    end, "opening the window")
    function win.Open(id, arg) return open(id, arg) == true end
    win.Close = part.Guard(close, "closing the window")

    D.Style(part.Guard(function()
        if not win.IsOpen() then return end
        local scale = Win.Scale()
        if math.abs(f:GetScale() - scale) > 0.001 then
            f:SetScale(scale)
            place()
            -- place() puts it at home, which another window may be covering
            if Win.Room and isFn(Win.Room.Lay) then Win.Room.Lay() end
        end
        win.Sub()
        win.Refill()
    end, "window style"), "window style")

    return win
end

---------------------------------------------------------------------------
-- The auction window: signals, tabs
---------------------------------------------------------------------------

-- Whether another addon runs the auction house in their place.
local function handedOver()
    if AH.mogul ~= nil then return AH.mogul == true end
    return try(AH.MogulOwns) == true
end

local function auctionOn()
    if not (live and AH) or handedOver() then return false end
    -- the module turns on at login; until then it counts as on
    return module.enabled == true or not IsLoggedIn()
end

function D.HandedOver() return live and AH ~= nil and handedOver() end

local handedSaid = false
ns.Listen("PlayerReady", function()
    if handedSaid then return end
    local auction, craft = D.HandedOver(), live and DUI.craftMogul == true
    if not (auction or craft) then return end
    handedSaid = true
    ns.Print("DaylightMogul runs your %s, so what Coffers adds there is off.",
        auction and craft and "auction house and professions" or auction and "auction house" or "professions")
end, "another auction house")

function D.AuctionOpen()
    return live and AH ~= nil and try(DUI.AuctionHouseShown) == true
end

local atAuction = false
if live then
    ns.On("AUCTION_HOUSE_SHOW", function() atAuction = true end, "at the auction house")
    ns.On("AUCTION_HOUSE_CLOSED", function() atAuction = false end, "at the auction house")
end
function D.AtAuction() return atAuction end

function D.Tab()
    if not D.AuctionOpen() then return nil end
    return AH.Window and AH.Window.frame and AH.Window.frame.tab
end

local SIGNALS = { Opened = "AHOpened", Closed = "AHClosed", WindowOpened = "WindowOpened",
    WindowClosed = "WindowClosed", Tab = "TabShown", Owned = "OwnedChanged", Line = "LineChanged" }
local GAME_EVENTS = { Opened = "AUCTION_HOUSE_SHOW", Closed = "AUCTION_HOUSE_CLOSED" }
local auctionFns = {}   -- signal -> list

function D.OnAuction(signal, fn, where)
    if not live or not SIGNALS[signal] or not isFn(fn) then return false end
    local list = auctionFns[signal]
    if not list then
        list = {}
        auctionFns[signal] = list
        if AH and isFn(AH.On) then
            AH.On(SIGNALS[signal], function(...) tell(list, ...) end)   -- theirs have no way to stop listening
        elseif GAME_EVENTS[signal] then
            ns.On(GAME_EVENTS[signal], function() tell(list) end, "auction house " .. signal)
        end
    end
    return addTo(list, fn, where)
end

local windowPart = auctionPart("daylight.window", "What Coffers adds to the auction window")
local tabs = {}          -- in the order they were added
local onBuilt = {}       -- run once their window exists

local function whenBuilt(fn, where)
    local run = ns.Guard(fn, where)
    if AH and AH.Window and AH.Window.frame then return run() end
    onBuilt[#onBuilt + 1] = run
end

local function tabFailed(t, page, err)
    t.broken = true
    ns.Print("the %s tab had an error and is off until you /reload. Error: %s", t.text, tostring(err))
    for _, child in ipairs({ page:GetChildren() }) do child:Hide() end
    local fs = API.Text(page, "body", "CENTER")
    fs:SetPoint("CENTER", page, "CENTER", 0, 0)
    fs:SetText("This tab had an error. It is off until you /reload.")
end

local function fillTab(t, page)
    if t.broken or ns.dead or not isFn(t.fill) then return end
    local ok, err = pcall(t.fill, page)
    if not ok then tabFailed(t, page, err) end
end

-- Before their window is made: our tabs join the row.
local function offerTabs()
    for _, t in ipairs(tabs) do
        local wanted = true
        if isFn(t.shown) and try(t.shown) == false then wanted = false end
        if wanted then
            t.added = true
            table.insert(AH.Window.TABS, { id = t.id, text = t.text })
        end
    end
end

-- After: their loop has made an empty page for each.
local function buildTabs()
    local f = AH.Window.frame
    for _, t in ipairs(tabs) do
        local page = t.added and type(f.pages) == "table" and f.pages[t.id]
        local def = page and type(f.defs) == "table" and f.defs[t.id]
        if def then
            t.page = page
            local ok, err = pcall(t.build, page)
            if not ok then tabFailed(t, page, err) end
            def.Fill = function() fillTab(t, page) end
        end
    end
end

if works(windowPart) and windowPart.Need(AH.Window, { "Build", "ShowTab" }, "Window") then
    if type(AH.Window.TABS) ~= "table" then
        windowPart:Disable("this DaylightUI has no Window.TABS")
    elseif AH.Window.frame then
        windowPart:Disable("the auction window was made before Coffers loaded")
    else
        windowPart.Wrap(AH.Window, "Build", function(original, ...)
            local first = not AH.Window.frame
            if first then offerTabs() end
            local f = original(...)
            if first and AH.Window.frame then
                buildTabs()
                local list = onBuilt
                onBuilt = {}
                tell(list)
            end
            return f
        end)
    end
end

function D.AddTab(id, text, spec)
    if not works(windowPart) or type(id) ~= "string" or type(spec) ~= "table" or not isFn(spec.build) then return false end
    if AH.Window.frame then return false end
    tabs[#tabs + 1] = { id = id, text = text, build = spec.build, fill = spec.fill, shown = spec.shown }
    return true
end

function D.ShowTab(id)
    if not D.AuctionOpen() then return false end
    local f = AH.Window.frame
    if not (f and type(f.pages) == "table" and f.pages[id]) then return false end
    return (pcall(AH.Window.ShowTab, id))
end

-- Shift-clicked items. Bags, gear and loot end in the game's function, the lists in DaylightUI's
-- windows in DUI.InsertLink, which goes on to the game's only when nobody took the link.
local itemLinkFns = {}

function D.OnItemLink(fn, where) return addTo(itemLinkFns, fn, where) end

if live then
    local function clicked(words, list)
        if #itemLinkFns == 0 or ns.IsSecret(words) or type(words) ~= "string" then return end
        if not words:find("item:", 1, true) or not IsModifiedClick("CHATLINK") then return end
        tell(itemLinkFns, words, list)
    end
    ns.HookSecure(nil, "HandleModifiedItemClick", function(words) clicked(words, false) end, "item link")
    if isFn(DUI.InsertLink) then
        try(me.Hook, DUI, "InsertLink", ns.Guard(function(words) clicked(words, true) end, "item link"))
    end
end

-- At the auction house the game puts a Shift-clicked item in its own search box, and
-- DaylightUI then turns to Buy and searches it there. When one of our boxes had the cursor
-- the item was meant for it: the window comes back and the box gets the name. The turn
-- to Buy may come just before or just after the click is heard here.
local linkBoxes = {}             -- { box, tab, lost = when it last lost the cursor }
local link = {}                  -- name, at: the last Shift-clicked item. to, tab, left: the box, the tab to go back
                                 -- to, and when Buy took over
local tabNow                     -- the tab their window showed last

local function linkToBox()
    if not (link.name and link.left) or math.abs(link.at - link.left) > 0.3 then return end
    local name, to, tab = link.name, link.to, link.tab
    wipe(link)
    ns.After(0, function()
        if not D.ShowTab(tab) then return end
        to.box:SetText(name)
        to.box:SetFocus()
    end, "item link")
end

function D.LinkBox(box, tabId)
    local entry = { box = box, tab = tabId }
    linkBoxes[#linkBoxes + 1] = entry
    ns.HookScript(box, "OnEditFocusLost", function() entry.lost = GetTime() end, "item link")
end

-- The box that has the cursor, else the one that lost it this moment.
local function boxInUse()
    for _, entry in ipairs(linkBoxes) do
        if entry.box:HasFocus() and entry.box:IsVisible() then return entry end
    end
    for _, entry in ipairs(linkBoxes) do
        if entry.box:HasFocus() or entry.lost == GetTime() then return entry end
    end
end

if works(windowPart) then
    D.OnAuction("Tab", function(id)
        local before = tabNow
        tabNow = id
        local entry = id == "buy" and boxInUse()
        if not entry then return end
        link.to, link.tab, link.left = entry, entry.tab or before, GetTime()
        linkToBox()
    end, "item link")
end

-- With Buy open already nothing turns, nor in the game's own auction window. DaylightUI fills
-- our box itself after a click in the bags, but never hears of one in its lists that the
-- auction house took. An open chat line keeps the item.
local waiting                    -- box, name: an item from a list that nothing brought yet

local function fromList(name)
    local tab = D.Tab()
    if not D.AtAuction() or tab and tab ~= "buy" then return end
    if link.left and GetTime() - link.left <= 0.3 then return end      -- it has just turned
    if try(ChatFrameUtil and ChatFrameUtil.GetActiveWindow) then return end
    local entry = boxInUse()
    if not entry or entry.tab then return end
    local mine = { box = entry.box, name = name }
    waiting = mine
    ns.After(0, function()
        if waiting ~= mine then return end
        waiting = nil
        mine.box:SetText(mine.name)
        mine.box:SetFocus()
    end, "item link")
end

D.OnItemLink(function(words, list)
    waiting = nil
    local name = C_Item.GetItemInfo(words)
    if ns.IsSecret(name) or type(name) ~= "string" then return end
    if list then fromList(name) end
    link.name, link.at = name, GetTime()
    linkToBox()
end, "item link")

---------------------------------------------------------------------------
-- Our button in the auction window's header and our icon in the bag window's icon row
---------------------------------------------------------------------------

local function iconParts(spec)
    local wanted, click = spec.wanted, ns.Guard(spec.onClick, tostring(spec.tip) .. " icon")
    return function() return wanted == nil or (isFn(wanted) and try(wanted) and true or false) end,
        function(_, button) click(button) end
end

-- Whether the icon in that row is there to be seen; nil without a row.
local function iconShown(row, key)
    local b = row and type(row.icons) == "table" and row.icons[key]
    return b and b:IsShown() or false
end

local headerPart = auctionPart("daylight.headericon", "The Coffers button in the auction window")

-- One of their chips drawn over the icon button, which keeps the click and the tooltip:
-- their icons are small and all one color, so a plain one is overlooked. -> fit()
local WHERE = "auction window button"
local PICTURE, PAD, REST = 20, 7, 0.55     -- REST: how far its outline is lit without the mouse
local function dressButton(b, spec)
    b.icon:Hide()
    local chip = API.Chip(b, "")
    chip:EnableMouse(false)
    chip:SetPoint("CENTER", b, "CENTER", 0, 0)
    local art = chip:CreateTexture(nil, "ARTWORK")
    art:SetTexture(spec.icon)
    art:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    art:SetSize(PICTURE, PICTURE)
    art:SetPoint("LEFT", chip, "LEFT", PAD - 1, 0)
    -- In the tabs' kind of text: a chip's own stays small when the player's text grows.
    chip.text:Hide()
    chip.text = API.Text(chip, "body")
    chip.text:SetWordWrap(false)
    chip.text:SetPoint("LEFT", art, "RIGHT", 5, 0)
    chip.text:SetText(spec.text)
    b.chip, chip.art = chip, art
    local function lit(v)
        chip.glow = v
        chip.Paint()
    end
    local function ease(to)
        local M = DUI.Motion
        if type(M) == "table" and isFn(M.Tween) then M.Tween(chip.lit, chip.glow, to, M.FAST, lit) else lit(to) end
    end
    local function on(frame, script, fn) ns.HookScript(frame, script, headerPart.Guard(fn, WHERE), WHERE) end
    on(b, "OnEnter", function() ease(1) end)
    on(b, "OnLeave", function() ease(REST) end)
    on(chip, "OnShow", function() lit(REST) end)     -- hiding puts it out
    lit(REST)
    return function()
        local w = PAD - 1 + PICTURE + 5 + math.ceil(chip.text:GetUnboundedStringWidth()) + PAD + 3
        chip:SetWidth(w)
        b:SetSize(w, chip:GetHeight())
    end
end

-- What goes in that header, once the window is made: a new one lands leftmost, so the
-- buttons come before the plain icons, whichever file asked first.
local headerFirst, headerLast = {}, {}
local function inHeader(list, fn)
    if AH.Window.frame then return fn() end
    if #headerFirst + #headerLast == 0 then
        whenBuilt(function()
            tell(headerFirst)
            tell(headerLast)
        end, WHERE)
    end
    list[#list + 1] = fn
end

function D.HeaderButton(spec)
    if not works(headerPart) or not works(windowPart) or type(spec) ~= "table" or not isFn(spec.onClick) then return nil end
    if not headerPart.Need(Win, { "HeaderIcon" }, "Win") or not headerPart.Need(me, { "HideIcon" }, "API") then
        return nil
    end
    local wanted, click = iconParts(spec)
    local icon, row, fit = {}, nil, nil
    -- The text's width follows the player's font and text size.
    icon.Layout = headerPart.Guard(function()
        if not row then return end
        fit()
        row.Layout()
    end, WHERE)
    function icon.Shown() return row and iconShown(row, spec.key) end
    inHeader(headerFirst, headerPart.Guard(function()
        local f = AH.Window.frame
        local b = Win.HeaderIcon(f, STAND_IN, function() return spec.tip, spec.line end, click, spec.key, { wanted = wanted })
        headerPart:OnOff(function() try(me.HideIcon, f:GetName(), spec.key) end)
        fit = dressButton(b, spec)
        row = f.headerIcons
        icon.Layout()
        ns.HookScript(f, "OnShow", icon.Layout, WHERE)   -- a font can load late
    end, WHERE))
    return icon
end

function D.HeaderIcon(spec)
    if not works(windowPart) or type(spec) ~= "table" or not isFn(spec.onClick) then return nil end
    local part = auctionPart("daylight.icon." .. tostring(spec.key), "A Coffers icon in the auction window")
    if not works(part) or not part.Need(Win, { "HeaderIcon" }, "Win") or not part.Need(me, { "HideIcon", "SetIcon" }, "API") then
        return nil
    end
    local wanted = iconParts(spec)
    local click = ns.Guard(function(_, button) spec.onClick(button) end, "auction window icon click")
    local tip = ns.Guard(function()
        local title = spec.tip
        if isFn(title) then title = title() end
        return title, isFn(spec.line) and spec.line() or nil
    end, "auction window icon tip")
    local icon, row, b = {}, nil, nil
    icon.Paint = part.Guard(function()
        if b then b.SetLit(isFn(spec.lit) and spec.lit() and true or false) end
    end, "auction window icon")
    icon.Layout = part.Guard(function()
        if not row then return end
        row.Layout()
        icon.Paint()
    end, "auction window icon")
    function icon.Shown() return row and iconShown(row, spec.key) end
    inHeader(headerLast, part.Guard(function()
        local f = AH.Window.frame
        me.SetIcon(f:GetName(), spec.key, { icon = spec.icon })
        b = Win.HeaderIcon(f, STAND_IN, tip, click, spec.key, { wanted = wanted })
        part:OnOff(function() try(me.HideIcon, f:GetName(), spec.key) end)
        row = f.headerIcons
        icon.Paint()
        -- the accent may be another one now
        D.Style(part.Guard(function() b.Paint(b:IsMouseOver()) end, "auction window icon"), "auction window icon")
    end, "auction window icon"))
    return icon
end

function D.HeaderNote(make, fill)
    if not works(windowPart) or not isFn(make) or not isFn(fill) then return nil end
    local part = auctionPart("daylight.headernote", "The time since your last full scan in the auction window")
    if not works(part) or not part.Need(AH.Window, { "Header" }, "Window") then return nil end
    local GAP = 10           -- kept free before the first tab
    local note, frame, beside = {}, nil, nil
    -- whether the piece, as wide as it is now, ends before the first tab
    local function fits(gap)
        local tab = AH.Window.frame.tabs
        tab = type(tab) == "table" and tab[1]
        local right, left = frame:GetRight(), type(tab) == "table" and tab:GetLeft()
        return not (right and left) or right + (gap or GAP) <= left
    end
    note.Paint = part.Guard(function()
        if not frame then return end
        local title = AH.Window.frame.title
        frame:ClearAllPoints()
        frame:SetPoint("LEFT", beside, "RIGHT", 0, 0)
        local shown = fill(frame, 1) == true
        if shown and type(title) == "table" and not fits() then
            -- the title's own box reaches to the tabs, so its words are measured
            frame:ClearAllPoints()
            frame:SetPoint("LEFT", title, "LEFT", math.ceil(title:GetStringWidth()), 0)
            for try = 2, 4 do
                shown = fill(frame, try) == true
                if not shown or fits() then break end
            end
            shown = shown and fits(0)
        end
        frame:SetShown(shown)
    end, "the last scan in the auction window")
    whenBuilt(part.Guard(function()
        local link = AH.Window.scanLink
        if type(link) ~= "table" then return part:Disable("this DaylightUI has no Window.scanLink") end
        frame = make(AH.Window.frame)
        -- the text: the link around it keeps its first width when the font changes
        beside = type(link.text) == "table" and link.text or link
        part:OnOff(function() frame:Hide() end)
        part.Hook(AH.Window, "Header", note.Paint)
        -- an icon that comes or goes in the header moves the tabs
        if isFn(Win.FitTabs) then
            part.Hook(Win, "FitTabs", function(f) if f == AH.Window.frame then note.Paint() end end)
        end
        D.Style(note.Paint, "the last scan in the auction window")   -- after the frame's own text has its new size
        note.Paint()
    end, "the last scan in the auction window"), "the last scan in the auction window")
    return note
end

local bags = live and isFn(DUI.GetModule) and try(DUI.GetModule, DUI, "Bags")
bags = type(bags) == "table" and type(bags.ns) == "table" and bags.ns or nil
local bagPart = live and D.Feature("daylight.bags", "The Coffers button in the bag window") or nil
if bagPart and not bags then bagPart:Disable("DaylightUI's bags are off", true) end

function D.BagIcon(spec)
    if not works(bagPart) or type(spec) ~= "table" or not isFn(spec.onClick) then return nil end
    if not bagPart.Need(bags.Window, { "Create" }, "Bags.Window") or not bagPart.Need(me, { "SetIcon" }, "API") then
        return nil
    end
    local wanted, click = iconParts(spec)
    local icon, row = {}, nil
    -- The window holds the game's item buttons, so nothing in it moves during a fight.
    icon.Layout = function()
        ns.AfterCombat(bagPart.Guard(function() if row then row.Layout() end end, "bag window icon"), "bagicon." .. spec.key)
    end
    function icon.Shown()
        if row then return iconShown(row, spec.key) end
    end
    bagPart.Hook(bags.Window, "Create", function(made)
        if row or type(made) ~= "table" or made.kind ~= "bag" then return end
        local f = _G[made.name]
        local r = type(f) == "table" and f.toolRow
        if type(r) ~= "table" or not (isFn(r.Add) and isFn(r.Layout)) then
            return bagPart:Disable("this DaylightUI's bag window has no icon row")
        end
        me.SetIcon("bags", spec.key, { icon = spec.icon })
        local b = r.Add(spec.key, { icon = STAND_IN, tip = spec.tip, desc = spec.line, onClick = click, wanted = wanted }, true)
        if isFn(bags.Window.Tip) then              -- the tooltip its other icons have
            b.hover = b.Paint
            bags.Window.Tip(b, spec.tip, spec.line)
        end
        row = r
        r.Layout()
        bagPart:OnOff(function() try(me.HideIcon, "bags", spec.key) end)
    end)
    return icon
end

---------------------------------------------------------------------------
-- The panel beside the auction window
--
-- DaylightUI hangs it on the window's right edge. Where the two don't fit on the screen,
-- the window is anchored further left while the panel is open. DaylightUI saves a place
-- only when the player drags the window, and reads it back each time it places it. So what
-- it anchors is the window's home, and what stands here is only how far from home it is.
---------------------------------------------------------------------------

local sidePart = auctionPart("daylight.side", "The window beside the auction house")
local Feel = type(Win.Feel) == "table" and Win.Feel or {}
local Room = type(Win.Room) == "table" and Win.Room or {}
local sideMade = false
local sideWords      -- () -> how the panel stands, for the probe
local NO_ROOM = "There is no room for it on this screen. Ctrl + mouse wheel makes the auction window smaller."

-- Where along a frame or the screen an anchor point lies, from the left edge.
local function across(point)
    return point:find("LEFT", 1, true) and 0 or point:find("RIGHT", 1, true) and 1 or 0.5
end

local away           -- the home of a window that stands somewhere else, with at = its x now

-- -> { point, rel, relPoint, x, y, at } | nil: the anchor DaylightUI gave its window, whatever
-- we or its own moves (it slides aside for other windows, and in as it opens) did to it.
local function homeOf(f)
    if f:GetNumPoints() ~= 1 then return nil end
    local point, rel, relPoint, x, y = f:GetPoint(1)
    if ns.AnySecret(x, y) or type(x) ~= "number" or type(y) ~= "number" then return nil end
    local slid, risen = try(Feel.OffsetX, f) or 0, try(Feel.Offset, f) or 0
    local now = f.__feelAt
    x = x - slid - (type(now) == "table" and tonumber(now.mx) or 0)
    y = y - risen
    if away and away.point == point and away.relPoint == relPoint
        and math.abs(away.at - x) < 0.5 and math.abs(away.y - y) < 0.5 then return away end
    away = nil                       -- DaylightUI placed it anew
    return { point = point, rel = rel, relPoint = relPoint, x = x, y = y, at = x }
end

-- The anchor's x with which a panel of this width fits beside the window, or nil when the
-- screen is too narrow for both. At home when that fits.
local function xBeside(f, home, w)
    if home.rel ~= nil and home.rel ~= UIParent then return home.x end
    local scale = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local screen, edge = UIParent:GetWidth() / scale, (Room.EDGE or 4) / scale
    local own = type(f.goalW) == "number" and f.goalW or f:GetWidth()
    local both = own + (Win.SIDE_GAP or 6) + w
    if both > screen then return nil end
    local left = screen * across(home.relPoint) + home.x - own * across(home.point)
    local seen = math.max(0, math.min(left, screen - own))      -- the game keeps it on the screen
    local to = math.max(0, math.min(seen, screen - edge - both))
    if to >= seen then return home.x end
    local by = left - to
    by = type(DUI.Pixel) == "table" and try(DUI.Pixel.Snap, f, by) or by
    return home.x - by
end

-- Puts the window's anchor at x. animate: it glides there, on the slide DaylightUI moves its
-- windows aside with, so its own next move takes over from wherever this one is.
local function standAt(f, home, x, animate)
    if math.abs(home.at - x) < 0.01 then return false end
    local from = home.at + (try(Feel.OffsetX, f) or 0)
    home.at = x
    away = x ~= home.x and home or nil
    f:ClearAllPoints()
    f:SetPoint(home.point, home.rel or UIParent, home.relPoint, x, home.y)
    if animate and isFn(Feel.Glide) and isFn(Feel.Cancel) and isFn(Feel.Slide) then
        try(Feel.Cancel, f, "slide")
        try(Feel.Glide, f, from - x, 0)          -- draws it where it was
        try(Feel.Cancel, f, "glide")
        try(Feel.Slide, f, 0)
    end
    return true
end

function D.Side(spec)
    if sideMade or not works(sidePart) or not works(windowPart) then return nil end
    if type(spec) ~= "table" or type(spec.w) ~= "number" or not isFn(spec.build) then return nil end
    if not sidePart.Need(Win, { "Side" }, "Win") then return nil end
    sideMade = true
    local WHERE = "auction side window"
    local side = {}
    local panel                      -- theirs, once the window exists
    local on, broken = false, false
    local told, toldWhy = false, nil
    local tellChange = ns.Guard(isFn(spec.changed) and spec.changed or function() end, WHERE .. " changed")

    local function windowOpen() return try(AH.Window.IsOpen) == true end

    -- opening: DaylightUI has placed its window and shows it next.
    local function sync(animate, opening)
        if not panel or not (opening or windowOpen()) then return end
        local f = AH.Window.frame
        if f.dragging then return end                -- looked at again when it is let go
        if try(Win.Held, f) then
            return ns.AfterCombat(function() sync(false) end, "side.place", WHERE)
        end
        animate = animate and windowOpen()
        local show, why = on and not broken and works(sidePart), nil
        local home = homeOf(f)
        local x = home and home.x
        if show and home then
            x = xBeside(f, home, spec.w)
            if not x then show, why, x = false, NO_ROOM, home.x end
        end
        local moved = home and standAt(f, home, x, animate)
        if show ~= panel.Shown() then
            panel.Show(show, animate)                -- DaylightUI's other windows make room
        elseif moved and windowOpen() then
            try(Room.Lay)
        end
        show = panel.Shown() == true
        if show ~= told or why ~= toldWhy then
            told, toldWhy = show, why
            tellChange(show, why)
        end
    end
    sync = sidePart.Guard(sync, WHERE)

    local function run(fn, p)
        if broken or not isFn(fn) then return end
        local ok, err = pcall(fn, p)
        if ok then return end
        broken = true
        ns.Print("the window beside the auction house had an error and is off until you /reload. Error: %s", tostring(err))
        ns.After(0, function() sync(false) end, WHERE)
    end

    function side.Shown() return on and panel ~= nil and panel.Shown() == true end
    function side.Fill() if side.Shown() and windowOpen() then panel.Fill() end end
    side.Fits = function()
        local f = panel and works(sidePart) and AH.Window.frame
        local home = f and homeOf(f)
        if home and not xBeside(f, home, spec.w) then return false, NO_ROOM end
        return true
    end
    function side.Show(show)
        on = show and true or false
        sync(true)
        if not on then return true end
        if broken or not works(sidePart) then return false, "It had an error and is off until you /reload." end
        return side.Fits()
    end

    function sideWords()
        local f = panel and AH.Window.frame
        local home = f and homeOf(f)
        if not home then return on and "wanted, not made yet" or "not made yet" end
        return string.format("%s, %s; window at %.0f, home %.0f, scale %.2f; screen %.0f wide", on and "wanted" or "not wanted",
            panel.Shown() and "open" or side.Fits() and "closed" or "no room", home.at, home.x, f:GetScale(), UIParent:GetWidth())
    end

    whenBuilt(sidePart.Guard(function()
        local f = AH.Window.frame
        panel = Win.Side(f, { w = spec.w,
            build = function(p) run(spec.build, p) end,
            fill = function(p) run(spec.fill, p) end })
        ns.HookScript(f, "OnDragStop", function()
            away = nil                               -- where the player let go is home now
            sync(true)
        end, WHERE)
        sidePart:OnOff(function()
            on = false
            local home = homeOf(f)
            if home then standAt(f, home, home.x, false) end
            panel.Show(false, false)
        end)
    end, WHERE), WHERE)
    D.OnAuction("Tab", function() sync(true, true) end, WHERE)
    D.OnAuction("WindowClosed", function() away = nil end, WHERE)
    -- DaylightUI scales its window, or puts it back at its first place.
    for _, fn in ipairs({ "Apply", "ResetSpot" }) do
        if isFn(AH.Window[fn]) then sidePart.Hook(AH.Window, fn, function() sync(false) end) end
    end
    for _, event in ipairs({ "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
        ns.On(event, function() ns.Debounce("side.screen", 0.2, function() sync(false) end, WHERE) end, WHERE)
    end
    return side
end

---------------------------------------------------------------------------
-- My auctions: words to click beside its search box
---------------------------------------------------------------------------

local minePart = auctionPart("daylight.minelink", "The Coffers link on My auctions")

function D.MineLink(spec)
    if not works(minePart) or not works(windowPart) or type(spec) ~= "table" then return nil end
    if not (isFn(spec.text) and isFn(spec.onClick)) then return nil end
    local WHERE = "link on My auctions"
    local link, b = {}, nil
    local function ink()
        if b:IsMouseOver() then b.text:SetTextColor(1, 1, 1) else b.text:SetTextColor(API.Accent()) end
    end
    link.Paint = minePart.Guard(function()
        if not b then return end
        local words = spec.text()
        local there = type(words) == "string" and words ~= ""
        if there then
            b.text:SetText(words)
            b:SetWidth(math.max(1, math.ceil(b.text:GetUnboundedStringWidth())))
            ink()
        end
        b:SetShown(there)
    end, WHERE)
    whenBuilt(minePart.Guard(function()
        local page = AH.AuctionsPage and AH.AuctionsPage.page
        local box = type(page) == "table" and page.search
        if type(box) ~= "table" then return minePart:Disable("this DaylightUI has no search box on My auctions") end
        b = CreateFrame("Button", nil, box:GetParent())
        b:SetHeight(24)
        b:SetPoint("RIGHT", box, "LEFT", -14, 0)
        b.text = API.Text(b, "body", "RIGHT")
        b.text:SetWordWrap(false)
        b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
        b:Hide()
        b:SetScript("OnClick", ns.Guard(function() spec.onClick() end, WHERE .. " click"))
        ns.HookScript(b, "OnEnter", function(self)
            ink()
            local tip = isFn(spec.tip) and spec.tip() or spec.tip
            if type(tip) ~= "string" or tip == "" then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tip, nil, nil, nil, nil, true)
            GameTooltip:Show()
        end, WHERE)
        ns.HookScript(b, "OnLeave", function(self)
            ink()
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end, WHERE)
        minePart:OnOff(function() b:Hide() end)
        link.Paint()
    end, WHERE), WHERE)
    D.OnAuction("Tab", function(id) if id == "auctions" then link.Paint() end end, WHERE)
    D.Style(link.Paint, WHERE)
    return link
end

---------------------------------------------------------------------------
-- Buy: opening an item with an amount
---------------------------------------------------------------------------

D.Buy = D.Buy or {}
local Buy = D.Buy
local BP = AH and AH.BuyPage or nil

local openPart = auctionPart("daylight.openbuy", "Opening items on the Buy tab")
local wanted          -- { id, count, at, set }
local WAIT = 30       -- seconds the pages of sellers may take

-- After their page has an item's prices, again for every page of them.
local function openedOnBuy(d)
    local w = wanted
    if not w or type(d) ~= "table" or d.itemID ~= w.id then return end
    local state = BP.state
    if GetTime() - w.at > WAIT or state.open ~= d then wanted = nil return end
    if not d.steps then return end
    if not d.commodity then wanted = nil return end                       -- sold one at a time
    if w.set and state.amount ~= w.set then wanted = nil return end       -- the player changed it
    BP.SetAmount(w.count)
    w.set = state.amount
    if w.set == w.count then wanted = nil end
end

if works(openPart) and openPart.Need(BP, { "Run", "Opened", "SetAmount" }, "BuyPage") then
    if type(BP.state) ~= "table" then
        openPart:Disable("this DaylightUI has no BuyPage.state")
    else
        openPart.Hook(BP, "Opened", openedOnBuy)
    end
end

function D.OpenOnBuy(itemID, count)
    if not works(openPart) then return false, "DaylightUI's auction house isn't available." end
    if type(itemID) ~= "number" then return false, "No item to look for." end
    if not D.AuctionOpen() then return false, "Open the auction house first." end
    local name = C_Item.GetItemNameByID(itemID)
    if ns.IsSecret(name) or type(name) ~= "string" or name == "" then
        C_Item.RequestLoadItemDataByID(itemID)
        return false, "The game is still loading that item. Try again in a moment."
    end
    count = type(count) == "number" and math.floor(count) or nil
    if not D.ShowTab("buy") then return false, "The Buy tab didn't open." end
    wanted = count and count >= 1 and { id = itemID, count = count, at = GetTime() } or nil
    local page = AH.Window.frame.pages.buy
    if page and page.box and page.box:GetText() ~= name then page.box:SetText(name) end
    local ok, started = pcall(BP.Run, { text = name }, itemID)
    if not ok or started == false then
        wanted = nil
        return false, "The search didn't start. Try again in a moment."
    end
    return true
end

---------------------------------------------------------------------------
-- Buy: the open item, the text under it, the row filters, the switch
---------------------------------------------------------------------------

local buyPart = auctionPart("daylight.buy", "What Coffers adds to the Buy tab")
local changeFns, whyFns, rowFns = {}, {}, {}

function Buy.Open()
    if not works(buyPart) then return nil end
    local d = BP.state.open
    if type(d) ~= "table" then return nil end
    -- an amount left from another item: this one starts at one
    local amount = d.commodity and (BP.state.amountOf == nil or BP.state.amountOf == d) and BP.state.amount or 1
    local out = { itemID = d.itemID, key = d.key, name = d.name, commodity = d.commodity == true,
        opening = d.opening == true,
        failed = not d.opening and not d.steps, amount = amount }
    if not d.steps then return out end
    local listed, lowest, left, total = 0, nil, out.amount or 1, 0
    for _, s in ipairs(d.steps) do
        local n = math.max(0, (tonumber(s.qty) or 1) - (tonumber(s.own) or 0))
        local unit = type(s.unit) == "number" and s.unit > 0 and s.unit or nil
        if s.mine then n = 0 end
        listed = listed + n
        if n > 0 and unit then
            if not lowest or unit < lowest then lowest = unit end
            local take = math.min(n, left)
            total, left = total + take * unit, left - take
        end
    end
    out.listed, out.lowest = listed, lowest
    if d.commodity then
        out.total = left <= 0 and total or nil
    else
        local step = BP.state.step
        out.total = type(step) == "table" and step.buyout or nil
    end
    return out
end

function Buy.OnChange(fn, where) return addTo(changeFns, fn, where) end
function Buy.WrapWhy(fn, where) return addTo(whyFns, fn, where) end
function Buy.WrapRows(fn, where) return addTo(rowFns, fn, where) end

-- Their footer is painted after everything that changes the open item. It is
-- also painted when nothing changed, so what it stands on is compared.
local was = {}
local function footerPainted()
    if #changeFns == 0 then return end
    local S = BP.state
    local d = S.open
    local steps, opening = d and d.steps, d and d.opening
    if was.open == d and was.steps == steps and was.amount == S.amount and was.step == S.step
        and was.opening == opening then return end
    was.open, was.steps, was.amount, was.step, was.opening = d, steps, S.amount, S.step, opening
    tell(changeFns, Buy.Open())
end

local function whyText(original, d)
    local text = original(d)
    if #whyFns == 0 or type(d) ~= "table" or not d.steps then return text end
    local open = Buy.Open()
    for i = 1, #whyFns do
        local new = whyFns[i](text, open)
        if type(new) == "string" then text = new end
    end
    return text
end

-- The callbacks get a copy, so one that fails half way leaves the list whole.
-- Rows are matched by themselves and keep their order.
local function filterRows()
    if #rowFns == 0 then return end
    local S = BP.state
    local rows = S.rows
    if type(rows) ~= "table" or #rows == 0 then return end
    local copy = {}
    for i = 1, #rows do copy[i] = rows[i] end
    tell(rowFns, copy)
    if #copy == #rows then return end
    local stays, all = {}, {}
    for i = 1, #copy do stays[copy[i]] = true end
    for i = 1, #rows do all[i] = rows[i] end
    for i = #rows, 1, -1 do rows[i] = nil end
    for i = 1, #all do
        local r = all[i]
        if stays[r] or r == S.open or (S.want ~= nil and r.itemID == S.want) then rows[#rows + 1] = r end
    end
end

if works(buyPart) and buyPart.Need(BP, { "PaintFooter", "SortRows", "Refilter", "Why", "Rebuild" }, "BuyPage") then
    if type(BP.state) ~= "table" then
        buyPart:Disable("this DaylightUI has no BuyPage.state")
    else
        local _ = buyPart.Hook(BP, "PaintFooter", footerPainted)
            and buyPart.Hook(BP, "SortRows", filterRows)
            and buyPart.Wrap(BP, "Why", whyText)
    end
end

function Buy.Refresh(rows)
    if not works(buyPart) or not (AH.Window and AH.Window.frame and BP.page) then return end
    ns.Call(function()
        local d = BP.state.open
        if d and d.steps then
            local text = BP.Why(d)
            d.why = type(text) == "string" and text or d.why
        end
        if rows then return BP.Refilter() end
        if d and d.steps then BP.Rebuild(true) end
    end, "refreshing Buy")
end

local lastSwitch   -- the one the next goes beside
function Buy.AddSwitch(spec)
    local switch = { Paint = function() end }
    if not works(buyPart) or not works(windowPart) or type(spec) ~= "table" then return switch end
    if not (isFn(spec.get) and isFn(spec.set)) then return switch end
    whenBuilt(function()
        local page = BP.page
        local box = page and page.maxPrice
        if type(box) ~= "table" or not isFn(API.Chip) then
            return without("daylight.buyswitch", "The " .. tostring(spec.text) .. " switch on the Buy tab",
                type(box) ~= "table" and "BuyPage.page.maxPrice" or "API.Chip")
        end
        local row = box:GetParent()
        local chip = API.Chip(row, spec.text)
        chip.FitWidth()
        chip:SetPoint("LEFT", lastSwitch or box, "RIGHT", 8, 0)
        lastSwitch = chip
        if type(page.where) == "table" then   -- their small line keeps the rest of the row
            page.where:ClearAllPoints()
            page.where:SetPoint("RIGHT", row, "RIGHT", 0, 0)
            page.where:SetPoint("LEFT", chip, "RIGHT", 12, 0)
        end
        switch.Paint = ns.Guard(function() chip.SetOn(spec.get() and true or false) end, "Buy switch")
        chip:SetScript("OnClick", ns.Guard(function()
            spec.set(not spec.get())
            switch.Paint()
            Buy.Refresh(true)
        end, "Buy switch click"))
        if spec.tip then
            ns.HookScript(chip, "OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText(spec.tip, nil, nil, nil, nil, true)
                GameTooltip:Show()
            end, "Buy switch tip")
            ns.HookScript(chip, "OnLeave", function(self)
                if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
            end, "Buy switch tip")
        end
        switch.Paint()
        D.OnAuction("Tab", function(id) if id == "buy" then switch.Paint() end end, "Buy switch")
    end, "Buy switch")
    return switch
end

---------------------------------------------------------------------------
-- Sell: the player's rules in their Sell tab
--
-- What must hold whatever goes wrong here: an item whose rule couldn't be
-- worked out has no price, so their Post button refuses it until the player
-- types one. So the hook on Decide never comes out by itself, every call into
-- the rules is caught here (DaylightUI answers an error in a wrap with its own
-- price), and the picked item's numbers are checked a second time.
---------------------------------------------------------------------------

D.Sell = D.Sell or {}
local Sell = D.Sell
local SP = AH and AH.SellPage or nil

Sell.HOURS = { 2, 8, 24 }
if AH and type(AH.Post) == "table" and type(AH.Post.HOURS) == "table" and #AH.Post.HOURS == 3 then
    for i = 1, 3 do Sell.HOURS[i] = AH.Post.HOURS[i] end
end

local sellPart = auctionPart("daylight.sell", "Rules on the Sell tab")
Sell.FRESH = SP and type(SP.FRESH) == "number" and SP.FRESH or 120

local rules            -- what D.Sell.Install was given
local failed = {}      -- key -> true: decide failed for it, so it stays held
local clicked = {}     -- key -> hours the player clicked for it
local failSaid = false
local busy = false     -- inside our own Sell functions
local HELD = "hold"

function Sell.Hold(d, why)
    d.unit, d.lowest, d.lowestQty, d.far, d.floor, d.none = nil, nil, nil, nil, nil, nil
    d.hint = type(why) == "string" and why or "held by your rule"
    d.coffers = HELD
end

function Sell.IsHeld(d) return type(d) == "table" and d.coffers == HELD end

local function typedPrice()
    local e = SP.edit
    return type(e) == "table" and e.unit ~= nil
end

local function holdFailed(r, d, err)
    failed[r.key] = true
    Sell.Hold(d, "Coffers error")
    Sell.lastError = tostring(err)
    if not failSaid then
        failSaid = true
        ns.Print("a selling rule had an error, so %s is held. You can still type a price. Error: %s",
            tostring(r.name or r.key), Sell.lastError)
    end
end

function Sell.Round(copper, r, up)
    if type(copper) ~= "number" then return copper end
    if not works(sellPart) or type(r) ~= "table" then
        return up and math.ceil(copper) or math.floor(copper)
    end
    return AH.Post.Round(copper, SP.Kind(r.key, r.classID), not up, r.key)
end

-- Runs our function with repaints of our own kept out.
local function ask(fn, ...)
    local outer = busy
    busy = true
    local r = pack(pcall(fn, ...))
    busy = outer
    return unpack(r, 1, r.n)
end

local function ruled(r, d)
    if d.failed then return end
    if failed[r.key] then return Sell.Hold(d, "Coffers error") end
    local unit, hint = d.unit, d.hint
    local ok, err = ask(rules.decide, r, d)
    if not ok then return holdFailed(r, d, err) end
    if d.coffers == HELD then return Sell.Hold(d, d.hint) end
    if ns.IsSecret(d.unit) then return holdFailed(r, d, "a hidden price") end
    if d.unit == unit and d.coffers == nil then return end   -- no rule
    if d.unit == nil then
        if unit ~= nil then Sell.Hold(d, d.hint ~= hint and d.hint or nil) end
        return
    end
    if type(d.unit) ~= "number" or d.unit ~= d.unit or d.unit < 1 or d.unit == math.huge then
        return holdFailed(r, d, "a rule gave no usable price")
    end
    d.unit = Sell.Round(d.unit, r, true)
    d.coffers = d.coffers or "rule"
    if d.hint == hint then d.hint = "your rule's price" end
    local share = type(SP.FAR_UNDER) == "number" and SP.FAR_UNDER or 0.5
    d.far = type(d.usual) == "number" and d.unit < d.usual * share or nil
end

local function decide(original, r)
    local d = original(r)
    if not rules then return d end
    local ok, err = pcall(ruled, r, d)
    if ok then return d end
    if type(d) ~= "table" then d = {} end
    Sell.Hold(d, "Coffers error")
    Sell.lastError = tostring(err)
    return d
end

-- The rule's duration, unless the player clicked one for this item.
local function hoursFor(r, qty, unit, hours)
    if not (rules and isFn(rules.numbers)) then return hours end
    local ok, want = ask(rules.numbers, r, qty, unit, hours)
    if not ok then return hours end
    for _, h in ipairs(Sell.HOURS) do
        if h == want then return clicked[r.key] or h end
    end
    return hours
end

local function numbers(original, r)
    local qty, unit, hours = original(r)
    if not rules then return qty, unit, hours end
    if type(r) == "table" and Sell.IsHeld(r.d) and not typedPrice() then unit = nil end
    local ok, new = pcall(hoursFor, r, qty, unit, hours)
    return qty, unit, ok and new or hours
end

-- Text from one of our functions, or nil.
local function words(fn, ...)
    if not isFn(fn) then return nil end
    local ok, text = ask(fn, ...)
    if ok and type(text) == "string" and text ~= "" then return text end
    return nil
end

local function ours(r)
    local d = rules and type(r) == "table" and r.d
    return type(d) == "table" and d.coffers ~= nil and not d.failed and d or nil
end

-- Their sentence compares with the cheapest one up, which a rule's price need
-- not be under, so ours stands in for it once the price is in.
local function whyOf(original, r)
    local d = ours(r)
    if not d or typedPrice() or not d.fresh then return original(r) end   -- still being checked: theirs says so
    local text = words(rules.why, r)
    if text then return text end
    if d.coffers == HELD then
        return "Held: " .. tostring(d.hint or "your rule") .. ". Type a price to post it anyway."
    end
    if d.unit then return D.Money(d.unit) .. " each: the price your rule sets." end
    return original(r)
end

local function subOf(original, r)
    local d = ours(r)
    if not d then return original(r) end
    local text = words(rules.sub, r)
    if text then return text end
    if d.coffers == HELD then return tostring(r.have or "") .. "  \194\183  " .. tostring(d.hint or "held") end
    return original(r)
end

-- Off: their question for a low price is left out. A rule's, about a floor it can't check, stays.
local function asksLow() return ns.Opt("ah.askLow") ~= false end

local function lowWords(original, r, qty, unit)
    local text = asksLow() and original(r, qty, unit) or nil
    if text or not rules then return text end
    return words(rules.low, r, qty, unit)
end

local slot   -- { build, fill, frame }
local slotShows = false

function Sell.Picked()
    if not works(sellPart) or not SP.picked then return nil end
    return try(SP.Row, SP.picked)
end

-- The price each in the form right now, typed or decided | nil.
function Sell.Unit()
    local r = Sell.Picked()
    if not r or type(r.d) ~= "table" then return nil end
    local _, unit = try(SP.Numbers, r)
    return type(unit) == "number" and unit or nil
end

local sellFns = {}
function Sell.OnChange(fn, where) return works(sellPart) and addTo(sellFns, fn, where) end

local function fillSlot()
    if not (slot and slot.frame and slotShows) then return end
    local outer = busy
    busy = true
    slot.fill(slot.frame, Sell.Picked())
    busy = outer
end

local function makeSlot()
    local page = SP.page
    local box = page and page.right and page.right.box
    if not slot or slot.frame then return end
    if type(box) ~= "table" then
        return without("daylight.sellslot", "The Rule picker on the Sell tab", "SellPage.page.right.box")
    end
    local frame = CreateFrame("Frame", nil, box)   -- the card's child: hidden and faded with it
    frame:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -6)
    frame:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -6)
    frame:SetHeight(58)   -- the Rule button and two lines
    slot.frame = frame
    slot.build(frame)
    slotShows = true
    fillSlot()
end

-- A click on a duration is the player's word for that item.
local function watchDurations()
    local page = SP.page
    local form = page and page.right and page.right.form
    local chips = form and form.chips
    if type(chips) ~= "table" then
        return without("daylight.sellhours", "Keeping the duration you click over a rule's", "SellPage.page.right.form.chips")
    end
    for h, chip in pairs(chips) do
        ns.HookScript(chip, "OnClick", function()
            local r = rules and Sell.Picked()
            if not r then return end
            clicked[r.key] = h
            for k, other in pairs(chips) do other.SetOn(k == h) end
            SP.PaintBox()
        end, "Sell duration")
    end
end

-- After a post or Skip their page goes to the next item before its price is known.
-- One that turns out held would stop there, so it is passed over like the ones known
-- to be held. An item the player picked, or is typing a price for, stays.
local auto             -- the key their page went to by itself
local function typing()
    local form = SP.page and SP.page.right and SP.page.right.form
    for _, box in ipairs(form and { form.qty, form.price, form.bid } or {}) do
        if box.HasFocus and box:HasFocus() then return true end
    end
    return typedPrice()
end
local function passHeld()
    local r = auto and rules and Sell.Picked()
    if not r or r.key ~= auto or type(r.d) ~= "table" or not r.d.fresh then return end
    local key = auto
    auto = nil
    if not Sell.IsHeld(r.d) then return end
    ns.After(0, function()
        if SP.picked == key and SP.page and SP.page:IsVisible() and not typing() then SP.Skip() end
    end, "passing a held item on Sell")
end

-- The five wraps go in together or not at all.
local function hookSell()
    local list = { { "Decide", decide }, { "Numbers", numbers }, { "WhyOf", whyOf }, { "SubOf", subOf },
        { "LowWords", lowWords } }
    local handles = {}
    for _, w in ipairs(list) do
        local handle = me.Wrap(SP, w[1], w[2])
        if not handle then
            for _, h in ipairs(handles) do me.Unhook(h) end
            sellPart:Disable("DaylightUI didn't take the hook on " .. w[1])
            return false
        end
        handles[#handles + 1] = handle
    end
    me.Hook(SP, "Paint", function()
        fillSlot()
        passHeld()
        if #sellFns > 0 then tell(sellFns, Sell.Picked()) end
    end)
    me.Hook(SP, "PaintBox", fillSlot)      -- a typed price repaints only the card
    if isFn(SP.Pick) and isFn(SP.Skip) then
        me.Hook(SP, "Pick", function(key, byHand)
            auto = not byHand and key or nil
            passHeld()
        end)
    else
        without("daylight.sellpass", "Passing over held items on the Sell tab", isFn(SP.Pick) and "SellPage.Skip" or "SellPage.Pick")
    end
    return true
end

if works(sellPart)
    and sellPart.Need(SP, { "Decide", "Numbers", "WhyOf", "SubOf", "LowWords", "Kind", "Row", "Paint", "PaintBox", "Hours" }, "SellPage")
    and sellPart.Need(AH.Post, { "Round", "Most", "Kind" }, "Post")
    and hookSell() then
    if works(windowPart) then
        whenBuilt(watchDurations, "Sell duration")
        whenBuilt(makeSlot, "the rule strip on Sell")
    end
    D.OnAuction("Closed", function() clicked = {} end, "Sell durations")
end

function Sell.Install(spec)
    if rules or not works(sellPart) or type(spec) ~= "table" or not isFn(spec.decide) then return false end
    rules = spec
    return true
end

function Sell.Repaint()
    if busy or not works(sellPart) then return end
    local page = SP.page
    if page and page:IsVisible() then
        busy = true
        ns.Call(SP.Paint, "repainting Sell")
        busy = false
    end
end

function Sell.Retry(key)
    if key == nil then
        failed = {}
    elseif type(key) == "number" then   -- gear with a suffix has a key for each: "1234:5"
        for _, list in ipairs({ failed, clicked }) do
            for k in pairs(list) do
                if string.match(k, "^%d+") == tostring(key) then list[k] = nil end
            end
        end
    else
        failed[key], clicked[key] = nil, nil
    end
    failSaid = false
end

function Sell.Slot(build, fill)
    if slot or not works(sellPart) or not works(windowPart) or not isFn(build) then return false end
    slot = { build = build, fill = ns.Guard(isFn(fill) and fill or function() end, "the rule strip on Sell") }
    if AH.Window.frame then ns.Call(makeSlot, "the rule strip on Sell") end
    return true
end

-- The newest whole search answer for an item this visit, the Sell tab's own or anyone
-- else's -> { auctions, at } | nil. Their saved price is no answer: it counts your own
-- auctions, and says nothing of who sells how many.
local function newestAnswer(key, itemID)
    local best
    local c = type(SP.checked) == "table" and SP.checked[key]
    if type(c) == "table" and not c.err and type(c.auctions) == "table" and type(c.at) == "number" then
        best = { auctions = c.auctions, at = c.at }
    end
    local _, auctions, age = try(AH.Search and AH.Search.Last, itemID)
    if type(auctions) == "table" and type(age) == "number" and (not best or GetTime() - age > best.at) then
        best = { auctions = auctions, at = GetTime() - age }
    end
    return best
end

local WHY_NONE = {
    unchecked = "its price hasn't been checked yet",
    old = "its price has to be checked again",
    none = "nobody sells it and it has no usual price yet, so post it from Sell",
}

function Sell.Price(key)
    if not works(sellPart) or type(key) ~= "string" or type(AH.Items) ~= "table" then return nil end
    local id = try(AH.Items.ID, key)
    if not id then return nil end
    local info = try(AH.Items.Info, id) or {}
    local have = try(AH.Post.Most, key) or 0
    local r = { key = key, itemID = id, quality = info.quality, classID = info.classID, icon = info.icon,
        name = try(AH.Items.KeyName, key, info.name) or info.name or ("item " .. id), have = have }
    if type(SP.checked) ~= "table" then return nil end
    local answer = newestAnswer(key, id)
    -- Their page keeps its own answers and the typed price: both are put back.
    local checked, was, edit = SP.checked, SP.checked[key], SP.edit
    checked[key], SP.edit = answer, nil
    local ok, d = pcall(SP.Decide, r)
    local lowOK, low = true, nil
    if ok and type(d) == "table" then
        r.d = d
        if d.unit and have > 0 then lowOK, low = pcall(SP.LowWords, r, have, d.unit) end
    end
    checked[key], SP.edit = was, edit
    if not ok or type(d) ~= "table" then return nil end

    local age = answer and GetTime() - answer.at or nil
    local fresh = age ~= nil and age <= Sell.FRESH
    local held = Sell.IsHeld(d)
    local out = { hint = d.hint, age = age, have = have, coffers = d.coffers, about = not held and d.unit or nil }
    if held and (fresh or failed[key]) then
        out.held = d.hint or "held by your rule"
        out.reason, out.why = "held", "held (" .. out.held .. ")"
    elseif not fresh then
        out.reason = answer and "old" or "unchecked"
    elseif not d.unit then
        out.reason = "none"
    else
        out.unit = d.unit
        if not lowOK then
            out.low = "It couldn't be compared with what others ask."
        elseif type(low) == "string" then
            out.low = low
        elseif d.far and asksLow() then
            out.low = "That's under half the usual price (" .. D.Money(d.usual) .. ")."
        end
    end
    out.why = out.why or WHY_NONE[out.reason]
    out.hours = hoursFor(r, have, out.unit, try(SP.Hours) or 24)
    return out
end

---------------------------------------------------------------------------
-- Posting and your auctions
---------------------------------------------------------------------------

D.Post = D.Post or {}
local Post = D.Post
local AP = AH and AH.Post or nil

local postPart = auctionPart("daylight.post", "Posting from Coffers' own buttons")
if works(postPart) then
    local _ = postPart.Need(AP, { "Send", "Confirm", "Warned", "Forget", "Round", "Kind", "Most", "Sellable", "Mine", "Owned" }, "Post")
        and postPart.Need(AH.Bags, { "Keys", "Free" }, "Bags")
        and postPart.Need(AH.Items, { "ID", "KeyName" }, "Items")
end

function Post.Kind(key) if works(postPart) then return try(AP.Kind, key) end end
function Post.Most(key) return works(postPart) and try(AP.Most, key) or 0 end
function Post.Ready() return not works(postPart) or type(AH.AH) ~= "table" or try(AH.AH.CanAct) ~= false end

function Post.Name(key)
    if not works(postPart) then return nil, false end
    local name = try(AH.Items.KeyName, key)
    if type(name) ~= "string" then return nil, false end
    local base = try(AH.Items.Name, try(AH.Items.ID, key))
    local unknown = type(AH.L) == "table" and AH.L["%s (unknown suffix)"]
    return name, not (base and type(unknown) == "string" and name == string.format(unknown, base))
end

function Post.Deposit(key, qty, hours) if works(postPart) then return try(AP.Deposit, key, qty, hours) end end

function Post.Round(copper, kind, up, key)
    if type(copper) ~= "number" then return copper end
    local out = works(postPart) and try(AP.Round, copper, kind, not up, key)
    return out or (up and math.ceil(copper) or math.floor(copper))
end

-- DaylightUI keeps one post waiting for a second click, whoever sent it. This is ours
-- while it waits; a post from anywhere else takes its place.
local waiting          -- { key, qty, unit, hours } | nil
local sending = false
if works(postPart) then
    postPart.Hook(AP, "Send", function() if not sending then waiting = nil end end)
end

-- For a price it finds low the game posts nothing and wants a second call. With ah.askLow
-- off that call follows in the same click, whoever posts: Sell or us.
-- UNVERIFIED (T50): that one click is good for both calls. Where it isn't, nothing is sent
-- and no answer comes, and the second click is asked for again until the next /reload.
local oneClickFails = false
local wentOut = false        -- something was sent, or went up, after the last such call
for _, event in ipairs({ "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_MULTISELL_START" }) do
    ns.On(event, function() wentOut = true end, "a post in one click")
end

-- The game asks with a pop-up of its own as well, by the time its first call is back. With
-- the post confirmed its buttons do nothing anymore.
local function closeWarning()
    if isFn(StaticPopup_Hide) then try(StaticPopup_Hide, "AUCTION_HOUSE_POST_WARNING") end
end

if works(postPart) then
    postPart.Wrap(AP, "Send", function(original, key, qty, unit, hours, onDone, ...)
        if asksLow() or oneClickFails then return original(key, qty, unit, hours, onDone, ...) end
        local confirmed = false
        local ok, reason, detail = original(key, qty, unit, hours, function(done, why, ...)
            if confirmed and not done and why == "timeout" and not wentOut then
                oneClickFails = true
                ns.Print("the game didn't answer that post, so you'll be asked about low prices again until you /reload. Check your auctions before you post it again.")
            end
            if isFn(onDone) then return onDone(done, why, ...) end
        end, ...)
        if ok or reason ~= "confirm" then return ok, reason, detail end
        wentOut = false
        local sent, why, words = AP.Confirm()
        if sent then
            confirmed = true
            closeWarning()
            return true
        end
        if try(AP.Warned) then return false, "confirm" end   -- the line was busy: the next click does it
        return false, why, words
    end)
end

-- Restricted: the caller is a click or a key press.
function Post.Send(key, qty, unit, hours, onDone)
    if not works(postPart) or not auctionOn() then return false, "off" end
    local answer = ns.Guard(onDone or function() end, "a post's answer")
    waiting, sending = nil, true
    local ok, sent, reason, detail = pcall(AP.Send, key, qty, unit, hours, function(done, ...)
        -- yours is up now: Sell searches it again before the next one
        if SP and type(SP.checked) == "table" then SP.checked[key] = nil end
        answer(done, ...)
    end)
    sending = false
    if not ok then return false, "failed", tostring(sent) end
    if not sent and reason == "confirm" then
        waiting = { key = key, qty = qty, unit = math.floor(unit), hours = hours }
    end
    return sent, reason, detail
end

-- Whether what waits over there is still our post.
local function oursWaits()
    local w, asked = waiting, waiting and try(AP.Warned)
    return type(asked) == "table" and asked.key == w.key and asked.qty == w.qty and asked.unit == w.unit
        and asked.hours == w.hours
end

-- Their Sell tab takes a waiting post for its own when item, amount, price and hours are
-- the same, but the answer to ours comes here and Sell would wait for it for good. So
-- Sell doesn't see ours: its button starts a post of its own.
if works(postPart) and SP and isFn(SP.Warned) then
    postPart.Wrap(SP, "Warned", function(original, ...)
        if oursWaits() then return nil end
        return original(...)
    end)
end

function Post.Waits() return works(postPart) and oursWaits() end

function Post.Forget()
    if not works(postPart) then return end
    if oursWaits() then try(AP.Forget) end
    waiting = nil
end

function Post.Confirm()
    if not works(postPart) or not auctionOn() then return false, "off" end
    if not oursWaits() then
        waiting = nil
        return false, "nothing"
    end
    local ok, sent, reason, detail = pcall(AP.Confirm)
    if not ok or sent or not try(AP.Warned) then waiting = nil end   -- busy: it still waits
    if not ok then return false, "failed", tostring(sent) end
    return sent, reason, detail
end

function Post.Mine() return works(postPart) and try(AP.Mine) or {} end

function Post.Rows()
    local page = works(postPart) and AH.AuctionsPage
    return type(page) == "table" and try(page.Rows) or {}
end

function Post.Refresh(fn)
    if not works(postPart) or not auctionOn() then return false end
    return (pcall(AP.Owned, isFn(fn) and ns.Guard(fn, "your auctions read") or nil))
end

function Post.Leeway()
    local n = works(postPart) and try(AH.Setting, "undercutAhead")
    return type(n) == "number" and n or 0
end

function Post.Find(itemID)
    if not works(postPart) or type(itemID) ~= "number" then return nil end
    local best
    for _, key in ipairs(try(AH.Bags.Keys) or {}) do
        if try(AH.Items.ID, key) == itemID and (try(AH.Bags.Free, key) or 0) > 0 and try(AP.Sellable, key) then
            local have = try(AP.Most, key) or 0
            if have > 0 and (not best or have > best.have) then best = { key = key, have = have } end
        end
    end
    if best then best.name = try(AH.Items.KeyName, best.key) or ("item " .. itemID) end
    return best
end

---------------------------------------------------------------------------
-- Prices they record, their usual price, price requests
---------------------------------------------------------------------------

local seenPart = auctionPart("daylight.seen", "Learning prices from DaylightUI")
local seenFns = {}

-- Whether the amount counts every listing. A full scan's does; its records carry the
-- time its list was asked for, which tells them from a search made meanwhile. For a
-- search the game says whether it holds the item's whole list.
-- UNVERIFIED (Tseen): that the game still answers for this item as its price is recorded.
local function wholeAmount(itemID, rkey, at)
    if at ~= nil and AH.Scan and try(AH.Scan.Now) == "saving" and try(AH.Store.AskedAt, rkey) == at then return true end
    if try(C_AuctionHouse.HasFullCommoditySearchResults, itemID) == true then return true end
    local itemKey = try(C_AuctionHouse.MakeItemKey, itemID)
    return itemKey ~= nil and try(C_AuctionHouse.HasFullItemSearchResults, itemKey) == true
end

local function recorded(rkey, key, unit, qty, at)
    if #seenFns == 0 or type(unit) ~= "number" or unit < 1 then return end
    -- a random suffix has a key of its own; the plain key carries the item's totals
    local id = type(key) == "string" and string.match(key, "^%d+$") and tonumber(key)
    if not id then return end
    qty = tonumber(qty) or 0
    tell(seenFns, id, math.floor(unit), qty, at, qty > 0 and wholeAmount(id, rkey, at))
end

if works(seenPart) and seenPart.Need(AH.Store, { "Record", "Market" }, "Store") then
    seenPart.Hook(AH.Store, "Record", recorded)
end

function D.OnSeen(fn, where)
    if not works(seenPart) then return false end
    return addTo(seenFns, fn, where)
end

function D.Usual(itemID)
    if not works(seenPart) or not (AH.Items and AH.Ruleset and AH.Game) then return nil end
    local key, _, unplaced = try(AH.Items.Key, itemID)
    if not key or unplaced then return nil end
    local rkey = try(AH.Ruleset.Key)
    local now = rkey and try(AH.Game.Now)
    local usual = now and try(AH.Store.Market, rkey, key, now)
    return type(usual) == "number" and usual > 0 and usual or nil
end

-- Their profession window says where its prices come from; without it, their auction house's
-- published ones (API.md, "AuctionPrices").
function D.CraftSource()
    if not live then return nil end
    local profit = type(DUI.Craft) == "table" and DUI.Craft.Profit
    local source = type(profit) == "table" and try(profit.Source)
    if type(source) ~= "table" then source = DUI.AuctionPrices end
    return type(source) == "table" and isFn(source.Item) and source or nil
end

local function wholeCopper(copper)
    if ns.IsSecret(copper) or type(copper) ~= "number" or copper <= 0 then return nil end
    return math.floor(copper + 0.5)
end

function D.CraftPrice(itemID)
    local source = D.CraftSource()
    if not source then return nil end
    local price, seenAt = try(source.Item, itemID)
    local copper, fresh = wholeCopper(price), source.FRESH   -- Auctionator's prices don't change over
    if not copper or type(fresh) ~= "number" or type(seenAt) ~= "number" then return copper end
    local now = AH and AH.Game and try(AH.Game.Now) or time()
    local left = fresh - (now - seenAt)
    return copper, left > 0 and left or nil
end

function D.CraftVendor(itemID)
    local source = D.CraftSource()
    return source and wholeCopper(try(source.Vendor, itemID)) or nil
end

local craftPriceFns = {}
if live then
    if isFn(DUI.On) then DUI.On("AuctionPricesChanged", function() tell(craftPriceFns) end) end
    me.On("SettingChanged", function(_, path)
        if path == "profitPrices" then tell(craftPriceFns) end
    end)
end

function D.OnCraftPrices(fn, where) return addTo(craftPriceFns, fn, where) end

-- Their profit reads its prices from one of two places. Both answer with ours only while a
-- profit is being worked out: tooltips and the auction house read the same places.
local priceProfession, pricing = nil, false

function D.RepriceProfession()
    if live and priceProfession then try(DUI.Fire, "AuctionPricesChanged") end
end

function D.PriceProfession(fn)
    if not live or priceProfession or not isFn(fn) then return false end
    local part = D.Feature("daylight.profit", "Your choice of prices in the profession window")
    local profit = type(DUI.Craft) == "table" and DUI.Craft.Profit
    if not part.Need(profit, { "Of" }, "Craft.Profit") then return false end
    priceProfession = fn

    local function itemPrice(original, itemID)
        local copper = pricing and fn(itemID)
        if not copper then return original(itemID) end
        local _, seenAt = original(itemID)
        return copper, seenAt
    end
    for _, source in pairs({ house = AH and AH.Bridge, auctionator = profit.Auctionator }) do
        if type(source) == "table" and isFn(source.Item) then part.Wrap(source, "Item", itemPrice) end
    end
    part.Wrap(profit, "Of", function(original, ...)
        if pricing then return original(...) end
        pricing = true
        local r = pack(pcall(original, ...))
        pricing = false
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2, r.n)
    end)
    part:OnOff(D.RepriceProfession)   -- back to theirs
    return not part.off
end

function D.DealShare()
    local share = AH and BP and try(BP.Deal)
    if type(share) ~= "number" then share = ns.Opt and ns.Opt("ah.deals") end
    if type(share) ~= "number" or share < 1 or share > 100 then return 70 end
    return math.floor(share + 0.5)
end

function D.FullScanAt()
    if not auctionOn() or type(AH.Store) ~= "table" or not isFn(AH.Store.FullScanAt) then return nil, false end
    local market = type(AH.Ruleset) == "table" and try(AH.Ruleset.Key)
    if not market then return nil, false end
    local ok, at = pcall(AH.Store.FullScanAt, market)
    if not ok then return nil, false end
    if at == nil then return nil, true end
    -- kept on the server's clock
    local server = type(AH.Game) == "table" and try(AH.Game.Now)
    if ns.AnySecret(at, server) or type(at) ~= "number" or type(server) ~= "number" then return nil, false end
    return math.min(time(), at - server + time()), true
end

local favoritePart = auctionPart("daylight.favorites", "Following your favorites on the Buy tab")
local favoriteFns, favoritesWere = {}, nil

function D.Favorites()
    if not auctionOn() or not BP then return nil end
    local list = try(BP.Favorites)
    if type(list) ~= "table" then return nil end
    local out, has = {}, {}
    for _, id in ipairs(list) do
        if type(id) == "number" and not has[id] then
            has[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

function D.OnFavorites(fn, where)
    if not works(favoritePart) or not favoritePart.Need(BP, { "Favorites", "SetFavorite", "SortRows" }, "BuyPage") then return false end
    if #favoriteFns == 0 then
        local function look()
            local now = table.concat(D.Favorites() or {}, " ")
            if now == favoritesWere then return end
            favoritesWere = now
            tell(favoriteFns)
        end
        favoritePart.Hook(BP, "SetFavorite", look)
        if isFn(BP.Forget) then favoritePart.Hook(BP, "Forget", look) end      -- "Clear favorites" in the options
        -- A search of all favorites brings in the ones set in the game's own window.
        favoritePart.Hook(BP, "SortRows", function()
            local query = type(BP.state) == "table" and BP.state.query
            if type(query) == "table" and query.favorites then look() end
        end)
    end
    return addTo(favoriteFns, fn, where)
end

local function requester()
    local bridge = live and DUI.AuctionPrices
    return type(bridge) == "table" and isFn(bridge.Request) and bridge.Request or nil
end

function D.Request(ids, fn, where)
    local request = requester()
    if not request or not isFn(fn) then return false, "off" end
    local answer, askedAt = ns.Guard(fn, where), GetTime()
    -- After a search that failed, theirs hands over the last good answer of the visit.
    local function answered(id, price, qty, reason)
        if price ~= nil and AH and AH.Search then
            local _, _, age = try(AH.Search.Last, id)
            if type(age) ~= "number" or GetTime() - age < askedAt - 0.01 then
                price, qty = nil, nil
                reason = AH.AH and try(AH.AH.IsOpen) == false and "closed" or "failed"
            end
        end
        answer(id, price, qty, reason)
    end
    local ok, started, why = pcall(request, ids, answered)
    if not ok then return false, "failed" end
    if started then return true end
    return false, why or "failed"
end

---------------------------------------------------------------------------
-- Purchases, heard from the game itself, so both windows count and none twice.
-- Commodities: the confirming call names item and amount, the quote before it
-- the total, COMMODITY_PURCHASE_SUCCEEDED that it went through. Single
-- auctions: PlaceBid names the auction, AUCTION_HOUSE_PURCHASE_COMPLETED ends it.
---------------------------------------------------------------------------

local boughtFns = {}
local PENDING = 300        -- seconds an answer may take

function D.OnBought(fn, where)
    if not live then return false end
    return addTo(boughtFns, fn, where)
end

if live and type(C_AuctionHouse) == "table" then
    local quote            -- { itemID, qty, total }
    local confirming       -- { itemID, qty, total, at }
    local placed = {}      -- auctionID -> { itemID, copper, at }

    local function number(v)
        if ns.IsSecret(v) then return nil end
        return type(v) == "number" and v or nil
    end

    if isFn(C_AuctionHouse.StartCommoditiesPurchase) then
        ns.HookSecure(C_AuctionHouse, "StartCommoditiesPurchase", function(itemID, qty)
            quote = { itemID = number(itemID), qty = number(qty) }
        end, "purchase quote")
    end
    ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total)
        if quote then quote.total = number(total) end
    end, "purchase quote")

    if isFn(C_AuctionHouse.ConfirmCommoditiesPurchase) then
        ns.HookSecure(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, qty)
            itemID, qty = number(itemID), number(qty)
            if not (itemID and qty) then confirming = nil return end
            local same = quote and quote.itemID == itemID and quote.qty == qty
            confirming = { itemID = itemID, qty = qty, total = same and quote.total or nil, at = GetTime() }
        end, "purchase")
    end
    ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
        local c = confirming
        confirming, quote = nil, nil
        if c and GetTime() - c.at <= PENDING then tell(boughtFns, c.itemID, c.qty, c.total, true) end
    end, "purchase")
    ns.On("COMMODITY_PURCHASE_FAILED", function() confirming = nil end, "purchase")

    -- The auction's item and buyout, from the game or else from their Buy tab.
    -- UNVERIFIED (Tbought): that the game knows other players' auctions by their ID here.
    local function auctionOf(auctionID)
        local info = try(C_AuctionHouse.GetAuctionInfoByID, auctionID)
        if type(info) == "table" and type(info.itemKey) == "table" then
            local id = number(info.itemKey.itemID)
            if id then return id, number(info.buyoutAmount) end
        end
        local d = BP and type(BP.state) == "table" and BP.state.open
        for _, s in ipairs(type(d) == "table" and d.steps or {}) do
            if s.auctionID == auctionID then return number(d.itemID), number(s.buyout) end
        end
    end

    if isFn(C_AuctionHouse.PlaceBid) then
        ns.HookSecure(C_AuctionHouse, "PlaceBid", function(auctionID, amount)
            auctionID, amount = number(auctionID), number(amount)
            if not (auctionID and amount) then return end
            local now = GetTime()
            for id, p in pairs(placed) do
                if now - p.at > PENDING then placed[id] = nil end
            end
            local itemID, buyout = auctionOf(auctionID)
            placed[auctionID] = { itemID = itemID, buyout = buyout, copper = amount, at = now }
        end, "purchase")
    end
    ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
        auctionID = number(auctionID)
        local p = auctionID and placed[auctionID]
        if not p then return end
        placed[auctionID] = nil
        if GetTime() - p.at > PENDING then return end
        if p.buyout and p.buyout > 0 and p.copper < p.buyout then return end   -- only a bid
        local itemID = p.itemID or auctionOf(auctionID)
        if itemID then tell(boughtFns, itemID, 1, p.copper, false) end
    end, "purchase")
end

---------------------------------------------------------------------------
-- Professions
---------------------------------------------------------------------------

function D.CraftPane(width)
    if not live or not isFn(me.AttachCraftPane) then return nil end
    local pane = try(me.AttachCraftPane, width)
    if type(pane) ~= "table" then return nil end
    pane:EnableMouse(true)   -- clicks don't fall through to the world
    return pane
end

function D.OpenProfession(skillLineID)
    local craft = type(C_TradeSkillUI) == "table" and C_TradeSkillUI or {}
    if not isFn(craft.OpenTradeSkill) or type(skillLineID) ~= "number" then return nil end
    local shown = _G.ProfessionsFrame        -- DaylightUI keeps it shown behind its own window
    if type(shown) == "table" and shown:IsShown() then
        local open = try(craft.GetBaseProfessionInfo)
        local id = type(open) == "table" and open.professionID
        if not ns.IsSecret(id) and id == skillLineID then return true end
    end
    local ok, opened = pcall(craft.OpenTradeSkill, skillLineID)
    if ok and opened then return true end
    return false, "The game didn't open that profession. Open it yourself."
end

---------------------------------------------------------------------------
-- What works
---------------------------------------------------------------------------

local HAS = {
    ask = function() return isFn(Widgets.Ask) end,
    table = function() return isFn(Parts.Table) end,
    stack = function() return isFn(Parts.Stack) end,
    itemicon = function() return isFn(Parts.ItemIcon) and isFn(Parts.SetItemIcon) end,
    columnhead = function() return isFn(Widgets.ColumnHead) end,
    footer = function() return isFn(Parts.Footer) end,
    why = function() return isFn(Parts.Why) end,
    tile = function() return isFn(Widgets.Tile) end,
    craft = function() return live and isFn(me.AttachCraftPane) and type(DUI.Craft) == "table" end,
    auction = auctionOn,
    tabs = function() return auctionOn() and works(windowPart) end,
    buy = function() return auctionOn() and works(buyPart) end,
    sell = function() return auctionOn() and works(sellPart) end,
    post = function() return auctionOn() and works(postPart) end,
    seen = function() return auctionOn() and works(seenPart) end,
    requests = function() return auctionOn() and requester() ~= nil end,
}

function D.Has(what)
    local check = HAS[what]
    return check ~= nil and check() == true
end

ns.Probe.Register("daylight", function(add)
    for _, what in ipairs({ "auction", "tabs", "buy", "sell", "post", "seen", "requests", "craft" }) do
        add("%s: %s", what, D.Has(what) and "yes" or "no")
    end
    add("window open: %s; tab: %s; made: %s", tostring(D.AuctionOpen()), tostring(D.Tab()),
        tostring(AH ~= nil and AH.Window ~= nil and AH.Window.frame ~= nil))
    for _, t in ipairs(tabs) do
        add("tab %s: %s", t.id, t.broken and "had an error" or t.page and "built" or t.added and "added" or "not in the window")
    end
    add("side window: %s", sideWords and sideWords() or "none")
    add("rules on Sell: %s; last rule error: %s", rules and "installed" or "none", tostring(Sell.lastError or "none"))
end)
